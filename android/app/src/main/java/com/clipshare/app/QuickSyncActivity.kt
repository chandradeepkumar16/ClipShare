package com.clipshare.app

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import android.os.Bundle

class QuickSyncActivity : Activity() {
    companion object {
        const val EXTRA_DIRECT_SEND = "directSendClipboardToTrustedDevices"
    }

    private var handled = false

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && !handled) {
            handled = true
            if (intent.getBooleanExtra(EXTRA_DIRECT_SEND, false)) sendClipboardDirectly()
            else readAndSyncClipboard()
            finish()
        }
    }

    private fun sendClipboardDirectly() {
        val clipboardManager = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboardManager.primaryClip
        val item = clip?.takeIf { it.itemCount > 0 }?.getItemAt(0)
        val text = item?.text?.toString().orEmpty()
        val service = ClipSyncService.instance
        if (text.isNotBlank()) {
            if (service != null) {
                service.sendClipboardTextToTrustedDevices(text)
            } else {
                startForegroundService(Intent(this, ClipSyncService::class.java).apply {
                    action = ClipSyncService.ACTION_SYNC_CLIP
                    putExtra(ClipSyncService.EXTRA_SYNC_TEXT, text)
                })
            }
        } else if (item?.uri != null && service != null) {
            // Preserve the existing clipboard-image/file send behavior.
            service.triggerClipboardBroadcast(showToast = true)
        } else {
            ClipSyncService.publishNotchEvent(this, "Clipboard is empty", "Copy text or an image, then try again", badge = "INFO")
        }
    }

    private fun readAndSyncClipboard() {
        val clipboardManager = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
        val clip = clipboardManager.primaryClip
        if (clip != null && clip.itemCount > 0) {
            val item = clip.getItemAt(0)
            startActivity(Intent(this, ShareReceiveActivity::class.java).apply {
                action = Intent.ACTION_SEND
                if (item.uri != null) { type = "*/*"; putExtra(Intent.EXTRA_STREAM, item.uri); addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION) }
                else { type = "text/plain"; putExtra(Intent.EXTRA_TEXT, item.text?.toString().orEmpty()) }
            })
        } else startActivity(Intent(this, MainActivity::class.java))

    }
}
