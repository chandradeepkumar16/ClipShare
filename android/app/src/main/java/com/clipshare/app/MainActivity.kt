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
        syncService?.triggerClipboardBroadcast()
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
        val dialog = android.app.AlertDialog.Builder(this)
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
            if (hasWindowFocus()) s.triggerClipboardBroadcast()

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
        super.onCreate(savedInstanceState)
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
                            _mediaState.value = MediaState(
                                hasMedia = json.optBoolean("hasMedia", false),
                                playing = json.optBoolean("playing", false),
                                status = json.optString("status", "Idle"),
                                title = json.optString("title", ""),
                                artist = json.optString("artist", ""),
                                app = json.optString("app", "")
                            )
                        }
                        conn.disconnect()
                    }
                } catch (_: Exception) {}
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
            // Apple Dynamic Island Dark Glassmorphism Theme
            MaterialTheme(
                colorScheme = darkColorScheme(
                    primary = Color(0xFF0A84FF),
                    onPrimary = Color.White,
                    primaryContainer = Color(0xFF0071E3),
                    background = Color(0xFF05070D),
                    surface = Color(0xFF0E0E12),
                    surfaceVariant = Color(0xFF16161C),
                    onSurface = Color(0xFFF5F5F7)
                )
            ) {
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
                    val fileHistoryState by FileHistoryStore.getInstance(this@MainActivity).records.collectAsState()
                    val trustStore = remember { TrustStore(this@MainActivity) }
                    var dynamicNotchEnabled by remember { mutableStateOf(trustStore.isDynamicNotchEnabled()) }

                    ModernClipScreen(
                        initialText = initialText,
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
                            val builder = android.app.AlertDialog.Builder(this@MainActivity)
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
        syncService?.triggerClipboardBroadcast()
        SimCallMonitor.start(this)
    }

    override fun onPause() {
        clipboardManager.removePrimaryClipChangedListener(clipboardChangeListener)
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) syncService?.triggerClipboardBroadcast()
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
        val preview = text.trim().replace('\n', ' ').take(40)
        s.syncEngine.sendTextToPeer(
            text = text,
            peer = peer,
            deviceId = s.discoveryManager.deviceId,
            deviceName = s.discoveryManager.deviceName,
            onComplete = { ok ->
                runOnUiThread {
                    ClipSyncService.publishNotchEvent(
                        this,
                        if (ok) "Clipboard · $targetLabel" else "Clipboard not sent",
                        if (ok && preview.isNotBlank()) preview else targetLabel,
                        badge = if (ok) "SENT" else "ERR"
                    )
                }
            },
            groupTargetId = targetId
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
        }, groupTargetId = targetId)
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
    }

    private fun controlMedia(action: String) {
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
                conn.connectTimeout = 1500
                conn.outputStream.use { os ->
                    os.write("{\"action\":\"$action\"}".toByteArray())
                }
                if (conn.responseCode == 200) {
                    val stream = conn.inputStream.bufferedReader().use { it.readText() }
                    val json = org.json.JSONObject(stream)
                    val m = json.optJSONObject("media")
                    if (m != null) {
                        _mediaState.value = MediaState(
                            hasMedia = m.optBoolean("hasMedia", false),
                            playing = m.optBoolean("playing", false),
                            status = m.optString("status", "Idle"),
                            title = m.optString("title", ""),
                            artist = m.optString("artist", ""),
                            app = m.optString("app", "")
                        )
                    }
                }
                conn.disconnect()
            } catch (_: Exception) {}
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ModernClipScreen(
    initialText: String,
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
    onMediaControl: (String) -> Unit,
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
    var selectedDesktopId by remember { mutableStateOf<String?>(null) }
    var showScreenControls by remember { mutableStateOf(false) }
    var showPreferences by remember { mutableStateOf(false) }
    var showGroupControls by remember { mutableStateOf(false) }

    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.GetMultipleContents()
    ) { uris: List<Uri> ->
        if (uris.isNotEmpty()) {
            selectedPeerForFile?.let { peer ->
                uris.forEach { uri -> onSendFileToPeer(peer, uri) }
            } ?: selectedMemberForFile?.let { member ->
                uris.forEach { uri -> onSendFileToGroupMember(member, uri) }
            }
        }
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

    if (showSendTargetPicker) {
        AlertDialog(
            onDismissRequest = { showSendTargetPicker = false },
            containerColor = Color(0xFF0E0E14),
            title = { Text("Send to device", color = Color.White) },
            text = {
                Column {
                    availableSendTargets.forEach { peer ->
                        TextButton(onClick = {
                            showSendTargetPicker = false
                            onSendToPeer(peer, textInput)
                        }) { Text(peer.name, color = Color(0xFFF5F5F7)) }
                    }
                }
            },
            confirmButton = { TextButton(onClick = { showSendTargetPicker = false }) { Text("Cancel") } }
        )
    }

    if (showIpDialog) {
        AlertDialog(
            onDismissRequest = { showIpDialog = false },
            containerColor = Color(0xFF0E0E14),
            title = { Text("Connect to Device IP", fontWeight = FontWeight.SemiBold, color = Color.White) },
            text = {
                OutlinedTextField(
                    value = manualIpText,
                    onValueChange = { manualIpText = it },
                    placeholder = { Text("192.168.1.10", color = Color(0xFF636366)) },
                    singleLine = true,
                    colors = OutlinedTextFieldDefaults.colors(
                        focusedBorderColor = Color(0xFF0A84FF),
                        unfocusedBorderColor = Color(0x33FFFFFF)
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
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF))
                ) { Text("Connect") }
            },
            dismissButton = {
                TextButton(onClick = { showIpDialog = false }) { Text("Cancel", color = Color(0xFF86868B)) }
            }
        )
    }

    Scaffold(
        topBar = {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .statusBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 8.dp)
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(999.dp))
                        .background(Color(0xE60E0E14))
                        .border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(999.dp))
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically
                ) {
                    Box(Modifier.size(8.dp).clip(CircleShape).background(connectionState.color))
                    Spacer(Modifier.width(10.dp))
                    Text("Nearbind $installedVersion", fontWeight = FontWeight.Bold, fontSize = 15.sp,
                        color = Color.White, letterSpacing = (-0.3).sp)
                    Spacer(Modifier.width(8.dp))
                    ConnectionSignalPill(
                        state = connectionState,
                        onlineCount = totalOnlineCount,
                        hasTrustedDevices = pairing.peers.isNotEmpty()
                    )
                    Spacer(Modifier.weight(1f))
                }
            }
        },
        containerColor = Color(0xFF05070D)
    ) { padding ->
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(padding)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp, vertical = 8.dp)
        ) {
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
                            .background(Color(0xFF10241A))
                            .border(1.dp, Color(0x6630D158), RoundedCornerShape(20.dp))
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
                                    color = Color.White,
                                    maxLines = 1
                                )
                                Text(
                                    "$phaseLabel · ${call.sourceName}",
                                    fontSize = 11.5.sp,
                                    color = Color(0xFF9AE6B4),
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
                                                else -> Color(0xFF252A38)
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

            // Live Media Island Card (ONLY when audio/video is actively playing or paused)
            AnimatedVisibility(visible = media.hasMedia && media.title.isNotEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 12.dp)
                        .clip(RoundedCornerShape(20.dp))
                        .background(Color(0xFF14141C))
                        .border(1.dp, Color(0x330A84FF), RoundedCornerShape(20.dp))
                        .padding(horizontal = 14.dp, vertical = 10.dp)
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .clip(RoundedCornerShape(10.dp))
                                .background(Color(0x220A84FF)),
                            contentAlignment = Alignment.Center
                        ) {
                            Icon(Icons.Default.MusicNote, contentDescription = null, tint = Color(0xFF0A84FF), modifier = Modifier.size(20.dp))
                        }

                        Spacer(modifier = Modifier.width(10.dp))

                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                media.title,
                                fontWeight = FontWeight.Bold,
                                fontSize = 13.sp,
                                color = Color.White,
                                maxLines = 1
                            )
                            Text(
                                if (media.artist.isNotEmpty()) media.artist else (if (media.app.isNotEmpty()) media.app else "Windows Media"),
                                fontSize = 11.sp,
                                color = Color(0xFF86868B),
                                maxLines = 1
                            )
                        }

                        Row(verticalAlignment = Alignment.CenterVertically) {
                            IconButton(onClick = { onMediaControl("prev") }, modifier = Modifier.size(32.dp)) {
                                Icon(Icons.Default.SkipPrevious, contentDescription = "Prev", tint = Color(0xFFF5F5F7), modifier = Modifier.size(18.dp))
                            }
                            IconButton(
                                onClick = { onMediaControl("playpause") },
                                modifier = Modifier
                                    .size(32.dp)
                                    .clip(CircleShape)
                                    .background(Color(0xFF0A84FF))
                            ) {
                                Icon(
                                    imageVector = if (media.playing) Icons.Default.Pause else Icons.Default.PlayArrow,
                                    contentDescription = "Play/Pause",
                                    tint = Color.White,
                                    modifier = Modifier.size(18.dp)
                                )
                            }
                            IconButton(onClick = { onMediaControl("next") }, modifier = Modifier.size(32.dp)) {
                                Icon(Icons.Default.SkipNext, contentDescription = "Next", tint = Color(0xFFF5F5F7), modifier = Modifier.size(18.dp))
                            }
                        }
                    }
                }
            }

            // Keep text ready on the starting screen; sending requires a paired device.
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(22.dp))
                    .background(Color(0xE60E0E14))
                    .border(1.dp, Color(0x1FFFFFFF), RoundedCornerShape(22.dp))
                    .padding(14.dp)
            ) {
                Column {
                    OutlinedTextField(
                        value = textInput,
                        onValueChange = { textInput = it },
                        placeholder = { Text("Type text, then choose a device below", color = Color(0xFF636366), fontSize = 14.sp) },
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedBorderColor = Color.Transparent,
                            unfocusedBorderColor = Color.Transparent,
                            focusedTextColor = Color(0xFFF5F5F7),
                            unfocusedTextColor = Color(0xFFF5F5F7)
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
                                containerColor = Color(0x1AFFFFFF),
                                contentColor = Color(0xFFF5F5F7)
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

            TextButton(onClick = { onBroadcast(textInput) }, enabled = textInput.isNotBlank()) { Text("Send text to all trusted devices") }
            Spacer(modifier = Modifier.height(16.dp))

            HomeSectionHeader(
                title = "Screens & input",
                subtitle = if (effectiveDesktop == null) "Connect a computer to mirror or control it" else "${effectiveDesktop.name} · mirroring and trackpad",
                icon = Icons.Default.Computer,
                expanded = showScreenControls,
                onClick = { showScreenControls = !showScreenControls }
            )
            AnimatedVisibility(visible = showScreenControls) {
                Column {
                    Spacer(Modifier.height(8.dp))

            Column(
                modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                    .background(Color(0xFF14141C))
                    .border(1.dp, Color(0x330A84FF), RoundedCornerShape(18.dp))
                    .padding(14.dp)
            ) {
                Text("Screen mirroring", color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                Text("View and control your paired Windows PC after approval", color = Color(0xFF86868B), fontSize = 12.sp)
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
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF))
                    ) {
                        Text("Share phone", fontSize = 12.sp, maxLines = 1)
                    }
                }
                if (desktopOptions.isEmpty()) Text("Connect a trusted Windows PC or Mac to mirror screens.",
                    color = Color(0xFF86868B), fontSize = 11.sp, modifier = Modifier.padding(top = 6.dp))
            }
                }
            }

            Spacer(modifier = Modifier.height(12.dp))

            HomeSectionHeader(
                title = "Notch & notifications",
                subtitle = if (notificationSyncEnabled && notificationAccessGranted) "Notch and notification sync controls" else "Customize alerts and the top capsule",
                icon = Icons.Default.Notifications,
                expanded = showPreferences,
                onClick = { showPreferences = !showPreferences }
            )
            AnimatedVisibility(visible = showPreferences) {
                Column {
                    Spacer(Modifier.height(8.dp))
                    Column(
                        modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                            .background(Color(0xFF14141C)).border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(18.dp)).padding(14.dp)
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text("Live Dynamic Notch", color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                                Text("Show clipboard, files, calls & alerts in the top capsule",
                                    color = Color(0xFF9699A3), fontSize = 11.sp)
                            }
                            Switch(checked = dynamicNotchEnabled, onCheckedChange = onToggleDynamicNotch)
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Column(Modifier.weight(1f)) {
                                Text("Notification sync", color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                                Text(if (!notificationSyncEnabled) "Off · choose what to share" else if (notificationAccessGranted) "On · private notifications are filtered" else "Setup required · grant notification access",
                                    color = Color(0xFF9699A3), fontSize = 11.sp)
                            }
                            TextButton(onClick = onOpenNotificationSettings) {
                                Text(if (notificationSyncEnabled && notificationAccessGranted) "Manage" else "Set up", color = Color(0xFF0A84FF))
                            }
                        }
                    }
                }
            }

            Spacer(modifier = Modifier.height(12.dp))

            HomeSectionHeader(
                title = "Private group",
                subtitle = when (pairing.role) {
                    "admin" -> "This device is the admin"
                    "member" -> "Connected to admin"
                    else -> "Set up a private group"
                },
                icon = Icons.Default.Devices,
                expanded = showGroupControls,
                onClick = { showGroupControls = !showGroupControls }
            )
            AnimatedVisibility(visible = showGroupControls || pairing.incoming != null || pairing.outgoing.isNotEmpty()) {
                Column {
                    Spacer(Modifier.height(8.dp))

            Column(modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                .background(Color(0xFF14141C)).padding(12.dp)) {
                Text(when (pairing.role) {
                    "admin" -> "Admin device · private sync"
                    "member" -> "Connected to admin · private sync"
                    else -> "Private sync is off"
                }, color = Color.White, fontWeight = FontWeight.SemiBold)
                if (pairing.role == "unpaired") {
                    TextButton(onClick = onBecomeAdmin) { Text("Make this device admin") }
                    pairing.incoming?.let { invite ->
                        Text(if (invite.code == null) "${invite.name} wants to connect. Trust this device?"
                            else "Compare code ${invite.code} on both devices. Waiting for admin confirmation.",
                            color = Color.White)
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
                        Text("${pending.name}: ${pending.code ?: "waiting for approval"}", color = Color.White)
                        if (pending.code != null) TextButton(onClick = { onConfirmInvite(pending.requestId) }) {
                            Text("Codes match · connect")
                        }
                    }
                }
            }
                }
            }

            Spacer(modifier = Modifier.height(12.dp))

            Row(
                Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                    .background(Color(0xFF11141B)).padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically
            ) {
                Column(Modifier.weight(1f).padding(end = 12.dp)) {
                    Text("Automatic sharing", color = Color.White, fontSize = 14.sp, fontWeight = FontWeight.Medium)
                    Text("New photos & screenshots", color = Color(0xFF9699A3), fontSize = 12.sp)
                }
                Switch(checked = automaticSharingEnabled, onCheckedChange = onAutomaticSharingChange)
            }
            TextButton(onClick = onOpenPrivacyPolicy) {
                Text("Privacy policy", color = Color(0xFF0A84FF), fontSize = 12.sp)
            }
            // Nearby devices header
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Icon(Icons.Default.Devices, contentDescription = null, tint = Color(0xFF0A84FF), modifier = Modifier.size(16.dp))
                    Spacer(modifier = Modifier.width(8.dp))
                    Text(
                        "Nearby devices",
                        fontWeight = FontWeight.SemiBold,
                        fontSize = 14.sp,
                        color = Color(0xFFF5F5F7)
                    )
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    TextButton(onClick = onRescan) {
                        Text("Rescan", color = Color(0xFF0A84FF), fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    }
                    TextButton(onClick = { showIpDialog = true }) {
                        Text("+ Add IP", color = Color(0xFF0A84FF), fontSize = 12.sp, fontWeight = FontWeight.Medium)
                    }
                }
            }

            Spacer(modifier = Modifier.height(8.dp))

            Column(modifier = Modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                if (peers.isEmpty()) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 32.dp),
                            contentAlignment = Alignment.Center
                        ) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Icon(Icons.Default.Devices, contentDescription = null, modifier = Modifier.size(42.dp), tint = Color(0xFF2C2C32))
                                Spacer(modifier = Modifier.height(10.dp))
                                Text("Looking for devices on your Wi-Fi...", color = Color(0xFF636366), fontSize = 13.sp)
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

                if (mirroredNotifications.isNotEmpty()) {
                    Spacer(modifier = Modifier.height(12.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Icon(Icons.Default.Notifications, contentDescription = null, tint = Color(0xFF0A84FF), modifier = Modifier.size(16.dp))
                        Spacer(modifier = Modifier.width(8.dp))
                        Text("Notifications (${mirroredNotifications.size})", fontWeight = FontWeight.SemiBold,
                            fontSize = 14.sp, color = Color(0xFFF5F5F7), modifier = Modifier.weight(1f))
                        TextButton(onClick = onClearMirroredNotifications) { Text("Clear history", color = Color(0xFF0A84FF), fontSize = 12.sp) }
                    }
                    mirroredNotifications.forEach { item ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(16.dp))
                                .background(Color(0xE60E0E14))
                                .border(1.dp, Color(0x1AFFFFFF), RoundedCornerShape(16.dp))
                                .padding(12.dp),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Column(Modifier.weight(1f)) {
                                Text("${item.appName} · ${item.title}", fontWeight = FontWeight.SemiBold, fontSize = 13.sp, color = Color.White, maxLines = 1)
                                Text("${item.sourceName}${if (item.message.isNotBlank()) ": ${item.message}" else ""}",
                                    fontSize = 11.5.sp, color = Color(0xFF9699A3), maxLines = 2)
                            }
                            if (item.clearable) {
                                IconButton(onClick = { onDismissMirroredNotification(item) }, modifier = Modifier.size(30.dp)) {
                                    Icon(Icons.Default.Close, contentDescription = "Dismiss", tint = Color(0xFF86868B), modifier = Modifier.size(16.dp))
                                }
                            }
                        }
                    }
                }

                if (fileHistory.isNotEmpty()) {
                        Spacer(modifier = Modifier.height(12.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically
                        ) {
                            Icon(Icons.Default.FolderOpen, contentDescription = null, tint = Color(0xFFF5F5F7), modifier = Modifier.size(16.dp))
                            Spacer(modifier = Modifier.width(8.dp))
                            Text("File History (${fileHistory.size})", fontWeight = FontWeight.SemiBold,
                                fontSize = 14.sp, color = Color(0xFFF5F5F7), modifier = Modifier.weight(1f))
                            TextButton(onClick = onClearFileHistory) { Text("Clear history", color = Color(0xFF0A84FF), fontSize = 12.sp) }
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
            Spacer(modifier = Modifier.height(24.dp))
        }
    }
}

