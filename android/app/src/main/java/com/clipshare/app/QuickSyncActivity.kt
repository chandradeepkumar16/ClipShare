package com.clipshare.app

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent

class QuickSyncActivity : Activity() {
    private var handled = false

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (hasFocus && !handled) {
            handled = true
            readAndSyncClipboard()
            finish()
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
