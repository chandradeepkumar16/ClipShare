package com.clipshare.app

import android.content.Context
import android.util.Base64
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.withContext
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import org.json.JSONArray
import org.json.JSONObject
import java.math.BigInteger
import java.net.HttpURLConnection
import java.net.URL
import java.security.AlgorithmParameters
import java.security.KeyFactory
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.MessageDigest
import java.security.SecureRandom
import java.security.interfaces.ECPublicKey
import java.security.spec.ECGenParameterSpec
import java.security.spec.ECParameterSpec
import java.security.spec.ECPoint
import java.security.spec.ECPublicKeySpec
import java.util.UUID
import javax.crypto.KeyAgreement
import javax.crypto.Mac
import javax.crypto.spec.SecretKeySpec

data class PairingPeer(val id: String, val name: String, val host: String, val port: Int, val key: ByteArray)
data class PairingPending(val requestId: String, val name: String, val code: String?)
data class PairingState(val role: String, val adminId: String?, val peers: List<PairingPeer>,
                        val incoming: PairingPending?, val outgoing: List<PairingPending>)

/** The same P-256, six-digit comparison code and request HMAC protocol used by desktop and Apple clients. */
object PairingManager {
    private const val TTL = 120_000L
    private const val WINDOW = 60_000L
    private val random = SecureRandom()
    private lateinit var context: Context
    private var deviceId = ""
    private var deviceName = ""
    private var devicePort = 52520
    private var role = "unpaired"
    private var relinquishing = false
    private var adminId: String? = null
    private var lastFinalizedRequestId: String? = null
    private val peers = linkedMapOf<String, PairingPeer>()
    private data class Incoming(val requestId: String, val adminId: String, val adminName: String,
                                val host: String, val port: Int, val publicKey: ByteArray, val expires: Long)
    private data class Outgoing(val requestId: String, val peer: DevicePeer, val pair: KeyPair,
                                val expires: Long, var secret: ByteArray? = null, var code: String? = null)
    private var incoming: Incoming? = null
    private var provisional: PairingPeer? = null
    private val outgoing = linkedMapOf<String, Outgoing>()
    private val nonces = linkedMapOf<String, Long>()
    private val _state = MutableStateFlow(PairingState("unpaired", null, emptyList(), null, emptyList()))
    val state: StateFlow<PairingState> = _state

    @Synchronized fun configure(ctx: Context, id: String, name: String, port: Int) {
        context = ctx.applicationContext; deviceId = id; deviceName = name; devicePort = port
        try {
            val stored = context.getSharedPreferences("nearbind_phase1_pairing_v2", Context.MODE_PRIVATE).getString("state", null)
            if (stored != null) {
                val json = JSONObject(stored)
                role = json.optString("role", "unpaired")
                adminId = json.optString("adminId").takeIf { it.isNotEmpty() }
                lastFinalizedRequestId = json.optString("lastFinalizedRequestId").takeIf { it.isNotEmpty() }
                peers.clear()
                val array = json.optJSONArray("peers") ?: JSONArray()
                for (i in 0 until array.length()) {
                    val item = array.getJSONObject(i)
                    val peer = PairingPeer(item.getString("id"), item.getString("name"), item.getString("host"),
                                           item.getInt("port"), decode(item.getString("key")))
                    if (peer.key.size == 32) peers[peer.id] = peer
                }
            }
        } catch (error: Exception) { android.util.Log.e("ClipShare_Pairing", "Unable to read pairing state", error) }
        publish()
    }
    @Synchronized private fun publish() {
        val now = System.currentTimeMillis()
        val pending = incoming?.takeIf { it.expires > now }?.let {
            PairingPending(it.requestId, it.adminName, provisional?.let { p -> code(p.key) })
        }
        _state.value = PairingState(role, adminId, peers.values.toList(), pending,
            outgoing.values.filter { it.expires > now }.map { PairingPending(it.requestId, it.peer.name, it.code) })
    }
    @Synchronized private fun persist() {
        val json = JSONObject().put("role", role).put("adminId", adminId)
            .put("lastFinalizedRequestId", lastFinalizedRequestId)
        val array = JSONArray()
        peers.values.forEach { array.put(JSONObject().put("id", it.id).put("name", it.name)
            .put("host", it.host).put("port", it.port).put("key", encode(it.key))) }
        json.put("peers", array)
        check(context.getSharedPreferences("nearbind_phase1_pairing_v2", Context.MODE_PRIVATE).edit()
            .putString("state", json.toString()).commit()) { "Unable to persist pairing state" }
        publish()
    }
    @Synchronized fun becomeAdmin() {
        check(role == "unpaired") { "Leave the current group first" }
        NotificationSyncOutbox.clear(context)
        role = "admin"; persist()
    }
    suspend fun relinquishAdmin() {
        val ids = synchronized(this) {
            check(role == "admin" && !relinquishing) { "This device is not the admin or removal is in progress" }
            relinquishing = true
            outgoing.clear(); incoming = null; provisional = null
            publish()
            peers.keys.toList()
        }
        // Notify online members concurrently. revoke() removes stale offline
        // entries too, so old membership cannot lock the admin role forever.
        try {
            coroutineScope { ids.map { id -> async { revoke(id) } }.awaitAll() }
        } finally {
            synchronized(this) {
                peers.clear()
                role = "unpaired"; adminId = null; lastFinalizedRequestId = null
                relinquishing = false
                persist()
            }
        }
    }
    private fun normalizeHost(host: String): String {
        val stripped = host.trim().removePrefix("::ffff:")
        return if (stripped.startsWith("[") && stripped.endsWith("]")) stripped.substring(1, stripped.length - 1) else stripped
    }

