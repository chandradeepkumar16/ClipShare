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
import android.os.Handler
import android.os.Looper
import android.provider.OpenableColumns
import android.util.Log
import io.ktor.client.HttpClient
import io.ktor.client.call.body
import io.ktor.client.engine.cio.CIO
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.request.forms.MultiPartFormDataContent
import io.ktor.client.request.forms.formData
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.http.ContentType
import io.ktor.http.Headers
import io.ktor.http.HttpHeaders
import io.ktor.http.contentType
import io.ktor.http.content.PartData
import io.ktor.http.content.forEachPart
import io.ktor.http.content.streamProvider
import io.ktor.serialization.kotlinx.json.json
import io.ktor.server.application.call
import io.ktor.server.application.install
import io.ktor.server.engine.embeddedServer
import io.ktor.server.netty.Netty
import io.ktor.server.netty.NettyApplicationEngine
import io.ktor.server.request.receive
import io.ktor.server.request.receiveMultipart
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
import kotlinx.serialization.json.Json
import java.io.File
import java.io.FileOutputStream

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

    var lastReceivedText: String = ""

    fun startServer(deviceId: String, deviceName: String) {
        try {
            server = embeddedServer(Netty, port = port, host = "0.0.0.0") {
                install(io.ktor.server.plugins.contentnegotiation.ContentNegotiation) {
                    json(Json { ignoreUnknownKeys = true })
                }
                routing {
                    get("/api/ping") {
                        call.respond(mapOf(
                            "status" to "ok",
                            "id" to deviceId,
                            "name" to deviceName,
                            "os" to "android"
                        ))
                    }
                    post("/api/clipboard") {
                        val payload = call.receive<ClipboardPayload>()
                        lastReceivedText = payload.text
                        Log.d(TAG, "Received clipboard from ${payload.senderName}: ${payload.text}")

                        Handler(Looper.getMainLooper()).post {
                            val clip = ClipData.newPlainText("ClipShare", payload.text)
                            clipboardManager.setPrimaryClip(clip)
                        }

                        _incomingClips.tryEmit(payload)
                        call.respond(ClipboardResponse("received", payload.text.length))
                    }
                    post("/api/upload") {
                        val multipart = call.receiveMultipart()
                        var savedFileName = ""
                        val downloadsDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                        if (!downloadsDir.exists()) downloadsDir.mkdirs()

                        multipart.forEachPart { part ->
                            if (part is PartData.FileItem) {
                                val originalName = part.originalFileName ?: "clipshare_received_file"
                                val destFile = File(downloadsDir, originalName)
                                part.streamProvider().use { input ->
                                    FileOutputStream(destFile).use { output ->
                                        input.copyTo(output)
                                    }
                                }
                                savedFileName = originalName
                                android.media.MediaScannerConnection.scanFile(
                                    this@ClipboardSyncEngine.context,
                                    arrayOf(destFile.absolutePath),
                                    null,
                                    null
                                )
                            }
                            part.dispose()
                        }
                        if (savedFileName.isNotEmpty()) {
                            _incomingFiles.tryEmit(savedFileName)
                            android.os.Handler(android.os.Looper.getMainLooper()).post {
                                android.widget.Toast.makeText(
                                    this@ClipboardSyncEngine.context,
                                    "📥 Received file: $savedFileName in Downloads",
                                    android.widget.Toast.LENGTH_LONG
                                ).show()
                            }
                            call.respond(mapOf("status" to "saved", "file" to savedFileName))
                        } else {
                            call.respond(mapOf("status" to "failed"))
                        }
                    }
                    post("/api/upload-screenshot") {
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
                                    fileName = part.originalFileName ?: "screenshot_${System.currentTimeMillis()}.png"
                                    val f = File(this@ClipboardSyncEngine.context.cacheDir, "pending_${System.currentTimeMillis()}_$fileName")
                                    part.streamProvider().use { input ->
                                        FileOutputStream(f).use { output ->
                                            input.copyTo(output)
                                        }
                                    }
                                    tempFile = f
                                }
                                else -> {}
                            }
                            part.dispose()
                        }

                        if (tempFile != null && tempFile!!.exists()) {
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
        onComplete: (Boolean) -> Unit
    ) {
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val payload = ClipboardPayload(
                    text = text,
                    senderId = deviceId,
                    senderName = deviceName
                )
                val response: ClipboardResponse = httpClient.post("http://${peer.host}:${peer.port}/api/clipboard") {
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
        onComplete: (Boolean, String) -> Unit
    ) {
        CoroutineScope(Dispatchers.IO).launch {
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

                val response: Map<String, String> = httpClient.post("http://${peer.host}:${peer.port}/api/upload") {
                    setBody(MultiPartFormDataContent(
                        formData {
                            append("file", bytes, Headers.build {
                                append(HttpHeaders.ContentDisposition, "filename=\"$fileName\"")
                            })
                        }
                    ))
                }.body()

                onComplete(response["status"] == "saved", fileName)
            } catch (e: Exception) {
                onComplete(false, e.message ?: "Failed sending file")
            }
        }
    }

    fun sendScreenshotToPeer(
        uri: Uri,
        peer: DevicePeer,
        deviceName: String,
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

                val response: Map<String, String> = httpClient.post("http://${peer.host}:${peer.port}/api/upload-screenshot") {
                    setBody(MultiPartFormDataContent(
                        formData {
                            append("senderName", deviceName)
                            append("file", bytes, Headers.build {
                                append(HttpHeaders.ContentDisposition, "filename=\"$fileName\"")
                            })
                        }
                    ))
                }.body()

                onComplete(response["status"] == "pending", fileName)
            } catch (e: Exception) {
                onComplete(false, e.message ?: "Failed sending screenshot")
            }
        }
    }
}