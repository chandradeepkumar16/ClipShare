import AudioToolbox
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
                    state.path = rawPath.split(separator: "?").first.map(String.init) ?? rawPath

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

                    if (hdrs["expect"] ?? "").lowercased().contains("100-continue") {
                        connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
                    }
                }
            }

            if state.headersParsed && !state.hasRouted {
                if state.isChunked {
                    let rawBody = state.data.subdata(in: state.bodyStart..<state.data.count)
                    if let decodedBody = self.decodeChunkedBodyIfComplete(rawBody) {
                        state.hasRouted = true
                        self.routeRequest(method: state.method, path: state.path, headers: state.headers, body: decodedBody, connection: connection)
                        return
                    }
                } else if state.data.count >= state.bodyStart + state.contentLength {
                    state.hasRouted = true
                    let body = state.contentLength > 0
                        ? state.data.subdata(in: state.bodyStart..<(state.bodyStart + state.contentLength))
                        : Data()
                    self.routeRequest(method: state.method, path: state.path, headers: state.headers, body: body, connection: connection)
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

    private func routeRequest(method: String, path: String, headers: [String: String], body: Data, connection: NWConnection) {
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

        case ("POST", "/api/clipboard"):
            if let payload = try? JSONDecoder().decode(ClipboardPayload.self, from: body) {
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
                    if PairingManager.shared.snapshot().role == "admin" {
                        let others = PairingManager.shared.trustedPeers(getActivePeers?() ?? []).filter { $0.id != payload.senderId }
                        for peer in others {
                            Task { _ = await self.sendTextToPeer(text: payload.text, peer: peer,
                                                                  deviceId: self.deviceId, deviceName: self.deviceName) }
                        }
                    }
                    sendJSON(["status": "received", "bytes": payload.text.utf8.count], connection: connection)
                } else {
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

            let fileParts = parts.filter { $0.fileName != nil || !$0.data.isEmpty }
                .filter { $0.fileName != nil }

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
            let senderName = parts.first(where: { $0.name == "senderName" }).flatMap { String(data: $0.data, encoding: .utf8) } ?? "Device"
            let contentHash = parts.first(where: { $0.name == "contentHash" }).flatMap { String(data: $0.data, encoding: .utf8) } ?? ""
            if let filePart = parts.first(where: { $0.fileName != nil }) {
                let fileName = filePart.fileName ?? "screenshot_\(Int(Date().timeIntervalSince1970)).png"
                let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("pending_\(UUID().uuidString)_\(fileName)")
                do {
                    try filePart.data.write(to: tempURL, options: [.atomic])
                    let pending = PendingScreenshot(
                        senderName: senderName,
                        fileName: fileName,
                        tempURL: tempURL,
                        contentHash: contentHash
                    )
                    DispatchQueue.main.async {
                        self.onIncomingScreenshot?(pending)
                    }
                    sendJSON(["status": "pending"], connection: connection)
                } catch {
                    sendJSON(["status": "failed"], statusCode: 500, connection: connection)
                }
            } else {
                sendJSON(["status": "failed"], statusCode: 400, connection: connection)
            }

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
        case 404: statusText = "Not Found"
        case 422: statusText = "Unprocessable Entity"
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

    // MARK: - Outgoing HTTP Requests

    func sendTextToPeer(text: String, peer: DevicePeer, deviceId: String, deviceName: String) async -> Bool {
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/api/clipboard") else { return false }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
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

    func sendStagedFileToPeer(staged: StagedUploadFile, peer: DevicePeer) async -> (Bool, String) {
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/api/upload") else {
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
            header += "--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(safeName)\"\r\nContent-Type: \(staged.mimeType)\r\n\r\n"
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
            return (false, "Failed preparing \(safeName): \(error.localizedDescription)")
        }

        let fileAttrs = try? FileManager.default.attributesOfItem(atPath: multipartURL.path)
        let totalLength = (fileAttrs?[.size] as? NSNumber)?.int64Value ?? 0

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        req.setValue(transferId, forHTTPHeaderField: "X-ClipShare-Transfer-Id")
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
    }

    func fetchMediaState(peer: DevicePeer) async -> MediaState? {
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/api/media") else { return nil }
        var req = URLRequest(url: url)
        req.timeoutInterval = 1.5
        guard PairingManager.shared.authorize(&req, peerId: peer.id) else { return nil }
        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            return try? JSONDecoder().decode(MediaState.self, from: data)
        } catch {
            return nil
        }
    }

    func controlMedia(peer: DevicePeer, action: String) async -> MediaState? {
        guard let url = URL(string: "http://\(peer.host):\(peer.port)/api/media/control") else { return nil }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.timeoutInterval = 1.5
        req.httpBody = try? JSONSerialization.data(withJSONObject: ["action": action])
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
}
