package com.clipshare.app

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import org.json.JSONArray
import org.json.JSONObject
import java.util.UUID

data class ClipboardHistoryItem(val id: String, val text: String, val source: String, val received: Boolean, val timestamp: Long)

/** Local history is independent of activity lifetime and Android clipboard-read restrictions. */
class ClipboardHistoryStore private constructor(context: Context) {
    private val prefs = context.applicationContext.getSharedPreferences("nearbind_clipboard_history", 0)
    private val state = MutableStateFlow(load())
    val items = state.asStateFlow()
    @Synchronized fun add(text: String, source: String = "This phone", received: Boolean = false) {
        if (text.isBlank()) return
        val bounded = text.take(65536)
        // Copying a received item must not replace its provenance or create an echo entry.
        if (state.value.firstOrNull()?.text == bounded) return
        val entry = ClipboardHistoryItem(UUID.randomUUID().toString(), bounded, source, received, System.currentTimeMillis())
        state.value = (listOf(entry) + state.value.filterNot { it.text == bounded }).take(40)
        save()
    }
    @Synchronized fun clear() { state.value = emptyList(); save() }
    private fun load(): List<ClipboardHistoryItem> = runCatching {
        val array = JSONArray(prefs.getString("items", "[]"))
        (0 until array.length()).map { i -> array.getJSONObject(i).let {
            ClipboardHistoryItem(it.getString("id"), it.getString("text"), it.optString("source"), it.optBoolean("received"), it.optLong("timestamp"))
        } }
    }.getOrDefault(emptyList())
    private fun save() {
        val array = JSONArray()
        state.value.forEach { item -> array.put(JSONObject().put("id", item.id).put("text", item.text)
            .put("source", item.source).put("received", item.received).put("timestamp", item.timestamp)) }
        prefs.edit().putString("items", array.toString()).apply()
    }
    companion object {
        @Volatile private var instance: ClipboardHistoryStore? = null
        fun get(context: Context): ClipboardHistoryStore = instance ?: synchronized(this) {
            instance ?: ClipboardHistoryStore(context).also { instance = it }
        }
    }
}
