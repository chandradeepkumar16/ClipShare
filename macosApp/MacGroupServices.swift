import AppKit
import CryptoKit
import Foundation

// MARK: - Remote Control Consent Manager (mirrors desktop/remote-sessions.js)

final class MacRemoteSessionService {
    static let shared = MacRemoteSessionService()
    static let changedNotification = Notification.Name("ClipShareMacRemoteSessionChanged")

    enum RequestOutcome {
        case allowed
        case pending(RemoteControlPending)
        case denied
    }

    private let pendingTTL: TimeInterval = 60
    private let activeTTL: TimeInterval = 300
    private let deniedTTL: TimeInterval = 60

    private let lock = NSLock()
    private var pending: [String: RemoteControlPending] = [:]
    private var active: [String: RemoteControlActive] = [:]
    private var deniedUntil: [String: Date] = [:]

    var onNewPendingRequest: ((RemoteControlPending) -> Void)?

    private init() {}

    func request(peerId: String, name: String) -> RequestOutcome {
        let now = Date()
        var newlyCreated: RemoteControlPending?
        var outcome: RequestOutcome = .denied

        lock.lock()
        pruneLocked(now: now)
        if active[peerId] != nil {
            outcome = .allowed
        } else if deniedUntil[peerId] != nil {
            outcome = .denied
        } else if let existing = pending[peerId] {
            outcome = .pending(existing)
        } else {
            let entry = RemoteControlPending(
                id: UUID().uuidString.lowercased(),
                peerId: peerId,
                name: name.isEmpty ? "Trusted device" : String(name.prefix(80)),
                expiresAt: now.addingTimeInterval(pendingTTL)
            )
            pending[peerId] = entry
            newlyCreated = entry
            outcome = .pending(entry)
        }
        lock.unlock()

        if let newlyCreated {
            notifyChanged()
            DispatchQueue.main.async {
                self.onNewPendingRequest?(newlyCreated)
            }
        }
        return outcome
    }

    @discardableResult
    func decide(requestId: String, accept: Bool) -> (accepted: Bool, peerId: String, name: String)? {
        let now = Date()
        lock.lock()
        pruneLocked(now: now)
        guard let entry = pending.values.first(where: { $0.id == requestId }) else {
            lock.unlock()
            return nil
        }
        pending.removeValue(forKey: entry.peerId)
        if accept {
            active[entry.peerId] = RemoteControlActive(
                peerId: entry.peerId,
                name: entry.name,
                expiresAt: now.addingTimeInterval(activeTTL)
            )
            deniedUntil.removeValue(forKey: entry.peerId)
        } else {
            deniedUntil[entry.peerId] = now.addingTimeInterval(deniedTTL)
        }
        lock.unlock()
        notifyChanged()
        return (accept, entry.peerId, entry.name)
    }

    func revoke(peerId: String?) {
        let now = Date()
        lock.lock()
        if let peerId, !peerId.isEmpty {
            active.removeValue(forKey: peerId)
            pending.removeValue(forKey: peerId)
            deniedUntil[peerId] = now.addingTimeInterval(deniedTTL)
        } else {
            for id in active.keys {
                deniedUntil[id] = now.addingTimeInterval(deniedTTL)
            }
            active.removeAll()
            pending.removeAll()
        }
        lock.unlock()
        notifyChanged()
    }

    func snapshot() -> RemoteControlSnapshot {
        let now = Date()
        lock.lock()
        pruneLocked(now: now)
        let snap = RemoteControlSnapshot(
            pending: pending.values.sorted { $0.expiresAt < $1.expiresAt },
            active: active.values.sorted { $0.expiresAt < $1.expiresAt }
        )
        lock.unlock()
        return snap
    }

    private func pruneLocked(now: Date) {
        pending = pending.filter { $0.value.expiresAt > now }
        active = active.filter { $0.value.expiresAt > now }
        deniedUntil = deniedUntil.filter { $0.value > now }
    }

    private func notifyChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.changedNotification, object: nil)
        }
    }
}

// MARK: - Recent Photo Dismissal Persistence (mirrors desktop/photo-dismissals.js)

final class MacPhotoDismissalStore {
    static let shared = MacPhotoDismissalStore()

    private struct Entry: Codable {
        let path: String
        let modifiedTimeMs: Int64
        let size: Int64
        let expiresAtMs: Int64
    }

