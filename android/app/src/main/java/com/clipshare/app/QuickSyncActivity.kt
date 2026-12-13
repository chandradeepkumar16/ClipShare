package com.clipshare.app

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Bundle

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
            ClipSyncService.publishNotchEvent(this, "ClipShare is starting", "Please try syncing again")
            startActivity(Intent(this, MainActivity::class.java))
            return
        }

        val peers = PairingManager.trustedPeers(
            (service.discoveryManager.peersList.value ?: emptyList()).distinctBy { it.id }
        )
        if (peers.isEmpty()) {
            ClipSyncService.publishNotchEvent(this, "No trusted device online", "Check Wi-Fi and rescan")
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
                val preview = text.trim().replace('\n', ' ').take(40)
                val targetCount = maxOf(peers.size, service.groupMembers.value.count { it.id != service.discoveryManager.deviceId && it.online })
                service.showNotchEvent(
                    "Clipboard sent",
                    if (preview.isNotBlank()) "$preview · $targetCount device(s)" else "Synced to $targetCount device(s)",
                    3500L,
                    badge = "SENT"
                )
            } else if (uri != null) {
                peers.forEach { peer ->
                    service.syncEngine.sendFileToPeer(uri, peer, onComplete = { _, _ -> })
                }
                val targetCount = maxOf(peers.size, service.groupMembers.value.count { it.id != service.discoveryManager.deviceId && it.online })
                service.showNotchEvent("Image sent", "Sent to $targetCount device(s)", 3500L, badge = "SENT")
            }
        } else {
            ClipSyncService.publishNotchEvent(this, "Clipboard is empty", "Copy text or an image first")
        }
    }
}
