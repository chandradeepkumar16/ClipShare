import AppKit
import CryptoKit
import Foundation
import UserNotifications

final class MacNotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MacNotificationService()

    private override init() {
        super.init()
    }

    func configure() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func notify(title: String, subtitle: String? = nil, body: String) {
        guard MacPreferences.shared.notificationsEnabled else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        if let subtitle { content.subtitle = subtitle }
        content.body = body
        content.sound = .default

        let req = UNNotificationRequest(
            identifier: UUID().uuidString,
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

@MainActor
final class MacBackgroundWatchers {
    private var clipboardTimer: Timer?
    private var screenshotTimer: Timer?
    private var mediaTimer: Timer?
    private var photosTimer: Timer?
    private var pendingPurgeTimer: Timer?

    private var lastChangeCount = NSPasteboard.general.changeCount
    private var lastSyncedText = ""
    private var lastIncomingText = ""
    private var lastSeenScreenshotPath = ""
    private var isCheckingScreenshot = false
    private var recentLocalHashes: [String: Date] = [:]
    private var recentIncomingBySender: [String: Date] = [:]
    private let selfOriginWindowSeconds: TimeInterval = 25.0

    func start(
        onClipboardChanged: @escaping (String) -> Void,
        onScreenshotDetected: @escaping (URL, String, String) -> Void,
        onPollMedia: @escaping () -> Void,
        onRefreshPhotos: @escaping () -> Void,
        onPurgeStalePending: @escaping () -> Void
    ) {
        stop()

        clipboardTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, MacPreferences.shared.autoSyncClipboard else { return }
                let pb = NSPasteboard.general
                guard pb.changeCount != self.lastChangeCount else { return }
                self.lastChangeCount = pb.changeCount

                guard let text = pb.string(forType: .string),
                      !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }

                if text == self.lastIncomingText || text == self.lastSyncedText { return }
                self.recordLocalOrigin(text)
                onClipboardChanged(text)
            }
        }

        screenshotTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, MacPreferences.shared.autoSyncScreenshots else { return }
                self.checkForNewScreenshot(onDetected: onScreenshotDetected)
            }
        }

        mediaTimer = Timer.scheduledTimer(withTimeInterval: 2.5, repeats: true) { _ in
            Task { @MainActor in onPollMedia() }
        }

        photosTimer = Timer.scheduledTimer(withTimeInterval: 3.0, repeats: true) { _ in
            Task { @MainActor in onRefreshPhotos() }
        }

        pendingPurgeTimer = Timer.scheduledTimer(withTimeInterval: 60.0, repeats: true) { _ in
            Task { @MainActor in onPurgeStalePending() }
        }
    }

    func recordLocalOrigin(_ text: String) {
        lastSyncedText = text
        lastChangeCount = NSPasteboard.general.changeCount
        let key = normalizedClipboardHash(text)
        let now = Date()
        recentLocalHashes[key] = now
        let cutoff = now.addingTimeInterval(-selfOriginWindowSeconds)
        recentLocalHashes = recentLocalHashes.filter { $0.value >= cutoff }
    }

    func markIncomingClipboard(_ text: String) {
        lastIncomingText = text
        lastChangeCount = NSPasteboard.general.changeCount
    }

    func shouldIgnoreIncomingClipboard(text: String, senderId: String, selfDeviceId: String) -> Bool {
        if !senderId.isEmpty && senderId == selfDeviceId {
            return true
        }
        let now = Date()
        let key = normalizedClipboardHash(text)

        let cutoff = now.addingTimeInterval(-selfOriginWindowSeconds)
        recentLocalHashes = recentLocalHashes.filter { $0.value >= cutoff }
        if let localTime = recentLocalHashes[key], now.timeIntervalSince(localTime) <= selfOriginWindowSeconds {
            return true
        }

        let senderKey = "\(senderId)|\(key)"
        let senderCutoff = now.addingTimeInterval(-3.0)
        recentIncomingBySender = recentIncomingBySender.filter { $0.value >= senderCutoff }
        if recentIncomingBySender[senderKey] != nil {
            return true
        }
        recentIncomingBySender[senderKey] = now
        return false
    }

    private func normalizedClipboardHash(_ text: String) -> String {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    func stop() {
        clipboardTimer?.invalidate()
        screenshotTimer?.invalidate()
        mediaTimer?.invalidate()
        photosTimer?.invalidate()
        pendingPurgeTimer?.invalidate()
        clipboardTimer = nil
        screenshotTimer = nil
        mediaTimer = nil
        photosTimer = nil
        pendingPurgeTimer = nil
    }

    private func checkForNewScreenshot(onDetected: @escaping (URL, String, String) -> Void) {
        guard !isCheckingScreenshot else { return }
        isCheckingScreenshot = true
        let dir = resolveScreenshotDirectory()
        let previousSeenPath = lastSeenScreenshotPath

        Task { [weak self] in
            let match: (url: URL, hash: String)? = await Task.detached(priority: .utility) {
                let fm = FileManager.default
                guard let items = try? fm.contentsOfDirectory(
                    at: dir,
                    includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
                    options: [.skipsHiddenFiles]
                ) else { return nil }

                let cutoff = Date().addingTimeInterval(-5.0)
                let candidates = items.compactMap { url -> (url: URL, date: Date)? in
                    let name = url.lastPathComponent
                    let ext = url.pathExtension.lowercased()
                    guard ["png", "jpg", "jpeg"].contains(ext) else { return nil }
                    guard name.localizedCaseInsensitiveContains("screenshot") || name.localizedCaseInsensitiveContains("screen shot") else { return nil }
                    guard let vals = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                          vals.isRegularFile == true,
                          let mod = vals.contentModificationDate,
                          mod >= cutoff else { return nil }
                    return (url, mod)
                }.sorted { $0.date > $1.date }

                guard let newest = candidates.first, newest.url.path != previousSeenPath else { return nil }
                guard let data = try? Data(contentsOf: newest.url), data.count > 2000 else { return nil }
                let digest = SHA256.hash(data: data)
                let hash = digest.prefix(8).map { String(format: "%02x", $0) }.joined()
                return (newest.url, hash)
            }.value

            guard let self else { return }
            self.isCheckingScreenshot = false
            guard let match, match.url.path != self.lastSeenScreenshotPath else { return }
            self.lastSeenScreenshotPath = match.url.path
            if MacPreferences.shared.broadcastedScreenshotHashes.contains(match.hash) { return }

            MacPreferences.shared.recordScreenshotHash(match.hash)
            onDetected(match.url, match.url.lastPathComponent, match.hash)
        }
    }

    private func resolveScreenshotDirectory() -> URL {
        if let customPath = UserDefaults(suiteName: "com.apple.screencapture")?.string(forKey: "location") {
            let expanded = NSString(string: customPath).expandingTildeInPath
            let url = URL(fileURLWithPath: expanded, isDirectory: true)
            if FileManager.default.fileExists(atPath: url.path) {
                return url
            }
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }
}