    private let ttlMs: Int64 = 300_000
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("photo_dismissals.json")
    }

    private init() {
        load()
    }

    func dismissAll(_ photos: [RecentPhotoItem]) {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        lock.lock()
        pruneLocked(nowMs: nowMs)
        for photo in photos {
            entries[photo.url.path] = Entry(
                path: photo.url.path,
                modifiedTimeMs: Int64(photo.modifiedAt.timeIntervalSince1970 * 1000),
                size: photo.size,
                expiresAtMs: nowMs + ttlMs
            )
        }
        saveLocked()
        lock.unlock()
    }

    func isDismissed(path: String, modifiedAt: Date, size: Int64) -> Bool {
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        let modMs = Int64(modifiedAt.timeIntervalSince1970 * 1000)
        lock.lock()
        defer { lock.unlock() }
        pruneLocked(nowMs: nowMs)
        guard let item = entries[path] else { return false }
        if item.modifiedTimeMs != modMs || item.size != size {
            entries.removeValue(forKey: path)
            saveLocked()
            return false
        }
        return true
    }

    private func pruneLocked(nowMs: Int64) {
        entries = entries.filter { $0.value.expiresAtMs > nowMs }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data) else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000)
        entries = Dictionary(uniqueKeysWithValues: decoded.filter { $0.expiresAtMs > nowMs }.map { ($0.path, $0) })
    }

    private func saveLocked() {
        if let data = try? JSONEncoder().encode(Array(entries.values)) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }
}

// MARK: - Phone Screen Mirror Buffer (mirrors desktop/server.js phoneMirror)

final class MacPhoneMirrorStore {
    static let shared = MacPhoneMirrorStore()

    struct Status: Equatable {
        let active: Bool
        let peerId: String?
        let peerName: String?
        let fps: Int
        let updatedAtMs: Int64?
        let image: NSImage?
    }

    private let lock = NSLock()
    private var activePeerId: String?
    private var activePeerName: String?
    private var latestFrameData: Data?
    private var latestImage: NSImage?
    private var updatedAt: Date?
    private var frameTimes: [Date] = []

    var onFrameUpdated: (() -> Void)?

    private init() {}

    func acceptFrame(_ jpegData: Data, peerId: String, peerName: String) -> Bool {
        guard jpegData.count >= 4, jpegData.count <= 2 * 1024 * 1024,
              jpegData[0] == 0xFF, jpegData[1] == 0xD8 else {
            return false
        }
        let now = Date()
        lock.lock()
        if let current = activePeerId, current != peerId,
           let last = updatedAt, now.timeIntervalSince(last) < 4.0 {
            lock.unlock()
            return false // Another phone is actively sharing
        }
        activePeerId = peerId
        activePeerName = peerName
        latestFrameData = jpegData
        latestImage = NSImage(data: jpegData)
        updatedAt = now
        frameTimes.append(now)
        let cutoff = now.addingTimeInterval(-2.0)
        frameTimes = frameTimes.filter { $0 >= cutoff }
        lock.unlock()

        DispatchQueue.main.async {
            self.onFrameUpdated?()
        }
        return true
    }

    func stop(peerId: String?) {
        lock.lock()
        let shouldClear = peerId == nil || activePeerId == peerId
        if shouldClear {
            activePeerId = nil
            activePeerName = nil
            latestFrameData = nil
            latestImage = nil
            updatedAt = nil
            frameTimes.removeAll()
        }
        lock.unlock()
        if shouldClear {
            DispatchQueue.main.async {
                self.onFrameUpdated?()
            }
        }
    }

    func currentStatus() -> Status {
        let now = Date()
        lock.lock()
        defer { lock.unlock() }
        let isFresh = updatedAt.map { now.timeIntervalSince($0) < 4.0 } ?? false
        guard isFresh, let peerId = activePeerId, PairingManager.shared.isTrusted(peerId) else {
            return Status(active: false, peerId: nil, peerName: nil, fps: 0, updatedAtMs: nil, image: nil)
        }
        let cutoff = now.addingTimeInterval(-1.5)
        let recent = frameTimes.filter { $0 >= cutoff }
        let fps: Int
        if recent.count >= 2, let first = recent.first, let last = recent.last, last > first {
            let span = max(last.timeIntervalSince(first), 0.25)
            fps = min(60, Int(round(Double(recent.count - 1) / span)))
        } else {
            fps = recent.isEmpty ? 0 : 1
        }
        return Status(
            active: true,
            peerId: peerId,
            peerName: activePeerName,
            fps: fps,
            updatedAtMs: updatedAt.map { Int64($0.timeIntervalSince1970 * 1000) },
            image: latestImage
        )
    }
}

// MARK: - Mirrored Notification & Call Sync Store (mirrors notification-store.js & notification-event-order.js)

final class MacNotificationSyncStore {
    static let shared = MacNotificationSyncStore()
    static let changedNotification = Notification.Name("ClipShareMacNotificationsChanged")

    struct PendingRelayEntry: Codable {
        let targetId: String
        let originDeviceId: String
        let notificationId: String
        let eventJSON: String
    }

    private let maxItems = 500
    private let maxOrderKeys = 4000
    private let maxRelayEntries = 800

