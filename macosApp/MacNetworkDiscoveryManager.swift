import Foundation
import Network

@MainActor
final class MacNetworkDiscoveryManager: ObservableObject {
    @Published private(set) var peers: [DevicePeer] = []
    @Published private(set) var isScanning = false
    @Published private(set) var networkAvailable = true

    let deviceId = MacPreferences.shared.deviceId
    let deviceName = MacPreferences.shared.deviceName
    let localPort: Int
    private let candidatePorts = [52520, 52521, 52522]

    private var peersMap: [String: DevicePeer] = [:]
    private var failCounts: [String: Int] = [:]
    private var sweepTask: Task<Void, Never>?
    private var trustedHealthTask: Task<Void, Never>?
    private var bonjourBrowser: NWBrowser?
    private var pathMonitor: NWPathMonitor?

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
        startTrustedPeerHealthChecks()
    }

    func stop() {
        sweepTask?.cancel()
        sweepTask = nil
        trustedHealthTask?.cancel()
        trustedHealthTask = nil
        bonjourBrowser?.cancel()
        bonjourBrowser = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    func triggerImmediateScan() {
        Task {
            await performSingleSweep()
        }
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

        MacPreferences.shared.addManualHost(trimmed)
        ActivityLogger.shared.log("Probing manual peer \(trimmed)...")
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

    // MARK: - Network Path Monitor (auto-recover on Wi-Fi switch / wake)

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let available = path.status == .satisfied
            Task { @MainActor [weak self] in
                guard let self else { return }
                let wasAvailable = self.networkAvailable
                self.networkAvailable = available
                if available && !wasAvailable {
                    ActivityLogger.shared.log("Network reconnected — restarting Bonjour and re-scanning LAN peers", level: .info)
                    self.bonjourBrowser?.cancel()
                    self.bonjourBrowser = nil
                    self.startBonjourBrowser()
                    await self.performSingleSweep()
                } else if !available && wasAvailable {
                    ActivityLogger.shared.log("Network interface disconnected", level: .warn)
                }
            }
        }
        monitor.start(queue: .global(qos: .utility))
        pathMonitor = monitor
    }

    // MARK: - Bonjour (_clipshare._tcp)

    private func startBonjourBrowser() {
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: "_clipshare._tcp", domain: nil), using: .tcp)
        browser.browseResultsChangedHandler = { [weak self] results, _ in
            guard let self else { return }
            for result in results {
                self.resolveBonjourEndpoint(result.endpoint)
            }
        }
        browser.start(queue: .global(qos: .utility))
        bonjourBrowser = browser
    }

    private nonisolated func resolveBonjourEndpoint(_ endpoint: NWEndpoint) {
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

    // MARK: - Periodic Subnet Sweep (all active IPv4 interfaces + fallback ports)

    private func startPeriodicSweep() {
        sweepTask?.cancel()
        sweepTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.performSingleSweep()
                try? await Task.sleep(nanoseconds: 120_000_000_000)
            }
        }
    }

    /// Probe only saved group members at a short cadence so the notch reflects
    /// a real reachable peer promptly without repeating the full subnet scan.
    private func startTrustedPeerHealthChecks() {
        trustedHealthTask?.cancel()
        trustedHealthTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                await self.checkTrustedPeers()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func checkTrustedPeers() async {
        guard networkAvailable else { return }
        let pairing = PairingManager.shared.snapshot()
        let members = pairing.role == "admin"
            ? pairing.peers
            : pairing.peers.filter { $0.id == pairing.adminId }
        await withTaskGroup(of: Void.self) { group in
            for member in members {
                let active = peersMap[member.id]
                let host = active?.host ?? member.host
                let port = active?.port ?? member.port
                group.addTask { @MainActor [weak self] in
                    await self?.probeDevice(ip: host, port: port)
                }
            }
        }
    }

    func performSingleSweep() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        for manualHost in MacPreferences.shared.manualPeerHosts {
            addManualPeer(ip: manualHost, port: localPort)
        }

        // First probe co-resident local apps (e.g. iOS Simulator on the same Mac) across candidate ports
        var localTargets: [(String, Int)] = []
        let localIPs = Array(Set(getLocalIPv4Addresses() + ["127.0.0.1"]))
        for ip in localIPs {
            for port in candidatePorts {
                localTargets.append((ip, port))
            }
        }
        await withTaskGroup(of: Void.self) { group in
            for (ip, port) in localTargets {
                group.addTask {
                    await self.probeDevice(ip: ip, port: port)
                }
            }
        }

        let activePrefixes = getAllSubnetPrefixes()

        for prefix in activePrefixes {
            var targets: [(String, Int)] = []
            for i in 1...254 {
                targets.append(("\(prefix).\(i)", 52520))
            }
            for chunkStart in stride(from: 0, to: targets.count, by: 48) {
                if Task.isCancelled { return }
                let chunk = targets[chunkStart..<min(chunkStart + 48, targets.count)]
                await withTaskGroup(of: Void.self) { group in
                    for (ip, port) in chunk {
                        group.addTask {
                            await self.probeDevice(ip: ip, port: port)
                        }
                    }
                }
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

                // Prefer real LAN IPv4 address over loopback when the same peer id responds on both
                if let existing = peersMap[id],
                   !isLoopbackHost(existing.host),
                   isLoopbackHost(ip),
                   existing.port == peerPort {
                    return
                }

                let peer = DevicePeer(id: id, name: name, os: os, host: urlHost, port: peerPort)
                let isNew = peersMap[id] == nil
                peersMap[id] = peer
                peers = peersMap.values.sorted {
                    if $0.name.localizedCaseInsensitiveCompare($1.name) != .orderedSame {
                        return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                    }
                    return $0.port < $1.port
                }
                if isNew {
                    ActivityLogger.shared.log("Discovered \(name) (\(os.uppercased())) at \(ip):\(peerPort)", level: .success)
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
                ActivityLogger.shared.log("Disconnected \(peer.name) (\(ip):\(port))", level: .warn)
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
        var ips = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if !ip.hasPrefix("127.") {
                    ips.insert(ip)
                }
            }
        }
        return Array(ips)
    }

    private nonisolated func getAllSubnetPrefixes() -> [String] {
        var prefixes = Set<String>()
        for ip in getLocalIPv4Addresses() {
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                prefixes.insert("\(parts[0]).\(parts[1]).\(parts[2])")
            }
        }
        return Array(prefixes)
    }
}
