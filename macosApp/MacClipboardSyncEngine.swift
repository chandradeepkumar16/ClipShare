import AppKit
import CryptoKit
import Foundation
import Network

final class MacClipboardSyncEngine: NSObject, URLSessionTaskDelegate {
    private let preferredPort: UInt16
    private(set) var port: UInt16
    private var tcpListener: NWListener?
    private var udpListener: NWListener?
    private var relayTimer: DispatchSourceTimer?
    private let serverQueue = DispatchQueue(label: "com.clipshare.mac.server", qos: .userInitiated)
    private let udpQueue = DispatchQueue(label: "com.clipshare.mac.udp", qos: .userInteractive)

    private var deviceId = ""
    private var deviceName = ""

    var onIncomingClipboard: ((ClipboardPayload) -> Void)?
    var shouldIgnoreIncomingClipboard: ((ClipboardPayload) -> Bool)?
    var onIncomingFileSaved: ((FileTransferRecord) -> Void)?
    var onIncomingFileFailed: ((String, String) -> Void)?
    var onIncomingScreenshot: ((PendingScreenshot) -> Void)?
    var onIncomingTransferProgress: ((_ id: UUID, _ title: String, _ senderName: String, _ received: Int64, _ total: Int64, _ finished: Bool) -> Void)?
    var onRingRequested: (() -> Void)?
    var onMediaSessionsUpdated: (() -> Void)?
    var onMirroredNotificationReceived: ((MirroredNotificationItem) -> Void)?
    var onMirroredNotificationRemoved: ((String) -> Void)?
    var getActivePeers: (() -> [DevicePeer])?
    var onPortChanged: ((UInt16) -> Void)?

    private var progressCallbacks: [Int: (Int64, Int64) -> Void] = [:]
    private var cancellableUploads: [UUID: URLSessionUploadTask] = [:]
    private var cancelledUploads = Set<UUID>()

    func cancelFileTransfer(_ id: UUID) {
        progressLock.lock()
        cancelledUploads.insert(id)
        let task = cancellableUploads[id]
        progressLock.unlock()
        task?.cancel()
    }

    private func fileTransferCancelled(_ id: UUID) -> Bool {
        progressLock.lock(); defer { progressLock.unlock() }
        return cancelledUploads.contains(id)
    }
    private let progressLock = NSLock()

