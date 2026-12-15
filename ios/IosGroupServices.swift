import Foundation
import UserNotifications

// MARK: - Persistent Clipboard History (iOS)

final class IosClipboardHistoryStore {
    static let shared = IosClipboardHistoryStore()

    private let maxEntries = 100
    private let lock = NSLock()
    private let fileURL: URL

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("ClipShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("clipboard_history.json")
    }

    func loadAll() -> [ClipboardHistoryItem] {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: fileURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ClipboardHistoryItem].self, from: data)) ?? []
    }

    @discardableResult
    func prepend(text: String, senderName: String) -> [ClipboardHistoryItem] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return loadAll() }

        lock.lock()
        var current: [ClipboardHistoryItem] = []
        if let data = try? Data(contentsOf: fileURL) {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            current = (try? decoder.decode([ClipboardHistoryItem].self, from: data)) ?? []
        }

        if let first = current.first, first.text == text {
            lock.unlock()
            return current
        }

        current.insert(
            ClipboardHistoryItem(id: UUID(), text: text, senderName: senderName, timestamp: Date()),
            at: 0
        )
        if current.count > maxEntries {
            current = Array(current.prefix(maxEntries))
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(current) {
            try? data.write(to: fileURL, options: [.atomic])
        }
        lock.unlock()
        return current
    }

    func clearAll() {
        lock.lock()
        defer { lock.unlock() }
        let encoder = JSONEncoder()
        if let data = try? encoder.encode([ClipboardHistoryItem]()) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}

// MARK: - Mirrored Notifications & Call Controls Store (iOS Receiver)

final class IosMirroredNotificationStore: NSObject, UNUserNotificationCenterDelegate {
    static let shared = IosMirroredNotificationStore()
    static let changedNotification = Notification.Name("ClipShareIosNotificationsChanged")

    private struct SyncRevisionRecord: Codable {
        var revision: Int64
        var seq: Int64
    }

    private struct PersistedState: Codable {
        var items: [MirroredNotificationItem]
        var revisions: [String: SyncRevisionRecord]
        var orderSeq: Int64
    }

    private let maxItems = 500
    private let maxRevisions = 2000
    private let callStaleWindowMs: Int64 = 12 * 60 * 60 * 1000
    private let lock = NSLock()
    private let fileURL: URL

    private var items: [MirroredNotificationItem] = []
    private var revisions: [String: SyncRevisionRecord] = [:]
    private var orderSeq: Int64 = 0
    private var activeCall: ActiveCallBanner?

    var onCallActionRequested: ((_ sourceId: String, _ notificationId: String, _ action: String) -> Void)?
    var onNotificationDismissedLocally: ((_ sourceId: String, _ notificationId: String, _ revision: Int64) -> Void)?

    private override init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("ClipShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        self.fileURL = dir.appendingPathComponent("mirrored_notifications.json")
        super.init()
        load()
    }

    private var canUseUserNotifications: Bool {
        Bundle.main.bundleURL.pathExtension == "app" && Bundle.main.bundleIdentifier != nil
    }

    func configureUserNotifications() {
        guard canUseUserNotifications else { return }
        let center = UNUserNotificationCenter.current()
        center.delegate = self

        let dismissAction = UNNotificationAction(identifier: "DISMISS_MIRRORED", title: "Dismiss on Devices", options: [])
        let mirroredCat = UNNotificationCategory(identifier: "CLIPSHARE_MIRRORED", actions: [dismissAction], intentIdentifiers: [], options: [])

        let answerAction = UNNotificationAction(identifier: "CALL_ANSWER", title: "Answer", options: [.foreground])
        let declineAction = UNNotificationAction(identifier: "CALL_DECLINE", title: "Decline", options: [.destructive])
        let endAction = UNNotificationAction(identifier: "CALL_END", title: "End", options: [.destructive])
        let callCat = UNNotificationCategory(identifier: "CLIPSHARE_CALL", actions: [answerAction, declineAction, endAction], intentIdentifiers: [], options: [])

        center.setNotificationCategories([mirroredCat, callCat])
        center.requestAuthorization(options: [.alert, .sound, .badge]) { _, _ in }
    }

    func snapshot() -> (items: [MirroredNotificationItem], activeCall: ActiveCallBanner?) {
        lock.lock()
        let active = currentCallLocked()
        let copy = items
        lock.unlock()
        return (copy, active)
    }

    func acceptOrder(key: String, revision: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if let existing = revisions[key], revision < existing.revision {
            return false
        }
        orderSeq += 1
        revisions[key] = SyncRevisionRecord(revision: revision, seq: orderSeq)
        if revisions.count > maxRevisions {
            let overflow = revisions.count - maxRevisions
            let oldest = revisions.sorted { $0.value.seq < $1.value.seq }.prefix(overflow).map(\.key)
            for k in oldest {
                revisions.removeValue(forKey: k)
            }
        }
        return true
    }

