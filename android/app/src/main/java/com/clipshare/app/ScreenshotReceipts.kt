package com.clipshare.app

import android.app.NotificationManager
import android.content.Context
import android.media.MediaScannerConnection
import android.os.Environment
import org.json.JSONArray
import org.json.JSONObject
import java.io.File
import java.util.UUID

/** Durable approval receipts shared by notification actions and the dialog. */
internal object ScreenshotReceipts {
    const val NOTIFICATION_ID = 202
    private const val TTL_MS = 15 * 60 * 1000L
    private const val PENDING = "pending_receipts_v1"
    private const val COMPLETED = "received_hashes"
    private var recovered = false

    data class Receipt(val id: String, val hash: String, val path: String, val fileName: String,
                       val senderId: String, val senderName: String, val createdAt: Long, val saving: Boolean = false) {
        val tag: String get() = "nearbind.screenshot.$id"
        fun json() = JSONObject().put("id", id).put("hash", hash).put("path", path).put("fileName", fileName)
            .put("senderId", senderId).put("senderName", senderName).put("createdAt", createdAt).put("saving", saving)
    }

    private fun prefs(context: Context) = context.getSharedPreferences("clipshare_screenshot_dedup", Context.MODE_PRIVATE)
    private fun read(context: Context): List<Receipt> {
        val array = runCatching { JSONArray(prefs(context).getString(PENDING, "[]")) }.getOrElse { JSONArray() }
        return (0 until array.length()).mapNotNull { index ->
            runCatching {
                val item = array.getJSONObject(index)
                Receipt(item.getString("id"), item.getString("hash"), item.getString("path"), item.getString("fileName"),
                    item.optString("senderId"), item.optString("senderName", "Device"), item.getLong("createdAt"), item.optBoolean("saving"))
            }.getOrNull()
        }
    }
    private fun write(context: Context, receipts: List<Receipt>, completed: Set<String>? = null) {
        val array = JSONArray()
        receipts.forEach { array.put(it.json()) }
        val editor = prefs(context).edit().putString(PENDING, array.toString())
        if (completed != null) editor.putString(COMPLETED, completed.toList().takeLast(100).joinToString(","))
        check(editor.commit()) { "Could not persist screenshot approval" }
    }
    private fun completed(context: Context) = prefs(context).getString(COMPLETED, "").orEmpty()
        .split(',').filter { it.isNotBlank() }.toMutableSet()

    private fun stagedFile(context: Context, receipt: Receipt): File {
        val file = File(receipt.path).canonicalFile
        require(file.parentFile == context.cacheDir.canonicalFile && file.name.startsWith("clipshare-incoming-")) {
            "Screenshot staging path is invalid"
        }
        return file
    }
    fun cancelNotification(context: Context, receipt: Receipt) {
        context.getSystemService(NotificationManager::class.java)?.cancel(receipt.tag, NOTIFICATION_ID)
    }
    private fun discardFile(context: Context, receipt: Receipt) {
        runCatching { stagedFile(context, receipt).delete() }
        cancelNotification(context, receipt)
    }

    /** Run once on service startup, on a worker dispatcher. */
    @Synchronized fun recover(context: Context) {
        if (recovered) return
        val receipts = read(context)
        val now = System.currentTimeMillis()
        val stale = receipts.filter { it.saving || now - it.createdAt !in 0..TTL_MS || !runCatching { stagedFile(context, it).isFile }.getOrDefault(false) }
        if (stale.isNotEmpty()) write(context, receipts - stale.toSet())
        stale.forEach { discardFile(context, it) }
        // Retire prompts produced by the pre-receipt implementation only.
        val manager = context.getSystemService(NotificationManager::class.java)
        manager?.activeNotifications?.filter {
            it.tag == null && it.notification.channelId == "clipshare_alerts" &&
                it.notification.extras.getCharSequence("android.title").toString().startsWith("📸 Screenshot from ")
        }?.forEach { manager.cancel(it.id) }
        recovered = true
    }

    @Synchronized fun claim(context: Context, hash: String, path: String, fileName: String, senderId: String, senderName: String): Receipt? {
        recover(context)
        val receipts = read(context)
        val now = System.currentTimeMillis()
        val live = receipts.filter { now - it.createdAt in 0..TTL_MS && runCatching { stagedFile(context, it).isFile }.getOrDefault(false) }
        if (hash in completed(context) || live.any { it.hash == hash }) return null
        val receipt = Receipt(UUID.randomUUID().toString(), hash, path, IncomingFiles.safeName(fileName), senderId, senderName, now)
        require(stagedFile(context, receipt).isFile) { "Screenshot is unavailable" }
        require(live.size < 100) { "Resolve pending screenshots before receiving more" }
        write(context, live + receipt)
        (receipts - live.toSet()).forEach { discardFile(context, it) }
        return receipt
    }

    @Synchronized fun find(context: Context, id: String): Receipt? {
        recover(context)
        return read(context).firstOrNull {
            it.id == id && !it.saving && System.currentTimeMillis() - it.createdAt in 0..TTL_MS &&
                runCatching { stagedFile(context, it).isFile }.getOrDefault(false)
        }
    }

    @Synchronized private fun begin(context: Context, id: String): Receipt? {
        val receipt = find(context, id) ?: return null
        write(context, read(context).map { if (it.id == id) it.copy(saving = true) else it })
        cancelNotification(context, receipt)
        return receipt
    }

    @Synchronized private fun finish(context: Context, receipt: Receipt, remember: Boolean) {
        val hashes = completed(context)
        if (remember) { hashes.remove(receipt.hash); hashes.add(receipt.hash) }
        write(context, read(context).filterNot { it.id == receipt.id }, hashes)
        discardFile(context, receipt)
    }

    /** Call on a worker dispatcher. Only one action may consume a receipt. */
    fun save(context: Context, id: String): File? {
        val receipt = begin(context, id) ?: return null
        try {
            val directory = File(context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS) ?: context.filesDir, "NearBind")
            val saved = IncomingFiles.save(stagedFile(context, receipt), directory, receipt.fileName)
            val publicUri = try { DownloadPublisher.publish(context, saved) }
                catch (error: Exception) { saved.delete(); throw error }
            MediaScannerConnection.scanFile(context, arrayOf(saved.absolutePath), null, null)
            FileHistoryStore.getInstance(context).addRecord(fileName = saved.name, direction = "RECEIVED",
                peerName = receipt.senderName, filePath = saved.absolutePath, uriString = publicUri?.toString(),
                byteCount = saved.length(), statusMessage = "Saved from ${receipt.senderName}")
            finish(context, receipt, remember = true)
            return saved
        } catch (error: Exception) {
            finish(context, receipt, remember = false)
            throw error
        }
    }

    @Synchronized fun dismiss(context: Context, id: String) {
        val receipt = find(context, id) ?: return
        finish(context, receipt, remember = true)
    }
}
