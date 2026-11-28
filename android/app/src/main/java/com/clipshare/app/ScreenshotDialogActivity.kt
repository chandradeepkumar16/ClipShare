package com.clipshare.app

import android.app.Activity
import android.app.AlertDialog
import android.media.MediaScannerConnection
import android.os.Bundle
import android.os.Environment
import android.view.WindowManager
import android.widget.Toast
import java.io.File

class ScreenshotDialogActivity : Activity() {

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)

        // Ensure activity displays over lockscreen / any open app
        if (android.os.Build.VERSION.SDK_INT >= android.os.Build.VERSION_CODES.O_MR1) {
            setShowWhenLocked(true)
            setTurnScreenOn(true)
        }
        window.addFlags(
            WindowManager.LayoutParams.FLAG_KEEP_SCREEN_ON or
            WindowManager.LayoutParams.FLAG_SHOW_WHEN_LOCKED or
            WindowManager.LayoutParams.FLAG_TURN_SCREEN_ON
        )

        val senderName = intent.getStringExtra("senderName") ?: "Device"
        val fileName = intent.getStringExtra("fileName") ?: "screenshot.png"
        val tempFilePath = intent.getStringExtra("tempPath") ?: ""

        val tempFile = File(tempFilePath)
        if (!tempFile.exists()) {
            finish()
            return
        }

        // Position the dialog gracefully at the bottom of the screen
        val params = window.attributes
        params.gravity = android.view.Gravity.BOTTOM
        window.attributes = params

        val dialog = AlertDialog.Builder(this, android.R.style.Theme_DeviceDefault_Light_Dialog_Alert)
            .setTitle("📸 New Screenshot")
            .setMessage("Received screenshot from $senderName ($fileName).\nDownload to your device?")
            .setCancelable(false)
            .setPositiveButton("Download") { _, _ ->
                val downloadsDir = Environment.getExternalStoragePublicDirectory(Environment.DIRECTORY_DOWNLOADS)
                if (!downloadsDir.exists()) downloadsDir.mkdirs()
                val destFile = File(downloadsDir, fileName)
                try {
                    tempFile.copyTo(destFile, overwrite = true)
                    tempFile.delete()
                    MediaScannerConnection.scanFile(this, arrayOf(destFile.absolutePath), null, null)
                    Toast.makeText(this, "Saved to Downloads: $fileName", Toast.LENGTH_LONG).show()
                } catch (e: Exception) {
                    Toast.makeText(this, "Failed saving screenshot", Toast.LENGTH_SHORT).show()
                }
                finish()
            }
            .setNegativeButton("Dismiss") { _, _ ->
                tempFile.delete()
                finish()
            }
            .create()

        dialog.window?.setGravity(android.view.Gravity.BOTTOM)
        dialog.show()
    }
}
