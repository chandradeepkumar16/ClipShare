package com.clipshare.app

import android.app.Activity
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent

/** Obtains clipboard focus for a notification tap without displaying the main app. */
class ClipboardDispatchActivity : Activity() {
    private var handled = false

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        android.util.Log.i("ClipboardDispatch", "Notification action started")
    }

    override fun onWindowFocusChanged(hasFocus: Boolean) {
        super.onWindowFocusChanged(hasFocus)
        if (!hasFocus || handled) return
        handled = true
        try {
            val manager = getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
            val item = manager.primaryClip?.let { if (it.itemCount > 0) it.getItemAt(0) else null }
            val text = item?.text?.toString().orEmpty()
            val service = ClipSyncService.instance
            android.util.Log.i("ClipboardDispatch", "Window focused; text=${text.isNotBlank()}, uri=${item?.uri != null}, service=${service != null}")
            when {
                text.isNotBlank() && service != null -> service.sendClipboardTextToTrustedDevices(text)
                text.isNotBlank() -> startForegroundService(Intent(this, ClipSyncService::class.java).apply {
                    action = ClipSyncService.ACTION_SYNC_CLIP
                    putExtra(ClipSyncService.EXTRA_SYNC_TEXT, text)
                })
                item?.uri != null && service != null -> service.triggerClipboardBroadcast(showToast = true)
                else -> ClipSyncService.publishNotchEvent(this, "Clipboard is empty", "Copy text or an image, then try again", badge = "INFO")
            }
        } catch (error: Exception) {
            android.util.Log.w("ClipboardDispatch", "Could not read clipboard", error)
            ClipSyncService.publishNotchEvent(this, "Clipboard not sent", "Clipboard access unavailable", badge = "ERR")
        } finally {
            finishAndRemoveTask()
            overridePendingTransition(0, 0)
        }
    }
}
