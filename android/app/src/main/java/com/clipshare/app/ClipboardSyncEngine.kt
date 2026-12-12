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
import io.ktor.server.request.path
import io.ktor.server.request.httpMethod
import io.ktor.server.response.respond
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
                        call.respond(HttpStatusCode.Forbidden, mapOf("error" to "Device is not paired"))
                        finish()
                    }
                }
                routing {
                    get("/api/group/devices") {
                        if (PairingManager.state.value.role != "admin") {
                            call.respond(HttpStatusCode.Conflict, mapOf("error" to "Group directory is available from the admin"))
                            return@get
                        }
                        val live = ClipSyncService.instance?.discoveryManager?.peersList?.value.orEmpty().associateBy { it.id }
                        val members = mutableListOf(mapOf("id" to deviceId, "name" to deviceName, "os" to "android", "online" to true))
                        PairingManager.state.value.peers.forEach { member ->
                            val found = live[member.id]
                            members.add(mapOf("id" to member.id, "name" to (found?.name ?: member.name),
                                "os" to (found?.os ?: "device"), "online" to (found != null)))
                        }
                        call.respond(members)
                    }
                    post("/api/notifications/event") {
                        try {
                            val rawBody = call.receiveText()
                            val authenticatedSender = call.request.headers["X-ClipShare-Id"].orEmpty()
                            val payloadSignature = call.request.headers["X-ClipShare-Content-Signature"].orEmpty()
                            if (!PairingManager.verifyPayload(authenticatedSender, payloadSignature, rawBody.toByteArray(Charsets.UTF_8))) {
                                call.respond(HttpStatusCode.Forbidden, mapOf("error" to "Notification content proof is invalid"))
                                return@post
                            }
                            val event = JSONObject(rawBody)
                            val originId = event.optString("originDeviceId")
                            val role = PairingManager.state.value.role
                            val state = PairingManager.state.value
                            if (originId.isBlank() || !PairingManager.isTrusted(authenticatedSender) ||
                                (role == "admin" && originId != authenticatedSender) ||
                                (role == "member" && authenticatedSender != state.adminId)) {
                                call.respond(HttpStatusCode.Forbidden, mapOf("error" to "Notification source is not authorized for this group"))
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
                            call.respond(mapOf("status" to "accepted", "relayed" to relayed))
                        } catch (error: Exception) {
                            Log.w(TAG, "Notification event rejected: ${error.message}")
                            call.respond(HttpStatusCode.BadRequest, mapOf("error" to "Invalid notification event"))
                        }
                    }
                    post("/api/call/action") {
                        val requester = call.request.headers["X-ClipShare-Id"].orEmpty()
                        val state = PairingManager.state.value
                        if (!PairingManager.isTrusted(requester) ||
                            (state.role == "member" && requester != state.adminId)) {
                            call.respond(HttpStatusCode.Forbidden, mapOf("error" to "Call control is only accepted from a trusted group device"))
                            return@post
                        }
                        try {
                            val request = JSONObject(call.receiveText())
                            val notificationId = request.optString("notificationId").take(96)
                            val action = request.optString("action")
                            if (notificationId.isBlank() || action !in setOf("answer", "decline", "mute", "unmute", "end")) {
                                call.respond(HttpStatusCode.BadRequest, mapOf("error" to "Invalid call action"))
                                return@post
                            }
                            val listener = ClipShareNotificationListener.instance
                            if (listener == null || !NotificationSyncPreferences.listenerAllowed(this@ClipboardSyncEngine.context)) {
                                call.respond(HttpStatusCode.ServiceUnavailable, mapOf("error" to "Notification access is unavailable on the phone"))
                                return@post
                            }
                            if (action == "answer" && android.os.Build.VERSION.SDK_INT >= 34 && !android.provider.Settings.canDrawOverlays(this@ClipboardSyncEngine.context)) {
                                val process = android.app.ActivityManager.RunningAppProcessInfo()
                                android.app.ActivityManager.getMyMemoryState(process)
                                if (process.importance != android.app.ActivityManager.RunningAppProcessInfo.IMPORTANCE_FOREGROUND) {
                                    call.respond(HttpStatusCode.Conflict, mapOf("error" to "On your phone, open ClipShare > Notification sync > Allow remote answering, then enable Display over other apps."))
                                    return@post
                                }
                            }
                            val executed = listener.performCallAction(notificationId, action)
                            if (!executed) {
                                call.respond(HttpStatusCode.Conflict, mapOf("error" to if (action == "answer") "The phone did not confirm answering. The call may have ended, or Android blocked the action." else "This call is no longer active or Android did not expose this action"))
                                return@post
                            }
                            call.respond(mapOf("status" to if (action == "answer") "action_confirmed" else "action_sent", "action" to action))
                        } catch (error: Exception) {
                            Log.w(TAG, "Call action request failed: ${error.message}")
                            call.respond(HttpStatusCode.BadRequest, mapOf("error" to "Invalid call action request"))
                        }
                    }
                    get("/api/ping") {
                        call.respond(mapOf(
                            "status" to "ok",
                            "id" to deviceId,
                            "name" to deviceName,
                            "os" to "android",
                            "port" to port.toString()
                        ))
                    }
                    post("/api/pair/request") {
                        try {
                            PairingManager.receiveRequest(JSONObject(call.receiveText()), call.request.local.remoteHost)
                            call.respond(mapOf("status" to "pending"))
                        } catch (error: Exception) {
                            call.respond(HttpStatusCode.BadRequest, mapOf("error" to (error.message ?: "Invalid invitation")))
                        }
                    }
                    post("/api/pair/accept") {
                        try {
                            PairingManager.receiveAccept(JSONObject(call.receiveText()), call.request.local.remoteHost)
                            call.respond(mapOf("status" to "waiting_for_confirmation"))
                        } catch (error: Exception) {
                            call.respond(HttpStatusCode.BadRequest, mapOf("error" to (error.message ?: "Invalid acceptance")))
                        }
                    }
                    post("/api/pair/finalize") {
                        try {
                            val json = JSONObject(call.receiveText())
                            val headers = call.request.headers.names().associate { it.lowercase() to (call.request.headers[it] ?: "") }
                            PairingManager.finalize(json.getString("requestId"), headers)
                            call.respond(mapOf("status" to "paired"))
                        } catch (error: Exception) {
                            call.respond(HttpStatusCode.Forbidden, mapOf("error" to (error.message ?: "Invalid proof")))
                        }
                    }
                    post("/api/pair/revoke") {
                        val id = call.request.headers["X-ClipShare-Id"].orEmpty()
                        PairingManager.receiveRevoke(id)
                        call.respond(mapOf("status" to "removed"))
                    }
                    post("/api/clipboard") {
                        val payload = call.receive<ClipboardPayload>()
                        if (payload.text.isBlank()) {
                            call.respond(HttpStatusCode.BadRequest, mapOf("error" to "Clipboard text is empty"))
                            return@post
                        }
                        if (payload.senderId != call.request.headers["X-ClipShare-Id"]) {
                            call.respond(HttpStatusCode.Forbidden, mapOf("error" to "Sender identity mismatch"))
                            return@post
                        }
                        val utf8Bytes = payload.text.toByteArray(Charsets.UTF_8).size
                        if (payload.senderId == deviceId) {
                            call.respond(ClipboardResponse("received", utf8Bytes))
                            return@post
                        }
                        val groupRelay = call.request.headers["X-ClipShare-Group-Relay"] != null
                        val targetId = call.request.headers["X-ClipShare-Target-Id"].orEmpty()
                        if (targetId.isNotEmpty() && targetId != deviceId) {
                            val peer = ClipSyncService.instance?.discoveryManager?.peersList?.value
                                ?.firstOrNull { it.id == targetId && PairingManager.isTrusted(it.id) }
                            if (PairingManager.state.value.role != "admin" || targetId == payload.senderId || peer == null) {
                                call.respond(HttpStatusCode.Forbidden, mapOf("error" to "Invalid group destination"))
                                return@post
                            }
                            var delivered = false
                            sendTextToPeer(payload.text, peer, deviceId, deviceName, { delivered = it }, groupRelay = true).join()
                            if (delivered) call.respond(ClipboardResponse("received", payload.text.toByteArray().size))
                            else call.respond(HttpStatusCode.BadGateway, mapOf("status" to "failed"))
                            return@post
                        }
                        ClipSyncService.instance?.markReceivedClipboard(payload.text)
                        val applied = try {
                            withContext(Dispatchers.Main) {
                                val clip = ClipData.newPlainText("ClipShare", payload.text)
                                clipboardManager.setPrimaryClip(clip)
                                clipboardManager.primaryClip?.getItemAt(0)?.coerceToText(this@ClipboardSyncEngine.context)?.toString() == payload.text
                            }
                        } catch (e: Exception) {
                            Log.e(TAG, "Clipboard apply failed from ${payload.senderName}", e)
                            false
                        }
                        if (!applied) {
                            ClipSyncService.instance?.clearReceivedClipboard(payload.text)
                            call.respond(HttpStatusCode.InternalServerError, mapOf("status" to "error", "error" to "clipboard_write_failed"))
                            return@post
                        }

                        lastReceivedText = payload.text
                        Log.d(TAG, "[clipboard] applied source=${payload.senderName} bytes=$utf8Bytes")
                        // Incoming clipboard updates should use the persistent ClipShare
                        // capsule as their only app-owned feedback surface.
                        ClipSyncService.instance?.showNotchEvent(
                            "Clipboard received",
                            "From ${payload.senderName}",
                            7000L
                        )
                        if (!_incomingClips.tryEmit(payload)) {
                            Log.w(TAG, "Incoming clipboard event queue is full; source=${payload.senderName} bytes=$utf8Bytes")
                        }
                        call.respond(ClipboardResponse("received", utf8Bytes))
                        // Every trusted member can relay to the rest of the group;
                        // the admin role controls invitations, not synchronization.
                        val others = if (!groupRelay && targetId.isEmpty() && PairingManager.state.value.role == "admin") PairingManager.trustedPeers(
                            ClipSyncService.instance?.discoveryManager?.peersList?.value ?: emptyList()
                        ).filter { it.id != payload.senderId } else emptyList()
                        others.forEach { peer -> sendTextToPeer(payload.text, peer, deviceId, deviceName, {}, groupRelay = true) }
                    }
                    post("/api/upload") {
                        val targetId = call.request.headers["X-ClipShare-Target-Id"].orEmpty()
                        val isRelay = call.request.headers["X-ClipShare-Group-Relay"] != null
                        val sourceId = call.request.headers["X-ClipShare-Id"].orEmpty()
                        if (targetId.isNotEmpty() && targetId != deviceId &&
                            (PairingManager.state.value.role != "admin" || targetId == sourceId || !PairingManager.isTrusted(targetId))) {
                            call.respond(HttpStatusCode.Forbidden, mapOf("status" to "failed", "error" to "Invalid group destination"))
                            return@post
                        }
                        val transferId = call.request.headers["X-ClipShare-Transfer-Id"]?.trim()
                        if (!transferId.isNullOrEmpty()) {
                            val prev = transferStates.putIfAbsent(transferId, "PROCESSING")
                            if (prev != null) {
                                val existingFile = prev.removePrefix("COMPLETED:")
                                Log.d(TAG, "Duplicate transfer ignored (transferId=$transferId)")
                                call.respond(mapOf("status" to "saved", "file" to existingFile, "duplicate" to "true"))
                                return@post
                            }
                        }

                        val multipart = call.receiveMultipart()
                        var savedFileName = ""
                        var savedDestFile: File? = null
                        var senderName = call.request.headers["X-ClipShare-Sender-Name"]?.trim().orEmpty()
                        val downloadsDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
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
                                    val target = ClipSyncService.instance?.discoveryManager?.peersList?.value?.firstOrNull { it.id == targetId }
                                    val relayed = target != null && relayGroupFile(savedDestFile!!, savedFileName, senderName, sourceId, deviceId, target, transferId.orEmpty(), false)
                                    savedDestFile!!.delete()
                                    call.respond(if (relayed) mapOf("status" to "saved", "relayed" to true)
                                        else HttpStatusCode.BadGateway to mapOf("status" to "failed"))
                                    return@post
                                }
                                if (!transferId.isNullOrEmpty()) {
                                    transferStates[transferId] = "COMPLETED:$savedFileName"
                                }
                                FileHistoryStore.getInstance(this@ClipboardSyncEngine.context).addRecord(
                                    fileName = savedFileName,
                                    direction = "RECEIVED",
                                    peerName = senderName,
                                    filePath = savedDestFile!!.absolutePath,
                                    byteCount = savedDestFile!!.length(),
                                    statusMessage = if (senderName.isNotEmpty()) "From $senderName" else "Saved in Downloads"
                                )
                                _incomingFiles.tryEmit(savedFileName)
                                if (!isRelay && targetId.isEmpty() && PairingManager.state.value.role == "admin" && sourceId.isNotBlank()) {
                                    relayGroupFile(savedDestFile!!, savedFileName, senderName, sourceId, deviceId, null, transferId.orEmpty(), false)
                                }
                                ClipSyncService.instance?.showNotchEvent("File received", "$savedFileName · Downloads")
                                call.respond(mapOf("status" to "saved", "file" to savedFileName))
                            } else {
                                if (!transferId.isNullOrEmpty()) transferStates.remove(transferId)
                                call.respond(mapOf("status" to "failed"))
                            }
                        } catch (e: Exception) {
                            Log.w(TAG, "Incoming file rejected: ${e.message}")
                            if (!transferId.isNullOrEmpty()) transferStates.remove(transferId)
                            call.respond(mapOf("status" to "failed"))
                        }
                    }
                    post("/api/upload-screenshot") {
                        val targetId = call.request.headers["X-ClipShare-Target-Id"].orEmpty()
                        val isRelay = call.request.headers["X-ClipShare-Group-Relay"] != null
                        val sourceId = call.request.headers["X-ClipShare-Id"].orEmpty()
                        val transferId = call.request.headers["X-ClipShare-Transfer-Id"].orEmpty()
                        if (transferId.isNotBlank() && transferStates.containsKey(transferId)) {
                            call.respond(mapOf("status" to "saved", "duplicate" to true))
                            return@post
                        }
                        if (targetId.isNotEmpty() && targetId != deviceId &&
                            (PairingManager.state.value.role != "admin" || targetId == sourceId || !PairingManager.isTrusted(targetId))) {
                            call.respond(HttpStatusCode.Forbidden, mapOf("status" to "failed", "error" to "Invalid group destination"))
                            return@post
                        }
                        if (transferId.isNotBlank() && transferStates.putIfAbsent(transferId, "PROCESSING") != null) {
                            call.respond(mapOf("status" to "saved", "duplicate" to true))
                            return@post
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
                                val target = ClipSyncService.instance?.discoveryManager?.peersList?.value?.firstOrNull { it.id == targetId }
                                val relayed = target != null && relayGroupFile(tempFile!!, fileName, senderName, sourceId, deviceId, target, transferId, true)
                                tempFile!!.delete()
                                if (transferId.isNotBlank()) transferStates[transferId] = "COMPLETED:$fileName"
                                call.respond(if (relayed) mapOf("status" to "saved", "relayed" to true)
                                    else HttpStatusCode.BadGateway to mapOf("status" to "failed"))
                                return@post
                            }
                            if (!isRelay && targetId.isEmpty() && PairingManager.state.value.role == "admin" && sourceId.isNotBlank()) {
                                relayGroupFile(tempFile!!, fileName, senderName, sourceId, deviceId, null, transferId, true)
                            }
                            if (transferId.isNotBlank()) transferStates[transferId] = "COMPLETED:$fileName"
                            ClipSyncService.instance?.showIncomingScreenshotNotification(senderName, fileName, tempFile!!.absolutePath, contentHash)
                            call.respond(mapOf("status" to "pending"))
                        } else {
                            if (transferId.isNotBlank()) transferStates.remove(transferId)
                            call.respond(mapOf("status" to "failed"))
                        }
                    }
                    post("/api/ring") {
                        try {
                            val ctx = this@ClipboardSyncEngine.context
                            val am = ctx.getSystemService(Context.AUDIO_SERVICE) as android.media.AudioManager
                            try { am.ringerMode = android.media.AudioManager.RINGER_MODE_NORMAL } catch (_: Exception) {}
                            val maxVol = am.getStreamMaxVolume(android.media.AudioManager.STREAM_ALARM)
                            try { am.setStreamVolume(android.media.AudioManager.STREAM_ALARM, maxVol, 0) } catch (_: Exception) {}

                            val toneGen = android.media.ToneGenerator(android.media.AudioManager.STREAM_ALARM, 100)
                            toneGen.startTone(android.media.ToneGenerator.TONE_CDMA_ALERT_CALL_GUARD, 8000)

                            val vibrator = if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.S) {
                                (ctx.getSystemService(Context.VIBRATOR_MANAGER_SERVICE) as? android.os.VibratorManager)?.defaultVibrator
                            } else {
                                @Suppress("DEPRECATION")
                                ctx.getSystemService(Context.VIBRATOR_SERVICE) as? android.os.Vibrator
                            }
                            vibrator?.let { v ->
                                if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O) {
                                    v.vibrate(android.os.VibrationEffect.createWaveform(longArrayOf(0, 400, 200, 400, 200), 0))
                                } else {
                                    @Suppress("DEPRECATION")
                                    v.vibrate(longArrayOf(0, 400, 200, 400, 200), 0)
                                }
                            }

                            android.os.Handler(android.os.Looper.getMainLooper()).postDelayed({
                                try {
                                    toneGen.stopTone()
                                    toneGen.release()
                                } catch (_: Exception) {}
                                try { vibrator?.cancel() } catch (_: Exception) {}
                            }, 8000)

                            call.respond(mapOf("status" to "ringing"))
                        } catch (e: Exception) {
                            call.respond(mapOf("status" to "failed", "error" to (e.message ?: "")))
                        }
                    }
                }
            }.start(wait = false)
        } catch (e: Exception) {
            Log.e(TAG, "Error starting server: ${e.message}")
        }
    }

    fun stop() {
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
        groupTargetId: String = ""
    ): Job {
        return CoroutineScope(Dispatchers.IO).launch {
            try {
                val payload = ClipboardPayload(
                    text = text,
                    senderId = deviceId,
                    senderName = deviceName
                )
                val response: ClipboardResponse = httpClient.post("http://${peer.host}:${peer.port}/api/clipboard") {
                    PairingManager.sign(peer.id, "POST", "/api/clipboard").forEach { (name, value) -> header(name, value) }
                    if (groupRelay) header("X-ClipShare-Group-Relay", deviceId)
                    if (groupTargetId.isNotEmpty()) header("X-ClipShare-Target-Id", groupTargetId)
                    contentType(ContentType.Application.Json)
                    setBody(payload)
                }.body()
                onComplete(response.status == "received")
            } catch (e: Exception) {
                onComplete(false)
            }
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
                context.contentResolver.query(uri, null, null, null, null)?.use { cursor ->
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (cursor.moveToFirst() && nameIndex >= 0) {
                        fileName = cursor.getString(nameIndex)
                    }
                }

                val bytes = context.contentResolver.openInputStream(uri)?.use { it.readBytes() }
                if (bytes == null) {
                    onComplete(false, "Could not read file")
                    return@launch
                }

                val httpResponse = httpClient.post("http://${peer.host}:${peer.port}/api/upload") {
                    PairingManager.sign(peer.id, "POST", "/api/upload").forEach { (name, value) -> header(name, value) }
                    header("X-ClipShare-Transfer-Id", transferId)
                    if (groupTargetId.isNotEmpty()) header("X-ClipShare-Target-Id", groupTargetId)
                    header("X-ClipShare-Sender-Name", localDeviceName)
                    header("X-ClipShare-File-Name", fileName)
                    setBody(MultiPartFormDataContent(
                        formData {
                            append("transferId", transferId)
                            append("senderName", localDeviceName)
                            append("file", bytes, Headers.build {
                                append(HttpHeaders.ContentDisposition, "filename=\"$fileName\"")
                            })
                        }
                    ))
                }
                val bodyText = httpResponse.bodyAsText()
                val saved = httpResponse.status.isSuccess() && bodyText.contains("\"saved\"")
                if (saved) {
                    FileHistoryStore.getInstance(context).addRecord(
                        fileName = fileName,
                        direction = "SENT",
                        peerName = peer.name,
                        uriString = uri.toString(),
                        byteCount = bytes.size.toLong(),
                        statusMessage = "Sent to ${peer.name}"
                    )
                }
                onComplete(saved, fileName)
            } catch (e: Exception) {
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
        val bytes = withContext(Dispatchers.IO) { file.readBytes() }
        val results = coroutineScope { peers.map { peer -> async(Dispatchers.IO) {
            try {
                val response = httpClient.post("http://${peer.host}:${peer.port}$route") {
                    PairingManager.sign(peer.id, "POST", route).forEach { (name, value) -> header(name, value) }
                    header("X-ClipShare-Transfer-Id", transferId.ifBlank { UUID.randomUUID().toString() })
                    header("X-ClipShare-Group-Relay", deviceId)
                    setBody(MultiPartFormDataContent(formData {
                        append("senderName", senderName)
                        append("file", bytes, Headers.build {
                            append(HttpHeaders.ContentDisposition, "filename=\"${IncomingFiles.safeName(fileName)}\"")
                        })
                    }))
                }
                response.status.isSuccess()
            } catch (error: Exception) { Log.w(TAG, "Group relay to ${peer.id} failed: ${error.message}"); false }
        } } }
        return results.isNotEmpty() && results.all { it.await() }
    }

    fun sendScreenshotToPeer(
        uri: Uri,
        peer: DevicePeer,
        deviceName: String,
        transferId: String = UUID.randomUUID().toString(),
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

                val httpResponse = httpClient.post("http://${peer.host}:${peer.port}/api/upload-screenshot") {
                    PairingManager.sign(peer.id, "POST", "/api/upload-screenshot").forEach { (name, value) -> header(name, value) }
                    header("X-ClipShare-Transfer-Id", transferId)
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
                val pending = httpResponse.status.isSuccess() && bodyText.contains("\"pending\"")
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
}
