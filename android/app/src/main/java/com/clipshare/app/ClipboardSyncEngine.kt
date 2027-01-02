package com.clipshare.app

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.net.Uri
import android.os.Environment
import android.provider.OpenableColumns
import android.util.Log
import io.ktor.client.HttpClient
import io.ktor.client.call.body
import io.ktor.client.engine.cio.CIO
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.request.get
import io.ktor.client.request.header
import io.ktor.client.request.forms.MultiPartFormDataContent
import io.ktor.client.request.forms.formData
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.client.statement.bodyAsText
import io.ktor.http.ContentType
import io.ktor.http.Headers
import io.ktor.http.HttpStatusCode
import io.ktor.http.HttpHeaders
import io.ktor.http.contentType
import io.ktor.http.content.PartData
import io.ktor.http.content.forEachPart
import io.ktor.http.content.streamProvider
import io.ktor.http.isSuccess
import io.ktor.serialization.kotlinx.json.json
import java.net.HttpURLConnection
import java.net.URL
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import io.ktor.server.application.call
import io.ktor.server.application.install
import io.ktor.server.application.ApplicationCallPipeline
import io.ktor.server.engine.embeddedServer
import io.ktor.server.netty.Netty
import io.ktor.server.netty.NettyApplicationEngine
import io.ktor.server.request.receive
import io.ktor.server.request.receiveMultipart
import io.ktor.server.request.receiveText
import io.ktor.server.response.respondText
import io.ktor.server.request.path
import io.ktor.server.request.httpMethod
import io.ktor.server.response.respond
import io.ktor.server.response.respondBytes
import io.ktor.server.routing.get
import io.ktor.server.routing.post
import io.ktor.server.routing.routing
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.Job
import kotlinx.coroutines.async
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream
import org.json.JSONArray
import org.json.JSONObject

class ClipboardSyncEngine(private val context: Context, val port: Int = 52520) {

    private val TAG = "ClipShare_SyncEngine"
    private var server: NettyApplicationEngine? = null

    private val httpClient = HttpClient(CIO) {
        install(ContentNegotiation) {
            json(Json { ignoreUnknownKeys = true })
        }
    }

    private val _incomingClips = MutableSharedFlow<ClipboardPayload>(extraBufferCapacity = 10)
    val incomingClips: SharedFlow<ClipboardPayload> = _incomingClips.asSharedFlow()

    private val _incomingFiles = MutableSharedFlow<String>(extraBufferCapacity = 10)
    val incomingFiles: SharedFlow<String> = _incomingFiles.asSharedFlow()

    private val clipboardManager = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
    private val transferStates = ConcurrentHashMap<String, String>()
    @Volatile private var activeRingTone: android.media.ToneGenerator? = null
    @Volatile private var activeRingVibrator: android.os.Vibrator? = null

    fun stopActiveRingAlert() {
        try { activeRingTone?.stopTone() } catch (_: Exception) {}
        try { activeRingTone?.release() } catch (_: Exception) {}
        activeRingTone = null
        try { activeRingVibrator?.cancel() } catch (_: Exception) {}
        activeRingVibrator = null
    }

    private fun resolveTargetPeer(targetId: String): DevicePeer? {
        if (targetId.isBlank() || !PairingManager.isTrusted(targetId)) return null
        val live = ClipSyncService.instance?.discoveryManager?.peersList?.value.orEmpty().firstOrNull { it.id == targetId }
        if (live != null) return live
        val paired = PairingManager.peerFor(targetId) ?: return null
        return DevicePeer(id = paired.id, name = paired.name, os = "device", host = paired.host, port = paired.port)
    }

