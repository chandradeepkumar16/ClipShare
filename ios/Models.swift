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

struct MediaSessionItem: Identifiable, Codable, Equatable {
    var id: String { sessionId }
    let sessionId: String
    let sourceType: String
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
        case sessionId, sourceType, browserOrApp, siteName, title, artist, status, playing
        case buffering, currentTime, duration, volume, muted, artworkUrl, tabUrl, isActiveTab
        case canSeek, canControlVolume, canNextPrev, updatedAtMs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.sessionId = (try? c.decode(String.self, forKey: .sessionId)) ?? UUID().uuidString
        self.sourceType = (try? c.decodeIfPresent(String.self, forKey: .sourceType)) ?? "native"
        self.browserOrApp = (try? c.decodeIfPresent(String.self, forKey: .browserOrApp)) ?? "Media"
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

    enum CodingKeys: String, CodingKey {
        case hasMedia, playing, buffering, status, title, artist, app, siteName, sessionId
        case sourceType, currentTime, duration, volume, muted, artworkUrl, tabUrl
        case canSeek, canControlVolume, canNextPrev, extensionConnected, sessions
    }

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.hasMedia = (try? c.decodeIfPresent(Bool.self, forKey: .hasMedia)) ?? false
        self.playing = (try? c.decodeIfPresent(Bool.self, forKey: .playing)) ?? false
        self.buffering = (try? c.decodeIfPresent(Bool.self, forKey: .buffering)) ?? false
        self.status = (try? c.decodeIfPresent(String.self, forKey: .status)) ?? "Idle"
        self.title = (try? c.decodeIfPresent(String.self, forKey: .title)) ?? ""
        self.artist = (try? c.decodeIfPresent(String.self, forKey: .artist)) ?? ""
        self.app = (try? c.decodeIfPresent(String.self, forKey: .app)) ?? ""
        self.siteName = (try? c.decodeIfPresent(String.self, forKey: .siteName)) ?? ""
        self.sessionId = (try? c.decodeIfPresent(String.self, forKey: .sessionId)) ?? ""
        self.sourceType = (try? c.decodeIfPresent(String.self, forKey: .sourceType)) ?? ""
        self.currentTime = (try? c.decodeIfPresent(Double.self, forKey: .currentTime)) ?? 0
        self.duration = (try? c.decodeIfPresent(Double.self, forKey: .duration)) ?? 0
        self.volume = (try? c.decodeIfPresent(Double.self, forKey: .volume)) ?? 1.0
        self.muted = (try? c.decodeIfPresent(Bool.self, forKey: .muted)) ?? false
        self.artworkUrl = (try? c.decodeIfPresent(String.self, forKey: .artworkUrl)) ?? ""
        self.tabUrl = (try? c.decodeIfPresent(String.self, forKey: .tabUrl)) ?? ""
        self.canSeek = (try? c.decodeIfPresent(Bool.self, forKey: .canSeek)) ?? false
        self.canControlVolume = (try? c.decodeIfPresent(Bool.self, forKey: .canControlVolume)) ?? false
        self.canNextPrev = (try? c.decodeIfPresent(Bool.self, forKey: .canNextPrev)) ?? false
        self.extensionConnected = (try? c.decodeIfPresent(Bool.self, forKey: .extensionConnected)) ?? false
        self.sessions = (try? c.decodeIfPresent([MediaSessionItem].self, forKey: .sessions)) ?? []
    }
}

struct PendingScreenshot: Identifiable, Equatable {
    let id = UUID()
    let senderName: String
    let senderId: String
    let fileName: String
    let tempURL: URL
    let contentHash: String
}

enum ReceivedFileKind: String, Codable, Equatable {
    case image
    case pdf
    case other
}

struct ReceivedFileRecord: Identifiable, Codable, Equatable {
    let id: UUID
    let fileName: String
    let relativePath: String
    let kind: ReceivedFileKind
    let mimeType: String
    let byteCount: Int64
    let receivedAt: Date
    var savedToPhotos: Bool
    var photoLocalIdentifier: String?
    var exportedToFiles: Bool
    var statusMessage: String
}

struct IncomingFileOutcome: Equatable {
    let success: Bool
    let record: ReceivedFileRecord?
    let userMessage: String
    let needsPhotosPermission: Bool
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

struct ClipboardHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let text: String
    let senderName: String
    let timestamp: Date

    var preview: String {
        let single = text.replacingOccurrences(of: "\n", with: " ")
        return single.count > 120 ? String(single.prefix(120)) + "..." : single
    }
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