    fun formatUrlHost(host: String): String {
        val clean = normalizeHost(host)
        return if (clean.contains(":")) "[$clean]" else clean
    }

    @Synchronized fun isTrusted(id: String) = peers.containsKey(id) && (role == "admin" || id == adminId)
    @Synchronized fun trustedPeers(candidates: List<DevicePeer>) = candidates.filter { isTrusted(it.id) }
    @Synchronized fun peerFor(id: String): PairingPeer? = peers[id]
    @Synchronized fun peerForHost(host: String): PairingPeer? {
        val target = normalizeHost(host)
        return peers.values.firstOrNull { normalizeHost(it.host) == target && isTrusted(it.id) }
    }
    @Synchronized fun refreshPeerEndpoint(id: String, name: String, host: String, port: Int) {
        val existing = peers[id] ?: return
        val cleanHost = normalizeHost(host)
        val updatedName = name.takeIf { it.isNotBlank() } ?: existing.name
        val nextHost = if (cleanHost.isNotBlank()) cleanHost else existing.host
        val nextPort = if (port > 0) port else existing.port
        if (existing.name != updatedName || existing.host != nextHost || existing.port != nextPort) {
            peers[id] = existing.copy(name = updatedName, host = nextHost, port = nextPort)
            persist()
        }
    }

