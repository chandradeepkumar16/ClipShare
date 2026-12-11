package com.clipshare.app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.ClipData
import android.content.ClipboardManager
import android.content.Intent
import android.os.Binder
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.os.Handler
import android.os.Looper
import android.os.SystemClock
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import androidx.lifecycle.Observer
import androidx.core.app.NotificationCompat
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicInteger

class ClipSyncService : Service() {

    companion object {
        var instance: ClipSyncService? = null
        const val ACTION_SYNC_CLIP = "com.clipshare.app.ACTION_SYNC_CLIP"
        const val ACTION_ACCEPT_SCREENSHOT = "com.clipshare.app.ACTION_ACCEPT_SCREENSHOT"
        const val ACTION_DISMISS_SCREENSHOT = "com.clipshare.app.ACTION_DISMISS_SCREENSHOT"
        const val ACTION_QUIT = "com.clipshare.app.ACTION_QUIT"
        const val ACTION_NOTCH_EVENT = "com.clipshare.app.ACTION_NOTCH_EVENT"
        private const val EXTRA_EVENT_TITLE = "notchEventTitle"
        private const val EXTRA_EVENT_TEXT = "notchEventText"

        fun publishNotchEvent(context: android.content.Context, title: String, text: String, durationMs: Long = 4200L) {
            val service = instance
            if (service != null) {
                service.showNotchEvent(title, text, durationMs)
                return
            }
            val intent = Intent(context, ClipSyncService::class.java).apply {
                action = ACTION_NOTCH_EVENT
                putExtra(EXTRA_EVENT_TITLE, title)
                putExtra(EXTRA_EVENT_TEXT, text)
                putExtra("durationMs", durationMs)
            }
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent)
                else context.startService(intent)
            } catch (error: Exception) {
                android.util.Log.w("ClipSyncService", "Could not publish capsule event: ${error.message}")
            }
        }
    }

    private val binder = LocalBinder()
    lateinit var discoveryManager: NetworkDiscoveryManager
    lateinit var syncEngine: ClipboardSyncEngine
    lateinit var trustStore: TrustStore
    private val screenshotPrefs by lazy { getSharedPreferences("clipshare_screenshot_dedup", MODE_PRIVATE) }
    private val receivedScreenshotHashes by lazy {
        screenshotPrefs.getString("received_hashes", "").orEmpty().split(',').filter { it.isNotEmpty() }.toMutableSet()
    }
    private val pairingScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val notchHandler = Handler(Looper.getMainLooper())
    private val notchEventGeneration = AtomicInteger(0)
    val groupConnectionState = MutableStateFlow(GroupConnectionState.DISCONNECTED)
    @Volatile private var connectionStatusText = "Not connected to a group"
    @Volatile private var transientNotchEventActive = false
    private var connectionPeerObserver: Observer<List<DevicePeer>>? = null

    inner class LocalBinder : Binder() {
        fun getService(): ClipSyncService = this@ClipSyncService
    }

    override fun onBind(intent: Intent?): IBinder = binder

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_QUIT) {
            sendBroadcast(Intent(ACTION_QUIT).setPackage(packageName))
            stopService(Intent(this, PhoneShareService::class.java))
            stopForeground(STOP_FOREGROUND_REMOVE)
            stopSelf()
            return START_NOT_STICKY
        }
        val notif = buildNotification()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(101, notif, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(101, notif)
        }
        val manager = getSystemService(NotificationManager::class.java)

        when (intent?.action) {
            ACTION_SYNC_CLIP -> triggerClipboardBroadcast()
            ACTION_NOTCH_EVENT -> showNotchEvent(
                intent.getStringExtra(EXTRA_EVENT_TITLE).orEmpty(),
                intent.getStringExtra(EXTRA_EVENT_TEXT).orEmpty(),
                intent.getLongExtra("durationMs", 4200L)
            )
            ACTION_ACCEPT_SCREENSHOT -> {
                val notifId = intent.getIntExtra("notifId", 0)
                val tempPath = intent.getStringExtra("tempPath") ?: ""
                val fileName = intent.getStringExtra("fileName") ?: "screenshot.png"
                manager?.cancel(notifId)

                val tempFile = java.io.File(tempPath)
                if (tempFile.exists()) {
                    val downloadsDir = android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS)
                    if (!downloadsDir.exists()) downloadsDir.mkdirs()
                    try {
                        val destFile = IncomingFiles.save(tempFile, downloadsDir, fileName)
                        android.media.MediaScannerConnection.scanFile(this, arrayOf(destFile.absolutePath), null, null)
                        FileHistoryStore.getInstance(this).addRecord(
                            fileName = destFile.name,
                            direction = "RECEIVED",
                            filePath = destFile.absolutePath,
                            byteCount = destFile.length(),
                            statusMessage = "Screenshot saved in Downloads"
                        )
                        showNotchEvent("Screenshot saved", destFile.name)
                    } catch (e: Exception) {
                        showNotchEvent("Screenshot not saved", "Check storage access and try again")
                    }
                }
            }
            ACTION_DISMISS_SCREENSHOT -> {
                val notifId = intent.getIntExtra("notifId", 0)
                val tempPath = intent.getStringExtra("tempPath") ?: ""
                manager?.cancel(notifId)
                try { java.io.File(tempPath).delete() } catch (e: Exception) {}
            }
        }
        return START_STICKY
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        createNotificationChannel()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(101, buildNotification(), android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(101, buildNotification())
        }

        trustStore = TrustStore(this)
        lastObservedScreenshotId = screenshotPrefs.getLong("last_sent_screenshot_id", -1L)
        syncEngine = ClipboardSyncEngine(this)
        discoveryManager = NetworkDiscoveryManager(this, syncEngine.port)
        PairingManager.configure(this, discoveryManager.deviceId, discoveryManager.deviceName, syncEngine.port)
        discoveryManager.onNetworkStatusChanged = {
            notchHandler.post { refreshConnectionStatus() }
            pairingScope.launch(kotlinx.coroutines.Dispatchers.IO) { NotificationSyncOutbox.flush(this@ClipSyncService) }
        }
        connectionPeerObserver = Observer { refreshConnectionStatus() }
        discoveryManager.peersList.observeForever(connectionPeerObserver!!)
        var lastInviteId: String? = null
        pairingScope.launch {
            PairingManager.state.collect { state ->
                refreshConnectionStatus()
                val invite = state.incoming
                if (invite == null) {
                    if (lastInviteId != null) getSystemService(NotificationManager::class.java)?.cancel(103)
                    lastInviteId = null
                } else if (invite.code == null && invite.requestId != lastInviteId) {
                    lastInviteId = invite.requestId
                    showNotchEvent("Trust request", invite.name)
                    val open = PendingIntent.getActivity(this@ClipSyncService, 103,
                        Intent(this@ClipSyncService, MainActivity::class.java),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                    val notification = NotificationCompat.Builder(this@ClipSyncService, "clipshare_pairing")
                        .setSmallIcon(android.R.drawable.stat_sys_warning)
                        .setContentTitle("ClipShare trust request")
                        .setContentText("${invite.name} wants to join your private sync group")
                        .setContentIntent(open).setAutoCancel(true)
                        .setPriority(NotificationCompat.PRIORITY_HIGH).build()
                    getSystemService(NotificationManager::class.java)?.notify(103, notification)
                }
            }
        }

        syncEngine.startServer(discoveryManager.deviceId, discoveryManager.deviceName)
        discoveryManager.start()

        startScreenshotObserver()
    }

    private var screenshotObserver: android.database.ContentObserver? = null
    private var lastObservedScreenshotId: Long = -1L
    private var lastScreenshotTime: Long = 0L
    // Tracks MediaStore IDs of screenshots already broadcast so deletion of a
    // newer image cannot cause an already-sent (older) screenshot to be re-sent.
    private val sentScreenshotIds = mutableSetOf<Long>()
    private val sentPhotoIds = mutableSetOf<Long>()
    private var lastObservedPhotoId: Long = -1L
    fun markManuallySharedImage(uri: android.net.Uri) {
        if (uri.authority != android.provider.MediaStore.AUTHORITY) return
        val id = uri.lastPathSegment?.toLongOrNull() ?: return
        sentScreenshotIds.add(id)
        sentPhotoIds.add(id)
    }
    // Tracks names of screenshots received from other devices so they are not
    // re-broadcast back to the sender after being saved into Downloads/MediaStore.
    private val receivedScreenshotNames = mutableSetOf<String>()

    private fun startScreenshotObserver() {
        val handler = android.os.Handler(android.os.Looper.getMainLooper())
        screenshotObserver = object : android.database.ContentObserver(handler) {
            override fun onChange(selfChange: Boolean) {
                super.onChange(selfChange)
                checkForNewScreenshot()
            }
            override fun onChange(selfChange: Boolean, uri: android.net.Uri?) {
                super.onChange(selfChange, uri)
                checkForNewScreenshot()
            }
        }
        contentResolver.registerContentObserver(
            android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
            true,
            screenshotObserver!!
        )
    }

    private fun checkForNewScreenshot() {
        val now = System.currentTimeMillis()
        if (now - lastScreenshotTime < 1500) return
        lastScreenshotTime = now

        val projection = arrayOf(
            android.provider.MediaStore.Images.Media._ID,
            android.provider.MediaStore.Images.Media.DISPLAY_NAME,
            android.provider.MediaStore.Images.Media.DATE_ADDED
        ).let { columns ->
            if (Build.VERSION.SDK_INT >= 29) columns + android.provider.MediaStore.Images.Media.RELATIVE_PATH else columns
        }
        val sortOrder = "${android.provider.MediaStore.Images.Media.DATE_ADDED} DESC"

        try {
            contentResolver.query(
                android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                projection,
                null,
                null,
                sortOrder
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val idCol = cursor.getColumnIndexOrThrow(android.provider.MediaStore.Images.Media._ID)
                    val nameCol = cursor.getColumnIndexOrThrow(android.provider.MediaStore.Images.Media.DISPLAY_NAME)
                    val id = cursor.getLong(idCol)
                    val name = cursor.getString(nameCol) ?: ""

                    val dateAddedCol = cursor.getColumnIndex(android.provider.MediaStore.Images.Media.DATE_ADDED)
                    val dateAdded = if (dateAddedCol >= 0) cursor.getLong(dateAddedCol) * 1000L else 0L
                    val relativePathCol = cursor.getColumnIndex(android.provider.MediaStore.Images.Media.RELATIVE_PATH)
                    val relativePath = if (relativePathCol >= 0) cursor.getString(relativePathCol).orEmpty() else ""
                    if (relativePath.startsWith("Download", ignoreCase = true)) return@use
                    val isScreenshot = name.contains("Screenshot", ignoreCase = true) || name.contains("screen", ignoreCase = true)
                    val isRecent = dateAdded == 0L || (System.currentTimeMillis() - dateAdded) < 120_000L

                    // Skip items already observed/sent
                    if (isScreenshot) {
                        if (id <= lastObservedScreenshotId || sentScreenshotIds.contains(id)) return@use
                    } else {
                        if (id == lastObservedPhotoId || sentPhotoIds.contains(id)) return@use
                    }

                    // Skip items received from other devices
                    if (receivedScreenshotNames.contains(name)) return@use

                    // Never rebroadcast an old MediaStore row after the service restarts.
                    if (!isRecent) return@use

                    if (isScreenshot) {
                        lastObservedScreenshotId = id
                        sentScreenshotIds.add(id)
                        screenshotPrefs.edit().putLong("last_sent_screenshot_id", id).apply()
                    } else {
                        lastObservedPhotoId = id
                        sentPhotoIds.add(id)
                    }

                    val contentUri = android.content.ContentUris.withAppendedId(
                        android.provider.MediaStore.Images.Media.EXTERNAL_CONTENT_URI,
                        id
                    )
                    val rawPeers = discoveryManager.peersList.value ?: emptyList()
                    val peers = PairingManager.trustedPeers(rawPeers.distinctBy { it.id })
                    if (peers.isNotEmpty()) {
                        if (isScreenshot) {
                            showNotchEvent("Screenshot sending", "Sending to ${peers.size} device(s)")
                        }
                        peers.forEach { peer ->
                            if (isScreenshot) {
                                this@ClipSyncService.syncEngine.sendScreenshotToPeer(contentUri, peer, discoveryManager.deviceName) { ok, fName ->
                                    if (ok) {
                                        android.os.Handler(android.os.Looper.getMainLooper()).post {
                                            showNotchEvent("Screenshot sent", "To ${peer.name}")
                                        }
                                    }
                                }
                            } else {
                                // Silent sync for camera photos: no toast, no download prompt on PC side handling via /api/upload
                                this@ClipSyncService.syncEngine.sendFileToPeer(contentUri, peer, onComplete = { _, _ -> })
                            }
                        }
                    }
                }
            }
        } catch (e: Exception) {}
    }

    private var lastSentText: String = ""
    private var lastSentTime: Long = 0L
    private var lastReceivedText: String = ""
    private var lastReceivedTime: Long = 0L

    fun markReceivedClipboard(text: String) {
        lastReceivedText = text
        lastReceivedTime = SystemClock.elapsedRealtime()
    }

    fun clearReceivedClipboard(text: String) {
        if (lastReceivedText == text) lastReceivedTime = 0L
    }

    fun showNotchEvent(title: String, text: String, durationMs: Long = 4200L) {
        val cleanTitle = title.trim().take(48).ifBlank { "ClipShare" }
        val cleanText = text.trim().take(100)
        val generation = notchEventGeneration.incrementAndGet()
        transientNotchEventActive = true
        val manager = getSystemService(NotificationManager::class.java) ?: return
        // Refresh the active foreground-service notification through Service API.
        // Some OEM Live Alert implementations only observe this path reliably;
        // notify() alone can update the shade while leaving the capsule stale.
        updateForegroundNotification(buildNotification(cleanTitle, cleanText), manager)
        notchHandler.postDelayed({
            if (generation == notchEventGeneration.get() && instance === this) {
                transientNotchEventActive = false
                updateForegroundNotification(buildNotification(), manager)
            }
        }, durationMs.coerceIn(1800L, 10000L))
    }

    private fun refreshConnectionStatus() {
        if (!::discoveryManager.isInitialized) return
        val pairing = PairingManager.state.value
        val trustedIds = when (pairing.role) {
            "admin" -> pairing.peers.mapTo(HashSet()) { it.id }
            "member" -> pairing.adminId?.let { setOf(it) }.orEmpty()
            else -> emptySet()
        }
        val onlineCount = (discoveryManager.peersList.value ?: emptyList())
            .distinctBy { it.id }
            .count { it.id in trustedIds }
        val configured = pairing.role == "member" || (pairing.role == "admin" && pairing.peers.isNotEmpty())
        val connectivity = getSystemService(ConnectivityManager::class.java)
        val activeNetwork = connectivity?.activeNetwork
        val capabilities = activeNetwork?.let { connectivity?.getNetworkCapabilities(it) }
        val networkAvailable = capabilities?.let {
            it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                it.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        } == true
        val nextStatus = when {
            onlineCount > 0 -> "$onlineCount trusted device${if (onlineCount == 1) "" else "s"} online"
            !configured -> "Not connected to a group"
            !networkAvailable -> "Group offline · waiting for network"
            else -> "Reconnecting to group"
        }
        groupConnectionState.value = when {
            onlineCount > 0 -> GroupConnectionState.CONNECTED
            configured && networkAvailable -> GroupConnectionState.RECONNECTING
            else -> GroupConnectionState.DISCONNECTED
        }
        if (nextStatus == connectionStatusText) return
        connectionStatusText = nextStatus
        if (!transientNotchEventActive) {
            getSystemService(NotificationManager::class.java)?.let { manager ->
                updateForegroundNotification(buildNotification(), manager)
            }
        }
    }

    private fun updateForegroundNotification(notification: Notification, manager: NotificationManager) {
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(101, notification, android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(101, notification)
            }
        } catch (error: Exception) {
            android.util.Log.w("ClipSyncService", "Foreground status update failed; falling back to notify", error)
            manager.notify(101, notification)
        }
    }

    fun showIncomingScreenshotNotification(senderName: String, fileName: String, tempFilePath: String, contentHash: String = "") {
        // Remember this screenshot was received from another device so it is not
        // re-broadcast back to the sender once saved into Downloads/MediaStore.
        receivedScreenshotNames.add(fileName)

        // Content-hash dedup: skip if we already received this exact screenshot
        val actualHash = try {
            val digest = java.security.MessageDigest.getInstance("SHA-256")
            java.io.File(tempFilePath).inputStream().use { input ->
                val buffer = ByteArray(64 * 1024)
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    digest.update(buffer, 0, count)
                }
            }
            digest.digest().joinToString("") { "%02x".format(it) }
        } catch (error: Exception) {
            android.util.Log.w("ClipSyncService", "Screenshot hash failed", error)
            java.io.File(tempFilePath).delete()
            return
        }
        if (contentHash.isNotBlank() && !contentHash.equals(actualHash, ignoreCase = true)) {
            android.util.Log.w("ClipSyncService", "Sender screenshot hash differs from received bytes")
        }
        val duplicate = synchronized(receivedScreenshotHashes) {
            if (actualHash in receivedScreenshotHashes) true else {
                receivedScreenshotHashes.add(actualHash)
                while (receivedScreenshotHashes.size > 100) receivedScreenshotHashes.remove(receivedScreenshotHashes.first())
                screenshotPrefs.edit().putString("received_hashes", receivedScreenshotHashes.joinToString(",")).apply()
                false
            }
        }
        if (duplicate) {
            java.io.File(tempFilePath).delete()
            return
        }

        showNotchEvent("Screenshot received", "From $senderName")

        // If this device is trusted, auto-save without prompting
        if (trustStore.isTrusted(senderName)) {
            val tempFile = java.io.File(tempFilePath)
            if (tempFile.exists()) {
                val downloadsDir = android.os.Environment.getExternalStoragePublicDirectory(android.os.Environment.DIRECTORY_DOWNLOADS)
                if (!downloadsDir.exists()) downloadsDir.mkdirs()
                try {
                    val destFile = IncomingFiles.save(tempFile, downloadsDir, fileName)
                    android.media.MediaScannerConnection.scanFile(this, arrayOf(destFile.absolutePath), null, null)
                    FileHistoryStore.getInstance(this).addRecord(
                        fileName = destFile.name,
                        direction = "RECEIVED",
                        peerName = senderName,
                        filePath = destFile.absolutePath,
                        byteCount = destFile.length(),
                        statusMessage = "Auto-saved from $senderName"
                    )
                    showNotchEvent("Screenshot received", "Saved from $senderName")
                } catch (_: Exception) {}
            }
            return
        }

        val notifId = (System.currentTimeMillis() % 100000).toInt() + 200

        // Download Action
        val acceptIntent = Intent(this, ClipSyncService::class.java).apply {
            action = ACTION_ACCEPT_SCREENSHOT
            putExtra("notifId", notifId)
            putExtra("tempPath", tempFilePath)
            putExtra("fileName", fileName)
        }
        val pAccept = PendingIntent.getService(
            this,
            notifId * 2,
            acceptIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        // Dismiss Action
        val dismissIntent = Intent(this, ClipSyncService::class.java).apply {
            action = ACTION_DISMISS_SCREENSHOT
            putExtra("notifId", notifId)
            putExtra("tempPath", tempFilePath)
        }
        val pDismiss = PendingIntent.getService(
            this,
            notifId * 2 + 1,
            dismissIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        // Full Screen Intent (Heads-up Dialog)
        val dialogIntent = Intent(this, ScreenshotDialogActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            putExtra("senderName", senderName)
            putExtra("fileName", fileName)
            putExtra("tempPath", tempFilePath)
        }
        val pDialog = PendingIntent.getActivity(
            this,
            notifId * 2 + 2,
            dialogIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )

        val notification = NotificationCompat.Builder(this, "clipshare_persistent_service")
            .setContentTitle("📸 Screenshot from $senderName")
            .setContentText("File: $fileName - Download?")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setFullScreenIntent(pDialog, true)
            .setContentIntent(pDialog)
            .setAutoCancel(true)
            .addAction(android.R.drawable.ic_menu_save, "📥 Download", pAccept)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dismiss", pDismiss)
            .build()

        val manager = getSystemService(NotificationManager::class.java)
        manager?.notify(notifId, notification)

        // The notification owns the approval flow. Launching the activity here as
        // well races its full-screen intent and can show two approval prompts.
    }

    fun triggerClipboardBroadcast(showToast: Boolean = false) {
        val now = SystemClock.elapsedRealtime()
        if (!showToast && now - lastSentTime < 800) return // Debounce duplicate listener callbacks

        val clipboardManager = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboardManager.primaryClip
        if (clip != null && clip.itemCount > 0) {
            val item = clip.getItemAt(0)
            val text = item.text?.toString() ?: ""
            val uri = item.uri
            val rawPeers = discoveryManager.peersList.value ?: emptyList()
            val peers = PairingManager.trustedPeers(rawPeers.distinctBy { it.id })

            // Check if text is same as already synced or empty
            if (text.isNotBlank()) {
                if (text == lastReceivedText && now - lastReceivedTime < 3000) return
                if (!showToast && text == lastSentText && now - lastSentTime < 1500) return
                if (peers.isEmpty()) return
                lastSentText = text
                lastSentTime = now

                peers.forEach { peer ->
                    this@ClipSyncService.syncEngine.sendTextToPeer(text, peer, discoveryManager.deviceId, discoveryManager.deviceName, onComplete = {})
                }
                if (showToast && peers.isNotEmpty()) {
                    showNotchEvent("Clipboard sent", "Synced to ${peers.size} device(s)")
                }
            } else if (uri != null) {
                val uriStr = uri.toString()
                if (!showToast && uriStr == lastSentText && now - lastSentTime < 1500) return
                if (peers.isEmpty()) return
                lastSentText = uriStr
                lastSentTime = now

                peers.forEach { peer ->
                    this@ClipSyncService.syncEngine.sendFileToPeer(uri, peer, onComplete = { _, _ -> })
                }
                if (showToast && peers.isNotEmpty()) {
                    showNotchEvent("Image sent", "Sent to ${peers.size} device(s)")
                }
            }
        }
    }

    override fun onDestroy() {
        pairingScope.cancel()
        connectionPeerObserver?.let { if (::discoveryManager.isInitialized) discoveryManager.peersList.removeObserver(it) }
        connectionPeerObserver = null
        screenshotObserver?.let { contentResolver.unregisterContentObserver(it) }
        discoveryManager.stop()
        this@ClipSyncService.syncEngine.stop()
        if (instance === this) instance = null
        super.onDestroy()
    }

    private fun createNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(
                "clipshare_persistent_service",
                "ClipShare Persistent Status",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps ClipShare active and prevents notification dismissal"
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setSound(null, null)
                enableVibration(false)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
            manager.createNotificationChannel(NotificationChannel("clipshare_pairing", "Pairing requests", NotificationManager.IMPORTANCE_HIGH))
        }
    }

    private fun buildNotification(title: String = "ClipShare", text: String = connectionStatusText): Notification {
        val openIntent = PendingIntent.getActivity(this, 1,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        val clickIntent = Intent(this, QuickSyncActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TASK
        }
        val pIntent = PendingIntent.getActivity(
            this,
            0,
            clickIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val quitIntent = PendingIntent.getService(this, 102,
            Intent(this, ClipSyncService::class.java).setAction(ACTION_QUIT),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        val builder = NotificationCompat.Builder(this, "clipshare_persistent_service")
            .setContentTitle(title)
            .setContentText(text)
            .setSmallIcon(R.drawable.ic_clipshare_status)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setCategory(NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .addAction(android.R.drawable.ic_menu_send, "📤 Send Clipboard", pIntent)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Quit ClipShare", quitIntent)

        if (Build.VERSION.SDK_INT >= 34) {
            builder.setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        }
        builder.addExtras(Bundle().apply {
            putBoolean("android.requestPromotedOngoing", Build.VERSION.SDK_INT >= 36)
            putString("android.shortCriticalText", notchCriticalText(title))
        })
        val notification = builder.build()
        notification.flags = notification.flags or Notification.FLAG_ONGOING_EVENT or Notification.FLAG_NO_CLEAR or Notification.FLAG_FOREGROUND_SERVICE
        return notification
    }

    private fun notchCriticalText(title: String): String = when {
        title == "ClipShare" -> "ClipShare"
        title.contains("clipboard", ignoreCase = true) -> "Clipboard"
        title.contains("screenshot", ignoreCase = true) || title.contains("image", ignoreCase = true) -> "Photo"
        title.contains("file", ignoreCase = true) -> "File"
        title.contains("screen sharing", ignoreCase = true) -> "Sharing"
        title.contains("pair", ignoreCase = true) || title.contains("trust", ignoreCase = true) -> "Pairing"
        title.contains("error", ignoreCase = true) || title.contains("failed", ignoreCase = true) -> "Error"
        else -> title.take(7)
    }
}
