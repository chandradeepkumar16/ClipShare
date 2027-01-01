import CryptoKit
import Foundation

struct PairingPeer: Codable, Identifiable, Equatable {
    let id: String
    var name: String
    var host: String
    var port: Int
    var key: String
}

struct PairingPending: Equatable {
    let requestId: String
    let name: String
    let code: String?
}

struct PairingSnapshot: Equatable {
    let role: String
    let adminId: String?
    let peers: [PairingPeer]
    let incoming: PairingPending?
    let outgoing: [PairingPending]
}

enum PairingFailure: Error, LocalizedError {
    case invalid(String)
    var errorDescription: String? {
        if case .invalid(let message) = self { return message }
        return "Pairing failed"
    }
}

final class PairingManager {
    static let shared = PairingManager()
    static let changed = Notification.Name("ClipSharePairingChanged")
    private struct Saved: Codable { var role: String; var adminId: String?; var peers: [PairingPeer]; var lastFinalizedRequestId: String? }
    private struct Incoming {
        var requestId: String; var adminId: String; var adminName: String
        var adminPort: Int; var host: String; var publicKey: Data; var expires: Date
    }
    private struct Outgoing {
        var requestId: String; var peer: PairingPeer; var privateKey: P256.KeyAgreement.PrivateKey
        var secret: Data?; var code: String?; var expires: Date
    }
    private let lock = NSLock()
    private let defaults = UserDefaults.standard
    private let storeKey = "clipshare_pairing_v1"
    private var role = "unpaired"
    private var relinquishing = false
    private var adminId: String?
    private var peers: [String: PairingPeer] = [:]
    private var incoming: Incoming?
    private var outgoing: [String: Outgoing] = [:]
    private var provisional: PairingPeer?
    private var provisionalRequestId: String?
    private var lastFinalizedRequestId: String?
    private var usedNonces: [String: Date] = [:]
    private var deviceId = ""
    private var deviceName = ""
    private var port = 52520

