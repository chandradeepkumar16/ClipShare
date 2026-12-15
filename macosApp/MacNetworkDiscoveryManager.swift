import Foundation
import Network

@MainActor
final class MacNetworkDiscoveryManager: ObservableObject {
    @Published private(set) var peers: [DevicePeer] = []
    @Published private(set) var isScanning = false
    @Published private(set) var networkAvailable = true

    let deviceId = MacPreferences.shared.deviceId
    let deviceName = MacPreferences.shared.deviceName
    private(set) var localPort: Int
    private let candidatePorts = [52520, 52521, 52522]

    private var peersMap: [String: DevicePeer] = [:]
    private var failCounts: [String: Int] = [:]
    private var sweepTask: Task<Void, Never>?
    private var livenessTask: Task<Void, Never>?
    private var bonjourBrowser: NWBrowser?
    private var pathMonitor: NWPathMonitor?
    private var lastInterfaceSignature: String = ""

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 0.75
        cfg.timeoutIntervalForResource = 0.75
        return URLSession(configuration: cfg)
    }()

    init(localPort: Int = 52520) {
        self.localPort = localPort
    }

    func updateLocalPort(_ newPort: Int) {
        localPort = newPort
    }

    func start() {
        lastInterfaceSignature = currentInterfaceSignature()
        startPathMonitor()
        startBonjourBrowser()
        startPeriodicSweep()
        startTrustedLivenessLoop()
    }

    func stop() {
        sweepTask?.cancel()
        sweepTask = nil
        livenessTask?.cancel()
        livenessTask = nil
        bonjourBrowser?.cancel()
        bonjourBrowser = nil
        pathMonitor?.cancel()
        pathMonitor = nil
    }

    func triggerImmediateScan() {
        Task {
            await probeTrustedSavedPeers()
            await performSingleSweep()
        }
    }

    func addManualPeer(ip: String, port: Int = 52520) {
        let trimmed = ip.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        MacPreferences.shared.addManualHost(trimmed)
        ActivityLogger.shared.log("Probing manual peer \(trimmed)...")
        Task {
            await probeManualTarget(trimmed, defaultPort: port)
        }
    }

    private func probeManualTarget(_ raw: String, defaultPort: Int) async {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var targetHost = trimmed
        var explicitPort: Int?
        if trimmed.hasPrefix("["), let closeIdx = trimmed.firstIndex(of: "]") {
            let hostPart = String(trimmed[trimmed.index(after: trimmed.startIndex)..<closeIdx])
            let afterBracket = trimmed[trimmed.index(after: closeIdx)...]
            if afterBracket.hasPrefix(":"), let parsed = Int(afterBracket.dropFirst()), (1...65535).contains(parsed) {
                targetHost = hostPart
                explicitPort = parsed
            } else {
                targetHost = hostPart
            }
        } else if let colonIdx = trimmed.lastIndex(of: ":"), !trimmed.contains("]") {
            let hostPart = String(trimmed[..<colonIdx])
            let portPart = String(trimmed[trimmed.index(after: colonIdx)...])
            if let parsed = Int(portPart), (1...65535).contains(parsed), !hostPart.contains(":") {
                targetHost = hostPart
                explicitPort = parsed
            }
        }

        if let explicitPort {
            await probeDevice(ip: targetHost, port: explicitPort)
        } else {
            for p in Array(Set([defaultPort] + candidatePorts)).sorted() {
                await probeDevice(ip: targetHost, port: p)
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
                let newSig = self.currentInterfaceSignature()
                let interfaceChanged = (newSig != self.lastInterfaceSignature)
                self.lastInterfaceSignature = newSig

                if available && (!wasAvailable || interfaceChanged) {
                    ActivityLogger.shared.log("Network changed — restarting Bonjour and re-scanning LAN peers", level: .info)
                    self.bonjourBrowser?.cancel()
                    self.bonjourBrowser = nil
                    self.startBonjourBrowser()
                    await self.probeTrustedSavedPeers()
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

    private func startTrustedLivenessLoop() {
        livenessTask?.cancel()
        livenessTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 6_000_000_000)
                if Task.isCancelled { break }
                let sig = self.currentInterfaceSignature()
                if sig != self.lastInterfaceSignature {
                    self.lastInterfaceSignature = sig
                    self.bonjourBrowser?.cancel()
                    self.bonjourBrowser = nil
                    self.startBonjourBrowser()
                    await self.probeTrustedSavedPeers()
                    await self.performSingleSweep()
                } else {
                    await self.probeTrustedSavedPeers()
                }
            }
        }
    }

    private func probeTrustedSavedPeers() async {
        let paired = PairingManager.shared.snapshot().peers
        var targets: [(String, Int)] = []
        for p in paired where !p.host.isEmpty {
            targets.append((p.host, p.port))
        }
        for p in peersMap.values where PairingManager.shared.isTrusted(p.id) {
            if !targets.contains(where: { normalizeHost($0.0) == normalizeHost(p.host) && $0.1 == p.port }) {
                targets.append((p.host, p.port))
            }
        }
        guard !targets.isEmpty else { return }
        await withTaskGroup(of: Void.self) { group in
            for (host, port) in targets {
                group.addTask {
                    await self.probeDevice(ip: host, port: port)
                }
            }
        }
    }

    func performSingleSweep() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        for manualHost in MacPreferences.shared.manualPeerHosts {
            await probeManualTarget(manualHost, defaultPort: localPort)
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

    private nonisolated func normalizeHost(_ host: String) -> String {
        var h = host.trimmingCharacters(in: .whitespacesAndNewlines)
        if h.hasPrefix("::ffff:") { h = String(h.dropFirst(7)) }
        if h.hasPrefix("[") && h.hasSuffix("]") && h.count >= 2 {
            h = String(h.dropFirst().dropLast())
        }
        if let pct = h.firstIndex(of: "%") { h = String(h[..<pct]) }
        return h
    }

    private nonisolated func formatURLHost(_ host: String) -> String {
        let h = normalizeHost(host)
        return h.contains(":") ? "[\(h)]" : h
    }

    private nonisolated func isLoopbackHost(_ host: String) -> Bool {
        let h = normalizeHost(host)
        return h.hasPrefix("127.") || h == "::1" || h == "localhost"
    }

    private nonisolated func fetchPingOutcome(ip: String, port: Int, selfId: String, session: URLSession) async -> (cleanIp: String, peer: DevicePeer?) {
        let cleanIp = normalizeHost(ip)
        let urlHost = formatURLHost(cleanIp)
        guard let url = URL(string: "http://\(urlHost):\(port)/api/ping") else { return (cleanIp, nil) }
        var req = URLRequest(url: url)
        req.timeoutInterval = 0.75

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return (cleanIp, nil)
            }
            let id = (json["id"] as? String) ?? "\(cleanIp):\(port)"
            if id == selfId { return (cleanIp, nil) }

            let name = (json["name"] as? String) ?? "Device (\(cleanIp))"
            let os = (json["os"] as? String) ?? "unknown"
            let peerPort = (json["port"] as? Int)
                ?? (json["port"] as? String).flatMap(Int.init)
                ?? port
            return (cleanIp, DevicePeer(id: id, name: name, os: os, host: urlHost, port: peerPort))
        } catch {
            return (cleanIp, nil)
        }
    }

    private func probeDevice(ip: String, port: Int) async {
        let outcome = await Task.detached(priority: .utility) { [session, deviceId] in
            await self.fetchPingOutcome(ip: ip, port: port, selfId: deviceId, session: session)
        }.value

        let cleanIp = outcome.cleanIp
        guard let peer = outcome.peer else {
            handleProbeFailure(ip: cleanIp, port: port)
            return
        }

        let endpointKey = "\(cleanIp):\(peer.port)"
        failCounts[endpointKey] = 0
        failCounts["\(cleanIp):\(port)"] = 0

        // Prefer real LAN IPv4 address over loopback when the same peer id responds on both
        if let existing = peersMap[peer.id],
           !isLoopbackHost(existing.host),
           isLoopbackHost(cleanIp),
           existing.port == peer.port {
            return
        }

        // Evict stale UUIDs previously seen at the same (host, port) e.g. after reinstall
        let staleIds = peersMap.values
            .filter { $0.id != peer.id && normalizeHost($0.host) == cleanIp && $0.port == peer.port }
            .map(\.id)
        for staleId in staleIds {
            peersMap.removeValue(forKey: staleId)
        }

        let isNew = peersMap[peer.id] == nil
        let previousPeer = peersMap[peer.id]
        if previousPeer != peer {
            peersMap[peer.id] = peer
            PairingManager.shared.refreshPeerEndpoint(id: peer.id, name: peer.name, host: cleanIp, port: peer.port)
            let sorted = peersMap.values.sorted {
                if $0.name.localizedCaseInsensitiveCompare($1.name) != .orderedSame {
                    return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
                return $0.port < $1.port
            }
            if sorted != peers {
                peers = sorted
            }
        }
        if isNew {
            ActivityLogger.shared.log("Discovered \(peer.name) (\(peer.os.uppercased())) at \(cleanIp):\(peer.port)", level: .success)
        }
    }

    private func handleProbeFailure(ip: String, port: Int) {
        let cleanIp = normalizeHost(ip)
        let matching = peersMap.values.filter { normalizeHost($0.host) == cleanIp && $0.port == port }
        guard !matching.isEmpty else { return }

        let endpointKey = "\(cleanIp):\(port)"
        let count = (failCounts[endpointKey] ?? 0) + 1
        failCounts[endpointKey] = count
        if count >= 3 {
            for peer in matching {
                peersMap.removeValue(forKey: peer.id)
                ActivityLogger.shared.log("Disconnected \(peer.name) (\(cleanIp):\(port))", level: .warn)
            }
            failCounts.removeValue(forKey: endpointKey)
            let sorted = peersMap.values.sorted {
                if $0.name.localizedCaseInsensitiveCompare($1.name) != .orderedSame {
                    return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
                }
                return $0.port < $1.port
            }
            if sorted != peers {
                peers = sorted
            }
        }
    }

    private nonisolated func currentInterfaceSignature() -> String {
        getLocalIPv4Addresses().sorted().joined(separator: ",")
    }

    private nonisolated func getLocalIPv4Addresses() -> [String] {
        var ips = Set<String>()
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&ifaddr) == 0, let first = ifaddr else { return [] }
        defer { freeifaddrs(ifaddr) }

        let ignoredPrefixes = ["utun", "awdl", "llw", "bridge", "ipsec", "ppp", "tap", "tun", "vmnet", "vboxnet", "gif", "stf", "anpi"]
        var ptr: UnsafeMutablePointer<ifaddrs>? = first
        while let current = ptr {
            defer { ptr = current.pointee.ifa_next }
            let flags = Int32(current.pointee.ifa_flags)
            guard (flags & IFF_UP) != 0, (flags & IFF_LOOPBACK) == 0 else { continue }
            let ifName = String(cString: current.pointee.ifa_name).lowercased()
            if ignoredPrefixes.contains(where: { ifName.hasPrefix($0) }) { continue }
            guard let addr = current.pointee.ifa_addr, addr.pointee.sa_family == UInt8(AF_INET) else { continue }

            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: host)
                if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") {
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
