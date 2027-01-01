package com.clipshare.app

import android.content.*
import android.net.Uri
import android.os.*
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicInteger

class ShareReceiveActivity : ComponentActivity() {
    private data class Payload(val uris: List<Uri>, val text: String)
    private data class Recipient(val id: String, val name: String, val os: String, val online: Boolean)
    private val payload = MutableStateFlow(Payload(emptyList(), ""))
    private val onlinePeers = MutableStateFlow<List<DevicePeer>>(emptyList())
    private val recipients = MutableStateFlow<List<Recipient>>(emptyList())
    private val status = MutableStateFlow("")
    private val sending = MutableStateFlow(false)
    private val rescanning = MutableStateFlow(false)
    private val jobs = mutableListOf<Job>()
    private var generation = 0
    private var service: ClipSyncService? = null
    private var bound = false
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            service = (binder as ClipSyncService.LocalBinder).getService()
            bound = true
            service?.discoveryManager?.peersList?.observe(this@ShareReceiveActivity) {
                onlinePeers.value = it.distinctBy(DevicePeer::id)
                loadRecipients()
            }
            loadRecipients()
        }
        override fun onServiceDisconnected(name: ComponentName?) { service = null; bound = false }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        ConnectedHome.load(this)
        super.onCreate(savedInstanceState)
        accept(intent)
        val serviceIntent = Intent(this, ClipSyncService::class.java)
        if (Build.VERSION.SDK_INT >= 26) startForegroundService(serviceIntent) else startService(serviceIntent)
        bindService(serviceIntent, connection, Context.BIND_AUTO_CREATE)
        setContent {
            val current by payload.collectAsState()
            val peers by onlinePeers.collectAsState()
            val devices by recipients.collectAsState()
            val message by status.collectAsState()
            val busy by sending.collectAsState()
            val scanning by rescanning.collectAsState()
            NearBindTheme {
                var confirmAll by remember { mutableStateOf(false) }
                if (confirmAll) AlertDialog(onDismissRequest = { confirmAll = false }, title = { Text("Send to all connected devices?") },
                    text = { Text("Every connected trusted device will receive this content. Choose a named device to send to just one.") },
                    confirmButton = { TextButton(onClick = { confirmAll = false; send(current, null) }) { Text("Send to all") } },
                    dismissButton = { TextButton(onClick = { confirmAll = false }) { Text("Cancel") } })
                Surface(Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    Column(Modifier.fillMaxSize().safeDrawingPadding().imePadding().padding(horizontal = 20.dp, vertical = 16.dp)) {
                        Text("Share with Nearbind", style = MaterialTheme.typography.headlineSmall, fontWeight = FontWeight.Bold)
                        Spacer(Modifier.height(8.dp))
                        Text(if (current.uris.isEmpty()) "Text ready to send" else "${current.uris.size} file(s) ready to send", color = ConnectedHome.Muted)
                        Spacer(Modifier.height(12.dp))
                        if (current.uris.isEmpty()) Text(current.text.take(180), maxLines = 4, color = ConnectedHome.Ink)
                        else current.uris.take(3).forEach { Text(displayName(it), maxLines = 1, color = ConnectedHome.Ink) }
                        if (current.uris.size > 3) Text("and ${current.uris.size - 3} more", color = ConnectedHome.Muted)
                        Spacer(Modifier.height(18.dp))
                        Text("Send to", style = MaterialTheme.typography.titleMedium)
                        Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                            TextButton(onClick = { rescan() }, enabled = !scanning && !busy) {
                                Text(if (scanning) "Scanning…" else "Rescan")
                            }
                        }
                        if (devices.isEmpty()) {
                            Spacer(Modifier.height(10.dp))
                            Text("No other group devices are online yet.", color = ConnectedHome.Muted)
                        } else {
                            Button(onClick = { confirmAll = true }, enabled = !busy, modifier = Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                                Text("All devices in group")
                            }
                            LazyColumn(Modifier.weight(1f)) {
                                items(devices.filter { it.online }, key = Recipient::id) { device ->
                                    OutlinedButton(onClick = { send(current, device) }, enabled = !busy,
                                        modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp)) {
                                        Column(Modifier.fillMaxWidth()) {
                                            Text(device.name, maxLines = 1, color = ConnectedHome.Ink)
                                            Text("${device.os} · Online", style = MaterialTheme.typography.bodySmall, color = ConnectedHome.Muted)
                                        }
                                    }
                                }
                            }
                        }
                        if (message.isNotBlank()) Text(message, color = ConnectedHome.Muted, modifier = Modifier.padding(top = 8.dp))
                        TextButton(onClick = { if (busy) cancelSend() else finish() }, modifier = Modifier.fillMaxWidth()) {
                            Text(if (busy) "Stop sharing" else "Close")
                        }
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) { super.onNewIntent(intent); setIntent(intent); accept(intent); status.value = "" }

    @Suppress("DEPRECATION")
    private fun accept(intent: Intent?) {
        if (intent == null) return
        val uris = mutableListOf<Uri>()
        when (intent.action) {
            Intent.ACTION_SEND -> (intent.getParcelableExtra<Uri>(Intent.EXTRA_STREAM))?.let(uris::add)
            Intent.ACTION_SEND_MULTIPLE -> uris.addAll(intent.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty())
        }
        intent.clipData?.let { clip -> for (index in 0 until clip.itemCount) clip.getItemAt(index).uri?.let(uris::add) }
        val text = intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString().orEmpty()
        payload.value = Payload(uris.distinct(), text)
    }

    private fun displayName(uri: Uri): String = try {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
            if (it.moveToFirst()) it.getString(0) else null
        } ?: uri.lastPathSegment ?: "Shared file"
    } catch (_: Exception) { uri.lastPathSegment ?: "Shared file" }

    private fun rescan() {
        val s = service ?: return
        rescanning.value = true
        s.discoveryManager.rescan()
        loadRecipients()
        lifecycleScope.launch {
            kotlinx.coroutines.delay(2200)
            loadRecipients()
            rescanning.value = false
        }
    }

    private fun loadRecipients() {
        val s = service ?: return
        val pairState = PairingManager.state.value
        val self = s.discoveryManager.deviceId
        if (pairState.role == "admin") {
            val live = onlinePeers.value.associateBy(DevicePeer::id)
            recipients.value = pairState.peers.filter { it.id != self }.map { peer ->
                val device = live[peer.id]
                Recipient(peer.id, device?.name ?: peer.name, device?.os ?: "Device", device != null)
            }
            return
        }
        val admin = pairState.peers.firstOrNull { it.id == pairState.adminId } ?: run {
            recipients.value = emptyList(); return
        }
        lifecycleScope.launch(Dispatchers.IO) {
            try {
                val connection = java.net.URL("http://${admin.host}:${admin.port}/api/group/devices").openConnection() as java.net.HttpURLConnection
                connection.connectTimeout = 2500; connection.readTimeout = 2500
                PairingManager.sign(admin.id, "GET", "/api/group/devices").forEach { (key, value) -> connection.setRequestProperty(key, value) }
                if (connection.responseCode == 200) {
                    val json = org.json.JSONArray(connection.inputStream.bufferedReader().use { it.readText() })
                    val parsed = (0 until json.length()).map { json.getJSONObject(it) }
                        .filter { it.optString("id") != self }
                        .map { Recipient(it.getString("id"), it.optString("name", "Device"), it.optString("os", "device"),
                            it.optBoolean("online", false)) }
                    recipients.value = parsed
                }
                connection.disconnect()
            } catch (_: Exception) {
                recipients.value = listOf(Recipient(admin.id, admin.name, "Admin", onlinePeers.value.any { it.id == admin.id }))
            }
        }
    }

    private fun send(shared: Payload, selected: Recipient?) {
        val s = service ?: run { status.value = "Nearbind is connecting. Try again."; return }
        if (shared.uris.isEmpty() && shared.text.isBlank()) { status.value = "Nothing to share"; return }
        if (sending.value) return
        val state = PairingManager.state.value
        val peers = onlinePeers.value.distinctBy(DevicePeer::id)
        val admin = state.peers.firstOrNull { it.id == state.adminId }
        val chosen = if (selected != null) listOf(selected) else recipients.value.filter { it.online }
        val targets = chosen.mapNotNull { recipient ->
            val direct = peers.firstOrNull { it.id == recipient.id && PairingManager.isTrusted(it.id) }
            val via = direct ?: if (state.role == "member") peers.firstOrNull { it.id == admin?.id } else null
            via?.let { it to recipient.id }
        }.distinctBy { it.second }
        if (targets.isEmpty()) { status.value = "Selected device is offline"; return }
        val count = targets.size * maxOf(1, shared.uris.size)
        val remaining = AtomicInteger(count)
        val successes = AtomicInteger(0)
        val activeGeneration = ++generation
        sending.value = true
        status.value = "Sending…"
        fun complete(ok: Boolean) {
            if (generation != activeGeneration) return
            if (ok) successes.incrementAndGet()
            if (remaining.decrementAndGet() == 0) runOnUiThread {
                sending.value = false
                status.value = "Sent ${successes.get()} of $count item(s)"
                jobs.clear()
            }
        }
        targets.forEach { (peer, targetId) ->
            if (shared.uris.isEmpty()) {
                jobs.add(s.syncEngine.sendTextToPeer(shared.text, peer, s.discoveryManager.deviceId,
                    s.discoveryManager.deviceName, { complete(it) }, groupTargetId = targetId))
            } else shared.uris.forEach { uri ->
                s.markManuallySharedImage(uri)
                jobs.add(s.syncEngine.sendFileToPeer(uri, peer, onComplete = { ok, _ -> complete(ok) }, groupTargetId = targetId))
            }
        }
    }

    private fun cancelSend() {
        generation++
        jobs.forEach(Job::cancel)
        jobs.clear(); sending.value = false; status.value = "Sharing stopped"
    }

    override fun onDestroy() { if (bound) unbindService(connection); super.onDestroy() }
}
