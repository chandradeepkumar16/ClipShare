package com.clipshare.app

import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import android.service.quicksettings.TileService
import android.widget.Toast
import androidx.annotation.RequiresApi

@RequiresApi(Build.VERSION_CODES.N)
class ClipTileService : TileService() {

    override fun onClick() {
        super.onClick()
        val clipboardManager = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboardManager.primaryClip

        if (clip != null && clip.itemCount > 0) {
            val item = clip.getItemAt(0)
            val text = item.text?.toString() ?: ""
            val uri = item.uri

            val service = ClipSyncService.instance
            if (service == null) {
                Toast.makeText(this, "ClipShare is starting...", Toast.LENGTH_SHORT).show()
                return
            }

            val peers = (service.discoveryManager.peersList.value ?: emptyList())
                .distinctBy { it.id }
                .filter { it.id != service.discoveryManager.deviceId }
            if (peers.isEmpty()) {
                Toast.makeText(this, "No devices on Wi-Fi found", Toast.LENGTH_SHORT).show()
                return
            }

            if (text.isNotBlank()) {
                peers.forEach { peer ->
                    service.syncEngine.sendTextToPeer(text, peer, service.discoveryManager.deviceId, service.discoveryManager.deviceName) {}
                }
                Toast.makeText(this, "Synced clipboard to ${peers.size} device(s)!", Toast.LENGTH_SHORT).show()
            } else if (uri != null) {
                peers.forEach { peer ->
                    service.syncEngine.sendFileToPeer(uri, peer) { _, _ -> }
                }
                Toast.makeText(this, "Sent copied image to ${peers.size} device(s)!", Toast.LENGTH_SHORT).show()
            }
        } else {
            Toast.makeText(this, "Clipboard is empty", Toast.LENGTH_SHORT).show()
        }
    }
}
