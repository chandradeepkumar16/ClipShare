package com.clipshare.desktop

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.desktop.ui.tooling.preview.Preview
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Send
import androidx.compose.material.icons.filled.Computer
import androidx.compose.material.icons.filled.ContentPaste
import androidx.compose.material.icons.filled.Devices
import androidx.compose.material.icons.filled.PhoneAndroid
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Settings
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Window
import androidx.compose.ui.window.application
import androidx.compose.ui.window.rememberWindowState
import io.ktor.client.HttpClient
import io.ktor.client.call.body
import io.ktor.client.engine.cio.CIO
import io.ktor.client.plugins.contentnegotiation.ContentNegotiation
import io.ktor.client.request.get
import io.ktor.client.request.post
import io.ktor.client.request.setBody
import io.ktor.http.ContentType
import io.ktor.http.contentType
import io.ktor.serialization.kotlinx.json.json
import io.ktor.server.application.call
import io.ktor.server.application.install
import io.ktor.server.engine.embeddedServer
import io.ktor.server.netty.Netty
import io.ktor.server.request.receive
import io.ktor.server.response.respond
import io.ktor.server.routing.get
import io.ktor.server.routing.post
import io.ktor.server.routing.routing
import kotlinx.coroutines.*
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import java.awt.Toolkit
import java.awt.datatransfer.DataFlavor
import java.awt.datatransfer.StringSelection
import java.io.File
import java.net.Inet4Address
import java.net.InetAddress
import java.net.NetworkInterface
import java.util.UUID

@Serializable
data class DevicePeer(
    val id: String,
    val name: String,
    val os: String,
    val host: String,
    val port: Int
)

@Serializable
data class ClipboardPayload(
    val text: String,
    val senderId: String,
    val senderName: String,
    val timestamp: Long = System.currentTimeMillis()
)

@Serializable
data class ClipboardResponse(
    val status: String,
    val bytes: Int = 0
)

class DesktopEngine {
    val port = 52520
    val platform = when {
        System.getProperty("os.name", "").startsWith("Windows", ignoreCase = true) -> "windows"
        System.getProperty("os.name", "").startsWith("Mac", ignoreCase = true) -> "macos"
        System.getProperty("os.name", "").startsWith("Linux", ignoreCase = true) -> "linux"
        else -> "unknown"
    }
    val deviceName = (InetAddress.getLocalHost().hostName ?: "Desktop") + " (Desktop)"
    val deviceId: String

    init {
        val file = File(System.getProperty("user.home"), ".clipshare_id")
        deviceId = if (file.exists()) file.readText().trim() else {
            val id = UUID.randomUUID().toString()
            file.writeText(id)
            id
        }
    }

    private val httpClient = HttpClient(CIO) {
        install(ContentNegotiation) {
            json(Json { ignoreUnknownKeys = true })
        }
    }

    val peers = mutableStateMapOf<String, DevicePeer>()
    var lastClip = ""
    private var serverEngine: io.ktor.server.engine.ApplicationEngine? = null

    fun startServer(onClipReceived: (String, String) -> Unit) {
        serverEngine = embeddedServer(Netty, port = port, host = "0.0.0.0") {
            install(io.ktor.server.plugins.contentnegotiation.ContentNegotiation) {
                json(Json { ignoreUnknownKeys = true })
            }
            routing {
                get("/api/ping") {
                    call.respond(mapOf(
                        "status" to "ok",
                        "id" to deviceId,
                        "name" to deviceName,
                        "os" to platform,
                        "port" to port
                    ))
                }
                post("/api/clipboard") {
                    val payload = call.receive<ClipboardPayload>()
                    writeClipboard(payload.text)
                    onClipReceived(payload.senderName, payload.text)
                    call.respond(ClipboardResponse("received", payload.text.length))
                }
            }
        }.also { it.start(wait = false) }

        startSubnetSweep()
    }

    fun stopServer() {
        try { serverEngine?.stop(200, 500) } catch (_: Exception) {}
        try { httpClient.close() } catch (_: Exception) {}
    }