    private let lock = NSLock()
    private var items: [MirroredNotificationItem] = []
    private var lastRevisions: [String: Int64] = [:]
    private var relayQueue: [PendingRelayEntry] = []
    private var activeCallKey: String?
    private var activeCallBanner: ActiveCallBanner?
    private var endedCallClearWork: DispatchWorkItem?

    private var appSupportDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
    private var itemsURL: URL { appSupportDir.appendingPathComponent("mirrored_notifications.json") }
    private var relayURL: URL { appSupportDir.appendingPathComponent("notification_relay_queue.json") }

    private init() {
        load()
    }

    func acceptOrder(key: String, revision: Int64) -> Bool {
        guard !key.isEmpty, revision > 0 else { return false }
        lock.lock()
        defer { lock.unlock() }
        if let prev = lastRevisions[key], revision <= prev {
            return false
        }
        lastRevisions[key] = revision
        if lastRevisions.count > maxOrderKeys {
            let overflow = lastRevisions.count - maxOrderKeys
            for k in Array(lastRevisions.keys.prefix(overflow)) {
                lastRevisions.removeValue(forKey: k)
            }
        }
        return true
    }

    func list() -> [MirroredNotificationItem] {
        lock.lock()
        defer { lock.unlock() }
        return items
    }

    func item(forKey key: String) -> MirroredNotificationItem? {
        lock.lock()
        defer { lock.unlock() }
        return items.first { $0.key == key }
    }

    func item(sourceId: String, notificationId: String) -> MirroredNotificationItem? {
        lock.lock()
        defer { lock.unlock() }
        return items.first { $0.sourceId == sourceId && $0.notificationId == notificationId }
    }

    func currentActiveCall() -> ActiveCallBanner? {
        lock.lock()
        defer { lock.unlock() }
        return activeCallBanner
    }

