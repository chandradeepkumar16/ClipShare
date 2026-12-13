package com.clipshare.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Intent
import android.graphics.Bitmap
import android.graphics.PixelFormat
import android.hardware.display.DisplayManager
import android.hardware.display.VirtualDisplay
import android.media.ImageReader
import android.media.projection.MediaProjection
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Handler
import android.os.HandlerThread
import android.os.IBinder
import android.util.Log
import java.io.ByteArrayOutputStream
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean
import kotlinx.coroutines.flow.MutableStateFlow

class PhoneShareService : Service() {
    companion object {
        const val START = "com.clipshare.app.SHARE_START"
        const val STOP = "com.clipshare.app.SHARE_STOP"
        val active = MutableStateFlow(false)
    }
    private var projection: MediaProjection? = null
    private var display: VirtualDisplay? = null
    private var reader: ImageReader? = null
    private var captureThread: HandlerThread? = null
    private val sender = Executors.newSingleThreadExecutor()
    private val sending = AtomicBoolean(false)
    private var peerId = ""
    private var targetId = ""
    private var peerName = ""
    private var host = ""
    private var port = 52520
    private var lastFrameAt = 0L
    private var failures = 0
    private var stopping = false
    private var busyNoticeShown = false

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == STOP) { stopSelf(); return START_NOT_STICKY }
        if (intent?.action != START || projection != null) return START_NOT_STICKY
        peerId = intent.getStringExtra("peerId").orEmpty()
        targetId = intent.getStringExtra("targetId").orEmpty()
        peerName = intent.getStringExtra("peerName").orEmpty().ifBlank { "Trusted Device" }
        host = intent.getStringExtra("peerHost").orEmpty()
        port = intent.getIntExtra("peerPort", 52520)
        if (!PairingManager.isTrusted(peerId) || host.isBlank() || port !in 1..65535) { stopSelf(); return START_NOT_STICKY }
        val data = if (Build.VERSION.SDK_INT >= 33) intent.getParcelableExtra("projectionData", Intent::class.java)
            else @Suppress("DEPRECATION") intent.getParcelableExtra<Intent>("projectionData")
        if (data == null) { stopSelf(); return START_NOT_STICKY }
        val notifications = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        notifications.createNotificationChannel(NotificationChannel("clipshare_screen", "Screen sharing", NotificationManager.IMPORTANCE_LOW))
        val stopIntent = PendingIntent.getService(this, 2, Intent(this, PhoneShareService::class.java).setAction(STOP), PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val openIntent = PendingIntent.getActivity(this, 3, Intent(this, PhoneShareActivity::class.java).apply {
            putExtra("peerId", peerId)
            putExtra("targetId", targetId)
            putExtra("peerName", peerName)
            putExtra("peerHost", host)
            putExtra("peerPort", port)
            this.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
        }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val notification = Notification.Builder(this, "clipshare_screen")
            .setSmallIcon(android.R.drawable.ic_menu_view).setContentTitle("Sharing screen · $peerName")
            .setContentText("Tap to manage screen sharing")
            .setOngoing(true)
            .setContentIntent(openIntent)
            .addAction(Notification.Action.Builder(null, "Stop", stopIntent).build())
            .apply {
                extras.putString("android.shortCriticalText", "Sharing")
                // Android 16 Live Updates can promote an active screencast to a status chip.
                // Realme Live Alerts still makes the final OEM-side eligibility decision.
                if (Build.VERSION.SDK_INT >= 36) extras.putBoolean("android.requestPromotedOngoing", true)
            }.build()
        startForeground(1407, notification)
        try {
            val manager = getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
            projection = manager.getMediaProjection(intent.getIntExtra("resultCode", -1), data)
            projection!!.registerCallback(object : MediaProjection.Callback() {
                override fun onStop() { stopSelf() }
            }, Handler(mainLooper))
            val metrics = resources.displayMetrics
            val width = (metrics.widthPixels * minOf(1f, 720f / metrics.widthPixels)).toInt().coerceAtLeast(2)
            val height = (metrics.heightPixels.toFloat() * width / metrics.widthPixels).toInt().coerceAtLeast(2)
            captureThread = HandlerThread("ClipShare screen capture").also { it.start() }
            reader = ImageReader.newInstance(width, height, PixelFormat.RGBA_8888, 2)
            reader!!.setOnImageAvailableListener({ source ->
                val image = source.acquireLatestImage() ?: return@setOnImageAvailableListener
                try {
                    val now = System.currentTimeMillis()
                    if (now - lastFrameAt < 16 || !sending.compareAndSet(false, true)) return@setOnImageAvailableListener
                    lastFrameAt = now
                    val plane = image.planes[0]
                    val bitmap = Bitmap.createBitmap(plane.rowStride / plane.pixelStride, image.height, Bitmap.Config.ARGB_8888)
                    bitmap.copyPixelsFromBuffer(plane.buffer)
                    val cropped = Bitmap.createBitmap(bitmap, 0, 0, image.width, image.height)
                    val output = ByteArrayOutputStream()
                    cropped.compress(Bitmap.CompressFormat.JPEG, 55, output)
                    bitmap.recycle(); cropped.recycle()
                    val bytes = output.toByteArray()
                    sender.execute {
                        try {
                            if (!PairingManager.isTrusted(peerId)) { stopSelf(); return@execute }
                            post("/api/phone-mirror/frame", bytes, "image/jpeg")
                            failures = 0
                        } catch (error: Exception) {
                            if (error.message?.contains("already in use", ignoreCase = true) == true) {
                                if (!busyNoticeShown) ClipSyncService.instance?.showNotchEvent(
                                    "Screen sharing busy", "Another peer is already sharing this PC. Try again when they stop.", 6000L, badge = "BUSY")
                                busyNoticeShown = true
                                stopSelf()
                                return@execute
                            }
                            Log.w("ClipShare_Mirror", "Frame delivery failed", error)
                            if (++failures >= 20) stopSelf()
                        } finally { sending.set(false) }
                    }
                } catch (error: Exception) {
                    Log.e("ClipShare_Mirror", "Screen capture failed", error)
                    sending.set(false)
                } finally { image.close() }
            }, Handler(captureThread!!.looper))
            display = projection!!.createVirtualDisplay("ClipShare phone screen", width, height, metrics.densityDpi,
                DisplayManager.VIRTUAL_DISPLAY_FLAG_AUTO_MIRROR, reader!!.surface, null, Handler(captureThread!!.looper))
            active.value = true
        } catch (error: Exception) {
            Log.e("ClipShare_Mirror", "Unable to start screen sharing", error)
            stopSelf()
        }
        return START_NOT_STICKY
    }

    private fun post(path: String, bytes: ByteArray, type: String) {
        val connection = URL("http://${PairingManager.formatUrlHost(host)}:$port$path").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"; connection.connectTimeout = 1500; connection.readTimeout = 1500
            connection.doOutput = true; connection.setRequestProperty("Content-Type", type)
            PairingManager.sign(peerId, "POST", path).forEach { (key, value) -> connection.setRequestProperty(key, value) }
            if (targetId.isNotEmpty() && targetId != peerId) {
                connection.setRequestProperty("X-ClipShare-Target-Id", targetId)
            }
            connection.outputStream.use { it.write(bytes) }
            if (connection.responseCode !in 200..299) {
                val details = runCatching { (connection.errorStream ?: connection.inputStream).bufferedReader().use { it.readText() } }.getOrDefault("")
                throw IllegalStateException(details.ifBlank { "Mirror receiver returned ${connection.responseCode}" })
            }
        } finally { connection.disconnect() }
    }

    override fun onDestroy() {
        if (stopping) return
        stopping = true
        active.value = false
        reader?.close(); reader = null
        display?.release(); display = null
        projection?.stop(); projection = null
        captureThread?.quitSafely(); captureThread = null
        ClipSyncService.instance?.showNotchEvent("Screen sharing stopped", "Ended mirror to $peerName", 3000L, badge = "SHARE")
        if (peerId.isNotBlank()) sender.execute {
            try { post("/api/phone-mirror/stop", ByteArray(0), "application/octet-stream") }
            catch (error: Exception) { Log.w("ClipShare_Mirror", "Could not notify receiver of stop", error) }
        }
        sender.shutdown()
        super.onDestroy()
    }
}