    @discardableResult
    func upsert(_ item: MirroredNotificationItem) -> Bool {
        lock.lock()
        var insertedOrUpdated = false
        if let idx = items.firstIndex(where: { $0.key == item.key }) {
            var next = item
            next.isRead = items[idx].isRead && item.revision <= items[idx].revision
            items[idx] = next
            insertedOrUpdated = true
        } else {
            items.insert(item, at: 0)
            insertedOrUpdated = true
        }
        items.sort { $0.timestampMs > $1.timestampMs }
        if items.count > maxItems {
            items = Array(items.prefix(maxItems))
        }
        if item.callNotification {
            let ended = item.callPhase.lowercased() == "ended"
            if ended {
                if activeCall?.key == item.key {
                    activeCall = nil
                }
            } else {
                activeCall = ActiveCallBanner(
                    key: item.key,
                    sourceId: item.sourceId,
                    sourceName: item.sourceName,
                    notificationId: item.notificationId,
                    appName: item.appName,
                    title: item.callDisplayName.isEmpty ? item.title : item.callDisplayName,
                    subtitle: item.message,
                    phase: item.callPhase,
                    startedAtMs: item.callStartedAtMs,
                    actions: item.callActions,
                    ended: false
                )
            }
        }
        saveLocked()
        lock.unlock()

        if insertedOrUpdated {
            postLocalBannerIfEnabled(for: item)
        }
        notifyChanged()
        return insertedOrUpdated
    }

    func remove(sourceId: String, notificationId: String) {
        let key = "\(sourceId):\(notificationId)"
        lock.lock()
        items.removeAll { $0.key == key }
        if activeCall?.key == key {
            activeCall = nil
        }
        saveLocked()
        lock.unlock()
        if canUseUserNotifications {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["cs-mirrored-\(key)"])
        }
        notifyChanged()
    }

    func markRead(key: String, read: Bool) {
        lock.lock()
        if let idx = items.firstIndex(where: { $0.key == key }) {
            items[idx].isRead = read
            saveLocked()
        }
        lock.unlock()
        notifyChanged()
    }

    func clearAll() {
        lock.lock()
        items.removeAll()
        activeCall = nil
        saveLocked()
        lock.unlock()
        notifyChanged()
    }

    private func currentCallLocked() -> ActiveCallBanner? {
        guard let call = activeCall else { return nil }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        if call.ended || (call.startedAtMs > 0 && nowMs - call.startedAtMs > callStaleWindowMs) {
            activeCall = nil
            return nil
        }
        return call
    }

    private func postLocalBannerIfEnabled(for item: MirroredNotificationItem) {
        guard ClipSharePreferences.shared.mirroredNotificationsEnabled, canUseUserNotifications else { return }
        if item.callNotification && item.callPhase.lowercased() == "ended" {
            UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ["cs-mirrored-\(item.key)"])
            return
        }
        let hasActiveCall = lock.withLock { currentCallLocked() != nil }
        if hasActiveCall && !item.callNotification { return }

        let content = UNMutableNotificationContent()
        let appLabel = item.appName.isEmpty ? item.packageName : item.appName
        content.title = item.callNotification
            ? "[\(item.sourceName)] \(item.callPhase.capitalized) Call"
            : "[\(item.sourceName)] \(appLabel)"
        content.subtitle = item.title
        content.body = item.message
        content.sound = .default
        content.categoryIdentifier = item.callNotification ? "CLIPSHARE_CALL" : "CLIPSHARE_MIRRORED"
        content.userInfo = [
            "sourceId": item.sourceId,
            "notificationId": item.notificationId,
            "revision": item.revision
        ]

        let req = UNNotificationRequest(
            identifier: "cs-mirrored-\(item.key)",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(req, withCompletionHandler: nil)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound, .list])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let info = response.notification.request.content.userInfo
        guard let sourceId = info["sourceId"] as? String,
              let notificationId = info["notificationId"] as? String else {
            completionHandler()
            return
        }
        let revision = (info["revision"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970 * 1000)

        switch response.actionIdentifier {
        case "DISMISS_MIRRORED":
            remove(sourceId: sourceId, notificationId: notificationId)
            onNotificationDismissedLocally?(sourceId, notificationId, revision)
        case "CALL_ANSWER":
            onCallActionRequested?(sourceId, notificationId, "answer")
        case "CALL_DECLINE":
            onCallActionRequested?(sourceId, notificationId, "decline")
        case "CALL_END":
            onCallActionRequested?(sourceId, notificationId, "end")
        default:
            break
        }
        completionHandler()
    }

    private func notifyChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.changedNotification, object: nil)
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let state = try? JSONDecoder().decode(PersistedState.self, from: data) else { return }
        items = Array(state.items.prefix(maxItems))
        revisions = state.revisions
        orderSeq = state.orderSeq
    }

    private func saveLocked() {
        let state = PersistedState(items: items, revisions: revisions, orderSeq: orderSeq)
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}
