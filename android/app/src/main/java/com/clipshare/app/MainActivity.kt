package com.clipshare.app

import android.content.ClipData
import android.content.ClipboardManager
import android.content.ComponentName
import android.content.Context
import android.content.BroadcastReceiver
import android.content.IntentFilter
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import androidx.activity.compose.BackHandler
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.material.icons.filled.Home
import androidx.compose.material.icons.filled.Menu
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material.icons.filled.DarkMode
import androidx.compose.material.icons.filled.LightMode
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.slideInVertically
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.relocation.BringIntoViewRequester
import androidx.compose.foundation.relocation.bringIntoViewRequester
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.AttachFile
import androidx.compose.material.icons.filled.Call
import androidx.compose.material.icons.filled.Cast
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Computer
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.ExpandLess
import androidx.compose.material.icons.filled.ExpandMore
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Notifications
import androidx.compose.material.icons.filled.NotificationsActive
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PhoneAndroid
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
import androidx.compose.material.icons.filled.TouchApp
import androidx.core.content.FileProvider
import java.io.File
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.sin

enum class GroupConnectionState(val color: Color, val signalLevel: Float) {
    CONNECTED(Color(0xFF30D158), 1f),
    RECONNECTING(Color(0xFFFF9F0A), 0.30f),
    DISCONNECTED(Color(0xFF858A93), 0f)
}

