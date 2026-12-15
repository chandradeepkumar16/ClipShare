import Foundation
import Network

final class RemoteInputClient {
    let peerHost: String
    let peerPort: Int
    let peerId: String?
    let targetId: String?

    private var udpConnection: NWConnection?
    private let queue = DispatchQueue(label: "com.clipshare.remoteinput", qos: .userInteractive)
    private let httpSession: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 1.5
        return URLSession(configuration: cfg)
    }()

    init(peerHost: String, peerPort: Int, peerId: String? = nil, targetId: String? = nil) {
        self.peerHost = peerHost
        self.peerPort = peerPort
        self.peerId = peerId
        self.targetId = targetId
        if targetId == nil {
            setupUDP()
        }
    }

    deinit {
        udpConnection?.cancel()
    }

    private func setupUDP() {
        let hostClean = PairingManager.normalizeAddress(peerHost)
        guard !hostClean.isEmpty,
              let port = NWEndpoint.Port(rawValue: UInt16(peerPort)) else { return }
        let conn = NWConnection(host: NWEndpoint.Host(hostClean), port: port, using: .udp)
        conn.start(queue: queue)
        udpConnection = conn
    }

    func sendMove(dx: Int, dy: Int) {
        sendUDP("move \(dx) \(dy)")
    }

    func sendClick(_ button: String = "left") {
        sendUDP("click \(button)")
    }

    func sendMouseDown(_ button: String = "left") {
        sendUDP("mdown \(button)")
    }

    func sendMouseUp(_ button: String = "left") {
        sendUDP("mup \(button)")
    }

    func sendScroll(_ delta: Int) {
        sendUDP("scroll \(delta)")
    }

    func sendSetPosNorm(x: Int, y: Int) {
        sendUDP("setpos_norm \(x) \(y)")
    }

    func sendKeyCommand(_ keySequence: String) {
        sendUDP("key \(keySequence)")
    }

    private func sendUDP(_ command: String) {
        if let targetId, let peerId {
            sendHTTPInput(command: command, peerId: peerId, targetId: targetId)
            return
        }
        guard let conn = udpConnection else { return }
        guard let signed = PairingManager.shared.signedUDP(host: peerHost, command: command) else { return }
        let data = Data(signed.utf8)
        conn.send(content: data, completion: .contentProcessed { _ in })
    }

    private func sendHTTPInput(command: String, peerId: String, targetId: String) {
        let urlHost = peerHost.contains(":") && !peerHost.hasPrefix("[") ? "[\(peerHost)]" : peerHost
        guard let url = URL(string: "http://\(urlHost):\(peerPort)/api/input") else { return }

        let trimmed = command.trimmingCharacters(in: .whitespacesAndNewlines)
        let parts = trimmed.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        var payload: [String: Any] = [:]
        switch parts.first?.lowercased() ?? "" {
        case "move" where parts.count >= 3:
            payload = ["type": "move", "dx": Int(parts[1]) ?? 0, "dy": Int(parts[2]) ?? 0]
        case "click":
            payload = ["type": "click", "button": parts.count >= 2 ? parts[1] : "left"]
        case "mdown", "mousedown":
            payload = ["type": "mousedown", "button": parts.count >= 2 ? parts[1] : "left"]
        case "mup", "mouseup":
            payload = ["type": "mouseup", "button": parts.count >= 2 ? parts[1] : "left"]
        case "scroll" where parts.count >= 2:
            payload = ["type": "scroll", "dy": Int(parts[1]) ?? 0]
        case "setpos_norm" where parts.count >= 3:
            payload = ["type": "setpos_norm", "x": Int(parts[1]) ?? 0, "y": Int(parts[2]) ?? 0]
        case "key" where parts.count >= 2:
            payload = ["type": "key", "key": parts.dropFirst().joined(separator: " ")]
        default:
            payload = ["type": "cmd", "cmd": command]
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(targetId, forHTTPHeaderField: "X-ClipShare-Target-Id")
        req.httpBody = try? JSONSerialization.data(withJSONObject: payload)
        guard PairingManager.shared.authorize(&req, peerId: peerId) else { return }
        httpSession.dataTask(with: req).resume()
    }
}