    private suspend fun forwardTargetedRequest(
        peer: DevicePeer,
        method: String,
        path: String,
        headers: Map<String, String>,
        body: ByteArray,
        selfDeviceId: String,
        requesterId: String,
        originName: String
    ): Triple<Int, String, ByteArray> = withContext(Dispatchers.IO) {
        val url = URL("http://${PairingManager.formatUrlHost(peer.host)}:${peer.port}$path")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = method
            connectTimeout = 4000
            readTimeout = if (path.startsWith("/api/upload")) 600000 else 15000
        }
        try {
            PairingManager.sign(peer.id, method, path).forEach { (k, v) -> conn.setRequestProperty(k, v) }
            conn.setRequestProperty("X-ClipShare-Group-Relay", selfDeviceId)
            conn.setRequestProperty("X-ClipShare-Origin-Id", headers["x-clipshare-origin-id"].takeUnless { it.isNullOrBlank() } ?: requesterId)
            conn.setRequestProperty("X-ClipShare-Origin-Name", headers["x-clipshare-origin-name"].takeUnless { it.isNullOrBlank() } ?: originName)
            listOf(
                "content-type" to "Content-Type",
                "x-clipshare-transfer-id" to "X-ClipShare-Transfer-Id",
                "x-clipshare-sender-name" to "X-ClipShare-Sender-Name",
                "x-clipshare-file-name" to "X-ClipShare-File-Name",
                "x-clipshare-device-name" to "X-ClipShare-Device-Name",
                "x-clipshare-device-os" to "X-ClipShare-Device-Os",
                "x-clipshare-screen-w" to "X-ClipShare-Screen-W",
                "x-clipshare-screen-h" to "X-ClipShare-Screen-H"
            ).forEach { (lower, canonical) ->
                headers[lower]?.takeIf { it.isNotBlank() }?.let { conn.setRequestProperty(canonical, it) }
            }
            if (method.equals("POST", ignoreCase = true)) {
                conn.doOutput = true
                conn.outputStream.use { it.write(body) }
            }
            val status = conn.responseCode
            val contentType = conn.contentType ?: "application/json"
            val stream = (if (status in 200..299) conn.inputStream else conn.errorStream)
            val bytes = stream?.use { it.readBytes() } ?: ByteArray(0)
            Triple(status, contentType, bytes)
        } finally {
            conn.disconnect()
        }
    }

    var lastReceivedText: String = ""
    private var localDeviceName: String = android.os.Build.MODEL ?: "Android"

    fun startServer(deviceId: String, deviceName: String) {
        localDeviceName = deviceName
        try {
            server = embeddedServer(Netty, port = port, host = "0.0.0.0") {
                install(io.ktor.server.plugins.contentnegotiation.ContentNegotiation) {
                    json(Json { ignoreUnknownKeys = true })
                }
                intercept(ApplicationCallPipeline.Call) {
                    val path = call.request.path()
                    val method = call.request.httpMethod.value
                    val open = path == "/api/ping" || (method == "POST" && path in setOf(
                        "/api/pair/request", "/api/pair/accept", "/api/pair/finalize"))
                    val headers = call.request.headers.names().associate { it.lowercase() to (call.request.headers[it] ?: "") }
                    if (!open && !PairingManager.verify(headers, method, path)) {
                        call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Device is not paired"))
                        finish()
                        return@intercept
                    }
                    val targetId = headers["x-clipshare-target-id"].orEmpty()
                    val forwardPaths = setOf(
                        "/api/upload-screenshot", "/api/media", "/api/media/control",
                        "/api/screen-frame", "/api/screen-info", "/api/input",
                        "/api/phone-mirror/frame", "/api/phone-mirror/stop",
                        "/api/ring", "/api/call/action", "/api/call/callback", "/api/notifications/dismiss"
                    )
                    if (!open && targetId.isNotEmpty() && targetId != deviceId && path in forwardPaths) {
                        val requesterId = headers["x-clipshare-id"].orEmpty()
                        val peer = resolveTargetPeer(targetId)
                        if (PairingManager.state.value.role != "admin" || targetId == requesterId || peer == null) {
                            call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Invalid group destination"))
                            finish()
                            return@intercept
                        }
                        val originName = ClipSyncService.instance?.discoveryManager?.peersList?.value
                            ?.firstOrNull { it.id == requesterId }?.name
                            ?: PairingManager.peerFor(requesterId)?.name
                            ?: requesterId
                        try {
                            val reqBody = if (method.equals("POST", ignoreCase = true)) call.receive<ByteArray>() else ByteArray(0)
                            val (status, respType, respBytes) = forwardTargetedRequest(
                                peer = peer,
                                method = method,
                                path = path,
                                headers = headers,
                                body = reqBody,
                                selfDeviceId = deviceId,
                                requesterId = requesterId,
                                originName = originName
                            )
                            val parsedType = runCatching { ContentType.parse(respType) }.getOrDefault(ContentType.Application.OctetStream)
                            call.respondBytes(respBytes, parsedType, HttpStatusCode.fromValue(status))
                        } catch (error: Exception) {
                            call.respond(HttpStatusCode.BadGateway, ApiErrorResponse(error.message ?: "Relay failed", status = "failed"))
                        }
                        finish()
                        return@intercept
                    }
                }
                routing {
                    get("/api/group/devices") {
                        if (PairingManager.state.value.role != "admin") {
                            call.respond(HttpStatusCode.Conflict, ApiErrorResponse("Group directory is available from the admin"))
                            return@get
                        }
                        val live = ClipSyncService.instance?.discoveryManager?.peersList?.value.orEmpty().associateBy { it.id }
                        val members = mutableListOf(GroupDeviceInfo(id = deviceId, name = deviceName, os = "android", online = true))
                        PairingManager.state.value.peers.forEach { member ->
                            val found = live[member.id]
                            members.add(GroupDeviceInfo(
                                id = member.id,
                                name = found?.name ?: member.name,
                                os = found?.os ?: "device",
                                online = found != null
                            ))
                        }
                        call.respond(members)
                    }
                    post("/api/notifications/event") {
                        try {
                            val rawBody = call.receiveText()
                            val authenticatedSender = call.request.headers["X-ClipShare-Id"].orEmpty()
                            val payloadSignature = call.request.headers["X-ClipShare-Content-Signature"].orEmpty()
                            if (!PairingManager.verifyPayload(authenticatedSender, payloadSignature, rawBody.toByteArray(Charsets.UTF_8))) {
                                call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Notification content proof is invalid"))
                                return@post
                            }
                            val event = JSONObject(rawBody)
                            val originId = event.optString("originDeviceId")
                            val role = PairingManager.state.value.role
                            val state = PairingManager.state.value
                            if (originId.isBlank() || !PairingManager.isTrusted(authenticatedSender) ||
                                (role == "admin" && originId != authenticatedSender) ||
                                (role == "member" && authenticatedSender != state.adminId)) {
                                call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Notification source is not authorized for this group"))
                                return@post
                            }
                            val targets = event.optJSONArray("targetIds")?.let { list ->
                                (0 until list.length()).map { list.optString(it) }.filter { it.isNotBlank() }.toSet()
                            }.orEmpty()
                            val includeSelf = targets.isEmpty() || deviceId in targets
                            if (includeSelf) MirroredNotificationStore.apply(this@ClipboardSyncEngine.context, event, originId,
                                event.optString("originDeviceName", "Trusted device"))
                            val relayed = if (role == "admin" && originId != deviceId) {
                                val delivered = NotificationSyncOutbox.relay(this@ClipboardSyncEngine.context, event, originId, targets)
                                val groupTargets = state.peers.map { it.id }.filter { it != originId && (targets.isEmpty() || it in targets) }.toSet()
                                val pendingTargets = groupTargets - delivered
                                if (pendingTargets.isNotEmpty()) {
                                    NotificationSyncOutbox.enqueueRelay(this@ClipboardSyncEngine.context, event, pendingTargets)
                                    NotificationSyncOutbox.flush(this@ClipboardSyncEngine.context)
                                }
                                delivered.size
                            } else 0
                            call.respond(ApiNotifEventResponse(status = "accepted", relayed = relayed))
                        } catch (error: Exception) {
                            Log.w(TAG, "Notification event rejected: ${error.message}")
                            call.respond(HttpStatusCode.BadRequest, ApiErrorResponse("Invalid notification event"))
                        }
                    }
                    post("/api/notifications/dismiss") {
                        try {
                            val senderId = call.request.headers["X-ClipShare-Id"].orEmpty()
                            val json = JSONObject(call.receiveText())
                            val key = json.optString("key")
                            val sourceId = json.optString("sourceId")
                            val notificationId = json.optString("notificationId")
                            val revision = json.optLong("revision", 0L)
                            MirroredNotificationStore.dismissFromRemote(
                                context = this@ClipboardSyncEngine.context,
                                key = key,
                                sourceId = sourceId,
                                notificationId = notificationId,
                                revision = revision
                            )
                            if (notificationId.isNotBlank() && (sourceId.isBlank() || sourceId == deviceId)) {
                                ClipShareNotificationListener.instance?.dismissOriginal(notificationId)
                            }
                            if (PairingManager.state.value.role == "admin") {
                                val exclude = senderId
                                CoroutineScope(Dispatchers.IO).launch {
                                    relayNotificationDismiss(json, excludePeerId = exclude)
                                }
                            }
                            call.respond(ApiStatusResponse(status = "ok"))
                        } catch (error: Exception) {
                            call.respond(HttpStatusCode.BadRequest, ApiErrorResponse("Invalid dismiss payload"))
                        }
                    }
                    post("/api/call/action") {
                        if (!NotificationSyncPreferences.enabled(this@ClipboardSyncEngine.context)) {
                            call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Notification sync is off on the phone"))
                            return@post
                        }
                        val requester = call.request.headers["X-ClipShare-Id"].orEmpty()
                        val state = PairingManager.state.value
                        if (!PairingManager.isTrusted(requester) ||
                            (state.role == "member" && requester != state.adminId)) {
                            call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Call control is only accepted from a trusted group device"))
                            return@post
                        }
                        try {
                            val request = JSONObject(call.receiveText())
                            val notificationId = request.optString("notificationId").take(96)
                            val action = request.optString("action")
                            if (notificationId.isBlank() || action !in setOf("answer", "decline", "mute", "unmute", "end")) {
                                call.respond(HttpStatusCode.BadRequest, ApiErrorResponse("Invalid call action"))
                                return@post
                            }
                            val executed = if (notificationId == SimCallMonitor.SYNTHETIC_CALL_ID) {
                                SimCallMonitor.performAction(this@ClipboardSyncEngine.context, notificationId, action)
                            } else {
                                val listener = ClipShareNotificationListener.instance
                                if (listener == null || !NotificationSyncPreferences.listenerAllowed(this@ClipboardSyncEngine.context)) {
                                    call.respond(HttpStatusCode.ServiceUnavailable, ApiErrorResponse("Notification access is unavailable on the phone"))
                                    return@post
                                }
                                if (action == "answer" && android.os.Build.VERSION.SDK_INT >= 34 && !android.provider.Settings.canDrawOverlays(this@ClipboardSyncEngine.context)) {
                                    val process = android.app.ActivityManager.RunningAppProcessInfo()
                                    android.app.ActivityManager.getMyMemoryState(process)
                                    if (process.importance != android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND) {
                                        call.respond(HttpStatusCode.Conflict, ApiErrorResponse("On your phone, open NearBind > Notification sync > Allow remote answering, then enable Display over other apps."))
                                        return@post
                                    }
                                }
                                listener.performCallAction(notificationId, action)
                            }
                            if (!executed) {
                                call.respond(HttpStatusCode.Conflict, ApiErrorResponse(if (action == "answer") "The phone did not confirm answering. The call may have ended, or Android blocked the action." else "This call is no longer active or Android did not expose this action"))
                                return@post
                            }
                            call.respond(ApiStatusResponse(status = if (action == "answer") "action_confirmed" else "action_sent", action = action))
                        } catch (error: Exception) {
                            Log.w(TAG, "Call action request failed: ${error.message}")
                            call.respond(HttpStatusCode.BadRequest, ApiErrorResponse("Invalid call action request"))
                        }
                    }
                    post("/api/call/callback") {
                        val requester = call.request.headers["X-ClipShare-Id"].orEmpty()
                        val state = PairingManager.state.value
                        if (!PairingManager.isTrusted(requester) ||
                            (state.role == "member" && requester != state.adminId)) {
                            call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Callback is only accepted from a trusted group device"))
                            return@post
                        }
                        try {
                            val result = CallbackManager.request(this@ClipboardSyncEngine.context, JSONObject(call.receiveText()))
                            call.respondText(result.json.toString(), ContentType.Application.Json, HttpStatusCode.fromValue(result.http))
                        } catch (error: Exception) {
                            Log.w(TAG, "Callback request failed: ${error.javaClass.simpleName}")
                            call.respond(HttpStatusCode.BadRequest, ApiErrorResponse("The callback request could not be processed. Open NearBind on your phone."))
                        }
                    }
                    get("/api/ping") {
                        call.respond(ApiPingResponse(
                            status = "ok",
                            id = deviceId,
                            name = deviceName,
                            os = "android",
                            port = port.toString()
                        ))
                    }
                    post("/api/pair/request") {
                        try {
                            PairingManager.receiveRequest(JSONObject(call.receiveText()), call.request.local.remoteHost)
                            call.respond(ApiStatusResponse(status = "pending"))
                        } catch (error: Exception) {
                            call.respond(HttpStatusCode.BadRequest, ApiErrorResponse(error.message ?: "Invalid invitation"))
                        }
                    }
                    post("/api/pair/accept") {
                        try {
                            PairingManager.receiveAccept(JSONObject(call.receiveText()), call.request.local.remoteHost)
                            call.respond(ApiStatusResponse(status = "waiting_for_confirmation"))
                        } catch (error: Exception) {
                            call.respond(HttpStatusCode.BadRequest, ApiErrorResponse(error.message ?: "Invalid acceptance"))
                        }
                    }
                    post("/api/pair/finalize") {
                        try {
                            val json = JSONObject(call.receiveText())
                            val headers = call.request.headers.names().associate { it.lowercase() to (call.request.headers[it] ?: "") }
                            PairingManager.finalize(json.getString("requestId"), headers)
                            call.respond(ApiStatusResponse(status = "paired"))
                        } catch (error: Exception) {
                            call.respond(HttpStatusCode.Forbidden, ApiErrorResponse(error.message ?: "Invalid proof"))
                        }
                    }
                    post("/api/pair/revoke") {
                        val id = call.request.headers["X-ClipShare-Id"].orEmpty()
                        PairingManager.receiveRevoke(id)
                        call.respond(ApiStatusResponse(status = "removed"))
                    }
                    post("/api/clipboard") {
                        val payload = call.receive<ClipboardPayload>()
                        if (payload.text.isBlank()) {
                            call.respond(HttpStatusCode.BadRequest, ApiErrorResponse("Clipboard text is empty"))
                            return@post
                        }
                        if (payload.senderId != call.request.headers["X-ClipShare-Id"]) {
                            call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Sender identity mismatch"))
                            return@post
                        }
                        val utf8Bytes = payload.text.toByteArray(Charsets.UTF_8).size
                        if (payload.senderId == deviceId) {
                            call.respond(ClipboardResponse("received", utf8Bytes))
                            return@post
                        }
                        val groupRelay = call.request.headers["X-ClipShare-Group-Relay"] != null
                        val targetId = call.request.headers["X-ClipShare-Target-Id"].orEmpty()
                        val effectiveSenderName = payload.senderName.ifBlank {
                            ClipSyncService.instance?.discoveryManager?.peersList?.value
                                ?.firstOrNull { it.id == payload.senderId }?.name
                                ?: PairingManager.peerFor(payload.senderId)?.name
                                ?: "Network Peer"
                        }
                        if (targetId.isNotEmpty() && targetId != deviceId) {
                            val peer = resolveTargetPeer(targetId)
                            if (PairingManager.state.value.role != "admin" || targetId == payload.senderId || peer == null) {
                                call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Invalid group destination"))
                                return@post
                            }
                            var delivered = false
                            sendTextToPeer(payload.text, peer, deviceId, effectiveSenderName, { delivered = it }, groupRelay = true).join()
                            if (delivered) call.respond(ClipboardResponse("received", utf8Bytes))
                            else call.respond(HttpStatusCode.BadGateway, ApiStatusResponse(status = "failed"))
                            return@post
                        }
                        ClipboardHistoryStore.get(this@ClipboardSyncEngine.context).add(payload.text, effectiveSenderName, received = true)
                        ClipSyncService.instance?.markReceivedClipboard(payload.text)
                        val applied = try {
                            withContext(Dispatchers.Main) {
                                val clip = ClipData.newPlainText("NearBind", payload.text)
                                clipboardManager.setPrimaryClip(clip)
                                true // Android restricts background reads; successful writes do not require readback.
                            }
                        } catch (e: Exception) {
                            Log.e(TAG, "Clipboard apply failed from $effectiveSenderName", e)
                            false
                        }
                        if (!applied) {
                            ClipSyncService.instance?.clearReceivedClipboard(payload.text)
                            Log.i(TAG, "Clipboard retained in local history for foreground Copy")
                        }

                        lastReceivedText = payload.text
                        Log.d(TAG, "[clipboard] applied source=$effectiveSenderName bytes=$utf8Bytes")
                        val preview = payload.text.trim().replace('\n', ' ').take(44)
                        ClipSyncService.instance?.showNotchEvent(
                            "Clipboard · $effectiveSenderName",
                            if (preview.isNotBlank()) preview else "Synced $utf8Bytes bytes",
                            6500L,
                            badge = "CLIP"
                        )
                        if (!_incomingClips.tryEmit(payload)) {
                            Log.w(TAG, "Incoming clipboard event queue is full; source=$effectiveSenderName bytes=$utf8Bytes")
                        }
                        call.respond(ClipboardResponse("received", utf8Bytes))
                        val others = if (!groupRelay && targetId.isEmpty() && PairingManager.state.value.role == "admin") PairingManager.trustedPeers(
                            ClipSyncService.instance?.discoveryManager?.peersList?.value ?: emptyList()
                        ).filter { it.id != payload.senderId } else emptyList()
                        others.forEach { peer -> sendTextToPeer(payload.text, peer, deviceId, effectiveSenderName, {}, groupRelay = true) }
                    }
                    post("/api/upload") {
                        val targetId = call.request.headers["X-ClipShare-Target-Id"].orEmpty()
                        val isRelay = call.request.headers["X-ClipShare-Group-Relay"] != null
                        val sourceId = call.request.headers["X-ClipShare-Id"].orEmpty()
                        if (targetId.isNotEmpty() && targetId != deviceId &&
                            (PairingManager.state.value.role != "admin" || targetId == sourceId || !PairingManager.isTrusted(targetId))) {
                            call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Invalid group destination", status = "failed"))
                            return@post
                        }
                        val transferId = call.request.headers["X-ClipShare-Transfer-Id"]?.trim()
                        if (!transferId.isNullOrEmpty()) {
                            val prev = transferStates.putIfAbsent("$sourceId:$transferId", "PROCESSING")
                            if (prev != null) {
                                if (prev == "PROCESSING") { call.respond(HttpStatusCode.Conflict, ApiStatusResponse(status = "pending")); return@post }
                                val existingFile = prev.removePrefix("COMPLETED:")
                                Log.d(TAG, "Duplicate transfer ignored (transferId=$transferId)")
                                call.respond(ApiStatusResponse(status = "saved", file = existingFile, duplicate = "true"))
                                return@post
                            }
                        }

                        val multipart = call.receiveMultipart()
                        var savedFileName = ""
                        var savedDestFile: File? = null
                        var senderName = call.request.headers["X-ClipShare-Sender-Name"]?.trim().orEmpty()
                        val downloadsDir = File(this@ClipboardSyncEngine.context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: this@ClipboardSyncEngine.context.filesDir, "NearBind")
                        if (!downloadsDir.exists()) downloadsDir.mkdirs()

                        try {
                            multipart.forEachPart { part ->
                                if (part is PartData.FormItem && part.name == "senderName") {
                                    val candidate = part.value.trim()
                                    if (candidate.isNotEmpty()) senderName = candidate
                                } else if (part is PartData.FileItem) {
                                    val originalName = IncomingFiles.safeName(part.originalFileName ?: "clipshare_received_file")
                                    val staged = part.streamProvider().use { input ->
                                        IncomingFiles.stage(input, this@ClipboardSyncEngine.context.cacheDir)
                                    }
                                    val destFile = try { IncomingFiles.save(staged, downloadsDir, originalName) }
                                        finally { staged.delete() }
                                    savedFileName = destFile.name
                                    savedDestFile = destFile
                                    android.media.MediaScannerConnection.scanFile(
                                        this@ClipboardSyncEngine.context,
                                        arrayOf(destFile.absolutePath),
                                        null,
                                        null
                                    )
                                }
                                part.dispose()
                            }
                            if (savedFileName.isNotEmpty() && savedDestFile != null) {
                                if (targetId.isNotEmpty() && targetId != deviceId) {
                                    val target = resolveTargetPeer(targetId)
                                    val relayed = target != null && relayGroupFile(savedDestFile!!, savedFileName, senderName, sourceId, deviceId, target, transferId.orEmpty(), false)
                                    savedDestFile!!.delete()
                                    if (relayed) call.respond(ApiStatusResponse(status = "saved", relayed = true))
                                    else call.respond(HttpStatusCode.BadGateway, ApiStatusResponse(status = "failed"))
                                    return@post
                                }
                                if (!transferId.isNullOrEmpty()) {
                                    transferStates["$sourceId:$transferId"] = "COMPLETED:$savedFileName"
                                }
                                val publicUri = DownloadPublisher.publish(this@ClipboardSyncEngine.context, savedDestFile!!)
                                val displaySender = senderName.ifBlank {
                                    call.request.headers["X-ClipShare-Origin-Name"]?.trim().orEmpty()
                                }
                                FileHistoryStore.getInstance(this@ClipboardSyncEngine.context).addRecord(
                                    fileName = savedFileName,
                                    direction = "RECEIVED",
                                    peerName = displaySender,
                                    filePath = savedDestFile!!.absolutePath,
                                    uriString = publicUri?.toString(),
                                    byteCount = savedDestFile!!.length(),
                                    statusMessage = if (displaySender.isNotEmpty()) "From $displaySender" else "Saved in Downloads"
                                )
                                _incomingFiles.tryEmit(savedFileName)
                                if (!isRelay && targetId.isEmpty() && PairingManager.state.value.role == "admin" && sourceId.isNotBlank()) {
                                    relayGroupFile(savedDestFile!!, savedFileName, displaySender, sourceId, deviceId, null, transferId.orEmpty(), false)
                                }
                                val ext = savedFileName.substringAfterLast('.', "").lowercase()
                                val badge = when {
                                    ext in setOf("jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp") -> "IMG"
                                    ext == "pdf" -> "PDF"
                                    else -> "FILE"
                                }
                                val label = when (badge) {
                                    "IMG" -> "Photo received"
                                    "PDF" -> "PDF received"
                                    else -> "File received"
                                }
                                val sub = if (displaySender.isNotEmpty()) "$savedFileName · from $displaySender" else "$savedFileName · Downloads"
                                ClipSyncService.instance?.showNotchEvent(label, sub, 5200L, badge = badge)
                                call.respond(ApiStatusResponse(status = "saved", file = savedFileName))
                            } else {
                                if (!transferId.isNullOrEmpty()) transferStates.remove("$sourceId:$transferId")
                                call.respond(HttpStatusCode.BadRequest, ApiStatusResponse(status = "failed"))
                            }
                        } catch (e: Exception) {
                            Log.w(TAG, "Incoming file rejected: ${e.message}")
                            if (!transferId.isNullOrEmpty()) transferStates.remove("$sourceId:$transferId")
                            call.respond(HttpStatusCode.BadRequest, ApiStatusResponse(status = "failed", error = e.message))
                        }
                    }
                    post("/api/upload-screenshot") {
                        val targetId = call.request.headers["X-ClipShare-Target-Id"].orEmpty()
                        val isRelay = call.request.headers["X-ClipShare-Group-Relay"] != null
                        val sourceId = call.request.headers["X-ClipShare-Id"].orEmpty()
                        val transferId = call.request.headers["X-ClipShare-Transfer-Id"].orEmpty()
                        if (targetId.isNotEmpty() && targetId != deviceId &&
                            (PairingManager.state.value.role != "admin" || targetId == sourceId || !PairingManager.isTrusted(targetId))) {
                            call.respond(HttpStatusCode.Forbidden, ApiErrorResponse("Invalid group destination", status = "failed"))
                            return@post
                        }
                        if (transferId.isNotBlank()) {
                            val previous = transferStates.putIfAbsent("$sourceId:$transferId", "PROCESSING")
                            if (previous != null) {
                                if (previous == "PROCESSING") call.respond(HttpStatusCode.Conflict, ApiStatusResponse(status = "pending"))
                                else call.respond(ApiStatusResponse(status = "saved", duplicate = "true"))
                                return@post
                            }
                        }
                        val multipart = call.receiveMultipart()
                        var tempFile: File? = null
                        var fileName = "screenshot.png"
                        var senderName = "Phone"

                        var contentHash = ""
                        multipart.forEachPart { part ->
                            when (part) {
                                is PartData.FormItem -> {
                                    when (part.name) {
                                        "senderName" -> senderName = part.value
                                        "contentHash" -> contentHash = part.value
                                    }
                                }
                                is PartData.FileItem -> {
                                    fileName = IncomingFiles.safeName(part.originalFileName ?: "screenshot_${System.currentTimeMillis()}.png")
                                    tempFile = part.streamProvider().use { input ->
                                        IncomingFiles.stage(input, this@ClipboardSyncEngine.context.cacheDir)
                                    }
                                }
                                else -> {}
                            }
                            part.dispose()
                        }

                        if (tempFile != null && tempFile!!.exists()) {
                            if (targetId.isNotEmpty() && targetId != deviceId) {
                                val target = resolveTargetPeer(targetId)
                                val relayed = target != null && relayGroupFile(tempFile!!, fileName, senderName, sourceId, deviceId, target, transferId, true)
                                tempFile!!.delete()
                                if (transferId.isNotBlank()) transferStates["$sourceId:$transferId"] = "COMPLETED:$fileName"
                                if (relayed) call.respond(ApiStatusResponse(status = "saved", relayed = true))
                                else call.respond(HttpStatusCode.BadGateway, ApiStatusResponse(status = "failed"))
                                return@post
                            }
                            if (!isRelay && targetId.isEmpty() && PairingManager.state.value.role == "admin" && sourceId.isNotBlank()) {
                                relayGroupFile(tempFile!!, fileName, senderName, sourceId, deviceId, null, transferId, true)
                            }
                            if (transferId.isNotBlank()) transferStates["$sourceId:$transferId"] = "COMPLETED:$fileName"
                            ClipSyncService.instance?.showIncomingScreenshotNotification(senderName, fileName, tempFile!!.absolutePath, contentHash, sourceId)
                            call.respond(ApiStatusResponse(status = "pending", file = fileName))
                        } else {
                            if (transferId.isNotBlank()) transferStates.remove("$sourceId:$transferId")
                            call.respond(HttpStatusCode.BadRequest, ApiStatusResponse(status = "failed"))
                        }
                    }
                    post("/api/ring") {
                        try {
                            val senderId = call.request.headers["X-ClipShare-Id"].orEmpty()
                            val senderName = call.request.headers["X-ClipShare-Origin-Name"]?.takeIf { it.isNotBlank() }
                                ?: ClipSyncService.instance?.discoveryManager?.peersList?.value?.firstOrNull { it.id == senderId }?.name
                                ?: PairingManager.peerFor(senderId)?.name
                                ?: "Nearby Device"
                            stopActiveRingAlert()
                            val ctx = this@ClipboardSyncEngine.context
                            val am = ctx.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                            try { am.ringerMode = android.media.AudioManager.RINGER_MODE_NORMAL } catch (_: Exception) {}
                            val maxVol = am.getStreamMaxVolume(android.media.AudioManager.STREAM_ALARM)
                            try { am.setStreamVolume(android.media.AudioManager.STREAM_ALARM, maxVol, 0) } catch (_: Exception) {}

                            val toneGen = android.media.ToneGenerator(android.media.AudioManager.STREAM_ALARM, 100)
                            activeRingTone = toneGen
                            toneGen.startTone(android.media.ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD, 8000)

                            val vibrator = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                                (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? android.os.VibratorManager)?.defaultVibrator
                            } else {
                                @Suppress("DEPRECATION")
                                ctx.getSystemService(Context.VIBRATOR_SERVICE) as? android.os.Vibrator
                            }
                            activeRingVibrator = vibrator
                            vibrator?.let { v ->
                                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                                    v.vibrate(android.os.VibrationEffect.createWaveform(longArrayOf(0, 400, 200, 400, 200), 0))
                                } else {
                                    @Suppress("DEPRECATION")
                                    v.vibrate(longArrayOf(0, 400, 200, 400, 200), 0)
                                }
                            }

                            ClipSyncService.instance?.showNotchEvent(
                                "Find My Device · $senderName",
                                "Ringing now · Tap Silence to stop",
                                8000L,
                                badge = "RING",
                                actionKind = "ring"
                            )

                            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                                if (activeRingTone === toneGen) stopActiveRingAlert()
                            }, 8000)

                            call.respond(ApiStatusResponse(status = "ringing"))
                        } catch (e: Exception) {
                            call.respond(HttpStatusCode.InternalServerError, ApiStatusResponse(status = "failed", error = e.message ?: ""))
                        }
                    }
                }
            }.start(wait = false)
        } catch (e: Exception) {
            Log.e(TAG, "Error starting server: ${e.message}")
        }
    }

    fun stop() {
        stopActiveRingAlert()
        server?.stop(1000, 2000)
        httpClient.close()
    }

    fun sendTextToPeer(
        text: String,
        peer: DevicePeer,
        deviceId: String,
        deviceName: String,
        onComplete: (Boolean) -> Unit,
        groupRelay: Boolean = false,
        groupTargetId: String = "",
        broadcastToGroup: Boolean = false
    ): Job {
        return CoroutineScope(Dispatchers.IO).launch {
            try {
                val payload = ClipboardPayload(
                    text = text,
                    senderId = deviceId,
                    senderName = deviceName
                )
                val response: ClipboardResponse = httpClient.post("http://${PairingManager.formatUrlHost(peer.host)}:${peer.port}/api/clipboard") {
                    PairingManager.sign(peer.id, "POST", "/api/clipboard").forEach { (name, value) -> header(name, value) }
                    if (groupRelay) header("X-ClipShare-Group-Relay", deviceId)
                    if (!broadcastToGroup && (!groupRelay || groupTargetId.isNotEmpty())) header("X-ClipShare-Target-Id", directDestination(peer.id, groupTargetId))
                    contentType(ContentType.Application.Json)
                    setBody(payload)
                }.body()
                onComplete(response.status == "received")
            } catch (e: Exception) {
                onComplete(false)
            }
        }
    }

    private fun streamMultipartFileUpload(
        peer: DevicePeer,
        route: String,
        fileName: String,
        senderName: String,
        transferId: String,
        fileLength: Long,
        openInput: () -> java.io.InputStream?,
        groupTargetId: String = "",
        groupRelayDeviceId: String = "",
        onProgress: (Long, Long) -> Unit = { _, _ -> }
    ): Boolean {
        val boundary = "Boundary-${UUID.randomUUID()}"
        val safeName = IncomingFiles.safeName(fileName)
        val headerBytes = buildString {
            append("--").append(boundary).append("\r\n")
            append("Content-Disposition: form-data; name=\"transferId\"\r\n\r\n").append(transferId).append("\r\n")
            append("--").append(boundary).append("\r\n")
            append("Content-Disposition: form-data; name=\"senderName\"\r\n\r\n").append(senderName).append("\r\n")
            append("--").append(boundary).append("\r\n")
            append("Content-Disposition: form-data; name=\"file\"; filename=\"").append(safeName).append("\"\r\n")
            append("Content-Type: application/octet-stream\r\n\r\n")
        }.toByteArray(Charsets.UTF_8)
        val footerBytes = "\r\n--$boundary--\r\n".toByteArray(Charsets.UTF_8)

        val url = URL("http://${PairingManager.formatUrlHost(peer.host)}:${peer.port}$route")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 10000
            readTimeout = 600000
            doOutput = true
            if (fileLength > 0) {
                setFixedLengthStreamingMode(headerBytes.size.toLong() + fileLength + footerBytes.size.toLong())
            } else {
                setChunkedStreamingMode(64 * 1024)
            }
        }
        try {
            conn.setRequestProperty("Content-Type", "multipart/form-data; boundary=$boundary")
            conn.setRequestProperty("X-ClipShare-Transfer-Id", transferId)
            conn.setRequestProperty("X-ClipShare-Sender-Name", senderName)
            conn.setRequestProperty("X-ClipShare-File-Name", safeName)
            if (groupTargetId.isNotEmpty()) conn.setRequestProperty("X-ClipShare-Target-Id", groupTargetId)
            if (groupRelayDeviceId.isNotEmpty()) conn.setRequestProperty("X-ClipShare-Group-Relay", groupRelayDeviceId)
            PairingManager.sign(peer.id, "POST", route).forEach { (k, v) -> conn.setRequestProperty(k, v) }

            conn.outputStream.use { out ->
                out.write(headerBytes)
                val input = openInput() ?: throw IllegalStateException("Could not open file stream")
                input.use { stream ->
                    val buf = ByteArray(64 * 1024)
                    var sent = 0L; var reportedAt = 0L
                    onProgress(0L, fileLength)
                    while (true) {
                        val n = stream.read(buf)
                        if (n < 0) break
                        out.write(buf, 0, n)
                        sent += n
                        val now = android.os.SystemClock.elapsedRealtime()
                        if (now - reportedAt >= 100L || sent == fileLength) { onProgress(sent, fileLength); reportedAt = now }
                    }
                    onProgress(sent, fileLength)
                }
                out.write(footerBytes)
                out.flush()
            }
            val status = conn.responseCode
            val bodyText = (if (status in 200..299) conn.inputStream else conn.errorStream)
                ?.bufferedReader()?.use { it.readText() }.orEmpty()
            return status in 200..299 && (bodyText.contains("\"saved\"") || bodyText.contains("\"pending\"") || bodyText.isEmpty())
        } finally {
            conn.disconnect()
        }
    }

    fun sendFileToPeer(
        uri: Uri,
        peer: DevicePeer,
        transferId: String = UUID.randomUUID().toString(),
        onComplete: (Boolean, String) -> Unit,
        groupTargetId: String = ""
    ): Job {
        return CoroutineScope(Dispatchers.IO).launch {
            try {
                var fileName = "file"
                var fileSize = -1L
                context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (cursor.moveToFirst()) {
                        if (nameIndex >= 0) fileName = cursor.getString(nameIndex) ?: fileName
                        if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) fileSize = cursor.getLong(sizeIndex)
                    }
                }
                if (fileSize <= 0L) {
                    fileSize = context.contentResolver.openAssetFileDescriptor(uri, "r")?.use { it.length } ?: -1L
                }

                SendProgressStore.update(SendProgress(transferId, fileName, peer.name, "Sending", total = fileSize))
                val saved = streamMultipartFileUpload(
                    peer = peer,
                    route = "/api/upload",
                    fileName = fileName,
                    senderName = localDeviceName,
                    transferId = transferId,
                    fileLength = fileSize,
                    openInput = { context.contentResolver.openInputStream(uri) },
                    groupTargetId = directDestination(peer.id, groupTargetId),
                    onProgress = { bytes, total -> SendProgressStore.update(SendProgress(transferId, fileName, peer.name,
                        if (total > 0 && bytes >= total) "Finishing" else "Sending", bytes, total)) }
                )
                SendProgressStore.update(SendProgress(transferId, fileName, peer.name, if (saved) "Sent" else "Failed", fileSize.coerceAtLeast(0L), fileSize))
                if (saved) {
                    FileHistoryStore.getInstance(context).addRecord(
                        fileName = fileName,
                        direction = "SENT",
                        peerName = peer.name,
                        uriString = uri.toString(),
                        byteCount = fileSize.coerceAtLeast(0L),
                        statusMessage = "Sent to ${peer.name}"
                    )
                }
                onComplete(saved, fileName)
            } catch (e: Exception) {
                SendProgressStore.update(SendProgress(transferId, "File", peer.name, "Failed"))
                onComplete(false, e.message ?: "Failed sending file")
            }
        }
    }

    private suspend fun relayGroupFile(file: File, fileName: String, senderName: String, senderId: String, deviceId: String,
                                       selected: DevicePeer?, transferId: String, screenshot: Boolean): Boolean {
        if (PairingManager.state.value.role != "admin" || !PairingManager.isTrusted(senderId)) return false
        val peers = selected?.let { listOf(it) } ?: PairingManager.trustedPeers(
            ClipSyncService.instance?.discoveryManager?.peersList?.value.orEmpty())
            .filter { it.id != senderId }.distinctBy { it.id }
        val route = if (screenshot) "/api/upload-screenshot" else "/api/upload"
        val tid = transferId.ifBlank { UUID.randomUUID().toString() }
        val results = coroutineScope { peers.map { peer -> async(Dispatchers.IO) {
            try {
                streamMultipartFileUpload(
                    peer = peer,
                    route = route,
                    fileName = fileName,
                    senderName = senderName,
                    transferId = tid,
                    fileLength = file.length(),
                    openInput = { file.inputStream() },
                    groupRelayDeviceId = deviceId
                )
            } catch (error: Exception) { Log.w(TAG, "Group relay to ${peer.id} failed: ${error.message}"); false }
        } } }
        return results.isNotEmpty() && results.all { it.await() }
    }

    fun sendScreenshotToPeer(
        uri: Uri,
        peer: DevicePeer,
        deviceName: String,
        transferId: String = UUID.randomUUID().toString(),
        groupTargetId: String = "",
        onComplete: (Boolean, String) -> Unit
    ) {
        CoroutineScope(Dispatchers.IO).launch {
            try {
                var fileName = "screenshot.png"
                context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (cursor.moveToFirst() && nameIndex >= 0) {
                        fileName = cursor.getString(nameIndex)
                    }
                }

                val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                if (bytes == null) {
                    onComplete(false, "Could not read screenshot")
                    return@launch
                }

                val httpResponse = httpClient.post("http://${PairingManager.formatUrlHost(peer.host)}:${peer.port}/api/upload-screenshot") {
                    PairingManager.sign(peer.id, "POST", "/api/upload-screenshot").forEach { (name, value) -> header(name, value) }
                    header("X-ClipShare-Transfer-Id", transferId)
                    if (groupTargetId.isNotEmpty()) header("X-ClipShare-Target-Id", groupTargetId)
                    setBody(MultiPartFormDataContent(
                        formData {
                            append("senderName", deviceName)
                            append("transferId", transferId)
                            append("file", bytes, Headers.build {
                                append(HttpHeaders.ContentDisposition, "filename=\"$fileName\"")
                            })
                        }
                    ))
                }
                val bodyText = httpResponse.bodyAsText()
                val pending = httpResponse.status.isSuccess() && (bodyText.contains("\"pending\"") || bodyText.contains("\"saved\""))
                if (pending) {
                    FileHistoryStore.getInstance(context).addRecord(
                        fileName = fileName,
                        direction = "SENT",
                        peerName = peer.name,
                        uriString = uri.toString(),
                        byteCount = bytes.size.toLong(),
                        statusMessage = "Screenshot sent to ${peer.name}"
                    )
                }
                onComplete(pending, fileName)
            } catch (e: Exception) {
                onComplete(false, e.message ?: "Failed sending screenshot")
            }
        }
    }

    suspend fun fetchGroupDevices(admin: DevicePeer): List<GroupDeviceInfo> = withContext(Dispatchers.IO) {
        val url = URL("http://${PairingManager.formatUrlHost(admin.host)}:${admin.port}/api/group/devices")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            connectTimeout = 2500
            readTimeout = 2500
        }
        try {
            PairingManager.sign(admin.id, "GET", "/api/group/devices").forEach { (k, v) -> conn.setRequestProperty(k, v) }
            if (conn.responseCode !in 200..299) return@withContext emptyList()
            val arr = JSONArray(conn.inputStream.bufferedReader().use { it.readText() })
            (0 until arr.length()).map { idx ->
                val obj = arr.getJSONObject(idx)
                GroupDeviceInfo(
                    id = obj.optString("id"),
                    name = obj.optString("name", "Device"),
                    os = obj.optString("os", "device"),
                    online = obj.optBoolean("online", false)
                )
            }
        } finally {
            conn.disconnect()
        }
    }

    suspend fun pingPeer(peer: DevicePeer, targetId: String = ""): Boolean = withContext(Dispatchers.IO) {
        val url = URL("http://${PairingManager.formatUrlHost(peer.host)}:${peer.port}/api/ring")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 2500
            readTimeout = 2500
            doOutput = true
        }
        try {
            PairingManager.sign(peer.id, "POST", "/api/ring").forEach { (k, v) -> conn.setRequestProperty(k, v) }
            if (targetId.isNotBlank() && targetId != peer.id) {
                conn.setRequestProperty("X-ClipShare-Target-Id", targetId)
            }
            conn.outputStream.use { it.write("{}".toByteArray()) }
            conn.responseCode in 200..299
        } catch (_: Exception) {
            false
        } finally {
            conn.disconnect()
        }
    }

    suspend fun sendCallAction(
        sourceId: String,
        notificationId: String,
        action: String,
        via: DevicePeer
    ): Pair<Boolean, String?> = withContext(Dispatchers.IO) {
        val path = "/api/call/action"
        val url = URL("http://${PairingManager.formatUrlHost(via.host)}:${via.port}$path")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 3000
            readTimeout = 6000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
        }
        try {
            PairingManager.sign(via.id, "POST", path).forEach { (k, v) -> conn.setRequestProperty(k, v) }
            if (sourceId.isNotBlank() && sourceId != via.id) {
                conn.setRequestProperty("X-ClipShare-Target-Id", sourceId)
            }
            val body = JSONObject()
                .put("notificationId", notificationId)
                .put("action", action)
                .toString()
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            val code = conn.responseCode
            val text = (if (code in 200..299) conn.inputStream else conn.errorStream)
                ?.bufferedReader()?.use { it.readText() }.orEmpty()
            val json = runCatching { JSONObject(text.ifBlank { "{}" }) }.getOrDefault(JSONObject())
            if (code in 200..299) true to null
            else false to json.optString("error").ifBlank { "Call action failed ($code)" }
        } catch (error: Exception) {
            false to (error.message ?: "Unable to reach device")
        } finally {
            conn.disconnect()
        }
    }

    suspend fun propagateNotificationDismiss(item: MirroredNotificationItem, via: DevicePeer): Boolean = withContext(Dispatchers.IO) {
        val path = "/api/notifications/dismiss"
        val url = URL("http://${PairingManager.formatUrlHost(via.host)}:${via.port}$path")
        val conn = (url.openConnection() as HttpURLConnection).apply {
            requestMethod = "POST"
            connectTimeout = 2500
            readTimeout = 3000
            doOutput = true
            setRequestProperty("Content-Type", "application/json")
        }
        try {
            PairingManager.sign(via.id, "POST", path).forEach { (k, v) -> conn.setRequestProperty(k, v) }
            val body = JSONObject()
                .put("key", item.key)
                .put("sourceId", item.sourceId)
                .put("notificationId", item.notificationId)
                .put("revision", item.revision)
                .toString()
            conn.outputStream.use { it.write(body.toByteArray(Charsets.UTF_8)) }
            conn.responseCode in 200..299
        } catch (_: Exception) {
            false
        } finally {
            conn.disconnect()
        }
    }

    private suspend fun relayNotificationDismiss(bodyJson: JSONObject, excludePeerId: String) = withContext(Dispatchers.IO) {
        val peers = PairingManager.trustedPeers(
            ClipSyncService.instance?.discoveryManager?.peersList?.value.orEmpty()
        ).filter { it.id != excludePeerId }
        val payloadBytes = bodyJson.toString().toByteArray(Charsets.UTF_8)
        for (peer in peers) {
            runCatching {
                val url = URL("http://${PairingManager.formatUrlHost(peer.host)}:${peer.port}/api/notifications/dismiss")
                val conn = (url.openConnection() as HttpURLConnection).apply {
                    requestMethod = "POST"
                    connectTimeout = 2000
                    readTimeout = 2500
                    doOutput = true
                    setRequestProperty("Content-Type", "application/json")
                }
                try {
                    PairingManager.sign(peer.id, "POST", "/api/notifications/dismiss").forEach { (k, v) -> conn.setRequestProperty(k, v) }
                    conn.outputStream.use { it.write(payloadBytes) }
                    conn.responseCode
                } finally {
                    conn.disconnect()
                }
            }
        }
    }
}
