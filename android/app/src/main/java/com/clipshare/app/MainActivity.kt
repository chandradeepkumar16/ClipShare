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
import androidx.compose.material.icons.filled.Computer
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.FolderOpen
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PhoneAndroid
import androidx.compose.material.icons.filled.PictureAsPdf
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.SkipNext
import androidx.compose.material.icons.filled.SkipPrevious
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
private fun ConnectionSignalPill(state: GroupConnectionState, onlineCount: Int) {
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
                GroupConnectionState.DISCONNECTED -> "Offline"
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

    private val quitReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context?, intent: Intent?) {
            if (intent?.action == ClipSyncService.ACTION_QUIT) finishAffinity()
        }
    }

    private val _livePeers = MutableStateFlow<List<DevicePeer>>(emptyList())
    private val _connectionState = MutableStateFlow(GroupConnectionState.DISCONNECTED)
    private val _mediaState = MutableStateFlow(MediaState())
    private var syncService: ClipSyncService? = null
    private var isBound = false
    private val clipboardManager by lazy { getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager }
    private val clipboardChangeListener = ClipboardManager.OnPrimaryClipChangedListener {
        syncService?.triggerClipboardBroadcast()
    }

    private val connection = object : ServiceConnection {
        override fun onServiceConnected(className: ComponentName, service: IBinder) {
            val binder = service as ClipSyncService.LocalBinder
            val s = binder.getService()
            syncService = s
            isBound = true
            lifecycleScope.launch {
                s.groupConnectionState.collect { _connectionState.value = it }
            }
            if (hasWindowFocus()) s.triggerClipboardBroadcast()

            runOnUiThread {
                s.discoveryManager.peersList.observe(this@MainActivity) { peerList ->
                    _livePeers.value = peerList
                }
            }

            lifecycleScope.launch {
                s.syncEngine.incomingFiles.collect { fileName ->
                    runOnUiThread {
                        ClipSyncService.publishNotchEvent(this@MainActivity, "File received", "$fileName · Downloads")
                    }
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
        val quitFilter = IntentFilter(ClipSyncService.ACTION_QUIT)
        if (Build.VERSION.SDK_INT >= 33) registerReceiver(quitReceiver, quitFilter, Context.RECEIVER_NOT_EXPORTED)
        else registerReceiver(quitReceiver, quitFilter)

        // Poll media state from Windows peer every 2.5s
        lifecycleScope.launch(kotlinx.coroutines.Dispatchers.IO) {
            while (true) {
                try {
                    val trusted = PairingManager.trustedPeers(_livePeers.value)
                    val peer = trusted.firstOrNull { it.os.contains("win", true) } ?: trusted.firstOrNull()
                    if (peer != null) {
                        val url = java.net.URL("http://${peer.host}:${peer.port}/api/media")
                        val conn = url.openConnection() as java.net.HttpURLConnection
                        conn.connectTimeout = 1500
                        conn.readTimeout = 1500
                        PairingManager.sign(peer.id, "GET", "/api/media").forEach { (key, value) -> conn.setRequestProperty(key, value) }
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
                } catch (e: Exception) {}
                kotlinx.coroutines.delay(2500)
            }
        }

        val permissionsToRequest = mutableListOf<String>()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            if (checkSelfPermission(android.Manifest.permission.POST_NOTIFICATIONS) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                permissionsToRequest.add(android.Manifest.permission.POST_NOTIFICATIONS)
            }
            if (checkSelfPermission(android.Manifest.permission.READ_MEDIA_IMAGES) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                permissionsToRequest.add(android.Manifest.permission.READ_MEDIA_IMAGES)
            }
        } else {
            if (checkSelfPermission(android.Manifest.permission.READ_EXTERNAL_STORAGE) != android.content.pm.PackageManager.PERMISSION_GRANTED) {
                permissionsToRequest.add(android.Manifest.permission.READ_EXTERNAL_STORAGE)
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
                    val pairingState by PairingManager.state.collectAsState()
                    val connectionState by _connectionState.collectAsState()
                    val mediaState by _mediaState.collectAsState()
                    val fileHistoryState by FileHistoryStore.getInstance(this@MainActivity).records.collectAsState()

                    ModernClipScreen(
                        initialText = initialText,
                        peers = peersState,
                        pairing = pairingState,
                        connectionState = connectionState,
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
                        onBroadcast = { text -> broadcastText(text) },
                        onAddManualIp = { ip -> syncService?.discoveryManager?.addManualPeer(ip) },
                        onReadClipboard = {
                            val clip = clipboardManager.primaryClip
                            if (clip != null && clip.itemCount > 0) {
                                clip.getItemAt(0).text?.toString() ?: ""
                            } else ""
                        },
                        onOpenTouchpad = { openTouchpad() },
                        onOpenMirror = { openScreenMirror() },
                        onSharePhoneScreen = { peer -> openPhoneShare(peer) },
                        onMediaControl = { act -> controlMedia(act) },
                        onOpenHistoryFile = { record -> openHistoryFile(record) },
                        onDeleteHistoryFile = { record -> FileHistoryStore.getInstance(this@MainActivity).removeRecord(record.id) },
                        onClearFileHistory = { FileHistoryStore.getInstance(this@MainActivity).clearHistory() },
                        onRescan = { syncService?.discoveryManager?.rescan() },
                        notificationSyncEnabled = NotificationSyncPreferences.enabled(this@MainActivity),
                        notificationAccessGranted = NotificationSyncPreferences.listenerAllowed(this@MainActivity),
                        onOpenNotificationSettings = { startActivity(Intent(this@MainActivity, NotificationSyncSettingsActivity::class.java)) }
                    )
                }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        clipboardManager.addPrimaryClipChangedListener(clipboardChangeListener)
        val serviceIntent = Intent(this, ClipSyncService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(serviceIntent)
        } else {
            startService(serviceIntent)
        }
        syncService?.triggerClipboardBroadcast()
    }

    override fun onPause() {
        clipboardManager.removePrimaryClipChangedListener(clipboardChangeListener)
        super.onPause()
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) syncService?.triggerClipboardBroadcast()
    }

    private fun sendText(peer: DevicePeer, text: String) {
        val s = syncService ?: return
        s.syncEngine.sendTextToPeer(text, peer, s.discoveryManager.deviceId, s.discoveryManager.deviceName, onComplete = { ok ->
            runOnUiThread {
                ClipSyncService.publishNotchEvent(this, if (ok) "Clipboard sent" else "Clipboard not sent", peer.name)
            }
        })
    }

    private fun pairingAction(action: suspend () -> Unit) {
        lifecycleScope.launch {
            try { action() }
            catch (error: Exception) {
                ClipSyncService.publishNotchEvent(this@MainActivity, "Pairing failed", error.message ?: "Try again")
            }
        }
    }

    private fun openTouchpad() {
        val peers = PairingManager.trustedPeers(_livePeers.value)
        val target = peers.firstOrNull { it.os.equals("windows", ignoreCase = true) } ?: peers.firstOrNull()
        if (target != null) {
            val intent = Intent(this, TouchpadActivity::class.java).apply {
                putExtra("peerHost", target.host)
                putExtra("peerPort", target.port)
            }
            startActivity(intent)
        } else {
            ClipSyncService.publishNotchEvent(this, "No device connected", "Join a trusted group first")
        }
    }

    private fun openScreenMirror() {
        val peers = PairingManager.trustedPeers(_livePeers.value)
        val target = peers.firstOrNull { it.os.equals("windows", ignoreCase = true) } ?: peers.firstOrNull()
        if (target != null) {
            val intent = Intent(this, ScreenMirrorActivity::class.java).apply {
                putExtra("peerHost", target.host)
                putExtra("peerPort", target.port)
            }
            startActivity(intent)
        } else {
            ClipSyncService.publishNotchEvent(this, "No device connected", "Join a trusted group first")
        }
    }

    private fun openPhoneShare(peer: DevicePeer) {
        if (!PairingManager.isTrusted(peer.id)) {
            ClipSyncService.publishNotchEvent(this, "Device not trusted", "Trust it before sharing")
            return
        }
        startActivity(Intent(this, PhoneShareActivity::class.java).apply {
            putExtra("peerId", peer.id)
            putExtra("peerName", peer.name)
            putExtra("peerHost", peer.host)
            putExtra("peerPort", peer.port)
        })
    }

    private fun sendFile(peer: DevicePeer, uri: Uri) {
        val s = syncService ?: return
        s.syncEngine.sendFileToPeer(uri, peer, onComplete = { ok, name ->
            runOnUiThread {
                ClipSyncService.publishNotchEvent(this, if (ok) "File sent" else "File not sent", "$name · ${peer.name}")
            }
        })
    }

    private fun broadcastText(text: String) {
        val selfId = syncService?.discoveryManager?.deviceId
        val peers = PairingManager.trustedPeers(_livePeers.value.distinctBy { it.id }).filter { it.id != selfId }
        if (peers.isEmpty()) {
            ClipSyncService.publishNotchEvent(this, "No trusted devices online", "Check Wi-Fi and rescan")
            return
        }
        for (peer in peers) sendText(peer, text)
    }

    private fun controlMedia(action: String) {
        val trusted = PairingManager.trustedPeers(_livePeers.value)
        val peer = trusted.firstOrNull { it.os.contains("win", true) } ?: trusted.firstOrNull() ?: return
        lifecycleScope.launch(kotlinx.coroutines.Dispatchers.IO) {
            try {
                val url = java.net.URL("http://${peer.host}:${peer.port}/api/media/control")
                val conn = url.openConnection() as java.net.HttpURLConnection
                conn.requestMethod = "POST"
                conn.setRequestProperty("Content-Type", "application/json")
                PairingManager.sign(peer.id, "POST", "/api/media/control").forEach { (key, value) -> conn.setRequestProperty(key, value) }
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
            } catch (e: Exception) {}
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ModernClipScreen(
    initialText: String,
    peers: List<DevicePeer>,
    pairing: PairingState,
    connectionState: GroupConnectionState,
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
    onBroadcast: (String) -> Unit,
    onAddManualIp: (String) -> Unit,
    onReadClipboard: () -> String,
    onOpenTouchpad: () -> Unit,
    onOpenMirror: () -> Unit,
    onSharePhoneScreen: (DevicePeer) -> Unit,
    onMediaControl: (String) -> Unit,
    onOpenHistoryFile: (FileTransferRecord) -> Unit,
    onDeleteHistoryFile: (FileTransferRecord) -> Unit,
    onClearFileHistory: () -> Unit,
    onRescan: () -> Unit,
    notificationSyncEnabled: Boolean,
    notificationAccessGranted: Boolean,
    onOpenNotificationSettings: () -> Unit
) {
    var textInput by remember { mutableStateOf(initialText) }
    var showIpDialog by remember { mutableStateOf(false) }
    var manualIpText by remember { mutableStateOf("") }
    var selectedPeerForFile by remember { mutableStateOf<DevicePeer?>(null) }

    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.GetMultipleContents()
    ) { uris: List<Uri> ->
        if (uris.isNotEmpty() && selectedPeerForFile != null) {
            uris.forEach { uri ->
                onSendFileToPeer(selectedPeerForFile!!, uri)
            }
        }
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
                    Text("ClipShare", fontWeight = FontWeight.Bold, fontSize = 15.sp,
                        color = Color.White, letterSpacing = (-0.3).sp)
                    Spacer(Modifier.width(8.dp))
                    ConnectionSignalPill(
                        state = connectionState,
                        onlineCount = peers.distinctBy { it.id }.count { peer -> pairing.peers.any { it.id == peer.id } }
                    )
                    Spacer(Modifier.weight(1f))
                    IconButton(onClick = onOpenMirror, modifier = Modifier.size(34.dp)) {
                        Icon(Icons.Default.Computer, contentDescription = "Mirror", tint = Color(0xFF0A84FF), modifier = Modifier.size(20.dp))
                    }
                    IconButton(onClick = onOpenTouchpad, modifier = Modifier.size(34.dp)) {
                        Icon(Icons.Default.PhoneAndroid, contentDescription = "Trackpad", tint = Color(0xFF86868B), modifier = Modifier.size(19.dp))
                    }
                    IconButton(onClick = { showIpDialog = true }, modifier = Modifier.size(34.dp)) {
                        Icon(Icons.Default.Add, contentDescription = "Add IP", tint = Color(0xFF86868B), modifier = Modifier.size(20.dp))
                    }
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
            // Live Media Island Card (ONLY when audio/video is actively playing or paused)
            AnimatedVisibility(visible = media.hasMedia && media.title.isNotEmpty() && (media.playing || media.status == "Playing" || media.status == "Paused")) {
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

            // Dynamic Island Input Card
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
                        placeholder = { Text("Share text, links, or prompts instantly...", color = Color(0xFF636366), fontSize = 14.sp) },
                        colors = OutlinedTextFieldDefaults.colors(
                            focusedBorderColor = Color.Transparent,
                            unfocusedBorderColor = Color.Transparent,
                            focusedTextColor = Color(0xFFF5F5F7),
                            unfocusedTextColor = Color(0xFFF5F5F7)
                        ),
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(100.dp)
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

                        Spacer(modifier = Modifier.width(8.dp))

                        Button(
                            onClick = { onBroadcast(textInput) },
                            enabled = textInput.isNotBlank(),
                            shape = RoundedCornerShape(999.dp),
                            colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF)),
                            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp)
                        ) {
                            Icon(Icons.AutoMirrored.Filled.Send, contentDescription = null, modifier = Modifier.size(14.dp))
                            Spacer(modifier = Modifier.width(6.dp))
                            Text("Send to All", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
                        }
                    }
                }
            }

            Spacer(modifier = Modifier.height(20.dp))

            Column(
                modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                    .background(Color(0xFF14141C)).border(1.dp, Color(0x22FFFFFF), RoundedCornerShape(18.dp)).padding(14.dp)
            ) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Column(Modifier.weight(1f)) {
                        Text("Notification sync", color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                        Text(if (!notificationSyncEnabled) "Off · choose what to share" else if (notificationAccessGranted) "On · private notifications are filtered" else "Setup required · grant notification access",
                            color = Color(0xFF9699A3), fontSize = 11.sp)
                    }
                    TextButton(onClick = onOpenNotificationSettings) { Text("Set up", color = Color(0xFF0A84FF)) }
                }
            }

            Spacer(modifier = Modifier.height(12.dp))

            val trustedWindows = peers.firstOrNull { peer ->
                peer.os.equals("windows", true) && pairing.peers.any { it.id == peer.id }
            }
            Column(
                modifier = Modifier.fillMaxWidth().clip(RoundedCornerShape(18.dp))
                    .background(Color(0xFF14141C))
                    .border(1.dp, Color(0x330A84FF), RoundedCornerShape(18.dp))
                    .padding(14.dp)
            ) {
                Text("Screen mirroring", color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp)
                Text("Choose which screen to show", color = Color(0xFF86868B), fontSize = 12.sp)
                Spacer(Modifier.height(10.dp))
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
                    OutlinedButton(onClick = onOpenMirror, enabled = trustedWindows != null,
                        modifier = Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 6.dp)) {
                        Text("View PC", fontSize = 12.sp, maxLines = 1)
                    }
                    Button(onClick = { trustedWindows?.let(onSharePhoneScreen) }, enabled = trustedWindows != null,
                        modifier = Modifier.weight(1f), contentPadding = PaddingValues(horizontal = 6.dp),
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF0A84FF))) {
                        Text("Share phone", fontSize = 12.sp, maxLines = 1)
                    }
                }
                if (trustedWindows == null) Text("Connect a trusted Windows PC to mirror screens.",
                    color = Color(0xFF86868B), fontSize = 11.sp)
            }

            Spacer(modifier = Modifier.height(12.dp))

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

            Spacer(modifier = Modifier.height(12.dp))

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
                        "Connected Devices",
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
                                    selectedPeerForFile = peer
                                    filePicker.launch("*/*")
                                },
                                onSharePhoneScreen = { onSharePhoneScreen(peer) }
                            )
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
                            TextButton(onClick = onClearFileHistory) { Text("Clear", color = Color(0xFF0A84FF), fontSize = 12.sp) }
                        }
                        Spacer(modifier = Modifier.height(4.dp))
                    fileHistory.forEach { record ->
                        FileHistoryTile(
                            record = record,
                            onOpen = { onOpenHistoryFile(record) },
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
fun DeviceTile(peer: DevicePeer, trusted: Boolean, canInvite: Boolean, onInvite: () -> Unit,
               onRevoke: () -> Unit, onSend: () -> Unit, onSendFile: () -> Unit,
               onSharePhoneScreen: () -> Unit) {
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
                Text(if (trusted) "Send" else if (canInvite) "Invite" else "Unpaired", fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
            }
            if (trusted && peer.os.equals("windows", true)) Button(
                onClick = onSharePhoneScreen, modifier = Modifier.weight(1f),
                shape = RoundedCornerShape(999.dp),
                colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF252A38)),
                contentPadding = PaddingValues(horizontal = 8.dp, vertical = 6.dp)
            ) { Text("Share screen", fontSize = 12.sp, maxLines = 1) }
        }
        if (trusted) Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
            TextButton(onClick = onSendFile) { Text("Send file", fontSize = 12.sp) }
            TextButton(onClick = onRevoke) { Text("Remove", fontSize = 12.sp) }
        }
    }
}

@Composable
fun FileHistoryTile(
    record: FileTransferRecord,
    onOpen: () -> Unit,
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
