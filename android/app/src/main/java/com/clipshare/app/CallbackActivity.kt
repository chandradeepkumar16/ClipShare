package com.clipshare.app

import android.Manifest
import android.content.Intent
import android.net.Uri
import android.os.Bundle
import android.provider.ContactsContract.CommonDataKinds.Phone
import android.telephony.PhoneNumberUtils
import android.telephony.TelephonyManager
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Call
import androidx.compose.material.icons.filled.Contacts
import androidx.compose.material.icons.filled.Info
import androidx.compose.material.icons.filled.VerifiedUser
import androidx.compose.material3.*
import androidx.compose.runtime.*
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.view.WindowCompat
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.Locale

/** Opening setup, choosing a contact or granting permission never places a call. */
class CallbackActivity : ComponentActivity() {
    private var number by mutableStateOf("")
    private var status by mutableStateOf("")
    private var name by mutableStateOf("")
    private var phoneAllowed by mutableStateOf(false)
    private var contactsAllowed by mutableStateOf(false)
    private var callbacksEnabled by mutableStateOf(false)
    private var callSubmitted by mutableStateOf(false)
    private var preview = false
    private var setup = false
    private var kind = "phone"
    private var enableAfterPermission = false
    private val backgroundColor = Color(0xFF07080D)
    private val panelColor = Color(0xFF101117)
    private val mutedColor = Color(0xFF92949E)
    private val blue = Color(0xFF0A84FF)

