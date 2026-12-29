package com.clipshare.app

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.provider.MediaStore
import java.io.File

/** Publishes arbitrary documents to Downloads without broad storage permissions. */
internal object DownloadPublisher {
    fun publish(context: Context, file: File): Uri? {
        if (Build.VERSION.SDK_INT < 29) return null // Open through FileProvider on older releases.
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.MediaColumns.DISPLAY_NAME, file.name)
            put(MediaStore.MediaColumns.MIME_TYPE, android.webkit.MimeTypeMap.getSingleton()
                .getMimeTypeFromExtension(file.extension.lowercase()) ?: "application/octet-stream")
            put(MediaStore.MediaColumns.RELATIVE_PATH, "Download/NearBind")
            put(MediaStore.MediaColumns.IS_PENDING, 1)
        }
        val uri = resolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: error("Could not create Downloads entry")
        try {
            val output = resolver.openOutputStream(uri) ?: error("Could not open Downloads entry")
            output.use { destination -> file.inputStream().use { it.copyTo(destination) } }
            values.clear(); values.put(MediaStore.MediaColumns.IS_PENDING, 0)
            resolver.update(uri, values, null, null)
            return uri
        } catch (error: Exception) { resolver.delete(uri, null, null); throw error }
    }
}
