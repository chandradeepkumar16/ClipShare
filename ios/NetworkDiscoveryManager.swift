import Foundation
import Network
import UIKit

@MainActor
final class NetworkDiscoveryManager: ObservableObject {
    @Published private(set) var peers: [DevicePeer] = []

    let deviceId: String = ClipSharePreferences.shared.deviceId
    let deviceName: String = UIDevice.current.name
    private(set) var localPort: Int
    private let candidatePorts = [52520, 52521, 52522]

    @Published private(set) var isScanning = false
    private var peersMap: [String: DevicePeer] = [:]
    private var failCounts: [String: Int] = [:]
    private var sweepTask: Task<Void, Never>?
    private var livenessTask: Task<Void, Never>?
    private var bonjourBrowser: NWBrowser?
    private var pathMonitor: NWPathMonitor?
    private var lastNetworkAvailable = true
    private var lastLocalIpSignature = ""

    nonisolated private static let excludedInterfacePrefixes = [
        "utun", "awdl", "llw", "bridge", "ipsec", "ppp",
        "tap", "tun", "vmnet", "vboxnet", "gif", "stf", "anpi"
    ]

    private let session: URLSession = {
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 0.75
        cfg.timeoutIntervalForResource = 0.75
        return URLSession(configuration: cfg)
    }()

    init(localPort: Int = 52520) {
        self.localPort = localPort
    }

    func updateLocalPort(_ port: Int) {
        localPort = port
    }

    func start() {
        lastLocalIpSignature = getLocalIPv4Addresses().sorted().joined(separator: ",")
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
        startPeriodicSweep()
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
        probeManualTarget(raw: ip, port: port, save: true)
    }

    private func probeManualTarget(raw: String, port: Int = 52520, save: Bool) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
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

        if save {
            ClipSharePreferences.shared.addManualHost(trimmed)
        }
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
                self.isScanning = true
                defer { self.isScanning = false }

                for host in ClipSharePreferences.shared.savedManualHosts {
                    self.probeManualTarget(raw: host, port: self.localPort, save: false)
                }

                // Probe local host IPs & loopback across candidate ports (co-resident macOS app / Simulator)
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

                let prefixes = self.getAllSubnetPrefixes()
                if !prefixes.isEmpty {
                    var targets: [(String, Int)] = []
                    for prefix in prefixes {
                        for i in 1...254 {
                            targets.append(("\(prefix).\(i)", 52520))
                        }
                    }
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
                }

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

                let currentIpSig = self.getLocalIPv4Addresses().sorted().joined(separator: ",")
                if !currentIpSig.isEmpty && currentIpSig != self.lastLocalIpSignature {
                    self.lastLocalIpSignature = currentIpSig
                    self.startBonjourBrowser()
                    self.startPeriodicSweep()
                }

                var endpoints: [(String, Int)] = []
                var seen = Set<String>()
                for peer in self.peersMap.values {
                    let key = "\(peer.host):\(peer.port)"
                    if seen.insert(key).inserted { endpoints.append((peer.host, peer.port)) }
                }
                for paired in PairingManager.shared.snapshot().peers {
                    let host = paired.host.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !host.isEmpty else { continue }
                    let key = "\(host):\(paired.port)"
                    if seen.insert(key).inserted { endpoints.append((host, paired.port)) }
                }
                if endpoints.isEmpty { continue }

                await withTaskGroup(of: Void.self) { group in
                    for (host, port) in endpoints {
                        group.addTask {
                            await self.probeDevice(ip: host, port: port)
                        }
                    }
                }
            }
        }
    }

    private func formatURLHost(_ host: String) -> String {
        let stripped = PairingManager.normalizeAddress(host)
        return stripped.contains(":") ? "[\(stripped)]" : stripped
    }

    private func isLoopbackHost(_ host: String) -> Bool {
        let norm = PairingManager.normalizeAddress(host)
        return norm.hasPrefix("127.") || norm == "::1" || norm == "localhost"
    }

    private func probeDevice(ip: String, port: Int) async {
        let urlHost = formatURLHost(ip)
        let normIP = PairingManager.normalizeAddress(ip)
        guard let url = URL(string: "http://\(urlHost):\(port)/api/ping") else { return }
        var req = URLRequest(url: url)
        req.timeoutInterval = 0.75

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                handleProbeFailure(ip: normIP, port: port)
                return
            }

            if let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] {
                let id = (json["id"] as? String) ?? "\(normIP):\(port)"
                if id == deviceId { return } // Ignore self

                let name = (json["name"] as? String) ?? "Device (\(normIP))"
                let os = (json["os"] as? String) ?? "unknown"
                let peerPort: Int
                if let intPort = json["port"] as? Int {
                    peerPort = intPort
                } else if let strPort = json["port"] as? String, let parsed = Int(strPort) {
                    peerPort = parsed
                } else {
                    peerPort = port
                }

                failCounts["\(normIP):\(peerPort)"] = 0
                failCounts["\(normIP):\(port)"] = 0

                if let existing = peersMap[id],
                   !isLoopbackHost(existing.host),
                   isLoopbackHost(normIP),
                   existing.port == peerPort {
                    return
                }

                // Evict stale UUIDs previously seen at the exact same endpoint
                let staleIds = peersMap.filter {
                    $0.key != id && PairingManager.normalizeAddress($0.value.host) == normIP && $0.value.port == peerPort
                }.map(\.key)
                for stale in staleIds {
                    peersMap.removeValue(forKey: stale)
                }

                let peer = DevicePeer(id: id, name: name, os: os, host: urlHost, port: peerPort)
                peersMap[id] = peer
                PairingManager.shared.refreshPeerEndpoint(id: id, name: name, host: urlHost, port: peerPort)
                publishSortedPeers()
            }
        } catch {
            handleProbeFailure(ip: normIP, port: port)
        }
    }

    private func handleProbeFailure(ip: String, port: Int) {
        let normIP = PairingManager.normalizeAddress(ip)
        let matching = peersMap.values.filter {
            PairingManager.normalizeAddress($0.host) == normIP && $0.port == port
        }
        guard !matching.isEmpty else { return }

        let endpointKey = "\(normIP):\(port)"
        let count = (failCounts[endpointKey] ?? 0) + 1
        failCounts[endpointKey] = count
        if count >= 3 {
            for peer in matching {
                peersMap.removeValue(forKey: peer.id)
            }
            failCounts.removeValue(forKey: endpointKey)
            publishSortedPeers()
        }
    }

    private func publishSortedPeers() {
        peers = peersMap.values.sorted {
            if $0.name.localizedCaseInsensitiveCompare($1.name) != .orderedSame {
                return $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending
            }
            return $0.port < $1.port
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

            let ifName = String(cString: current.pointee.ifa_name).lowercased()
            if Self.excludedInterfacePrefixes.contains(where: { ifName.hasPrefix($0) }) { continue }

            var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            if getnameinfo(addr, socklen_t(addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                let ip = String(cString: hostname)
                if !ip.hasPrefix("127.") && !ip.hasPrefix("169.254.") {
                    ips.append(ip)
                }
            }
        }
        return ips
    }

    private nonisolated func getAllSubnetPrefixes() -> [String] {
        var seen = Set<String>()
        var prefixes: [String] = []
        for ip in getLocalIPv4Addresses() {
            let parts = ip.split(separator: ".")
            if parts.count == 4 {
                let prefix = "\(parts[0]).\(parts[1]).\(parts[2])"
                if seen.insert(prefix).inserted {
                    prefixes.append(prefix)
                }
            }
        }
        return prefixes
    }
}
