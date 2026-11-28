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
    val senderId: String,
    val senderName: String,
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
