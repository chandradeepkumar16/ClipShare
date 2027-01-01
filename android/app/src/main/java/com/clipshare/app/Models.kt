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
    val app: String = "",
    val sessionId: String = "",
    val sourceType: String = "",
    val currentTime: Double = 0.0,
    val duration: Double = 0.0,
    val playbackRate: Double = 1.0,
    val volume: Int = 100,
    val muted: Boolean = false,
    val canSeek: Boolean = false,
    val canNextPrev: Boolean = true,
    val canControlVolume: Boolean = true,
    val artworkUrl: String = "",
    val artworkBase64: String = "",
    val updated: Long = 0,
    val receivedAt: Long = System.currentTimeMillis(),
    val extensionConnected: Boolean = false,
    val sessions: List<MediaSessionOption> = emptyList()
)

@Serializable
data class MediaSessionOption(val sessionId: String, val title: String, val app: String)

data class MediaCommand(val action: String, val value: Double? = null, val position: Double? = null, val sessionId: String? = null)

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

@Serializable
data class GroupDeviceInfo(
    val id: String,
    val name: String,
    val os: String,
    val online: Boolean = false
)

@Serializable
data class MirroredCallAction(
    val id: String,
    val label: String
)

@Serializable
data class MirroredNotificationItem(
    val key: String,
    val sourceId: String,
    val sourceName: String,
    val notificationId: String,
    val packageName: String,
    val appName: String,
    val title: String,
    val message: String,
    val timestamp: Long,
    val revision: Long,
    val ongoing: Boolean = false,
    val clearable: Boolean = true,
    val callNotification: Boolean = false,
    val callPhase: String = "",
    val callStartedAt: Long = 0L,
    val callDisplayName: String = "",
    val callActions: List<MirroredCallAction> = emptyList()
)

@Serializable
data class ApiStatusResponse(
    val status: String,
    val action: String? = null,
    val file: String? = null,
    val duplicate: String? = null,
    val relayed: Boolean? = null,
    val error: String? = null
)

@Serializable
data class ApiErrorResponse(
    val error: String,
    val status: String? = null
)

@Serializable
data class ApiPingResponse(
    val status: String,
    val id: String,
    val name: String,
    val os: String,
    val port: String
)

@Serializable
data class ApiNotifEventResponse(
    val status: String,
    val relayed: Int = 0
)