    fun readClipboard(): String {
        return try {
            val clip = Toolkit.getDefaultToolkit().systemClipboard
            if (clip.isDataFlavorAvailable(DataFlavor.stringFlavor)) {
                clip.getData(DataFlavor.stringFlavor) as String
            } else ""
        } catch (e: Exception) { "" }
    }

    fun writeClipboard(text: String) {
        try {
            lastClip = text
            val clip = Toolkit.getDefaultToolkit().systemClipboard
            clip.setContents(StringSelection(text), null)
        } catch (e: Exception) {}
    }

    fun startSubnetSweep() {
        CoroutineScope(Dispatchers.IO).launch {
            while (isActive) {
                val prefix = getSubnetPrefix() ?: "192.168.1"
                for (i in 1..254) {
                    val ip = "$prefix.$i"
                    probe(ip)
                }
                delay(6000)
            }
        }
    }

    private fun getSubnetPrefix(): String? {
        try {
            val interfaces = NetworkInterface.getNetworkInterfaces()
            while (interfaces.hasMoreElements()) {
                val intf = interfaces.nextElement()
                if (intf.isLoopback || !intf.isUp) continue
                for (addr in intf.inetAddresses) {
                    if (!addr.isLoopbackAddress && addr is Inet4Address) {
                        val host = addr.hostAddress ?: continue
                        if (!host.startsWith("127.")) {
                            val parts = host.split(".")
                            if (parts.size == 4) return "${parts[0]}.${parts[1]}.${parts[2]}"
                        }
                    }
                }
            }
        } catch (e: Exception) {}
        return null
    }

    private suspend fun probe(ip: String) {
        try {
            val response: Map<String, String> = httpClient.get("http://$ip:$port/api/ping").body()
            val id = response["id"] ?: ip
            if (id != deviceId) {
                val peer = DevicePeer(
                    id = id,
                    name = response["name"] ?: "Device ($ip)",
                    os = response["os"] ?: "unknown",
                    host = ip,
                    port = port
                )
                withContext(Dispatchers.Main) {
                    peers[ip] = peer
                }
            }
        } catch (e: Exception) {
            withContext(Dispatchers.Main) {
                if (peers.containsKey(ip)) peers.remove(ip)
            }
        }
    }

    fun sendToPeer(peer: DevicePeer, text: String, onDone: (Boolean) -> Unit) {
        CoroutineScope(Dispatchers.IO).launch {
            try {
                val res: ClipboardResponse = httpClient.post("http://${peer.host}:${peer.port}/api/clipboard") {
                    contentType(ContentType.Application.Json)
                    setBody(ClipboardPayload(text, deviceId, deviceName))
                }.body()
                onDone(res.status == "received")
            } catch (e: Exception) {
                onDone(false)
            }
        }
    }
}