@Composable
private fun HomeSectionHeader(
    title: String,
    subtitle: String,
    icon: ImageVector,
    expanded: Boolean,
    onClick: () -> Unit
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(18.dp))
            .background(Color(0xFF141823))
            .border(1.dp, Color(0x2AFFFFFF), RoundedCornerShape(18.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically
    ) {
        Icon(icon, contentDescription = null, tint = Color(0xFF75B5FF), modifier = Modifier.size(20.dp))
        Spacer(Modifier.width(12.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Text(subtitle, color = Color(0xFF9699A3), fontSize = 11.sp, maxLines = 1)
        }
        Icon(
            if (expanded) Icons.Default.ExpandLess else Icons.Default.ExpandMore,
            contentDescription = if (expanded) "Collapse $title" else "Expand $title",
            tint = Color(0xFF9699A3),
            modifier = Modifier.size(20.dp)
        )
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
            .background(Color(0xE60E0E14))
            .border(1.dp, Color(0x1AFFFFFF), RoundedCornerShape(18.dp))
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
                    .background(Color(0x1A0A84FF)),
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
                    tint = Color(0xFF0A84FF)
                )
            }

            Spacer(modifier = Modifier.width(12.dp))

            Column(modifier = Modifier.weight(1f)) {
                Text(peer.name, fontWeight = FontWeight.SemiBold, fontSize = 14.sp, color = Color.White, maxLines = 1)
                Text(
                    if (peer.port == 52520) "${peer.os.uppercase()} • ${peer.host}" else "${peer.os.uppercase()} • ${peer.host}:${peer.port}",
                    fontSize = 11.5.sp,
                    color = Color(0xFF86868B), maxLines = 1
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
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF)),
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp)
            ) {
                Text(if (trusted) "Send" else if (canInvite) "Pair device" else "Pair device", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
            val peerOsLower = peer.os.lowercase()
            val peerIsDesktop = peerOsLower.contains("win") || peerOsLower.contains("mac") || peerOsLower.contains("darwin") || peerOsLower.contains("linux")
            if (trusted && peerIsDesktop) Button(
                onClick = onSharePhoneScreen, modifier = Modifier.weight(1f),
                shape = RoundedCornerShape(999.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF252A38)),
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
    val statusColor = if (isReceived) Color(0xFF30D158) else Color(0xFF0A84FF)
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
            .background(Color(0xE60E0E14))
            .border(1.dp, Color(0x1AFFFFFF), RoundedCornerShape(16.dp))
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
                    .background(Color(0x240A84FF)),
                contentAlignment = Alignment.Center
            ) {
                Icon(
                    imageVector = when {
                        isImage -> Icons.Default.Image
                        isPdf -> Icons.Default.PictureAsPdf
                        else -> Icons.Default.Description
                    },
                    contentDescription = null,
                    tint = Color(0xFF0A84FF),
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
                    color = Color.White,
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
                Text("Resend", fontSize = 12.sp, color = Color(0xFF8CBFFF))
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
