import AudioToolbox
import CryptoKit
import Foundation
import Network
import UIKit

final class ClipboardSyncEngine {
    private let preferredPort: UInt16
    private(set) var port: UInt16
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.clipshare.httpserver", qos: .userInitiated)

    private var deviceId: String = ""
    private var deviceName: String = ""

    var onIncomingClipboard: ((ClipboardPayload) -> Void)?
    var onIncomingFileOutcome: ((IncomingFileOutcome) -> Void)?
    var onIncomingScreenshot: ((PendingScreenshot) -> Void)?
    var onRingRequested: (() -> Void)?
    var onPortChanged: ((UInt16) -> Void)?
    var getActivePeers: (() -> [DevicePeer])?

    private let transferLock = NSLock()
    private var transferStates: [String: (processing: Bool, fileName: String, at: Date)] = [:]

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.timeoutIntervalForResource = 120
        return URLSession(configuration: cfg)
    }()

    init(port: UInt16 = 52520) {
        self.preferredPort = port
        self.port = port
    }

    func startServer(deviceId: String, deviceName: String) {
        self.deviceId = deviceId
        self.deviceName = deviceName
        PairingManager.shared.configure(deviceId: deviceId, deviceName: deviceName, port: Int(port))
        startListener(attemptPort: preferredPort)
    }

    private func startListener(attemptPort: UInt16) {
        guard listener == nil else { return }
        guard let nwPort = NWEndpoint.Port(rawValue: attemptPort) else { return }
        self.port = attemptPort

        do {
            let params = NWParameters.tcp
            params.allowLocalEndpointReuse = true
            let nwListener = try NWListener(using: params, on: nwPort)

            let txtRecord = NWTXTRecord([
                "id": deviceId,
                "name": deviceName,
                "os": "ios",
                "port": "\(attemptPort)",
                "v": "1"
            ])
            nwListener.service = NWListener.Service(name: deviceName, type: "_clipshare._tcp", txtRecord: txtRecord)

            nwListener.newConnectionHandler = { [weak self] connection in
                self?.handleConnection(connection)
            }
            nwListener.stateUpdateHandler = { [weak self] state in
                guard let self else { return }
                switch state {
                case .ready:
                    self.port = attemptPort
                    PairingManager.shared.configure(deviceId: self.deviceId, deviceName: self.deviceName, port: Int(attemptPort))
                    print("ClipShare iOS HTTP server listening on port \(attemptPort)")
                    DispatchQueue.main.async {
                        self.onPortChanged?(attemptPort)
                    }
                case .failed(let error):
                    let maxFallbackPort = self.preferredPort + 10
                    let isPortBusy: Bool
                    if case .posix(let code) = error, code == .EADDRINUSE || code == .EINVAL {
                        isPortBusy = true
                    } else {
                        isPortBusy = error.localizedDescription.localizedCaseInsensitiveContains("in use")
                            || error.localizedDescription.localizedCaseInsensitiveContains("invalid argument")
                    }
                    if isPortBusy && attemptPort < maxFallbackPort {
                        let nextPort = attemptPort + 1
                        nwListener.cancel()
                        self.listener = nil
                        self.queue.asyncAfter(deadline: .now() + 0.05) {
                            self.startListener(attemptPort: nextPort)
                        }
                    } else {
                        print("ClipShare server failed: \(error)")
                    }
                default:
                    break
                }
            }
            nwListener.start(queue: queue)
            listener = nwListener
        } catch {
            print("Failed to start NWListener on port \(attemptPort): \(error)")
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    // MARK: - Embedded HTTP Server

    private final class ConnectionBuffer {
        var data = Data()
        var headersParsed = false
        var hasRouted = false
        var method = ""
        var path = ""
        var queryString = ""
        var headers: [String: String] = [:]
        var bodyStart = 0
        var isChunked = false
        var contentLength = 0
    }

    private func handleConnection(_ connection: NWConnection) {
        connection.start(queue: queue)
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
                let separator = Data("\r\n\r\n".utf8)
                if let range = state.data.range(of: separator) {
                    let headerData = state.data.subdata(in: 0..<range.lowerBound)
                    guard let headerString = String(data: headerData, encoding: .utf8) else {
                        connection.cancel()
                        return
                    }
                    let lines = headerString.components(separatedBy: "\r\n")
                    guard let requestLine = lines.first else {
                        connection.cancel()
                        return
                    }
                    let parts = requestLine.split(separator: " ", maxSplits: 2)
                    guard parts.count >= 2 else {
                        connection.cancel()
                        return
                    }

                    state.method = String(parts[0]).uppercased()
                    let rawPath = String(parts[1])
                    if let qIdx = rawPath.firstIndex(of: "?") {
                        state.path = String(rawPath[..<qIdx])
                        state.queryString = String(rawPath[qIdx...])
                    } else {
                        state.path = rawPath
                        state.queryString = ""
                    }

                    var hdrs: [String: String] = [:]
                    for line in lines.dropFirst() {
                        if let colon = line.firstIndex(of: ":") {
                            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                            hdrs[key] = value
                        }
                    }
                    state.headers = hdrs
                    state.bodyStart = range.upperBound
                    state.isChunked = (hdrs["transfer-encoding"] ?? "").lowercased().contains("chunked")
                    state.contentLength = Int(hdrs["content-length"] ?? "0") ?? 0
                    state.headersParsed = true

                    if state.contentLength < 0 {
                        state.hasRouted = true
                        self.sendJSON(["error": "Invalid Content-Length"], statusCode: 400, connection: connection)
                        return
                    }

                    let maxBodyBytes = (state.path == "/api/upload" || state.path == "/api/upload-screenshot")
                        ? 550 * 1024 * 1024
                        : 2 * 1024 * 1024
                    if state.contentLength > maxBodyBytes {
                        state.hasRouted = true
                        self.sendJSON(["error": "Payload too large"], statusCode: 413, connection: connection)
                        return
                    }

                    if (hdrs["expect"] ?? "").lowercased().contains("100-continue") {
                        connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
                    }
                }
            }

            if state.headersParsed && !state.hasRouted {
                let maxBodyBytes = (state.path == "/api/upload" || state.path == "/api/upload-screenshot")
                    ? 550 * 1024 * 1024
                    : 2 * 1024 * 1024
                if (state.data.count - state.bodyStart) > maxBodyBytes {
                    state.hasRouted = true
                    self.sendJSON(["error": "Payload too large"], statusCode: 413, connection: connection)
                    return
                }
                if state.isChunked {
                    let rawBody = state.data.subdata(in: state.bodyStart..<state.data.count)
                    if let decodedBody = self.decodeChunkedBodyIfComplete(rawBody) {
                        state.hasRouted = true
                        self.routeRequest(method: state.method, path: state.path, queryString: state.queryString, headers: state.headers, body: decodedBody, connection: connection)
                        return
                    }
                } else if state.data.count >= state.bodyStart + state.contentLength {
                    state.hasRouted = true
                    let body = state.contentLength > 0
                        ? state.data.subdata(in: state.bodyStart..<(state.bodyStart + state.contentLength))
                        : Data()
                    self.routeRequest(method: state.method, path: state.path, queryString: state.queryString, headers: state.headers, body: body, connection: connection)
                    return
                }
            }

            if isComplete || error != nil {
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
            guard let lineEnd = data.range(of: crlf, in: offset..<data.count) else {
                return nil
            }
            let sizeLineData = data.subdata(in: offset..<lineEnd.lowerBound)
            guard let sizeLine = String(data: sizeLineData, encoding: .ascii) else { return nil }
            let hexPart = sizeLine.split(separator: ";").first?.trimmingCharacters(in: .whitespaces) ?? ""
            guard let chunkSize = Int(hexPart, radix: 16) else { return nil }

            offset = lineEnd.upperBound
            if chunkSize == 0 {
                guard data.count >= offset + 2 else { return nil }
                return result
            }

            guard data.count >= offset + chunkSize + 2 else {
                return nil
            }
            result.append(data.subdata(in: offset..<(offset + chunkSize)))
            offset += chunkSize + 2 // skip trailing \r\n
        }
        return nil
    }

    private func remoteHost(_ connection: NWConnection) -> String {
        if case .hostPort(let host, _) = connection.endpoint { return String(describing: host).replacingOccurrences(of: "::ffff:", with: "") }
        return ""
    }

    private func routeRequest(method: String, path: String, queryString: String, headers: [String: String], body: Data, connection: NWConnection) {
        let pairingRoute = path == "/api/pair/request" || path == "/api/pair/accept" || path == "/api/pair/finalize"
        if path != "/api/ping" && !pairingRoute && !PairingManager.shared.verify(headers, method: method, path: path) {
            sendJSON(["status": "error", "error": "pairing_required"], statusCode: 403, connection: connection)
            return
        }

        // Targeted admin relay for group members
        if let rawTargetId = headers["x-clipshare-target-id"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawTargetId.isEmpty,
           rawTargetId != deviceId {
            let forwardableRoutes: Set<String> = [
                "/api/clipboard", "/api/upload", "/api/upload-screenshot",
                "/api/media", "/api/media/control", "/api/screen-frame",
                "/api/screen-info", "/api/input", "/api/phone-mirror/frame",
                "/api/phone-mirror/stop", "/api/ring"
            ]
            if forwardableRoutes.contains(path) {
                forwardTargetedRequest(
                    targetId: rawTargetId,
                    method: method,
                    path: path,
                    queryString: queryString,
                    headers: headers,
                    body: body,
                    connection: connection
                )
                return
            }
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
                "os": "ios",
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
            let jsonData = (try? JSONSerialization.data(withJSONObject: peers)) ?? Data("[]".utf8)
            sendRawJSON(jsonData, statusCode: 200, connection: connection)

        case ("GET", "/api/group/devices"):
            let snap = PairingManager.shared.snapshot()
            guard snap.role == "admin" || snap.role == "member" else {
                sendJSON(["error": "Not paired"], statusCode: 403, connection: connection)
                return
            }
            let activeById = Dictionary((getActivePeers?() ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var list: [[String: Any]] = []
            if snap.role == "admin" {
                list.append([
                    "id": deviceId,
                    "name": deviceName,
                    "os": "ios",
                    "online": true
                ])
            }
            list.append(contentsOf: snap.peers.map {
                [
                    "id": $0.id,
                    "name": activeById[$0.id]?.name ?? $0.name,
                    "os": activeById[$0.id]?.os ?? "device",
                    "online": activeById[$0.id] != nil
                ] as [String: Any]
            })
            let jsonData = (try? JSONSerialization.data(withJSONObject: list)) ?? Data("[]".utf8)
            sendRawJSON(jsonData, statusCode: 200, connection: connection)

        case ("POST", "/api/clipboard"):
            guard let payload = try? JSONDecoder().decode(ClipboardPayload.self, from: body) else {
                sendJSON(["status": "error", "error": "Invalid JSON"], statusCode: 400, connection: connection)
                return
            }
            guard !payload.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                sendJSON(["status": "error", "error": "Empty clipboard text"], statusCode: 400, connection: connection)
                return
            }
            guard payload.senderId == headers["x-clipshare-id"] else {
                sendJSON(["error": "sender_mismatch"], statusCode: 403, connection: connection)
                return
            }
            if !payload.senderId.isEmpty && payload.senderId == deviceId {
                sendJSON(["status": "received", "ignored": "self", "bytes": payload.text.utf8.count], connection: connection)
                return
            }
            var applied = false
            DispatchQueue.main.sync {
                UIPasteboard.general.string = payload.text
                applied = UIPasteboard.general.string == payload.text
                if applied { self.onIncomingClipboard?(payload) }
            }
            if applied {
                let isGroupRelay = !(headers["x-clipshare-group-relay"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                if PairingManager.shared.snapshot().role == "admin" && !isGroupRelay {
                    let requesterId = headers["x-clipshare-id"] ?? payload.senderId
                    let others = PairingManager.shared.trustedPeers(getActivePeers?() ?? [])
                        .filter { $0.id != payload.senderId && $0.id != requesterId }
                    for peer in others {
                        Task {
                            _ = await self.sendTextToPeer(
                                text: payload.text,
                                peer: peer,
                                deviceId: self.deviceId,
                                deviceName: payload.senderName.isEmpty ? self.deviceName : payload.senderName,
                                isGroupRelay: true
                            )
                        }
                    }
                }
                sendJSON(["status": "received", "bytes": payload.text.utf8.count], connection: connection)
            } else {
                sendJSON(["status": "error", "error": "clipboard_write_failed"], statusCode: 500, connection: connection)
            }

        case ("POST", "/api/upload"):
            pruneTransferStates()
            let parts = parseMultipart(contentType: headers["content-type"] ?? "", body: body)
            let formTransferId = parts.first(where: { $0.name == "transferId" })
                .flatMap { String(data: $0.data, encoding: .utf8) }?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let headerTransferId = headers["x-clipshare-transfer-id"]?.trimmingCharacters(in: .whitespacesAndNewlines)
            let transferId = (headerTransferId?.isEmpty == false ? headerTransferId : nil)
                ?? (formTransferId?.isEmpty == false ? formTransferId : nil)

            if let tid = transferId {
                transferLock.lock()
                let existing = transferStates[tid]
                if existing == nil {
                    transferStates[tid] = (true, "", Date())
                }
                transferLock.unlock()
                if let existing {
                    sendJSON([
                        "status": "saved",
                        "file": existing.fileName,
                        "duplicate": "true"
                    ], connection: connection)
                    return
                }
            }

            let fileParts = parts.filter { $0.fileName != nil }
            guard !fileParts.isEmpty else {
                if let tid = transferId {
                    transferLock.lock()
                    transferStates.removeValue(forKey: tid)
                    transferLock.unlock()
                }
                let failOutcome = IncomingFileOutcome(
                    success: false,
                    record: nil,
                    userMessage: "Unable to save file: no file payload received.",
                    needsPhotosPermission: false
                )
                DispatchQueue.main.async { self.onIncomingFileOutcome?(failOutcome) }
                sendJSON(["status": "failed", "error": failOutcome.userMessage], statusCode: 400, connection: connection)
                return
            }

            if let expectedSha = headers["x-clipshare-sha256"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
               !expectedSha.isEmpty,
               let firstData = fileParts.first?.data {
                let actual = sha256Hex(firstData)
                if actual != expectedSha {
                    if let tid = transferId {
                        transferLock.lock()
                        transferStates.removeValue(forKey: tid)
                        transferLock.unlock()
                    }
                    sendJSON(["status": "failed", "error": "sha256_mismatch"], statusCode: 400, connection: connection)
                    return
                }
            }

            Task {
                var savedNames: [String] = []
                var lastError: String?

                for part in fileParts {
                    let originalName = part.fileName ?? "clipshare_received_file"
                    let outcome = await IncomingFileHandler.shared.handleIncomingFile(
                        data: part.data,
                        originalFileName: originalName,
                        contentType: part.contentType
                    )
                    await MainActor.run {
                        self.onIncomingFileOutcome?(outcome)
                    }
                    if outcome.success, let record = outcome.record {
                        savedNames.append(record.fileName)
                    } else {
                        lastError = outcome.userMessage
                    }
                }

                if !savedNames.isEmpty {
                    if let tid = transferId {
                        self.transferLock.lock()
                        self.transferStates[tid] = (false, savedNames.first ?? "", Date())
                        self.transferLock.unlock()
                    }
                    let isRelay = !(headers["x-clipshare-group-relay"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let reqTargetId = (headers["x-clipshare-target-id"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let requesterId = headers["x-clipshare-id"] ?? ""
                    let senderNameField = parts.first(where: { $0.name == "senderName" })
                        .flatMap { String(data: $0.data, encoding: .utf8) }
                        ?? headers["x-clipshare-sender-name"]
                        ?? PairingManager.shared.peer(for: requesterId)?.name
                        ?? "Device"
                    if !isRelay && reqTargetId.isEmpty && PairingManager.shared.snapshot().role == "admin" {
                        let groupPeers = PairingManager.shared.trustedPeers(self.getActivePeers?() ?? [])
                            .filter { $0.id != requesterId && $0.id != self.deviceId }
                        for p in groupPeers {
                            for (idx, part) in fileParts.enumerated() {
                                let partName = part.fileName ?? "clipshare_received_file"
                                let relayTid = "\(transferId ?? UUID().uuidString)-\(idx)-\(p.id.prefix(6))"
                                Task {
                                    _ = await self.relayUploadData(
                                        part.data,
                                        fileName: partName,
                                        mimeType: part.contentType ?? "application/octet-stream",
                                        senderName: senderNameField,
                                        contentHash: "",
                                        transferId: relayTid,
                                        screenshot: false,
                                        to: p
                                    )
                                }
                            }
                        }
                    }
                    self.sendJSON([
                        "status": "saved",
                        "file": savedNames.first ?? "",
                        "count": "\(savedNames.count)"
                    ], connection: connection)
                } else {
                    if let tid = transferId {
                        self.transferLock.lock()
                        self.transferStates.removeValue(forKey: tid)
                        self.transferLock.unlock()
                    }
                    self.sendJSON([
                        "status": "failed",
                        "error": lastError ?? "Unable to save file."
                    ], statusCode: 422, connection: connection)
                }
            }

        case ("POST", "/api/upload-screenshot"):
            let parts = parseMultipart(contentType: headers["content-type"] ?? "", body: body)
            let senderName = parts.first(where: { $0.name == "senderName" }).flatMap { String(data: $0.data, encoding: .utf8) }
                ?? headers["x-clipshare-sender-name"]
                ?? "Device"
            let contentHash = parts.first(where: { $0.name == "contentHash" }).flatMap { String(data: $0.data, encoding: .utf8) } ?? ""
            if let filePart = parts.first(where: { $0.fileName != nil }) {
                if let expectedSha = headers["x-clipshare-sha256"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
                   !expectedSha.isEmpty,
                   sha256Hex(filePart.data) != expectedSha {
                    sendJSON(["status": "failed", "error": "sha256_mismatch"], statusCode: 400, connection: connection)
                    return
                }
                let fileName = filePart.fileName ?? "screenshot_\(Int(Date().timeIntervalSince1970)).png"
                // A remote filename is metadata, never a staging path component.
                let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("pending_\(UUID().uuidString).png")
                do {
                    try filePart.data.write(to: tempURL, options: [.atomic])
                    let pending = PendingScreenshot(
                        senderName: senderName,
                        senderId: headers["x-clipshare-id"] ?? "",
                        fileName: fileName,
                        tempURL: tempURL,
                        contentHash: contentHash
                    )
                    DispatchQueue.main.async {
                        self.onIncomingScreenshot?(pending)
                    }
                    let isRelay = !(headers["x-clipshare-group-relay"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let reqTargetId = (headers["x-clipshare-target-id"] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let requesterId = headers["x-clipshare-id"] ?? ""
                    if !isRelay && reqTargetId.isEmpty && PairingManager.shared.snapshot().role == "admin" {
                        let groupPeers = PairingManager.shared.trustedPeers(getActivePeers?() ?? [])
                            .filter { $0.id != requesterId && $0.id != deviceId }
                        let dataCopy = filePart.data
                        for p in groupPeers {
                            Task {
                                _ = await self.relayUploadData(
                                    dataCopy,
                                    fileName: fileName,
                                    mimeType: "image/png",
                                    senderName: senderName,
                                    contentHash: contentHash,
                                    transferId: UUID().uuidString,
                                    screenshot: true,
                                    to: p
                                )
                            }
                        }
                    }
                    sendJSON(["status": "pending"], connection: connection)
                } catch {
                    sendJSON(["status": "failed"], statusCode: 500, connection: connection)
                }
            } else {
                sendJSON(["status": "failed"], statusCode: 400, connection: connection)
            }

        case ("POST", "/api/notifications/event"):
            handleNotificationEvent(headers: headers, body: body, connection: connection)

        case ("POST", "/api/notifications/dismiss"):
            handleNotificationDismiss(headers: headers, body: body, connection: connection)

        case ("POST", "/api/call/action"):
            handleIncomingCallAction(headers: headers, body: body, connection: connection)

        case ("POST", "/api/ring"):
            DispatchQueue.main.async {
                AudioServicesPlayAlertSound(SystemSoundID(1005))
                AudioServicesPlaySystemSound(kSystemSoundID_Vibrate)
                self.onRingRequested?()
            }
            sendJSON(["status": "ringing"], connection: connection)

        default:
            sendJSON(["error": "Not found"], statusCode: 404, connection: connection)
        }
    }

    private func sendJSON(_ object: [String: Any], statusCode: Int = 200, connection: NWConnection) {
        let jsonData = (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)
        sendRawJSON(jsonData, statusCode: statusCode, connection: connection)
    }

    private func sendRawJSON(_ jsonData: Data, statusCode: Int = 200, connection: NWConnection) {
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
        default: statusText = "Internal Server Error"
        }

        let headers = [
            "HTTP/1.1 \(statusCode) \(statusText)",
            "Content-Type: application/json",
            "Content-Length: \(jsonData.count)",
            "Connection: close",
            "",
            ""
        ].joined(separator: "\r\n")

        var response = Data(headers.utf8)
        response.append(jsonData)
        connection.send(content: response, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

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
        let headerSepCRLF = Data("\r\n\r\n".utf8)
        let headerSepLF = Data("\n\n".utf8)
        var results: [MultipartPart] = []

        var searchStart = 0
        while let startRange = body.range(of: boundaryData, in: searchStart..<body.count) {
            let afterBoundary = startRange.upperBound
            if afterBoundary + 2 <= body.count,
               body.subdata(in: afterBoundary..<(afterBoundary + 2)) == Data("--".utf8) {
                break
            }

            var partStart = afterBoundary
            if partStart + 2 <= body.count,
               body.subdata(in: partStart..<(partStart + 2)) == Data("\r\n".utf8) {
                partStart += 2
            } else if partStart + 1 <= body.count,
                      body.subdata(in: partStart..<(partStart + 1)) == Data("\n".utf8) {
                partStart += 1
            }

            guard partStart < body.count,
                  let nextBoundary = body.range(of: boundaryData, in: partStart..<body.count) else {
                break
            }

            var partEnd = nextBoundary.lowerBound
            if partEnd >= partStart + 2,
               body.subdata(in: (partEnd - 2)..<partEnd) == Data("\r\n".utf8) {
                partEnd -= 2
            } else if partEnd >= partStart + 1,
                      body.subdata(in: (partEnd - 1)..<partEnd) == Data("\n".utf8) {
                partEnd -= 1
            }

            let partSlice = body.subdata(in: partStart..<partEnd)
            searchStart = nextBoundary.lowerBound

            let sepRange: Range<Data.Index>?
            if let r = partSlice.range(of: headerSepCRLF) {
                sepRange = r
            } else {
                sepRange = partSlice.range(of: headerSepLF)
            }
            guard let sep = sepRange,
                  let hdrStr = String(data: partSlice.subdata(in: 0..<sep.lowerBound), encoding: .utf8) else {
                continue
            }

            let payload = partSlice.subdata(in: sep.upperBound..<partSlice.count)
            let name = extractAttr("name", in: hdrStr) ?? ""
            let fileName = extractAttr("filename", in: hdrStr)
            let partContentType = extractHeaderValue("content-type", in: hdrStr)
            results.append(MultipartPart(name: name, fileName: fileName, contentType: partContentType, data: payload))
        }
        return results
    }

    private func extractAttr(_ attr: String, in header: String) -> String? {
        if let range = header.range(of: "\(attr)=\"", options: .caseInsensitive) {
            let rest = header[range.upperBound...]
            if let endQuote = rest.firstIndex(of: "\"") {
                return String(rest[..<endQuote])
            }
        }
        if let range = header.range(of: "\(attr)=", options: .caseInsensitive) {
            let rest = header[range.upperBound...]
            let end = rest.firstIndex(where: { $0 == ";" || $0 == "\r" || $0 == "\n" }) ?? rest.endIndex
            return String(rest[..<end]).trimmingCharacters(in: .whitespaces)
        }
        return nil
    }

    private func extractHeaderValue(_ headerName: String, in headersBlock: String) -> String? {
        for line in headersBlock.components(separatedBy: .newlines) {
            if let colon = line.firstIndex(of: ":") {
                let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
                if key == headerName.lowercased() {
                    return line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
                }
            }
        }
        return nil
    }

    // MARK: - Group Relay, Notifications & Outgoing HTTP Requests

    private func pruneTransferStates() {
        let now = Date()
        transferLock.lock()
        transferStates = transferStates.filter { now.timeIntervalSince($0.value.at) < 600 }
        if transferStates.count > 500 {
            let overflow = transferStates.count - 500
            for key in transferStates.sorted(by: { $0.value.at < $1.value.at }).prefix(overflow).map(\.key) {
                transferStates.removeValue(forKey: key)
            }
        }
        transferLock.unlock()
    }

    private func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func formatURLHost(_ host: String) -> String {
        let norm = PairingManager.normalizeAddress(host)
        return norm.contains(":") ? "[\(norm)]" : norm
    }

    private func resolveOnlinePeer(id: String) -> DevicePeer? {
        if let active = (getActivePeers?() ?? []).first(where: { $0.id == id }) {
            return active
        }
        if let stored = PairingManager.shared.peer(for: id), !stored.host.isEmpty {
            return DevicePeer(id: stored.id, name: stored.name, os: "device", host: stored.host, port: stored.port)
        }
        return nil
    }

    private func forwardTargetedRequest(
        targetId: String,
        method: String,
        path: String,
        queryString: String,
        headers: [String: String],
        body: Data,
        connection: NWConnection
    ) {
        let snap = PairingManager.shared.snapshot()
        guard snap.role == "admin" else {
            sendJSON(["error": "Only the group admin can relay targeted requests"], statusCode: 403, connection: connection)
            return
        }
        guard PairingManager.shared.isTrusted(targetId) else {
            sendJSON(["error": "Target device is not paired in this group"], statusCode: 403, connection: connection)
            return
        }
        guard let target = resolveOnlinePeer(id: targetId),
              let url = URL(string: "http://\(formatURLHost(target.host)):\(target.port)\(path)\(queryString)") else {
            sendJSON(["error": "Target device offline"], statusCode: 502, connection: connection)
            return
        }

        var forwardBody = body
        if path == "/api/clipboard",
           var obj = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] {
            obj["senderId"] = deviceId
            if let encoded = try? JSONSerialization.data(withJSONObject: obj) {
                forwardBody = encoded
            }
        }

        let requesterId = headers["x-clipshare-id"] ?? deviceId
        let requesterName = headers["x-clipshare-origin-name"]
            ?? headers["x-clipshare-device-name"]
            ?? PairingManager.shared.peer(for: requesterId)?.name
            ?? "Group Member"

        var req = URLRequest(url: url)
        req.httpMethod = method
        req.httpBody = method == "GET" ? nil : forwardBody
        req.setValue(deviceId, forHTTPHeaderField: "X-ClipShare-Group-Relay")
        req.setValue(requesterId, forHTTPHeaderField: "X-ClipShare-Origin-Id")
        req.setValue(requesterName, forHTTPHeaderField: "X-ClipShare-Origin-Name")
        if let ct = headers["content-type"] { req.setValue(ct, forHTTPHeaderField: "Content-Type") }
        if let tid = headers["x-clipshare-transfer-id"] { req.setValue(tid, forHTTPHeaderField: "X-ClipShare-Transfer-Id") }
        if let sha = headers["x-clipshare-sha256"] { req.setValue(sha, forHTTPHeaderField: "X-ClipShare-Sha256") }
        if let sName = headers["x-clipshare-sender-name"] { req.setValue(sName, forHTTPHeaderField: "X-ClipShare-Sender-Name") }
        if let fName = headers["x-clipshare-file-name"] { req.setValue(fName, forHTTPHeaderField: "X-ClipShare-File-Name") }
        guard PairingManager.shared.authorize(&req, peerId: target.id) else {
            sendJSON(["error": "Target authorization failed"], statusCode: 403, connection: connection)
            return
        }

        Task {
            do {
                let (respData, resp) = try await session.data(for: req)
                let http = resp as? HTTPURLResponse
                let status = http?.statusCode ?? 200
                let contentType = (http?.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
                if contentType.contains("image/") {
                    let hdr = [
                        "HTTP/1.1 \(status) OK",
                        "Content-Type: \(contentType)",
                        "Content-Length: \(respData.count)",
                        "Connection: close",
                        "",
                        ""
                    ].joined(separator: "\r\n")
                    var out = Data(hdr.utf8)
                    out.append(respData)
                    connection.send(content: out, completion: .contentProcessed { _ in connection.cancel() })
                } else {
                    self.sendRawJSON(respData, statusCode: status, connection: connection)
                }
            } catch {
                self.sendJSON(["error": "Relay failed: \(error.localizedDescription)"], statusCode: 502, connection: connection)
            }
        }
    }

    private func handleNotificationEvent(headers: [String: String], body: Data, connection: NWConnection) {
        let senderId = headers["x-clipshare-id"] ?? ""
        let contentSig = headers["x-clipshare-content-signature"] ?? ""
        guard PairingManager.shared.verifyPayload(peerId: senderId, signature: contentSig, payload: body) else {
            sendJSON(["error": "Notification content proof is invalid"], statusCode: 403, connection: connection)
            return
        }
        guard let event = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            sendJSON(["error": "Invalid JSON"], statusCode: 400, connection: connection)
            return
        }
        let originId = ((event["originDeviceId"] as? String) ?? (event["sourceId"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let notificationId = ((event["notificationId"] as? String) ?? (event["id"] as? String) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let rawAction = ((event["action"] as? String) ?? "upsert").lowercased()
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
        guard IosMirroredNotificationStore.shared.acceptOrder(key: key, revision: revision) else {
            sendJSON(["status": "already-accepted"], connection: connection)
            return
        }

        let rawTargets = (event["targetIds"] as? [Any])?.compactMap { $0 as? String }.filter { !$0.isEmpty } ?? []
        let targetIds = Set(rawTargets)
        let deliverLocally = targetIds.isEmpty || targetIds.contains(deviceId)

        if deliverLocally {
            if action == "remove" || action == "dismiss" {
                IosMirroredNotificationStore.shared.remove(sourceId: originId, notificationId: notificationId)
            } else {
                let sourceName = (event["originDeviceName"] as? String)
                    ?? (event["sourceName"] as? String)
                    ?? PairingManager.shared.peer(for: originId)?.name
                    ?? "Trusted Device"
                let rawCallActions = (event["callActions"] as? [[String: Any]]) ?? []
                let callActions = rawCallActions.compactMap { entry -> MirroredCallAction? in
                    guard let id = entry["id"] as? String, let label = entry["label"] as? String,
                          !id.isEmpty, !label.isEmpty else { return nil }
                    return MirroredCallAction(id: id, label: label)
                }
                let item = MirroredNotificationItem(
                    key: key,
                    notificationId: notificationId,
                    sourceId: originId,
                    sourceName: sourceName,
                    packageName: (event["packageName"] as? String) ?? "",
                    appName: appName,
                    title: title,
                    message: message,
                    timestampMs: (event["timestamp"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000),
                    revision: revision,
                    appIconBase64: appIcon,
                    callNotification: (event["callNotification"] as? Bool) ?? false,
                    callPhase: (event["callPhase"] as? String) ?? "connecting",
                    callStartedAtMs: ((event["callStartedAt"] as? NSNumber)?.int64Value
                        ?? (event["callStartedAtMs"] as? NSNumber)?.int64Value ?? 0),
                    callDisplayName: (event["callDisplayName"] as? String) ?? "",
                    callActions: callActions,
                    isRead: false
                )
                IosMirroredNotificationStore.shared.upsert(item)
            }
        }

        if snap.role == "admin" {
            var relayed = event
            if action == "dismiss" { relayed["action"] = "remove" }
            relayed["originDeviceId"] = originId
            relayed["notificationId"] = notificationId
            relayed["targetIds"] = Array(targetIds)
            relayed["revision"] = revision
            let targets = PairingManager.shared.trustedPeers(getActivePeers?() ?? [])
                .filter { $0.id != senderId && $0.id != originId && (targetIds.isEmpty || targetIds.contains($0.id)) }
            for target in targets {
                Task { _ = await self.postJSON(path: "/api/notifications/event", payload: relayed, peer: target, signContent: true) }
            }
        }
        sendJSON(["status": "accepted"], connection: connection)
    }

    private func handleNotificationDismiss(headers: [String: String], body: Data, connection: NWConnection) {
        guard let payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any] else {
            sendJSON(["error": "Invalid notification dismiss payload"], statusCode: 400, connection: connection)
            return
        }
        var sourceId = (payload["sourceId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        var notificationId = (payload["notificationId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if (sourceId.isEmpty || notificationId.isEmpty),
           let key = payload["key"] as? String,
           let split = key.firstIndex(of: ":") {
            sourceId = String(key[..<split])
            notificationId = String(key[key.index(after: split)...])
        }
        guard !sourceId.isEmpty, !notificationId.isEmpty, notificationId.count <= 96 else {
            sendJSON(["error": "Invalid notification dismiss payload"], statusCode: 400, connection: connection)
            return
        }
        let senderId = headers["x-clipshare-id"] ?? ""
        let snap = PairingManager.shared.snapshot()
        let isAuthorizedSender = PairingManager.shared.isTrusted(senderId) && (snap.role == "admin" || senderId == snap.adminId)
        guard isAuthorizedSender else {
            sendJSON(["error": "Unauthorized dismiss sender"], statusCode: 403, connection: connection)
            return
        }
        let revision = (payload["revision"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000)
        _ = IosMirroredNotificationStore.shared.acceptOrder(key: "\(sourceId):\(notificationId)", revision: revision)
        IosMirroredNotificationStore.shared.remove(sourceId: sourceId, notificationId: notificationId)

        if snap.role == "admin" {
            let targets = PairingManager.shared.trustedPeers(getActivePeers?() ?? []).filter { $0.id != senderId }
            for target in targets {
                Task { _ = await self.postJSON(path: "/api/notifications/dismiss", payload: [
                    "key": "\(sourceId):\(notificationId)",
                    "sourceId": sourceId,
                    "notificationId": notificationId,
                    "revision": revision
                ], peer: target) }
            }
        }
        sendJSON(["status": "dismissed"], connection: connection)
    }

    private func handleIncomingCallAction(headers: [String: String], body: Data, connection: NWConnection) {
        guard let payload = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any],
              let notificationId = payload["notificationId"] as? String,
              let action = payload["action"] as? String,
              !notificationId.isEmpty, !action.isEmpty else {
            sendJSON(["error": "Invalid call action payload"], statusCode: 400, connection: connection)
            return
        }
        let senderId = headers["x-clipshare-id"] ?? ""
        let snap = PairingManager.shared.snapshot()
        if snap.role == "admin",
           let sourceId = payload["sourceId"] as? String,
           !sourceId.isEmpty,
           sourceId != deviceId,
           PairingManager.shared.isTrusted(senderId) {
            if let sourcePeer = resolveOnlinePeer(id: sourceId) {
                Task {
                    let ok = await self.postJSON(path: "/api/call/action", payload: [
                        "sourceId": sourceId,
                        "notificationId": notificationId,
                        "action": action
                    ], peer: sourcePeer)
                    self.sendJSON(["status": ok ? "dispatched" : "failed"], statusCode: ok ? 200 : 502, connection: connection)
                }
            } else {
                sendJSON(["error": "Call source offline"], statusCode: 502, connection: connection)
            }
            return
        }
        // iOS cannot control OS third-party/cellular calls remotely; accept protocol cleanly
        sendJSON(["status": "unsupported_on_ios"], connection: connection)
    }

    @discardableResult
    private func postJSON(path: String, payload: [String: Any], peer: DevicePeer, signContent: Bool = false) async -> Bool {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)\(path)"),
              let body = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if signContent, let sig = PairingManager.shared.signPayload(peerId: peer.id, payload: body) {
            req.setValue(sig, forHTTPHeaderField: "X-ClipShare-Content-Signature")
        }
        req.httpBody = body
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }
        do {
            let (_, resp) = try await session.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func fetchGroupDevices(adminPeer: DevicePeer) async -> [GroupDeviceInfo] {
        guard let url = URL(string: "http://\(formatURLHost(adminPeer.host)):\(adminPeer.port)/api/group/devices") else {
            return []
        }
        var req = URLRequest(url: url)
        req.timeoutInterval = 3
        guard PairingManager.shared.authorize(&req, peerId: adminPeer.id) else { return [] }
        do {
            let (data, resp) = try await session.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { return [] }
            return (try? JSONDecoder().decode([GroupDeviceInfo].self, from: data)) ?? []
        } catch {
            return []
        }
    }

    func sendTextToPeer(
        text: String,
        peer: DevicePeer,
        deviceId: String,
        deviceName: String,
        targetId: String? = nil,
        isGroupRelay: Bool = false
    ) async -> Bool {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/clipboard") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        if isGroupRelay {
            req.setValue("1", forHTTPHeaderField: "X-ClipShare-Group-Relay")
        }
        let payload = ClipboardPayload(text: text, senderId: deviceId, senderName: deviceName)
        req.httpBody = try? JSONEncoder().encode(payload)
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return false }
            let decoded = try? JSONDecoder().decode(ClipboardResponse.self, from: data)
            return decoded?.status == "received"
        } catch {
            return false
        }
    }

    func sendStagedFileToPeer(
        staged: StagedUploadFile,
        peer: DevicePeer,
        targetId: String? = nil
    ) async -> (Bool, String) {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/upload") else {
            return (false, "Invalid peer URL")
        }

        let safeName = staged.fileName
            .replacingOccurrences(of: "\"", with: "_")
            .replacingOccurrences(of: "\r", with: "")
            .replacingOccurrences(of: "\n", with: "")

        let transferId = UUID().uuidString
        let boundary = "Boundary-\(UUID().uuidString)"
        let multipartURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("multipart_\(UUID().uuidString).tmp")

        defer {
            try? FileManager.default.removeItem(at: multipartURL)
        }

        do {
            FileManager.default.createFile(atPath: multipartURL.path, contents: nil)
            let outHandle = try FileHandle(forWritingTo: multipartURL)
            defer { try? outHandle.close() }

            var header = "--\(boundary)\r\nContent-Disposition: form-data; name=\"transferId\"\r\n\r\n\(transferId)\r\n"
            header += "--\(boundary)\r\nContent-Disposition: form-data; name=\"senderName\"\r\n\r\n\(deviceName)\r\n"
            header += "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\nContent-Type: \(staged.mimeType)\r\n\r\n"
            let footer = "\r\n--\(boundary)--\r\n"

            try outHandle.write(contentsOf: Data(header.utf8))

            var hasher = SHA256()
            let inHandle = try FileHandle(forReadingFrom: staged.tempURL)
            defer { try? inHandle.close() }
            while true {
                let chunk = try inHandle.read(upToCount: 262_144) ?? Data()
                if chunk.isEmpty { break }
                hasher.update(data: chunk)
                try outHandle.write(contentsOf: chunk)
            }
            let shaHex = hasher.finalize().map { String(format: "%02x", $0) }.joined()

            try outHandle.write(contentsOf: Data(footer.utf8))
            try outHandle.synchronize()

            let fileAttrs = try? FileManager.default.attributesOfItem(atPath: multipartURL.path)
            let totalLength = (fileAttrs?[.size] as? NSNumber)?.int64Value ?? 0

            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
            req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
            req.setValue(shaHex, forHTTPHeaderField: "X-ClipShare-Sha256")
            req.setValue(deviceName, forHTTPHeaderField: "X-ClipShare-Sender-Name")
            req.setValue(safeName, forHTTPHeaderField: "X-ClipShare-File-Name")
            if let targetId, !targetId.isEmpty {
                req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
            }
            if totalLength > 0 {
                req.setValue("\(totalLength)", forHTTPHeaderField: "Content-Length")
            }
            guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return (false, "Device is not paired") }

            do {
                let (data, response) = try await session.upload(for: req, fromFile: multipartURL)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                      let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                    return (false, safeName)
                }
                return ((json["status"] as? String) == "saved", safeName)
            } catch {
                return (false, "\(safeName): \(error.localizedDescription)")
            }
        } catch {
            return (false, "Failed preparing \(safeName): \(error.localizedDescription)")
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
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
        req.setValue(deviceId, forHTTPHeaderField: "X-ClipShare-Group-Relay")
        req.setValue(senderName, forHTTPHeaderField: "X-ClipShare-Sender-Name")
        req.setValue(fileName, forHTTPHeaderField: "X-ClipShare-File-Name")
        req.setValue(sha256Hex(fileData), forHTTPHeaderField: "X-ClipShare-Sha256")
        req.httpBody = body
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }
        do {
            let (_, resp) = try await session.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func sendScreenshot(imageData: Data, fileName: String, contentHash: String, peer: DevicePeer, targetId: String? = nil) async -> Bool {
        guard !imageData.isEmpty,
              let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/upload-screenshot") else {
            return false
        }
        let boundary = "Boundary-\(UUID().uuidString)"
        var body = Data()
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"senderName\"\r\n\r\n\(deviceName)\r\n".utf8))
        if !contentHash.isEmpty {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"contentHash\"\r\n\r\n\(contentHash)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: image/png\r\n\r\n".utf8))
        body.append(imageData)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(sha256Hex(imageData), forHTTPHeaderField: "X-ClipShare-Sha256")
        req.setValue(deviceName, forHTTPHeaderField: "X-ClipShare-Sender-Name")
        req.setValue(fileName, forHTTPHeaderField: "X-ClipShare-File-Name")
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        req.httpBody = body
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }
        do {
            let (_, resp) = try await session.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func fetchMediaState(peer: DevicePeer, targetId: String? = nil) async -> MediaState? {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/media") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return nil }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try? JSONDecoder().decode(MediaState.self, from: data)
        } catch {
            return nil
        }
    }

    func controlMedia(
        peer: DevicePeer,
        action: String,
        value: Double? = nil,
        position: Double? = nil,
        sessionId: String? = nil,
        targetId: String? = nil
    ) async -> MediaState? {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/media/control") else { return nil }
        var payload: [String: Any] = ["action": action]
        if let value { payload["value"] = value }
        if let position { payload["position"] = position }
        if let sessionId, !sessionId.isEmpty { payload["sessionId"] = sessionId }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 1.5
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return nil }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let mediaDict = json["media"],
                  let mediaData = try? JSONSerialization.data(withJSONObject: mediaDict) else {
                return nil
            }
            return try? JSONDecoder().decode(MediaState.self, from: mediaData)
        } catch {
            return nil
        }
    }

    func sendPhoneMirrorFrame(jpegData: Data, peer: DevicePeer, targetId: String? = nil) async -> Bool {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/phone-mirror/frame") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        req.setValue(deviceName, forHTTPHeaderField: "X-ClipShare-Device-Name")
        req.timeoutInterval = 2.5
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        req.httpBody = jpegData
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return false }
        do {
            let (_, resp) = try await session.data(for: req)
            return (resp as? HTTPURLResponse)?.statusCode == 200
        } catch {
            return false
        }
    }

    func stopPhoneMirror(peer: DevicePeer, targetId: String? = nil) async {
        guard let url = URL(string: "http://\(formatURLHost(peer.host)):\(peer.port)/api/phone-mirror/stop") else { return }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 2.0
        if let targetId, !targetId.isEmpty {
            req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        }
        req.httpBody = Data("{}".utf8)
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return }
        _ = try? await session.data(for: req)
    }

    func sendCallAction(sourceId: String, notificationId: String, action: String, via peer: DevicePeer) async -> Bool {
        await postJSON(path: "/api/call/action", payload: [
            "sourceId": sourceId,
            "notificationId": notificationId,
            "action": action
        ], peer: peer)
    }

    func propagateNotificationDismiss(sourceId: String, notificationId: String, revision: Int64, via peer: DevicePeer) async {
        _ = await postJSON(path: "/api/notifications/dismiss", payload: [
            "key": "\(sourceId):\(notificationId)",
            "sourceId": sourceId,
            "notificationId": notificationId,
            "revision": revision
        ], peer: peer)
    }

    func pingPeer(_ peer: DevicePeer) async -> Bool {
        await postJSON(path: "/api/ring", payload: [:], peer: peer)
    }
}
