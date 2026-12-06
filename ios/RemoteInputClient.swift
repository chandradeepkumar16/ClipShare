import Foundation
import Network

final class RemoteInputClient {
    let peerHost: String
    let peerPort: Int

    private var udpConnection: NWConnection?
    private let queue = DispatchQueue(label: "com.clipshare.remoteinput", qos: .userInteractive)

    init(peerHost: String, peerPort: Int) {
        self.peerHost = peerHost
        self.peerPort = peerPort
        setupUDP()
    }

    deinit {
        udpConnection?.cancel()
    }

    private func setupUDP() {
        guard !peerHost.isEmpty,
              let port = NWEndpoint.Port(rawValue: UInt16(peerPort)) else { return }
        let conn = NWConnection(host: NWEndpoint.Host(peerHost), port: port, using: .udp)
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
        guard let conn = udpConnection else { return }
        guard let signed = PairingManager.shared.signedUDP(host: peerHost, command: command) else { return }
        let data = Data(signed.utf8)
        conn.send(content: data, completion: .contentProcessed { _ in })
    }
}
