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
}

struct ClipboardHistoryItem: Identifiable, Codable, Equatable {
    let id: UUID
    let text: String
    let preview: String
    let senderName: String
    let timestamp: Date
}

struct MediaState: Codable, Equatable {
    var hasMedia: Bool = false
    var playing: Bool = false
    var status: String = "Idle"
    var title: String = ""
    var artist: String = ""
    var app: String = ""
}

struct PendingScreenshot: Identifiable, Equatable {
    let id = UUID()
    let originalName: String
    let tempURL: URL
    let senderName: String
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
