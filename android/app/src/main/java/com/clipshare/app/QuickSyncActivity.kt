package com.clipshare.app

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.os.Bundle
import android.widget.Toast

class QuickSyncActivity : Activity() {

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus) {
            readAndSyncClipboard()
            finish()
        }
    }

    private fun readAndSyncClipboard() {
        val clipboardManager = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboardManager.primaryClip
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

        if (clip != null && clip.itemCount > 0) {
            val item = clip.getItemAt(0)
            val text = item.text?.toString() ?: ""
            val uri = item.uri

            if (text.isNotBlank()) {
                peers.forEach { peer ->
                    service.syncEngine.sendTextToPeer(
                        text,
                        peer,
                        service.discoveryManager.deviceId,
                        service.discoveryManager.deviceName
                    ) {}
                }
                Toast.makeText(this, "Synced to ${peers.size} device(s)!", Toast.LENGTH_SHORT).show()
            } else if (uri != null) {
                peers.forEach { peer ->
                    service.syncEngine.sendFileToPeer(uri, peer) { _, _ -> }
                }
                Toast.makeText(this, "Sent image to ${peers.size} device(s)!", Toast.LENGTH_SHORT).show()
            }
        } else {
            Toast.makeText(this, "Clipboard is empty", Toast.LENGTH_SHORT).show()
        }
    }
}
