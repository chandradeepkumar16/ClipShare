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
    let senderName: String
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