@Composable
private fun ConnectionSignalPill(state: GroupConnectionState, onlineCount: Int, hasTrustedDevices: Boolean) {
    val amplitudeDp by animateFloatAsState(
        targetValue = 4.8f * state.signalLevel,
        animationSpec = tween(420),
        label = "signal-amplitude"
    )
    val color by animateColorAsState(state.color, tween(420), label = "heartbeat-color")
    val animation = rememberInfiniteTransition(label = "signal-flow")
    val phase by animation.animateFloat(
        initialValue = 0f,
        targetValue = 1f,
        animationSpec = infiniteRepeatable(tween(1800, easing = LinearEasing), RepeatMode.Restart),
        label = "signal-phase"
    )

    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(999.dp))
            .background(color.copy(alpha = 0.09f))
            .padding(horizontal = 7.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp)
    ) {
        Text(
            text = when (state) {
                GroupConnectionState.CONNECTED -> "$onlineCount online"
                GroupConnectionState.RECONNECTING -> "Reconnecting"
                GroupConnectionState.DISCONNECTED -> if (hasTrustedDevices) "Offline" else "Ready to pair"
            },
            fontSize = 10.sp,
            fontWeight = FontWeight.SemiBold,
            color = color,
            maxLines = 1
        )
        Canvas(Modifier.size(width = 38.dp, height = 16.dp)) {
            val width = size.width
            val centerY = size.height / 2f
            val amplitude = amplitudeDp.dp.toPx()
            val baseline = Path().apply {
                moveTo(0f, centerY)
                lineTo(width, centerY)
            }
            drawPath(baseline, color.copy(alpha = 0.38f), style = androidx.compose.ui.graphics.drawscope.Stroke(width = 1.dp.toPx(), cap = StrokeCap.Round))

            val waveform = Path()
            val step = 1.dp.toPx().coerceAtLeast(1f)
            var x = 0f
            while (x <= width) {
                // A continuously evaluated sine keeps the flow smooth with no frame loop seam.
                val signal = sin(((x / width - phase) * 2f * PI.toFloat() * 1.5f).toDouble()).toFloat()
                val y = centerY - signal * amplitude
                if (x == 0f) waveform.moveTo(x, y) else waveform.lineTo(x, y)
                x += step
            }
            if (amplitude > 0.1f) {
                drawPath(waveform, color.copy(alpha = 0.20f), style = androidx.compose.ui.graphics.drawscope.Stroke(width = 3.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            }
            drawPath(waveform, color, style = androidx.compose.ui.graphics.drawscope.Stroke(width = 1.4.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round))
            drawCircle(color, radius = 1.5.dp.toPx(), center = androidx.compose.ui.geometry.Offset(phase * width, centerY))
        }
    }
}

class MainActivity : ComponentActivity() {

    private var notificationSyncEnabledState by mutableStateOf(false)
    private var notificationAccessGrantedState by mutableStateOf(false)

    private val quitReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ClipSyncService.ACTION_QUIT) finishAffinity()
        }
    }

    private val _livePeers = MutableStateFlow<List<DevicePeer>>(emptyList())
    private val _groupMembers = MutableStateFlow<List<GroupDeviceInfo>>(emptyList())
    private val _selfDeviceId = MutableStateFlow("")
    private val _connectionState = MutableStateFlow(GroupConnectionState.DISCONNECTED)
    private val _mediaState = MutableStateFlow(MediaState())
    private var selectedMediaDesktopId: String? = null
    private var automaticSharingEnabled by mutableStateOf(false)
    private var syncService: ClipSyncService? = null
    private var isBound = false
    private val clipboardManager by lazy { getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager }
    private val clipboardChangeListener = ClipboardManager.OnPrimaryClipChangedListener {
        captureLocalClipboard()
        SimCallMonitor.start(this)
    }

    override fun onRequestPermissionsResult(requestCode: Int, permissions: Array<String>, grantResults: IntArray) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode == 102) {
            val granted = checkSelfPermission(mediaPermission()) == android.content.pm.PackageManager.PERMISSION_GRANTED
            setAutomaticSharing(granted)
            if (!granted) android.widget.Toast.makeText(this,
                "Automatic sharing requires access to all photos. Manual sharing remains available.",
                android.widget.Toast.LENGTH_LONG).show()
        }
        SimCallMonitor.start(this)
    }

    private fun setAutomaticSharing(enabled: Boolean) {
        MediaAutoShare.setEnabled(this, enabled)
        automaticSharingEnabled = enabled
    }

    private fun mediaPermission(): String = if (Build.VERSION.SDK_INT >= 33)
        android.Manifest.permission.READ_MEDIA_IMAGES else android.Manifest.permission.READ_EXTERNAL_STORAGE

    private fun showMediaAutoShareSettings() {
        val enabled = MediaAutoShare.enabled(this)
        val dialog = android.app.AlertDialog.Builder(nearbindDialogContext(this))
            .setTitle(if (enabled) "Automatic media sharing is on" else "Automatic media sharing")
            .setMessage("When enabled, Nearbind monitors new photos and screenshots in your media library and automatically sends them to your paired devices on the local network. This can include private images. Only enable it for devices you trust.")
        if (enabled) {
            dialog.setPositiveButton("Turn off") { _, _ -> setAutomaticSharing(false) }
                .setNegativeButton("Cancel", null)
        } else {
            dialog.setPositiveButton("Enable") { _, _ ->
                if (checkSelfPermission(mediaPermission()) == android.content.pm.PackageManager.PERMISSION_GRANTED)
                    setAutomaticSharing(true)
                else {
                    val permissions = if (Build.VERSION.SDK_INT >= 34)
                        arrayOf(mediaPermission(), android.Manifest.permission.READ_MEDIA_VISUAL_USER_SELECTED)
                    else arrayOf(mediaPermission())
                    requestPermissions(permissions, 102)
                }
            }.setNegativeButton("Cancel", null)
        }
        dialog.show()
    }

    private fun captureLocalClipboard() {
        runCatching {
            val text = clipboardManager.primaryClip?.getItemAt(0)?.text?.toString().orEmpty()
            ClipboardHistoryStore.get(this).add(text)
        }
    }

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(className: ComponentName, service: IBinder) {
            val binder = service as ClipSyncService.LocalBinder
            val s = binder.getService()
            syncService = s
            isBound = true
            _selfDeviceId.value = s.discoveryManager.deviceId
            lifecycleScope.launch {
                s.groupConnectionState.collect { _connectionState.value = it }
            }
            lifecycleScope.launch {
                s.groupMembers.collect { _groupMembers.value = it }
            }
            if (hasWindowFocus()) captureLocalClipboard()

            runOnUiThread {
                s.discoveryManager.peersList.observe(this@MainActivity) { peerList ->
                    _livePeers.value = peerList
                }
            }
        }

        override fun onServiceDisconnected(arg0: ComponentName) {
            isBound = false
            syncService = null
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        ConnectedHome.load(this)
        super.onCreate(savedInstanceState)
        androidx.core.view.WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = !ConnectedHome.isDark
            isAppearanceLightNavigationBars = !ConnectedHome.isDark
        }
        if (intent.getBooleanExtra("open_callback_setup", false)) {
            intent.removeExtra("open_callback_setup")
            startActivity(Intent(this, CallbackActivity::class.java).putExtra("setup_only", true))
        }
        val quitFilter = IntentFilter(ClipSyncService.ACTION_QUIT)
        androidx.core.content.ContextCompat.registerReceiver(
            this, quitReceiver, quitFilter, androidx.core.content.ContextCompat.RECEIVER_NOT_EXPORTED
        )

        // Poll media state from selected/available desktop (direct or Admin-relayed) every 2.5s
        lifecycleScope.launch(kotlinx.coroutines.Dispatchers.IO) {
            while (true) {
                try {
                    val endpoint = resolvedDesktopEndpoint(selectedMediaDesktopId)
                    if (endpoint != null) {
                        val (peer, targetId) = endpoint
                        val url = java.net.URL("http://${PairingManager.formatUrlHost(peer.host)}:${peer.port}/api/media")
                        val conn = url.openConnection() as java.net.HttpURLConnection
                        conn.connectTimeout = 1500
                        conn.readTimeout = 1500
                        PairingManager.sign(peer.id, "GET", "/api/media").forEach { (key, value) -> conn.setRequestProperty(key, value) }
                        if (targetId.isNotEmpty()) conn.setRequestProperty("X-ClipShare-Target-Id", targetId)
                        if (conn.responseCode == 200) {
                            val stream = conn.inputStream.bufferedReader().use { it.readText() }
                            val json = org.json.JSONObject(stream)
                            _mediaState.value = parseMediaState(json)
                        }
                        conn.disconnect()
                    } else _mediaState.value = MediaState()
                } catch (_: Exception) { _mediaState.value = MediaState() }
                kotlinx.coroutines.delay(2500)
            }
        }

        val permissionsToRequest = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                permissionsToRequest.add(android.Manifest.permission.POST_NOTIFICATIONS)
            }
        }
        if (permissionsToRequest.isNotEmpty()) {
            requestPermissions(permissionsToRequest.toTypedArray(), 101)
        }

        val serviceIntent = Intent(this, ClipSyncService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(serviceIntent)
        } else {
            startService(serviceIntent)
        }
        bindService(serviceIntent, connection, Context.BIND_AUTO_CREATE)

        var initialText = ""
        if (intent?.action == Intent.ACTION_SEND && intent.type == "text/plain") {
            initialText = intent.getStringExtra(Intent.EXTRA_TEXT) ?: ""
        }

        setContent {
            // Connected Home presentation theme
            NearBindTheme {
                Surface(
                    modifier = Modifier.fillMaxSize(),
                    color = MaterialTheme.colorScheme.background
                ) {
                    val peersState by _livePeers.collectAsState()
                    val groupMembersState by _groupMembers.collectAsState()
                    val selfIdState by _selfDeviceId.collectAsState()
                    val pairingState by PairingManager.state.collectAsState()
                    val connectionState by _connectionState.collectAsState()
                    val mediaState by _mediaState.collectAsState()
                    val mirroredNotifs by MirroredNotificationStore.items.collectAsState()
                    val activeCall by MirroredNotificationStore.activeCall.collectAsState()
                    val clipboardItems by ClipboardHistoryStore.get(this@MainActivity).items.collectAsState()
                    val fileHistoryState by FileHistoryStore.getInstance(this@MainActivity).records.collectAsState()
                    val trustStore = remember { TrustStore(this@MainActivity) }
                    var dynamicNotchEnabled by remember { mutableStateOf(trustStore.isDynamicNotchEnabled()) }

                    ModernClipScreen(
                        initialText = initialText,
                        clipboardItems = clipboardItems,
                        onCopyClip = { text ->
                            syncService?.markReceivedClipboard(text)
                            clipboardManager.setPrimaryClip(ClipData.newPlainText("Nearbind", text))
                        },
                        onClearClips = { ClipboardHistoryStore.get(this@MainActivity).clear() },
                        selfDeviceId = selfIdState,
                        peers = peersState,
                        groupMembers = groupMembersState,
                        pairing = pairingState,
                        connectionState = connectionState,
                        activeCall = activeCall,
                        mirroredNotifications = mirroredNotifs,
                        dynamicNotchEnabled = dynamicNotchEnabled,
                        onToggleDynamicNotch = { enabled ->
                            dynamicNotchEnabled = enabled
                            trustStore.setDynamicNotchEnabled(enabled)
                            syncService?.refreshDynamicNotch()
                        },
                        onCallAction = { callItem, action -> sendCallAction(callItem, action) },
                        onDismissMirroredNotification = { item -> dismissMirroredNotification(item) },
                        onClearMirroredNotifications = { MirroredNotificationStore.clearAll(this@MainActivity) },
                        onBecomeAdmin = { pairingAction { PairingManager.becomeAdmin() } },
                        onRelinquishAdmin = { pairingAction { PairingManager.relinquishAdmin() } },
                        onInvite = { peer -> pairingAction { PairingManager.invite(peer) } },
                        onAcceptInvite = { pairingAction { PairingManager.accept() } },
                        onDeclineInvite = { PairingManager.decline() },
                        onConfirmInvite = { id -> pairingAction { PairingManager.confirm(id) } },
                        onRevoke = { id -> pairingAction { PairingManager.revoke(id) } },
                        media = mediaState,
                        fileHistory = fileHistoryState,
                        onSendToPeer = { peer, text -> sendText(peer, text) },
                        onSendFileToPeer = { peer, uri -> sendFile(peer, uri) },
                        onSendToGroupMember = { member, text -> sendTextToGroupMember(member, text) },
                        onSendFileToGroupMember = { member, uri -> sendFileToGroupMember(member, uri) },
                        onPingPeer = { peer -> pingPeer(peer) },
                        onPingGroupMember = { member -> pingGroupMember(member) },
                        onBroadcast = { text -> broadcastText(text) },
                        onAddManualIp = { ip -> syncService?.discoveryManager?.addManualPeer(ip) },
                        onReadClipboard = {
                            val clip = clipboardManager.primaryClip
                            if (clip != null && clip.itemCount > 0) {
                                clip.getItemAt(0).text?.toString() ?: ""
                            } else ""
                        },
                        onOpenTouchpad = { targetId -> openTouchpad(targetId) },
                        onOpenMirror = { targetId -> openScreenMirror(targetId) },
                        onSharePhoneScreen = { peer, targetId, targetName -> openPhoneShare(peer, targetId, targetName) },
                        onSharePhoneScreenToMember = { member -> sharePhoneToGroupMember(member) },
                        onSelectMediaDesktop = { id -> selectedMediaDesktopId = id },
                        onMediaControl = { act -> controlMedia(act) },
                        onOpenHistoryFile = { record -> openHistoryFile(record) },
                        onDeleteHistoryFile = { record ->
                            val builder = android.app.AlertDialog.Builder(nearbindDialogContext(this@MainActivity))
                                .setTitle("Manage ${record.fileName}")
                                .setMessage("Remove history keeps the file. Delete received file removes the received copy.")
                                .setNegativeButton("Cancel", null)
                                .setNeutralButton("Remove history") { _, _ -> FileHistoryStore.getInstance(this@MainActivity).removeRecord(record.id) }
                            if (record.direction == "RECEIVED") builder.setPositiveButton("Delete received file") { _, _ ->
                                runCatching {
                                    record.uriString?.let { contentResolver.delete(Uri.parse(it), null, null) }
                                    record.filePath?.let { File(it).delete() }
                                    FileHistoryStore.getInstance(this@MainActivity).removeRecord(record.id)
                                }.onFailure { ClipSyncService.publishNotchEvent(this@MainActivity, "Could not delete file", it.message ?: "Try again") }
                            }
                            builder.show()
                        },
                        onResendHistoryFile = { record ->
                            val uri = record.uriString?.let(Uri::parse) ?: record.filePath?.let { Uri.fromFile(File(it)) }
                            if (uri != null) startActivity(Intent(this@MainActivity, ShareReceiveActivity::class.java).apply {
                                action = Intent.ACTION_SEND; type = "*/*"; putExtra(Intent.EXTRA_STREAM, uri)
                            })
                        },
                        onClearFileHistory = { FileHistoryStore.getInstance(this@MainActivity).clearHistory() },
                        onRescan = { syncService?.discoveryManager?.rescan() },
                        notificationSyncEnabled = notificationSyncEnabledState,
                        notificationAccessGranted = notificationAccessGrantedState,
                        onOpenNotificationSettings = { startActivity(Intent(this@MainActivity, NotificationSyncSettingsActivity::class.java)) },
                        automaticSharingEnabled = automaticSharingEnabled,
                        onAutomaticSharingChange = { enabled -> if (enabled) showMediaAutoShareSettings() else setAutomaticSharing(false) },
                        onOpenMediaSettings = { showMediaAutoShareSettings() },
                        onOpenPrivacyPolicy = {
                            val intent = Intent(Intent.ACTION_VIEW, Uri.parse("https://chandradeepkumar16.github.io/NearBind/privacy.html"))
                            runCatching { startActivity(intent) }
                        }
                    )
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        automaticSharingEnabled = MediaAutoShare.enabled(this)
        notificationSyncEnabledState = NotificationSyncPreferences.enabled(this)
        notificationAccessGrantedState = NotificationSyncPreferences.listenerAllowed(this)
        clipboardManager.addPrimaryClipChangedListener(clipboardChangeListener)
        val serviceIntent = Intent(this, ClipSyncService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(serviceIntent)
        } else {
            startService(serviceIntent)
        }
        captureLocalClipboard()
        SimCallMonitor.start(this)
    }

    override fun onPause() {
        clipboardManager.removePrimaryClipChangedListener(clipboardChangeListener)
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) captureLocalClipboard()
    }

    private fun resolvedAdminPeer(): DevicePeer? {
        val state = PairingManager.state.value
        val adminId = state.adminId ?: return null
        val live = _livePeers.value.firstOrNull { it.id == adminId && PairingManager.isTrusted(it.id) }
        if (live != null) return live
        val stored = state.peers.firstOrNull { it.id == adminId } ?: return null
        return DevicePeer(stored.id, stored.name, "device", stored.host, stored.port)
    }

    private fun resolvedDesktopEndpoint(preferredId: String? = null): Pair<DevicePeer, String>? {
        val directDesktops = PairingManager.trustedPeers(_livePeers.value.distinctBy { it.id })
            .filter { isDesktopOs(it.os) }
        if (!preferredId.isNullOrBlank()) {
            val directMatch = directDesktops.firstOrNull { it.id == preferredId }
            if (directMatch != null) return directMatch to ""
            val siblingMember = _groupMembers.value.firstOrNull {
                it.id == preferredId && it.id != _selfDeviceId.value && it.online && isDesktopOs(it.os)
            }
            if (siblingMember != null) {
                resolvedAdminPeer()?.let { admin -> return admin to siblingMember.id }
            }
        }
        directDesktops.firstOrNull()?.let { return it to "" }
        val anySiblingDesktop = _groupMembers.value.firstOrNull {
            it.id != _selfDeviceId.value && it.online && isDesktopOs(it.os)
        }
        if (anySiblingDesktop != null) {
            resolvedAdminPeer()?.let { admin -> return admin to anySiblingDesktop.id }
        }
        PairingManager.trustedPeers(_livePeers.value).firstOrNull()?.let { return it to "" }
        return null
    }

    private fun sendText(peer: DevicePeer, text: String, targetId: String = "", targetLabel: String = peer.name) {
        val s = syncService ?: return
        val progressId = java.util.UUID.randomUUID().toString()
        SendProgressStore.update(SendProgress(progressId, "Clipboard", targetLabel, "Sending"))
        val preview = text.trim().replace('\n', ' ').take(40)
        s.syncEngine.sendTextToPeer(
            text = text,
            peer = peer,
            deviceId = s.discoveryManager.deviceId,
            deviceName = s.discoveryManager.deviceName,
            onComplete = { ok ->
                SendProgressStore.update(SendProgress(progressId, "Clipboard", targetLabel, if (ok) "Sent" else "Failed"))
                runOnUiThread {
                    ClipSyncService.publishNotchEvent(
                        this,
                        if (ok) "Clipboard · $targetLabel" else "Clipboard not sent",
                        if (ok && preview.isNotBlank()) preview else targetLabel,
                        badge = if (ok) "SENT" else "ERR"
                    )
                }
            },
            groupTargetId = directDestination(peer.id, targetId)
        )
    }

    private fun sendTextToGroupMember(member: GroupDeviceInfo, text: String) {
        val direct = PairingManager.trustedPeers(_livePeers.value).firstOrNull { it.id == member.id }
        if (direct != null) {
            sendText(direct, text)
            return
        }
        val admin = resolvedAdminPeer() ?: run {
            ClipSyncService.publishNotchEvent(this, "Admin offline", "Cannot reach ${member.name}", badge = "ERR")
            return
        }
        sendText(admin, text, targetId = member.id, targetLabel = member.name)
    }

    private fun pairingAction(action: suspend () -> Unit) {
        lifecycleScope.launch {
            try { action() }
            catch (error: Exception) {
                ClipSyncService.publishNotchEvent(this@MainActivity, "Pairing failed", error.message ?: "Try again", badge = "ERR")
            }
        }
    }

    private fun isDesktopOs(os: String): Boolean {
        val lower = os.lowercase()
        return lower.contains("win") || lower.contains("mac") || lower.contains("darwin") || lower.contains("linux")
    }

    private fun openTouchpad(preferredId: String? = null) {
        selectedMediaDesktopId = preferredId ?: selectedMediaDesktopId
        val resolved = resolvedDesktopEndpoint(preferredId)
        if (resolved != null) {
            val (target, relayTargetId) = resolved
            val intent = Intent(this, TouchpadActivity::class.java).apply {
                putExtra("peerId", target.id)
                putExtra("targetId", relayTargetId)
                putExtra("peerHost", target.host)
                putExtra("peerPort", target.port)
            }
            startActivity(intent)
        } else {
            ClipSyncService.publishNotchEvent(this, "No desktop connected", "Pair a Mac or Windows PC first", badge = "ERR")
        }
    }

    private fun openScreenMirror(preferredId: String? = null) {
        selectedMediaDesktopId = preferredId ?: selectedMediaDesktopId
        val resolved = resolvedDesktopEndpoint(preferredId)
        if (resolved != null) {
            val (target, relayTargetId) = resolved
            val displayName = if (relayTargetId.isNotEmpty()) {
                _groupMembers.value.firstOrNull { it.id == relayTargetId }?.name ?: target.name
            } else target.name
            val intent = Intent(this, ScreenMirrorActivity::class.java).apply {
                putExtra("peerId", target.id)
                putExtra("targetId", relayTargetId)
                putExtra("peerName", displayName)
                putExtra("peerHost", target.host)
                putExtra("peerPort", target.port)
            }
            startActivity(intent)
        } else {
            ClipSyncService.publishNotchEvent(this, "No desktop connected", "Pair a Mac or Windows PC first", badge = "ERR")
        }
    }

    private fun openPhoneShare(peer: DevicePeer, targetId: String = "", targetName: String = peer.name) {
        if (!PairingManager.isTrusted(peer.id)) {
            ClipSyncService.publishNotchEvent(this, "Device not trusted", "Trust it before sharing", badge = "ERR")
            return
        }
        startActivity(Intent(this, PhoneShareActivity::class.java).apply {
            putExtra("peerId", peer.id)
            putExtra("targetId", targetId)
            putExtra("peerName", targetName)
            putExtra("peerHost", peer.host)
            putExtra("peerPort", peer.port)
        })
    }

    private fun sharePhoneToGroupMember(member: GroupDeviceInfo) {
        val direct = PairingManager.trustedPeers(_livePeers.value).firstOrNull { it.id == member.id }
        if (direct != null) {
            openPhoneShare(direct)
            return
        }
        val admin = resolvedAdminPeer() ?: run {
            ClipSyncService.publishNotchEvent(this, "Admin offline", "Cannot share screen with ${member.name}", badge = "ERR")
            return
        }
        openPhoneShare(admin, targetId = member.id, targetName = member.name)
    }

    private fun sendFile(peer: DevicePeer, uri: Uri, targetId: String = "", targetLabel: String = peer.name) {
        val s = syncService ?: return
        s.markManuallySharedImage(uri)
        s.syncEngine.sendFileToPeer(uri, peer, onComplete = { ok, name ->
            runOnUiThread {
                val badge = if (!ok) "ERR" else when (name.substringAfterLast('.', "").lowercase()) {
                    "jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp" -> "IMG"
                    "pdf" -> "PDF"
                    else -> "FILE"
                }
                ClipSyncService.publishNotchEvent(this, if (ok) "File sent · $targetLabel" else "File not sent", name, badge = badge)
            }
        }, groupTargetId = directDestination(peer.id, targetId))
    }

    private fun sendFileToGroupMember(member: GroupDeviceInfo, uri: Uri) {
        val direct = PairingManager.trustedPeers(_livePeers.value).firstOrNull { it.id == member.id }
        if (direct != null) {
            sendFile(direct, uri)
            return
        }
        val admin = resolvedAdminPeer() ?: run {
            ClipSyncService.publishNotchEvent(this, "Admin offline", "Cannot reach ${member.name}", badge = "ERR")
            return
        }
        sendFile(admin, uri, targetId = member.id, targetLabel = member.name)
    }

    private fun pingPeer(peer: DevicePeer, targetId: String = "", targetLabel: String = peer.name) {
        val s = syncService ?: return
        lifecycleScope.launch {
            val ok = s.syncEngine.pingPeer(peer, targetId)
            ClipSyncService.publishNotchEvent(
                this@MainActivity,
                if (ok) "Pinged $targetLabel" else "Ping failed",
                if (ok) "Ring alert sent to $targetLabel" else "$targetLabel did not respond",
                badge = if (ok) "RING" else "ERR"
            )
        }
    }

    private fun pingGroupMember(member: GroupDeviceInfo) {
        val direct = PairingManager.trustedPeers(_livePeers.value).firstOrNull { it.id == member.id }
        if (direct != null) {
            pingPeer(direct)
            return
        }
        val admin = resolvedAdminPeer() ?: return
        pingPeer(admin, targetId = member.id, targetLabel = member.name)
    }

    private fun sendCallAction(item: MirroredNotificationItem, action: String) {
        val s = syncService ?: return
        val via = s.resolvedRelayPeer(item.sourceId) ?: return
        lifecycleScope.launch {
            val (ok, err) = s.syncEngine.sendCallAction(item.sourceId, item.notificationId, action, via)
            if (!ok) {
                ClipSyncService.publishNotchEvent(this@MainActivity, "Call control failed", err ?: "Unavailable", badge = "ERR")
            } else if (action == "decline" || action == "end") {
                MirroredNotificationStore.dismissFromRemote(this@MainActivity, key = item.key, sourceId = item.sourceId, notificationId = item.notificationId)
            }
        }
    }

    private fun dismissMirroredNotification(item: MirroredNotificationItem) {
        MirroredNotificationStore.dismissFromRemote(this, key = item.key, sourceId = item.sourceId, notificationId = item.notificationId, revision = item.revision)
        val s = syncService ?: return
        val via = s.resolvedRelayPeer(item.sourceId) ?: return
        lifecycleScope.launch {
            s.syncEngine.propagateNotificationDismiss(item, via)
        }
    }

    private fun broadcastText(text: String) {
        val s = syncService ?: return
        val selfId = s.discoveryManager.deviceId
        val peers = PairingManager.trustedPeers(_livePeers.value.distinctBy { it.id }).filter { it.id != selfId }
        val siblings = if (PairingManager.state.value.role == "member") {
            _groupMembers.value.filter { it.id != selfId && it.id != PairingManager.state.value.adminId && it.online }
        } else emptyList()
        val effectivePeers = if (peers.isNotEmpty()) peers else if (siblings.isNotEmpty()) listOfNotNull(resolvedAdminPeer()) else emptyList()
        if (effectivePeers.isEmpty()) {
            ClipSyncService.publishNotchEvent(this, "No trusted devices online", "Check Wi-Fi and rescan", badge = "ERR")
            return
        }
        for (peer in effectivePeers) sendText(peer, text)
        siblings.filter { sibling -> effectivePeers.none { it.id == sibling.id } }.forEach { sendTextToGroupMember(it, text) }
    }

    private fun controlMedia(command: MediaCommand) {
        val endpoint = resolvedDesktopEndpoint(selectedMediaDesktopId) ?: return
        val (peer, targetId) = endpoint
        lifecycleScope.launch(kotlinx.coroutines.Dispatchers.IO) {
            try {
                val url = java.net.URL("http://${PairingManager.formatUrlHost(peer.host)}:${peer.port}/api/media/control")
                val conn = url.openConnection() as java.net.HttpURLConnection
                conn.requestMethod = "POST"
                conn.setRequestProperty("Content-Type", "application/json")
                PairingManager.sign(peer.id, "POST", "/api/media/control").forEach { (key, value) -> conn.setRequestProperty(key, value) }
                if (targetId.isNotEmpty()) conn.setRequestProperty("X-ClipShare-Target-Id", targetId)
                conn.doOutput = true
                conn.connectTimeout = 2000
                conn.readTimeout = 15000
                conn.outputStream.use { os ->
                    val payload = org.json.JSONObject().put("action", command.action)
                    command.value?.let { payload.put("value", it) }
                    command.position?.let { payload.put("position", it) }
                    command.sessionId?.takeIf { it.isNotBlank() }?.let { payload.put("sessionId", it) }
                    os.write(payload.toString().toByteArray())
                }
                if (conn.responseCode == 200) {
                    val stream = conn.inputStream.bufferedReader().use { it.readText() }
                    val json = org.json.JSONObject(stream)
                    val m = json.optJSONObject("media")
                    if (m != null) {
                        _mediaState.value = parseMediaState(m)
                    }
                }
                if (conn.responseCode != 200) throw java.io.IOException("Media control unavailable")
                conn.disconnect()
            } catch (_: Exception) {
                kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) { android.widget.Toast.makeText(this@MainActivity,"Media command failed. Check the computer connection and browser bridge.",android.widget.Toast.LENGTH_SHORT).show() }
            }
        }
    }

    private fun openHistoryFile(record: FileTransferRecord) {
        try {
            val viewUri: Uri? = when {
                !record.filePath.isNullOrBlank() -> {
                    val f = File(record.filePath)
                    if (f.exists()) {
                        FileProvider.getUriForFile(this, "$packageName.fileprovider", f)
                    } else null
                }
                !record.uriString.isNullOrBlank() -> Uri.parse(record.uriString)
                else -> null
            }

            if (viewUri == null) {
                ClipSyncService.publishNotchEvent(this, "File unavailable", "It may have been moved or deleted")
                return
            }

            val ext = record.fileName.substringAfterLast('.', "").lowercase()
            val mime = android.webkit.MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext) ?: "*/*"
            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(viewUri, mime)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            startActivity(Intent.createChooser(viewIntent, "Open ${record.fileName}"))
        } catch (_: Exception) {
            ClipSyncService.publishNotchEvent(this, "Can't open file", record.fileName)
        }
    }

    override fun onDestroy() {
        super.onDestroy()
        unregisterReceiver(quitReceiver)
        if (isBound) {
            unbindService(connection)
            isBound = false
        }
    }
}