    private lazy var uploadSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 1800
        cfg.timeoutIntervalForResource = 7200
        return URLSession(configuration: cfg, delegate: self, delegateQueue: nil)
    }()

    private let quickSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 4
        cfg.timeoutIntervalForResource = 10
        return URLSession(configuration: cfg)
    }()

    init(port: UInt16 = 52520) {
        self.preferredPort = port
        self.port = port
        super.init()
    }

    func start(deviceId: String, deviceName: String) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        PairingManager.shared.configure(deviceId: deviceId, deviceName: deviceName, port: Int(port))
        startTCPServer(attemptPort: preferredPort)
        startRelayRetryTimer()
    }

    func stop() {
        relayTimer?.cancel()
        relayTimer = nil
        tcpListener?.cancel()
        tcpListener = nil
        udpListener?.cancel()
        udpListener = nil
    }

    private func startRelayRetryTimer() {
        relayTimer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: serverQueue)
        timer.schedule(deadline: .now() + 12, repeating: 12)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            Task { await self.flushNotificationRelayQueue() }
        }
        timer.resume()
        relayTimer = timer
    }

    // MARK: - Servers

    private func startTCPServer(attemptPort: UInt16) {
        guard tcpListener == nil, let nwPort = NWEndpoint.Port(rawValue: attemptPort) else { return }
        self.port = attemptPort
        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: nwPort)

            let txt = NWTXTRecord([
                "id": deviceId,
                "name": deviceName,
                "os": "macos",
                "port": "\(attemptPort)",
                "v": "1"
            ])
            listener.service = NWListener.Service(name: deviceName, type: "_clipshare._tcp", txtRecord: txt)

            listener.newConnectionHandler = { [weak self] conn in
                self?.handleTCPConnection(conn)
            }
            listener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.port = attemptPort
                    PairingManager.shared.configure(deviceId: self.deviceId, deviceName: self.deviceName, port: Int(attemptPort))
                    ActivityLogger.shared.log("ClipShare HTTP server listening on port \(attemptPort)", level: .success)
                    DispatchQueue.main.async {
                        self.onPortChanged?(attemptPort)
                    }
                    self.startUDPInputServer()
                case .failed(let err):
                    let maxFallbackPort = self.preferredPort + 10
                    let isPortBusy: Bool
                    if case .posix(let code) = err, code == .EADDRINUSE || code == .EINVAL {
                        isPortBusy = true
                    } else {
                        isPortBusy = err.localizedDescription.localizedCaseInsensitiveContains("in use")
                            || err.localizedDescription.localizedCaseInsensitiveContains("invalid argument")
                    }
                    if isPortBusy && attemptPort < maxFallbackPort {
                        let nextPort = attemptPort + 1
                        ActivityLogger.shared.log("Port \(attemptPort) busy, retrying on port \(nextPort)", level: .warn)
                        listener.cancel()
                        self.tcpListener = nil
                        self.serverQueue.asyncAfter(deadline: .now() + 0.05) {
                            self.startTCPServer(attemptPort: nextPort)
                        }
                    } else {
                        ActivityLogger.shared.log("HTTP server failed on port \(attemptPort): \(err.localizedDescription)", level: .error)
                    }
                default:
                    break
                }
            }
            listener.start(queue: serverQueue)
            tcpListener = listener
        } catch {
            ActivityLogger.shared.log("Failed starting HTTP listener: \(error.localizedDescription)", level: .error)
        }
    }

    private func startUDPInputServer() {
        guard udpListener == nil, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        do {
            let params = NWParameters.udp
            params.allowLocalEndpointReuse = true
            let listener = try NWListener(using: params, on: nwPort)
            listener.newConnectionHandler = { [weak self] conn in
                conn.start(queue: self?.udpQueue ?? .global())
                self?.receiveUDP(conn)
            }
            listener.stateUpdateHandler = { state in
                if case .ready = state {
                    ActivityLogger.shared.log("UDP remote-input server listening on port \(self.port)", level: .info)
                }
            }
            listener.start(queue: udpQueue)
            udpListener = listener
        } catch {
            ActivityLogger.shared.log("UDP server error: \(error.localizedDescription)", level: .warn)
        }
    }

    private func receiveUDP(_ conn: NWConnection) {
        conn.receiveMessage { [weak self] data, _, _, error in
            if let self, let data, let packet = String(data: data, encoding: .utf8),
               let verified = PairingManager.shared.verifyUDPSender(packet) {
                let peerName = self.resolvePeerDisplayName(peerId: verified.peerId, headers: [:])
                if case .allowed = MacRemoteSessionService.shared.request(peerId: verified.peerId, name: peerName) {
                    MacMediaAndInputService.shared.handleInputCommand(verified.command)
                }
            }
            if error == nil {
                self?.receiveUDP(conn)
            } else {
                conn.cancel()
            }
        }
    }

    // MARK: - HTTP Connection & Parsing

    private final class ConnectionBuffer {
        let transferProgressId = UUID()
        var data = Data()
        var headersParsed = false
        var hasRouted = false
        var reportedIncomingProgress = false
        var lastProgressEmit = Date.distantPast
        var method = ""
        var path = ""
        var queryParams: [String: String] = [:]
        var headers: [String: String] = [:]
        var bodyStart = 0
        var isChunked = false
        var contentLength: Int64 = 0
        var maxAllowedBody: Int64 = 4 * 1024 * 1024
        var streamBodyToDisk = false
        var tempBodyURL: URL?
        var bodyWriteHandle: FileHandle?
        var writtenBodyBytes: Int64 = 0
    }

    private func maxBodyBytes(for path: String) -> Int64 {
        switch path {
        case "/api/upload": return 10 * 1024 * 1024 * 1024 // 10 GB
        case "/api/upload-screenshot": return 26 * 1024 * 1024
        case "/api/phone-mirror/frame": return 2 * 1024 * 1024
        default: return 4 * 1024 * 1024
        }
    }

    private func cleanupStreamingTemp(_ state: ConnectionBuffer) {
        try? state.bodyWriteHandle?.close()
        state.bodyWriteHandle = nil
        if let u = state.tempBodyURL {
            try? FileManager.default.removeItem(at: u)
            state.tempBodyURL = nil
        }
    }

    private func handleTCPConnection(_ connection: NWConnection) {
        connection.start(queue: serverQueue)
        receiveHTTPRequest(connection: connection, state: ConnectionBuffer())
    }

    private func receiveHTTPRequest(connection: NWConnection, state: ConnectionBuffer) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 262_144) { [weak self] data, _, isComplete, error in
            guard let self else {
                connection.cancel()
                return
            }

            if let data {
                if state.streamBodyToDisk, let writeHandle = state.bodyWriteHandle {
                    do {
                        try writeHandle.write(contentsOf: data)
                        state.writtenBodyBytes += Int64(data.count)
                    } catch {
                        self.cleanupStreamingTemp(state)
                        self.sendJSON(["status": "failed", "error": "Disk write failed"], statusCode: 500, connection: connection)
                        return
                    }
                } else {
                    state.data.append(data)
                }
            }

            if !state.headersParsed {
                let sep = Data("\r\n\r\n".utf8)
                if let range = state.data.range(of: sep) {
                    let hdrData = state.data.subdata(in: 0..<range.lowerBound)
                    guard let hdrStr = String(data: hdrData, encoding: .utf8) else {
                        connection.cancel()
                        return
                    }
                    let lines = hdrStr.components(separatedBy: "\r\n")
                    guard let reqLine = lines.first else {
                        connection.cancel()
                        return
                    }
                    let parts = reqLine.split(separator: " ", maxSplits: 2)
                    guard parts.count >= 2 else {
                        connection.cancel()
                        return
                    }

                    state.method = String(parts[0]).uppercased()
                    let rawPath = String(parts[1])
                    if let comps = URLComponents(string: rawPath) {
                        state.path = comps.path.isEmpty ? rawPath : comps.path
                        var q: [String: String] = [:]
                        for item in comps.queryItems ?? [] {
                            q[item.name] = item.value ?? ""
                        }
                        state.queryParams = q
                    } else {
                        state.path = rawPath.split(separator: "?").first.map(String.init) ?? rawPath
                    }

                    var hdrs: [String: String] = [:]
                    for line in lines.dropFirst() {
                        if let colon = line.firstIndex(of: ":") {
                            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                            let val = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                            hdrs[key] = val
                        }
                    }
                    state.headers = hdrs
                    state.bodyStart = range.upperBound
                    state.isChunked = (hdrs["transfer-encoding"] ?? "").lowercased().contains("chunked")
                    let parsedLen = Int64(hdrs["content-length"] ?? "0") ?? -1
                    if parsedLen < 0 {
                        self.sendJSON(["status": "failed", "error": "Invalid Content-Length"], statusCode: 400, connection: connection)
                        return
                    }
                    state.contentLength = parsedLen
                    state.maxAllowedBody = self.maxBodyBytes(for: state.path)
                    if state.contentLength > state.maxAllowedBody {
                        self.sendJSON(["status": "failed", "error": "File exceeds upload limit"], statusCode: 413, connection: connection)
                        return
                    }

                    // Stream large /api/upload bodies directly to disk instead of buffering in RAM.
                    if state.method == "POST" && state.path == "/api/upload" && !state.isChunked {
                        guard PairingManager.shared.verify(hdrs, method: state.method, path: state.path) else {
                            self.sendJSON(["status": "error", "error": "pairing_required"], statusCode: 403, connection: connection)
                            return
                        }
                        let tempURL = MacFileStorageService.shared.stagingDirectory
                            .appendingPathComponent("http_upload_\(UUID().uuidString).tmp")
                        FileManager.default.createFile(atPath: tempURL.path, contents: nil)
                        do {
                            let fh = try FileHandle(forWritingTo: tempURL)
                            let initialBody = state.data.count > state.bodyStart
                                ? state.data.subdata(in: state.bodyStart..<state.data.count)
                                : Data()
                            if !initialBody.isEmpty {
                                try fh.write(contentsOf: initialBody)
                                state.writtenBodyBytes = Int64(initialBody.count)
                            }
                            state.tempBodyURL = tempURL
                            state.bodyWriteHandle = fh
                            state.streamBodyToDisk = true
                            state.data.removeAll(keepingCapacity: false)
                            state.bodyStart = 0
                        } catch {
                            try? FileManager.default.removeItem(at: tempURL)
                            self.sendJSON(["status": "failed", "error": "Unable to stage upload"], statusCode: 500, connection: connection)
                            return
                        }
                    }

                    state.headersParsed = true

                    if (hdrs["expect"] ?? "").lowercased().contains("100-continue") {
                        connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
                    }
                } else if state.data.count > 65_536 {
                    self.sendJSON(["error": "Headers too large"], statusCode: 400, connection: connection)
                    return
                }
            }

            if state.headersParsed && !state.hasRouted {
                let bufferedBodyCount: Int64 = state.streamBodyToDisk
                    ? state.writtenBodyBytes
                    : Int64(max(0, state.data.count - state.bodyStart))
                if bufferedBodyCount > state.maxAllowedBody {
                    self.cleanupStreamingTemp(state)
                    self.sendJSON(["status": "failed", "error": "Payload exceeds limit"], statusCode: 413, connection: connection)
                    return
                }

                if state.method == "POST"
                    && (state.path == "/api/upload" || state.path == "/api/upload-screenshot")
                    && !state.isChunked
                    && state.contentLength > 65_536 {
                    let receivedBytes = bufferedBodyCount
                    let totalBytes = state.contentLength
                    let isFinished = receivedBytes >= totalBytes
                    let now = Date()
                    if !state.reportedIncomingProgress || isFinished || now.timeIntervalSince(state.lastProgressEmit) >= 0.08 {
                        state.reportedIncomingProgress = true
                        state.lastProgressEmit = now
                        let hdrName = state.headers["x-clipshare-file-name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let hdrSender = state.headers["x-clipshare-sender-name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                        let title = (hdrName?.isEmpty == false ? hdrName : nil)
                            ?? (state.path == "/api/upload-screenshot" ? "Incoming Screenshot" : "Incoming File")
                        let sender = (hdrSender?.isEmpty == false ? hdrSender : nil) ?? "Network Peer"
                        let tid = state.transferProgressId
                        DispatchQueue.main.async {
                            self.onIncomingTransferProgress?(tid, title, sender, min(receivedBytes, totalBytes), totalBytes, isFinished)
                        }
                    }
                }

                if state.streamBodyToDisk {
                    if state.writtenBodyBytes >= state.contentLength, let tempURL = state.tempBodyURL {
                        try? state.bodyWriteHandle?.close()
                        state.bodyWriteHandle = nil
                        state.tempBodyURL = nil
                        state.hasRouted = true
                        self.handleDiskBackedUpload(
                            headers: state.headers,
                            tempBodyURL: tempURL,
                            connection: connection
                        )
                        return
                    }
                } else if state.isChunked {
                    let rawBody = state.data.subdata(in: state.bodyStart..<state.data.count)
                    if let decoded = self.decodeChunkedBodyIfComplete(rawBody) {
                        state.hasRouted = true
                        self.routeRequest(method: state.method, path: state.path, queryParams: state.queryParams, headers: state.headers, body: decoded, connection: connection)
                        return
                    }
                } else if Int64(state.data.count) >= Int64(state.bodyStart) + state.contentLength {
                    state.hasRouted = true
                    let endIdx = state.bodyStart + Int(state.contentLength)
                    let body = state.contentLength > 0
                        ? state.data.subdata(in: state.bodyStart..<endIdx)
                        : Data()
                    self.routeRequest(method: state.method, path: state.path, queryParams: state.queryParams, headers: state.headers, body: body, connection: connection)
                    return
                }
            }

            if isComplete || error != nil {
                if !state.hasRouted {
                    self.cleanupStreamingTemp(state)
                }
                if state.reportedIncomingProgress && !state.hasRouted {
                    let tid = state.transferProgressId
                    let totalBytes = max(Int64(1), state.contentLength)
                    DispatchQueue.main.async {
                        self.onIncomingTransferProgress?(tid, "Receiving File", "Network Peer", totalBytes, totalBytes, true)
                    }
                }
                connection.cancel()
                return
            }

            self.receiveHTTPRequest(connection: connection, state: state)
        }
    }

    private func decodeChunkedBodyIfComplete(_ data: Data) -> Data? {
        var result = Data()
        var offset = 0
        let crlf = Data("\r\n".utf8)

        while offset < data.count {
            guard let lineEnd = data.range(of: crlf, in: offset..<data.count) else { return nil }
            let sizeData = data.subdata(in: offset..<lineEnd.lowerBound)
            guard let sizeStr = String(data: sizeData, encoding: .ascii) else { return nil }
            let hex = sizeStr.split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let chunkSize = Int(hex, radix: 16) else { return nil }

            offset = lineEnd.upperBound
            if chunkSize == 0 {
                guard data.count >= offset + 2 else { return nil }
                return result
            }
            guard data.count >= offset + chunkSize + 2 else { return nil }
            result.append(data.subdata(in: offset..<(offset + chunkSize)))
            offset += chunkSize + 2
        }
        return nil
    }

    // MARK: - HTTP Router

    private func remoteHost(_ connection: NWConnection) -> String {
        if case .hostPort(let host, _) = connection.endpoint {
            return String(describing: host).replacingOccurrences(of: "::ffff:", with: "")
        }
        return ""
    }

    private func isLocalhost(_ connection: NWConnection) -> Bool {
        let raw = remoteHost(connection)
        let stripped = raw.split(separator: "%").first.map(String.init) ?? raw
        return stripped == "127.0.0.1" || stripped == "::1" || stripped == "localhost"
    }

    private func isAllowedExtensionOrigin(_ origin: String?) -> Bool {
        guard let origin, !origin.isEmpty else { return true }
        let lower = origin.lowercased()
        return lower.hasPrefix("chrome-extension://")
            || lower.hasPrefix("moz-extension://")
            || lower.hasPrefix("safari-web-extension://")
            || lower.hasPrefix("http://127.0.0.1:")
            || lower.hasPrefix("http://localhost:")
    }

    private func isAuthorizedLocalExtensionRequest(path: String, headers: [String: String], connection: NWConnection) -> Bool {
        let extensionRoutes: Set<String> = ["/api/ping", "/api/media/browser-sessions", "/api/media/browser-commands"]
        guard isLocalhost(connection),
              extensionRoutes.contains(path),
              headers["x-clipshare-extension"] == "1",
              isAllowedExtensionOrigin(headers["origin"]) else {
            return false
        }
        return true
    }

    private func resolvePeerDisplayName(peerId: String, headers: [String: String]) -> String {
        if headers["x-clipshare-group-relay"] != nil,
           let originName = headers["x-clipshare-origin-name"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !originName.isEmpty {
            return originName
        }
        if let active = getActivePeers?().first(where: { $0.id == peerId }) {
            return active.name
        }
        if let saved = PairingManager.shared.peer(for: peerId) {
            return saved.name
        }
        return peerId
    }

    private struct DiskMultipartPart {
        let name: String
        let fileName: String?
        let contentType: String?
        let smallData: Data
        let fileURL: URL?
        let sha256Hex: String
        let byteCount: Int64
    }

    private func handleDiskBackedUpload(headers: [String: String], tempBodyURL: URL, connection: NWConnection) {
        let senderId = headers["x-clipshare-id"] ?? ""
        let targetId = headers["x-clipshare-target-id"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isRelay = headers["x-clipshare-group-relay"] != nil

        if !targetId.isEmpty && targetId != deviceId {
            guard PairingManager.shared.snapshot().role == "admin",
                  targetId != senderId,
                  PairingManager.shared.isTrusted(targetId) else {
                try? FileManager.default.removeItem(at: tempBodyURL)
                sendJSON(["status": "failed", "error": "Invalid group destination"], statusCode: 403, connection: connection)
                return
            }
        }

        Task.detached(priority: .userInitiated) { [weak self] in
            guard let self else {
                try? FileManager.default.removeItem(at: tempBodyURL)
                connection.cancel()
                return
            }
            defer { try? FileManager.default.removeItem(at: tempBodyURL) }

            let parts = self.parseMultipartFromFile(at: tempBodyURL, contentType: headers["content-type"] ?? "")
            defer {
                for p in parts {
                    if let u = p.fileURL { try? FileManager.default.removeItem(at: u) }
                }
            }

            let formTransferId = parts.first(where: { $0.name == "transferId" })
                .flatMap { String(data: $0.smallData, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let headerTransferId = headers["x-clipshare-transfer-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let transferId = (headerTransferId?.isEmpty == false ? headerTransferId : nil)
                ?? (formTransferId?.isEmpty == false ? formTransferId : nil)

            let formSenderName = parts.first(where: { $0.name == "senderName" })
                .flatMap { String(data: $0.smallData, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let headerSenderName = headers["x-clipshare-sender-name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedSenderName = (formSenderName?.isEmpty == false ? formSenderName : nil)
                ?? (headerSenderName?.isEmpty == false ? headerSenderName : nil)
                ?? self.resolvePeerDisplayName(peerId: senderId, headers: headers)

            switch TransferDeduplicationService.shared.tryAcquire(transferId: transferId) {
            case .alreadyProcessing:
                ActivityLogger.shared.log("Rejected duplicate in-flight upload (transferId=\(transferId ?? "none"))", level: .warn)
                self.sendJSON(["status": "saved", "file": "", "duplicate": "true"], connection: connection)
                return
            case .alreadyCompleted(let existingFile):
                ActivityLogger.shared.log("Ignored duplicate completed upload (transferId=\(transferId ?? "none"), file=\(existingFile))", level: .info)
                self.sendJSON(["status": "saved", "file": existingFile, "duplicate": "true"], connection: connection)
                return
            case .proceed:
                break
            }

            let fileParts = parts.filter { $0.fileName != nil && $0.fileURL != nil }
            guard !fileParts.isEmpty else {
                TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "No file received")
                DispatchQueue.main.async {
                    self.onIncomingFileFailed?("unknown", "No file payload received.")
                }
                self.sendJSON(["status": "failed", "error": "No file received"], statusCode: 400, connection: connection)
                return
            }

            let expectedHash = headers["x-clipshare-sha256"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            if !targetId.isEmpty && targetId != self.deviceId {
                guard let part = fileParts.first, let partURL = part.fileURL else {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "No file received")
                    self.sendJSON(["status": "failed", "error": "No file received"], statusCode: 400, connection: connection)
                    return
                }
                if let expectedHash, !expectedHash.isEmpty, part.sha256Hex != expectedHash {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "File checksum mismatch")
                    self.sendJSON(["status": "failed", "error": "File checksum verification failed"], statusCode: 422, connection: connection)
                    return
                }
                guard let targetPeer = (self.getActivePeers?() ?? []).first(where: { $0.id == targetId && PairingManager.shared.isTrusted($0.id) }) else {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "Target offline")
                    self.sendJSON(["status": "failed", "error": "Target device is offline"], statusCode: 502, connection: connection)
                    return
                }
                let tid = transferId ?? UUID().uuidString
                let ok = await self.relayUploadFile(
                    at: partURL,
                    fileName: FileValidationService.shared.sanitizeFileName(part.fileName ?? "clipshare_file"),
                    mimeType: part.contentType ?? "application/octet-stream",
                    senderName: resolvedSenderName,
                    contentHash: "",
                    transferId: tid,
                    screenshot: false,
                    to: targetPeer
                )
                if ok {
                    TransferDeduplicationService.shared.markCompleted(transferId: transferId, fileName: part.fileName ?? "")
                    self.sendJSON(["status": "saved", "relayed": true], connection: connection)
                } else {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "Relay failed")
                    self.sendJSON(["status": "failed"], statusCode: 502, connection: connection)
                }
                return
            }

            var savedNames: [String] = []
            var savedFilesForRelay: [(url: URL, name: String, mime: String)] = []
            var lastErr = "Unable to save file."

            for part in fileParts {
                guard let partURL = part.fileURL else { continue }
                if let expectedHash, !expectedHash.isEmpty, part.sha256Hex != expectedHash {
                    lastErr = "File checksum verification failed"
                    ActivityLogger.shared.log("Rejected upload due to SHA-256 mismatch", level: .error)
                    continue
                }
                let rawName = part.fileName ?? "clipshare_received_file"
                switch FileValidationService.shared.validateFile(
                    at: partURL,
                    originalFileName: rawName,
                    declaredContentType: part.contentType,
                    allowAnyNonEmptyDocument: true
                ) {
                case .failure(let err):
                    lastErr = err.localizedDescription
                    ActivityLogger.shared.log("Rejected incoming file \"\(rawName)\": \(lastErr)", level: .error)
                    DispatchQueue.main.async {
                        self.onIncomingFileFailed?(rawName, lastErr)
                    }
                case .success(let validated):
                    do {
                        let destURL = try MacFileStorageService.shared.saveIncomingFile(
                            fromTempURL: partURL,
                            desiredName: validated.sanitizedFileName
                        )
                        let attrs = try FileManager.default.attributesOfItem(atPath: destURL.path)
                        let diskSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                        guard diskSize == part.byteCount, diskSize > 0 else {
                            throw NSError(domain: "ClipShare", code: -1, userInfo: [NSLocalizedDescriptionKey: "Disk write verification failed"])
                        }

                        savedNames.append(destURL.lastPathComponent)
                        savedFilesForRelay.append((destURL, destURL.lastPathComponent, validated.mimeType))
                        let record = FileTransferRecord(
                            id: UUID(),
                            fileName: destURL.lastPathComponent,
                            direction: .received,
                            peerName: resolvedSenderName,
                            localPath: destURL.path,
                            kind: validated.kind,
                            mimeType: validated.mimeType,
                            byteCount: diskSize,
                            timestamp: Date(),
                            status: .completed,
                            statusMessage: "Saved in \(destURL.deletingLastPathComponent().lastPathComponent)"
                        )
                        ActivityLogger.shared.log("Received \"\(record.fileName)\" (\(diskSize) bytes, transferId=\(transferId ?? "legacy")) saved to \(destURL.path)", level: .success)
                        DispatchQueue.main.async {
                            self.onIncomingFileSaved?(record)
                        }
                    } catch {
                        lastErr = error.localizedDescription
                        ActivityLogger.shared.log("Failed saving \"\(validated.sanitizedFileName)\": \(lastErr)", level: .error)
                        DispatchQueue.main.async {
                            self.onIncomingFileFailed?(validated.sanitizedFileName, lastErr)
                        }
                    }
                }
            }

            if !savedNames.isEmpty {
                TransferDeduplicationService.shared.markCompleted(transferId: transferId, fileName: savedNames.first ?? "")
                if !isRelay && targetId.isEmpty && PairingManager.shared.snapshot().role == "admin" && !senderId.isEmpty {
                    let targets = PairingManager.shared.trustedPeers(self.getActivePeers?() ?? []).filter { $0.id != senderId }
                    let tid = transferId ?? UUID().uuidString
                    for item in savedFilesForRelay {
                        for peer in targets {
                            Task {
                                _ = await self.relayUploadFile(
                                    at: item.url,
                                    fileName: item.name,
                                    mimeType: item.mime,
                                    senderName: resolvedSenderName,
                                    contentHash: "",
                                    transferId: tid,
                                    screenshot: false,
                                    to: peer
                                )
                            }
                        }
                    }
                }
                self.sendJSON([
                    "status": "saved",
                    "file": savedNames.first ?? "",
                    "filesList": savedNames.joined(separator: ","),
                    "count": "\(savedNames.count)"
                ], connection: connection)
            } else {
                TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: lastErr)
                self.sendJSON(["status": "failed", "error": lastErr], statusCode: 422, connection: connection)
            }
        }
    }

    private func parseMultipartFromFile(at fileURL: URL, contentType: String) -> [DiskMultipartPart] {
        guard let boundaryRange = contentType.range(of: "boundary=", options: .caseInsensitive) else { return [] }
        var boundary = String(contentType[boundaryRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if let semi = boundary.firstIndex(of: ";") {
            boundary = String(boundary[..<semi]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if boundary.hasPrefix("\"") && boundary.hasSuffix("\"") && boundary.count >= 2 {
            boundary = String(boundary.dropFirst().dropLast())
        }
        guard !boundary.isEmpty, let fh = try? FileHandle(forReadingFrom: fileURL) else { return [] }
        defer { try? fh.close() }

        let startBoundary = Data("--\(boundary)".utf8)
        let needleCRLF = Data("\r\n--\(boundary)".utf8)
        let needleLF = Data("\n--\(boundary)".utf8)
        let sepCRLF = Data("\r\n\r\n".utf8)
        let sepLF = Data("\n\n".utf8)
        let dashDash = Data("--".utf8)
        let crlf = Data("\r\n".utf8)
        let lf = Data("\n".utf8)

        var buffer = Data()
        var eof = false
        func fillAtLeast(_ minBytes: Int) {
            while buffer.count < minBytes && !eof {
                let chunk = (try? fh.read(upToCount: 1_048_576)) ?? Data()
                if chunk.isEmpty {
                    eof = true
                } else {
                    buffer.append(chunk)
                }
            }
        }

        fillAtLeast(startBoundary.count + 4)
        guard let firstRange = buffer.range(of: startBoundary) else { return [] }
        buffer = Data(buffer[firstRange.upperBound...])

        var results: [DiskMultipartPart] = []
        while true {
            fillAtLeast(4)
            if buffer.prefix(2) == dashDash { break }
            if buffer.prefix(2) == crlf {
                buffer = Data(buffer.dropFirst(2))
            } else if buffer.prefix(1) == lf {
                buffer = Data(buffer.dropFirst(1))
            }

            fillAtLeast(8192)
            var headerSep = buffer.range(of: sepCRLF) ?? buffer.range(of: sepLF)
            if headerSep == nil && !eof {
                fillAtLeast(65_536)
                headerSep = buffer.range(of: sepCRLF) ?? buffer.range(of: sepLF)
            }
            guard let sep = headerSep,
                  let hdrStr = String(data: buffer[..<sep.lowerBound], encoding: .utf8) else {
                break
            }
            let name = extractAttr("name", in: hdrStr) ?? ""
            let fileName = extractAttr("filename", in: hdrStr)
            let partCT = extractHeaderValue("content-type", in: hdrStr)
            buffer = Data(buffer[sep.upperBound...])

            var partTempURL: URL?
            var outHandle: FileHandle?
            var hasher = SHA256()
            var smallData = Data()
            var byteCount: Int64 = 0

            if fileName != nil {
                let u = MacFileStorageService.shared.stagingDirectory
                    .appendingPathComponent("part_\(UUID().uuidString).tmp")
                FileManager.default.createFile(atPath: u.path, contents: nil)
                guard let h = try? FileHandle(forWritingTo: u) else { break }
                partTempURL = u
                outHandle = h
            }

            var partDone = false
            while !partDone {
                if buffer.count < 1_048_576 && !eof {
                    let chunk = (try? fh.read(upToCount: 1_048_576)) ?? Data()
                    if chunk.isEmpty { eof = true } else { buffer.append(chunk) }
                }

                let m1 = buffer.range(of: needleCRLF)
                let m2 = buffer.range(of: needleLF)
                let match: Range<Data.Index>?
                switch (m1, m2) {
                case (let a?, let b?): match = a.lowerBound <= b.lowerBound ? a : b
                case (let a?, nil): match = a
                case (nil, let b?): match = b
                case (nil, nil): match = nil
                }

                if let match {
                    let slice = buffer[..<match.lowerBound]
                    if !slice.isEmpty {
                        if let outHandle {
                            try? outHandle.write(contentsOf: slice)
                            hasher.update(data: slice)
                            byteCount += Int64(slice.count)
                        } else if smallData.count < 1_048_576 {
                            smallData.append(slice)
                            byteCount += Int64(slice.count)
                        }
                    }
                    buffer = Data(buffer[match.upperBound...])
                    partDone = true
                } else {
                    let keepTail = eof ? 0 : (needleCRLF.count - 1)
                    let flushCount = buffer.count - keepTail
                    if flushCount > 0 {
                        let slice = buffer.prefix(flushCount)
                        if let outHandle {
                            try? outHandle.write(contentsOf: slice)
                            hasher.update(data: slice)
                            byteCount += Int64(slice.count)
                        } else if smallData.count < 1_048_576 {
                            smallData.append(slice)
                            byteCount += Int64(slice.count)
                        }
                        buffer = Data(buffer.dropFirst(flushCount))
                    }
                    if eof {
                        partDone = true
                    }
                }
            }

            try? outHandle?.close()
            let shaHex = fileName != nil ? hasher.finalize().map { String(format: "%02x", $0) }.joined() : ""
            results.append(DiskMultipartPart(
                name: name,
                fileName: fileName,
                contentType: partCT,
                smallData: smallData,
                fileURL: partTempURL,
                sha256Hex: shaHex,
                byteCount: byteCount
            ))
            if eof && buffer.isEmpty { break }
        }
        return results
    }

    private func routeRequest(method: String, path: String, queryParams: [String: String], headers: [String: String], body: Data, connection: NWConnection) {
        if method == "OPTIONS" {
            sendCORSPreflight(headers: headers, connection: connection)
            return
        }
        let pairingRoute = path == "/api/pair/request" || path == "/api/pair/accept" || path == "/api/pair/finalize"
        let extensionAllowed = isAuthorizedLocalExtensionRequest(path: path, headers: headers, connection: connection)
        let corsOrigin = extensionAllowed ? (headers["origin"] ?? "*") : nil

        if path != "/api/ping" && !pairingRoute && !extensionAllowed && !PairingManager.shared.verify(headers, method: method, path: path) {
            sendJSON(["status": "error", "error": "pairing_required"], statusCode: 403, connection: connection)
            return
        }

        let senderId = headers["x-clipshare-id"] ?? ""
        let targetId = headers["x-clipshare-target-id"]?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let isRelay = headers["x-clipshare-group-relay"] != nil

        // Generic Admin target forwarding for group-wide operations (media, screen mirror, input, phone mirror, ring)
        let targetRelayableRoutes: Set<String> = [
            "/api/media", "/api/media/control",
            "/api/screen-frame", "/api/screen-info", "/api/input",
            "/api/phone-mirror/frame", "/api/phone-mirror/stop",
            "/api/ring"
        ]
        if !targetId.isEmpty && targetId != deviceId && targetRelayableRoutes.contains(path) {
            forwardTargetedRequest(
                method: method,
                path: path,
                headers: headers,
                body: body,
                senderId: senderId,
                targetId: targetId,
                connection: connection
            )
            return
        }

        switch (method, path) {
        case ("POST", "/api/pair/request"):
            do {
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
                try PairingManager.shared.receiveRequest(json, host: remoteHost(connection))
                sendJSON(["status": "pending_user_approval"], connection: connection)
            } catch { sendJSON(["error": error.localizedDescription], statusCode: 409, connection: connection) }

        case ("POST", "/api/pair/accept"):
            do {
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
                try PairingManager.shared.receiveAccept(json, host: remoteHost(connection))
                sendJSON(["status": "awaiting_code_confirmation"], connection: connection)
            } catch { sendJSON(["error": error.localizedDescription], statusCode: 409, connection: connection) }

        case ("POST", "/api/pair/finalize"):
            do {
                let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] ?? [:]
                try PairingManager.shared.finalize(json["requestId"] as? String ?? "", headers: headers)
                sendJSON(["status": "paired"], connection: connection)
            } catch { sendJSON(["error": error.localizedDescription], statusCode: 403, connection: connection) }

        case ("POST", "/api/pair/revoke"):
            let revokedId = headers["x-clipshare-id"] ?? ""
            PairingManager.shared.receiveRevoke(revokedId)
            MacRemoteSessionService.shared.revoke(peerId: revokedId)
            sendJSON(["status": "revoked"], connection: connection)

        case ("GET", "/api/ping"):
            sendJSON([
                "status": "ok",
                "id": deviceId,
                "name": deviceName,
                "os": "macos",
                "port": Int(port),
                "version": 1
            ], corsOrigin: corsOrigin, connection: connection)

        case ("GET", "/api/devices"):
            let peers = PairingManager.shared.trustedPeers(getActivePeers?() ?? []).map {
                [
                    "id": $0.id,
                    "name": $0.name,
                    "os": $0.os,
                    "address": $0.host,
                    "host": $0.host,
                    "port": $0.port
                ] as [String: Any]
            }
            sendJSONArray(peers, connection: connection)

        case ("GET", "/api/group/devices"):
            let snap = PairingManager.shared.snapshot()
            guard snap.role == "admin" else {
                sendJSON(["error": "Group directory is available from its admin"], statusCode: 409, connection: connection)
                return
            }
            let live = Dictionary(uniqueKeysWithValues: (getActivePeers?() ?? []).map { ($0.id, $0) })
            var members: [[String: Any]] = [[
                "id": deviceId,
                "name": deviceName,
                "os": "macos",
                "online": true
            ]]
            for member in snap.peers {
                let active = live[member.id]
                members.append([
                    "id": member.id,
                    "name": active?.name ?? member.name,
                    "os": active?.os ?? "device",
                    "online": active != nil
                ])
            }
            sendJSONArray(members, connection: connection)

        case ("POST", "/api/clipboard"):
            guard let payload = try? JSONDecoder().decode(ClipboardPayload.self, from: body) else {
                sendJSON(["status": "error"], statusCode: 400, connection: connection)
                return
            }
            guard !payload.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendJSON(["error": "Clipboard text is empty"], statusCode: 400, connection: connection)
                return
            }
            guard payload.senderId == senderId else {
                sendJSON(["error": "sender_mismatch"], statusCode: 403, connection: connection)
                return
            }
            if !payload.senderId.isEmpty && payload.senderId == deviceId {
                ActivityLogger.shared.log("Ignored self-originated clipboard event (senderId=\(payload.senderId))", level: .info)
                sendJSON(["status": "received", "ignored": "self", "bytes": payload.text.utf8.count], connection: connection)
                return
            }
            if !targetId.isEmpty && targetId != deviceId {
                let role = PairingManager.shared.snapshot().role
                let targetPeer = (getActivePeers?() ?? []).first { $0.id == targetId && PairingManager.shared.isTrusted($0.id) }
                guard role == "admin", targetId != payload.senderId, PairingManager.shared.isTrusted(targetId) else {
                    sendJSON(["error": "Invalid group destination"], statusCode: 403, connection: connection)
                    return
                }
                guard let targetPeer else {
                    sendJSON(["error": "Target device is currently offline"], statusCode: 503, connection: connection)
                    return
                }
                Task {
                    let delivered = await self.sendClipboardText(
                        payload.text,
                        to: targetPeer,
                        senderIdOverride: nil,
                        senderNameOverride: payload.senderName,
                        groupRelay: true
                    )
                    if delivered {
                        self.sendJSON(["status": "received", "bytes": payload.text.utf8.count], connection: connection)
                    } else {
                        self.sendJSON(["status": "failed"], statusCode: 502, connection: connection)
                    }
                }
                return
            }

            Task { @MainActor in
                var applied = false
                var ignoredAsEcho = false
                if self.shouldIgnoreIncomingClipboard?(payload) == true {
                    ActivityLogger.shared.log("Ignored echoed self-originated clipboard event from \(payload.senderName) (\(payload.text.count) chars)", level: .info)
                    ignoredAsEcho = true
                } else {
                    let pb = NSPasteboard.general
                    pb.clearContents()
                    applied = pb.setString(payload.text, forType: .string)
                        && pb.string(forType: .string) == payload.text
                    if applied {
                        self.onIncomingClipboard?(payload)
                        ActivityLogger.shared.log("Copied clipboard from \(payload.senderName) (senderId=\(payload.senderId), \(payload.text.utf8.count) bytes)", level: .success)
                    }
                }

                if applied || ignoredAsEcho {
                    if applied && !isRelay && targetId.isEmpty && PairingManager.shared.snapshot().role == "admin" {
                        let targets = PairingManager.shared.trustedPeers(self.getActivePeers?() ?? []).filter { $0.id != payload.senderId }
                        for peer in targets {
                            Task {
                                _ = await self.sendClipboardText(
                                    payload.text,
                                    to: peer,
                                    senderNameOverride: payload.senderName,
                                    groupRelay: true
                                )
                            }
                        }
                    }
                    var result: [String: Any] = ["status": "received", "bytes": payload.text.utf8.count]
                    if ignoredAsEcho { result["ignored"] = "echo" }
                    self.sendJSON(result, connection: connection)
                } else {
                    ActivityLogger.shared.log("Clipboard apply failed for sender \(payload.senderName) (senderId=\(payload.senderId))", level: .error)
                    self.sendJSON(["status": "error", "error": "clipboard_write_failed"], statusCode: 500, connection: connection)
                }
            }

        case ("POST", "/api/upload"):
            if !targetId.isEmpty && targetId != deviceId {
                guard PairingManager.shared.snapshot().role == "admin",
                      targetId != senderId,
                      PairingManager.shared.isTrusted(targetId) else {
                    sendJSON(["status": "failed", "error": "Invalid group destination"], statusCode: 403, connection: connection)
                    return
                }
            }

            let parts = parseMultipart(contentType: headers["content-type"] ?? "", body: body)
            let formTransferId = parts.first(where: { $0.name == "transferId" })
                .flatMap { String(data: $0.data, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let headerTransferId = headers["x-clipshare-transfer-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let transferId = (headerTransferId?.isEmpty == false ? headerTransferId : nil)
                ?? (formTransferId?.isEmpty == false ? formTransferId : nil)

            let formSenderName = parts.first(where: { $0.name == "senderName" })
                .flatMap { String(data: $0.data, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let headerSenderName = headers["x-clipshare-sender-name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedSenderName = (formSenderName?.isEmpty == false ? formSenderName : nil)
                ?? (headerSenderName?.isEmpty == false ? headerSenderName : nil)
                ?? resolvePeerDisplayName(peerId: senderId, headers: headers)

            switch TransferDeduplicationService.shared.tryAcquire(transferId: transferId) {
            case .alreadyProcessing:
                ActivityLogger.shared.log("Rejected duplicate in-flight upload (transferId=\(transferId ?? "none"))", level: .warn)
                sendJSON(["status": "saved", "file": "", "duplicate": "true"], connection: connection)
                return
            case .alreadyCompleted(let existingFile):
                ActivityLogger.shared.log("Ignored duplicate completed upload (transferId=\(transferId ?? "none"), file=\(existingFile))", level: .info)
                sendJSON(["status": "saved", "file": existingFile, "duplicate": "true"], connection: connection)
                return
            case .proceed:
                break
            }

            let fileParts = parts.filter { $0.fileName != nil }
            guard !fileParts.isEmpty else {
                TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "No file received")
                DispatchQueue.main.async {
                    self.onIncomingFileFailed?("unknown", "No file payload received.")
                }
                sendJSON(["status": "failed", "error": "No file received"], statusCode: 400, connection: connection)
                return
            }

            let expectedHash = headers["x-clipshare-sha256"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

            if !targetId.isEmpty && targetId != deviceId {
                guard let part = fileParts.first else {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "No file received")
                    sendJSON(["status": "failed", "error": "No file received"], statusCode: 400, connection: connection)
                    return
                }
                if let expectedHash, !expectedHash.isEmpty, sha256Hex(part.data) != expectedHash {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "File checksum mismatch")
                    sendJSON(["status": "failed", "error": "File checksum verification failed"], statusCode: 422, connection: connection)
                    return
                }
                guard let targetPeer = (getActivePeers?() ?? []).first(where: { $0.id == targetId && PairingManager.shared.isTrusted($0.id) }) else {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "Target offline")
                    sendJSON(["status": "failed", "error": "Target device is offline"], statusCode: 502, connection: connection)
                    return
                }
                let tid = transferId ?? UUID().uuidString
                Task {
                    let ok = await self.relayUploadData(
                        part.data,
                        fileName: FileValidationService.shared.sanitizeFileName(part.fileName ?? "clipshare_file"),
                        mimeType: part.contentType ?? "application/octet-stream",
                        senderName: resolvedSenderName,
                        contentHash: "",
                        transferId: tid,
                        screenshot: false,
                        to: targetPeer
                    )
                    if ok {
                        TransferDeduplicationService.shared.markCompleted(transferId: transferId, fileName: part.fileName ?? "")
                        self.sendJSON(["status": "saved", "relayed": true], connection: connection)
                    } else {
                        TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "Relay failed")
                        self.sendJSON(["status": "failed"], statusCode: 502, connection: connection)
                    }
                }
                return
            }

            var savedNames: [String] = []
            var savedFileDataForRelay: [(url: URL, name: String, mime: String)] = []
            var lastErr = "Unable to save file."

            for part in fileParts {
                if let expectedHash, !expectedHash.isEmpty, sha256Hex(part.data) != expectedHash {
                    lastErr = "File checksum verification failed"
                    ActivityLogger.shared.log("Rejected upload due to SHA-256 mismatch", level: .error)
                    continue
                }
                let rawName = part.fileName ?? "clipshare_received_file"
                switch FileValidationService.shared.validate(
                    data: part.data,
                    originalFileName: rawName,
                    declaredContentType: part.contentType,
                    allowAnyNonEmptyDocument: true
                ) {
                case .failure(let err):
                    lastErr = err.localizedDescription
                    ActivityLogger.shared.log("Rejected incoming file \"\(rawName)\": \(lastErr)", level: .error)
                    DispatchQueue.main.async {
                        self.onIncomingFileFailed?(rawName, lastErr)
                    }

                case .success(let validated):
                    do {
                        let destURL = try MacFileStorageService.shared.saveIncomingFile(
                            data: validated.data,
                            desiredName: validated.sanitizedFileName
                        )
                        let attrs = try FileManager.default.attributesOfItem(atPath: destURL.path)
                        let diskSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                        guard diskSize == Int64(validated.data.count), diskSize > 0 else {
                            throw NSError(domain: "ClipShare", code: -1, userInfo: [NSLocalizedDescriptionKey: "Disk write verification failed"])
                        }

                        savedNames.append(destURL.lastPathComponent)
                        savedFileDataForRelay.append((destURL, destURL.lastPathComponent, validated.mimeType))
                        let record = FileTransferRecord(
                            id: UUID(),
                            fileName: destURL.lastPathComponent,
                            direction: .received,
                            peerName: resolvedSenderName,
                            localPath: destURL.path,
                            kind: validated.kind,
                            mimeType: validated.mimeType,
                            byteCount: diskSize,
                            timestamp: Date(),
                            status: .completed,
                            statusMessage: "Saved in \(destURL.deletingLastPathComponent().lastPathComponent)"
                        )
                        ActivityLogger.shared.log("Received \"\(record.fileName)\" (\(diskSize) bytes, transferId=\(transferId ?? "legacy")) saved to \(destURL.path)", level: .success)
                        DispatchQueue.main.async {
                            self.onIncomingFileSaved?(record)
                        }
                    } catch {
                        lastErr = error.localizedDescription
                        ActivityLogger.shared.log("Failed saving \"\(validated.sanitizedFileName)\": \(lastErr)", level: .error)
                        DispatchQueue.main.async {
                            self.onIncomingFileFailed?(validated.sanitizedFileName, lastErr)
                        }
                    }
                }
            }

            if !savedNames.isEmpty {
                TransferDeduplicationService.shared.markCompleted(transferId: transferId, fileName: savedNames.first ?? "")
                if !isRelay && targetId.isEmpty && PairingManager.shared.snapshot().role == "admin" && !senderId.isEmpty {
                    let targets = PairingManager.shared.trustedPeers(getActivePeers?() ?? []).filter { $0.id != senderId }
                    let tid = transferId ?? UUID().uuidString
                    for item in savedFileDataForRelay {
                        if let data = try? Data(contentsOf: item.url) {
                            for peer in targets {
                                Task {
                                    _ = await self.relayUploadData(
                                        data,
                                        fileName: item.name,
                                        mimeType: item.mime,
                                        senderName: resolvedSenderName,
                                        contentHash: "",
                                        transferId: tid,
                                        screenshot: false,
                                        to: peer
                                    )
                                }
                            }
                        }
                    }
                }
                sendJSON([
                    "status": "saved",
                    "file": savedNames.first ?? "",
                    "filesList": savedNames.joined(separator: ","),
                    "count": "\(savedNames.count)"
                ], connection: connection)
            } else {
                TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: lastErr)
                sendJSON(["status": "failed", "error": lastErr], statusCode: 422, connection: connection)
            }

        case ("POST", "/api/upload-screenshot"):
            if !targetId.isEmpty && targetId != deviceId {
                guard PairingManager.shared.snapshot().role == "admin",
                      targetId != senderId,
                      PairingManager.shared.isTrusted(targetId) else {
                    sendJSON(["status": "failed", "error": "Invalid group destination"], statusCode: 403, connection: connection)
                    return
                }
            }

            let parts = parseMultipart(contentType: headers["content-type"] ?? "", body: body)
            let headerSender = headers["x-clipshare-sender-name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let formSender = parts.first(where: { $0.name == "senderName" })
                .flatMap { String(data: $0.data, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let senderName = (formSender?.isEmpty == false ? formSender : nil)
                ?? (headerSender?.isEmpty == false ? headerSender : nil)
                ?? resolvePeerDisplayName(peerId: senderId, headers: headers)
            let contentHash = parts.first(where: { $0.name == "contentHash" }).flatMap { String(data: $0.data, encoding: .utf8) } ?? ""
            let formTransferId = parts.first(where: { $0.name == "transferId" })
                .flatMap { String(data: $0.data, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let transferId = headers["x-clipshare-transfer-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
                ?? (formTransferId?.isEmpty == false ? formTransferId : nil)

            switch TransferDeduplicationService.shared.tryAcquire(transferId: transferId) {
            case .alreadyProcessing, .alreadyCompleted:
                ActivityLogger.shared.log("Ignored duplicate incoming screenshot (transferId=\(transferId ?? "none"))", level: .info)
                sendJSON(["status": "pending", "duplicate": "true"], connection: connection)
                return
            case .proceed:
                break
            }

            if let filePart = parts.first(where: { $0.fileName != nil }), !filePart.data.isEmpty {
                if let expectedHash = headers["x-clipshare-sha256"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !expectedHash.isEmpty, sha256Hex(filePart.data) != expectedHash {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "Checksum mismatch")
                    sendJSON(["status": "failed", "error": "Screenshot checksum mismatch"], statusCode: 422, connection: connection)
                    return
                }

                let safeName = FileValidationService.shared.sanitizeFileName(filePart.fileName ?? "screenshot_\(Int(Date().timeIntervalSince1970)).png")

                if !targetId.isEmpty && targetId != deviceId {
                    guard let targetPeer = (getActivePeers?() ?? []).first(where: { $0.id == targetId && PairingManager.shared.isTrusted($0.id) }) else {
                        TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "Target offline")
                        sendJSON(["status": "failed", "error": "Target device is offline"], statusCode: 502, connection: connection)
                        return
                    }
                    let tid = transferId ?? UUID().uuidString
                    Task {
                        let ok = await self.relayUploadData(
                            filePart.data,
                            fileName: safeName,
                            mimeType: filePart.contentType ?? "image/png",
                            senderName: senderName,
                            contentHash: contentHash,
                            transferId: tid,
                            screenshot: true,
                            to: targetPeer
                        )
                        if ok {
                            TransferDeduplicationService.shared.markCompleted(transferId: transferId, fileName: safeName)
                            self.sendJSON(["status": "saved", "relayed": true], connection: connection)
                        } else {
                            TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "Relay failed")
                            self.sendJSON(["status": "failed"], statusCode: 502, connection: connection)
                        }
                    }
                    return
                }

                let tempURL = MacFileStorageService.shared.pendingScreenshotsDirectory
                    .appendingPathComponent("pending_\(UUID().uuidString)_\(safeName)")
                do {
                    try filePart.data.write(to: tempURL, options: [.atomic])
                    let pending = PendingScreenshot(
                        originalName: safeName,
                        tempURL: tempURL,
                        senderName: senderName,
                        senderId: senderId,
                        contentHash: contentHash,
                        timestamp: Date()
                    )
                    TransferDeduplicationService.shared.markCompleted(transferId: transferId, fileName: safeName)
                    ActivityLogger.shared.log("Incoming screenshot from \(senderName): \(safeName)", level: .info)
                    DispatchQueue.main.async {
                        self.onIncomingScreenshot?(pending)
                    }
                    if !isRelay && targetId.isEmpty && PairingManager.shared.snapshot().role == "admin" && !senderId.isEmpty {
                        let targets = PairingManager.shared.trustedPeers(getActivePeers?() ?? []).filter { $0.id != senderId }
                        let tid = transferId ?? UUID().uuidString
                        for peer in targets {
                            Task {
                                _ = await self.relayUploadData(
                                    filePart.data,
                                    fileName: safeName,
                                    mimeType: filePart.contentType ?? "image/png",
                                    senderName: senderName,
                                    contentHash: contentHash,
                                    transferId: tid,
                                    screenshot: true,
                                    to: peer
                                )
                            }
                        }
                    }
                    sendJSON(["status": "pending", "id": pending.id.uuidString], connection: connection)
                } catch {
                    TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: error.localizedDescription)
                    sendJSON(["status": "failed"], statusCode: 500, connection: connection)
                }
            } else {
                TransferDeduplicationService.shared.markFailed(transferId: transferId, reason: "Missing screenshot payload")
                sendJSON(["status": "failed"], statusCode: 400, connection: connection)
            }

        case ("POST", "/api/ring"):
            ActivityLogger.shared.log("Ping / Ring received from remote device", level: .info)
            DispatchQueue.main.async {
                NSSound.beep()
                self.onRingRequested?()
            }
            sendJSON(["status": "ringing"], connection: connection)

        case ("GET", "/api/media"):
            Task {
                let m = await MacMediaAndInputService.shared.getMediaState()
                self.sendJSON(self.mediaStatePayload(m), connection: connection)
            }

        case ("POST", "/api/media/control"):
            let jsonObj = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
            let action = jsonObj["action"] as? String ?? ""
            let sessionId = jsonObj["sessionId"] as? String
            let value = (jsonObj["value"] as? NSNumber)?.doubleValue
            let position = (jsonObj["position"] as? NSNumber)?.doubleValue
            Task {
                let updated = await MacMediaAndInputService.shared.controlMedia(
                    action: action,
                    sessionId: sessionId,
                    value: value,
                    position: position
                )
                DispatchQueue.main.async {
                    self.onMediaSessionsUpdated?()
                }
                self.sendJSON([
                    "status": "ok",
                    "media": self.mediaStatePayload(updated)
                ], connection: connection)
            }

        case ("POST", "/api/media/browser-sessions"):
            struct BrowserSessionPush: Decodable {
                let clientId: String
                let browserName: String?
                let sessions: [MediaSessionItem]?
            }
            guard let decoded = try? JSONDecoder().decode(BrowserSessionPush.self, from: body),
                  !decoded.clientId.isEmpty else {
                sendJSON(["error": "Invalid browser session payload"], statusCode: 400, corsOrigin: corsOrigin, connection: connection)
                return
            }
            let pendingCmds = MacMediaAndInputService.shared.updateBrowserSessions(
                clientId: decoded.clientId,
                browserName: decoded.browserName ?? "Browser",
                sessions: decoded.sessions ?? []
            )
            DispatchQueue.main.async {
                self.onMediaSessionsUpdated?()
            }
            sendJSON([
                "ok": true,
                "commands": pendingCmds
            ], corsOrigin: corsOrigin, connection: connection)

        case ("GET", "/api/media/browser-commands"):
            let clientId = queryParams["clientId"] ?? ""
            guard !clientId.isEmpty else {
                sendJSON(["commands": []], corsOrigin: corsOrigin, connection: connection)
                return
            }
            let rawWait = Int(queryParams["waitMs"] ?? "15000") ?? 15000
            let waitMs = min(max(rawWait, 500), 20_000)
            let waiterId = UUID()
            let stateLock = NSLock()
            var finished = false
            let timer = DispatchSource.makeTimerSource(queue: serverQueue)

            let finishWith: ([[String: Any]]) -> Void = { cmds in
                stateLock.lock()
                let already = finished
                if !already { finished = true }
                stateLock.unlock()
                guard !already else { return }
                timer.cancel()
                MacMediaAndInputService.shared.cancelCommandWaiter(clientId: clientId, waiterId: waiterId)
                self.sendJSON(["commands": cmds], corsOrigin: corsOrigin, connection: connection)
            }

            timer.schedule(deadline: .now() + .milliseconds(waitMs))
            timer.setEventHandler {
                finishWith([])
            }
            timer.resume()

            MacMediaAndInputService.shared.registerCommandWaiter(clientId: clientId, waiterId: waiterId) { cmds in
                finishWith(cmds)
            }

        case ("GET", "/api/screen-frame"):
            guard checkRemoteControlConsent(headers: headers, senderId: senderId, connection: connection) else { return }
            Task {
                if let jpeg = await MacMediaAndInputService.shared.captureScreenJPEG() {
                    self.sendBinary(jpeg, contentType: "image/jpeg", connection: connection)
                } else {
                    self.sendJSON(["error": "Screen capture unavailable (grant Screen Recording permission)"], statusCode: 503, connection: connection)
                }
            }

        case ("GET", "/api/screen-info"):
            guard checkRemoteControlConsent(headers: headers, senderId: senderId, connection: connection) else { return }
            let info = MacMediaAndInputService.shared.screenInfo()
            sendJSON([
                "originX": info.originX,
                "originY": info.originY,
                "width": info.width,
                "height": info.height,
                "cursorX": info.cursorX,
                "cursorY": info.cursorY
            ], connection: connection)

        case ("POST", "/api/input"):
            guard checkRemoteControlConsent(headers: headers, senderId: senderId, connection: connection) else { return }
            if let jsonObj = try? JSONSerialization.jsonObject(with: body) as? [String: Any],
               let type = jsonObj["type"] as? String {
                switch type {
                case "move":
                    let dx = (jsonObj["dx"] as? NSNumber)?.intValue ?? 0
                    let dy = (jsonObj["dy"] as? NSNumber)?.intValue ?? 0
                    MacMediaAndInputService.shared.handleInputCommand("move \(dx) \(dy)")
                case "click":
                    let btn = jsonObj["button"] as? String ?? "left"
                    MacMediaAndInputService.shared.handleInputCommand("click \(btn)")
                case "mousedown":
                    let btn = jsonObj["button"] as? String ?? "left"
                    MacMediaAndInputService.shared.handleInputCommand("mdown \(btn)")
                case "mouseup":
                    let btn = jsonObj["button"] as? String ?? "left"
                    MacMediaAndInputService.shared.handleInputCommand("mup \(btn)")
                case "scroll":
                    let dy = (jsonObj["dy"] as? NSNumber)?.intValue ?? 0
                    MacMediaAndInputService.shared.handleInputCommand("scroll \(dy * 120)")
                case "setpos":
                    let x = (jsonObj["x"] as? NSNumber)?.intValue ?? 0
                    let y = (jsonObj["y"] as? NSNumber)?.intValue ?? 0
                    MacMediaAndInputService.shared.handleInputCommand("setpos \(x) \(y)")
                case "setpos_norm":
                    let x = (jsonObj["x"] as? NSNumber)?.intValue ?? 0
                    let y = (jsonObj["y"] as? NSNumber)?.intValue ?? 0
                    MacMediaAndInputService.shared.handleInputCommand("setpos_norm \(x) \(y)")
                case "key":
                    let k = jsonObj["key"] as? String ?? ""
                    MacMediaAndInputService.shared.handleInputCommand("key \(k)")
                default:
                    break
                }
            }
            sendJSON(["status": "ok"], connection: connection)

        case ("POST", "/api/phone-mirror/frame"):
            let effectivePeerId = (headers["x-clipshare-group-relay"] != nil ? headers["x-clipshare-origin-id"] : nil) ?? senderId
            let peerName = resolvePeerDisplayName(peerId: effectivePeerId, headers: headers)
            guard body.count >= 4, body[0] == 0xFF, body[1] == 0xD8 else {
                sendJSON(["error": "JPEG frame required"], statusCode: 400, connection: connection)
                return
            }
            if MacPhoneMirrorStore.shared.acceptFrame(body, peerId: effectivePeerId, peerName: peerName) {
                sendJSON(["status": "ok"], connection: connection)
            } else {
                sendJSON(["error": "Another phone is sharing its screen"], statusCode: 409, connection: connection)
            }

        case ("POST", "/api/phone-mirror/stop"):
            let effectivePeerId = (headers["x-clipshare-group-relay"] != nil ? headers["x-clipshare-origin-id"] : nil) ?? senderId
            MacPhoneMirrorStore.shared.stop(peerId: effectivePeerId)
            sendJSON(["status": "ok"], connection: connection)

        case ("POST", "/api/notifications/event"):
            handleIncomingNotificationEvent(headers: headers, body: body, senderId: senderId, connection: connection)

        case ("POST", "/api/notifications/dismiss"):
            handleIncomingNotificationDismiss(body: body, senderId: senderId, connection: connection)

        case ("POST", "/api/call/action"):
            handleIncomingCallActionProxy(body: body, senderId: senderId, connection: connection)

        default:
            sendJSON(["error": "Not found"], statusCode: 404, connection: connection)
        }
    }

    private func checkRemoteControlConsent(headers: [String: String], senderId: String, connection: NWConnection) -> Bool {
        let requesterId = (headers["x-clipshare-group-relay"] != nil ? headers["x-clipshare-origin-id"] : nil) ?? senderId
        let requesterName = resolvePeerDisplayName(peerId: requesterId, headers: headers)
        switch MacRemoteSessionService.shared.request(peerId: requesterId, name: requesterName) {
        case .allowed:
            return true
        case .pending:
            sendJSON(["error": "remote_control_approval_required"], statusCode: 403, connection: connection)
            return false
        case .denied:
            sendJSON(["error": "remote_control_denied"], statusCode: 403, connection: connection)
            return false
        }
    }

    private func forwardTargetedRequest(
        method: String,
        path: String,
        headers: [String: String],
        body: Data,
        senderId: String,
        targetId: String,
        connection: NWConnection
    ) {
        let snap = PairingManager.shared.snapshot()
        guard snap.role == "admin",
              targetId != senderId,
              PairingManager.shared.isTrusted(senderId),
              PairingManager.shared.isTrusted(targetId) else {
            sendJSON(["error": "Invalid group destination"], statusCode: 403, connection: connection)
            return
        }
        guard let targetPeer = (getActivePeers?() ?? []).first(where: { $0.id == targetId }) else {
            sendJSON(["error": "Target device is currently offline"], statusCode: 503, connection: connection)
            return
        }
        let host = formatURLHost(targetPeer.host)
        guard let url = URL(string: "http://\(host):\(targetPeer.port)\(path)") else {
            sendJSON(["error": "Invalid target address"], statusCode: 502, connection: connection)
            return
        }
        var req = URLRequest(url: url)
        req.httpMethod = method
        req.timeoutInterval = 4.5
        if let ct = headers["content-type"] { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        if !body.isEmpty { req.httpBody = body }
        req.setValue(deviceId, forHTTPHeaderField: "X-ClipShare-Group-Relay")
        req.setValue(senderId, forHTTPHeaderField: "X-ClipShare-Origin-Id")
        req.setValue(resolvePeerDisplayName(peerId: senderId, headers: headers), forHTTPHeaderField: "X-ClipShare-Origin-Name")
        guard PairingManager.shared.authorize(&req, peerId: targetPeer.id) else {
            sendJSON(["error": "Target authorization failed"], statusCode: 403, connection: connection)
            return
        }
        Task {
            do {
                let (data, response) = try await self.quickSession.data(for: req)
                let status = (response as? HTTPURLResponse)?.statusCode ?? 502
                let ct = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type") ?? "application/json"
                self.sendBinary(data, contentType: ct, statusCode: status, connection: connection)
            } catch {
                self.sendJSON(["error": error.localizedDescription], statusCode: 502, connection: connection)
            }
        }
    }

    // MARK: - Notification Sync & Remote Call Control Handlers

    private func handleIncomingNotificationEvent(headers: [String: String], body: Data, senderId: String, connection: NWConnection) {
        let contentSig = headers["x-clipshare-content-signature"] ?? ""
        guard PairingManager.shared.verifyPayload(peerId: senderId, signature: contentSig, payload: body) else {
            sendJSON(["error": "Notification content proof is invalid"], statusCode: 403, connection: connection)
            return
        }
        guard let event = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            sendJSON(["error": "Invalid notification event"], statusCode: 400, connection: connection)
            return
        }
        let originId = (event["originDeviceId"] as? String) ?? ""
        let notificationId = (event["notificationId"] as? String) ?? ""
        let rawAction = (event["action"] as? String) ?? ""
        let action: String
        switch rawAction {
        case "remove", "dismiss", "upsert": action = rawAction
        default: action = ""
        }
        let appIcon = (event["appIcon"] as? String) ?? ""
        let message = (event["message"] as? String) ?? ""
        let title = (event["title"] as? String) ?? ""
        let appName = (event["appName"] as? String) ?? ""

        guard !originId.isEmpty, !notificationId.isEmpty, notificationId.count <= 96, !action.isEmpty,
              appIcon.count <= 110_000, message.count <= 4000, title.count <= 300, appName.count <= 120 else {
            sendJSON(["error": "Invalid notification event"], statusCode: 400, connection: connection)
            return
        }

        let snap = PairingManager.shared.snapshot()
        if snap.role == "admin" && (originId != senderId || !PairingManager.shared.isTrusted(originId)) {
            sendJSON(["error": "Only the notification source may submit events to the group admin"], statusCode: 403, connection: connection)
            return
        }
        if snap.role != "admin" && senderId != snap.adminId {
            sendJSON(["error": "Notification relay is not the trusted group admin"], statusCode: 403, connection: connection)
            return
        }

        let revision = (event["revision"] as? NSNumber)?.int64Value
            ?? (event["timestamp"] as? NSNumber)?.int64Value
            ?? Int64(Date().timeIntervalSince1970 * 1000)
        let key = "\(originId):\(notificationId)"
        guard MacNotificationSyncStore.shared.acceptOrder(key: key, revision: revision) else {
            sendJSON(["status": "already-accepted"], connection: connection)
            return
        }

        let rawTargets = (event["targetIds"] as? [Any])?.compactMap { $0 as? String }.filter { !$0.isEmpty } ?? []
        let targets = Set(rawTargets)
        let deliverLocally = targets.isEmpty || targets.contains(deviceId)
        let sourceName = String(((event["originDeviceName"] as? String) ?? resolvePeerDisplayName(peerId: originId, headers: headers)).prefix(100))

        if deliverLocally {
            if action == "remove" || action == "dismiss" {
                MacNotificationSyncStore.shared.remove(key: key)
                DispatchQueue.main.async {
                    MacNotificationService.shared.removeMirroredNotification(key: key)
                    self.onMirroredNotificationRemoved?(key)
                }
            } else {
                let rawActions = (event["callActions"] as? [[String: Any]]) ?? []
                let allowedActionIds: Set<String> = ["answer", "decline", "mute", "unmute", "end"]
                let callActions = rawActions.compactMap { dict -> MirroredCallAction? in
                    guard let aid = dict["id"] as? String, allowedActionIds.contains(aid) else { return nil }
                    let lbl = String(((dict["label"] as? String) ?? aid).prefix(24))
                    return MirroredCallAction(id: aid, label: lbl)
                }
                let isCall = (event["callNotification"] as? Bool) == true
                let rawCallPhase = ((event["callPhase"] as? String) ?? "connecting").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                let callPhase: String
                switch rawCallPhase {
                case "incoming", "ringing": callPhase = "incoming"
                case "outgoing", "dialing", "placing": callPhase = "outgoing"
                case "active", "connected", "talking": callPhase = "active"
                case "ended", "disconnected", "missed", "declined": callPhase = "ended"
                default: callPhase = "connecting"
                }
                let callStartedAt = (event["callStartedAt"] as? NSNumber)?.int64Value
                    ?? (event["callStartedAtMs"] as? NSNumber)?.int64Value ?? 0
                let callDisplayName = String(((event["callDisplayName"] as? String) ?? "").prefix(100))
                let timestampMs = (event["timestamp"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000)

                let item = MirroredNotificationItem(
                    key: key,
                    notificationId: notificationId,
                    sourceId: originId,
                    sourceName: sourceName,
                    packageName: (event["packageName"] as? String) ?? "",
                    appName: appName,
                    title: title,
                    message: message,
                    timestampMs: timestampMs,
                    revision: revision,
                    appIconBase64: appIcon,
                    callNotification: isCall,
                    callPhase: callPhase,
                    callStartedAtMs: callPhase == "active" ? callStartedAt : 0,
                    callDisplayName: callDisplayName,
                    callActions: isCall ? callActions : [],
                    isRead: false
                )
                MacNotificationSyncStore.shared.upsert(item)
                DispatchQueue.main.async {
                    MacNotificationService.shared.notifyMirrored(item)
                    self.onMirroredNotificationReceived?(item)
                }
            }
        }

        Task {
            var relayed = 0
            if snap.role == "admin" {
                var relayDict = event
                if action == "dismiss" { relayDict["action"] = "remove" }
                relayDict["targetIds"] = Array(targets)
                if let relayData = try? JSONSerialization.data(withJSONObject: relayDict) {
                    relayed = await self.relayNotificationEvent(
                        relayData,
                        originId: originId,
                        notificationId: notificationId,
                        targets: targets
                    )
                }
            }
            self.sendJSON(["status": "accepted", "deliveredLocally": deliverLocally, "relayed": relayed], connection: connection)
        }
    }

    private func handleIncomingNotificationDismiss(body: Data, senderId: String, connection: NWConnection) {
        let json = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
        let rawKey = (json["key"] as? String) ?? ""
        let srcId = (json["sourceId"] as? String) ?? ""
        let notifId = (json["notificationId"] as? String) ?? ""
        let key = !rawKey.isEmpty ? rawKey : (!srcId.isEmpty && !notifId.isEmpty ? "\(srcId):\(notifId)" : "")
        guard !key.isEmpty else {
            sendJSON(["error": "Notification key required"], statusCode: 400, connection: connection)
            return
        }
        guard let item = MacNotificationSyncStore.shared.remove(key: key) else {
            sendJSON(["error": "Notification not found"], statusCode: 404, connection: connection)
            return
        }
        DispatchQueue.main.async {
            MacNotificationService.shared.removeMirroredNotification(key: key)
            self.onMirroredNotificationRemoved?(key)
        }
        Task {
            let sourceReached = await self.propagateNotificationDismiss(item: item, excludingPeerId: senderId)
            self.sendJSON(["status": "dismissed", "sourceReached": sourceReached], connection: connection)
        }
    }

    private func handleIncomingCallActionProxy(body: Data, senderId: String, connection: NWConnection) {
        let json = (try? JSONSerialization.jsonObject(with: body) as? [String: Any]) ?? [:]
        let sourceId = (json["sourceId"] as? String) ?? ""
        let notificationId = (json["notificationId"] as? String) ?? ""
        let action = (json["action"] as? String) ?? ""
        let allowed: Set<String> = ["answer", "decline", "mute", "unmute", "end"]
        guard !sourceId.isEmpty, sourceId.count <= 128, !notificationId.isEmpty, notificationId.count <= 96, allowed.contains(action) else {
            sendJSON(["error": "Invalid call action"], statusCode: 400, connection: connection)
            return
        }
        guard PairingManager.shared.snapshot().role == "admin", PairingManager.shared.isTrusted(senderId) else {
            sendJSON(["error": "Call proxy is only available from the group admin"], statusCode: 403, connection: connection)
            return
        }
        Task {
            let (ok, errText) = await self.sendCallAction(sourceId: sourceId, notificationId: notificationId, action: action)
            if ok {
                self.sendJSON(["status": "action_sent", "action": action], connection: connection)
            } else {
                self.sendJSON(["error": errText ?? "Phone could not perform this call action"], statusCode: 502, connection: connection)
            }
        }
    }

    private func relayNotificationEvent(_ eventData: Data, originId: String, notificationId: String, targets: Set<String>) async -> Int {
        let snap = PairingManager.shared.snapshot()
        guard snap.role == "admin" else { return 0 }
        let livePeers = Dictionary(uniqueKeysWithValues: (getActivePeers?() ?? []).map { ($0.id, $0) })
        let recipients = snap.peers.filter { $0.id != originId && (targets.isEmpty || targets.contains($0.id)) }
        var delivered = 0
        for trusted in recipients {
            if let peer = livePeers[trusted.id], await postNotificationEvent(eventData, to: peer) {
                delivered += 1
            } else {
                MacNotificationSyncStore.shared.enqueueRelay(
                    targetId: trusted.id,
                    originDeviceId: originId,
                    notificationId: notificationId,
                    eventData: eventData
                )
            }
        }
        return delivered
    }

    private func flushNotificationRelayQueue() async {
        let snap = PairingManager.shared.snapshot()
        guard snap.role == "admin" else {
            MacNotificationSyncStore.shared.clearRelayQueue()
            return
        }
        let livePeers = Dictionary(uniqueKeysWithValues: (getActivePeers?() ?? []).map { ($0.id, $0) })
        for item in MacNotificationSyncStore.shared.listRelayQueue() {
            guard PairingManager.shared.isTrusted(item.targetId) else {
                MacNotificationSyncStore.shared.removeRelay(targetId: item.targetId, originDeviceId: item.originDeviceId, notificationId: item.notificationId)
                continue
            }
            if let peer = livePeers[item.targetId],
               let data = item.eventJSON.data(using: .utf8),
               await postNotificationEvent(data, to: peer) {
                MacNotificationSyncStore.shared.removeRelay(targetId: item.targetId, originDeviceId: item.originDeviceId, notificationId: item.notificationId)
            }
        }
    }

    func postNotificationEvent(_ eventData: Data, to peer: DevicePeer) async -> Bool {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/notifications/event"),
              let contentSig = PairingManager.shared.signPayload(peerId: peer.id, payload: eventData) else {
            return false
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 4.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(contentSig, forHTTPHeaderField: "X-ClipShare-Content-Signature")
        req.httpBody = eventData
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }
        do {
            let (_, response) = try await quickSession.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200...299).contains(code)
        } catch {
            return false
        }
    }

    @discardableResult
    func propagateNotificationDismiss(item: MirroredNotificationItem, excludingPeerId: String? = nil) async -> Bool {
        let snap = PairingManager.shared.snapshot()
        let activePeers = getActivePeers?() ?? []

        if snap.role == "member", let adminId = snap.adminId,
           let adminPeer = activePeers.first(where: { $0.id == adminId }) {
            guard let url = URL(string: "http://\(formatURLHost(adminPeer.host)):\(adminPeer.port)/api/notifications/dismiss") else { return false }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 4.5
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "key": item.key,
                "sourceId": item.sourceId,
                "notificationId": item.notificationId
            ])
            guard PairingManager.shared.authorize(&req, peerId: adminPeer.id) else { return false }
            let code = (try? await quickSession.data(for: req).1 as? HTTPURLResponse)?.statusCode ?? 0
            return (200...299).contains(code)
        }

        let dismissDict: [String: Any] = [
            "action": "dismiss",
            "notificationId": item.notificationId,
            "originDeviceId": item.sourceId,
            "originDeviceName": item.sourceName,
            "targetIds": [],
            "timestamp": Int64(Date().timeIntervalSince1970 * 1000)
        ]
        var sourceReached = false
        if PairingManager.shared.isTrusted(item.sourceId),
           let data = try? JSONSerialization.data(withJSONObject: dismissDict) {
            if let source = activePeers.first(where: { $0.id == item.sourceId }) {
                sourceReached = await postNotificationEvent(data, to: source)
            }
            if !sourceReached && snap.role == "admin" {
                MacNotificationSyncStore.shared.enqueueRelay(
                    targetId: item.sourceId,
                    originDeviceId: item.sourceId,
                    notificationId: item.notificationId,
                    eventData: data
                )
            }
        }
        if snap.role == "admin" {
            var removeDict = dismissDict
            removeDict["action"] = "remove"
            if let removeData = try? JSONSerialization.data(withJSONObject: removeDict) {
                for peer in PairingManager.shared.trustedPeers(activePeers) where peer.id != item.sourceId && peer.id != excludingPeerId {
                    _ = await postNotificationEvent(removeData, to: peer)
                }
            }
        }
        return sourceReached
    }

    func sendCallAction(sourceId: String, notificationId: String, action: String) async -> (Bool, String?) {
        let snap = PairingManager.shared.snapshot()
        let activePeers = getActivePeers?() ?? []

        // If this Mac is a group member and the phone is a sibling member, proxy via Admin
        if snap.role == "member", let adminId = snap.adminId, sourceId != adminId {
            guard let adminPeer = activePeers.first(where: { $0.id == adminId }) else {
                return (false, "Group admin is currently offline")
            }
            guard let url = URL(string: "http://\(formatURLHost(adminPeer.host)):\(adminPeer.port)/api/call/action") else {
                return (false, "Invalid admin URL")
            }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.timeoutInterval = 4.5
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try? JSONSerialization.data(withJSONObject: [
                "sourceId": sourceId,
                "notificationId": notificationId,
                "action": action
            ])
            guard PairingManager.shared.authorize(&req, peerId: adminPeer.id) else {
                return (false, "Admin authorization failed")
            }
            do {
                let (data, response) = try await quickSession.data(for: req)
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                if (200...299).contains(code) { return (true, nil) }
                let err = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
                return (false, err ?? "Call action failed (\(code))")
            } catch {
                return (false, error.localizedDescription)
            }
        }

        guard PairingManager.shared.isTrusted(sourceId) else {
            return (false, "Call source is no longer trusted")
        }
        guard let phone = activePeers.first(where: { $0.id == sourceId }) else {
            return (false, "The phone is currently offline")
        }
        guard let url = URL(string: "http://\(formatURLHost(phone.host)):\(phone.port)/api/call/action") else {
            return (false, "Invalid phone URL")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 4.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "notificationId": notificationId,
            "action": action
        ])
        guard PairingManager.shared.authorize(&req, peerId: phone.id) else {
            return (false, "Authorization failed")
        }
        do {
            let (data, response) = try await quickSession.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) { return (true, nil) }
            let err = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
            return (false, err ?? "Phone could not perform this call action")
        } catch {
            return (false, error.localizedDescription)
        }
    }

    func sendCallCallback(sourceId: String, displayName: String, phoneNumber: String, callKind: CallSourceKind) async -> (ok: Bool, statusCode: Int, error: String?) {
        let snap = PairingManager.shared.snapshot()
        let activePeers = getActivePeers?() ?? []

        let destinationPeer: DevicePeer?
        let isRelayed: Bool
        if snap.role == "member", let adminId = snap.adminId, sourceId != adminId {
            destinationPeer = activePeers.first(where: { $0.id == adminId })
            isRelayed = true
            guard destinationPeer != nil else {
                return (false, 503, "Group admin is currently offline")
            }
        } else {
            guard PairingManager.shared.isTrusted(sourceId) else {
                return (false, 403, "Phone is no longer trusted")
            }
            destinationPeer = activePeers.first(where: { $0.id == sourceId })
            isRelayed = false
            guard destinationPeer != nil else {
                return (false, 503, "Phone is currently offline")
            }
        }

        guard let peer = destinationPeer,
              let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/call/callback") else {
            return (false, 0, "Invalid phone address")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 4.5
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if isRelayed {
            req.setValue(sourceId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: [
            "displayName": displayName,
            "phoneNumber": phoneNumber,
            "callKind": callKind.rawValue
        ])
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else {
            return (false, 403, "Authorization failed")
        }
        do {
            let (data, response) = try await quickSession.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            if (200...299).contains(code) { return (true, code, nil) }
            let err = ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["error"] as? String
            return (false, code, err ?? "Phone returned status \(code)")
        } catch {
            return (false, 0, error.localizedDescription)
        }
    }

    func fetchGroupDevices(admin: DevicePeer) async -> [GroupDeviceInfo] {
        guard let url = URL(string: "http://\(formatURLHost(admin.host)):\(admin.port)/api/group/devices") else { return [] }
        var req = URLRequest(url: url)
        req.timeoutInterval = 2.5
        guard PairingManager.shared.authorize(&req, peerId: admin.id) else { return [] }
        do {
            let (data, response) = try await quickSession.data(for: req)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            return (try? JSONDecoder().decode([GroupDeviceInfo].self, from: data)) ?? []
        } catch {
            return []
        }
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - HTTP Response Helpers

    private func mediaStatePayload(_ m: MediaState) -> [String: Any] {
        let serializedSessions: [[String: Any]] = m.sessions.map { s in
            [
                "sessionId": s.sessionId,
                "sourceType": s.sourceType,
                "browserOrApp": s.browserOrApp,
                "siteName": s.siteName,
                "title": s.title,
                "artist": s.artist,
                "status": s.status,
                "playing": s.playing,
                "buffering": s.buffering,
                "currentTime": s.currentTime,
                "duration": s.duration,
                "volume": s.volume,
                "muted": s.muted,
                "artworkUrl": s.artworkUrl,
                "tabUrl": s.tabUrl,
                "isActiveTab": s.isActiveTab,
                "canSeek": s.canSeek,
                "canControlVolume": s.canControlVolume,
                "canNextPrev": s.canNextPrev,
                "updatedAtMs": s.updatedAtMs
            ]
        }
        return [
            "hasMedia": m.hasMedia,
            "playing": m.playing,
            "buffering": m.buffering,
            "status": m.status,
            "title": m.title,
            "artist": m.artist,
            "app": m.app,
            "siteName": m.siteName,
            "sessionId": m.sessionId,
            "sourceType": m.sourceType,
            "currentTime": m.currentTime,
            "duration": m.duration,
            "volume": m.volume,
            "muted": m.muted,
            "artworkUrl": m.artworkUrl,
            "tabUrl": m.tabUrl,
            "canSeek": m.canSeek,
            "canControlVolume": m.canControlVolume,
            "canNextPrev": m.canNextPrev,
            "extensionConnected": m.extensionConnected,
            "sessions": serializedSessions
        ]
    }

    private func sendCORSPreflight(headers: [String: String], connection: NWConnection) {
        let origin = headers["origin"]
        let allowOrigin = isAllowedExtensionOrigin(origin) ? (origin ?? "*") : "null"
        let headersList = [
            "HTTP/1.1 204 No Content",
            "Access-Control-Allow-Origin: \(allowOrigin)",
            "Vary: Origin",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type, X-ClipShare-Extension",
            "Access-Control-Allow-Private-Network: true",
            "Access-Control-Max-Age: 86400",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        connection.send(content: Data(headersList.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendJSON(_ object: [String: Any], statusCode: Int = 200, corsOrigin: String? = nil, connection: NWConnection) {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        sendBinary(data, contentType: "application/json", statusCode: statusCode, corsOrigin: corsOrigin, connection: connection)
    }

    private func sendJSONArray(_ array: [[String: Any]], statusCode: Int = 200, corsOrigin: String? = nil, connection: NWConnection) {
        let data = (try? JSONSerialization.data(withJSONObject: array)) ?? Data("[]".utf8)
        sendBinary(data, contentType: "application/json", statusCode: statusCode, corsOrigin: corsOrigin, connection: connection)
    }

    private func sendBinary(_ data: Data, contentType: String, statusCode: Int = 200, corsOrigin: String? = nil, connection: NWConnection) {
        let statusText: String
        switch statusCode {
        case 200: statusText = "OK"
        case 400: statusText = "Bad Request"
        case 403: statusText = "Forbidden"
        case 404: statusText = "Not Found"
        case 409: statusText = "Conflict"
        case 413: statusText = "Payload Too Large"
        case 422: statusText = "Unprocessable Entity"
        case 502: statusText = "Bad Gateway"
        case 503: statusText = "Service Unavailable"
        default: statusText = "Internal Server Error"
        }

        var headerLines = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: \(contentType)",
            "Content-Length: \(data.count)",
            "Cache-Control: no-cache, no-store, must-revalidate",
            "Connection: close"
        ]
        if let corsOrigin {
            headerLines.append("Access-Control-Allow-Origin: \(corsOrigin)")
            headerLines.append("Vary: Origin")
        }
        headerLines.append("")
        headerLines.append("")
        let headers = headerLines.joined(separator: "\r\n")

        var payload = Data(headers.utf8)
        payload.append(data)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    // MARK: - Multipart Parser

    private struct MultipartPart {
        let name: String
        let fileName: String?
        let contentType: String?
        let data: Data
    }

    private func parseMultipart(contentType: String, body: Data) -> [MultipartPart] {
        guard let boundaryRange = contentType.range(of: "boundary=", options: .caseInsensitive) else { return [] }
        var boundary = String(contentType[boundaryRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        if let semi = boundary.firstIndex(of: ";") {
            boundary = String(boundary[..<semi]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if boundary.hasPrefix("\"") && boundary.hasSuffix("\"") && boundary.count >= 2 {
            boundary = String(boundary.dropFirst().dropLast())
        }

        let boundaryData = Data("--\(boundary)".utf8)
        let sepCRLF = Data("\r\n\r\n".utf8)
        let sepLF = Data("\n\n".utf8)
        var results: [MultipartPart] = []

        var searchStart = 0
        while let startRange = body.range(of: boundaryData, in: searchStart..<body.count) {
            let afterBoundary = startRange.upperBound
            if afterBoundary + 2 <= body.count,
               body.subdata(in: afterBoundary..<(afterBoundary + 2)) == Data("--".utf8) {
                break
            }

            var partStart = afterBoundary
            if partStart + 2 <= body.count, body.subdata(in: partStart..<(partStart + 2)) == Data("\r\n".utf8) {
                partStart += 2
            } else if partStart + 1 <= body.count, body.subdata(in: partStart..<(partStart + 1)) == Data("\n".utf8) {
                partStart += 1
            }

            guard partStart < body.count,
                  let nextBoundary = body.range(of: boundaryData, in: partStart..<body.count) else {
                break
            }

            var partEnd = nextBoundary.lowerBound
            if partEnd >= partStart + 2, body.subdata(in: (partEnd - 2)..<partEnd) == Data("\r\n".utf8) {
                partEnd -= 2
            } else if partEnd >= partStart + 1, body.subdata(in: (partEnd - 1)..<partEnd) == Data("\n".utf8) {
                partEnd -= 1
            }

            let slice = body.subdata(in: partStart..<partEnd)
            searchStart = nextBoundary.lowerBound

            let sepRange = slice.range(of: sepCRLF) ?? slice.range(of: sepLF)
            guard let sep = sepRange,
                  let hdrStr = String(data: slice.subdata(in: 0..<sep.lowerBound), encoding: .utf8) else {
                continue
            }

            let payload = slice.subdata(in: sep.upperBound..<slice.count)
            let name = extractAttr("name", in: hdrStr) ?? ""
            let fileName = extractAttr("filename", in: hdrStr)
            let partCT = extractHeaderValue("content-type", in: hdrStr)
            results.append(MultipartPart(name: name, fileName: fileName, contentType: partCT, data: payload))
        }
        return results
    }

    private func extractAttr(_ attr: String, in header: String) -> String? {
        if let r = header.range(of: "\(attr)=\"", options: .caseInsensitive) {
            let rest = header[r.upperBound...]
            if let q = rest.firstIndex(of: "\"") {
                return String(rest[..<q])
            }
        }
        if let r = header.range(of: "\(attr)=", options: .caseInsensitive) {
            let rest = header[r.upperBound...]
            let end = rest.firstIndex(where: { $0 == ";" || $0 == "\r" || $0 == "\n" }) ?? rest.endIndex
            return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private func extractHeaderValue(_ name: String, in block: String) -> String? {
        for line in block.components(separatedBy: .newlines) {
            if let colon = line.firstIndex(of: ":") {
                if line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == name.lowercased() {
                    return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return nil
    }

    // MARK: - Outgoing Client Operations

    private func formatURLHost(_ host: String) -> String {
        var clean = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if clean.hasPrefix("::ffff:") { clean = String(clean.dropFirst(7)) }
        if clean.hasPrefix("[") && clean.hasSuffix("]") && clean.count >= 2 {
            clean = String(clean.dropFirst().dropLast())
        }
        return clean.contains(":") ? "[\(clean)]" : clean
    }

    func sendClipboardText(
        _ text: String,
        to peer: DevicePeer,
        senderIdOverride: String? = nil,
        senderNameOverride: String? = nil,
        targetId: String? = nil,
        groupRelay: Bool = false
    ) async -> Bool {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/clipboard") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if groupRelay {
            req.setValue(deviceId, forHTTPHeaderField: "X-ClipShare-Group-Relay")
        }
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        let payload = ClipboardPayload(
            text: text,
            senderId: senderIdOverride ?? deviceId,
            senderName: senderNameOverride ?? deviceName
        )
        req.httpBody = try? JSONEncoder().encode(payload)
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }

        do {
            let (data, response) = try await quickSession.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
            let decoded = try? JSONDecoder().decode(ClipboardResponse.self, from: data)
            return decoded?.status == "received"
        } catch {
            return false
        }
    }

    func ringPeer(_ peer: DevicePeer, targetId: String? = nil) async -> Bool {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/ring") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }
        do {
            let (_, response) = try await quickSession.data(for: req)
            return (response as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func sendStagedFile(
        _ staged: StagedMacUpload,
        to peer: DevicePeer,
        transferId: String = UUID().uuidString,
        targetId: String? = nil,
        progressID: UUID = UUID(),
        onProgress: @escaping (Int64, Int64) -> Void
    ) async -> (Bool, String) {
        defer {
            progressLock.lock()
            cancellableUploads.removeValue(forKey: progressID)
            cancelledUploads.remove(progressID)
            progressLock.unlock()
        }
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/upload") else {
            return (false, "Invalid peer URL")
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        let multipartURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac_multipart_\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: multipartURL) }

        var hasher = SHA256()
        do {
            FileManager.default.createFile(atPath: multipartURL.path, contents: nil)
            let outHandle = try FileHandle(forWritingTo: multipartURL)
            defer { try? outHandle.close() }

            var header = "--\(boundary)\r\nContent-Disposition: form-data; name=\"transferId\"\r\n\r\n\(transferId)\r\n"
            header += "--\(boundary)\r\nContent-Disposition: form-data; name=\"senderName\"\r\n\r\n\(deviceName)\r\n"
            header += "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(staged.fileName)\"\r\nContent-Type: \(staged.mimeType)\r\n\r\n"
            let footer = "\r\n--\(boundary)--\r\n"

            try outHandle.write(contentsOf: Data(header.utf8))
            let inHandle = try FileHandle(forReadingFrom: staged.tempURL)
            defer { try? inHandle.close() }
            while true {
                if fileTransferCancelled(progressID) { throw URLError(.cancelled) }
                let chunk = try inHandle.read(upToCount: 262_144) ?? Data()
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
                try outHandle.write(contentsOf: chunk)
            }
            try outHandle.write(contentsOf: Data(footer.utf8))
        } catch {
            return (false, "Failed preparing \(staged.fileName): \(error.localizedDescription)")
        }

        let shaHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let totalBytes = (try? FileManager.default.attributesOfItem(atPath: multipartURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 1800
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
        req.setValue(deviceName, forHTTPHeaderField: "X-ClipShare-Sender-Name")
        req.setValue(staged.fileName, forHTTPHeaderField: "X-ClipShare-File-Name")
        req.setValue(shaHex, forHTTPHeaderField: "X-ClipShare-Sha256")
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        if totalBytes > 0 {
            req.setValue("\(totalBytes)", forHTTPHeaderField: "Content-Length")
        }
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return (false, "Device is not paired") }

        return await withCheckedContinuation { continuation in
            let task = uploadSession.uploadTask(with: req, fromFile: multipartURL) { data, response, error in
                if let error {
                    continuation.resume(returning: (false, error.localizedDescription))
                    return
                }
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let data,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      (json["status"] as? String) == "saved" else {
                    let errMsg = data.flatMap { (try? JSONSerialization.jsonObject(with: $0) as? [String: Any])?["error"] as? String }
                    let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                    let detail = errMsg ?? (code > 0 ? "HTTP \(code)" : "Peer rejected or failed saving \(staged.fileName)")
                    continuation.resume(returning: (false, detail))
                    return
                }
                continuation.resume(returning: (true, (json["file"] as? String) ?? staged.fileName))
            }

            let tid = task.taskIdentifier
            progressLock.lock()
            progressCallbacks[tid] = onProgress
            cancellableUploads[progressID] = task
            let cancelled = cancelledUploads.contains(progressID)
            progressLock.unlock()

            task.resume()
            if cancelled { task.cancel() }
        }
    }

    private func relayUploadFile(
        at fileURL: URL,
        fileName: String,
        mimeType: String,
        senderName: String,
        contentHash: String,
        transferId: String,
        screenshot: Bool,
        to peer: DevicePeer
    ) async -> Bool {
        let route = screenshot ? "/api/upload-screenshot" : "/api/upload"
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)\(route)") else { return false }

        let boundary = "Boundary-\(UUID().uuidString)"
        let multipartURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac_relay_\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: multipartURL) }

        var hasher = SHA256()
        do {
            FileManager.default.createFile(atPath: multipartURL.path, contents: nil)
            let outHandle = try FileHandle(forWritingTo: multipartURL)
            defer { try? outHandle.close() }

            var pre = "--\(boundary)\r\nContent-Disposition: form-data; name=\"senderName\"\r\n\r\n\(senderName)\r\n"
            if !contentHash.isEmpty {
                pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"contentHash\"\r\n\r\n\(contentHash)\r\n"
            }
            pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"transferId\"\r\n\r\n\(transferId)\r\n"
            pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: \(mimeType)\r\n\r\n"
            let post = "\r\n--\(boundary)--\r\n"

            try outHandle.write(contentsOf: Data(pre.utf8))
            let inHandle = try FileHandle(forReadingFrom: fileURL)
            defer { try? inHandle.close() }
            while true {
                let chunk = try inHandle.read(upToCount: 524_288) ?? Data()
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
                try outHandle.write(contentsOf: chunk)
            }
            try outHandle.write(contentsOf: Data(post.utf8))
        } catch {
            return false
        }

        let shaHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()
        let totalBytes = (try? FileManager.default.attributesOfItem(atPath: multipartURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 1800
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
        req.setValue(deviceId, forHTTPHeaderField: "X-ClipShare-Group-Relay")
        req.setValue(senderName, forHTTPHeaderField: "X-ClipShare-Sender-Name")
        req.setValue(fileName, forHTTPHeaderField: "X-ClipShare-File-Name")
        req.setValue(shaHex, forHTTPHeaderField: "X-ClipShare-Sha256")
        if totalBytes > 0 {
            req.setValue("\(totalBytes)", forHTTPHeaderField: "Content-Length")
        }
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }
        return await withCheckedContinuation { continuation in
            let task = uploadSession.uploadTask(with: req, fromFile: multipartURL) { _, response, error in
                if error != nil {
                    continuation.resume(returning: false)
                    return
                }
                let code = (response as? HTTPURLResponse)?.statusCode ?? 0
                continuation.resume(returning: (200...299).contains(code))
            }
            task.resume()
        }
    }

    private func relayUploadData(
        _ fileData: Data,
        fileName: String,
        mimeType: String,
        senderName: String,
        contentHash: String,
        transferId: String,
        screenshot: Bool,
        to peer: DevicePeer
    ) async -> Bool {
        let route = screenshot ? "/api/upload-screenshot" : "/api/upload"
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)\(route)") else { return false }
        let boundary = "Boundary-\(UUID().uuidString)"
        var pre = "--\(boundary)\r\nContent-Disposition: form-data; name=\"senderName\"\r\n\r\n\(senderName)\r\n"
        if !contentHash.isEmpty {
            pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"contentHash\"\r\n\r\n\(contentHash)\r\n"
        }
        pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"transferId\"\r\n\r\n\(transferId)\r\n"
        pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: \(mimeType)\r\n\r\n"
        let post = "\r\n--\(boundary)--\r\n"

        var body = Data(pre.utf8)
        body.append(fileData)
        body.append(Data(post.utf8))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 1800
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
        req.setValue(deviceId, forHTTPHeaderField: "X-ClipShare-Group-Relay")
        req.setValue(senderName, forHTTPHeaderField: "X-ClipShare-Sender-Name")
        req.setValue(fileName, forHTTPHeaderField: "X-ClipShare-File-Name")
        req.setValue(sha256Hex(fileData), forHTTPHeaderField: "X-ClipShare-Sha256")
        req.setValue("\(body.count)", forHTTPHeaderField: "Content-Length")
        req.httpBody = body
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }
        do {
            let (_, response) = try await uploadSession.data(for: req)
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            return (200...299).contains(code)
        } catch {
            return false
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64, totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        progressLock.lock()
        let cb = progressCallbacks[task.taskIdentifier]
        progressLock.unlock()
        cb?(totalBytesSent, max(totalBytesExpectedToSend, totalBytesSent))
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        progressLock.lock()
        progressCallbacks.removeValue(forKey: task.taskIdentifier)
        progressLock.unlock()
    }

    func broadcastScreenshotFile(_ fileURL: URL, fileName: String, contentHash: String, to peers: [DevicePeer]) async {
        guard let fileData = try? Data(contentsOf: fileURL) else { return }
        let shaHex = sha256Hex(fileData)
        var seenIds = Set<String>()
        let uniquePeers = peers.filter { $0.id != deviceId && seenIds.insert($0.id).inserted }

        for peer in uniquePeers {
            let transferId = UUID().uuidString
            let boundary = "Boundary-\(UUID().uuidString)"
            var pre = "--\(boundary)\r\nContent-Disposition: form-data; name=\"senderName\"\r\n\r\n\(deviceName)\r\n"
            pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"contentHash\"\r\n\r\n\(contentHash)\r\n"
            pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"transferId\"\r\n\r\n\(transferId)\r\n"
            pre += "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: image/png\r\n\r\n"
            let post = "\r\n--\(boundary)--\r\n"

            var body = Data(pre.utf8)
            body.append(fileData)
            body.append(Data(post.utf8))

            guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/upload-screenshot") else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
            req.setValue(shaHex, forHTTPHeaderField: "X-ClipShare-Sha256")
            req.setValue("\(body.count)", forHTTPHeaderField: "Content-Length")
            req.httpBody = body
            guard PairingManager.shared.authorize(&req, peerId: peer.id) else { continue }
            _ = try? await quickSession.data(for: req)
        }
    }
}
