import Foundation

/// Mirrors Android's SharedPreferences("clipshare_prefs") for device ID and saved peers.
final class ClipSharePreferences {
    static let shared = ClipSharePreferences()
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let deviceId = "clipshare_device_id"
        static let manualPeers = "clipshare_manual_peers"
        static let autoSyncScreenshots = "clipshare_auto_sync_screenshots"
        static let mirroredNotificationsEnabled = "clipshare_mirrored_notifications_enabled"
        static let dynamicIslandEnabled = "clipshare_dynamic_island_enabled"
    }

    private init() {}

    var autoSyncScreenshots: Bool {
        get {
            if defaults.object(forKey: Keys.autoSyncScreenshots) == nil { return true }
            return defaults.bool(forKey: Keys.autoSyncScreenshots)
        }
        set { defaults.set(newValue, forKey: Keys.autoSyncScreenshots) }
    }

    var mirroredNotificationsEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.mirroredNotificationsEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.mirroredNotificationsEnabled)
        }
        set { defaults.set(newValue, forKey: Keys.mirroredNotificationsEnabled) }
    }

    var dynamicIslandEnabled: Bool {
        get {
            if defaults.object(forKey: Keys.dynamicIslandEnabled) == nil { return true }
            return defaults.bool(forKey: Keys.dynamicIslandEnabled)
        }
        set { defaults.set(newValue, forKey: Keys.dynamicIslandEnabled) }
    }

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

    func isTrusted(peerId: String) -> Bool {
        !peerId.isEmpty && PairingManager.shared.isTrusted(peerId) && defaults.bool(forKey: "screenshot_peer_\(peerId)")
    }

    func setTrusted(peerId: String, trusted: Bool) {
        guard !peerId.isEmpty, PairingManager.shared.isTrusted(peerId) else { return }
        defaults.set(trusted, forKey: "screenshot_peer_\(peerId)")
    }
}
