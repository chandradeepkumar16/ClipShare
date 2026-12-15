import AppKit
import CryptoKit
import Foundation
import UserNotifications

final class MacNotificationService: NSObject, UNUserNotificationCenterDelegate {
    static let shared = MacNotificationService()

    var onMirroredDismissAction: ((_ key: String) -> Void)?
    var onCallActionRequested: ((_ sourceId: String, _ notificationId: String, _ action: String) -> Void)?
    var onRemoteControlDecision: ((_ requestId: String, _ accept: Bool) -> Void)?

    private let mirroredCategoryId = "CLIPSHARE_MIRRORED_NOTIFICATION"
    private let callCategoryId = "CLIPSHARE_CALL_NOTIFICATION"
    private let remoteCategoryId = "CLIPSHARE_REMOTE_CONTROL"

    private override init() {
        super.init()
    }

    private var canUseUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func configure() {
        guard canUseUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let dismissAction = UNNotificationAction(identifier: "DISMISS_MIRRORED", title: "Dismiss", options: [])
        let mirroredCat = UNNotificationCategory(identifier: mirroredCategoryId, actions: [dismissAction], intentIdentifiers: [], options: [.customDismissAction])

        let answerAction = UNNotificationAction(identifier: "CALL_ANSWER", title: "Answer", options: [.foreground])
        let declineAction = UNNotificationAction(identifier: "CALL_DECLINE", title: "Decline", options: [.destructive])
        let endAction = UNNotificationAction(identifier: "CALL_END", title: "End Call", options: [.destructive])
        let callCat = UNNotificationCategory(identifier: callCategoryId, actions: [answerAction, declineAction, endAction], intentIdentifiers: [], options: [.customDismissAction])

        let allowRemote = UNNotificationAction(identifier: "REMOTE_ALLOW", title: "Allow 5 min", options: [])
        let denyRemote = UNNotificationAction(identifier: "REMOTE_DECLINE", title: "Decline", options: [.destructive])
        let remoteCat = UNNotificationCategory(identifier: remoteCategoryId, actions: [allowRemote, denyRemote], intentIdentifiers: [], options: [])

        center.setNotificationCategories([mirroredCat, callCat, remoteCat])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func notify(title: String, subtitle: String? = nil, body: String) {
        guard MacPreferences.shared.notificationsEnabled, canUseUserNotifications else { return }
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

    func notifyMirrored(_ item: MirroredNotificationItem) {
        guard MacPreferences.shared.notificationsEnabled, canUseUserNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = item.appName.isEmpty ? "Notification" : "\(item.appName) · \(item.sourceName)"
        if !item.title.isEmpty {
            content.subtitle = item.title
        }
        content.body = item.message.isEmpty ? item.title : item.message
        content.sound = item.callNotification ? .defaultCritical : .default
        content.categoryIdentifier = item.callNotification ? callCategoryId : mirroredCategoryId
        content.threadIdentifier = "clipshare-\(item.sourceId)"
        content.userInfo = [
            "clipshare_key": item.key,
            "clipshare_sourceId": item.sourceId,
            "clipshare_notificationId": item.notificationId
        ]

        if !item.appIconBase64.isEmpty,
           let iconData = Data(base64Encoded: item.appIconBase64),
           iconData.count > 8, iconData.count <= 90 * 1024,
           iconData.prefix(8) == Data([137, 80, 78, 71, 13, 10, 26, 10]) {
            let iconDir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipShareNotificationIcons", isDirectory: true)
            try? FileManager.default.createDirectory(at: iconDir, withIntermediateDirectories: true)
            let safeName = item.key.replacingOccurrences(of: ":", with: "_")
            let iconURL = iconDir.appendingPathComponent("\(safeName)_\(UUID().uuidString.prefix(6)).png")
            if (try? iconData.write(to: iconURL, options: [.atomic])) != nil,
               let attachment = try? UNNotificationAttachment(identifier: "appIcon", url: iconURL, options: nil) {
                content.attachments = [attachment]
            }
        }

        let identifier = "mirrored_\(item.key)"
        let req = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    func removeMirroredNotification(key: String) {
        guard canUseUserNotifications else { return }
        let identifier = "mirrored_\(key)"
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: [identifier])
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [identifier])
    }

    func notifyRemoteControlRequest(_ pending: RemoteControlPending) {
        guard MacPreferences.shared.notificationsEnabled, canUseUserNotifications else { return }
        let content = UNMutableNotificationContent()
        content.title = "Remote Control Request"
        content.subtitle = pending.name
        content.body = "\(pending.name) wants to view this Mac's screen and control mouse/keyboard for 5 minutes."
        content.sound = .default
        content.categoryIdentifier = remoteCategoryId
        content.userInfo = ["remote_request_id": pending.id]

        let req = UNNotificationRequest(identifier: "remote_\(pending.id)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        switch response.actionIdentifier {
        case "DISMISS_MIRRORED":
            if let key = info["clipshare_key"] as? String {
                onMirroredDismissAction?(key)
            }
        case "CALL_ANSWER":
            if let sourceId = info["clipshare_sourceId"] as? String,
               let notifId = info["clipshare_notificationId"] as? String {
                onCallActionRequested?(sourceId, notifId, "answer")
            }
        case "CALL_DECLINE":
            if let sourceId = info["clipshare_sourceId"] as? String,
               let notifId = info["clipshare_notificationId"] as? String {
                onCallActionRequested?(sourceId, notifId, "decline")
            }
        case "CALL_END":
            if let sourceId = info["clipshare_sourceId"] as? String,
               let notifId = info["clipshare_notificationId"] as? String {
                onCallActionRequested?(sourceId, notifId, "end")
            }
        case "REMOTE_ALLOW":
            if let reqId = info["remote_request_id"] as? String {
                onRemoteControlDecision?(reqId, true)
            }
        case "REMOTE_DECLINE":
            if let reqId = info["remote_request_id"] as? String {
                onRemoteControlDecision?(reqId, false)
            }
        default:
            break
        }
        completionHandler()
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

        photosTimer = Timer.scheduledTimer(withTimeInterval: 8.0, repeats: true) { _ in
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
