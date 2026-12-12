package com.clipshare.app

import android.content.Context
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import java.util.UUID

class FileHistoryStore private constructor(context: Context) {

    private val prefs = context.applicationContext.getSharedPreferences("clipshare_file_history", Context.MODE_PRIVATE)
    private val json = Json { ignoreUnknownKeys = true }
    private val lock = Any()

    private val _records = MutableStateFlow<List<FileTransferRecord>>(emptyList())
    val records: StateFlow<List<FileTransferRecord>> = _records.asStateFlow()

    init {
        _records.value = loadFromPrefs()
    }

    fun addRecord(
        fileName: String,
        direction: String,
        peerName: String = "",
        filePath: String? = null,
        uriString: String? = null,
        byteCount: Long = 0L,
        statusMessage: String = ""
    ) {
        synchronized(lock) {
            val entry = FileTransferRecord(
                id = UUID.randomUUID().toString(),
                fileName = fileName,
                direction = direction,
                peerName = peerName,
                filePath = filePath,
                uriString = uriString,
                byteCount = byteCount,
                timestamp = System.currentTimeMillis(),
                statusMessage = statusMessage
            )
            val updated = (listOf(entry) + loadFromPrefs()).take(100)
            saveToPrefs(updated)
            _records.value = updated
        }
    }

    fun removeRecord(id: String) {
        synchronized(lock) {
            val updated = loadFromPrefs().filterNot { it.id == id }
            saveToPrefs(updated)
            _records.value = updated
        }
    }

    fun clearHistory() {
        synchronized(lock) {
            saveToPrefs(emptyList())
            _records.value = emptyList()
        }
    }

    private fun loadFromPrefs(): List<FileTransferRecord> {
        val raw = prefs.getString("records", null) ?: return emptyList()
        return try {
            json.decodeFromString<List<FileTransferRecord>>(raw)
        } catch (_: Exception) {
            emptyList()
        }
    }

    private fun saveToPrefs(list: List<FileTransferRecord>) {
        try {
            prefs.edit().putString("records", json.encodeToString(list)).apply()
        } catch (_: Exception) {}
    }

    companion object {
        @Volatile
        private var INSTANCE: FileHistoryStore? = null

        fun getInstance(context: Context): FileHistoryStore {
            return INSTANCE ?: synchronized(this) {
                INSTANCE ?: FileHistoryStore(context).also { INSTANCE = it }
            }
        }
    }
}
