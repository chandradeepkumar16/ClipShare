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
        const val ACTION_STOP_RING = "com.clipshare.app.ACTION_STOP_RING"
        const val ACTION_CALL_ACTION = "com.clipshare.app.ACTION_CALL_ACTION"
        private const val EXTRA_EVENT_TITLE = "notchEventTitle"
        private const val EXTRA_EVENT_TEXT = "notchEventText"
        private const val EXTRA_EVENT_BADGE = "notchEventBadge"
        const val EXTRA_SYNC_TEXT = "syncClipboardText"

        fun publishNotchEvent(
            context: android.content.Context,
            title: String,
            text: String,
            durationMs: Long = 4200L,
            badge: String = ""
        ) {
            val service = instance
            if (service != null) {
                service.showNotchEvent(title, text, durationMs, badge = badge)
                return
            }
            val intent = Intent(context, ClipSyncService::class.java).apply {
                action = ACTION_NOTCH_EVENT
                putExtra(EXTRA_EVENT_TITLE, title)
                putExtra(EXTRA_EVENT_TEXT, text)
                putExtra(EXTRA_EVENT_BADGE, badge)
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
    private val pairingScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val notchHandler = Handler(Looper.getMainLooper())
    private val notchEventGeneration = AtomicInteger(0)
    val groupConnectionState = MutableStateFlow(GroupConnectionState.DISCONNECTED)
    val groupMembers = MutableStateFlow<List<GroupDeviceInfo>>(emptyList())
    @Volatile private var connectionStatusText = "Not connected to a group"
    @Volatile private var idleNotchTitle = "Nearbind"
    @Volatile private var idleNotchBadge = "LAN"
    @Volatile private var transientNotchEventActive = false
    @Volatile private var activeCallNotch: MirroredNotificationItem? = null
    @Volatile private var activeActionKind: String = ""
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
            ACTION_SYNC_CLIP -> {
                val requestedText = intent?.getStringExtra(EXTRA_SYNC_TEXT).orEmpty()
                if (requestedText.isNotBlank()) sendClipboardTextToTrustedDevices(requestedText)
                else triggerClipboardBroadcast(showToast = true)
            }
            ACTION_STOP_RING -> {
                if (::syncEngine.isInitialized) syncEngine.stopActiveRingAlert()
                transientNotchEventActive = false
                activeActionKind = ""
                refreshDynamicNotch()
            }
            ACTION_CALL_ACTION -> {
                val sourceId = intent.getStringExtra("sourceId").orEmpty()
                val notificationId = intent.getStringExtra("notificationId").orEmpty()
                val callAction = intent.getStringExtra("callAction").orEmpty()
                if (sourceId.isNotBlank() && notificationId.isNotBlank() && callAction.isNotBlank()) {
                    pairingScope.launch(Dispatchers.IO) {
                        val peer = resolvedRelayPeer(sourceId) ?: return@launch
                        val (ok, err) = syncEngine.sendCallAction(sourceId, notificationId, callAction, via = peer)
                        notchHandler.post {
                            if (!ok) {
                                showNotchEvent("Call control failed", err ?: "Action unavailable", 3500L, badge = "ERR")
                            } else if (callAction == "decline" || callAction == "end") {
                                MirroredNotificationStore.dismissFromRemote(this@ClipSyncService, key = "$sourceId:$notificationId", sourceId = sourceId, notificationId = notificationId)
                            }
                        }
                    }
                }
            }
            ACTION_NOTCH_EVENT -> showNotchEvent(
                intent.getStringExtra(EXTRA_EVENT_TITLE).orEmpty(),
                intent.getStringExtra(EXTRA_EVENT_TEXT).orEmpty(),
                intent.getLongExtra("durationMs", 4200L),
                badge = intent.getStringExtra(EXTRA_EVENT_BADGE).orEmpty()
            )
            ACTION_ACCEPT_SCREENSHOT -> {
                val receiptId = intent.getStringExtra("receiptId").orEmpty()
                pairingScope.launch(Dispatchers.IO) {
                    try {
                        val saved = ScreenshotReceipts.save(this@ClipSyncService, receiptId)
                        if (saved != null) showNotchEvent("Screenshot saved", saved.name)
                    } catch (error: Exception) {
                        showNotchEvent("Screenshot not saved", "Check storage access and send it again")
                    }
                }
            }
            ACTION_DISMISS_SCREENSHOT -> {
                val receiptId = intent.getStringExtra("receiptId").orEmpty()
                pairingScope.launch(Dispatchers.IO) {
                    runCatching { ScreenshotReceipts.dismiss(this@ClipSyncService, receiptId) }
                        .onFailure { android.util.Log.w("ClipSyncService", "Could not dismiss screenshot", it) }
                }
            }
        }
        return START_STICKY
    }

    override fun onCreate() {
        super.onCreate()
        instance = this
        // The initial foreground notification reads the user's capsule preference.
        // Initialize that store before building the notification on a cold service start.
        trustStore = TrustStore(this)
        pairingScope.launch(Dispatchers.IO) {
            runCatching { ScreenshotReceipts.recover(this@ClipSyncService) }
                .onFailure { android.util.Log.w("ClipSyncService", "Could not recover screenshot approvals", it) }
        }
        createNotificationChannel()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(101, buildNotification(), android.content.pm.ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(101, buildNotification())
        }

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
        var lastInviteCode: String? = null
        pairingScope.launch {
            PairingManager.state.collect { state ->
                refreshConnectionStatus()
                val invite = state.incoming
                if (invite == null) {
                    if (lastInviteId != null) getSystemService(NotificationManager::class.java)?.cancel(103)
                    lastInviteId = null
                    lastInviteCode = null
                } else if (invite.code != null && (invite.requestId != lastInviteId || invite.code != lastInviteCode)) {
                    lastInviteId = invite.requestId
                    lastInviteCode = invite.code
                    showNotchEvent("Compare code · ${invite.code}", "Confirm ${invite.name} on both devices", 10000L, badge = invite.code ?: "PAIR")
                } else if (invite.code == null && invite.requestId != lastInviteId) {
                    lastInviteId = invite.requestId
                    lastInviteCode = null
                    showNotchEvent("Trust request · ${invite.name}", "Tap to review group invitation", 8000L, badge = "PAIR")
                    val open = PendingIntent.getActivity(this@ClipSyncService, 103,
                        Intent(this@ClipSyncService, MainActivity::class.java),
                        PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
                    val notification = NotificationCompat.Builder(this@ClipSyncService, "clipshare_pairing")
                        .setSmallIcon(android.R.drawable.stat_sys_warning)
                        .setContentTitle("Nearbind trust request")
                        .setContentText("${invite.name} wants to pair with this device")
                        .setContentIntent(open).setAutoCancel(true)
                        .setPriority(NotificationCompat.PRIORITY_HIGH).build()
                    getSystemService(NotificationManager::class.java)?.notify(103, notification)
                }
            }
        }

        syncEngine.startServer(discoveryManager.deviceId, discoveryManager.deviceName)
        discoveryManager.start()
        SimCallMonitor.start(this)
        pairingScope.launch(Dispatchers.IO) {
            while (true) {
                try { refreshGroupMembersFromAdmin() } catch (_: Exception) {}
                kotlinx.coroutines.delay(5000)
            }
        }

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
        if (!MediaAutoShare.enabled(this)) return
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
    private var lastSentTargets: Set<String> = emptySet()
    private var lastReceivedText: String = ""
    private var lastReceivedTime: Long = 0L

    fun markReceivedClipboard(text: String) {
        lastReceivedText = text
        lastReceivedTime = SystemClock.elapsedRealtime()
    }

    fun clearReceivedClipboard(text: String) {
        if (lastReceivedText == text) lastReceivedTime = 0L
    }

    fun resolvedRelayPeer(targetOrSourceId: String? = null): DevicePeer? {
        if (!::discoveryManager.isInitialized) return null
        val peers = discoveryManager.peersList.value.orEmpty().distinctBy { it.id }
        val pairing = PairingManager.state.value
        if (!targetOrSourceId.isNullOrBlank()) {
            val direct = peers.firstOrNull { it.id == targetOrSourceId && PairingManager.isTrusted(it.id) }
            if (direct != null) return direct
        }
        val trusted = PairingManager.trustedPeers(peers)
        if (pairing.role == "member") {
            val adminLive = pairing.adminId?.let { id -> trusted.firstOrNull { it.id == id } }
            if (adminLive != null) return adminLive
            val pairedAdmin = pairing.adminId?.let { PairingManager.peerFor(it) }
            if (pairedAdmin != null) {
                return DevicePeer(pairedAdmin.id, pairedAdmin.name, "device", pairedAdmin.host, pairedAdmin.port)
            }
        }
        return trusted.firstOrNull()
    }

    private suspend fun refreshGroupMembersFromAdmin() {
        val pairing = PairingManager.state.value
        if (pairing.role != "member") {
            val selfList = if (pairing.role == "admin") {
                val live = (discoveryManager.peersList.value ?: emptyList()).associateBy { it.id }
                listOf(GroupDeviceInfo(discoveryManager.deviceId, discoveryManager.deviceName, "android", true)) +
                    pairing.peers.map { m ->
                        val found = live[m.id]
                        GroupDeviceInfo(m.id, found?.name ?: m.name, found?.os ?: "device", found != null)
                    }
            } else emptyList()
            if (groupMembers.value != selfList) {
                groupMembers.value = selfList
                notchHandler.post { refreshConnectionStatus() }
            }
            return
        }
        val admin = resolvedRelayPeer(pairing.adminId) ?: return
        val members = syncEngine.fetchGroupDevices(admin)
        if (members.isNotEmpty() && members != groupMembers.value) {
            groupMembers.value = members
            notchHandler.post { refreshConnectionStatus() }
        }
    }

    private fun buildLiveCallTitleAndText(call: MirroredNotificationItem): Pair<String, String> {
        val who = call.callDisplayName.ifBlank { call.title.ifBlank { call.appName } }
        val title = "$who · ${call.sourceName}"
        val subtitle = when (call.callPhase) {
            "incoming" -> "Incoming ${call.appName} call"
            "outgoing", "connecting" -> "Dialing via ${call.sourceName}"
            "active" -> "Call active · ${call.appName}"
            else -> call.message.ifBlank { "${call.appName} call" }
        }
        return title to subtitle
    }

    fun showLiveCallNotch(call: MirroredNotificationItem) {
        activeCallNotch = call
        activeActionKind = "call"
        notchHandler.post {
            if (::trustStore.isInitialized && !trustStore.isDynamicNotchEnabled()) return@post
            transientNotchEventActive = false
            val manager = getSystemService(NotificationManager::class.java) ?: return@post
            val (title, subtitle) = buildLiveCallTitleAndText(call)
            updateForegroundNotification(buildNotification(title, subtitle, badge = "CALL", actionKind = "call"), manager)
        }
    }

    fun clearLiveCallNotch() {
        val hadCall = activeCallNotch != null
        activeCallNotch = null
        if (activeActionKind == "call") activeActionKind = ""
        notchHandler.post {
            if (hadCall) {
                showNotchEvent("Call ended", "Ready for sharing", 2400L, badge = "CALL")
            } else {
                refreshDynamicNotch()
            }
        }
    }

    fun refreshDynamicNotch() {
        notchHandler.post {
            val manager = getSystemService(NotificationManager::class.java) ?: return@post
            if (::trustStore.isInitialized && !trustStore.isDynamicNotchEnabled()) {
                transientNotchEventActive = false
                updateForegroundNotification(buildNotification(), manager)
                return@post
            }
            val activeCall = activeCallNotch
            if (activeCall != null) {
                val (t, s) = buildLiveCallTitleAndText(activeCall)
                updateForegroundNotification(buildNotification(t, s, badge = "CALL", actionKind = "call"), manager)
            } else if (!transientNotchEventActive) {
                updateForegroundNotification(buildNotification(), manager)
            }
        }
    }

    fun showNotchEvent(
        title: String,
        text: String,
        durationMs: Long = 4200L,
        badge: String = "",
        actionKind: String = ""
    ) {
        if (::trustStore.isInitialized && !trustStore.isDynamicNotchEnabled() && actionKind != "ring") {
            return
        }
        val cleanTitle = title.trim().take(48).ifBlank { "Nearbind" }
        val cleanText = text.trim().take(100)
        val effectiveBadge = badge.ifBlank { notchCriticalText(cleanTitle) }
        val generation = notchEventGeneration.incrementAndGet()
        transientNotchEventActive = true
        activeActionKind = actionKind
        val manager = getSystemService(NotificationManager::class.java) ?: return
        // Refresh the active foreground-service notification through Service API.
        // Some OEM Live Alert implementations only observe this path reliably;
        // notify() alone can update the shade while leaving the capsule stale.
        updateForegroundNotification(buildNotification(cleanTitle, cleanText, badge = effectiveBadge, actionKind = actionKind), manager)
        notchHandler.postDelayed({
            if (generation == notchEventGeneration.get() && instance === this) {
                transientNotchEventActive = false
                activeActionKind = ""
                val liveCall = activeCallNotch
                if (liveCall != null && (!::trustStore.isInitialized || trustStore.isDynamicNotchEnabled())) {
                    val (t, s) = buildLiveCallTitleAndText(liveCall)
                    updateForegroundNotification(buildNotification(t, s, badge = "CALL", actionKind = "call"), manager)
                } else {
                    updateForegroundNotification(buildNotification(), manager)
                }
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
        val directOnlineCount = (discoveryManager.peersList.value ?: emptyList())
            .distinctBy { it.id }
            .count { it.id in trustedIds }
        val groupOnlineCount = if (pairing.role == "member") {
            groupMembers.value.count { it.id != discoveryManager.deviceId && it.online }
        } else {
            directOnlineCount
        }
        val onlineCount = maxOf(directOnlineCount, groupOnlineCount)
        val configured = pairing.role == "member" || (pairing.role == "admin" && pairing.peers.isNotEmpty())
        val connectivity = getSystemService(ConnectivityManager::class.java)
        val activeNetwork = connectivity?.activeNetwork
        val capabilities = activeNetwork?.let { connectivity?.getNetworkCapabilities(it) }
        val networkAvailable = capabilities?.let {
            it.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                it.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
        } == true
        val nextStatus = when {
            onlineCount > 0 -> "$onlineCount device${if (onlineCount == 1) "" else "s"} online · LAN Ready"
            !configured -> "Ready for local Wi-Fi"
            !networkAvailable -> "Group offline · waiting for network"
            else -> "Reconnecting to group"
        }
        idleNotchTitle = if (onlineCount > 0) "Nearbind Connected" else "Nearbind"
        idleNotchBadge = if (onlineCount > 0) "$onlineCount Live" else "LAN"
        groupConnectionState.value = when {
            onlineCount > 0 -> GroupConnectionState.CONNECTED
            configured && networkAvailable -> GroupConnectionState.RECONNECTING
            else -> GroupConnectionState.DISCONNECTED
        }
        if (nextStatus == connectionStatusText) return
        connectionStatusText = nextStatus
        if (!transientNotchEventActive && activeCallNotch == null) {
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

    fun showIncomingScreenshotNotification(senderName: String, fileName: String, tempFilePath: String, contentHash: String = "", senderId: String = "") {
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
        val receipt = try {
            ScreenshotReceipts.claim(this, actualHash, tempFilePath, fileName, senderId, senderName)
        } catch (error: Exception) {
            android.util.Log.w("ClipSyncService", "Could not record screenshot approval", error)
            java.io.File(tempFilePath).delete()
            showNotchEvent("Screenshot not received", "Please send it again")
            return
        }
        if (receipt == null) {
            java.io.File(tempFilePath).delete()
            return
        }

        showNotchEvent("Screenshot received", "From $senderName")
        if (trustStore.isTrusted(senderId)) {
            try {
                val saved = ScreenshotReceipts.save(this, receipt.id)
                if (saved != null) showNotchEvent("Screenshot received", "Saved from $senderName")
            } catch (error: Exception) {
                showNotchEvent("Screenshot not saved", "Check storage access and send it again")
            }
            return
        }

        fun receiptIntent(actionName: String) = Intent(this, ClipSyncService::class.java).apply {
            action = actionName
            data = android.net.Uri.parse("nearbind://screenshot/${receipt.id}/$actionName")
            putExtra("receiptId", receipt.id)
        }
        val flags = PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        val pAccept = PendingIntent.getService(this, 0, receiptIntent(ACTION_ACCEPT_SCREENSHOT), flags)
        val pDismiss = PendingIntent.getService(this, 1, receiptIntent(ACTION_DISMISS_SCREENSHOT), flags)
        val dialogIntent = Intent(this, ScreenshotDialogActivity::class.java).apply {
            this.flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP
            data = android.net.Uri.parse("nearbind://screenshot/${receipt.id}/view")
            putExtra("receiptId", receipt.id)
        }
        val pDialog = PendingIntent.getActivity(this, 2, dialogIntent, flags)
        val notification = NotificationCompat.Builder(this, "clipshare_alerts")
            .setContentTitle("📸 Screenshot from $senderName")
            .setContentText("File: $fileName - Download?")
            .setSmallIcon(android.R.drawable.ic_menu_camera)
            .setPriority(NotificationCompat.PRIORITY_MAX)
            .setCategory(NotificationCompat.CATEGORY_CALL)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)
            .setFullScreenIntent(pDialog, true)
            .setContentIntent(pDialog)
            .setDeleteIntent(pDismiss)
            .setTimeoutAfter(15 * 60 * 1000L)
            .setAutoCancel(false)
            .addAction(android.R.drawable.ic_menu_save, "📥 Download", pAccept)
            .addAction(android.R.drawable.ic_menu_close_clear_cancel, "Dismiss", pDismiss)
            .build()
        getSystemService(NotificationManager::class.java)?.notify(receipt.tag, ScreenshotReceipts.NOTIFICATION_ID, notification)

        // The notification owns the approval flow. Launching the activity here as
        // well races its full-screen intent and can show two approval prompts.
    }

    fun triggerClipboardBroadcast(showToast: Boolean = false) {
        val now = SystemClock.elapsedRealtime()

        val clipboardManager = getSystemService(CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboardManager.primaryClip
        if (clip != null && clip.itemCount > 0) {
            val item = clip.getItemAt(0)
            val text = item.text?.toString() ?: ""
            val uri = item.uri
            val rawPeers = discoveryManager.peersList.value ?: emptyList()
            val peers = PairingManager.trustedPeers(rawPeers.distinctBy { it.id })
            val targets = peers.map { "${it.id}@${it.host}:${it.port}" }.toSet()

            // Check if text is same as already synced or empty
            if (text.isNotBlank()) {
                if (!showToast && text == lastReceivedText && now - lastReceivedTime < 3000) return
                if (!showToast && text == lastSentText && targets == lastSentTargets && now - lastSentTime < 1500) return
                sendClipboardTextToTrustedDevices(text, peers, targets, now)
            } else if (uri != null) {
                val uriStr = uri.toString()
                if (!showToast && uriStr == lastSentText && targets == lastSentTargets && now - lastSentTime < 1500) return
                if (peers.isEmpty()) return
                lastSentText = uriStr
                lastSentTime = now
                lastSentTargets = targets

                peers.forEach { peer ->
                    this@ClipSyncService.syncEngine.sendFileToPeer(uri, peer, onComplete = { ok, _ ->
                        if (!ok) notchHandler.post { if (lastSentTime == now) lastSentTime = 0L }
                    })
                }
                val targetCount = maxOf(peers.size, groupMembers.value.count { it.id != discoveryManager.deviceId && it.online })
                showNotchEvent("Image synced", "Sent to $targetCount device(s)", 3500L, badge = "SENT")
            }
        }
    }

    fun sendClipboardTextToTrustedDevices(
        text: String,
        peers: List<DevicePeer> = PairingManager.trustedPeers((discoveryManager.peersList.value ?: emptyList()).distinctBy { it.id }),
        targets: Set<String> = peers.map { "${it.id}@${it.host}:${it.port}" }.toSet(),
        now: Long = SystemClock.elapsedRealtime()
    ) {
        if (text.isBlank()) return
        android.util.Log.i("ClipboardDispatch", "Sending to ${peers.size} trusted peer(s)")
        if (peers.isEmpty()) {
            showNotchEvent("Clipboard not sent", "No trusted devices are online", 3500L, badge = "ERR")
            return
        }
        lastSentText = text
        lastSentTime = now
        lastSentTargets = targets
        val pending = java.util.concurrent.atomic.AtomicInteger(peers.size)
        val successes = java.util.concurrent.atomic.AtomicInteger(0)
        peers.forEach { peer ->
            syncEngine.sendTextToPeer(text, peer, discoveryManager.deviceId, discoveryManager.deviceName, onComplete = { ok ->
                if (ok) successes.incrementAndGet()
                if (pending.decrementAndGet() == 0) notchHandler.post {
                    val sent = successes.get()
                    android.util.Log.i("ClipboardDispatch", "Delivery result: $sent/${peers.size}")
                    val preview = text.trim().replace('\n', ' ').take(40)
                    if (sent > 0) showNotchEvent(
                        "Clipboard synced",
                        if (preview.isNotBlank()) "$preview · sent to $sent device(s)" else "Sent to $sent device(s)",
                        3500L,
                        badge = "SENT"
                    ) else showNotchEvent("Clipboard not sent", "No trusted devices received it", 3500L, badge = "ERR")
                }
            }, broadcastToGroup = PairingManager.state.value.role == "member" && peer.id == PairingManager.state.value.adminId)
        }
    }

    override fun onDestroy() {
        SimCallMonitor.stop(this)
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
                "Nearbind Persistent Status",
                NotificationManager.IMPORTANCE_LOW
            ).apply {
                description = "Keeps Nearbind active and prevents notification dismissal"
                setShowBadge(false)
                lockscreenVisibility = Notification.VISIBILITY_PUBLIC
                setSound(null, null)
                enableVibration(false)
            }
            val manager = getSystemService(NotificationManager::class.java)
            manager.createNotificationChannel(channel)
            manager.createNotificationChannel(NotificationChannel("clipshare_pairing", "Pairing requests", NotificationManager.IMPORTANCE_HIGH))
            manager.createNotificationChannel(NotificationChannel("clipshare_alerts", "Screenshots & Alerts", NotificationManager.IMPORTANCE_HIGH))
        }
    }

    private fun buildNotification(
        title: String = idleNotchTitle,
        text: String = connectionStatusText,
        badge: String = idleNotchBadge,
        actionKind: String = activeActionKind
    ): Notification {
        val notchEnabled = trustStore.isDynamicNotchEnabled()
        val openIntent = PendingIntent.getActivity(this, 1,
            Intent(this, MainActivity::class.java).apply {
                flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP
            }, PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)
        // A separate transparent task obtains clipboard focus without bringing
        // the main Nearbind task to the foreground on notification taps.
        val syncClipIntent = Intent(this, ClipboardDispatchActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_NO_ANIMATION or Intent.FLAG_ACTIVITY_EXCLUDE_FROM_RECENTS
        }
        val syncClipPendingIntent = PendingIntent.getActivity(
            this,
            105,
            syncClipIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
        )
        val quitIntent = PendingIntent.getService(this, 102,
            Intent(this, ClipSyncService::class.java).setAction(ACTION_QUIT),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE)

        val builder = NotificationCompat.Builder(this, "clipshare_persistent_service")
            .setContentTitle(if (notchEnabled || actionKind == "ring") title else "Nearbind")
            .setContentText(if (notchEnabled || actionKind == "ring") text else "Background sync active")
            .setSmallIcon(R.drawable.ic_nearbind_status)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setContentIntent(openIntent)
            .setOngoing(true)
            .setAutoCancel(false)
            .setOnlyAlertOnce(true)
            .setCategory(if (actionKind == "call") NotificationCompat.CATEGORY_CALL else NotificationCompat.CATEGORY_SERVICE)
            .setVisibility(NotificationCompat.VISIBILITY_PUBLIC)

        if (actionKind == "ring") {
            val stopRingIntent = PendingIntent.getService(
                this, 104,
                Intent(this, ClipSyncService::class.java).setAction(ACTION_STOP_RING),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
            )
            builder.addAction(android.R.drawable.ic_lock_silent_mode, "Silence", stopRingIntent)
            builder.addAction(android.R.drawable.ic_menu_send, "Send Clipboard", syncClipPendingIntent)
        } else if (actionKind == "call" && activeCallNotch != null && notchEnabled) {
            val call = activeCallNotch!!
            val callActions = call.callActions.take(2)
            callActions.forEachIndexed { index, act ->
                val actIntent = PendingIntent.getService(
                    this, 200 + index,
                    Intent(this, ClipSyncService::class.java).apply {
                        action = ACTION_CALL_ACTION
                        putExtra("sourceId", call.sourceId)
                        putExtra("notificationId", call.notificationId)
                        putExtra("callAction", act.id)
                    },
                    PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE
                )
                builder.addAction(android.R.drawable.ic_menu_call, act.label, actIntent)
            }
            if (callActions.isEmpty()) {
                builder.addAction(android.R.drawable.ic_menu_send, "Send Clipboard", syncClipPendingIntent)
            }
        } else {
            builder.addAction(android.R.drawable.ic_menu_send, "📤 Send Clipboard", syncClipPendingIntent)
            builder.addAction(android.R.drawable.ic_menu_close_clear_cancel, "Quit Nearbind", quitIntent)
        }

        if (Build.VERSION.SDK_INT >= 34) {
            builder.setForegroundServiceBehavior(NotificationCompat.FOREGROUND_SERVICE_IMMEDIATE)
        }
        builder.addExtras(Bundle().apply {
            val promote = notchEnabled && Build.VERSION.SDK_INT >= 36
            putBoolean("android.requestPromotedOngoing", promote)
            if (notchEnabled) {
                putString("android.shortCriticalText", badge.take(10).ifBlank { notchCriticalText(title) })
            }
        })
        val notification = builder.build()
        notification.flags = notification.flags or Notification.FLAG_ONGOING_EVENT or Notification.FLAG_NO_CLEAR or Notification.FLAG_FOREGROUND_SERVICE
        return notification
    }

    private fun notchCriticalText(title: String): String = when {
        title == "Nearbind" -> idleNotchBadge
        title.contains("clipboard", ignoreCase = true) -> "Clipboard"
        title.contains("call", ignoreCase = true) -> "Call"
        title.contains("ring", ignoreCase = true) || title.contains("find my", ignoreCase = true) -> "Ring"
        title.contains("screenshot", ignoreCase = true) || title.contains("image", ignoreCase = true) || title.contains("photo", ignoreCase = true) -> "Photo"
        title.contains("pdf", ignoreCase = true) -> "PDF"
        title.contains("file", ignoreCase = true) -> "File"
        title.contains("screen sharing", ignoreCase = true) -> "Sharing"
        title.contains("pair", ignoreCase = true) || title.contains("trust", ignoreCase = true) -> "Pairing"
        title.contains("error", ignoreCase = true) || title.contains("failed", ignoreCase = true) -> "Error"
        else -> title.take(8)
    }
}
