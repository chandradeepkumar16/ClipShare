import Foundation

enum FullScreenNotchBehavior: String, CaseIterable, Identifiable {
    case autoAdapt = "auto_adapt"
    case alwaysShow = "always_show"
    case hideInFullScreen = "hide"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .autoAdapt: return "Auto-Adapt (Compact Bezel)"
        case .alwaysShow: return "Keep Standard Notch Wings"
        case .hideInFullScreen: return "Hide in Full-Screen Apps"
        }
    }
}

final class MacPreferences {
    static let shared = MacPreferences()
    private let defaults = UserDefaults.standard

    private enum Keys {
        static let deviceId = "clipshare_mac_device_id"
        static let autoSyncClipboard = "clipshare_mac_auto_sync_clipboard"
        static let autoSyncScreenshots = "clipshare_mac_auto_sync_screenshots"
        static let keepRunningInMenuBar = "clipshare_mac_keep_menu_bar"
        static let notificationsEnabled = "clipshare_mac_notifications"
        static let alwaysShowNotch = "clipshare_mac_always_show_notch"
        static let fullScreenNotchBehavior = "clipshare_mac_fullscreen_notch_behavior"
        static let downloadBookmark = "clipshare_mac_download_bookmark"
        static let manualPeers = "clipshare_mac_manual_peers"
        static let screenshotHashes = "clipshare_mac_ss_hashes"
        static let initializedDefaults = "clipshare_mac_defaults_init"
        static let notchDefaultMigratedV3 = "clipshare_mac_notch_default_v3"
    }

    private init() {
        if !defaults.bool(forKey: Keys.initializedDefaults) {
            defaults.set(true, forKey: Keys.autoSyncClipboard)
            defaults.set(true, forKey: Keys.autoSyncScreenshots)
            defaults.set(true, forKey: Keys.keepRunningInMenuBar)
            defaults.set(true, forKey: Keys.notificationsEnabled)
            defaults.set(false, forKey: Keys.alwaysShowNotch)
            defaults.set(true, forKey: Keys.initializedDefaults)
            defaults.set(true, forKey: Keys.notchDefaultMigratedV3)
        } else if !defaults.bool(forKey: Keys.notchDefaultMigratedV3) {
            // Ensure Phase 3 starts in Dashboard mode without an overlapping Notch overlay by default.
            defaults.set(false, forKey: Keys.alwaysShowNotch)
            defaults.set(true, forKey: Keys.notchDefaultMigratedV3)
        }
    }

    var deviceId: String {
        if let existing = defaults.string(forKey: Keys.deviceId), !existing.isEmpty {
            return existing
        }
        let homeIdURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".clipshare_id")
        if let fileId = try? String(contentsOf: homeIdURL, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           !fileId.isEmpty {
            defaults.set(fileId, forKey: Keys.deviceId)
            return fileId
        }
        let generated = UUID().uuidString
        defaults.set(generated, forKey: Keys.deviceId)
        try? generated.write(to: homeIdURL, atomically: true, encoding: .utf8)
        return generated
    }

    var deviceName: String {
        let host = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
        let clean = host.replacingOccurrences(of: ".local", with: "")
        return "\(clean) (Mac)"
    }

    var autoSyncClipboard: Bool {
        get { defaults.bool(forKey: Keys.autoSyncClipboard) }
        set { defaults.set(newValue, forKey: Keys.autoSyncClipboard) }
    }

    var autoSyncScreenshots: Bool {
        get { defaults.bool(forKey: Keys.autoSyncScreenshots) }
        set { defaults.set(newValue, forKey: Keys.autoSyncScreenshots) }
    }

    var keepRunningInMenuBar: Bool {
        get { defaults.bool(forKey: Keys.keepRunningInMenuBar) }
        set { defaults.set(newValue, forKey: Keys.keepRunningInMenuBar) }
    }

    var notificationsEnabled: Bool {
        get { defaults.bool(forKey: Keys.notificationsEnabled) }
        set { defaults.set(newValue, forKey: Keys.notificationsEnabled) }
    }

    var alwaysShowNotch: Bool {
        get { defaults.bool(forKey: Keys.alwaysShowNotch) }
        set { defaults.set(newValue, forKey: Keys.alwaysShowNotch) }
    }

    var fullScreenNotchBehavior: FullScreenNotchBehavior {
        get {
            guard let raw = defaults.string(forKey: Keys.fullScreenNotchBehavior),
                  let val = FullScreenNotchBehavior(rawValue: raw) else {
                return .autoAdapt
            }
            return val
        }
        set { defaults.set(newValue.rawValue, forKey: Keys.fullScreenNotchBehavior) }
    }

    var downloadFolderBookmark: Data? {
        get { defaults.data(forKey: Keys.downloadBookmark) }
        set { defaults.set(newValue, forKey: Keys.downloadBookmark) }
    }

    var manualPeerHosts: [String] {
        get { defaults.stringArray(forKey: Keys.manualPeers) ?? [] }
        set { defaults.set(newValue, forKey: Keys.manualPeers) }
    }

    func addManualHost(_ host: String) {
        let trimmed = host.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = manualPeerHosts
        if !list.contains(trimmed) {
            list.append(trimmed)
            manualPeerHosts = list
        }
    }

    func removeManualHost(_ host: String) {
        manualPeerHosts = manualPeerHosts.filter { $0 != host }
    }

    var broadcastedScreenshotHashes: [String] {
        get { defaults.stringArray(forKey: Keys.screenshotHashes) ?? [] }
        set {
            let trimmed = Array(newValue.suffix(100))
            defaults.set(trimmed, forKey: Keys.screenshotHashes)
        }
    }

    func recordScreenshotHash(_ hash: String) {
        guard !hash.isEmpty else { return }
        var list = broadcastedScreenshotHashes
        if !list.contains(hash) {
            list.append(hash)
            broadcastedScreenshotHashes = list
        }
    }
}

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

final class HistoryPersistenceStore {
    static let shared = HistoryPersistenceStore()
    private let lock = NSLock()
    private let fm = FileManager.default

    private var appSupportDir: URL {
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipShare", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private var transfersURL: URL { appSupportDir.appendingPathComponent("transfer_history.json") }
    private var clipboardURL: URL { appSupportDir.appendingPathComponent("clipboard_history.json") }

    private init() {}

    func loadTransfers() -> [FileTransferRecord] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: transfersURL) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([FileTransferRecord].self, from: data)) ?? []
    }

    func saveTransfers(_ items: [FileTransferRecord]) {
        lock.lock()
        defer { lock.unlock() }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(Array(items.prefix(100))) {
            try? data.write(to: transfersURL, options: [.atomic])
        }
    }

    func loadClipboardHistory() -> [ClipboardHistoryItem] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: clipboardURL) else { return [] }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return (try? dec.decode([ClipboardHistoryItem].self, from: data)) ?? []
    }

    func saveClipboardHistory(_ items: [ClipboardHistoryItem]) {
        lock.lock()
        defer { lock.unlock() }
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted]
        if let data = try? enc.encode(Array(items.prefix(50))) {
            try? data.write(to: clipboardURL, options: [.atomic])
        }
    }
}
