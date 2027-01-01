import Foundation

struct DevicePeer: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let name: String
    let os: String
    let host: String
    let port: Int
}

struct ClipboardPayload: Codable, Equatable {
    let text: String
    let senderId: String
    let senderName: String
    let timestamp: Int64

    enum CodingKeys: String, CodingKey {
        case text, senderId, senderName, timestamp
    }

    init(
        text: String,
        senderId: String,
        senderName: String,
        timestamp: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.text = text
        self.senderId = senderId
        self.senderName = senderName
        self.timestamp = timestamp
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.text = try container.decode(String.self, forKey: .text)
        self.senderId = (try? container.decodeIfPresent(String.self, forKey: .senderId)) ?? "remote"
        self.senderName = (try? container.decodeIfPresent(String.self, forKey: .senderName)) ?? "Network Peer"
        self.timestamp = (try? container.decodeIfPresent(Int64.self, forKey: .timestamp))
            ?? Int64(Date().timeIntervalSince1970 * 1000)
    }
}

struct ClipboardResponse: Codable, Equatable {
    let status: String
    let bytes: Int

    enum CodingKeys: String, CodingKey { case status, bytes, length }

    init(status: String, bytes: Int) {
        self.status = status
        self.bytes = bytes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        status = try container.decode(String.self, forKey: .status)
        bytes = (try? container.decode(Int.self, forKey: .bytes))
            ?? (try? container.decode(Int.self, forKey: .length))
            ?? 0
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(status, forKey: .status)
        try container.encode(bytes, forKey: .bytes)
    }
}

struct ClipboardHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let text: String
    let preview: String
    let senderName: String
    let timestamp: Date
}

struct MediaSessionItem: Identifiable, Codable, Equatable, Hashable {
    var id: String { sessionId }
    let sessionId: String
    let sourceType: String // "extension" | "native" | "browserTab"
    let browserOrApp: String
    let siteName: String
    let title: String
    let artist: String
    let status: String
    let playing: Bool
    let buffering: Bool
    let currentTime: Double
    let duration: Double
    let volume: Double
    let muted: Bool
    let artworkUrl: String
    let tabUrl: String
    let isActiveTab: Bool
    let canSeek: Bool
    let canControlVolume: Bool
    let canNextPrev: Bool
    let updatedAtMs: Int64

    enum CodingKeys: String, CodingKey {
        case sessionId, sourceType, browserOrApp, siteName, title, artist, status
        case playing, buffering, currentTime, duration, volume, muted
        case artworkUrl, tabUrl, isActiveTab, canSeek, canControlVolume, canNextPrev, updatedAtMs
    }

