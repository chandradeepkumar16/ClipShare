package com.clipshare.app

import android.app.Activity
import android.content.Intent
import android.media.projection.MediaProjectionManager
import android.os.Build
import android.os.Bundle
import androidx.activity.ComponentActivity
import androidx.activity.compose.setContent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.layout.*
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.*
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/** Android's consent dialog lets the user choose the entire display or one app. */
class PhoneShareActivity : ComponentActivity() {
    private val requestCode = 1407
    private var peerId = ""
    private var targetId = ""
    override fun onCreate(savedInstanceState: Bundle?) {
        ConnectedHome.load(this)
        super.onCreate(savedInstanceState)
        peerId = intent.getStringExtra("peerId").orEmpty()
        targetId = intent.getStringExtra("targetId").orEmpty()
        if (!PairingManager.isTrusted(peerId)) { finish(); return }
        val peerName = intent.getStringExtra("peerName") ?: "trusted PC"
        setContent {
            NearBindTheme {
            val active by PhoneShareService.active.collectAsState()
            Column(
                modifier = Modifier.fillMaxSize().background(ConnectedHome.Canvas)
                    .systemBarsPadding().padding(20.dp),
                verticalArrangement = Arrangement.spacedBy(18.dp)
            ) {
                Text("Screen mirroring", color = ConnectedHome.Ink, fontSize = 24.sp, fontWeight = FontWeight.Bold)
                Column(
                    modifier = Modifier.fillMaxWidth().background(ConnectedHome.Surface, RoundedCornerShape(22.dp))
                        .border(1.dp, ConnectedHome.Border, RoundedCornerShape(22.dp)).padding(20.dp),
                    verticalArrangement = Arrangement.spacedBy(16.dp)
                ) {
                    Row(verticalAlignment = Alignment.CenterVertically) {
                        Box(Modifier.size(10.dp).background(if (active) Color(0xFF30D158) else ConnectedHome.Muted, CircleShape))
                        Spacer(Modifier.width(10.dp))
                        Text(if (active) "Sharing now" else "Ready to share", color = ConnectedHome.Ink,
                            fontSize = 17.sp, fontWeight = FontWeight.SemiBold)
                    }
                    Text("To $peerName", color = ConnectedHome.Blue, fontSize = 14.sp)
                    Text(
                        if (active) "Your screen is visible on the PC. Open the app you want to show. Stop here or from the notification."
                        else "Choose your entire screen or a single app in Android's permission prompt. Sharing begins only after you approve it.",
                        color = ConnectedHome.Muted, fontSize = 14.sp, lineHeight = 21.sp
                    )
                    Button(
                        onClick = { if (active) stopSharing() else requestSharing() },
                        modifier = Modifier.fillMaxWidth(),
                        colors = ButtonDefaults.buttonColors(containerColor = if (active) Color(0xFF526079) else ConnectedHome.Blue),
                        shape = RoundedCornerShape(14.dp)
                    ) { Text(if (active) "Stop sharing" else "Choose screen or app", fontSize = 15.sp) }
                    if (active) TextButton(onClick = { moveTaskToBack(true) }, modifier = Modifier.fillMaxWidth()) {
                        Text("Return to apps", color = ConnectedHome.Blue)
                    }
                }
                Text("Only the selected trusted device can receive this stream.",
                    color = ConnectedHome.Muted, fontSize = 12.sp, textAlign = TextAlign.Center,
                    modifier = Modifier.fillMaxWidth())
            }
        }
        }
    }

    private fun requestSharing() {
        val manager = getSystemService(MEDIA_PROJECTION_SERVICE) as MediaProjectionManager
        startActivityForResult(manager.createScreenCaptureIntent(), requestCode)
    }

    private fun stopSharing() {
        startService(Intent(this, PhoneShareService::class.java).setAction(PhoneShareService.STOP))
    }

    @Deprecated("Used for the platform MediaProjection consent result")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        if (requestCode != this.requestCode || resultCode != Activity.RESULT_OK || data == null) return
        if (!PairingManager.isTrusted(peerId)) return
        val service = Intent(this, PhoneShareService::class.java).apply {
            action = PhoneShareService.START
            putExtra("peerId", peerId)
            putExtra("targetId", targetId)
            putExtra("peerHost", intent.getStringExtra("peerHost"))
            putExtra("peerPort", intent.getIntExtra("peerPort", 52520))
            putExtra("peerName", intent.getStringExtra("peerName"))
            putExtra("resultCode", resultCode)
            putExtra("projectionData", data)
        }
        if (Build.VERSION.SDK_INT >= 26) startForegroundService(service) else startService(service)
        val targetLabel = intent.getStringExtra("peerName")?.takeIf { it.isNotBlank() } ?: "trusted PC"
        ClipSyncService.publishNotchEvent(this, "Screen sharing · $targetLabel", "Your phone screen is live", 5000L, badge = "SHARE")
        moveTaskToBack(true)
    }
}
