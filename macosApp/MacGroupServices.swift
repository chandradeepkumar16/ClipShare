import AppKit
import Contacts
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
            MacCallHistoryStore.shared.record(from: item)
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
        } else {
            MacCallHistoryStore.shared.recordIfMissedOrCallNotification(item)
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

// MARK: - Top 5 Recent Call History Store (Phone + WhatsApp combined, persists past call removal)

final class MacCallHistoryStore {
    static let shared = MacCallHistoryStore()
    static let changedNotification = Notification.Name("ClipShareMacRecentCallsChanged")

    private let maxCalls = 5
    private let lock = NSLock()
    private var calls: [RecentCallRecord] = []

    private var fileURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipShare", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("recent_calls.json")
    }

    private init() {
        load()
        if calls.isEmpty {
            for item in MacNotificationSyncStore.shared.list().reversed() {
                if item.callNotification || Self.looksLikeCallOrMissed(item) {
                    record(from: item)
                }
            }
        }
    }

    func list() -> [RecentCallRecord] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func updatePhoneNumber(id: String, phoneNumber: String) {
        let cleaned = Self.sanitizePhoneNumber(phoneNumber)
        guard !cleaned.isEmpty else { return }
        lock.lock()
        if let idx = calls.firstIndex(where: { $0.id == id }) {
            calls[idx].phoneNumber = cleaned
            saveLocked()
        }
        lock.unlock()
        notifyChanged()
    }

    func remove(id: String) {
        lock.lock()
        calls.removeAll { $0.id == id }
        saveLocked()
        lock.unlock()
        notifyChanged()
    }

    func clearAll() {
        lock.lock()
        calls.removeAll()
        saveLocked()
        lock.unlock()
        notifyChanged()
    }

    func recordIfMissedOrCallNotification(_ item: MirroredNotificationItem) {
        guard Self.looksLikeCallOrMissed(item) else { return }
        record(from: item)
    }

    func record(from item: MirroredNotificationItem) {
        let kind = Self.detectCallKind(packageName: item.packageName, appName: item.appName)
        let extractedNum = Self.extractPhoneNumber(from: [item.callDisplayName, item.title, item.message])
        let cleanName = Self.cleanCallerDisplayName(
            callDisplayName: item.callDisplayName,
            title: item.title,
            message: item.message,
            appName: item.appName,
            fallbackNumber: extractedNum,
            kind: kind
        )
        let normalizedPhase = Self.normalizeCallPhase(item.callPhase, title: item.title, message: item.message)

        // Ignore generic synthetic SIM fallback notifications that carry no caller name or phone number
        if item.notificationId == "clipshare-sim-call",
           extractedNum.isEmpty,
           (cleanName == "Unknown Caller" || cleanName == "Private Caller" || cleanName == "Incoming phone call" || cleanName == "Outgoing phone call" || cleanName == "SIM phone call") {
            return
        }

        lock.lock()
        if kind == .phone && item.notificationId != "clipshare-sim-call" {
            // Retire any earlier synthetic SIM fallback row from the same phone
            calls.removeAll { existing in
                existing.sourceId == item.sourceId
                && existing.notificationId == "clipshare-sim-call"
                && abs(item.timestampMs - existing.timestampMs) < 120_000
            }
        }
        var existingIdx = calls.firstIndex { $0.id == item.key }
        if existingIdx == nil, !cleanName.isEmpty, cleanName != "Unknown Caller", cleanName != "Private Caller" {
            // Merge repeated notifications for the same caller within 20s
            existingIdx = calls.firstIndex { existing in
                existing.sourceId == item.sourceId
                && existing.callKind == kind
                && existing.displayName.caseInsensitiveCompare(cleanName) == .orderedSame
                && abs(item.timestampMs - existing.timestampMs) < 20_000
            }
        }

        let record: RecentCallRecord
        if let idx = existingIdx {
            var prev = calls.remove(at: idx)
            let keepOldName = (cleanName == "Unknown Caller" || cleanName == "Private Caller")
                && prev.displayName != "Unknown Caller" && prev.displayName != "Private Caller"
            if !keepOldName { prev.displayName = cleanName }
            if !extractedNum.isEmpty { prev.phoneNumber = extractedNum }
            if !item.appIconBase64.isEmpty { prev.appIconBase64 = item.appIconBase64 }
            prev.lastPhase = normalizedPhase
            prev.timestampMs = max(prev.timestampMs, item.timestampMs)
            record = prev
        } else {
            record = RecentCallRecord(
                id: item.key,
                sourceId: item.sourceId,
                sourceName: item.sourceName.isEmpty ? "Phone" : item.sourceName,
                notificationId: item.notificationId,
                packageName: item.packageName,
                appName: item.appName.isEmpty ? kind.displayLabel : item.appName,
                callKind: kind,
                displayName: cleanName,
                phoneNumber: extractedNum,
                lastPhase: normalizedPhase,
                timestampMs: item.timestampMs,
                appIconBase64: item.appIconBase64
            )
        }

        calls.insert(record, at: 0)
        calls.sort { $0.timestampMs > $1.timestampMs }
        if calls.count > maxCalls {
            calls = Array(calls.prefix(maxCalls))
        }
        saveLocked()
        lock.unlock()
        notifyChanged()
    }

    static func detectCallKind(packageName: String, appName: String) -> CallSourceKind {
        let pkg = packageName.lowercased()
        let app = appName.lowercased()
        if pkg.contains("whatsapp") || app.contains("whatsapp") {
            return .whatsapp
        }
        return .phone
    }

    static func looksLikeCallOrMissed(_ item: MirroredNotificationItem) -> Bool {
        if item.callNotification { return true }
        let pkg = item.packageName.lowercased()
        let app = item.appName.lowercased()
        let isWhatsApp = pkg.contains("whatsapp") || app.contains("whatsapp")
        let isDialer = pkg.contains("dialer") || pkg.contains("incall") || pkg.contains("telecom") || pkg == "com.android.phone" || pkg.contains("oplus.phone") || pkg.contains("coloros.phone")
        guard isWhatsApp || isDialer else { return false }
        let titleTrimmed = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let msgTrimmed = item.message.trimmingCharacters(in: .whitespacesAndNewlines)
        let strictMissedPattern = #"^(?i)(\d+\s+)?missed\s+(voice\s+|video\s+|whatsapp\s+)?calls?(\s+from\b.*)?$"#
        return titleTrimmed.range(of: strictMissedPattern, options: .regularExpression) != nil
            || msgTrimmed.range(of: strictMissedPattern, options: .regularExpression) != nil
    }

    static func normalizeCallPhase(_ rawPhase: String, title: String, message: String) -> String {
        let combined = "\(title) \(message)".lowercased()
        if combined.contains("missed") { return "missed" }
        switch rawPhase.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "incoming", "ringing": return "incoming"
        case "outgoing", "dialing", "placing": return "outgoing"
        case "active", "connected", "talking": return "active"
        case "missed": return "missed"
        case "ended", "disconnected", "declined": return "ended"
        default: return "ended"
        }
    }

    static func cleanCallerDisplayName(
        callDisplayName: String,
        title: String,
        message: String,
        appName: String,
        fallbackNumber: String,
        kind: CallSourceKind
    ) -> String {
        let privacyPlaceholder = "Content hidden by your NearBind privacy setting"
        if message == privacyPlaceholder || title == "New notification" {
            return fallbackNumber.isEmpty ? "Private Caller" : fallbackNumber
        }
        let stripPattern = #"(?i)^(whatsapp\s+)?(missed|incoming|outgoing|ringing|ongoing|active)?\s*(voice\s+|video\s+)?calls?(\s+(from|with))?\s*[:·-]?\s*"#
        let candidates = [callDisplayName, title, message].map { raw -> String in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.replacingOccurrences(of: stripPattern, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let genericNoise: Set<String> = [
            "", "phone", "whatsapp", "whatsapp call", "sim phone call",
            "new notification", "call", "incoming call", "outgoing call",
            "missed call", "call in progress", "tap to respond on your phone"
        ]
        for candidate in candidates {
            let lower = candidate.lowercased()
            if !genericNoise.contains(lower) && lower != appName.lowercased() && candidate.count >= 2 {
                return String(candidate.prefix(80))
            }
        }
        if !fallbackNumber.isEmpty { return fallbackNumber }
        return kind == .whatsapp ? "WhatsApp Caller" : "Unknown Caller"
    }

    static func extractPhoneNumber(from candidates: [String]) -> String {
        let pattern = #"(\+?\d[\d\s\-\(\)]{5,18}\d)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return "" }
        for text in candidates {
            let range = NSRange(text.startIndex..., in: text)
            for match in regex.matches(in: text, range: range) {
                guard let swiftRange = Range(match.range(at: 1), in: text) else { continue }
                let cleaned = sanitizePhoneNumber(String(text[swiftRange]))
                let digitsCount = cleaned.filter(\.isNumber).count
                if digitsCount >= 7 && digitsCount <= 15 {
                    return cleaned
                }
            }
        }
        return ""
    }

    static func sanitizePhoneNumber(_ raw: String) -> String {
        var result = ""
        for (idx, ch) in raw.trimmingCharacters(in: .whitespacesAndNewlines).enumerated() {
            if ch.isNumber || (ch == "+" && idx == 0) {
                result.append(ch)
            }
        }
        return result
    }

    static func resolveNumberFromMacContacts(displayName: String) async -> String? {
        let trimmed = displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed != "Unknown Caller",
              trimmed != "Private Caller",
              trimmed != "WhatsApp Caller" else {
            return nil
        }
        let store = CNContactStore()
        let status = CNContactStore.authorizationStatus(for: .contacts)
        if status == .notDetermined {
            let granted = (try? await store.requestAccess(for: .contacts)) ?? false
            if !granted { return nil }
        } else if status != .authorized {
            return nil
        }

        let keys: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactPhoneNumbersKey as CNKeyDescriptor
        ]
        let predicate = CNContact.predicateForContacts(matchingName: trimmed)
        guard let matches = try? store.unifiedContacts(matching: predicate, keysToFetch: keys),
              let first = matches.first(where: { !$0.phoneNumbers.isEmpty }),
              let rawNum = first.phoneNumbers.first?.value.stringValue else {
            return nil
        }
        let cleaned = sanitizePhoneNumber(rawNum)
        return cleaned.isEmpty ? nil : cleaned
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL),
              let decoded = try? JSONDecoder().decode([RecentCallRecord].self, from: data) else { return }
        let filtered = decoded.filter {
            $0.notificationId != "clipshare-sim-call" || !$0.phoneNumber.isEmpty
        }
        calls = Array(filtered.sorted { $0.timestampMs > $1.timestampMs }.prefix(maxCalls))
        if filtered.count != decoded.count {
            saveLocked()
        }
    }

    private func saveLocked() {
        if let data = try? JSONEncoder().encode(calls) {
            try? data.write(to: fileURL, options: [.atomic])
        }
    }

    private func notifyChanged() {
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: Self.changedNotification, object: nil)
        }
    }
}