data class DesktopTargetOption(
    val id: String,
    val name: String,
    val os: String,
    val subtitle: String,
    val directPeer: DevicePeer?,
    val groupMember: GroupDeviceInfo?
)

@OptIn(ExperimentalMaterial3Api::class, androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun ModernClipScreen(
    initialText: String,
    clipboardItems: List<ClipboardHistoryItem>,
    onCopyClip: (String) -> Unit,
    onClearClips: () -> Unit,
    selfDeviceId: String,
    peers: List<DevicePeer>,
    groupMembers: List<GroupDeviceInfo>,
    pairing: PairingState,
    connectionState: GroupConnectionState,
    activeCall: MirroredNotificationItem?,
    mirroredNotifications: List<MirroredNotificationItem>,
    dynamicNotchEnabled: Boolean,
    onToggleDynamicNotch: (Boolean) -> Unit,
    onCallAction: (MirroredNotificationItem, String) -> Unit,
    onDismissMirroredNotification: (MirroredNotificationItem) -> Unit,
    onClearMirroredNotifications: () -> Unit,
    onBecomeAdmin: () -> Unit,
    onRelinquishAdmin: () -> Unit,
    onInvite: (DevicePeer) -> Unit,
    onAcceptInvite: () -> Unit,
    onDeclineInvite: () -> Unit,
    onConfirmInvite: (String) -> Unit,
    onRevoke: (String) -> Unit,
    media: MediaState,
    fileHistory: List<FileTransferRecord>,
    onSendToPeer: (DevicePeer, String) -> Unit,
    onSendFileToPeer: (DevicePeer, Uri) -> Unit,
    onSendToGroupMember: (GroupDeviceInfo, String) -> Unit,
    onSendFileToGroupMember: (GroupDeviceInfo, Uri) -> Unit,
    onPingPeer: (DevicePeer) -> Unit,
    onPingGroupMember: (GroupDeviceInfo) -> Unit,
    onBroadcast: (String) -> Unit,
    onAddManualIp: (String) -> Unit,
    onReadClipboard: () -> String,
    onOpenTouchpad: (String?) -> Unit,
    onOpenMirror: (String?) -> Unit,
    onSharePhoneScreen: (DevicePeer, String, String) -> Unit,
    onSharePhoneScreenToMember: (GroupDeviceInfo) -> Unit,
    onSelectMediaDesktop: (String?) -> Unit,
    onMediaControl: (MediaCommand) -> Unit,
    onOpenHistoryFile: (FileTransferRecord) -> Unit,
    onDeleteHistoryFile: (FileTransferRecord) -> Unit,
    onResendHistoryFile: (FileTransferRecord) -> Unit,
    onClearFileHistory: () -> Unit,
    onRescan: () -> Unit,
    notificationSyncEnabled: Boolean,
    notificationAccessGranted: Boolean,
    onOpenNotificationSettings: () -> Unit,
    automaticSharingEnabled: Boolean,
    onAutomaticSharingChange: (Boolean) -> Unit,
    onOpenMediaSettings: () -> Unit,
    onOpenPrivacyPolicy: () -> Unit
) {
    val appContext = androidx.compose.ui.platform.LocalContext.current
    val installedVersion = remember(appContext) {
        @Suppress("DEPRECATION")
        appContext.packageManager.getPackageInfo(appContext.packageName, 0).versionName.orEmpty()
    }
    var textInput by remember { mutableStateOf(initialText) }
    var showIpDialog by remember { mutableStateOf(false) }
    var showSendTargetPicker by remember { mutableStateOf(false) }
    var manualIpText by remember { mutableStateOf("") }
    var selectedPeerForFile by remember { mutableStateOf<DevicePeer?>(null) }
    var selectedMemberForFile by remember { mutableStateOf<GroupDeviceInfo?>(null) }
    var allFilePeers by remember { mutableStateOf<List<DevicePeer>>(emptyList()) }
    var allFileMembers by remember { mutableStateOf<List<GroupDeviceInfo>>(emptyList()) }
    var showTargetPicker by remember { mutableStateOf(false) }
    var broadcastAction by remember { mutableStateOf<(() -> Unit)?>(null) }
    val sendProgress by SendProgressStore.items.collectAsState()
    var showSendFeedback by remember(sendProgress.firstOrNull()?.id, sendProgress.firstOrNull()?.status) { mutableStateOf(true) }
    LaunchedEffect(sendProgress.firstOrNull()?.id, sendProgress.firstOrNull()?.status) {
        if (sendProgress.firstOrNull()?.status in listOf("Sent", "Failed")) {
            kotlinx.coroutines.delay(6000); showSendFeedback = false
        }
    }

    var selectedDesktopId by remember { mutableStateOf<String?>(null) }
    var page by rememberSaveable { mutableStateOf("Home") }
    val drawerState = rememberDrawerState(DrawerValue.Closed)
    val homeScope = rememberCoroutineScope()
    var selectedHomeTargetId by rememberSaveable { mutableStateOf<String?>(null) }
    var sendPickerMimeType by remember { mutableStateOf("*/*") }
    val pendingGroupRequests = pairing.incoming != null || pairing.outgoing.isNotEmpty()
    LaunchedEffect(pairing.incoming?.requestId, pairing.outgoing.map { it.requestId }) {
        if (pendingGroupRequests) page = "Group"
    }
    BackHandler(enabled = drawerState.isOpen || page != "Home") {
        if (drawerState.isOpen) homeScope.launch { drawerState.close() } else page = "Home"
    }


    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.GetMultipleContents()
    ) { uris: List<Uri> ->
        if (uris.isNotEmpty() && (allFilePeers.isNotEmpty() || allFileMembers.isNotEmpty())) {
            allFilePeers.forEach { peer -> uris.forEach { onSendFileToPeer(peer, it) } }
            allFileMembers.forEach { member -> uris.forEach { onSendFileToGroupMember(member, it) } }
        } else if (uris.isNotEmpty()) {
            selectedPeerForFile?.let { peer ->
                uris.forEach { uri -> onSendFileToPeer(peer, uri) }
            } ?: selectedMemberForFile?.let { member ->
                uris.forEach { uri -> onSendFileToGroupMember(member, uri) }
            }
        }
        allFilePeers = emptyList(); allFileMembers = emptyList()
    }

    val trustedDirectIds = pairing.peers.mapTo(HashSet()) { it.id }
    val desktopOptions = remember(peers, groupMembers, pairing.peers, pairing.role, selfDeviceId) {
        val seenIds = HashSet<String>()
        val list = mutableListOf<DesktopTargetOption>()
        peers.distinctBy { it.id }.forEach { p ->
            val osLower = p.os.lowercase()
            val isDesk = osLower.contains("win") || osLower.contains("mac") || osLower.contains("darwin") || osLower.contains("linux")
            if (isDesk && p.id in trustedDirectIds && seenIds.add(p.id)) {
                list.add(DesktopTargetOption(p.id, p.name, p.os, "${p.os.uppercase()} · Direct", p, null))
            }
        }
        if (pairing.role == "member") {
            groupMembers.forEach { m ->
                val osLower = m.os.lowercase()
                val isDesk = osLower.contains("win") || osLower.contains("mac") || osLower.contains("darwin") || osLower.contains("linux")
                if (isDesk && m.id != selfDeviceId && m.online && seenIds.add(m.id)) {
                    list.add(DesktopTargetOption(m.id, m.name, m.os, "${m.os.uppercase()} · via Admin", null, m))
                }
            }
        }
        list
    }
    val effectiveDesktop = desktopOptions.firstOrNull { it.id == selectedDesktopId } ?: desktopOptions.firstOrNull()
    val siblingMembers = remember(groupMembers, peers, pairing.role, selfDeviceId) {
        val directIds = peers.mapTo(HashSet()) { it.id }
        if (pairing.role == "member") {
            groupMembers.filter { it.id != selfDeviceId && it.id != pairing.adminId && it.id !in directIds }
        } else emptyList()
    }
    val totalOnlineCount = remember(peers, groupMembers, pairing.peers, pairing.role, selfDeviceId) {
        val directCount = peers.distinctBy { it.id }.count { it.id in trustedDirectIds }
        val siblingOnline = if (pairing.role == "member") groupMembers.count { it.id != selfDeviceId && it.online } else 0
        maxOf(directCount, siblingOnline)
    }
    val availableSendTargets = peers.distinctBy { it.id }.filter { it.id in trustedDirectIds }

    val sendMembers = siblingMembers.filter { it.online }
    val targetCount = (availableSendTargets.map { it.id } + sendMembers.map { it.id }).distinct().size
    val selectedPeer = availableSendTargets.firstOrNull { it.id == selectedHomeTargetId }
    val selectedMember = sendMembers.firstOrNull { it.id == selectedHomeTargetId }
    val allSelected = selectedHomeTargetId == "__all__"
    val targetLabel = if (allSelected) "All connected ($targetCount)" else selectedPeer?.name ?: selectedMember?.name ?: "Choose device"
    val targetReady = selectedPeer != null || selectedMember != null || (allSelected && targetCount > 0)
    LaunchedEffect(availableSendTargets.map { it.id }, sendMembers.map { it.id }) {
        if (selectedHomeTargetId == null) selectedHomeTargetId = availableSendTargets.firstOrNull()?.id ?: sendMembers.firstOrNull()?.id
    }
    val sendTextSelected: (String) -> Unit = { value ->
        if (!targetReady) showTargetPicker = true
        else if (value.isNotBlank()) {
            if (allSelected) broadcastAction = { onBroadcast(value) }
            else selectedPeer?.let { onSendToPeer(it, value) } ?: selectedMember?.let { onSendToGroupMember(it, value) }
        }
    }
    val chooseFiles: () -> Unit = {
        if (!targetReady) showTargetPicker = true
        else if (allSelected) broadcastAction = {
            allFilePeers = availableSendTargets.toList(); allFileMembers = sendMembers.toList()
            selectedPeerForFile = null; selectedMemberForFile = null
            showSendTargetPicker = false; filePicker.launch(sendPickerMimeType)
        } else {
            allFilePeers = emptyList(); allFileMembers = emptyList()
            selectedPeerForFile = selectedPeer; selectedMemberForFile = selectedMember
            showSendTargetPicker = false; filePicker.launch(sendPickerMimeType)
        }
    }
    if (showTargetPicker) {
        ModalBottomSheet(onDismissRequest = { showTargetPicker = false }, containerColor = ConnectedHome.Surface) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text("Send to", fontSize = 23.sp, fontWeight = FontWeight.Bold, color = ConnectedHome.Ink)
                (availableSendTargets.map { it.id to it.name } + sendMembers.map { it.id to it.name }).distinctBy { it.first }.forEach { (id, name) ->
                    OutlinedButton(onClick = { selectedHomeTargetId = id; showTargetPicker = false }, modifier = Modifier.fillMaxWidth()) { Text(name) }
                }
                if (targetCount == 0) Text("No trusted devices online. Open Devices to pair or rescan.", color = ConnectedHome.Muted)
                HorizontalDivider(Modifier.padding(vertical = 8.dp))
                TextButton(enabled = targetCount > 0, onClick = { selectedHomeTargetId = "__all__"; showTargetPicker = false }, modifier = Modifier.fillMaxWidth()) {
                    Text("All connected ($targetCount) · requires confirmation")
                }
                TextButton(onClick = { showTargetPicker = false; page = "Devices" }) { Text("Manage devices") }
            }
        }
    }
    if (broadcastAction != null) AlertDialog(onDismissRequest = { broadcastAction = null },
        title = { Text("Send to all $targetCount devices?") },
        text = { Text("This sends the selected content to every connected trusted device. Choose a single device to keep the transfer private to that recipient.") },
        confirmButton = { TextButton(onClick = { val action = broadcastAction; broadcastAction = null; action?.invoke() }) { Text("Send to all") } },
        dismissButton = { TextButton(onClick = { broadcastAction = null; showTargetPicker = true }) { Text("Choose one device") } })
    if (showSendTargetPicker) {
        ModalBottomSheet(onDismissRequest = { showSendTargetPicker = false }, containerColor = ConnectedHome.Surface) {
            Column(Modifier.fillMaxWidth().verticalScroll(rememberScrollState()).padding(24.dp).imePadding(), verticalArrangement = Arrangement.spacedBy(12.dp)) {
                Text("Send text", fontSize = 23.sp, fontWeight = FontWeight.Bold, color = ConnectedHome.Ink)
                OutlinedButton(onClick = { showSendTargetPicker = false; showTargetPicker = true }, modifier = Modifier.fillMaxWidth()) { Text("Sending to: $targetLabel ▾") }
                OutlinedTextField(value = textInput, onValueChange = { textInput = it }, placeholder = { Text("Write or paste text") }, modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp))
                TextButton(onClick = { val copied = onReadClipboard(); if (copied.isNotEmpty()) textInput = copied }) { Text("Paste clipboard") }
                Button(enabled = textInput.isNotBlank() && targetReady, onClick = { sendTextSelected(textInput); showSendTargetPicker = false }, modifier = Modifier.fillMaxWidth()) { Text("Send text to $targetLabel") }
            }
        }
    }

    if (showIpDialog) {
        AlertDialog(
            onDismissRequest = { showIpDialog = false },
            containerColor = ConnectedHome.Surface,
            title = { Text("Connect to Device IP", fontWeight = FontWeight.SemiBold, color = ConnectedHome.Ink) },
            text = {
                OutlinedTextField(
                    value = manualIpText,
                    onValueChange = { manualIpText = it },
                    placeholder = { Text("192.168.1.10", color = ConnectedHome.Muted) },
                    singleLine = true,
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedBorderColor = ConnectedHome.Blue,
                        unfocusedBorderColor = ConnectedHome.Border
                    ),
                    modifier = Modifier.fillMaxWidth()
                )
            },
            confirmButton = {
                Button(
                    onClick = {
                        if (manualIpText.isNotBlank()) {
                            onAddManualIp(manualIpText.trim())
                            showIpDialog = false
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = ConnectedHome.Blue)
                ) { Text("Connect") }
            },
            dismissButton = {
                TextButton(onClick = { showIpDialog = false }) { Text("Cancel", color = ConnectedHome.Muted) }
            }
        )
    }

    val destinations = listOf("Home" to Icons.Default.Home, "Devices" to Icons.Default.Devices,
        "Activity" to Icons.Default.FolderOpen, "Clipboard" to Icons.Default.ContentPaste,
        "Screen" to Icons.Default.Computer, "Alerts" to Icons.Default.Notifications,
        "Group" to Icons.Default.Devices, "Calls" to Icons.Default.Call, "Media" to Icons.Default.MusicNote, "Settings" to Icons.Default.Settings)
    ModalNavigationDrawer(drawerState = drawerState, drawerContent = {
        ModalDrawerSheet(drawerContainerColor = ConnectedHome.Surface) {
            Text("Nearbind", fontSize = 24.sp, fontWeight = FontWeight.Bold,
                color = ConnectedHome.Ink, modifier = Modifier.padding(24.dp))
            Text("Your connected workspace", color = ConnectedHome.Muted,
                modifier = Modifier.padding(horizontal = 24.dp).padding(bottom = 16.dp))
            Column(Modifier.weight(1f).verticalScroll(rememberScrollState())) {
                listOf("Settings" to Icons.Default.Settings, "Diagnostics" to Icons.Default.Computer, "About" to Icons.Default.Description).forEach { (name, icon) ->
                    NavigationDrawerItem(label = { Text(name) }, icon = { Icon(icon, null) },
                        selected = page == name, badge = { if (name == "Group" && pendingGroupRequests) Badge { Text("!") } },
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 2.dp),
                        onClick = { page = name; homeScope.launch { drawerState.close() } })
                }
            }
            Text("Nearbind $installedVersion", color = ConnectedHome.Muted,
                modifier = Modifier.padding(24.dp), fontSize = 12.sp)
        }
    }) {
    Scaffold(
        topBar = {
            Row(Modifier.fillMaxWidth().statusBarsPadding().padding(horizontal = 8.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically) {
                IconButton(onClick = { homeScope.launch { drawerState.open() } }) {
                    Icon(Icons.Default.Menu, "Open navigation menu", tint = ConnectedHome.Ink)
                }
                Text("Nearbind", fontSize = 18.sp, fontWeight = FontWeight.Bold, color = ConnectedHome.Ink,
                    modifier = Modifier.weight(1f))
                ConnectionSignalPill(connectionState, totalOnlineCount, pairing.peers.isNotEmpty())
                IconButton(onClick = { ConnectedHome.toggle(appContext) }) {
                    Icon(if (ConnectedHome.isDark) Icons.Default.LightMode else Icons.Default.DarkMode,
                        if (ConnectedHome.isDark) "Use light theme" else "Use dark theme", tint = ConnectedHome.Ink)
                }
            }
        },
        bottomBar = {
            NavigationBar(containerColor = ConnectedHome.Surface, tonalElevation = 0.dp) {
                destinations.filter { it.first in listOf("Home", "Devices", "Activity", "Clipboard") }.forEach { (name, icon) ->
                    NavigationBarItem(selected = page == name, onClick = { page = name },
                        icon = { Icon(icon, null) }, label = { Text(name, fontSize = 11.sp) })
                }
            }
        }, containerColor = ConnectedHome.Canvas
    ) { padding ->
        Column(Modifier.fillMaxSize().padding(padding)
            .verticalScroll(remember(page) { androidx.compose.foundation.ScrollState(0) })
            .padding(horizontal = 20.dp, vertical = 12.dp), verticalArrangement = Arrangement.spacedBy(12.dp)) {
            Text(if (page == "Home") "Home" else when (page) {
                "Activity" -> "Transfer activity"; "Alerts" -> "Notch & notifications"; "Group" -> "Private group"
                "Screen" -> "Screen & input"; else -> page
            }, fontSize = 26.sp, fontWeight = FontWeight.Bold, color = ConnectedHome.Ink)
            // Live Active Call Banner (Matches iOS Dynamic Island Call Banner)
            AnimatedVisibility(visible = activeCall != null) {
                activeCall?.let { call ->
                    val phaseLabel = when (call.callPhase) {
                        "incoming" -> "Incoming ${call.appName} call"
                        "outgoing", "connecting" -> "Outgoing call"
                        "active" -> "Call in progress"
                        else -> call.appName
                    }
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(bottom = 12.dp)
                            .clip(RoundedCornerShape(20.dp))
                            .background(ConnectedHome.Tint)
                            .border(1.dp, ConnectedHome.Border, RoundedCornerShape(20.dp))
                            .padding(14.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(
                                modifier = Modifier
                                    .size(36.dp)
                                    .clip(CircleShape)
                                    .background(Color(0xFF30D158)),
                                contentAlignment = Alignment.Center
                            ) {
                                Icon(Icons.Default.Call, contentDescription = null, tint = Color.White, modifier = Modifier.size(18.dp))
                            }
                            Spacer(Modifier.width(10.dp))
                            Column(Modifier.weight(1f)) {
                                Text(
                                    call.callDisplayName.ifBlank { call.title.ifBlank { call.appName } },
                                    fontWeight = FontWeight.Bold,
                                    fontSize = 14.sp,
                                    color = ConnectedHome.Ink,
                                    maxLines = 1
                                )
                                Text(
                                    "$phaseLabel · ${call.sourceName}",
                                    fontSize = 11.5.sp,
                                    color = ConnectedHome.Muted,
                                    maxLines = 1
                                )
                            }
                        }
                        if (call.callActions.isNotEmpty()) {
                            Spacer(Modifier.height(10.dp))
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                call.callActions.forEach { act ->
                                    val isDecline = act.id == "decline" || act.id == "end"
                                    val isAnswer = act.id == "answer"
                                    Button(
                                        onClick = { onCallAction(call, act.id) },
                                        colors = ButtonDefaults.buttonColors(
                                            containerColor = when {
                                                isAnswer -> Color(0xFF30D158)
                                                isDecline -> Color(0xFFFF453A)
                                                else -> Color(0xFF526079)
                                            }
                                        ),
                                        shape = RoundedCornerShape(999.dp),
                                        contentPadding = PaddingValues(horizontal = 12.dp, vertical = 6.dp)
                                    ) {
                                        Text(act.label, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = Color.White)
                                    }
                                }
                            }
                        }
                    }
                }
            }

            if (sendProgress.isNotEmpty() && page in listOf("Home", "Clipboard", "Activity") && (page == "Activity" || showSendFeedback)) {
                if (page == "Activity") Text("Sharing activity", fontWeight = FontWeight.SemiBold, color = ConnectedHome.Ink)
                sendProgress.take(if (page == "Activity") 12 else 1).forEach { item ->
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(14.dp)).background(ConnectedHome.Surface).padding(12.dp)) {
                        Text("${item.name} → ${item.target}", color = ConnectedHome.Ink, maxLines = 1, fontSize = 12.sp)
                        val percent = if (item.total > 0) ((item.bytes.toDouble() / item.total) * 100).toInt().coerceIn(0, if (item.status == "Sent") 100 else 99) else null
                        Text("${item.status}${percent?.let { " · $it%" } ?: ""}", color = if (item.status == "Failed") Color(0xFFFF6961) else ConnectedHome.Blue, fontSize = 12.sp)
                        if (item.status == "Sending" || item.status == "Finishing") {
                            if (percent == null) LinearProgressIndicator(Modifier.fillMaxWidth()) else LinearProgressIndicator(progress = { percent / 100f }, modifier = Modifier.fillMaxWidth())
                        }
                    }
                }
            }
            if (page == "Clipboard") {
            OutlinedButton(onClick = { showTargetPicker = true }, modifier = Modifier.fillMaxWidth()) { Text("Sending to: $targetLabel ▾") }
            // Sending requires an explicit recipient.
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(22.dp))
                    .background(ConnectedHome.Surface)
                    .border(1.dp, ConnectedHome.Border, RoundedCornerShape(22.dp))
                    .padding(14.dp)
            ) {
                Column {
                    OutlinedTextField(
                        value = textInput,
                        onValueChange = { textInput = it },
                        placeholder = { Text("Type text or paste your clipboard", color = ConnectedHome.Muted, fontSize = 14.sp) },
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedBorderColor = Color.Transparent,
                            unfocusedBorderColor = Color.Transparent,
                            focusedTextColor = ConnectedHome.Ink,
                            unfocusedTextColor = ConnectedHome.Ink
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(72.dp)
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.End,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        FilledTonalButton(
                            onClick = {
                                val current = onReadClipboard()
                                if (current.isNotEmpty()) textInput = current
                            },
                            shape = RoundedCornerShape(999.dp),
                            colors = ButtonDefaults.filledTonalButtonColors(
                                containerColor = ConnectedHome.Border,
                                contentColor = ConnectedHome.Ink
                            ),
                            contentPadding = PaddingValues(horizontal = 14.dp, vertical = 6.dp)
                        ) {
                            Icon(Icons.Default.ContentPaste, contentDescription = null, modifier = Modifier.size(14.dp))
                            Spacer(modifier = Modifier.width(6.dp))
                            Text("Paste", fontSize = 12.sp)
                        }

                    }
                }
            }

            Button(onClick = { sendTextSelected(textInput) }, enabled = textInput.isNotBlank() && targetReady) { Text("Send text to $targetLabel") }
            Spacer(modifier = Modifier.height(16.dp))

            }
            if (page == "Home") {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("My devices", fontWeight = FontWeight.SemiBold, color = ConnectedHome.Ink, modifier = Modifier.weight(1f))
                    TextButton(onClick = { page = "Devices" }) { Text("Manage") }
                }
                Row(Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    availableSendTargets.forEach { peer -> ConnectedDeviceChip(peer.name,
                        if (isDesktopPlatform(peer.os)) Icons.Default.Computer else Icons.Default.PhoneAndroid,
                        selectedHomeTargetId == peer.id) { selectedHomeTargetId = peer.id } }
                    sendMembers.forEach { member -> ConnectedDeviceChip(member.name, Icons.Default.Computer,
                        selectedHomeTargetId == member.id) { selectedHomeTargetId = member.id } }
                    ConnectedDeviceChip("Add device", Icons.Default.Add, false) { page = "Devices" }
                }
                OutlinedButton(onClick = { showTargetPicker = true }, modifier = Modifier.fillMaxWidth()) { Text("Sending to: $targetLabel ▾", maxLines = 1) }
                Button(onClick = { val value = onReadClipboard(); if (value.isNotBlank()) sendTextSelected(value) else { page = "Clipboard" } },
                    enabled = targetReady, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp), shape = RoundedCornerShape(14.dp)) {
                    Text("Send clipboard to $targetLabel", maxLines = 2)
                }
                val tiles = listOf("Clipboard & send" to Icons.Default.ContentPaste, "Send files" to Icons.Default.FolderOpen,
                    "Photos" to Icons.Default.Image, "Devices" to Icons.Default.Devices,
                    "Transfers" to Icons.Default.Description, "Screen & input" to Icons.Default.Computer,
                    "Calls" to Icons.Default.Call, "Media" to Icons.Default.MusicNote, "Notch & alerts" to Icons.Default.Notifications)
                tiles.chunked(2).forEach { row ->
                    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                        row.forEach { (name, icon) -> ConnectedAction(name, icon, Modifier.weight(1f)) {
                            when (name) {
                                "Send files" -> { sendPickerMimeType = "*/*"; chooseFiles() }
                                "Photos" -> { sendPickerMimeType = "image/*"; chooseFiles() }
                                "Clipboard & send" -> page = "Clipboard"
                                "Transfers" -> page = "Activity"
                                "Screen & input" -> page = "Screen"
                                "Notch & alerts" -> page = "Alerts"
                                else -> page = name
                            }
                        } }
                    }
                }
            }
            if (page == "Home" || page == "Clipboard") {
                Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                    Text("Recent clipboard", color = ConnectedHome.Ink, fontWeight = FontWeight.SemiBold, modifier = Modifier.weight(1f))
                    TextButton(onClick = { if (page == "Home") page = "Clipboard" else onClearClips() }) { Text(if (page == "Home") "See all" else "Clear") }
                }
                if (clipboardItems.isEmpty()) Text("Copy text on this phone or receive it from a trusted device. Android only permits clipboard reads while this app has focus; use Paste or the share sheet for other apps.", color = ConnectedHome.Muted, fontSize = 12.sp)
                (if (page == "Home") clipboardItems.take(2) else clipboardItems).forEach { item ->
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(ConnectedHome.Surface)
                        .border(1.dp, ConnectedHome.Border, RoundedCornerShape(16.dp)).padding(14.dp)) {
                        Text(item.text, color = ConnectedHome.Ink, maxLines = 3, fontSize = 14.sp)
                        Text(if (item.received) "Received · ${item.source}" else "This phone", color = ConnectedHome.Muted, fontSize = 11.sp)
                        Row {
                            TextButton(onClick = { onCopyClip(item.text) }) { Text("Copy") }
                            TextButton(onClick = { textInput = item.text; sendTextSelected(item.text) }) { Text("Send to $targetLabel", maxLines = 1) }
                        }
                    }
                }
            }
            if (page == "Media") {
                MediaControlsPanel(media,desktopOptions,effectiveDesktop?.id,
                    onDesktop={ id -> selectedDesktopId=id;onSelectMediaDesktop(id) },onCommand=onMediaControl)
            }
            if (page == "Calls") { CallsPanel(onOpenNotificationSettings) }
            if (page == "Screen") {
                Column {
                    Spacer(Modifier.height(8.dp))

            Column(
                modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                    .background(ConnectedHome.Surface)
                    .border(1.dp, ConnectedHome.Border, RoundedCornerShape(18.dp))
                    .padding(14.dp)
            ) {
                Text("Screen mirroring", color = ConnectedHome.Ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                Text("View and control your paired Windows PC after approval", color = ConnectedHome.Muted, fontSize = 12.sp)
                if (desktopOptions.isNotEmpty()) {
                    Spacer(Modifier.height(8.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp)
                    ) {
                        desktopOptions.forEach { option ->
                            val selected = option.id == effectiveDesktop?.id
                            FilterChip(
                                selected = selected,
                                onClick = {
                                    selectedDesktopId = option.id
                                    onSelectMediaDesktop(option.id)
                                },
                                label = {
                                    Text(option.name, fontSize = 11.5.sp, maxLines = 1)
                                }
                            )
                        }
                    }
                }
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedButton(onClick = { onOpenMirror(effectiveDesktop?.id) }, enabled = effectiveDesktop != null,
                        modifier = Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 6.dp)) {
                        Text("View desktop", fontSize = 12.sp, maxLines = 1)
                    }
                    OutlinedButton(onClick = { onOpenTouchpad(effectiveDesktop?.id) }, enabled = effectiveDesktop != null,
                        modifier = Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 6.dp)) {
                        Text("Trackpad", fontSize = 12.sp, maxLines = 1)
                    }
                    Button(
                        onClick = {
                            effectiveDesktop?.let { dest ->
                                dest.directPeer?.let { onSharePhoneScreen(it, "", it.name) }
                                    ?: dest.groupMember?.let { onSharePhoneScreenToMember(it) }
                            }
                        },
                        enabled = effectiveDesktop != null,
                        modifier = Modifier.weight(1f),
                        contentPadding = PaddingValues(horizontal = 6.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = ConnectedHome.Blue)
                    ) {
                        Text("Share phone", fontSize = 12.sp, maxLines = 1)
                    }
                }
                if (desktopOptions.isEmpty()) Text("Connect a trusted Windows PC or Mac to mirror screens.",
                    color = ConnectedHome.Muted, fontSize = 11.sp, modifier = Modifier.padding(top = 6.dp))
            }
                }
            }

            if (page == "Alerts") {
                Column {
                    Spacer(Modifier.height(8.dp))
                    Column(
                        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                            .background(ConnectedHome.Surface).border(1.dp, ConnectedHome.Border, RoundedCornerShape(18.dp)).padding(14.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text("Live Dynamic Notch", color = ConnectedHome.Ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                                Text("Show clipboard, files, calls & alerts in the top capsule",
                                    color = ConnectedHome.Muted, fontSize = 11.sp)
                            }
                            Switch(checked = dynamicNotchEnabled, onCheckedChange = onToggleDynamicNotch)
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text("Notification sync", color = ConnectedHome.Ink, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                                Text(if (!notificationSyncEnabled) "Off · choose what to share" else if (notificationAccessGranted) "On · private notifications are filtered" else "Setup required · grant notification access",
                                    color = ConnectedHome.Muted, fontSize = 11.sp)
                            }
                            TextButton(onClick = onOpenNotificationSettings) {
                                Text(if (notificationSyncEnabled && notificationAccessGranted) "Manage" else "Set up", color = ConnectedHome.Blue)
                            }
                        }
                    }
                }
            }

            if (page == "Group") {
                Column {
                    Spacer(Modifier.height(8.dp))

            Column(modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                .background(ConnectedHome.Surface).padding(12.dp)) {
                Text(when (pairing.role) {
                    "admin" -> "Admin device · private sync"
                    "member" -> "Connected to admin · private sync"
                    else -> "Private sync is off"
                }, color = ConnectedHome.Ink, fontWeight = FontWeight.SemiBold)
                if (pairing.role == "unpaired") {
                    TextButton(onClick = onBecomeAdmin) { Text("Make this device admin") }
                    pairing.incoming?.let { invite ->
                        Text(if (invite.code == null) "${invite.name} wants to connect. Trust this device?"
                            else "Compare code ${invite.code} on both devices. Waiting for admin confirmation.",
                            color = ConnectedHome.Ink)
                        if (invite.code == null) Row {
                            TextButton(onClick = onAcceptInvite) { Text("Trust") }
                            TextButton(onClick = onDeclineInvite) { Text("Decline") }
                        }
                    }
                } else if (pairing.role == "member") {
                    TextButton(onClick = { pairing.adminId?.let(onRevoke) }) { Text("Leave group") }
                } else {
                    TextButton(onClick = onRelinquishAdmin) { Text("Remove admin role") }
                    pairing.outgoing.forEach { pending ->
                        Text("${pending.name}: ${pending.code ?: "waiting for approval"}", color = ConnectedHome.Ink)
                        if (pending.code != null) TextButton(onClick = { onConfirmInvite(pending.requestId) }) {
                            Text("Codes match · connect")
                        }
                    }
                }
            }
                }
            }

            if (page == "Diagnostics") {
                Text("$totalOnlineCount trusted device(s) online", color = ConnectedHome.Ink)
                Text("Use the same Wi-Fi network. Allow Nearbind through Windows Firewall. If discovery is unavailable, connect using the other device's IP and port 52520.", color = ConnectedHome.Muted)
                Button(onClick = onRescan) { Text("Rescan local network") }
                OutlinedButton(onClick = { showIpDialog = true }) { Text("Add device IP") }
            }
            if (page == "About") {
                Text("Nearbind $installedVersion", color = ConnectedHome.Ink)
                Text("Clipboard, files and screens across your trusted devices.", color = ConnectedHome.Muted)
                TextButton(onClick = onOpenPrivacyPolicy) { Text("Privacy policy") }
            }
            if (page == "Settings") {
            Spacer(modifier = Modifier.height(12.dp))

            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                    .background(ConnectedHome.Surface).padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f).padding(end = 12.dp)) {
                    Text("Automatic sharing", color = ConnectedHome.Ink, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Text("New photos & screenshots", color = ConnectedHome.Muted, fontSize = 12.sp)
                }
                Switch(checked = automaticSharingEnabled, onCheckedChange = onAutomaticSharingChange)
            }
            TextButton(onClick = onOpenPrivacyPolicy) {
                Text("Nearbind $installedVersion · Privacy policy", color = ConnectedHome.Muted, fontSize = 11.sp)
            }
                TextButton(onClick = onOpenMediaSettings) { Text("Photo & screenshot preferences") }
                TextButton(onClick = onOpenNotificationSettings) { Text("Notification & callback permissions") }
            }
            if (page == "Devices") {
            TextButton(onClick = { page = "Group" }) { Text("Private group & pairing requests") }
            // Nearby devices header
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Devices, contentDescription = null, tint = ConnectedHome.Blue, modifier = Modifier.size(16.dp))
                    Spacer(modifier = Modifier.width(8.dp))
                    Text(
                        "Nearby devices",
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 14.sp,
                        color = ConnectedHome.Ink
                    )
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(onClick = onRescan) {
                        Text("Rescan", color = ConnectedHome.Blue, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    }
                    TextButton(onClick = { showIpDialog = true }) {
                        Text("+ Add IP", color = ConnectedHome.Blue, fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }

            Spacer(modifier = Modifier.height(8.dp))

            Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                val cachedPeers = pairing.peers.filter { stored -> peers.none { it.id == stored.id } }
                cachedPeers.forEach { stored ->
                    Column(Modifier.fillMaxWidth().clip(RoundedCornerShape(16.dp)).background(ConnectedHome.Surface).padding(14.dp)) {
                        Text(stored.name, color = ConnectedHome.Ink, fontWeight = FontWeight.SemiBold)
                        Text("Offline · ${stored.host}:${stored.port}", color = ConnectedHome.Muted, fontSize = 12.sp)
                        Row { TextButton(onClick = onRescan) { Text("Reconnect") }; TextButton(onClick = { onRevoke(stored.id) }) { Text("Remove") } }
                    }
                }
                if (peers.isEmpty() && cachedPeers.isEmpty()) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 32.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Icon(Icons.Default.Devices, contentDescription = null, modifier = Modifier.size(42.dp), tint = ConnectedHome.Muted)
                                Spacer(modifier = Modifier.height(10.dp))
                                Text("Looking for devices on your Wi-Fi...", color = ConnectedHome.Muted, fontSize = 13.sp)
                            }
                        }
                } else {
                    peers.forEach { peer ->
                        AnimatedVisibility(visible = true, enter = fadeIn() + slideInVertically()) {
                            DeviceTile(
                                peer = peer,
                                trusted = pairing.peers.any { it.id == peer.id },
                                canInvite = pairing.role == "admin",
                                onInvite = { onInvite(peer) },
                                onRevoke = { onRevoke(peer.id) },
                                onSend = { onSendToPeer(peer, textInput) },
                                onSendFile = {
                                    selectedMemberForFile = null
                                    selectedPeerForFile = peer
                                    filePicker.launch("*/*")
                                },
                                onPing = { onPingPeer(peer) },
                                onViewDesktop = { onOpenMirror(peer.id) },
                                onSharePhoneScreen = { onSharePhoneScreen(peer, "", peer.name) }
                            )
                        }
                    }
                }

            }
            }
            if (page == "Alerts") {
                if (mirroredNotifications.isNotEmpty()) {
                    Spacer(modifier = Modifier.height(12.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Default.Notifications, contentDescription = null, tint = ConnectedHome.Blue, modifier = Modifier.size(16.dp))
                        Spacer(modifier = Modifier.width(8.dp))
                        Text("Notifications (${mirroredNotifications.size})", fontWeight = FontWeight.SemiBold,
                            fontSize = 14.sp, color = ConnectedHome.Ink, modifier = Modifier.weight(1f))
                        TextButton(onClick = onClearMirroredNotifications) { Text("Clear history", color = ConnectedHome.Blue, fontSize = 12.sp) }
                    }
                    mirroredNotifications.forEach { item ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(16.dp))
                                .background(ConnectedHome.Surface)
                                .border(1.dp, ConnectedHome.Border, RoundedCornerShape(16.dp))
                                .padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text("${item.appName} · ${item.title}", fontWeight = FontWeight.SemiBold, fontSize = 13.sp, color = ConnectedHome.Ink, maxLines = 1)
                                Text("${item.sourceName}${if (item.message.isNotBlank()) ": ${item.message}" else ""}",
                                    fontSize = 11.5.sp, color = ConnectedHome.Muted, maxLines = 2)
                            }
                            if (item.clearable) {
                                IconButton(onClick = { onDismissMirroredNotification(item) }, modifier = Modifier.size(30.dp)) {
                                    Icon(Icons.Default.Close, contentDescription = "Dismiss", tint = ConnectedHome.Muted, modifier = Modifier.size(16.dp))
                                }
                            }
                        }
                    }
                }

                if (mirroredNotifications.isEmpty()) Text("No notifications yet.", color = ConnectedHome.Muted)
            }
            if (page == "Activity") {
                Box(Modifier.fillMaxWidth()) {
                    if (fileHistory.isEmpty()) {
                        Text("File history · Your shared files will appear here", color = ConnectedHome.Muted, fontSize = 12.sp, modifier = Modifier.padding(vertical = 16.dp))
                    }
                }
                if (fileHistory.isNotEmpty()) {
                        Spacer(modifier = Modifier.height(12.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Default.FolderOpen, contentDescription = null, tint = ConnectedHome.Ink, modifier = Modifier.size(16.dp))
                            Spacer(modifier = Modifier.width(8.dp))
                            Text("File History (${fileHistory.size})", fontWeight = FontWeight.SemiBold,
                                fontSize = 14.sp, color = ConnectedHome.Ink, modifier = Modifier.weight(1f))
                            TextButton(onClick = onClearFileHistory) { Text("Clear history", color = ConnectedHome.Blue, fontSize = 12.sp) }
                        }
                        Spacer(modifier = Modifier.height(4.dp))
                    fileHistory.forEach { record ->
                        FileHistoryTile(
                            record = record,
                            onOpen = { onOpenHistoryFile(record) },
                            onResend = { onResendHistoryFile(record) },
                            onDelete = { onDeleteHistoryFile(record) }
                        )
                    }
                }
            }
        }
    }
    }
}

