import AppKit
import Foundation
import Network

final class MacClipboardSyncEngine: NSObject, URLSessionTaskDelegate {
    private let preferredPort: UInt16
    private(set) var port: UInt16
    private var tcpListener: NWListener?
    private var udpListener: NWListener?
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
    var getActivePeers: (() -> [DevicePeer])?
    var onPortChanged: ((UInt16) -> Void)?

    private var progressCallbacks: [Int: (Int64, Int64) -> Void] = [:]
    private let progressLock = NSLock()

    private lazy var uploadSession: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 30
        cfg.timeoutIntervalForResource = 300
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
    }

    func stop() {
        tcpListener?.cancel()
        tcpListener = nil
        udpListener?.cancel()
        udpListener = nil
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
            if let data, let packet = String(data: data, encoding: .utf8),
               let cmd = PairingManager.shared.verifyUDP(packet) {
                MacMediaAndInputService.shared.handleInputCommand(cmd)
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
        var contentLength = 0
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
                state.data.append(data)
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
                    state.contentLength = Int(hdrs["content-length"] ?? "0") ?? 0
                    state.headersParsed = true

                    if (hdrs["expect"] ?? "").lowercased().contains("100-continue") {
                        connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
                    }
                }
            }

            if state.headersParsed && !state.hasRouted {
                if state.method == "POST"
                    && (state.path == "/api/upload" || state.path == "/api/upload-screenshot")
                    && !state.isChunked
                    && state.contentLength > 65_536 {
                    let receivedBytes = Int64(max(0, state.data.count - state.bodyStart))
                    let totalBytes = Int64(state.contentLength)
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

                if state.isChunked {
                    let rawBody = state.data.subdata(in: state.bodyStart..<state.data.count)
                    if let decoded = self.decodeChunkedBodyIfComplete(rawBody) {
                        state.hasRouted = true
                        self.routeRequest(method: state.method, path: state.path, queryParams: state.queryParams, headers: state.headers, body: decoded, connection: connection)
                        return
                    }
                } else if state.data.count >= state.bodyStart + state.contentLength {
                    state.hasRouted = true
                    let body = state.contentLength > 0
                        ? state.data.subdata(in: state.bodyStart..<(state.bodyStart + state.contentLength))
                        : Data()
                    self.routeRequest(method: state.method, path: state.path, queryParams: state.queryParams, headers: state.headers, body: body, connection: connection)
                    return
                }
            }

            if isComplete || error != nil {
                if state.reportedIncomingProgress && !state.hasRouted {
                    let tid = state.transferProgressId
                    let totalBytes = Int64(max(1, state.contentLength))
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
        if case .hostPort(let host, _) = connection.endpoint { return String(describing: host).replacingOccurrences(of: "::ffff:", with: "") }
        return ""
    }

    private func routeRequest(method: String, path: String, queryParams: [String: String], headers: [String: String], body: Data, connection: NWConnection) {
        if method == "OPTIONS" {
            sendCORSPreflight(connection: connection)
            return
        }
        let pairingRoute = path == "/api/pair/request" || path == "/api/pair/accept" || path == "/api/pair/finalize"
        if path != "/api/ping" && !pairingRoute && !PairingManager.shared.verify(headers, method: method, path: path) {
            sendJSON(["status": "error", "error": "pairing_required"], statusCode: 403, connection: connection)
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
            PairingManager.shared.receiveRevoke(headers["x-clipshare-id"] ?? "")
            sendJSON(["status": "revoked"], connection: connection)

        case ("GET", "/api/ping"):
            sendJSON([
                "status": "ok",
                "id": deviceId,
                "name": deviceName,
                "os": "macos",
                "port": Int(port),
                "version": 1
            ], connection: connection)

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

        case ("POST", "/api/clipboard"):
            if let payload = try? JSONDecoder().decode(ClipboardPayload.self, from: body) {
                guard payload.senderId == headers["x-clipshare-id"] else {
                    sendJSON(["error": "sender_mismatch"], statusCode: 403, connection: connection)
                    return
                }
                if !payload.senderId.isEmpty && payload.senderId == deviceId {
                    ActivityLogger.shared.log("Ignored self-originated clipboard event (senderId=\(payload.senderId))", level: .info)
                    sendJSON(["status": "received", "ignored": "self", "bytes": payload.text.utf8.count], connection: connection)
                    return
                }
                var applied = false
                var ignoredAsEcho = false
                DispatchQueue.main.sync {
                    if self.shouldIgnoreIncomingClipboard?(payload) == true {
                        ActivityLogger.shared.log("Ignored echoed self-originated clipboard event from \(payload.senderName) (\(payload.text.count) chars)", level: .info)
                        ignoredAsEcho = true
                        return
                    }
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
                    if applied && PairingManager.shared.snapshot().role == "admin" {
                        let targets = PairingManager.shared.trustedPeers(getActivePeers?() ?? []).filter { $0.id != payload.senderId }
                        for peer in targets { Task { _ = await self.sendClipboardText(payload.text, to: peer) } }
                    }
                    var result: [String: Any] = ["status": "received", "bytes": payload.text.utf8.count]
                    if ignoredAsEcho { result["ignored"] = "echo" }
                    sendJSON(result, connection: connection)
                } else {
                    ActivityLogger.shared.log("Clipboard apply failed for sender \(payload.senderName) (senderId=\(payload.senderId))", level: .error)
                    sendJSON(["status": "error", "error": "clipboard_write_failed"], statusCode: 500, connection: connection)
                }
            } else {
                sendJSON(["status": "error"], statusCode: 400, connection: connection)
            }

        case ("POST", "/api/upload"):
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
                ?? "Network Peer"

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

            var savedNames: [String] = []
            var lastErr = "Unable to save file."

            for part in fileParts {
                let rawName = part.fileName ?? "clipshare_received_file"
                switch FileValidationService.shared.validate(
                    data: part.data,
                    originalFileName: rawName,
                    declaredContentType: part.contentType,
                    allowAnyNonEmptyDocument: false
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
                        // Verify file actually exists on disk and matches byte count
                        let attrs = try FileManager.default.attributesOfItem(atPath: destURL.path)
                        let diskSize = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                        guard diskSize == Int64(validated.data.count), diskSize > 0 else {
                            throw NSError(domain: "ClipShare", code: -1, userInfo: [NSLocalizedDescriptionKey: "Disk write verification failed"])
                        }

                        savedNames.append(destURL.lastPathComponent)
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
                // Return flat String dictionary so Android Map<String, String> parsers never throw on array fields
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
            let parts = parseMultipart(contentType: headers["content-type"] ?? "", body: body)
            let headerSender = headers["x-clipshare-sender-name"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let formSender = parts.first(where: { $0.name == "senderName" })
                .flatMap { String(data: $0.data, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let senderName = (formSender?.isEmpty == false ? formSender : nil)
                ?? (headerSender?.isEmpty == false ? headerSender : nil)
                ?? "Device"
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
                let safeName = FileValidationService.shared.sanitizeFileName(filePart.fileName ?? "screenshot_\(Int(Date().timeIntervalSince1970)).png")
                let tempURL = MacFileStorageService.shared.pendingScreenshotsDirectory
                    .appendingPathComponent("pending_\(UUID().uuidString)_\(safeName)")
                do {
                    try filePart.data.write(to: tempURL, options: [.atomic])
                    let pending = PendingScreenshot(
                        originalName: safeName,
                        tempURL: tempURL,
                        senderName: senderName,
                        contentHash: contentHash,
                        timestamp: Date()
                    )
                    TransferDeduplicationService.shared.markCompleted(transferId: transferId, fileName: safeName)
                    ActivityLogger.shared.log("Incoming screenshot from \(senderName): \(safeName)", level: .info)
                    DispatchQueue.main.async {
                        self.onIncomingScreenshot?(pending)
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
                sendJSON(["error": "Invalid browser session payload"], statusCode: 400, connection: connection)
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
            ], connection: connection)

        case ("GET", "/api/media/browser-commands"):
            let clientId = queryParams["clientId"] ?? ""
            guard !clientId.isEmpty else {
                sendJSON(["commands": []], connection: connection)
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
                self.sendJSON(["commands": cmds], connection: connection)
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
            Task {
                if let jpeg = await MacMediaAndInputService.shared.captureScreenJPEG() {
                    self.sendBinary(jpeg, contentType: "image/jpeg", connection: connection)
                } else {
                    self.sendJSON(["error": "Screen capture unavailable (grant Screen Recording permission)"], statusCode: 503, connection: connection)
                }
            }

        case ("GET", "/api/screen-info"):
            let info = MacMediaAndInputService.shared.screenInfo()
            sendJSON([
                "width": info.width,
                "height": info.height,
                "cursorX": info.cursorX,
                "cursorY": info.cursorY
            ], connection: connection)

        case ("POST", "/api/input"):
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
                case "key":
                    let k = jsonObj["key"] as? String ?? ""
                    MacMediaAndInputService.shared.handleInputCommand("key \(k)")
                default:
                    break
                }
            }
            sendJSON(["status": "ok"], connection: connection)

        default:
            sendJSON(["error": "Not found"], statusCode: 404, connection: connection)
        }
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

    private func sendCORSPreflight(connection: NWConnection) {
        let headers = [
            "HTTP/1.1 204 No Content",
            "Access-Control-Allow-Origin: *",
            "Access-Control-Allow-Methods: GET, POST, OPTIONS",
            "Access-Control-Allow-Headers: Content-Type",
            "Access-Control-Max-Age: 86400",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")
        connection.send(content: Data(headers.utf8), completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    private func sendJSON(_ object: [String: Any], statusCode: Int = 200, connection: NWConnection) {
        let data = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        sendBinary(data, contentType: "application/json", statusCode: statusCode, connection: connection)
    }

    private func sendJSONArray(_ array: [[String: Any]], statusCode: Int = 200, connection: NWConnection) {
        let data = (try? JSONSerialization.data(withJSONObject: array)) ?? Data("[]".utf8)
        sendBinary(data, contentType: "application/json", statusCode: statusCode, connection: connection)
    }

    private func sendBinary(_ data: Data, contentType: String, statusCode: Int = 200, connection: NWConnection) {
        let statusText: String
        switch statusCode {
        case 200: statusText = "OK"
        case 400: statusText = "Bad Request"
        case 404: statusText = "Not Found"
        case 422: statusText = "Unprocessable Entity"
        case 503: statusText = "Service Unavailable"
        default: statusText = "Internal Server Error"
        }

        let headers = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: \(contentType)",
            "Content-Length: \(data.count)",
            "Access-Control-Allow-Origin: *",
            "Cache-Control: no-cache, no-store, must-revalidate",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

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

    func sendClipboardText(_ text: String, to peer: DevicePeer) async -> Bool {
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/api/clipboard") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload = ClipboardPayload(text: text, senderId: deviceId, senderName: deviceName)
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

    func ringPeer(_ peer: DevicePeer) async -> Bool {
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/api/ring") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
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
        onProgress: @escaping (Int64, Int64) -> Void
    ) async -> (Bool, String) {
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/api/upload") else {
            return (false, "Invalid peer URL")
        }

        let boundary = "Boundary-\(UUID().uuidString)"
        let multipartURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mac_multipart_\(UUID().uuidString).tmp")
        defer { try? FileManager.default.removeItem(at: multipartURL) }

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
                let chunk = try inHandle.read(upToCount: 262_144) ?? Data()
                if chunk.isEmpty { break }
                try outHandle.write(contentsOf: chunk)
            }
            try outHandle.write(contentsOf: Data(footer.utf8))
        } catch {
            return (false, "Failed preparing \(staged.fileName): \(error.localizedDescription)")
        }

        let totalBytes = (try? FileManager.default.attributesOfItem(atPath: multipartURL.path)[.size] as? NSNumber)?.int64Value ?? 0
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
        req.setValue(deviceName, forHTTPHeaderField: "X-ClipShare-Sender-Name")
        req.setValue(staged.fileName, forHTTPHeaderField: "X-ClipShare-File-Name")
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
                    continuation.resume(returning: (false, "Peer rejected or failed saving \(staged.fileName)"))
                    return
                }
                continuation.resume(returning: (true, (json["file"] as? String) ?? staged.fileName))
            }

            let tid = task.taskIdentifier
            progressLock.lock()
            progressCallbacks[tid] = onProgress
            progressLock.unlock()

            task.resume()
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

            guard let url = URL(string: "http://\(peer.host):\(peer.port)/api/upload-screenshot") else { continue }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
            req.setValue("\(body.count)", forHTTPHeaderField: "Content-Length")
            req.httpBody = body
            guard PairingManager.shared.authorize(&req, peerId: peer.id) else { continue }
            _ = try? await quickSession.data(for: req)
        }
    }
}