    private init() {
        if let data = defaults.data(forKey: storeKey), let saved = try? JSONDecoder().decode(Saved.self, from: data),
           ["admin", "member"].contains(saved.role) {
            role = saved.role; adminId = saved.adminId; lastFinalizedRequestId = saved.lastFinalizedRequestId
            peers = Dictionary(uniqueKeysWithValues: saved.peers.map { ($0.id, $0) })
        }
    }
    private func changedState() {
        DispatchQueue.main.async { NotificationCenter.default.post(name: Self.changed, object: nil) }
    }
    private func saveLocked() {
        if let data = try? JSONEncoder().encode(Saved(role: role, adminId: adminId, peers: Array(peers.values),
                                                     lastFinalizedRequestId: lastFinalizedRequestId)) {
            defaults.set(data, forKey: storeKey)
        }
    }
    func configure(deviceId: String, deviceName: String, port: Int) {
        lock.lock(); defer { lock.unlock() }
        self.deviceId = deviceId; self.deviceName = deviceName; self.port = port
    }
    func snapshot() -> PairingSnapshot {
        lock.lock(); defer { lock.unlock() }
        let now = Date()
        let pending = incoming.flatMap { item -> PairingPending? in
            guard item.expires > now else { return nil }
            let code = provisional.flatMap { Data(base64Encoded: $0.key) }.map(codeFor)
            return PairingPending(requestId: item.requestId, name: item.adminName, code: code)
        }
        let sent = outgoing.values.filter { $0.expires > now }.map {
            PairingPending(requestId: $0.requestId, name: $0.peer.name, code: $0.code)
        }
        return PairingSnapshot(role: role, adminId: adminId, peers: Array(peers.values), incoming: pending, outgoing: sent)
    }
    func isTrusted(_ id: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return peers[id] != nil && (role == "admin" || id == adminId)
    }
    func peer(for id: String) -> PairingPeer? {
        lock.lock(); defer { lock.unlock() }
        return peers[id]
    }
    func refreshPeerEndpoint(id: String, name: String, host: String, port: Int) {
        let normalized = normalizeAddress(host)
        guard !id.isEmpty, !normalized.isEmpty, (1...65535).contains(port) else { return }
        lock.lock()
        guard var existing = peers[id], (role == "admin" || id == adminId) else { lock.unlock(); return }
        let updatedName = name.isEmpty ? existing.name : String(name.prefix(80))
        if existing.host != normalized || existing.port != port || existing.name != updatedName {
            existing.host = normalized
            existing.port = port
            existing.name = updatedName
            peers[id] = existing
            saveLocked()
            lock.unlock()
            changedState()
        } else {
            lock.unlock()
        }
    }
    func trustedPeers(_ candidates: [DevicePeer]) -> [DevicePeer] { candidates.filter { isTrusted($0.id) } }
    func becomeAdmin() throws {
        lock.lock(); defer { lock.unlock() }
        guard role == "unpaired" else { throw PairingFailure.invalid("Leave the existing group first") }
        role = "admin"; saveLocked(); changedState()
    }
    func relinquishAdmin() async throws {
        lock.lock()
        guard role == "admin", !relinquishing else { lock.unlock(); throw PairingFailure.invalid("This device is not the admin or removal is in progress") }
        relinquishing = true
        outgoing.removeAll(); incoming = nil; provisional = nil; provisionalRequestId = nil
        let memberIds = Array(peers.keys)
        lock.unlock()
        await withTaskGroup(of: Void.self) { group in
            for id in memberIds {
                group.addTask { await self.revoke(id) }
            }
        }
        lock.lock()
        role = "unpaired"; adminId = nil; lastFinalizedRequestId = nil; peers.removeAll()
        relinquishing = false
        saveLocked(); lock.unlock(); changedState()
    }
    static func normalizeAddress(_ address: String) -> String {
        var cleaned = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if let pct = cleaned.firstIndex(of: "%"), !cleaned[pct...].contains("]") {
            cleaned = String(cleaned[..<pct])
        }
        if cleaned.hasPrefix("[") && cleaned.hasSuffix("]") && cleaned.count >= 2 {
            cleaned = String(cleaned.dropFirst().dropLast())
        }
        if let pct = cleaned.firstIndex(of: "%") {
            cleaned = String(cleaned[..<pct])
        }
        if cleaned.lowercased().hasPrefix("::ffff:") {
            cleaned = String(cleaned.dropFirst(7))
        }
        return cleaned
    }
    private func normalizeAddress(_ address: String) -> String { Self.normalizeAddress(address) }
    private func makeURL(_ host: String, _ port: Int, _ path: String) throws -> URL {
        let stripped = normalizeAddress(host)
        let h = stripped.contains(":") ? "[\(stripped)]" : stripped
        guard let url = URL(string: "http://\(h):\(port)\(path)") else { throw PairingFailure.invalid("Invalid device address") }
        return url
    }
    private func post(_ host: String, _ port: Int, _ path: String, _ body: [String: Any], _ headers: [String: String] = [:]) async throws -> [String: Any] {
        var request = URLRequest(url: try makeURL(host, port, path))
        request.httpMethod = "POST"; request.timeoutInterval = 4
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let (data, response) = try await URLSession.shared.data(for: request)
        let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw PairingFailure.invalid(json["error"] as? String ?? "Pairing request failed")
        }
        return json
    }
    private func derive(_ shared: SharedSecret, _ requestId: String) -> Data {
        let raw = shared.withUnsafeBytes { Data($0) }
        return Data(SHA256.hash(data: raw + Data("ClipShare pairing v1".utf8) + Data(requestId.utf8)))
    }
    private func codeFor(_ key: Data) -> String {
        let digest = Data(SHA256.hash(data: key + Data("code".utf8)))
        let number = digest.prefix(4).reduce(UInt32(0)) { ($0 << 8) | UInt32($1) } % 1_000_000
        return String(format: "%06u", number)
    }
    func invite(_ peer: DevicePeer) async throws {
        lock.lock()
        guard role == "admin", !relinquishing, peers[peer.id] == nil else { lock.unlock(); throw PairingFailure.invalid("Choose an unpaired nearby device") }
        let requestId = UUID().uuidString.lowercased()
        let privateKey = P256.KeyAgreement.PrivateKey()
        let record = PairingPeer(id: peer.id, name: peer.name, host: peer.host, port: peer.port, key: "")
        outgoing[requestId] = Outgoing(requestId: requestId, peer: record, privateKey: privateKey,
                                       secret: nil, code: nil, expires: Date().addingTimeInterval(120))
        let localId = deviceId, localName = deviceName, localPort = port
        lock.unlock(); changedState()
        do {
            _ = try await post(peer.host, peer.port, "/api/pair/request", [
                "requestId": requestId, "adminId": localId, "adminName": localName,
                "adminPort": localPort, "publicKey": privateKey.publicKey.x963Representation.base64EncodedString()
            ])
        } catch {
            lock.lock(); outgoing.removeValue(forKey: requestId); lock.unlock(); changedState()
            throw error
        }
    }
    func receiveRequest(_ json: [String: Any], host: String) throws {
        guard let requestId = json["requestId"] as? String, UUID(uuidString: requestId) != nil,
              let adminId = json["adminId"] as? String, !adminId.isEmpty,
              let adminName = json["adminName"] as? String, !adminName.isEmpty,
              let adminPort = json["adminPort"] as? Int, (1...65535).contains(adminPort),
              let encoded = json["publicKey"] as? String, let key = Data(base64Encoded: encoded), key.count == 65,
              (try? P256.KeyAgreement.PublicKey(x963Representation: key)) != nil else {
            throw PairingFailure.invalid("Invalid invitation")
        }
        lock.lock(); defer { lock.unlock() }
        guard role == "unpaired", incoming == nil || incoming!.expires < Date() else {
            throw PairingFailure.invalid("This device already has a group or invitation")
        }
        incoming = Incoming(requestId: requestId, adminId: adminId, adminName: String(adminName.prefix(80)),
                            adminPort: adminPort, host: normalizeAddress(host), publicKey: key, expires: Date().addingTimeInterval(120))
        provisional = nil; provisionalRequestId = nil; changedState()
    }
    func decline() {
        lock.lock(); incoming = nil; provisional = nil; provisionalRequestId = nil; lock.unlock(); changedState()
    }
    func accept() async throws {
        lock.lock()
        guard let item = incoming, item.expires > Date() else { lock.unlock(); throw PairingFailure.invalid("Invitation expired") }
        let localId = deviceId, localName = deviceName, localPort = port
        lock.unlock()
        let privateKey = P256.KeyAgreement.PrivateKey()
        let remote = try P256.KeyAgreement.PublicKey(x963Representation: item.publicKey)
        let secret = derive(try privateKey.sharedSecretFromKeyAgreement(with: remote), item.requestId)
        lock.lock()
        provisional = PairingPeer(id: item.adminId, name: item.adminName, host: item.host,
                                  port: item.adminPort, key: secret.base64EncodedString())
        provisionalRequestId = item.requestId
        lock.unlock(); changedState()
        do { _ = try await post(item.host, item.adminPort, "/api/pair/accept", [
            "requestId": item.requestId, "deviceId": localId, "deviceName": localName,
            "devicePort": localPort, "publicKey": privateKey.publicKey.x963Representation.base64EncodedString()
        ]) } catch {
            lock.lock(); provisional = nil; provisionalRequestId = nil; lock.unlock(); changedState()
            throw error
        }
    }
    func receiveAccept(_ json: [String: Any], host: String) throws {
        guard let requestId = json["requestId"] as? String,
              let deviceId = json["deviceId"] as? String,
              let key = Data(base64Encoded: json["publicKey"] as? String ?? ""),
              let remote = try? P256.KeyAgreement.PublicKey(x963Representation: key) else {
            throw PairingFailure.invalid("Invalid acceptance")
        }
        let normalizedRemote = normalizeAddress(host)
        lock.lock(); defer { lock.unlock() }
        guard var item = outgoing[requestId], item.expires > Date(),
              item.peer.id == deviceId, normalizeAddress(item.peer.host) == normalizedRemote else {
            throw PairingFailure.invalid("Invitation peer mismatch")
        }
        let secret = derive(try item.privateKey.sharedSecretFromKeyAgreement(with: remote), requestId)
        item.secret = secret; item.code = codeFor(secret)
        item.peer.name = String((json["deviceName"] as? String ?? item.peer.name).prefix(80))
        item.peer.port = json["devicePort"] as? Int ?? item.peer.port
        outgoing[requestId] = item; changedState()
    }
    func confirm(_ requestId: String) async throws {
        lock.lock()
        guard let item = outgoing[requestId], let secret = item.secret, item.expires > Date() else {
            lock.unlock(); throw PairingFailure.invalid("Waiting for peer acceptance or invitation expired")
        }
        let localId = deviceId
        lock.unlock()
        let headers = signWithKey(secret, id: localId, method: "POST", path: "/api/pair/finalize")
        let result = try await post(item.peer.host, item.peer.port, "/api/pair/finalize", ["requestId": requestId], headers)
        guard result["status"] as? String == "paired" else { throw PairingFailure.invalid("Peer did not confirm pairing") }
        lock.lock()
        guard role == "admin", !relinquishing, outgoing[requestId] != nil else {
            lock.unlock(); throw PairingFailure.invalid("Invitation was cancelled")
        }
        var trusted = item.peer; trusted.key = secret.base64EncodedString()
        peers[trusted.id] = trusted; outgoing.removeValue(forKey: requestId); saveLocked()
        lock.unlock(); changedState()
    }
    func finalize(_ requestId: String, headers: [String: String]) throws {
        lock.lock(); defer { lock.unlock() }
        if role == "member", lastFinalizedRequestId == requestId,
           verifyLocked(headers, "POST", "/api/pair/finalize") { return }
        guard let item = incoming, item.requestId == requestId, item.expires > Date(),
              let candidate = provisional, provisionalRequestId == requestId,
              verifyLocked(headers, "POST", "/api/pair/finalize", candidate) else {
            throw PairingFailure.invalid("Invalid pairing proof")
        }
        role = "member"; adminId = candidate.id; peers[candidate.id] = candidate
        lastFinalizedRequestId = requestId
        incoming = nil; provisional = nil; provisionalRequestId = nil
        saveLocked(); changedState()
    }
    func revoke(_ id: String) async {
        lock.lock(); let peer = peers[id], localId = deviceId; lock.unlock()
        if let peer, let key = Data(base64Encoded: peer.key) {
            let headers = signWithKey(key, id: localId, method: "POST", path: "/api/pair/revoke")
            _ = try? await post(peer.host, peer.port, "/api/pair/revoke", [:], headers)
        }
        receiveRevoke(id)
    }
    func receiveRevoke(_ id: String) {
        lock.lock(); peers.removeValue(forKey: id)
        if role == "member" { role = "unpaired"; adminId = nil; lastFinalizedRequestId = nil }
        saveLocked(); lock.unlock(); changedState()
    }
    private func signWithKey(_ key: Data, id: String, method: String, path: String) -> [String: String] {
        let time = String(Int64(Date().timeIntervalSince1970 * 1000))
        let nonce = (0..<12).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        let message = "\(method.uppercased())\n\(path)\n\(time)\n\(nonce)"
        let mac = HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key))
        return ["X-ClipShare-Id": id, "X-ClipShare-Time": time, "X-ClipShare-Nonce": nonce,
                "X-ClipShare-Signature": mac.map { String(format: "%02x", $0) }.joined()]
    }
    func signedHeaders(peerId: String, method: String, path: String) -> [String: String]? {
        lock.lock(); let peer = peers[peerId], localId = deviceId, allowed = role == "admin" || peerId == adminId; lock.unlock()
        guard allowed, let peer, let key = Data(base64Encoded: peer.key) else { return nil }
        return signWithKey(key, id: localId, method: method, path: path)
    }
    func signPayload(peerId: String, payload: Data) -> String? {
        lock.lock(); let peer = peers[peerId], allowed = role == "admin" || peerId == adminId; lock.unlock()
        guard allowed, let peer, let key = Data(base64Encoded: peer.key) else { return nil }
        let mac = HMAC<SHA256>.authenticationCode(for: payload, using: SymmetricKey(data: key))
        return mac.map { String(format: "%02x", $0) }.joined()
    }
    func verifyPayload(peerId: String, signature: String, payload: Data) -> Bool {
        lock.lock(); let peer = peers[peerId], allowed = role == "admin" || peerId == adminId; lock.unlock()
        guard allowed, let peer, peer.id == peerId, let key = Data(base64Encoded: peer.key),
              signature.count == 64, let supplied = Data(hex: signature.lowercased()) else { return false }
        let expected = Data(HMAC<SHA256>.authenticationCode(for: payload, using: SymmetricKey(data: key)))
        return expected.constantTimeEqual(supplied)
    }
    func authorize(_ request: inout URLRequest, peerId: String) -> Bool {
        guard let url = request.url,
              let headers = signedHeaders(peerId: peerId, method: request.httpMethod ?? "GET", path: url.path) else { return false }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        return true
    }
    private func verifyLocked(_ headers: [String: String], _ method: String, _ path: String, _ candidate: PairingPeer? = nil) -> Bool {
        let id = headers["x-clipshare-id"] ?? ""
        let peer = candidate ?? peers[id]
        guard let peer, peer.id == id, candidate != nil || role == "admin" || id == adminId,
              let key = Data(base64Encoded: peer.key),
              let time = headers["x-clipshare-time"], let stamp = Int64(time), time.count == 13,
              abs(Int64(Date().timeIntervalSince1970 * 1000) - stamp) <= 60_000,
              let nonce = headers["x-clipshare-nonce"], nonce.count == 24,
              let supplied = headers["x-clipshare-signature"], supplied.count == 64,
              let suppliedData = Data(hex: supplied), usedNonces["\(id):\(nonce)"] == nil else { return false }
        let message = "\(method.uppercased())\n\(path)\n\(time)\n\(nonce)"
        let expected = Data(HMAC<SHA256>.authenticationCode(for: Data(message.utf8), using: SymmetricKey(data: key)))
        guard expected.constantTimeEqual(suppliedData) else { return false }
        usedNonces["\(id):\(nonce)"] = Date()
        if usedNonces.count > 4096 { usedNonces = usedNonces.filter { Date().timeIntervalSince($0.value) < 120 } }
        return true
    }
    func verify(_ headers: [String: String], method: String, path: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return verifyLocked(headers, method, path)
    }
    func signedUDP(host: String, command: String) -> String? {
        let target = normalizeAddress(host)
        lock.lock(); let peer = peers.values.first { normalizeAddress($0.host) == target }; lock.unlock()
        guard let peer, let h = signedHeaders(peerId: peer.id, method: "UDP", path: command) else { return nil }
        return "CS1|\(h["X-ClipShare-Id"]!)|\(h["X-ClipShare-Time"]!)|\(h["X-ClipShare-Nonce"]!)|\(command):\(h["X-ClipShare-Signature"]!)"
    }
    func verifyUDPSender(_ packet: String) -> (peerId: String, command: String)? {
        let parts = packet.split(separator: "|", maxSplits: 4).map(String.init)
        guard parts.count == 5, parts[0] == "CS1", let colon = parts[4].lastIndex(of: ":") else { return nil }
        let command = String(parts[4][..<colon]), mac = String(parts[4][parts[4].index(after: colon)...])
        let h = ["x-clipshare-id": parts[1], "x-clipshare-time": parts[2],
                 "x-clipshare-nonce": parts[3], "x-clipshare-signature": mac]
        return verify(h, method: "UDP", path: command) ? (parts[1], command) : nil
    }
    func verifyUDP(_ packet: String) -> String? {
        verifyUDPSender(packet)?.command
    }
}

private extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = [], index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte); index = next
        }
        self.init(bytes)
    }
    func constantTimeEqual(_ other: Data) -> Bool {
        guard count == other.count else { return false }
        var difference: UInt8 = 0
        for (a, b) in zip(self, other) { difference |= a ^ b }
        return difference == 0
    }
}
