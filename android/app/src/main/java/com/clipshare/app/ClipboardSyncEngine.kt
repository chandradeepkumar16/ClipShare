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
                            call.respond(HttpStatusCode.Conflict, mapOf("error" to "Ask the admin for the group list"))
                            return@get
                        }
                        val online = ClipSyncService.instance?.discoveryManager?.peersList?.value.orEmpty()
                        val members = mutableListOf(mapOf("id" to deviceId, "name" to deviceName,
                            "os" to "android", "online" to "true"))
                        PairingManager.state.value.peers.forEach { peer ->
                            val live = online.firstOrNull { it.id == peer.id }
                            members.add(mapOf("id" to peer.id, "name" to (live?.name ?: peer.name),
                                "os" to (live?.os ?: "device"), "online" to (live != null).toString()))
                        }
                        call.respond(members)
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
                        if (payload.senderId != call.request.headers["X-ClipShare-Id"]) {
                            call.respond(HttpStatusCode.Forbidden, mapOf("error" to "Sender identity mismatch"))
                            return@post
                        }
                        val targetId = call.request.headers["X-ClipShare-Target-Id"].orEmpty()
                        if (targetId.isNotEmpty() && targetId != deviceId) {
                            val sourceId = call.request.headers["X-ClipShare-Id"].orEmpty()
                            val target = ClipSyncService.instance?.discoveryManager?.peersList?.value
                                ?.firstOrNull { it.id == targetId }
                            if (PairingManager.state.value.role != "admin" || !PairingManager.isTrusted(targetId) ||
                                sourceId == targetId || target == null) {
                                call.respond(HttpStatusCode.Forbidden, mapOf("error" to "Invalid group destination"))
                                return@post
                            }
                            sendTextToPeer(payload.text, target, deviceId, deviceName) {}
                            call.respond(ClipboardResponse("received", payload.text.toByteArray(Charsets.UTF_8).size))
                            return@post
                        }
                        val utf8Bytes = payload.text.toByteArray(Charsets.UTF_8).size
                        if (payload.senderId == deviceId) {
                            call.respond(ClipboardResponse("received", utf8Bytes))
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
                        if (!_incomingClips.tryEmit(payload)) {
                            Log.w(TAG, "Incoming clipboard event queue is full; source=${payload.senderName} bytes=$utf8Bytes")
                        }
                        call.respond(ClipboardResponse("received", utf8Bytes))
                        // Every trusted member can relay to the rest of the group;
                        // the admin role controls invitations, not synchronization.
                        val others = PairingManager.trustedPeers(
                            ClipSyncService.instance?.discoveryManager?.peersList?.value ?: emptyList()
                        ).filter { it.id != payload.senderId }
                        others.forEach { peer -> sendTextToPeer(payload.text, peer, deviceId, deviceName) {} }
                    }
                    post("/api/upload") {
                        val targetId = call.request.headers["X-ClipShare-Target-Id"].orEmpty()
                        val sourceId = call.request.headers["X-ClipShare-Id"]
                        if (targetId.isNotEmpty() && targetId != deviceId &&
                            (PairingManager.state.value.role != "admin" || !PairingManager.isTrusted(targetId) || targetId == sourceId)) {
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
                                    relayGroupFile(savedDestFile!!, savedFileName, senderName, sourceId, false, targetId)
                                    savedDestFile!!.delete()
                                    call.respond(mapOf("status" to "saved", "relayed" to "true"))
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
                                relayGroupFile(savedDestFile!!, savedFileName, senderName,
                                    call.request.headers["X-ClipShare-Id"], false)
                                android.os.Handler(android.os.Looper.getMainLooper()).post {
                                    android.widget.Toast.makeText(
                                        this@ClipboardSyncEngine.context,
                                        "📥 Received file: $savedFileName in Downloads",
                                        android.widget.Toast.LENGTH_LONG
                                    ).show()
                                }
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
                        val sourceId = call.request.headers["X-ClipShare-Id"]
                        if (targetId.isNotEmpty() && targetId != deviceId &&
                            (PairingManager.state.value.role != "admin" || !PairingManager.isTrusted(targetId) || targetId == sourceId)) {
                            call.respond(HttpStatusCode.Forbidden, mapOf("status" to "failed", "error" to "Invalid group destination"))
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
                                relayGroupFile(tempFile!!, fileName, senderName, sourceId, true, targetId)
                                tempFile!!.delete()
                                call.respond(mapOf("status" to "saved", "relayed" to "true"))
                                return@post
                            }
                            relayGroupFile(tempFile!!, fileName, senderName,
                                call.request.headers["X-ClipShare-Id"], true)
                            ClipSyncService.instance?.showIncomingScreenshotNotification(senderName, fileName, tempFile!!.absolutePath, contentHash)
                            call.respond(mapOf("status" to "pending"))
                        } else {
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
        groupTargetId: String = "",
        onComplete: (Boolean) -> Unit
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
        groupTargetId: String = "",
        onComplete: (Boolean, String) -> Unit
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

    private suspend fun relayGroupFile(file: File, fileName: String, senderName: String,
                                       senderId: String?, screenshot: Boolean, targetId: String = "") {
        if (PairingManager.state.value.role != "admin" || senderId.isNullOrBlank() ||
            !PairingManager.isTrusted(senderId)) return
        val peers = PairingManager.trustedPeers(
            ClipSyncService.instance?.discoveryManager?.peersList?.value ?: emptyList()
        ).distinctBy { it.id }.filter { it.id != senderId && (targetId.isEmpty() || it.id == targetId) }
        if (peers.isEmpty()) return
        val bytes = withContext(Dispatchers.IO) { file.readBytes() }
        val route = if (screenshot) "/api/upload-screenshot" else "/api/upload"
        peers.forEach { peer ->
            CoroutineScope(Dispatchers.IO).launch {
                try {
                    val response = httpClient.post("http://${peer.host}:${peer.port}$route") {
                        PairingManager.sign(peer.id, "POST", route).forEach { (name, value) -> header(name, value) }
                        header("X-ClipShare-Transfer-Id", UUID.randomUUID().toString())
                        setBody(MultiPartFormDataContent(formData {
                            append("senderName", senderName)
                            append("file", bytes, Headers.build {
                                append(HttpHeaders.ContentDisposition, "filename=\"$fileName\"")
                            })
                        }))
                    }
                    if (!response.status.isSuccess()) Log.w(TAG, "Group relay rejected by ${peer.id}: ${response.status}")
                } catch (error: Exception) {
                    Log.w(TAG, "Group relay failed for ${peer.id}: ${error.message}")
                }
            }
        }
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
                val pending = httpResponse.status.isSuccess() &&
                    (bodyText.contains("\"pending\"") || bodyText.contains("\"saved\""))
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