fun main() = application {
    val engine = remember { DesktopEngine() }
    var textInput by remember { mutableStateOf("") }
    var statusText by remember { mutableStateOf("ClipShare Desktop Ready") }
    var showSettingsDialog by remember { mutableStateOf(false) }
    var showUninstallConfirm by remember { mutableStateOf(false) }
    var alsoRemoveDownloads by remember { mutableStateOf(false) }

    LaunchedEffect(Unit) {
        engine.startServer { sender, text ->
            statusText = "Received clipboard from $sender!"
        }
    }

    Window(
        onCloseRequest = ::exitApplication,
        title = "ClipShare - Desktop",
        state = rememberWindowState(width = 780.dp, height = 640.dp)
    ) {
        MaterialTheme(
            colorScheme = darkColorScheme(
                primary = Color(0xFF6366F1),
                background = Color(0xFF0F172A),
                surface = Color(0xFF1E293B),
                surfaceVariant = Color(0xFF334155),
                onSurface = Color(0xFFF8FAFC)
            )
        ) {
            Surface(modifier = Modifier.fillMaxSize(), color = MaterialTheme.colorScheme.background) {
                Column(modifier = Modifier.fillMaxSize().padding(24.dp)) {
                    // Header
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Box(modifier = Modifier.size(10.dp).clip(CircleShape).background(Color(0xFF22C55E)))
                            Spacer(modifier = Modifier.width(10.dp))
                            Text("ClipShare Desktop", fontWeight = FontWeight.Bold, fontSize = 20.sp, color = Color.White)
                        }
                        Row(verticalAlignment = Alignment.CenterVertically) {
                            Text("${engine.deviceName} • Port ${engine.port}", fontSize = 12.sp, color = Color(0xFF94A3B8))
                            Spacer(modifier = Modifier.width(8.dp))
                            IconButton(onClick = { showSettingsDialog = true }) {
                                Icon(Icons.Default.Settings, contentDescription = "Settings", tint = Color(0xFF94A3B8))
                            }
                        }
                    }

                    Spacer(modifier = Modifier.height(20.dp))

                    // Text Input Box
                    Box(
                        modifier = Modifier.fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(Color(0xFF1E293B))
                            .border(1.dp, Color(0xFF334155), RoundedCornerShape(14.dp))
                            .padding(16.dp)
                    ) {
                        Column {
                            OutlinedTextField(
                                value = textInput,
                                onValueChange = { textInput = it },
                                placeholder = { Text("Type or paste text to send to devices...", color = Color(0xFF64748B)) },
                                colors = OutlinedTextFieldDefaults.colors(
                                    focusedBorderColor = Color.Transparent,
                                    unfocusedBorderColor = Color.Transparent
                                ),
                                modifier = Modifier.fillMaxWidth().height(120.dp)
                            )

                            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                                FilledTonalButton(
                                    onClick = {
                                        val clip = engine.readClipboard()
                                        if (clip.isNotEmpty()) textInput = clip
                                    },
                                    shape = RoundedCornerShape(8.dp)
                                ) {
                                    Icon(Icons.Default.ContentPaste, contentDescription = null, modifier = Modifier.size(16.dp))
                                    Spacer(modifier = Modifier.width(6.dp))
                                    Text("Paste from PC")
                                }
                                Spacer(modifier = Modifier.width(8.dp))
                                Button(
                                    onClick = {
                                        for (peer in engine.peers.values) {
                                            engine.sendToPeer(peer, textInput) {}
                                        }
                                        statusText = "Sent to all ${engine.peers.size} devices!"
                                    },
                                    enabled = textInput.isNotBlank() && engine.peers.isNotEmpty(),
                                    shape = RoundedCornerShape(8.dp),
                                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF6366F1))
                                ) {
                                    Icon(Icons.AutoMirrored.Filled.Send, contentDescription = null, modifier = Modifier.size(16.dp))
                                    Spacer(modifier = Modifier.width(6.dp))
                                    Text("Send to All")
                                }
                            }
                        }
                    }

                    Spacer(modifier = Modifier.height(12.dp))
                    Text(statusText, fontSize = 13.sp, color = Color(0xFF22C55E), fontWeight = FontWeight.Medium)
                    Spacer(modifier = Modifier.height(16.dp))

                    // Devices list
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically
                    ) {
                        Text("Connected Devices on Same Wi-Fi (${engine.peers.size})", fontWeight = FontWeight.Bold, fontSize = 16.sp, color = Color.White)
                        IconButton(onClick = { engine.startSubnetSweep() }) {
                            Icon(Icons.Default.Refresh, contentDescription = "Scan", tint = Color(0xFF94A3B8))
                        }
                    }

                    Spacer(modifier = Modifier.height(8.dp))

                    if (engine.peers.isEmpty()) {
                        Box(modifier = Modifier.fillMaxWidth().weight(1f), contentAlignment = Alignment.Center) {
                            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                Icon(Icons.Default.Devices, contentDescription = null, modifier = Modifier.size(44.dp), tint = Color(0xFF475569))
                                Spacer(modifier = Modifier.height(10.dp))
                                Text("Scanning local Wi-Fi for your phones & devices...", color = Color(0xFF94A3B8), fontSize = 14.sp)
                            }
                        }
                    } else {
                        LazyColumn(modifier = Modifier.fillMaxWidth().weight(1f), verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            items(engine.peers.values.toList()) { peer ->
                                Box(
                                    modifier = Modifier.fillMaxWidth()
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(Color(0xFF1E293B))
                                        .border(1.dp, Color(0xFF334155), RoundedCornerShape(12.dp))
                                        .padding(14.dp)
                                ) {
                                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                                        Box(
                                            modifier = Modifier.size(40.dp).clip(RoundedCornerShape(8.dp)).background(Color(0xFF312E81)),
                                            contentAlignment = Alignment.Center
                                        ) {
                                            Icon(
                                                imageVector = if (peer.os.contains("android", true)) Icons.Default.PhoneAndroid else Icons.Default.Computer,
                                                contentDescription = null,
                                                tint = Color(0xFFA5B4FC),
                                                modifier = Modifier.size(22.dp)
                                            )
                                        }

                                        Spacer(modifier = Modifier.width(14.dp))

                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(peer.name, fontWeight = FontWeight.Bold, fontSize = 15.sp, color = Color.White)
                                            Text("${peer.os.uppercase()} • ${peer.host}:${peer.port}", fontSize = 12.sp, color = Color(0xFF94A3B8))
                                        }

                                        Button(
                                            onClick = {
                                                engine.sendToPeer(peer, textInput) { ok ->
                                                    statusText = if (ok) "Sent to ${peer.name}!" else "Failed sending"
                                                }
                                            },
                                            enabled = textInput.isNotBlank(),
                                            shape = RoundedCornerShape(8.dp),
                                            colors = ButtonDefaults.buttonColors(containerColor = Color(0xFF4F46E5))
                                        ) {
                                            Text("Send")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    if (showSettingsDialog) {
        AlertDialog(
            onDismissRequest = { showSettingsDialog = false },
            title = { Text("Settings › General") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("Device: ${engine.deviceName}")
                    Text("Device ID: ${engine.deviceId}", fontSize = 12.sp, color = Color(0xFF94A3B8))
                    Text("Server Port: ${engine.port}")
                    Spacer(modifier = Modifier.height(8.dp))
                    HorizontalDivider()
                    Spacer(modifier = Modifier.height(6.dp))
                    Text("Uninstall ClipShare", fontWeight = FontWeight.Bold, color = Color(0xFFEF4444))
                    Text(
                        "Stops background services, startup entries, installed files, and ClipShare configuration.",
                        fontSize = 12.sp,
                        color = Color(0xFF94A3B8)
                    )
                    Button(
                        onClick = {
                            alsoRemoveDownloads = false
                            showSettingsDialog = false
                            showUninstallConfirm = true
                        },
                        colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFDC2626))
                    ) {
                        Text("Uninstall ClipShare...")
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showSettingsDialog = false }) { Text("Close") }
            }
        )
    }

    if (showUninstallConfirm) {
        AlertDialog(
            onDismissRequest = { showUninstallConfirm = false },
            title = { Text("Confirm Uninstall ClipShare") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text("ClipShare will close and launch the platform uninstaller to remove installed files, background services, startup entries, and preferences.")
                    Row(verticalAlignment = Alignment.CenterVertically, modifier = Modifier.clickable { alsoRemoveDownloads = !alsoRemoveDownloads }) {
                        Checkbox(checked = alsoRemoveDownloads, onCheckedChange = { alsoRemoveDownloads = it })
                        Text("Also remove Downloads/ClipShare (personal files stay safe)", fontSize = 12.sp)
                    }
                }
            },
            confirmButton = {
                Button(
                    onClick = {
                        showUninstallConfirm = false
                        val res = ClipShareDesktopUninstaller.launchPlatformUninstaller(alsoRemoveDownloads) {
                            engine.stopServer()
                            exitApplication()
                        }
                        if (res.isFailure) {
                            statusText = "Failed to launch uninstaller: ${res.exceptionOrNull()?.message}"
                        }
                    },
                    colors = ButtonDefaults.buttonColors(containerColor = Color(0xFFDC2626))
                ) {
                    Text("Quit & Uninstall")
                }
            },
            dismissButton = {
                TextButton(onClick = { showUninstallConfirm = false }) { Text("Cancel") }
            }
        )
    }
}