    init(
        sessionId: String,
        sourceType: String,
        browserOrApp: String,
        siteName: String,
        title: String,
        artist: String,
        status: String,
        playing: Bool,
        buffering: Bool = false,
        currentTime: Double = 0,
        duration: Double = 0,
        volume: Double = 1.0,
        muted: Bool = false,
        artworkUrl: String = "",
        tabUrl: String = "",
        isActiveTab: Bool = false,
        canSeek: Bool = false,
        canControlVolume: Bool = false,
        canNextPrev: Bool = false,
        updatedAtMs: Int64 = Int64(Date().timeIntervalSince1970 * 1000)
    ) {
        self.sessionId = sessionId
        self.sourceType = sourceType
        self.browserOrApp = browserOrApp
        self.siteName = siteName
        self.title = title
        self.artist = artist
        self.status = status
        self.playing = playing
        self.buffering = buffering
        self.currentTime = currentTime
        self.duration = duration
        self.volume = volume
        self.muted = muted
        self.artworkUrl = artworkUrl
        self.tabUrl = tabUrl
        self.isActiveTab = isActiveTab
        self.canSeek = canSeek
        self.canControlVolume = canControlVolume
        self.canNextPrev = canNextPrev
        self.updatedAtMs = updatedAtMs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionId = try c.decode(String.self, forKey: .sessionId)
        self.sourceType = (try? c.decodeIfPresent(String.self, forKey: .sourceType)) ?? "extension"
        self.browserOrApp = (try? c.decodeIfPresent(String.self, forKey: .browserOrApp)) ?? "Browser"
        self.siteName = (try? c.decodeIfPresent(String.self, forKey: .siteName)) ?? ""
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? "Media"
        self.artist = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? ""
        self.status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "Paused"
        self.playing = (try? c.decodeIfPresent(Bool.self, forKey: .playing)) ?? false
        self.buffering = (try? c.decodeIfPresent(Bool.self, forKey: .buffering)) ?? false
        self.currentTime = (try? c.decodeIfPresent(Double.self, forKey: .currentTime)) ?? 0
        self.duration = (try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? 0
        self.volume = (try? c.decodeIfPresent(Double.self, forKey: .volume)) ?? 1.0
        self.muted = (try? c.decodeIfPresent(Bool.self, forKey: .muted)) ?? false
        self.artworkUrl = (try? c.decodeIfPresent(String.self, forKey: .artworkUrl)) ?? ""
        self.tabUrl = (try? c.decodeIfPresent(String.self, forKey: .tabUrl)) ?? ""
        self.isActiveTab = (try? c.decodeIfPresent(Bool.self, forKey: .isActiveTab)) ?? false
        self.canSeek = (try? c.decodeIfPresent(Bool.self, forKey: .canSeek)) ?? false
        self.canControlVolume = (try? c.decodeIfPresent(Bool.self, forKey: .canControlVolume)) ?? false
        self.canNextPrev = (try? c.decodeIfPresent(Bool.self, forKey: .canNextPrev)) ?? true
        self.updatedAtMs = (try? c.decodeIfPresent(Int64.self, forKey: .updatedAtMs)) ?? Int64(Date().timeIntervalSince1970 * 1000)
    }
}

struct MediaState: Codable, Equatable {
    var hasMedia: Bool = false
    var playing: Bool = false
    var buffering: Bool = false
    var status: String = "Idle"
    var title: String = ""
    var artist: String = ""
    var app: String = ""
    var siteName: String = ""
    var sessionId: String = ""
    var sourceType: String = ""
    var currentTime: Double = 0
    var duration: Double = 0
    var volume: Double = 1.0
    var muted: Bool = false
    var artworkUrl: String = ""
    var tabUrl: String = ""
    var canSeek: Bool = false
    var canControlVolume: Bool = false
    var canNextPrev: Bool = false
    var extensionConnected: Bool = false
    var sessions: [MediaSessionItem] = []

    /// Compares observable media state ignoring per-poll `updatedAtMs` timestamps and normal playback clock drift.
    func isSemanticallyEqual(to other: MediaState) -> Bool {
        guard hasMedia == other.hasMedia,
              playing == other.playing,
              buffering == other.buffering,
              status == other.status,
              title == other.title,
              artist == other.artist,
              app == other.app,
              siteName == other.siteName,
              sessionId == other.sessionId,
              sourceType == other.sourceType,
              Int(duration.rounded()) == Int(other.duration.rounded()),
              Int((volume * 100).rounded()) == Int((other.volume * 100).rounded()),
              muted == other.muted,
              artworkUrl == other.artworkUrl,
              tabUrl == other.tabUrl,
              canSeek == other.canSeek,
              canControlVolume == other.canControlVolume,
              canNextPrev == other.canNextPrev,
              extensionConnected == other.extensionConnected,
              sessions.count == other.sessions.count else {
            return false
        }
        // When paused/stopped, also reflect seeks in currentTime immediately; when playing, the independent ticker advances smoothly.
        if !playing && Int(currentTime.rounded()) != Int(other.currentTime.rounded()) {
            return false
        }
        for (lhs, rhs) in zip(sessions, other.sessions) {
            if lhs.sessionId != rhs.sessionId
                || lhs.playing != rhs.playing
                || lhs.status != rhs.status
                || lhs.title != rhs.title
                || lhs.browserOrApp != rhs.browserOrApp {
                return false
            }
        }
        return true
    }
}

@MainActor
final class MediaProgressModel: ObservableObject {
    @Published var seconds: Double = 0
}

struct PendingScreenshot: Identifiable, Equatable {
    let id = UUID()
    let originalName: String
    let tempURL: URL
    let senderName: String
    let senderId: String
    let contentHash: String
    let timestamp: Date
}

enum ReceivedFileKind: String, Codable, Equatable {
    case image
    case pdf
    case other
}

enum TransferDirection: String, Codable, Equatable {
    case sent = "SENT"
    case received = "RECEIVED"
}

enum TransferStatus: String, Codable, Equatable {
    case inProgress = "IN_PROGRESS"
    case completed = "COMPLETED"
    case failed = "FAILED"
}

struct FileTransferRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let fileName: String
    let direction: TransferDirection
    let peerName: String
    var localPath: String?
    let kind: ReceivedFileKind
    let mimeType: String
    var byteCount: Int64
    let timestamp: Date
    var status: TransferStatus
    var statusMessage: String
}

