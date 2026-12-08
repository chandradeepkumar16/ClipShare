package com.clipshare.app

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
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
            Toast.makeText(this, "Open ClipShare to connect before syncing", Toast.LENGTH_SHORT).show()
            startActivity(Intent(this, MainActivity::class.java))
            return
        }

        val peers = PairingManager.trustedPeers(
            (service.discoveryManager.peersList.value ?: emptyList()).distinctBy { it.id }
        )
        if (peers.isEmpty()) {
            Toast.makeText(this, "No trusted device is connected", Toast.LENGTH_SHORT).show()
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
                    , onComplete = {})
                }
                Toast.makeText(this, "Synced to ${peers.size} device(s)!", Toast.LENGTH_SHORT).show()
            } else if (uri != null) {
                peers.forEach { peer ->
                    service.syncEngine.sendFileToPeer(uri, peer, onComplete = { _, _ -> })
                }
                Toast.makeText(this, "Sent image to ${peers.size} device(s)!", Toast.LENGTH_SHORT).show()
            }
        } else {
            Toast.makeText(this, "Clipboard is empty", Toast.LENGTH_SHORT).show()
        }
    }
}