    private val permissions = registerForActivityResult(ActivityResultContracts.RequestMultiplePermissions()) {
        if (enableAfterPermission) CallbackManager.setEnabled(this, CallbackManager.allowed(this, Manifest.permission.CALL_PHONE))
        enableAfterPermission = false
        refreshPermissions()
        if (contactsAllowed) ClipShareNotificationListener.instance?.refreshAfterConsent()
        status = if (phoneAllowed) "Callback permissions updated." else "Phone permission is needed to place a phone call."
    }
    private val picker = registerForActivityResult(ActivityResultContracts.StartActivityForResult()) { result ->
        result.data?.data?.let { uri ->
            runCatching { contentResolver.query(uri, arrayOf(Phone.NUMBER, Phone.DISPLAY_NAME), null, null, null)?.use { cursor ->
                if (cursor.moveToFirst()) {
                    number = CallbackNumbers.normalize(cursor.getString(0).orEmpty())
                    name = cursor.getString(1).orEmpty()
                    callSubmitted = false
                }
            } }.onFailure { status = "That contact could not be opened. Please choose it again." }
        }
    }

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        WindowCompat.setDecorFitsSystemWindows(window, false)
        WindowCompat.getInsetsController(window, window.decorView).apply {
            isAppearanceLightStatusBars = false
            isAppearanceLightNavigationBars = false
        }
        number = savedInstanceState?.getString("number") ?: intent.getStringExtra("phone_number").orEmpty()
        name = savedInstanceState?.getString("name") ?: intent.getStringExtra("display_name").orEmpty()
        callSubmitted = savedInstanceState?.getBoolean("submitted") ?: false
        enableAfterPermission = savedInstanceState?.getBoolean("pending_enable") ?: false
        kind = intent.getStringExtra("call_kind") ?: "phone"
        preview = intent.getBooleanExtra("preview", false)
        setup = intent.getBooleanExtra("setup_only", false)
        refreshPermissions()
        setContent {
            MaterialTheme(colorScheme = darkColorScheme(
                primary = blue, onPrimary = Color.White, background = backgroundColor,
                surface = panelColor, onSurface = Color.White, onBackground = Color.White,
                onSurfaceVariant = mutedColor, outline = Color(0xFF2A2B32)
            )) { CallbackScreen() }
        }
    }
    override fun onResume() { super.onResume(); refreshPermissions() }
    override fun onSaveInstanceState(outState: Bundle) {
        outState.putString("number", number); outState.putString("name", name)
        outState.putBoolean("submitted", callSubmitted); outState.putBoolean("pending_enable", enableAfterPermission)
        super.onSaveInstanceState(outState)
    }
    private fun refreshPermissions() {
        phoneAllowed = CallbackManager.allowed(this, Manifest.permission.CALL_PHONE)
        contactsAllowed = CallbackManager.allowed(this, Manifest.permission.READ_CONTACTS)
        callbacksEnabled = CallbackManager.enabled(this)
    }
    private fun enableCallbacks() {
        enableAfterPermission = true
        permissions.launch(arrayOf(Manifest.permission.CALL_PHONE, Manifest.permission.READ_CONTACTS))
    }
    @Composable
    private fun Panel(content: @Composable ColumnScope.() -> Unit) {
        Card(Modifier.fillMaxWidth(), shape = RoundedCornerShape(24.dp),
            border = BorderStroke(1.dp, Color(0xFF27282F)),
            colors = CardDefaults.cardColors(containerColor = panelColor)) {
            Column(Modifier.padding(20.dp), verticalArrangement = Arrangement.spacedBy(14.dp), content = content)
        }
    }
    @Composable
    private fun CallbackScreen() {
        val choices by produceState(emptyList<String>(), name, contactsAllowed) {
            value = if (setup) emptyList() else withContext(Dispatchers.IO) { CallbackManager.candidates(this@CallbackActivity, name) }
        }
        LaunchedEffect(choices) { if (number.isBlank() && choices.size == 1) number = choices.single() }
        Surface(Modifier.fillMaxSize(), color = backgroundColor) {
            Column(Modifier.fillMaxSize().safeDrawingPadding().verticalScroll(rememberScrollState()).padding(horizontal = 18.dp, vertical = 12.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Column(Modifier.widthIn(max = 620.dp), verticalArrangement = Arrangement.spacedBy(18.dp)) {
                    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        IconButton(onClick = { finish() }) { Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = "Back") }
                        Column(Modifier.weight(1f).padding(start = 6.dp)) {
                            Text("Callbacks", fontSize = 24.sp, fontWeight = FontWeight.Bold)
                            Text("NearBind · your connected phone", fontSize = 12.sp, color = mutedColor)
                        }
                    }
                    if (preview) Panel {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            Icon(Icons.Default.Info, null, tint = blue)
                            Text("Preview only", fontWeight = FontWeight.SemiBold, color = blue)
                        }
                        Text("No call can be placed from this preview.", color = mutedColor, fontSize = 14.sp)
                    }
                    Panel {
                        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.Call, null, tint = blue, modifier = Modifier.padding(end = 14.dp))
                            Column(Modifier.weight(1f)) {
                                Text("Remote callbacks", fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                                Text(if (callbacksEnabled && phoneAllowed) "Ready for trusted devices" else "Set up once to call from your computer", color = mutedColor, fontSize = 13.sp)
                            }
                            Switch(checked = callbacksEnabled, onCheckedChange = { enabled ->
                                if (enabled) enableCallbacks() else { CallbackManager.setEnabled(this@CallbackActivity, false); refreshPermissions() }
                            })
                        }
                        Text("A callback you request on your paired computer uses this phone’s SIM. Android may ask you to choose a SIM.", color = mutedColor, fontSize = 14.sp)
                    }
                    Panel {
                        Text("Permissions", fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                        PermissionLine("Phone calls", "Required for SIM callbacks", phoneAllowed, false)
                        HorizontalDivider(color = Color(0xFF27282F))
                        PermissionLine("Contact matching", "Optional · match saved caller names", contactsAllowed, true)
                        Text("Contacts are matched locally. NearBind does not upload your address book.", color = mutedColor, fontSize = 13.sp)
                        if (!callbacksEnabled || !phoneAllowed) {
                            Button(onClick = { enableCallbacks() }, modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp), shape = RoundedCornerShape(16.dp)) {
                                Text("Enable callbacks", fontWeight = FontWeight.SemiBold)
                            }
                        } else if (!contactsAllowed) {
                            OutlinedButton(onClick = { permissions.launch(arrayOf(Manifest.permission.READ_CONTACTS)) }, modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp)) { Text("Allow contact matching") }
                        }
                    }
                    if (!setup) Panel {
                        Text("Caller", color = mutedColor, fontSize = 13.sp)
                        Text(name.ifBlank { "Choose who to call" }, fontWeight = FontWeight.SemiBold, fontSize = 21.sp)
                        if (number.isNotBlank()) Text(number, color = blue, fontSize = 17.sp)
                        if (number.isBlank()) choices.forEach { candidate ->
                            OutlinedButton(onClick = { number = candidate; callSubmitted = false }, modifier = Modifier.fillMaxWidth()) { Text(candidate) }
                        }
                        OutlinedButton(onClick = { picker.launch(Intent(Intent.ACTION_PICK, Phone.CONTENT_URI).apply { type = Phone.CONTENT_TYPE }) }, modifier = Modifier.fillMaxWidth(), shape = RoundedCornerShape(16.dp)) { Text("Choose from Contacts") }
                        if (!preview && number.isNotBlank()) Button(onClick = { callSelected() }, enabled = !callSubmitted,
                            modifier = Modifier.fillMaxWidth().heightIn(min = 50.dp), shape = RoundedCornerShape(16.dp)) {
                            Text(if (callSubmitted) "Call requested" else if (kind == "whatsapp") "Open WhatsApp" else "Call this number")
                        }
                    }
                    Panel {
                        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
                            Icon(Icons.Default.VerifiedUser, null, tint = blue)
                            Text("You stay in control", fontWeight = FontWeight.SemiBold)
                        }
                        Text("Only trusted devices can request callbacks. Turn remote callbacks off here at any time. WhatsApp opens the caller’s chat; start the call inside WhatsApp.", color = mutedColor, fontSize = 13.sp)
                    }
                    if (status.isNotBlank()) Text(status, color = blue, fontSize = 14.sp, modifier = Modifier.padding(horizontal = 8.dp))
                    TextButton(onClick = { finish() }, modifier = Modifier.fillMaxWidth()) { Text("Done") }
                }
            }
        }
    }
    @Composable
    private fun PermissionLine(title: String, description: String, granted: Boolean, contacts: Boolean) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
            Icon(if (contacts) Icons.Default.Contacts else Icons.Default.Call, null, tint = mutedColor)
            Column(Modifier.weight(1f)) { Text(title, fontSize = 15.sp); Text(description, color = mutedColor, fontSize = 12.sp) }
            Text(if (granted) "Allowed" else if (contacts) "Optional" else "Required", color = if (granted) Color(0xFF30D158) else mutedColor, fontSize = 12.sp)
        }
    }
    private fun callSelected() {
        if (preview || callSubmitted) return
        if (kind == "phone") {
            val result = CallbackManager.placePhoneCall(this, number)
            status = result.json.optString("message")
            callSubmitted = result.http == 202
        } else {
            val tm = getSystemService(TelephonyManager::class.java)
            val iso = tm?.simCountryIso?.takeIf { it.isNotBlank() } ?: Locale.getDefault().country
            val international = if (number.startsWith("+")) number else PhoneNumberUtils.formatNumberToE164(number, iso.uppercase(Locale.ROOT))
            if (international.isNullOrBlank()) status = "This contact needs a country code for WhatsApp."
            else runCatching { startActivity(Intent(Intent.ACTION_VIEW, Uri.parse("https://wa.me/${international.filter { it.isDigit() }}"))) }.onFailure { status = "WhatsApp could not open this contact." }
        }
    }
}
