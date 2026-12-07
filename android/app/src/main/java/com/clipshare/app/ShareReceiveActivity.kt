package com.clipshare.app

import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.ServiceConnection
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.os.IBinder
import android.provider.OpenableColumns
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.lifecycle.lifecycleScope
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.Job
import org.json.JSONArray
import java.net.HttpURLConnection
import java.net.URL
import java.util.concurrent.atomic.AtomicInteger

/** A focused Android Sharesheet destination; only explicitly trusted peers are offered. */
class ShareReceiveActivity : ComponentActivity() {
    private data class SharePayload(val files: List<Uri>, val text: String)
    private data class GroupRecipient(val id: String, val name: String, val os: String, val online: Boolean)
    private val payload = MutableStateFlow(SharePayload(emptyList(), ""))
    private val peers = MutableStateFlow<List<DevicePeer>>(emptyList())
    private val progress = MutableStateFlow("")
    private val group = MutableStateFlow<List<GroupRecipient>>(emptyList())
    private val sending = MutableStateFlow(false)
    private val transfers = mutableListOf<Job>()
    private var shareGeneration = 0
    private var service: ClipSyncService? = null
    private var bound = false
    private val connection = object : ServiceConnection {
        override fun onServiceConnected(name: ComponentName?, binder: IBinder?) {
            service = (binder as ClipSyncService.LocalBinder).getService()
            bound = true
            service?.discoveryManager?.peersList?.observe(this@ShareReceiveActivity) { peers.value = it; refreshGroup() }
            refreshGroup()
        }
        override fun onServiceDisconnected(name: ComponentName?) { service = null; bound = false }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        accept(intent)
        val serviceIntent = Intent(this, ClipSyncService::class.java)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) startForegroundService(serviceIntent)
        else startService(serviceIntent)
        bindService(serviceIntent, connection, Context.BIND_AUTO_CREATE)