    private fun keyPair(): KeyPair = KeyPairGenerator.getInstance("EC").apply {
        initialize(ECGenParameterSpec("secp256r1"), random)
    }.generateKeyPair()
    private fun fixed32(number: BigInteger): ByteArray = number.toByteArray().let {
        if (it.size > 32) it.copyOfRange(it.size - 32, it.size) else ByteArray(32 - it.size) + it
    }
    private fun publicBytes(pair: KeyPair): ByteArray {
        val point = (pair.public as ECPublicKey).w
        return byteArrayOf(4) + fixed32(point.affineX) + fixed32(point.affineY)
    }
    private fun publicKey(bytes: ByteArray): java.security.PublicKey {
        require(bytes.size == 65 && bytes[0] == 4.toByte()) { "Invalid P-256 public key" }
        val params = AlgorithmParameters.getInstance("EC").apply { init(ECGenParameterSpec("secp256r1")) }
            .getParameterSpec(ECParameterSpec::class.java)
        return KeyFactory.getInstance("EC").generatePublic(ECPublicKeySpec(
            ECPoint(BigInteger(1, bytes.copyOfRange(1, 33)), BigInteger(1, bytes.copyOfRange(33, 65))), params))
    }
    private fun derive(pair: KeyPair, remote: ByteArray, requestId: String): ByteArray {
        val agreement = KeyAgreement.getInstance("ECDH")
        agreement.init(pair.private); agreement.doPhase(publicKey(remote), true)
        return sha(agreement.generateSecret() + "ClipShare pairing v1".toByteArray() + requestId.toByteArray())
    }
    private fun sha(bytes: ByteArray) = MessageDigest.getInstance("SHA-256").digest(bytes)
    private fun code(key: ByteArray): String {
        val digest = sha(key + "code".toByteArray())
        val number = ((digest[0].toLong() and 255) shl 24) or ((digest[1].toLong() and 255) shl 16) or
                     ((digest[2].toLong() and 255) shl 8) or (digest[3].toLong() and 255)
        return "%06d".format(number % 1_000_000)
    }
    private fun encode(bytes: ByteArray) = Base64.encodeToString(bytes, Base64.NO_WRAP)
    private fun decode(value: String) = Base64.decode(value, Base64.DEFAULT)
    private fun hex(bytes: ByteArray) = bytes.joinToString("") { "%02x".format(it.toInt() and 255) }
    private fun hmac(key: ByteArray, message: String): ByteArray = Mac.getInstance("HmacSHA256").run {
        init(SecretKeySpec(key, "HmacSHA256")); doFinal(message.toByteArray(Charsets.UTF_8))
    }
    private suspend fun post(host: String, port: Int, path: String, body: JSONObject,
                             headers: Map<String, String> = emptyMap()): JSONObject = withContext(Dispatchers.IO) {
        val conn = URL("http://${formatUrlHost(host)}:$port$path").openConnection() as HttpURLConnection
        try {
            conn.requestMethod = "POST"; conn.connectTimeout = 4000; conn.readTimeout = 4000
            conn.doOutput = true; conn.setRequestProperty("Content-Type", "application/json")
            headers.forEach { (name, value) -> conn.setRequestProperty(name, value) }
            conn.outputStream.use { it.write(body.toString().toByteArray(Charsets.UTF_8)) }
            val response = (if (conn.responseCode in 200..299) conn.inputStream else conn.errorStream)
                ?.bufferedReader()?.use { it.readText() }.orEmpty()
            val json = JSONObject(response.ifEmpty { "{}" })
            check(conn.responseCode in 200..299) { json.optString("error", "HTTP ${conn.responseCode}") }
            json
        } finally { conn.disconnect() }
    }
    suspend fun invite(peer: DevicePeer) {
        val entry = synchronized(this) {
            check(role == "admin" && !relinquishing && !isTrusted(peer.id)) { "Choose an unpaired device" }
            Outgoing(UUID.randomUUID().toString(), peer, keyPair(), System.currentTimeMillis() + TTL).also {
                outgoing[it.requestId] = it; publish()
            }
        }
        try {
            post(peer.host, peer.port, "/api/pair/request", JSONObject().put("requestId", entry.requestId)
                .put("adminId", deviceId).put("adminName", deviceName).put("adminPort", devicePort)
                .put("publicKey", encode(publicBytes(entry.pair))))
        } catch (error: Exception) { synchronized(this) { outgoing.remove(entry.requestId); publish() }; throw error }
    }
    @Synchronized fun receiveRequest(json: JSONObject, host: String) {
        check(role == "unpaired" && (incoming == null || incoming!!.expires < System.currentTimeMillis())) {
            "This device already has a group or invitation"
        }
        val requestId = json.getString("requestId"); UUID.fromString(requestId)
        val port = json.getInt("adminPort"); require(port in 1..65535)
        val key = decode(json.getString("publicKey")); publicKey(key)
        incoming = Incoming(requestId, json.getString("adminId"), json.getString("adminName").take(80),
                            host.removePrefix("::ffff:"), port, key, System.currentTimeMillis() + TTL)
        provisional = null; publish()
    }
    @Synchronized fun decline() { incoming = null; provisional = null; publish() }
    suspend fun accept() {
        val item = synchronized(this) { incoming?.takeIf { it.expires > System.currentTimeMillis() } }
            ?: error("Invitation expired")
        val pair = keyPair()
        val secret = derive(pair, item.publicKey, item.requestId)
        synchronized(this) {
            provisional = PairingPeer(item.adminId, item.adminName, item.host, item.port, secret); publish()
        }
        try { post(item.host, item.port, "/api/pair/accept", JSONObject().put("requestId", item.requestId)
            .put("deviceId", deviceId).put("deviceName", deviceName).put("devicePort", devicePort)
            .put("publicKey", encode(publicBytes(pair)))) }
        catch (error: Exception) { synchronized(this) { provisional = null; publish() }; throw error }
    }
    @Synchronized fun receiveAccept(json: JSONObject, host: String) {
        val item = outgoing[json.getString("requestId")] ?: error("Unknown invitation")
        check(item.expires > System.currentTimeMillis() && item.peer.id == json.getString("deviceId") &&
              normalizeHost(item.peer.host) == normalizeHost(host)) { "Invitation peer mismatch" }
        val secret = derive(item.pair, decode(json.getString("publicKey")), item.requestId)
        item.secret = secret; item.code = code(secret); publish()
    }
    suspend fun confirm(requestId: String) {
        val item = synchronized(this) { outgoing[requestId]?.takeIf { it.expires > System.currentTimeMillis() } }
            ?: error("Invitation expired")
        val secret = item.secret ?: error("Waiting for acceptance")
        val result = post(item.peer.host, item.peer.port, "/api/pair/finalize",
            JSONObject().put("requestId", requestId), signWithKey(secret, "POST", "/api/pair/finalize"))
        check(result.optString("status") == "paired") { "Peer did not confirm pairing" }
        synchronized(this) {
            check(role == "admin" && !relinquishing && outgoing[requestId] === item) { "Invitation was cancelled" }
            peers[item.peer.id] = PairingPeer(item.peer.id, item.peer.name, item.peer.host, item.peer.port, secret)
            outgoing.remove(requestId); persist()
        }
    }
    @Synchronized fun finalize(requestId: String, headers: Map<String, String>) {
        if (role == "member" && lastFinalizedRequestId == requestId &&
            verify(headers, "POST", "/api/pair/finalize")) return
        val item = incoming ?: error("No pending pairing")
        val candidate = provisional ?: error("Waiting for acceptance")
        check(item.requestId == requestId && item.expires > System.currentTimeMillis() &&
              verify(headers, "POST", "/api/pair/finalize", candidate)) { "Invalid pairing proof" }
        NotificationSyncOutbox.clear(context)
        role = "member"; adminId = candidate.id; peers[candidate.id] = candidate
        lastFinalizedRequestId = requestId
        incoming = null; provisional = null; persist()
    }
    suspend fun revoke(id: String) {
        val peer = synchronized(this) { peers[id] } ?: return
        try { post(peer.host, peer.port, "/api/pair/revoke", JSONObject(), sign(id, "POST", "/api/pair/revoke")) }
        catch (error: Exception) { android.util.Log.w("ClipShare_Pairing", "Peer unavailable during revoke", error) }
        receiveRevoke(id)
    }
    @Synchronized fun receiveRevoke(id: String) {
        NotificationSyncOutbox.clear(context)
        peers.remove(id)
        if (role == "member") { role = "unpaired"; adminId = null; lastFinalizedRequestId = null }
        persist()
    }
    private fun signWithKey(key: ByteArray, method: String, path: String): Map<String, String> {
        val time = System.currentTimeMillis().toString()
        val nonce = hex(ByteArray(12).also(random::nextBytes))
        val signature = hex(hmac(key, "${method.uppercase()}\n$path\n$time\n$nonce"))
        return mapOf("X-ClipShare-Id" to deviceId, "X-ClipShare-Time" to time,
                     "X-ClipShare-Nonce" to nonce, "X-ClipShare-Signature" to signature)
    }
    @Synchronized fun sign(peerId: String, method: String, path: String): Map<String, String> {
        check(isTrusted(peerId)) { "Device is not trusted" }
        return signWithKey(peers.getValue(peerId).key, method, path)
    }
    @Synchronized fun signPayload(peerId: String, payload: ByteArray): String {
        check(isTrusted(peerId)) { "Device is not trusted" }
        val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(peers.getValue(peerId).key, "HmacSHA256")) }
        return hex(mac.doFinal(payload))
    }
    @Synchronized fun verifyPayload(peerId: String, signature: String, payload: ByteArray): Boolean {
        val peer = peers[peerId] ?: return false
        if (!isTrusted(peerId) || !signature.matches(Regex("[0-9a-f]{64}"))) return false
        val mac = Mac.getInstance("HmacSHA256").apply { init(SecretKeySpec(peer.key, "HmacSHA256")) }
        val supplied = ByteArray(32) { signature.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
        return MessageDigest.isEqual(mac.doFinal(payload), supplied)
    }
    @Synchronized fun signHost(host: String, method: String, path: String): Map<String, String>? =
        peerForHost(host)?.let { sign(it.id, method, path) }
    @Synchronized fun verify(headers: Map<String, String>, method: String, path: String,
                             candidate: PairingPeer? = null): Boolean {
        val id = headers["x-clipshare-id"].orEmpty()
        val peer = candidate ?: peers[id]
        val time = headers["x-clipshare-time"].orEmpty()
        val nonce = headers["x-clipshare-nonce"].orEmpty()
        val signature = headers["x-clipshare-signature"].orEmpty()
        if (peer == null || peer.id != id || (candidate == null && !isTrusted(id)) ||
            time.length != 13 || time.toLongOrNull() == null ||
            kotlin.math.abs(System.currentTimeMillis() - time.toLong()) > WINDOW ||
            !nonce.matches(Regex("[0-9a-f]{24}")) || !signature.matches(Regex("[0-9a-f]{64}"))) return false
        val replay = "$id:$nonce"
        if (nonces.containsKey(replay)) return false
        val expected = hmac(peer.key, "${method.uppercase()}\n$path\n$time\n$nonce")
        val supplied = ByteArray(32) { signature.substring(it * 2, it * 2 + 2).toInt(16).toByte() }
        if (!MessageDigest.isEqual(expected, supplied)) return false
        nonces[replay] = System.currentTimeMillis()
        if (nonces.size > 4096) nonces.entries.removeAll { it.value < System.currentTimeMillis() - WINDOW * 2 }
        return true
    }
    fun signedUDP(host: String, command: String): String? {
        val h = signHost(host, "UDP", command) ?: return null
        return "CS1|${h["X-ClipShare-Id"]}|${h["X-ClipShare-Time"]}|${h["X-ClipShare-Nonce"]}|$command:${h["X-ClipShare-Signature"]}"
    }
}
