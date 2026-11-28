import Foundation

/// Mirrors Android's SharedPreferences("clipshare_prefs") for device ID and saved peers.
final class ClipSharePreferences {
    static let shared = ClipSharePreferences()
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let deviceId = "clipshare_device_id"
        static let manualPeers = "clipshare_manual_peers"
    }

    private init() {}

    var deviceId: String {
        if let existing = defaults.string(forKey: Keys.deviceId), !existing.isEmpty {
            return existing
        }
        let created = UUID().uuidString
        defaults.set(created, forKey: Keys.deviceId)
        return created
    }

    var savedManualHosts: [String] {
        get { defaults.stringArray(forKey: Keys.manualPeers) ?? [] }
        set { defaults.set(newValue, forKey: Keys.manualPeers) }
    }

    func addManualHost(_ host: String) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var current = savedManualHosts
        if !current.contains(trimmed) {
            current.append(trimmed)
            savedManualHosts = current
        }
    }
}

/// Mirrors Android's TrustStore (SharedPreferences("clipshare_trust")).
final class TrustStore {
    static let shared = TrustStore()
    private let defaults = UserDefaults.standard

    private init() {}

    func isTrusted(deviceName: String) -> Bool {
        defaults.bool(forKey: "trust_\(deviceName.trimmingCharacters(in: .whitespacesAndNewlines))")
    }

    func setTrusted(deviceName: String, trusted: Bool) {
        defaults.set(trusted, forKey: "trust_\(deviceName.trimmingCharacters(in: .whitespacesAndNewlines))")
    }
}
