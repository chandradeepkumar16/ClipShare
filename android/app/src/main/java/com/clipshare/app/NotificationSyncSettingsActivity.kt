package com.clipshare.app

import android.content.Intent
import android.os.Bundle
import android.provider.Settings
import android.util.Log
import androidx.activity.ComponentActivity
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material3.Button
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.TextButton
import androidx.compose.material3.Checkbox
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Switch
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.runtime.getValue
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalLifecycleOwner
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.lifecycleScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import org.json.JSONArray
import java.net.URL
import java.net.HttpURLConnection

private data class ExcludableApp(val packageName: String, val name: String)
private data class NotificationRecipient(val id: String, val name: String, val detail: String)

class NotificationSyncSettingsActivity : ComponentActivity() {
    @OptIn(ExperimentalMaterial3Api::class)
    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        val prefs = NotificationSyncPreferences
        setContent {
            MaterialTheme {
                androidx.compose.material3.MaterialTheme(colorScheme = androidx.compose.material3.lightColorScheme(
                    primary = Color(0xFF1558B0), onPrimary = Color.White,
                    background = Color(0xFFF7F8FC), onBackground = Color(0xFF171B24),
                    surface = Color.White, onSurface = Color(0xFF171B24),
                    surfaceVariant = Color(0xFFE8ECF4), onSurfaceVariant = Color(0xFF424A58),
                    outline = Color(0xFF737D8C)
                )) {
                var enabled by remember { mutableStateOf(prefs.enabled(this)) }
                var showNotificationDisclosure by remember { mutableStateOf(false) }
                var pendingEnableAfterAccess by remember { mutableStateOf(false) }
                var apps by remember { mutableStateOf<List<ExcludableApp>>(emptyList()) }
                var appsLoaded by remember { mutableStateOf(false) }
                var hideContent by remember { mutableStateOf(prefs.hideContent(this)) }
                var accessGranted by remember { mutableStateOf(prefs.listenerAllowed(this)) }
                var backgroundAnswerAllowed by remember { mutableStateOf(Settings.canDrawOverlays(this)) }
                var callControlAllowed by remember {
                    mutableStateOf(
                        checkSelfPermission(android.Manifest.permission.ANSWER_PHONE_CALLS) == android.content.pm.PackageManager.PERMISSION_GRANTED &&
                            checkSelfPermission(android.Manifest.permission.READ_PHONE_STATE) == android.content.pm.PackageManager.PERMISSION_GRANTED
                    )
                }
                val callPermissionLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) { results ->
                    val answerOk = checkSelfPermission(android.Manifest.permission.ANSWER_PHONE_CALLS) == android.content.pm.PackageManager.PERMISSION_GRANTED
                    val phoneStateOk = checkSelfPermission(android.Manifest.permission.READ_PHONE_STATE) == android.content.pm.PackageManager.PERMISSION_GRANTED
                    callControlAllowed = answerOk && phoneStateOk
                    if (phoneStateOk) SimCallMonitor.start(this@NotificationSyncSettingsActivity)
                    Log.d("ClipShare_Notification", "Call permission request result=$results")
                }
                var excluded by remember { mutableStateOf(prefs.excluded(this)) }
                var appSearch by remember { mutableStateOf("") }
                var trusted by remember { mutableStateOf(PairingManager.state.value.peers.map { NotificationRecipient(it.id, it.name, it.host) }) }
                val allIds = trusted.map { it.id }.toSet()
                var selectedTargets by remember {
                    mutableStateOf(prefs.targets(this).ifEmpty { allIds })
                }
                val lifecycleOwner = LocalLifecycleOwner.current
                DisposableEffect(lifecycleOwner) {
                    val observer = LifecycleEventObserver { _, event ->
                        if (event == Lifecycle.Event.ON_RESUME) {
                            accessGranted = prefs.listenerAllowed(this@NotificationSyncSettingsActivity)
                            backgroundAnswerAllowed = Settings.canDrawOverlays(this@NotificationSyncSettingsActivity)
                            callControlAllowed = checkSelfPermission(android.Manifest.permission.ANSWER_PHONE_CALLS) == android.content.pm.PackageManager.PERMISSION_GRANTED &&
                                checkSelfPermission(android.Manifest.permission.READ_PHONE_STATE) == android.content.pm.PackageManager.PERMISSION_GRANTED
                            if (accessGranted && pendingEnableAfterAccess) {
                                enabled = true
                                prefs.setEnabled(this@NotificationSyncSettingsActivity, true)
                                pendingEnableAfterAccess = false
                            }
                        }
                    }
                    lifecycleOwner.lifecycle.addObserver(observer)
                    onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
                }
                LaunchedEffect(Unit) {
                    apps = withContext(Dispatchers.IO) {
                        runCatching {
                            packageManager.getInstalledApplications(0).asSequence()
                                .filter { it.packageName != packageName }
                                .map { ExcludableApp(it.packageName, packageManager.getApplicationLabel(it).toString()) }
                                .sortedBy { it.name.lowercase() }.toList()
                        }.getOrDefault(emptyList())
                    }
                    appsLoaded = true
                }
                LaunchedEffect(Unit) {
                    val loaded = loadNotificationRecipients()
                    if (loaded.isNotEmpty()) {
                        val priorTargets = prefs.targets(this@NotificationSyncSettingsActivity)
                        trusted = loaded
                        selectedTargets = if (priorTargets.isEmpty()) loaded.map { it.id }.toSet() else priorTargets.intersect(loaded.map { it.id }.toSet())
                    }
                }
                if (showNotificationDisclosure) {
                    AlertDialog(
                        onDismissRequest = { showNotificationDisclosure = false },
                        title = { Text("Allow notification sharing?") },
                        text = { Text("NearBind uses Android notification access to read app names, notification text and supported call actions, including while the app is in the background. When you enable sync, it sends notification events over your local network to your selected trusted devices; your group admin may relay them.\n\nContent is hidden by default. Turning off Hide notification content shares titles and messages, which may contain sensitive information. You can exclude apps and stop sharing at any time using Sync notifications.\n\nNotification access is optional. Clipboard, file sharing, screen viewing and trackpad work without it. Tap Continue to review Android's notification-access setting or enable sharing if access is already granted.", modifier = Modifier.heightIn(max = 360.dp).verticalScroll(rememberScrollState())) },
                        confirmButton = { TextButton(onClick = {
                            showNotificationDisclosure = false
                            prefs.acceptDisclosure(this@NotificationSyncSettingsActivity)
                            if (accessGranted) {
                                enabled = true
                                prefs.setEnabled(this@NotificationSyncSettingsActivity, true)
                            } else {
                                pendingEnableAfterAccess = true
                                startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                            }
                        }) { Text("Continue") } },
                        dismissButton = { TextButton(onClick = { showNotificationDisclosure = false }) { Text("Not now") } }
                    )
                }
                Scaffold(topBar = {
                    TopAppBar(title = { Text("Notification sync") }, navigationIcon = {
                        androidx.compose.material3.TextButton(onClick = { finish() }) { Text("Done") }
                    })
                }) { inset ->
                    LazyColumn(
                        modifier = Modifier.fillMaxSize().padding(inset).padding(horizontal = 18.dp),
                        verticalArrangement = Arrangement.spacedBy(4.dp)
                    ) {
                        item {
                            Text("Share Android notifications with trusted devices in your NearBind group. Notification access lets NearBind read notification text, so choose recipients and exclusions carefully.",
                                color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 13.sp, modifier = Modifier.padding(vertical = 12.dp))
                        }
                        item {
                            PreferenceRow("Sync notifications", "Start or immediately stop sharing", enabled) { value ->
                                if (value && !prefs.disclosureAccepted(this@NotificationSyncSettingsActivity)) {
                                    showNotificationDisclosure = true
                                } else if (value && !accessGranted) {
                                    pendingEnableAfterAccess = true
                                    startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                                }
                                else { enabled = value; prefs.setEnabled(this@NotificationSyncSettingsActivity, value) }
                            }
                        }
                        item {
                            val status = when {
                                enabled && accessGranted -> "On · notifications are sharing with selected trusted devices"
                                accessGranted -> "Ready · turn on Sync notifications to start sharing"
                                pendingEnableAfterAccess -> "Waiting for Android notification access"
                                else -> "Setup needed · grant notification access to start"
                            }
                            Text(status, color = MaterialTheme.colorScheme.primary, fontSize = 13.sp,
                                modifier = Modifier.padding(vertical = 6.dp))
                        }
                        item {
                            Column(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                                Text(if (accessGranted) "Notification access is allowed" else "Notification access is required", color = MaterialTheme.colorScheme.onSurface)
                                Text("Android requires you to grant this permission in system settings.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                                Spacer(Modifier.height(7.dp))
                                Button(onClick = {
                                    if (!prefs.disclosureAccepted(this@NotificationSyncSettingsActivity)) showNotificationDisclosure = true
                                    else startActivity(Intent(Settings.ACTION_NOTIFICATION_LISTENER_SETTINGS))
                                }) {
                                    Text(if (accessGranted) "Review access" else "Grant notification access")
                                }
                                if (!accessGranted) Text("After granting access, return here to enable sync.", color = MaterialTheme.colorScheme.primary, fontSize = 12.sp)
                            }
                        }
                        item {
                            Column(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                                Text("Call controls & SIM calls", color = MaterialTheme.colorScheme.onSurface)
                                Text("Allow NearBind to detect incoming & outgoing SIM calls and answer, mute, or end them from your Mac/PC. WhatsApp calls use WhatsApp's notification actions.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                                Spacer(Modifier.height(7.dp))
                                Button(onClick = {
                                    callPermissionLauncher.launch(arrayOf(
                                        android.Manifest.permission.READ_PHONE_STATE,
                                        android.Manifest.permission.ANSWER_PHONE_CALLS
                                    ))
                                }, enabled = !callControlAllowed) {
                                    Text(if (callControlAllowed) "SIM & call control enabled" else "Allow SIM & call controls")
                                }
                            }
                        }
                        item {
                            Column(Modifier.fillMaxWidth().padding(vertical = 8.dp)) {
                                Text("Call back from your computer", color = MaterialTheme.colorScheme.onSurface)
                                Text("Set up Phone and optional Contacts permissions. Caller lookup stays on your phone; you can choose a contact instead of typing a number.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                                Button(onClick = { startActivity(Intent(this@NotificationSyncSettingsActivity, CallbackActivity::class.java).putExtra("setup_only", true)) }) { Text("Set up phone callbacks") }
                            }
                        }
                        item {
                            Text("Answer calls while using other apps", color = MaterialTheme.colorScheme.onSurface, fontSize = 15.sp)
                            Text("Android requires Display over other apps to let a trusted laptop open a calling app when you press Answer. NearBind briefly shows an answering status during the handoff. Calls are never answered automatically.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                            Button(onClick = {
                                startActivity(Intent(Settings.ACTION_MANAGE_OVERLAY_PERMISSION, android.net.Uri.parse("package:$packageName")))
                            }) { Text(if (backgroundAnswerAllowed) "Review remote answering access" else "Allow remote answering") }
                        }
                        item { PreferenceRow("Hide notification content", "Share app and event only; hide title and message", hideContent) { value ->
                            hideContent = value; prefs.setHideContent(this@NotificationSyncSettingsActivity, value)
                        } }
                        item {
                            Text("Send to trusted devices", color = MaterialTheme.colorScheme.onSurface, fontSize = 15.sp, modifier = Modifier.padding(top = 18.dp, bottom = 4.dp))
                            Text("Uncheck devices that should not receive phone notifications. Devices added later are included when all are selected.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                        }
                        if (trusted.isEmpty()) item { Text("Join or create a group to choose notification recipients.", color = MaterialTheme.colorScheme.onSurfaceVariant, modifier = Modifier.padding(vertical = 12.dp)) }
                        items(trusted, key = { it.id }) { peer ->
                            Row(Modifier.fillMaxWidth().padding(vertical = 4.dp), verticalAlignment = Alignment.CenterVertically) {
                                Checkbox(checked = peer.id in selectedTargets, onCheckedChange = { checked ->
                                    if (!checked && selectedTargets.size == 1 && peer.id in selectedTargets) return@Checkbox
                                    selectedTargets = if (checked) selectedTargets + peer.id else selectedTargets - peer.id
                                    // Empty on disk means all trusted peers, retaining future members by default.
                                    prefs.setTargets(this@NotificationSyncSettingsActivity, if (selectedTargets.containsAll(allIds)) emptySet() else selectedTargets)
                                })
                                Column {
                                    Text(peer.name, color = MaterialTheme.colorScheme.onSurface)
                                    Text(peer.detail, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
                                }
                            }
                        }
                        item {
                            Text("Excluded apps", color = MaterialTheme.colorScheme.onSurface, fontSize = 15.sp, modifier = Modifier.padding(top = 18.dp, bottom = 4.dp))
                            Text("This is the installed-app list. Checked apps are excluded from sync. Search WhatsApp to confirm it is included.", color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 12.sp)
                            OutlinedTextField(value = appSearch, onValueChange = { appSearch = it }, modifier = Modifier.fillMaxWidth().padding(top = 10.dp, bottom = 6.dp), singleLine = true,
                                label = { Text("Search installed apps") }, placeholder = { Text("WhatsApp or package name") })
                        }
                        val filteredApps = apps.filter { it.name.contains(appSearch, ignoreCase = true) || it.packageName.contains(appSearch, ignoreCase = true) }
                        if (!appsLoaded) item { Text("Loading installed apps…", color = MaterialTheme.colorScheme.onSurfaceVariant) }
                        items(filteredApps, key = { it.packageName }) { app ->
                            Row(Modifier.fillMaxWidth().padding(vertical = 2.dp), verticalAlignment = Alignment.CenterVertically) {
                                Checkbox(checked = app.packageName in excluded, onCheckedChange = { checked ->
                                    excluded = if (checked) excluded + app.packageName else excluded - app.packageName
                                    prefs.setExcluded(this@NotificationSyncSettingsActivity, excluded)
                                })
                                Column {
                                    Text(app.name, color = MaterialTheme.colorScheme.onSurface, fontSize = 13.sp)
                                    Text(app.packageName, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 10.sp)
                                }
                            }
                        }
                        item { Spacer(Modifier.height(22.dp)) }
                    }
                }
            }
            }
        }
    }

    override fun onResume() {
        super.onResume()
        // Settings page refresh is read on activity recreation; returning from Android Settings
        // also restarts the listener and causes ClipShare to drain its durable outbox.
        if (NotificationSyncPreferences.listenerAllowed(this)) lifecycleScope.launch { NotificationSyncOutbox.flush(this@NotificationSyncSettingsActivity) }
    }

    private suspend fun loadNotificationRecipients(): List<NotificationRecipient> = withContext(Dispatchers.IO) {
        val state = PairingManager.state.value
        if (state.role == "admin") return@withContext state.peers.map { NotificationRecipient(it.id, it.name, "Trusted device · ${it.host}") }
        val adminId = state.adminId ?: return@withContext emptyList()
        val admin = state.peers.firstOrNull { it.id == adminId } ?: return@withContext emptyList()
        val path = "/api/group/devices"
        val connection = URL("http://${admin.host}:${admin.port}$path").openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "GET"; connection.connectTimeout = 2200; connection.readTimeout = 3000
            PairingManager.sign(admin.id, "GET", path).forEach { (key, value) -> connection.setRequestProperty(key, value) }
            if (connection.responseCode !in 200..299) return@withContext emptyList()
            val localId = ClipSyncService.instance?.discoveryManager?.deviceId.orEmpty()
            val array = JSONArray(connection.inputStream.bufferedReader().use { it.readText() })
            (0 until array.length()).mapNotNull { array.optJSONObject(it) }.mapNotNull { item ->
                val id = item.optString("id")
                if (id.isBlank() || id == localId) null else NotificationRecipient(id,
                    item.optString("name", "Trusted device"), "${item.optString("os", "device")} · ${if (item.optBoolean("online")) "Online" else "Offline"}")
            }
        } catch (error: Exception) {
            Log.w("ClipShare_Notification", "Group recipient list unavailable: ${error.message}"); emptyList()
        } finally { connection.disconnect() }
    }
}

@Composable
private fun PreferenceRow(title: String, detail: String, checked: Boolean, onChecked: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().padding(vertical = 8.dp), verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(title, color = MaterialTheme.colorScheme.onSurface, fontSize = 14.sp)
            Text(detail, color = MaterialTheme.colorScheme.onSurfaceVariant, fontSize = 11.sp)
        }
        Switch(checked = checked, onCheckedChange = onChecked)
    }
}
