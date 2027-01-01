package com.clipshare.app

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.os.Bundle
import android.view.WindowManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext

class ScreenshotDialogActivity : Activity() {
    private val receiptScope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private var approvalDialog: AlertDialog? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
        window.addFlags(WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON)
        val receiptId = intent.getStringExtra("receiptId").orEmpty()
        receiptScope.launch {
            val receipt = withContext(Dispatchers.IO) {
                runCatching { ScreenshotReceipts.find(this@ScreenshotDialogActivity, receiptId) }.getOrNull()
            }
            if (receipt == null) { finish(); return@launch }
            showApproval(receipt)
        }
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(intent)
        if (intent.getStringExtra("receiptId") != getIntent().getStringExtra("receiptId")) {
            setIntent(intent)
            recreate()
        }
    }

    private fun showApproval(receipt: ScreenshotReceipts.Receipt) {
        window.attributes = window.attributes.apply { gravity = android.view.Gravity.BOTTOM }
        val trustStore = TrustStore(this)
        var alwaysAccept = false
        val layout = android.widget.LinearLayout(this).apply {
            orientation = android.widget.LinearLayout.VERTICAL
            setPadding(48, 24, 48, 0)
        }
        layout.addView(android.widget.TextView(this).apply {
            text = "Received screenshot from ${receipt.senderName} (${receipt.fileName}).\nDownload to your device?"
            textSize = 16f
        })
        layout.addView(android.widget.CheckBox(this).apply {
            text = "Always accept from ${receipt.senderName}"
            isEnabled = receipt.senderId.isNotBlank() && PairingManager.isTrusted(receipt.senderId)
            setPadding(0, 24, 0, 0)
            setOnCheckedChangeListener { _, checked -> alwaysAccept = checked }
        })
        approvalDialog = AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Light_Dialog_Alert)
            .setTitle("📸 New Screenshot")
            .setView(layout)
            .setCancelable(false)
            .setPositiveButton("Download") { _, _ ->
                receiptScope.launch {
                    withContext(Dispatchers.IO) {
                        try {
                            val saved = ScreenshotReceipts.save(this@ScreenshotDialogActivity, receipt.id)
                            if (saved != null) {
                                var consentSaved = true
                                if (alwaysAccept) {
                                    consentSaved = runCatching { trustStore.setTrusted(receipt.senderId, true) }.isSuccess
                                }
                                ClipSyncService.publishNotchEvent(this@ScreenshotDialogActivity, "Screenshot saved",
                                    if (consentSaved) saved.name else "Auto-accept preference could not be saved")
                            }
                        } catch (error: Exception) {
                            ClipSyncService.publishNotchEvent(this@ScreenshotDialogActivity, "Screenshot not saved", "Check storage and send it again")
                        }
                    }
                    finish()
                }
            }
            .setNegativeButton("Dismiss") { _, _ ->
                receiptScope.launch {
                    withContext(Dispatchers.IO) {
                        runCatching { ScreenshotReceipts.dismiss(this@ScreenshotDialogActivity, receipt.id) }
                            .onFailure { android.util.Log.w("ScreenshotDialog", "Could not dismiss screenshot", it) }
                    }
                    finish()
                }
            }.create().also { it.show(); it.window?.setGravity(android.view.Gravity.BOTTOM) }
    }

    override fun onDestroy() {
        approvalDialog?.dismiss()
        receiptScope.cancel()
        super.onDestroy()
    }
}