struct ActiveTransferProgress: Identifiable, Equatable {
    let id: UUID
    let fileName: String
    let peerName: String
    let direction: TransferDirection
    var progress: Double // 0.0 ... 1.0
    var bytesTransferred: Int64
    var totalBytes: Int64
}

struct RecentPhotoItem: Identifiable, Equatable {
    let id: String
    let name: String
    let url: URL
    let modifiedAt: Date
    let size: Int64
}

enum ActivityLogLevel: String, Codable {
    case info
    case success
    case warn
    case error
}

struct ActivityLogEntry: Identifiable, Equatable {
    let id = UUID()
    let timeString: String
    let text: String
    let level: ActivityLogLevel
}

enum GroupConnectionState: String, Equatable {
    case connected
    case connecting
    case disconnected
}

struct GroupDeviceInfo: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let name: String
    let os: String
    let online: Bool
}

struct RemoteControlPending: Identifiable, Equatable {
    let id: String
    let peerId: String
    let name: String
    let expiresAt: Date
}

struct RemoteControlActive: Identifiable, Equatable {
    var id: String { peerId }
    let peerId: String
    let name: String
    let expiresAt: Date
}

struct RemoteControlSnapshot: Equatable {
    let pending: [RemoteControlPending]
    let active: [RemoteControlActive]
}

struct MirroredCallAction: Identifiable, Codable, Equatable, Hashable {
    let id: String
    let label: String
}

struct MirroredNotificationItem: Identifiable, Codable, Equatable {
    var id: String { key }
    let key: String
    let notificationId: String
    let sourceId: String
    let sourceName: String
    let packageName: String
    let appName: String
    let title: String
    let message: String
    let timestampMs: Int64
    let revision: Int64
    let appIconBase64: String
    let callNotification: Bool
    let callPhase: String
    let callStartedAtMs: Int64
    let callDisplayName: String
    let callActions: [MirroredCallAction]
    var isRead: Bool
}

struct ActiveCallBanner: Equatable {
    let key: String
    let sourceId: String
    let sourceName: String
    let notificationId: String
    let appName: String
    let title: String
    let subtitle: String
    let phase: String
    let startedAtMs: Int64
    let actions: [MirroredCallAction]
    let ended: Bool
}

enum CallSourceKind: String, Codable, Equatable, Hashable {
    case phone
    case whatsapp

    var displayLabel: String {
        switch self {
        case .phone: return "Phone Call"
        case .whatsapp: return "WhatsApp Call"
        }
    }
}

struct RecentCallRecord: Identifiable, Codable, Equatable {
    let id: String
    let sourceId: String
    let sourceName: String
    let notificationId: String
    let packageName: String
    let appName: String
    let callKind: CallSourceKind
    var displayName: String
    var phoneNumber: String
    var lastPhase: String
    var timestampMs: Int64
    var appIconBase64: String
}