    func hasActiveCall() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeCallKey != nil
    }

    func upsert(_ item: MirroredNotificationItem) {
        lock.lock()
        items.removeAll { $0.key == item.key }
        items.insert(item, at: 0)
        if items.count > maxItems {
            items.removeLast(items.count - maxItems)
        }
        saveItemsLocked()

        if item.callNotification {
            endedCallClearWork?.cancel()
            endedCallClearWork = nil
            let appName = item.appName.isEmpty ? "Phone" : String(item.appName.prefix(60))
            let callerRaw = (item.callDisplayName.isEmpty ? item.title : item.callDisplayName).trimmingCharacters(in: .whitespacesAndNewlines)
            let hasAnswerDecline = item.callActions.contains { $0.id == "answer" || $0.id == "decline" }
            let rawPhase = item.callPhase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let normalizedPhase: String
            switch rawPhase {
            case "incoming", "ringing": normalizedPhase = "incoming"
            case "outgoing", "dialing", "placing": normalizedPhase = "outgoing"
            case "active", "connected", "talking": normalizedPhase = "active"
            case "ended", "disconnected", "missed", "declined": normalizedPhase = "ended"
            default: normalizedPhase = "connecting"
            }

            let subtitle: String
            if !callerRaw.isEmpty && callerRaw != "New notification" && callerRaw.caseInsensitiveCompare(appName) != .orderedSame {
                subtitle = String(callerRaw.prefix(100))
            } else {
                switch normalizedPhase {
                case "incoming":
                    subtitle = hasAnswerDecline ? "Tap to respond on your phone" : "Incoming call on your phone"
                case "outgoing":
                    subtitle = "Dialing from your phone…"
                case "active":
                    subtitle = "Call active on your phone"
                case "ended":
                    subtitle = "Call finished on your phone"
                default:
                    subtitle = "Connecting call on your phone…"
                }
            }

            if normalizedPhase == "ended" {
                if activeCallKey == item.key { activeCallKey = nil }
                activeCallBanner = ActiveCallBanner(
                    key: item.key,
                    sourceId: item.sourceId,
                    sourceName: item.sourceName,
                    notificationId: item.notificationId,
                    appName: appName,
                    title: "\(appName) call ended",
                    subtitle: subtitle,
                    phase: "ended",
                    startedAtMs: 0,
                    actions: [],
                    ended: true
                )
                scheduleEndedCallClearLocked(key: item.key, delay: 3.2)
            } else {
                let title: String
                switch normalizedPhase {
                case "active": title = "\(appName) call in progress"
                case "outgoing": title = "Calling with \(appName)"
                case "connecting": title = "Connecting \(appName) call"
                default: title = "Incoming \(appName) call"
                }
                activeCallKey = item.key
                activeCallBanner = ActiveCallBanner(
                    key: item.key,
                    sourceId: item.sourceId,
                    sourceName: item.sourceName,
                    notificationId: item.notificationId,
                    appName: appName,
                    title: title,
                    subtitle: subtitle,
                    phase: normalizedPhase,
                    startedAtMs: normalizedPhase == "active" ? item.callStartedAtMs : 0,
                    actions: item.callActions,
                    ended: false
                )
            }
        }
        lock.unlock()
        notifyChanged()
    }

    @discardableResult
    func remove(key: String) -> MirroredNotificationItem? {
        lock.lock()
        let prev = items.first { $0.key == key }
        items.removeAll { $0.key == key }
        saveItemsLocked()

        if prev?.callNotification == true && activeCallKey == key {
            activeCallKey = nil
            endedCallClearWork?.cancel()
            endedCallClearWork = nil
            let appName = (prev?.appName.isEmpty == false ? prev!.appName : "Phone")
            let phoneName = (prev?.sourceName.isEmpty == false ? prev!.sourceName : "phone")
            activeCallBanner = ActiveCallBanner(
                key: key,
                sourceId: prev?.sourceId ?? "",
                sourceName: prev?.sourceName ?? "",
                notificationId: prev?.notificationId ?? "",
                appName: appName,
                title: "\(appName) call ended",
                subtitle: "Cleared on \(phoneName)",
                phase: "ended",
                startedAtMs: 0,
                actions: [],
                ended: true
            )
            scheduleEndedCallClearLocked(key: key, delay: 2.6)
        }
        lock.unlock()
        notifyChanged()
        return prev
    }

    @discardableResult
    func markRead(key: String, read: Bool) -> Bool {
        lock.lock()
        guard let idx = items.firstIndex(where: { $0.key == key }) else {
            lock.unlock()
            return false
        }
        items[idx].isRead = read
        saveItemsLocked()
        lock.unlock()
        notifyChanged()
        return true
    }

    func clearAll() -> [MirroredNotificationItem] {
        lock.lock()
        let removed = items
        items.removeAll()
        activeCallKey = nil
        activeCallBanner = nil
        endedCallClearWork?.cancel()
        endedCallClearWork = nil
        saveItemsLocked()
        lock.unlock()
        notifyChanged()
        return removed
    }

    func dismissActiveCallBanner() {
        lock.lock()
        activeCallKey = nil
        activeCallBanner = nil
        endedCallClearWork?.cancel()
        endedCallClearWork = nil
        lock.unlock()
        notifyChanged()
    }

    // MARK: - Offline Relay Queue

    func enqueueRelay(targetId: String, originDeviceId: String, notificationId: String, eventData: Data) {
        guard let jsonStr = String(data: eventData, encoding: .utf8) else { return }
        lock.lock()
        relayQueue.removeAll {
            $0.targetId == targetId && $0.originDeviceId == originDeviceId && $0.notificationId == notificationId
        }
        relayQueue.append(PendingRelayEntry(
            targetId: targetId,
            originDeviceId: originDeviceId,
            notificationId: notificationId,
            eventJSON: jsonStr
        ))
        if relayQueue.count > maxRelayEntries {
            relayQueue.removeFirst(relayQueue.count - maxRelayEntries)
        }
        saveRelayLocked()
        lock.unlock()
    }

    func listRelayQueue() -> [PendingRelayEntry] {
        lock.lock()
        defer { lock.unlock() }
        return relayQueue
    }

    func removeRelay(targetId: String, originDeviceId: String, notificationId: String) {
        lock.lock()
        relayQueue.removeAll {
            $0.targetId == targetId && $0.originDeviceId == originDeviceId && $0.notificationId == notificationId
        }
        saveRelayLocked()
        lock.unlock()
    }

    func clearRelayQueue() {
        lock.lock()
        relayQueue.removeAll()
        saveRelayLocked()
        lock.unlock()
    }

    // MARK: - Helpers

    private func scheduleEndedCallClearLocked(key: String, delay: TimeInterval) {
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            if self.activeCallBanner?.key == key && self.activeCallBanner?.ended == true {
                self.activeCallBanner = nil
            }
            self.lock.unlock()
            self.notifyChanged()
        }
        endedCallClearWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func load() {
        if let data = try? Data(contentsOf: itemsURL),
           let decoded = try? JSONDecoder().decode([MirroredNotificationItem].self, from: data) {
            items = Array(decoded.prefix(maxItems))
        }
        if let data = try? Data(contentsOf: relayURL),
           let decoded = try? JSONDecoder().decode([PendingRelayEntry].self, from: data) {
            relayQueue = Array(decoded.prefix(maxRelayEntries))
        }
    }

    private func saveItemsLocked() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: itemsURL, options: [.atomic])
        }
    }

    private func saveRelayLocked() {
        if let data = try? JSONEncoder().encode(relayQueue) {
            try? data.write(to: relayURL, options: [.atomic])
        }
    }

    private func notifyChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.changedNotification, object: nil)
        }
    }
}