@Composable
fun DeviceTile(
    peer: DevicePeer,
    trusted: Boolean,
    canInvite: Boolean,
    onInvite: () -> Unit,
    onRevoke: () -> Unit,
    onSend: () -> Unit,
    onSendFile: () -> Unit,
    onPing: () -> Unit,
    onViewDesktop: () -> Unit,
    onSharePhoneScreen: () -> Unit
) {
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(ConnectedHome.Surface)
            .border(1.dp, ConnectedHome.Border, RoundedCornerShape(18.dp))
            .padding(14.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(CircleShape)
                    .background(ConnectedHome.Tint),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = if (peer.os.contains("win", true) || peer.os.contains("mac", true) || peer.os.contains("linux", true)) {
                        Icons.Default.Computer
                    } else {
                        Icons.Default.PhoneAndroid
                    },
                    contentDescription = null,
                    modifier = Modifier.size(20.dp),
                    tint = ConnectedHome.Blue
                )
            }

            Spacer(modifier = Modifier.width(12.dp))

            Column(modifier = Modifier.weight(1f)) {
                Text(peer.name, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, color = ConnectedHome.Ink, maxLines = 1)
                Text(
                    if (peer.port == 52520) "${peer.os.uppercase()} • ${peer.host}" else "${peer.os.uppercase()} • ${peer.host}:${peer.port}",
                    fontSize = 11.5.sp,
                    color = ConnectedHome.Muted, maxLines = 1
                )
            }
        }
        Spacer(Modifier.height(10.dp))
        Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically) {
            Button(
                onClick = if (trusted) onSend else onInvite,
                enabled = trusted || canInvite,
                modifier = Modifier.weight(1f),
                shape = RoundedCornerShape(999.dp),
                colors = ButtonDefaults.buttonColors(containerColor = ConnectedHome.Blue),
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp)
            ) {
                Text(if (trusted) "Send" else if (canInvite) "Pair device" else "Pair device", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
            val peerOsLower = peer.os.lowercase()
            val peerIsDesktop = peerOsLower.contains("win") || peerOsLower.contains("mac") || peerOsLower.contains("darwin") || peerOsLower.contains("linux")
            if (trusted && peerIsDesktop) Button(
                onClick = onSharePhoneScreen, modifier = Modifier.weight(1f),
                shape = RoundedCornerShape(999.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF526079)),
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp)
            ) { Text("Share screen", fontSize = 12.sp, maxLines = 1) }
        }
        if (trusted) Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            val peerOsLower = peer.os.lowercase()
            val peerIsDesktop = peerOsLower.contains("win") || peerOsLower.contains("mac") || peerOsLower.contains("darwin") || peerOsLower.contains("linux")
            if (peerIsDesktop) TextButton(onClick = onViewDesktop) { Text("View", fontSize = 12.sp) }
            TextButton(onClick = onSendFile) { Text("Send files", fontSize = 12.sp) }
            TextButton(onClick = onPing) { Text("Ping", fontSize = 12.sp) }
            TextButton(onClick = onRevoke) { Text("Remove", fontSize = 12.sp) }
        }
    }
}

