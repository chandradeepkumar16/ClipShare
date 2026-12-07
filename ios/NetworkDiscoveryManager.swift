import Foundation
import Network
import UIKit

@MainActor
final class NetworkDiscoveryManager: ObservableObject {
    @Published private(set) var peers: [DevicePeer] = []

    let deviceId: String = ClipSharePreferences.shared.deviceId
    let deviceName: String = UIDevice.current.name
    let localPort: Int
    private let candidatePorts = [52520, 52521, 52522]

    private var peersMap: [String: DevicePeer] = [:]
    private var failCounts: [String: Int] = [:]
    private var sweepTask: Task<Void, Never>?
    private var bonjourBrowser: NWBrowser?
    private var pathMonitor: NWPathMonitor?
    private var lastNetworkAvailable = true

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 0.75
        cfg.timeoutIntervalForResource = 0.75
        return URLSession(configuration: cfg)
    }()

    init(localPort: Int = 52520) {
        self.localPort = localPort
    }

    func start() {
        startPathMonitor()
        startBonjourBrowser()
        startPeriodicSweep()
    }

    func stop() {
        sweepTask?.cancel()
        sweepTask = nil
        bonjourBrowser?.cancel()
        bonjourBrowser = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasAvailable = self.lastNetworkAvailable
                self.lastNetworkAvailable = available
                if available && !wasAvailable {
                    self.bonjourBrowser?.cancel()
                    self.bonjourBrowser = nil
                    self.startBonjourBrowser()
                    self.startPeriodicSweep()
                }
            }
        }
        monitor.start(queue: .global(qos: .utility))
        pathMonitor = monitor
    }

    func addManualPeer(ip: String, port: Int = 52520) {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var targetHost = trimmed
        var explicitPort: Int?
        if let colonIdx = trimmed.lastIndex(of: ":"), !trimmed.contains("]") {
            let hostPart = String(trimmed[..<colonIdx])
            let portPart = String(trimmed[trimmed.index(after: colonIdx)...])
            if let parsed = Int(portPart), (1...65535).contains(parsed), !hostPart.contains(":") {
                targetHost = hostPart
                explicitPort = parsed
            }
        }

        ClipSharePreferences.shared.addManualHost(trimmed)
        Task {
            if let explicitPort {
                await probeDevice(ip: targetHost, port: explicitPort)
            } else {
                for p in Array(Set([port] + candidatePorts)).sorted() {
                    await probeDevice(ip: targetHost, port: p)
                }
            }
        }
    }

    // MARK: - Bonjour (_clipshare._tcp)

    private func startBonjourBrowser() {
        let params = NWParameters.tcp
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_clipshare._tcp", domain: nil), using: params)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for result in results {
                if case .service(let name, _, _, _) = result.endpoint {
                    self.resolveBonjourEndpoint(result.endpoint, fallbackName: name)
                }
            }
        }
        browser.start(queue: .global(qos: .utility))
        bonjourBrowser = browser
    }

    private nonisolated func resolveBonjourEndpoint(_ endpoint: NWEndpoint, fallbackName: String) {
        let params = NWParameters.tcp
        if let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
            ipOptions.version = .v4
        }
        let conn = NWConnection(to: endpoint, using: params)
        conn.stateUpdateHandler = { [weak self] state in
            if case .ready = state {
                if let remote = conn.currentPath?.remoteEndpoint,
                   case .hostPort(let host, let port) = remote {
                    let hostStr = "\(host)".split(separator: "%").first.map(String.init) ?? "\(host)"
                    let portInt = Int(port.rawValue)
                    Task { @MainActor [weak self] in
                        await self?.probeDevice(ip: hostStr, port: portInt)
                    }
                }
                conn.cancel()
            } else if case .failed = state {
                conn.cancel()
            }
        }
        conn.start(queue: .global(qos: .utility))
    }

    // MARK: - Subnet Sweep (mirrors Android NetworkDiscoveryManager + multi-port)

    private func startPeriodicSweep() {
        sweepTask?.cancel()
        sweepTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                // Probe saved manual hosts
                for host in ClipSharePreferences.shared.savedManualHosts {
                    self.addManualPeer(ip: host, port: self.localPort)
                }

                // First probe local host IPs & loopback across candidate ports (co-resident macOS app on Simulator)
                let localTargets = Array(Set(self.getLocalIPv4Addresses() + ["127.0.0.1"]))
                await withTaskGroup(of: Void.self) { group in
                    for ip in localTargets {
                        for p in self.candidatePorts {
                            group.addTask {
                                await self.probeDevice(ip: ip, port: p)
                            }
                        }
                    }
                }

                guard let prefix = self.getSubnetPrefix() else {
                    try? await Task.sleep(nanoseconds: 120_000_000_000)
                    continue
                }
                var targets: [(String, Int)] = []
                for i in 1...254 {
                    targets.append(("\(prefix).\(i)", 52520))
                }

                // Concurrent burst scan (chunks of 48)
                for chunkStart in stride(from: 0, to: targets.count, by: 48) {
                    if Task.isCancelled { break }
                    let chunk = targets[chunkStart..<min(chunkStart + 48, targets.count)]
                    await withTaskGroup(of: Void.self) { group in
                        for (ip, p) in chunk {
                            group.addTask {
                                await self.probeDevice(ip: ip, port: p)
                            }
                        }
                    }
                }

                try? await Task.sleep(nanoseconds: 120_000_000_000)
            }
        }
    }

    private func formatURLHost(_ host: String) -> String {
        host.contains(":") && !host.hasPrefix("[") ? "[\(host)]" : host
    }

    private func isLoopbackHost(_ host: String) -> Bool {
        host.hasPrefix("127.") || host == "::1" || host == "[::1]" || host == "localhost"
    }

    private func probeDevice(ip: String, port: Int) async {
        let urlHost = formatURLHost(ip)
        guard let url = URL(string: "http://\(urlHost):\(port)/api/ping") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 0.75

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                handleProbeFailure(ip: ip, port: port)
                return
            }

            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let id = (json["id"] as? String) ?? "\(ip):\(port)"
                if id == deviceId { return } // Ignore self

                let name = (json["name"] as? String) ?? "Device (\(ip))"
                let os = (json["os"] as? String) ?? "unknown"
                let peerPort = (json["port"] as? Int) ?? port

                let endpointKey = "\(ip):\(peerPort)"
                failCounts[endpointKey] = 0
                failCounts["\(ip):\(port)"] = 0

                if let existing = peersMap[id],
                   !isLoopbackHost(existing.host),
                   isLoopbackHost(ip),
                   existing.port == peerPort {
                    return
                }

                let peer = DevicePeer(id: id, name: name, os: os, host: urlHost, port: peerPort)
                peersMap[id] = peer
                peers = peersMap.values.sorted {
                    if $0.name.localizedCaseInsensitiveCompare($1.name) != .orderedSame {
                        return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    }
                    return $0.port < $1.port
                }
            }
        } catch {
            handleProbeFailure(ip: ip, port: port)
        }
    }

    private func handleProbeFailure(ip: String, port: Int) {
        let matching = peersMap.values.filter { $0.host == ip && $0.port == port }
        guard !matching.isEmpty else { return }

        let endpointKey = "\(ip):\(port)"
        let count = (failCounts[endpointKey] ?? 0) + 1
        failCounts[endpointKey] = count
        if count >= 3 {
            for peer in matching {
                peersMap.removeValue(forKey: peer.id)
            }
            failCounts.removeValue(forKey: endpointKey)
            peers = peersMap.values.sorted {
                if $0.name.localizedCaseInsensitiveCompare($1.name) != .orderedSame {
                    return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
                return $0.port < $1.port
            }
        }
    }

    private nonisolated func getLocalIPv4Addresses() -> [String] {
        var ips: [String] = []
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = firstAddr
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: hostname)
                if !ip.hasPrefix("127.") {
                    ips.append(ip)
                }
            }
        }
        return ips
    }

    private nonisolated func getSubnetPrefix() -> String? {
        for ip in getLocalIPv4Addresses() {
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                return "\(parts[0]).\(parts[1]).\(parts[2])"
            }
        }
        return nil
    }
}
