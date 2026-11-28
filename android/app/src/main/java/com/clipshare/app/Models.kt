package com.clipshare.app

import kotlinx.serialization.Serializable

@Serializable
data class DevicePeer(
    val id: String,
    val name: String,
    val os: String,
    val host: String,
    val port: Int
)

@Serializable
data class ClipboardPayload(
    val text: String,
    val senderId: String = "remote",
    val senderName: String = "Network Peer",
    val timestamp: Long = System.currentTimeMillis()
)

@Serializable
data class ClipboardResponse(
    val status: String,
    val bytes: Int = 0
)

@Serializable
data class MediaState(
    val hasMedia: Boolean = false,
    val playing: Boolean = false,
    val status: String = "Idle",
    val title: String = "",
    val artist: String = "",
    val app: String = ""
)

@Serializable
data class FileTransferRecord(
    val id: String,
    val fileName: String,
    val direction: String, // "RECEIVED" or "SENT"
    val peerName: String = "",
    val filePath: String? = null,
    val uriString: String? = null,
    val byteCount: Long = 0L,
    val timestamp: Long = System.currentTimeMillis(),
    val statusMessage: String = ""
)