@Composable
fun FileHistoryTile(
    record: FileTransferRecord,
    onOpen: () -> Unit,
    onResend: () -> Unit,
    onDelete: () -> Unit
) {
    val ext = record.fileName.substringAfterLast('.', "").lowercase()
    val isImage = ext in listOf("jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp")
    val isPdf = ext == "pdf"
    val isReceived = record.direction == "RECEIVED"
    val statusColor = if (isReceived) Color(0xFF30D158) else ConnectedHome.Blue
    val sizeText = android.text.format.Formatter.formatShortFileSize(
        androidx.compose.ui.platform.LocalContext.current,
        record.byteCount
    )
    val subtitle = buildString {
        append(sizeText)
        append(" • ")
        append(if (isReceived) "Received" else "Sent")
        if (record.statusMessage.isNotBlank()) {
            append(" • ")
            append(record.statusMessage)
        }
    }

    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(16.dp))
            .background(ConnectedHome.Surface)
            .border(1.dp, ConnectedHome.Border, RoundedCornerShape(16.dp))
            .clickable { onOpen() }
            .padding(12.dp)
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(ConnectedHome.Tint),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = when {
                        isImage -> Icons.Default.Image
                        isPdf -> Icons.Default.PictureAsPdf
                        else -> Icons.Default.Description
                    },
                    contentDescription = null,
                    tint = ConnectedHome.Blue,
                    modifier = Modifier.size(18.dp)
                )
            }

            Spacer(modifier = Modifier.width(12.dp))

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    record.fileName,
                    overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis,
                    fontWeight = FontWeight.SemiBold,
                    fontSize = 13.5.sp,
                    color = ConnectedHome.Ink,
                    maxLines = 1
                )
                Text(
                    subtitle,
                    fontSize = 11.sp,
                    color = statusColor,
                    maxLines = 1
                )
            }

            TextButton(onClick = onResend, contentPadding = PaddingValues(horizontal = 8.dp)) {
                Text("Resend", fontSize = 12.sp, color = ConnectedHome.Blue)
            }
            IconButton(onClick = onDelete, modifier = Modifier.size(32.dp)) {
                Icon(
                    Icons.Default.Delete,
                    contentDescription = "Delete",
                    tint = Color(0xCCFF453A),
                    modifier = Modifier.size(16.dp)
                )
            }
        }
    }
}

private fun isDesktopPlatform(os: String): Boolean = listOf("win", "mac", "darwin", "linux").any { os.contains(it, true) }