        setContent {
            val share by payload.collectAsState()
            val discovered by peers.collectAsState()
            val pairing by PairingManager.state.collectAsState()
            val message by progress.collectAsState()
            val members by group.collectAsState()
            val busy by sending.collectAsState()
            val trusted = PairingManager.trustedPeers(discovered.distinctBy { it.id })
            val count = share.files.size
            MaterialTheme(colorScheme = darkColorScheme(primary = Color(0xFF0A84FF),
                background = Color(0xFF05070D), surface = Color(0xFF16161C))) {
                Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                    Column(Modifier.fillMaxSize().safeDrawingPadding().padding(horizontal = 20.dp, vertical = 12.dp)) {
                        Text("Share with ClipShare", style = MaterialTheme.typography.titleLarge,
                            fontWeight = FontWeight.Bold)
                        Spacer(Modifier.height(8.dp))
                        Text(if (count > 0) "$count ${if (count == 1) "file" else "files"} ready to send"
                             else "Text ready to send", color = Color.LightGray)
                        Spacer(Modifier.height(12.dp))
                        if (count > 0) {
                            share.files.take(2).forEach { uri ->
                                Text(fileName(uri), modifier = Modifier.padding(vertical = 4.dp),
                                    maxLines = 1, color = Color.White)
                            }
                            if (count > 2) Text("and ${count - 2} more", color = Color.LightGray)
                        } else {
                            Text(share.text.take(180), maxLines = 4, color = Color.White)
                        }
                        Spacer(Modifier.height(16.dp))
                        Text("Send to", style = MaterialTheme.typography.titleMedium)
                        Spacer(Modifier.height(8.dp))
                        if (trusted.isEmpty()) Text("No trusted devices online. Open ClipShare to connect a device.",
                            color = Color.LightGray)
                        else {
                            Button(onClick = { send(share, null) }, enabled = !busy,
                                modifier = Modifier.fillMaxWidth()) {
                                Text("All devices in group")
                            }
                            LazyColumn(modifier = Modifier.weight(1f)) {
                                items(members, key = { it.id }) { member ->
                                    OutlinedButton(onClick = { send(share, member) },
                                        enabled = !busy && member.online, modifier = Modifier.fillMaxWidth()) {
                                        Column { Text(member.name, maxLines = 1)
                                            Text("${member.os} · ${if (member.online) "Online" else "Offline"}",
                                                style = MaterialTheme.typography.bodySmall) }
                                    }
                                }
                            }
                        }
                        if (message.isNotEmpty()) Text(message, color = Color.LightGray)
                        TextButton(onClick = { if (busy) stopSharing() else finish() },
                            modifier = Modifier.fillMaxWidth()) { Text(if (busy) "Stop sharing" else "Close") }
                    }
                }
            }
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        setIntent(intent)
        accept(intent)
        progress.value = ""
    }

    private fun accept(source: Intent?) {
        if (source == null) return
        val files = mutableListOf<Uri>()
        if (source.action == Intent.ACTION_SEND || source.action == Intent.ACTION_SEND_MULTIPLE) {
            @Suppress("DEPRECATION")
            if (source.action == Intent.ACTION_SEND_MULTIPLE)
                files.addAll(source.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM).orEmpty())
            else source.getParcelableExtra<Uri>(Intent.EXTRA_STREAM)?.let(files::add)
            source.clipData?.let { clip ->
                for (i in 0 until clip.itemCount) clip.getItemAt(i).uri?.let(files::add)
            }
        }
        payload.value = SharePayload(files.distinct(), source.getStringExtra(Intent.EXTRA_TEXT).orEmpty())
    }

    private fun fileName(uri: Uri): String {
        return try {
            contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use {
                if (it.moveToFirst()) it.getString(0) else null
            } ?: uri.lastPathSegment ?: "File"
        } catch (_: Exception) { uri.lastPathSegment ?: "File" }
    }

    private fun refreshGroup() {
        val s = service ?: return
        val state = PairingManager.state.value
        val selfId = s.discoveryManager.deviceId
        if (state.role == "admin") {
            val live = peers.value
            group.value = state.peers.filter { it.id != selfId }.map { member ->
                val online = live.firstOrNull { it.id == member.id }
                GroupRecipient(member.id, online?.name ?: member.name, online?.os ?: "Device", online != null)
            }
            return
        }
        val admin = state.peers.firstOrNull { it.id == state.adminId } ?: return
        lifecycleScope.launch(Dispatchers.IO) {
            try {
                val conn = URL("http://${admin.host}:${admin.port}/api/group/devices").openConnection() as HttpURLConnection
                conn.connectTimeout = 2500; conn.readTimeout = 2500
                PairingManager.sign(admin.id, "GET", "/api/group/devices").forEach { (k, v) -> conn.setRequestProperty(k, v) }
                if (conn.responseCode == 200) {
                    val data = JSONArray(conn.inputStream.bufferedReader().use { it.readText() })
                    val list = (0 until data.length()).map { data.getJSONObject(it) }.filter { it.optString("id") != selfId }
                        .map { GroupRecipient(it.getString("id"), it.optString("name", "Device"),
                            it.optString("os", "Device"), it.optBoolean("online", false) || it.optString("online") == "true") }
                    group.value = list
                }
                conn.disconnect()
            } catch (_: Exception) {
                group.value = listOf(GroupRecipient(admin.id, admin.name, "Admin", peers.value.any { it.id == admin.id }))
            }
        }
    }

    private fun send(share: SharePayload, selected: GroupRecipient?) {
        val engine = service?.syncEngine ?: run { progress.value = "ClipShare is connecting. Try again."; return }
        if (share.files.isEmpty() && share.text.isBlank()) { progress.value = "Nothing to share"; return }
        if (sending.value) return
        val s = service ?: return
        val state = PairingManager.state.value
        val trusted = PairingManager.trustedPeers(peers.value.distinctBy { it.id })
        val targets = if (state.role == "member") trusted.filter { it.id == state.adminId }
            else if (selected == null) trusted else trusted.filter { it.id == selected.id }
        if (targets.isEmpty()) { progress.value = "Selected device is offline"; return }
        val targetId = if (state.role == "member" && selected != null && selected.id != state.adminId) selected.id else ""
        val total = targets.size * if (share.files.isEmpty()) 1 else share.files.size
        val remaining = AtomicInteger(total)
        val successes = AtomicInteger(0)
        val generation = ++shareGeneration
        sending.value = true
        progress.value = "Sending ${if (share.files.isEmpty()) "message" else "$total file(s)"}…"
        fun complete(ok: Boolean) {
            if (generation != shareGeneration) return
            if (ok) successes.incrementAndGet()
            if (remaining.decrementAndGet() == 0) runOnUiThread {
                sending.value = false
                progress.value = "Sent ${successes.get()} of $total ${if (share.files.isEmpty()) "messages" else "files"}"
                transfers.clear()
            }
        }
        for (target in targets) {
            if (share.files.isEmpty()) {
                val manager = s.discoveryManager
                transfers.add(engine.sendTextToPeer(share.text, target, manager.deviceId, manager.deviceName, targetId) { complete(it) })
            } else share.files.forEach { uri ->
                s.markManuallySharedImage(uri)
                transfers.add(engine.sendFileToPeer(uri, target, groupTargetId = targetId) { ok, _ -> complete(ok) })
            }
        }
    }

    private fun stopSharing() {
        shareGeneration++
        transfers.forEach { it.cancel() }
        transfers.clear()
        sending.value = false
        progress.value = "Sharing stopped"
    }

    override fun onDestroy() {
        if (bound) unbindService(connection)
        super.onDestroy()
    }
}
