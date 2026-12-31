import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class MacPhoneMirrorObserver: ObservableObject {
    @Published var status: MacPhoneMirrorStore.Status = MacPhoneMirrorStore.shared.currentStatus()
}

@MainActor
final class ClipShareMacViewModel: ObservableObject {
    @Published var peers: [DevicePeer] = []
    @Published var pairingState = PairingManager.shared.snapshot()
    @Published var groupConnectionState: GroupConnectionState = .disconnected
    @Published var groupMembers: [GroupDeviceInfo] = []
    @Published var remoteSessionSnapshot: RemoteControlSnapshot = MacRemoteSessionService.shared.snapshot()
    @Published var mirroredNotifications: [MirroredNotificationItem] = MacNotificationSyncStore.shared.list()
    @Published var recentCalls: [RecentCallRecord] = MacCallHistoryStore.shared.list()
    @Published var pendingCallbackEdit: RecentCallRecord?
    @Published var activeCallBanner: ActiveCallBanner? = MacNotificationSyncStore.shared.currentActiveCall()
    @Published var activePhoneMirrorPeer: DevicePeer?
    @Published var clipboardHistory: [ClipboardHistoryItem] = []
    @Published var transferHistory: [FileTransferRecord] = []
    @Published var activeTransfers: [ActiveTransferProgress] = []
    @Published var cancellingTransferIDs = Set<UUID>()

    func cancelTransfer(_ id: UUID) {
        guard activeTransfers.contains(where: { $0.id == id && $0.direction == .sent }) else { return }
        cancellingTransferIDs.insert(id)
        syncEngine.cancelFileTransfer(id)
    }
    @Published var recentPhotos: [RecentPhotoItem] = []
    @Published var pendingScreenshots: [PendingScreenshot] = []
    @Published var mediaState = MediaState()
    @Published var mediaArtwork: NSImage?
    @Published var systemVolume: Float = MacMediaAndInputService.shared.getSystemVolume().volume
    @Published var volumeControlAvailable: Bool = MacMediaAndInputService.shared.getSystemVolume().available
    @Published var systemMuted: Bool = MacMediaAndInputService.shared.getSystemMute()

    let progressModel = MediaProgressModel()
    let phoneMirrorModel = MacPhoneMirrorObserver()
    private var lastAppliedArtworkKey: String = ""
    private var lastGroupMembersFetchAt: Date = .distantPast
    private var lastGroupAdminId: String?
    private var distributedMediaPollTask: Task<Void, Never>?
    @Published var toastMessage: String?
    @Published var isNotchMode = false
    @Published var downloadFolderPath: String = ""
    @Published var activePort: UInt16 = 52520
    @Published var hasScreenRecordingAccess: Bool = MacMediaAndInputService.shared.hasScreenRecordingPermission()
    @Published var hasAccessibilityAccess: Bool = MacMediaAndInputService.shared.hasAccessibilityPermission(prompt: false)

    @Published var notchPresentation: NotchPresentationState = .hidden
    @Published var selectedNotchTab: NotchTab = .notch
    @Published var notchMetrics: HardwareNotchMetrics = NotchGeometryHelper.metrics()
    @Published var notchLayout: NotchLayoutSpec = .initial
    @Published var isNotchHovered = false
    @Published var isNotchPinnedOpen = false
    @Published var isNotchTucked = false
    @Published var isFullScreenContext = false
    @Published var isNotchHiddenByFullScreen = false
    @Published var notchDragTargeted = false
    @Published var notchHasOpenMenu = false
    @Published var notchShowQuickNote = false
    @Published var notchShowManualIP = false
    @Published var notchClipboardPreviewLength = 0
    @Published var notchActivity: NotchActivityAlert?
    @Published var notchDroppedURLs: [URL] = []

    @Published var alwaysShowNotch = MacPreferences.shared.alwaysShowNotch {
        didSet { MacPreferences.shared.alwaysShowNotch = alwaysShowNotch }
    }
    @Published var fullScreenNotchBehavior = MacPreferences.shared.fullScreenNotchBehavior {
        didSet {
            MacPreferences.shared.fullScreenNotchBehavior = fullScreenNotchBehavior
            MacNotchWindowController.shared.refreshFullScreenContext()
            recomputeNotchLayout()
        }
    }
    @Published var autoSyncClipboard = MacPreferences.shared.autoSyncClipboard {
        didSet { MacPreferences.shared.autoSyncClipboard = autoSyncClipboard }
    }
    @Published var autoSyncScreenshots = MacPreferences.shared.autoSyncScreenshots {
        didSet { MacPreferences.shared.autoSyncScreenshots = autoSyncScreenshots }
    }
    @Published var keepRunningInMenuBar = MacPreferences.shared.keepRunningInMenuBar {
        didSet { MacPreferences.shared.keepRunningInMenuBar = keepRunningInMenuBar }
    }
    @Published var notificationsEnabled = MacPreferences.shared.notificationsEnabled {
        didSet { MacPreferences.shared.notificationsEnabled = notificationsEnabled }
    }

    let discoveryManager = MacNetworkDiscoveryManager(localPort: 52520)
    let syncEngine = MacClipboardSyncEngine(port: 52520)
    private let watchers = MacBackgroundWatchers()

    private var cancellables = Set<AnyCancellable>()
    private var toastTask: Task<Void, Never>?
    private var notchActivityTask: Task<Void, Never>?
    private var receivedScreenshotHashes = Set<String>()
    private var musicDistObserver: NSObjectProtocol?
    private var spotifyDistObserver: NSObjectProtocol?
    private var volumePollTick = 0
    private var isScanningRecentPhotos = false
    private var lastAutoPeekTrackKey = ""
    private var mediaProgressTimer: Timer?

    init() {
        clipboardHistory = HistoryPersistenceStore.shared.loadClipboardHistory()
        transferHistory = HistoryPersistenceStore.shared.loadTransfers()
        downloadFolderPath = MacFileStorageService.shared.resolveDownloadDirectory().path

        discoveryManager.$peers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updated in
                self?.peers = updated
                self?.refreshGroupConnectionState()
                self?.refreshGroupMembers()
            }
            .store(in: &cancellables)

        discoveryManager.$networkAvailable
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshGroupConnectionState()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: PairingManager.changed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.pairingState = PairingManager.shared.snapshot()
                self.refreshGroupConnectionState()
                self.refreshGroupMembers()
                if self.pairingState.incoming != nil || !self.pairingState.outgoing.isEmpty {
                    self.presentNotchPeekIfResting()
                }
                self.recomputeNotchLayout()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: MacRemoteSessionService.changedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.remoteSessionSnapshot = MacRemoteSessionService.shared.snapshot()
                if !self.remoteSessionSnapshot.pending.isEmpty {
                    self.presentNotchPeekIfResting()
                }
                self.recomputeNotchLayout()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: MacNotificationSyncStore.changedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.mirroredNotifications = MacNotificationSyncStore.shared.list()
                self.activeCallBanner = MacNotificationSyncStore.shared.currentActiveCall()
                if let call = self.activeCallBanner, !call.ended {
                    self.presentNotchPeekIfResting(wakeFromTuck: true)
                }
                self.recomputeNotchLayout()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: MacCallHistoryStore.changedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.recentCalls = MacCallHistoryStore.shared.list()
                self.recomputeNotchLayout()
            }
            .store(in: &cancellables)

        wireCallbacks()
        startAllServices()
        refreshGroupConnectionState()
        refreshGroupMembers()
    }

    private func wireCallbacks() {
        syncEngine.getActivePeers = { [weak self] in
            PairingManager.shared.trustedPeers(self?.peers ?? [])
        }

        syncEngine.onPortChanged = { [weak self] boundPort in
            self?.activePort = boundPort
            self?.discoveryManager.updateLocalPort(Int(boundPort))
        }

        MacRemoteSessionService.shared.onNewPendingRequest = { [weak self] pending in
            MacNotificationService.shared.notifyRemoteControlRequest(pending)
            self?.showToast("🖥 Remote control requested by \(pending.name)")
            self?.presentNotchPeekIfResting()
            self?.recomputeNotchLayout()
        }

        MacPhoneMirrorStore.shared.onFrameUpdated = { [weak self] in
            self?.phoneMirrorModel.status = MacPhoneMirrorStore.shared.currentStatus()
        }

        MacNotificationService.shared.onMirroredDismissAction = { [weak self] key in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let item = MacNotificationSyncStore.shared.item(forKey: key) {
                    self.dismissMirroredNotification(item)
                }
            }
        }

        MacNotificationService.shared.onCallActionRequested = { [weak self] sourceId, notifId, action in
            Task { @MainActor [weak self] in
                self?.performCallAction(sourceId: sourceId, notificationId: notifId, action: action)
            }
        }

        MacNotificationService.shared.onRemoteControlDecision = { [weak self] reqId, accept in
            Task { @MainActor [weak self] in
                self?.decideRemoteControl(requestId: reqId, accept: accept)
            }
        }

        syncEngine.shouldIgnoreIncomingClipboard = { [weak self] payload in
            guard let self else { return false }
            return self.watchers.shouldIgnoreIncomingClipboard(
                text: payload.text,
                senderId: payload.senderId,
                selfDeviceId: self.discoveryManager.deviceId
            )
        }

        syncEngine.onIncomingClipboard = { [weak self] payload in
            guard let self else { return }
            self.watchers.markIncomingClipboard(payload.text)
            self.addClipboardEntry(text: payload.text, senderName: payload.senderName)
            self.showToast("📋 Clipboard from \(payload.senderName)")
            self.showNotchActivity(
                title: "Clipboard Copied",
                subtitle: "From \(payload.senderName) (\(payload.text.count) chars)",
                kind: .clipboard
            )
            MacNotificationService.shared.notify(
                title: "Clipboard Copied",
                subtitle: "From \(payload.senderName)",
                body: String(payload.text.prefix(200))
            )
        }

        syncEngine.onIncomingFileSaved = { [weak self] record in
            guard let self else { return }
            self.prependTransferRecord(record)
            self.refreshRecentPhotos()
            self.showToast("📥 Saved \(record.fileName)")
            self.showNotchActivity(
                title: "Saved \(record.fileName)",
                subtitle: "From \(record.peerName)",
                kind: .success,
                localPath: record.localPath
            )
            MacNotificationService.shared.notify(
                title: "File Received",
                subtitle: record.fileName,
                body: "Saved to \(MacFileStorageService.shared.resolveDownloadDirectory().lastPathComponent)."
            )
        }

        syncEngine.onIncomingFileFailed = { [weak self] name, reason in
            guard let self else { return }
            let failedRecord = FileTransferRecord(
                id: UUID(),
                fileName: name,
                direction: .received,
                peerName: "Network Peer",
                localPath: nil,
                kind: .other,
                mimeType: "application/octet-stream",
                byteCount: 0,
                timestamp: Date(),
                status: .failed,
                statusMessage: reason
            )
            self.prependTransferRecord(failedRecord)
            self.showToast("❌ \(reason)")
            self.showNotchActivity(
                title: "Receive Failed",
                subtitle: "\(name): \(reason)",
                kind: .error
            )
            MacNotificationService.shared.notify(
                title: "File Receive Failed",
                subtitle: name,
                body: reason
            )
        }

        syncEngine.onIncomingTransferProgress = { [weak self] id, title, senderName, received, total, finished in
            guard let self else { return }
            if finished {
                self.activeTransfers.removeAll { $0.id == id }
                self.recomputeNotchLayout()
                if self.activeTransfers.isEmpty
                    && self.notchActivity == nil
                    && self.notchPresentation == .peek
                    && !self.isNotchHovered
                    && !self.isNotchPinnedOpen {
                    MacNotchWindowController.shared.collapseToRestingState()
                }
                return
            }

            let ratio = total > 0 ? min(Double(received) / Double(total), 1.0) : 0
            if let idx = self.activeTransfers.firstIndex(where: { $0.id == id }) {
                self.activeTransfers[idx].bytesTransferred = received
                self.activeTransfers[idx].totalBytes = total
                self.activeTransfers[idx].progress = ratio
            } else {
                self.activeTransfers.append(
                    ActiveTransferProgress(
                        id: id,
                        fileName: title,
                        peerName: senderName,
                        direction: .received,
                        progress: ratio,
                        bytesTransferred: received,
                        totalBytes: total
                    )
                )
                self.presentNotchPeekIfResting()
                self.recomputeNotchLayout()
            }
        }

        syncEngine.onIncomingScreenshot = { [weak self] pending in
            guard let self else { return }
            if !pending.contentHash.isEmpty {
                if self.receivedScreenshotHashes.contains(pending.contentHash) {
                    try? FileManager.default.removeItem(at: pending.tempURL)
                    return
                }
                self.receivedScreenshotHashes.insert(pending.contentHash)
            }

            if TrustStore.shared.isTrusted(deviceName: pending.senderName) {
                self.acceptScreenshot(pending, alwaysTrust: false)
            } else {
                self.pendingScreenshots.append(pending)
                self.showNotchActivity(
                    title: "Incoming Screenshot",
                    subtitle: "From \(pending.senderName)",
                    kind: .info
                )
                MacNotificationService.shared.notify(
                    title: "Incoming Screenshot",
                    subtitle: "From \(pending.senderName)",
                    body: "\(pending.originalName) — Open NearBind to Accept or Dismiss."
                )
            }
        }

        syncEngine.onRingRequested = { [weak self] in
            self?.showToast("🔔 Ping / Ring from remote device!")
            self?.showNotchActivity(
                title: "Ping Received",
                subtitle: "Nearby NearBind device pinged this Mac",
                kind: .info
            )
            MacNotificationService.shared.notify(
                title: "NearBind Ping",
                body: "A nearby device pinged this Mac."
            )
        }

        syncEngine.onMediaSessionsUpdated = { [weak self] in
            guard let self else { return }
            let merged = MacMediaAndInputService.shared.currentCachedMediaState()
            Task { @MainActor in
                await self.applyMediaStateUpdate(merged, allowAutoPeek: true)
            }
        }

        MacMediaAndInputService.shared.onMediaStateUpdated = { [weak self] updated in
            Task { @MainActor [weak self] in
                await self?.applyMediaStateUpdate(updated, allowAutoPeek: true)
            }
        }
    }

    func startAllServices() {
        MacNotificationService.shared.configure()
        syncEngine.start(deviceId: discoveryManager.deviceId, deviceName: discoveryManager.deviceName)
        discoveryManager.start()
        refreshRecentPhotos()
        registerMediaDistributedObservers()
        pollMediaImmediate()

        watchers.start(
            onClipboardChanged: { [weak self] text in
                self?.autoBroadcastClipboard(text)
            },
            onScreenshotDetected: { [weak self] url, name, hash in
                self?.broadcastMacScreenshot(url: url, fileName: name, contentHash: hash)
            },
            onPollMedia: { [weak self] in
                self?.pollMedia()
            },
            onRefreshPhotos: { [weak self] in
                self?.refreshRecentPhotos()
            },
            onPurgeStalePending: { [weak self] in
                self?.purgeStalePendingScreenshots()
            }
        )
    }

    func stopAllServices() {
        mediaProgressTimer?.invalidate()
        mediaProgressTimer = nil
        unregisterMediaDistributedObservers()
        watchers.stop()
        discoveryManager.stop()
        syncEngine.stop()
    }

    // MARK: - Clipboard Actions

    func readMacClipboard() -> String {
        NSPasteboard.general.string(forType: .string) ?? ""
    }

    func pasteMacClipboardIntoHistory() {
        let text = readMacClipboard()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast("Mac clipboard is empty")
            return
        }
        watchers.recordLocalOrigin(text)
        addClipboardEntry(text: text, senderName: "This Mac")
        showToast("Clipboard saved to History")
    }

    func copyHistoryItemToClipboard(_ item: ClipboardHistoryItem) {
        watchers.markIncomingClipboard(item.text)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(item.text, forType: .string)
        watchers.recordLocalOrigin(item.text)
        showToast("Copied to Mac clipboard")
    }

    func clearClipboardHistory() {
        clipboardHistory.removeAll()
        HistoryPersistenceStore.shared.saveClipboardHistory([])
        showToast("Clipboard history cleared")
    }

    private func addClipboardEntry(text: String, senderName: String) {
        if let first = clipboardHistory.first,
           first.text == text,
           Date().timeIntervalSince(first.timestamp) < 2.0 {
            return
        }
        let item = ClipboardHistoryItem(
            id: UUID(),
            text: text,
            preview: String(text.prefix(120)),
            senderName: senderName,
            timestamp: Date()
        )
        clipboardHistory.insert(item, at: 0)
        if clipboardHistory.count > 50 {
            clipboardHistory.removeLast(clipboardHistory.count - 50)
        }
        HistoryPersistenceStore.shared.saveClipboardHistory(clipboardHistory)
    }

    func deduplicatedPeers() -> [DevicePeer] {
        var seen = Set<String>()
        return peers.filter { $0.id != discoveryManager.deviceId && PairingManager.shared.isTrusted($0.id) && seen.insert($0.id).inserted }
    }

    func discoveredPeers() -> [DevicePeer] {
        var seen = Set<String>()
        let unique = peers.filter { $0.id != discoveryManager.deviceId && seen.insert($0.id).inserted }
        return unique.sorted { lhs, rhs in
            let lTrusted = PairingManager.shared.isTrusted(lhs.id)
            let rTrusted = PairingManager.shared.isTrusted(rhs.id)
            if lTrusted != rTrusted { return lTrusted }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    func becomeAdmin() {
        do { try PairingManager.shared.becomeAdmin() } catch { showToast(error.localizedDescription) }
    }

    func becomeAdminAndInvite(_ peer: DevicePeer) {
        Task {
            do {
                if PairingManager.shared.snapshot().role == "unpaired" {
                    try PairingManager.shared.becomeAdmin()
                }
                try await PairingManager.shared.invite(peer)
                showToast("Sent group invite to \(peer.name)")
            } catch {
                showToast(error.localizedDescription)
            }
        }
    }

    func relinquishAdmin() {
        Task {
            do { try await PairingManager.shared.relinquishAdmin() } catch { showToast(error.localizedDescription) }
        }
    }

    func invite(_ peer: DevicePeer) {
        Task { do { try await PairingManager.shared.invite(peer) } catch { showToast(error.localizedDescription) } }
    }

    func acceptInvite() {
        Task { do { try await PairingManager.shared.accept() } catch { showToast(error.localizedDescription) } }
    }

    func declineInvite() { PairingManager.shared.decline() }

    func confirmInvite(_ requestId: String) {
        Task { do { try await PairingManager.shared.confirm(requestId) } catch { showToast(error.localizedDescription) } }
    }

    func revokePair(_ id: String) {
        MacRemoteSessionService.shared.revoke(peerId: id)
        Task { await PairingManager.shared.revoke(id) }
    }

    // MARK: - Group Connection State, Directory, Notifications, Calls & Remote Control

    var unreadNotificationsCount: Int {
        mirroredNotifications.filter { !$0.isRead }.count
    }

    var hasInteractivePairingPrompt: Bool {
        if pairingState.role == "unpaired", pairingState.incoming != nil {
            return true
        }
        if pairingState.role == "admin", pairingState.outgoing.contains(where: { $0.code != nil }) {
            return true
        }
        return false
    }

    func refreshGroupConnectionState() {
        let trustedOnline = deduplicatedPeers()
        let nextState: GroupConnectionState
        if !discoveryManager.networkAvailable {
            nextState = .disconnected
        } else if !trustedOnline.isEmpty {
            nextState = .connected
        } else if (pairingState.role == "member" || (pairingState.role == "admin" && !pairingState.peers.isEmpty))
                    && discoveryManager.networkAvailable {
            nextState = .connecting
        } else {
            nextState = .disconnected
        }
        if groupConnectionState != nextState {
            groupConnectionState = nextState
        }
    }

    func refreshGroupMembers() {
        let snap = pairingState
        let liveMap = Dictionary(uniqueKeysWithValues: peers.map { ($0.id, $0) })
        if snap.role == "admin" {
            var list: [GroupDeviceInfo] = [
                GroupDeviceInfo(id: discoveryManager.deviceId, name: discoveryManager.deviceName, os: "macos", online: true)
            ]
            for member in snap.peers {
                let live = liveMap[member.id]
                list.append(GroupDeviceInfo(
                    id: member.id,
                    name: live?.name ?? member.name,
                    os: live?.os ?? "device",
                    online: live != nil
                ))
            }
            if groupMembers != list {
                groupMembers = list
            }
            return
        }
        if snap.role == "member", let adminId = snap.adminId, let adminPeer = liveMap[adminId] {
            let now = Date()
            if lastGroupAdminId == adminId && !groupMembers.isEmpty && now.timeIntervalSince(lastGroupMembersFetchAt) < 4.0 {
                return
            }
            lastGroupAdminId = adminId
            lastGroupMembersFetchAt = now
            Task { [weak self] in
                guard let self else { return }
                let fetched = await self.syncEngine.fetchGroupDevices(admin: adminPeer)
                if !fetched.isEmpty && self.groupMembers != fetched {
                    self.groupMembers = fetched
                }
            }
            return
        }
        lastGroupAdminId = nil
        if !groupMembers.isEmpty {
            groupMembers = []
        }
    }

    func sendTextToGroupMember(_ text: String, target: GroupDeviceInfo) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, target.id != discoveryManager.deviceId else { return }
        if let direct = deduplicatedPeers().first(where: { $0.id == target.id }) {
            sendText(text, to: direct)
            return
        }
        guard pairingState.role == "member", let adminId = pairingState.adminId,
              let adminPeer = deduplicatedPeers().first(where: { $0.id == adminId }) else {
            showToast("Admin offline for group relay")
            return
        }
        watchers.recordLocalOrigin(text)
        Task {
            let ok = await syncEngine.sendClipboardText(text, to: adminPeer, targetId: target.id)
            if ok {
                addClipboardEntry(text: text, senderName: "Sent -> \(target.name)")
                showToast("Sent to \(target.name) via group!")
                showNotchActivity(title: "Sent Text", subtitle: "To \(target.name)", kind: .clipboard)
            } else {
                showToast("Failed sending to \(target.name)")
            }
        }
    }

    func pickAndSendFilesToGroupMember(_ target: GroupDeviceInfo) {
        if let direct = deduplicatedPeers().first(where: { $0.id == target.id }) {
            pickAndSendFiles(to: direct, allowFolders: true)
            return
        }
        guard pairingState.role == "member", let adminId = pairingState.adminId,
              let adminPeer = deduplicatedPeers().first(where: { $0.id == adminId }) else {
            showToast("Admin offline for group relay")
            return
        }
        presentFilePicker(
            prompt: "Send to \(target.name)",
            message: "Select files to send to \(target.name) via group admin.",
            allowFolders: true
        ) { [weak self] urls in
            self?.sendURLs(urls, to: adminPeer, targetId: target.id, displayName: target.name)
        }
    }

    func decideRemoteControl(requestId: String, accept: Bool) {
        if let result = MacRemoteSessionService.shared.decide(requestId: requestId, accept: accept) {
            remoteSessionSnapshot = MacRemoteSessionService.shared.snapshot()
            showToast(result.accepted ? "Allowed remote control for \(result.name) (5 min)" : "Declined remote control for \(result.name)")
            ActivityLogger.shared.log("Remote control \(result.accepted ? "approved" : "declined") for \(result.name)", level: result.accepted ? .success : .warn)
        }
        recomputeNotchLayout()
    }

    func revokeRemoteControl(peerId: String? = nil) {
        MacRemoteSessionService.shared.revoke(peerId: peerId)
        remoteSessionSnapshot = MacRemoteSessionService.shared.snapshot()
        showToast("Stopped remote control access")
        ActivityLogger.shared.log("Remote control session revoked", level: .warn)
        recomputeNotchLayout()
    }

    func refreshPermissionStates() {
        hasScreenRecordingAccess = MacMediaAndInputService.shared.hasScreenRecordingPermission()
        hasAccessibilityAccess = MacMediaAndInputService.shared.hasAccessibilityPermission(prompt: false)
    }

    func requestScreenRecordingAccess() {
        _ = MacMediaAndInputService.shared.requestScreenRecordingPermission()
        refreshPermissionStates()
    }

    func requestAccessibilityAccess() {
        _ = MacMediaAndInputService.shared.hasAccessibilityPermission(prompt: true)
        refreshPermissionStates()
    }

    func markMirroredNotificationRead(_ item: MirroredNotificationItem, read: Bool) {
        MacNotificationSyncStore.shared.markRead(key: item.key, read: read)
        mirroredNotifications = MacNotificationSyncStore.shared.list()
    }

    func dismissMirroredNotification(_ item: MirroredNotificationItem) {
        MacNotificationSyncStore.shared.remove(key: item.key)
        MacNotificationService.shared.removeMirroredNotification(key: item.key)
        mirroredNotifications = MacNotificationSyncStore.shared.list()
        Task {
            await syncEngine.propagateNotificationDismiss(item: item)
        }
    }

    func clearMirroredNotifications() {
        let removed = MacNotificationSyncStore.shared.clearAll()
        for item in removed {
            MacNotificationService.shared.removeMirroredNotification(key: item.key)
        }
        mirroredNotifications = []
        activeCallBanner = nil
        showToast("Cleared synced notifications")
    }

    func performCallAction(sourceId: String, notificationId: String, action: String) {
        Task {
            let (ok, errText) = await syncEngine.sendCallAction(sourceId: sourceId, notificationId: notificationId, action: action)
            if ok {
                showToast("Sent call action: \(action.capitalized)")
            } else {
                showToast(errText ?? "Could not send call action")
            }
        }
    }

    func clearRecentCalls() {
        MacCallHistoryStore.shared.clearAll()
        recentCalls = []
        showToast("Cleared recent call history")
    }

    func removeRecentCall(_ record: RecentCallRecord) {
        MacCallHistoryStore.shared.remove(id: record.id)
        recentCalls = MacCallHistoryStore.shared.list()
    }

    func callBack(_ record: RecentCallRecord, overrideNumber: String? = nil, forceKind: CallSourceKind? = nil) {
        let targetKind = forceKind ?? record.callKind
        Task {
            var number = MacCallHistoryStore.sanitizePhoneNumber(overrideNumber ?? record.phoneNumber)
            if number.isEmpty {
                if let resolved = await MacCallHistoryStore.resolveNumberFromMacContacts(displayName: record.displayName) {
                    number = resolved
                }
            }
            if !number.isEmpty && number != record.phoneNumber {
                MacCallHistoryStore.shared.updatePhoneNumber(id: record.id, phoneNumber: number)
            }

            if number.isEmpty && overrideNumber == nil {
                pendingCallbackEdit = record
                if isNotchMode {
                    MacNotchWindowController.shared.restoreDashboard()
                }
                showToast("Enter phone number to dial \(record.displayName) on your phone")
                return
            }

            // Dial exclusively through the connected Android phone (Phone dialer or phone WhatsApp)
            let result = await syncEngine.sendCallCallback(
                sourceId: record.sourceId,
                displayName: record.displayName,
                phoneNumber: number,
                callKind: targetKind
            )
            if result.ok {
                showToast("Opening \(targetKind.displayLabel) on \(record.sourceName) for \(record.displayName)…")
                showNotchActivity(
                    title: "Calling Back on Phone",
                    subtitle: "\(record.displayName) • \(targetKind.displayLabel)",
                    kind: .info
                )
            } else if result.statusCode == 404 {
                showToast("Update NearBind Android app on \(record.sourceName) to enable phone callback")
                showNotchActivity(
                    title: "Phone Update Needed",
                    subtitle: "Install updated NearBind APK on \(record.sourceName)",
                    kind: .error
                )
            } else {
                showToast(result.error ?? "Could not reach \(record.sourceName) for callback")
                showNotchActivity(
                    title: "Callback Failed",
                    subtitle: result.error ?? "\(record.sourceName) is unreachable",
                    kind: .error
                )
            }
        }
    }

    func clearRecentPhotos() {
        MacPhotoDismissalStore.shared.dismissAll(recentPhotos)
        recentPhotos = []
        showToast("Cleared recent photos")
    }

    func openPhoneMirrorViewer(for peer: DevicePeer) {
        activePhoneMirrorPeer = peer
    }

    func openPhoneMirrorViewer(forGroupMember member: GroupDeviceInfo) {
        if let direct = deduplicatedPeers().first(where: { $0.id == member.id }) {
            activePhoneMirrorPeer = direct
            return
        }
        activePhoneMirrorPeer = DevicePeer(id: member.id, name: member.name, os: member.os, host: "", port: 52520)
    }

    private func autoBroadcastClipboard(_ text: String) {
        let targets = deduplicatedPeers()
        guard !targets.isEmpty else { return }
        watchers.recordLocalOrigin(text)
        ActivityLogger.shared.log("Auto-syncing clipboard (\(text.count) chars) from this Mac to \(targets.count) device(s)")
        addClipboardEntry(text: text, senderName: "This Mac")
        for peer in targets {
            Task {
                _ = await syncEngine.sendClipboardText(text, to: peer)
            }
        }
        showNotchActivity(
            title: "Clipboard Synced",
            subtitle: "Auto-sent to \(targets.count) device(s)",
            kind: .clipboard,
            duration: 2.2
        )
    }

    func sendText(_ text: String, to peer: DevicePeer) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, peer.id != discoveryManager.deviceId,
              PairingManager.shared.isTrusted(peer.id) else { return }
        watchers.recordLocalOrigin(text)
        Task {
            let ok = await syncEngine.sendClipboardText(text, to: peer)
            if ok {
                addClipboardEntry(text: text, senderName: "Sent -> \(peer.name)")
                ActivityLogger.shared.log("Sent clipboard to \(peer.name)", level: .success)
                showToast("Sent to \(peer.name)!")
                showNotchActivity(title: "Sent Text", subtitle: "To \(peer.name)", kind: .clipboard)
            } else {
                ActivityLogger.shared.log("Failed sending clipboard to \(peer.name)", level: .error)
                showToast("Failed sending to \(peer.name)")
                showNotchActivity(title: "Send Failed", subtitle: "Could not reach \(peer.name)", kind: .error)
            }
        }
    }

    func broadcastText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targets = deduplicatedPeers()
        guard !targets.isEmpty else {
            showToast("No connected devices on Wi-Fi")
            showNotchActivity(title: "No Devices Found", subtitle: "Connect a device on Wi-Fi first", kind: .error)
            return
        }
        watchers.recordLocalOrigin(text)
        addClipboardEntry(text: text, senderName: "Broadcast")
        Task {
            var count = 0
            for peer in targets {
                if await syncEngine.sendClipboardText(text, to: peer) {
                    count += 1
                }
            }
            if count > 0 {
                showToast("Sent to \(count) device(s)!")
                showNotchActivity(title: "Clipboard Broadcast", subtitle: "Delivered to \(count) device(s)", kind: .clipboard)
            } else {
                showToast("Failed sending to devices")
                showNotchActivity(title: "Broadcast Failed", subtitle: "Devices did not respond", kind: .error)
            }
        }
    }

    // MARK: - File Sending (NSOpenPanel + Drag/Drop + Folders)

    func pickAndSendFiles(to peer: DevicePeer, allowFolders: Bool = false) {
        presentFilePicker(
            prompt: "Send to \(peer.name)",
            message: allowFolders
                ? "Select files or folders to send to \(peer.name)."
                : "Select images, PDFs, or documents to send to \(peer.name).",
            allowFolders: allowFolders
        ) { [weak self] urls in
            self?.sendURLs(urls, to: peer)
        }
    }

    func pickAndSendFilesToAll(allowFolders: Bool = false) {
        let targets = deduplicatedPeers()
        guard !targets.isEmpty else {
            showToast("No connected devices on Wi-Fi")
            showNotchActivity(title: "No Devices Found", subtitle: "Connect a phone or PC on Wi-Fi first", kind: .error)
            return
        }
        presentFilePicker(
            prompt: "Broadcast to \(targets.count)",
            message: "Select files to broadcast to all connected NearBind devices.",
            allowFolders: allowFolders
        ) { [weak self] urls in
            self?.sendURLsToAll(urls)
        }
    }

    private func presentFilePicker(
        prompt: String,
        message: String,
        allowFolders: Bool,
        onSelect: ([URL]) -> Void
    ) {
        notchHasOpenMenu = true
        defer { notchHasOpenMenu = false }
        NSApp.activate(ignoringOtherApps: true)

        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = allowFolders
        panel.allowsMultipleSelection = true
        panel.prompt = prompt
        panel.message = message

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            onSelect(panel.urls)
        }
    }

    func sendURLs(_ urls: [URL], to peer: DevicePeer, targetId: String? = nil, displayName: String? = nil) {
        guard !urls.isEmpty else { return }
        let labelName = displayName ?? peer.name
        showToast("Preparing files for \(labelName)...")
        presentNotchPeekIfResting()

        Task {
            let (staged, errors) = await Task.detached(priority: .userInitiated) {
                MacFileStorageService.shared.stageURLsForUpload(urls)
            }.value
            defer { staged.forEach { MacFileStorageService.shared.cleanupStaged($0) } }

            for err in errors {
                ActivityLogger.shared.log("Staging error: \(err)", level: .error)
            }

            guard !staged.isEmpty else {
                let errText = errors.first ?? "No valid files selected."
                showToast(errText)
                showNotchActivity(title: "Upload Failed", subtitle: errText, kind: .error)
                return
            }

            let result = await transmitStaged(staged, to: peer, targetId: targetId, displayName: labelName)
            if result.cancelled { showToast("Transfer cancelled"); return }
            let sentCount = result.sent
            if sentCount == staged.count {
                let msg = sentCount == 1 ? "Sent \(staged[0].fileName) to \(labelName)!" : "Sent \(sentCount) files to \(labelName)!"
                showToast(msg)
                showNotchActivity(
                    title: sentCount == 1 ? "Sent \(staged[0].fileName)" : "Sent \(sentCount) Files",
                    subtitle: "To \(labelName)",
                    kind: .success
                )
            } else if sentCount > 0 {
                showToast("Sent \(sentCount)/\(staged.count) files to \(labelName)")
                showNotchActivity(title: "Partial Send", subtitle: "\(sentCount)/\(staged.count) to \(labelName)", kind: .error)
            } else {
                showToast("Failed sending to \(labelName)")
                showNotchActivity(title: "Send Failed", subtitle: "Could not reach \(labelName)", kind: .error)
            }
        }
    }

    func sendURLsToAll(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        let targets = deduplicatedPeers()
        guard !targets.isEmpty else {
            showToast("No connected devices on Wi-Fi")
            showNotchActivity(title: "No Devices Found", subtitle: "Connect a device on Wi-Fi first", kind: .error)
            return
        }

        showToast("Broadcasting \(urls.count) item(s) to \(targets.count) device(s)...")
        presentNotchPeekIfResting()

        Task {
            let (staged, errors) = await Task.detached(priority: .userInitiated) {
                MacFileStorageService.shared.stageURLsForUpload(urls)
            }.value
            defer { staged.forEach { MacFileStorageService.shared.cleanupStaged($0) } }

            for err in errors {
                ActivityLogger.shared.log("Staging error: \(err)", level: .error)
            }

            guard !staged.isEmpty else {
                let errText = errors.first ?? "No valid files selected."
                showToast(errText)
                showNotchActivity(title: "Broadcast Failed", subtitle: errText, kind: .error)
                return
            }

            var reachedPeers = 0
            for peer in targets {
                let result = await transmitStaged(staged, to: peer)
                if result.cancelled { showToast("Transfer cancelled"); return }
                if result.sent > 0 {
                    reachedPeers += 1
                }
            }

            if reachedPeers > 0 {
                showToast("Sent \(staged.count) file(s) to \(reachedPeers) device(s)!")
                showNotchActivity(
                    title: "Broadcast Complete",
                    subtitle: "\(staged.count) item(s) -> \(reachedPeers) device(s)",
                    kind: .success
                )
            } else {
                showToast("Failed sending to any connected device")
                showNotchActivity(title: "Broadcast Failed", subtitle: "Check Wi-Fi connection", kind: .error)
            }
        }
    }

    private func transmitStaged(_ staged: [StagedMacUpload], to peer: DevicePeer, targetId: String? = nil, displayName: String? = nil) async -> (sent: Int, cancelled: Bool) {
        let labelName = displayName ?? peer.name
        var sentCount = 0
        for item in staged {
            let progressId = UUID()
            let initialProgress = ActiveTransferProgress(
                id: progressId,
                fileName: item.fileName,
                peerName: labelName,
                direction: .sent,
                progress: 0,
                bytesTransferred: 0,
                totalBytes: item.byteCount
            )
            activeTransfers.append(initialProgress)

            let transferId = UUID().uuidString
            ActivityLogger.shared.log("Sending \"\(item.fileName)\" to \(labelName) (\(peer.host):\(peer.port), transferId=\(transferId))...")

            let (ok, info) = await syncEngine.sendStagedFile(item, to: peer, transferId: transferId, targetId: targetId, progressID: progressId) { [weak self] sent, total in
                Task { @MainActor [weak self] in
                    guard let self,
                          let idx = self.activeTransfers.firstIndex(where: { $0.id == progressId }) else { return }
                    self.activeTransfers[idx].bytesTransferred = sent
                    self.activeTransfers[idx].totalBytes = total
                    self.activeTransfers[idx].progress = total > 0 ? min(Double(sent) / Double(total), 1.0) : 0
                }
            }

            activeTransfers.removeAll { $0.id == progressId }
            let cancelled = cancellingTransferIDs.remove(progressId) != nil

            let record = FileTransferRecord(
                id: UUID(),
                fileName: item.fileName,
                direction: .sent,
                peerName: labelName,
                localPath: nil,
                kind: item.kind,
                mimeType: item.mimeType,
                byteCount: item.byteCount,
                timestamp: Date(),
                status: ok ? .completed : .failed,
                statusMessage: cancelled ? "Cancelled by you" : ok ? "Sent to \(labelName)" : info
            )
            prependTransferRecord(record)
            if cancelled {
                return (sentCount, true)
            }

            if ok {
                sentCount += 1
                showToast("100% · \(item.fileName) sent")
                ActivityLogger.shared.log("Sent \"\(item.fileName)\" to \(labelName)", level: .success)
            } else {
                ActivityLogger.shared.log("Failed sending \"\(item.fileName)\" to \(labelName): \(info)", level: .error)
            }
        }
        return (sentCount, false)
    }

    // MARK: - Notch Actions, Dynamic Layout, Drag & Drop, Media & Hardware Volume

    func recomputeNotchLayout(animated: Bool = true) {
        let isStealth = isFullScreenContext && fullScreenNotchBehavior == .autoAdapt
        let next = NotchLayoutEngine.compute(
            presentation: notchPresentation,
            metrics: notchMetrics,
            tab: selectedNotchTab,
            activeTransfers: activeTransfers,
            pendingScreenshotsCount: pendingScreenshots.count,
            transferHistoryCount: transferHistory.count,
            droppedURLsCount: notchDroppedURLs.count,
            recentCallsCount: recentCalls.count,
            peersCount: selectedNotchTab == .devices ? discoveredPeers().count : deduplicatedPeers().count,
            activity: notchActivity,
            clipboardPreviewLength: notchClipboardPreviewLength,
            showQuickNoteInput: notchShowQuickNote,
            showManualIPInput: notchShowManualIP,
            fullScreenStealthActive: isStealth,
            hasActiveCall: activeCallBanner != nil,
            hasRemoteControlBanner: !remoteSessionSnapshot.pending.isEmpty || !remoteSessionSnapshot.active.isEmpty,
            hasPairingPrompt: hasInteractivePairingPrompt
        )
        guard next != notchLayout else { return }
        if animated {
            withAnimation(.spring(response: 0.20, dampingFraction: 0.86, blendDuration: 0.05)) {
                notchLayout = next
            }
        } else {
            notchLayout = next
        }
    }

    func enterNotchMode() {
        MacNotchWindowController.shared.enterNotchMode()
    }

    func restoreFromNotchMode() {
        MacNotchWindowController.shared.restoreDashboard()
    }

    func syncClipboardFromNotch() {
        let text = readMacClipboard()
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast("Mac clipboard is empty")
            showNotchActivity(title: "Clipboard Empty", subtitle: "Copy text on Mac first", kind: .info)
            return
        }
        let targets = deduplicatedPeers()
        guard !targets.isEmpty else {
            showToast("No connected devices on Wi-Fi")
            showNotchActivity(title: "No Devices Found", subtitle: "Paste copied locally; no peers online", kind: .error)
            return
        }
        broadcastText(text)
        showNotchActivity(
            title: "Syncing Clipboard",
            subtitle: "Sending \(text.count) chars to \(targets.count) device(s)",
            kind: .clipboard
        )
    }

    func handleNotchDroppedURLs(_ urls: [URL]) {
        let valid = urls.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !valid.isEmpty else { return }

        let targets = deduplicatedPeers()
        if targets.count == 1, let onlyPeer = targets.first {
            notchDroppedURLs = []
            sendURLs(valid, to: onlyPeer)
            MacNotchWindowController.shared.expandInteractive(tab: .tray, pin: false)
        } else {
            notchDroppedURLs = valid
            MacNotchWindowController.shared.expandInteractive(tab: .tray, pin: true)
            if targets.isEmpty {
                showNotchActivity(title: "Staged \(valid.count) item(s)", subtitle: "Connect a device to deliver", kind: .info)
            }
        }
    }

    func sendNotchDroppedURLs(to peer: DevicePeer?) {
        let queued = notchDroppedURLs
        guard !queued.isEmpty else { return }
        notchDroppedURLs = []
        if let peer {
            sendURLs(queued, to: peer)
        } else {
            sendURLsToAll(queued)
        }
    }

    func showNotchActivity(
        title: String,
        subtitle: String,
        kind: NotchActivityAlert.Kind,
        localPath: String? = nil,
        duration: TimeInterval = 3.2
    ) {
        if let call = activeCallBanner, !call.ended {
            return
        }
        notchActivityTask?.cancel()
        let alert = NotchActivityAlert(
            title: title,
            subtitle: subtitle,
            kind: kind,
            localPath: localPath
        )
        let shouldPeek = MacNotchWindowController.shared.canPresentNotch
            && notchPresentation == .collapsed
            && !isNotchTucked

        withAnimation(.spring(response: 0.20, dampingFraction: 0.86, blendDuration: 0.05)) {
            notchActivity = alert
            if shouldPeek {
                notchPresentation = .peek
            }
        }
        recomputeNotchLayout()

        notchActivityTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled, let self else { return }
            withAnimation(.spring(response: 0.20, dampingFraction: 0.86)) {
                self.notchActivity = nil
            }
            self.recomputeNotchLayout()
            if self.notchPresentation == .peek
                && !self.isNotchHovered
                && !self.isNotchPinnedOpen
                && self.activeTransfers.isEmpty
                && self.pendingScreenshots.isEmpty
                && self.activeCallBanner == nil
                && self.remoteSessionSnapshot.pending.isEmpty
                && !self.hasInteractivePairingPrompt {
                MacNotchWindowController.shared.collapseToRestingState()
            }
        }
    }

    private func presentNotchPeekIfResting(wakeFromTuck: Bool = false) {
        if wakeFromTuck && isNotchTucked {
            MacNotchWindowController.shared.wakeNotchIfNeeded()
        }
        guard MacNotchWindowController.shared.canPresentNotch,
              notchPresentation == .collapsed,
              !isNotchTucked else { return }
        withAnimation(.spring(response: 0.20, dampingFraction: 0.86, blendDuration: 0.05)) {
            notchPresentation = .peek
        }
        recomputeNotchLayout()
    }

    func refreshSystemVolume() {
        let vol = MacMediaAndInputService.shared.getSystemVolume()
        let muted = MacMediaAndInputService.shared.getSystemMute()
        if abs(systemVolume - vol.volume) > 0.002 {
            systemVolume = vol.volume
        }
        if volumeControlAvailable != vol.available {
            volumeControlAvailable = vol.available
        }
        if systemMuted != muted {
            systemMuted = muted
        }
    }

    func setHardwareVolume(_ value: Float) {
        let clamped = min(max(value, 0.0), 1.0)
        systemVolume = clamped
        systemMuted = clamped <= 0.005
        MacMediaAndInputService.shared.setSystemVolume(clamped)
    }

    var effectiveDisplayVolume: Float {
        if mediaState.hasMedia && mediaState.sourceType == "extension" {
            return Float(min(max(mediaState.volume, 0), 1))
        }
        return systemVolume
    }

    var effectiveIsMuted: Bool {
        if mediaState.hasMedia && mediaState.sourceType == "extension" {
            return mediaState.muted
        }
        return systemMuted
    }

    func setEffectiveMediaVolume(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        if mediaState.hasMedia && mediaState.sourceType == "extension" {
            controlMedia("set_media_volume", value: Double(clamped))
        } else {
            setHardwareVolume(clamped)
        }
    }

    func toggleEffectiveMute() {
        if mediaState.hasMedia && mediaState.sourceType == "extension" {
            controlMedia("toggle_mute")
        } else {
            systemMuted = MacMediaAndInputService.shared.toggleSystemMute()
        }
    }

    func selectMediaSession(_ session: MediaSessionItem) {
        Task {
            let state = MacMediaAndInputService.shared.selectSession(session.sessionId)
            await applyMediaStateUpdate(state, allowAutoPeek: false)
        }
    }

    func seekMedia(toSeconds seconds: Double) {
        progressModel.seconds = max(0, seconds)
        controlMedia("seek_to", position: max(0, seconds))
    }

    func focusActiveMediaTab() {
        controlMedia("focus_tab")
    }

    var activeRunningBrowserName: String? {
        MacMediaAndInputService.shared.runningSupportedBrowserName()
    }

    func requestAndConnectBrowser() {
        let browserName = MacMediaAndInputService.shared.runningSupportedBrowserName() ?? "Browser"
        Task {
            let granted = await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    continuation.resume(returning: MacMediaAndInputService.shared.requestBrowserAutomationPermissions())
                }
            }
            pollMediaImmediate()
            if granted {
                showToast("Automation linked for \(browserName) — scanning tabs…")
            } else {
                openBrowserExtensionFolder()
                showToast("Enable Automation in Privacy settings or load unpacked extension in \(browserName)")
            }
        }
    }

    func openBrowserExtensionFolder() {
        let fm = FileManager.default
        let candidates: [URL?] = [
            Bundle.main.resourceURL?.appendingPathComponent("browser-extension", isDirectory: true),
            Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("browser-extension", isDirectory: true),
            URL(fileURLWithPath: "/Users/pratishthasaxena/Documents/xcode test proj/NearBind/browser-extension", isDirectory: true)
        ]
        if let found = candidates.compactMap({ $0 }).first(where: { fm.fileExists(atPath: $0.path) }) {
            NSWorkspace.shared.open(found)
            showToast("Load unpacked in Chrome / Brave / Edge extensions")
        } else {
            showToast("Extension folder: NearBind/browser-extension")
        }
    }

    private func registerMediaDistributedObservers() {
        unregisterMediaDistributedObservers()
        let dc = DistributedNotificationCenter.default()
        musicDistObserver = dc.addObserver(
            forName: NSNotification.Name("com.apple.Music.playerInfo"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleDistributedMediaPoll()
            }
        }
        spotifyDistObserver = dc.addObserver(
            forName: NSNotification.Name("com.spotify.client.PlaybackStateChanged"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleDistributedMediaPoll()
            }
        }
    }

    private func scheduleDistributedMediaPoll() {
        distributedMediaPollTask?.cancel()
        distributedMediaPollTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 250_000_000)
            guard !Task.isCancelled else { return }
            self?.pollMediaImmediate()
        }
    }

    private func unregisterMediaDistributedObservers() {
        distributedMediaPollTask?.cancel()
        distributedMediaPollTask = nil
        let dc = DistributedNotificationCenter.default()
        if let obs = musicDistObserver {
            dc.removeObserver(obs)
            musicDistObserver = nil
        }
        if let obs = spotifyDistObserver {
            dc.removeObserver(obs)
            spotifyDistObserver = nil
        }
    }

    // MARK: - Screenshots, Photos, Media & Actions

    func acceptScreenshot(_ pending: PendingScreenshot, alwaysTrust: Bool) {
        pendingScreenshots.removeAll { $0.id == pending.id }
        if alwaysTrust {
            TrustStore.shared.setTrusted(deviceName: pending.senderName, trusted: true)
        }
        defer { try? FileManager.default.removeItem(at: pending.tempURL) }

        guard let data = try? Data(contentsOf: pending.tempURL), !data.isEmpty else {
            showToast("Unable to read incoming screenshot.")
            return
        }

        do {
            let destURL = try MacFileStorageService.shared.saveIncomingFile(data: data, desiredName: pending.originalName)
            let record = FileTransferRecord(
                id: UUID(),
                fileName: destURL.lastPathComponent,
                direction: .received,
                peerName: pending.senderName,
                localPath: destURL.path,
                kind: .image,
                mimeType: "image/png",
                byteCount: Int64(data.count),
                timestamp: Date(),
                status: .completed,
                statusMessage: "Screenshot from \(pending.senderName)"
            )
            prependTransferRecord(record)
            refreshRecentPhotos()
            ActivityLogger.shared.log("Saved screenshot \"\(destURL.lastPathComponent)\" from \(pending.senderName)", level: .success)
            showToast("📸 Saved screenshot \(destURL.lastPathComponent)")
            showNotchActivity(
                title: "Saved \(destURL.lastPathComponent)",
                subtitle: "Screenshot from \(pending.senderName)",
                kind: .success,
                localPath: destURL.path
            )
        } catch {
            showToast("Failed saving screenshot: \(error.localizedDescription)")
        }
    }

    func dismissScreenshot(_ pending: PendingScreenshot) {
        pendingScreenshots.removeAll { $0.id == pending.id }
        try? FileManager.default.removeItem(at: pending.tempURL)
        ActivityLogger.shared.log("Dismissed screenshot \"\(pending.originalName)\"", level: .warn)
    }

    private func broadcastMacScreenshot(url: URL, fileName: String, contentHash: String) {
        let trusted = deduplicatedPeers()
        guard !trusted.isEmpty else { return }
        ActivityLogger.shared.log("Detected Mac screenshot \(fileName), broadcasting to \(trusted.count) peer(s)...")
        Task {
            await syncEngine.broadcastScreenshotFile(url, fileName: fileName, contentHash: contentHash, to: trusted)
        }
    }

    private func purgeStalePendingScreenshots() {
        let cutoff = Date().addingTimeInterval(-600)
        for item in pendingScreenshots where item.timestamp < cutoff {
            try? FileManager.default.removeItem(at: item.tempURL)
        }
        pendingScreenshots.removeAll { $0.timestamp < cutoff }
    }

    func refreshRecentPhotos() {
        guard !isScanningRecentPhotos else { return }
        isScanningRecentPhotos = true
        Task { [weak self] in
            let scanned = await Task.detached(priority: .utility) {
                MacFileStorageService.shared.scanRecentPhotos()
            }.value
            guard let self else { return }
            self.isScanningRecentPhotos = false
            if self.recentPhotos != scanned {
                self.recentPhotos = scanned
            }
        }
    }

    func pingPeer(_ peer: DevicePeer) {
        Task {
            let ok = await syncEngine.ringPeer(peer)
            showToast(ok ? "Ping sent to \(peer.name)" : "Failed pinging \(peer.name)")
            showNotchActivity(
                title: ok ? "Pinged \(peer.name)" : "Ping Failed",
                subtitle: ok ? "\(peer.host):\(peer.port)" : "Device unreachable",
                kind: ok ? .success : .error
            )
        }
    }

    func controlMedia(_ action: String, sessionId: String? = nil, value: Double? = nil, position: Double? = nil) {
        Task {
            let state = await MacMediaAndInputService.shared.controlMedia(
                action: action,
                sessionId: sessionId,
                value: value,
                position: position
            )
            await applyMediaStateUpdate(state, allowAutoPeek: false)
            refreshSystemVolume()
        }
    }

    func pollMediaImmediate() {
        Task {
            let state = await MacMediaAndInputService.shared.getMediaState(forceRefresh: true)
            await applyMediaStateUpdate(state, allowAutoPeek: false)
            refreshSystemVolume()
        }
    }

    private func pollMedia() {
        volumePollTick += 1
        if notchPresentation == .expanded || volumePollTick % 2 == 0 {
            refreshSystemVolume()
        }
        Task {
            let state = await MacMediaAndInputService.shared.getMediaState()
            await applyMediaStateUpdate(state, allowAutoPeek: true)
        }
    }

    private func applyMediaStateUpdate(_ state: MediaState, allowAutoPeek: Bool) async {
        let oldHasMedia = mediaState.hasMedia
        let oldPlaying = mediaState.playing
        let oldTrackKey = "\(mediaState.sessionId)|\(mediaState.title)"

        if !mediaState.isSemanticallyEqual(to: state) {
            mediaState = state
        }
        if !state.playing || abs(progressModel.seconds - state.currentTime) > 1.8 {
            progressModel.seconds = state.currentTime
        }

        if state.hasMedia {
            let artKey = "\(state.app)|\(state.sessionId)|\(state.title)|\(state.artworkUrl)"
            if artKey != lastAppliedArtworkKey {
                lastAppliedArtworkKey = artKey
                let fetched = await MacMediaAndInputService.shared.fetchArtworkIfNeeded(for: state)
                if fetched !== mediaArtwork {
                    mediaArtwork = fetched
                }
            }
        } else {
            if !lastAppliedArtworkKey.isEmpty {
                lastAppliedArtworkKey = ""
            }
            if mediaArtwork != nil {
                mediaArtwork = nil
            }
        }

        syncMediaProgressTicker()

        let newTrackKey = "\(state.sessionId)|\(state.title)"
        let isActivePlaying = state.playing || state.status == "Playing" || state.status == "Active"
        if allowAutoPeek && state.hasMedia && isActivePlaying && !state.title.isEmpty
            && (!oldHasMedia || !oldPlaying || oldTrackKey != newTrackKey)
            && newTrackKey != lastAutoPeekTrackKey {
            lastAutoPeekTrackKey = newTrackKey
            let appTag = state.siteName.isEmpty ? state.app : "\(state.siteName) • \(state.app)"
            showNotchActivity(
                title: state.title,
                subtitle: appTag,
                kind: .info,
                duration: 2.4
            )
        } else if !state.hasMedia {
            lastAutoPeekTrackKey = ""
        }
    }

    private func syncMediaProgressTicker() {
        let shouldTick = mediaState.hasMedia && mediaState.playing && !mediaState.buffering && mediaState.duration > 0
        if shouldTick && mediaProgressTimer == nil {
            mediaProgressTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self,
                          self.mediaState.hasMedia,
                          self.mediaState.playing,
                          !self.mediaState.buffering else { return }
                    let dur = self.mediaState.duration
                    if dur > 0 {
                        self.progressModel.seconds = min(dur, self.progressModel.seconds + 1.0)
                    } else {
                        self.progressModel.seconds += 1.0
                    }
                }
            }
        } else if !shouldTick {
            mediaProgressTimer?.invalidate()
            mediaProgressTimer = nil
        }
    }

    // MARK: - Download Folder & Transfer History Helpers

    func chooseDownloadFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Select Folder"
        panel.message = "Choose where NearBind saves received files."

        if panel.runModal() == .OK, let url = panel.url {
            if MacFileStorageService.shared.setCustomDownloadDirectory(url) {
                downloadFolderPath = MacFileStorageService.shared.resolveDownloadDirectory().path
                showToast("Download folder updated")
            } else {
                showToast("Could not save folder permission")
            }
        }
    }

    func resetDownloadFolder() {
        MacFileStorageService.shared.resetDownloadDirectoryToDefault()
        downloadFolderPath = MacFileStorageService.shared.resolveDownloadDirectory().path
        showToast("Reset to Downloads/ClipShare")
    }

    func openDownloadFolderInFinder() {
        let dir = MacFileStorageService.shared.resolveDownloadDirectory()
        NSWorkspace.shared.open(dir)
    }

    func openTransferFile(_ record: FileTransferRecord) {
        guard let path = record.localPath, FileManager.default.fileExists(atPath: path) else {
            showToast("File is not stored locally")
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    func revealTransferInFinder(_ record: FileTransferRecord) {
        guard let path = record.localPath, FileManager.default.fileExists(atPath: path) else {
            showToast("File not found on disk")
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func deleteTransferRecord(_ record: FileTransferRecord) {
        transferHistory.removeAll { $0.id == record.id }
        HistoryPersistenceStore.shared.saveTransfers(transferHistory)
    }

    func clearTransferHistory() {
        transferHistory.removeAll()
        HistoryPersistenceStore.shared.saveTransfers([])
        showToast("Transfer history cleared")
    }

    func uninstallClipShare(removeReceivedDownloads: Bool = false) {
        stopAllServices()
        MacNotchWindowController.shared.hidePanel()
        let launched = ClipShareMacUninstallerEngine.launchDetachedFromMainApp(
            removeReceivedDownloads: removeReceivedDownloads
        )
        if launched {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                NSApp.terminate(nil)
            }
        } else {
            showToast("Could not launch NearBind Uninstaller")
        }
    }

    private func prependTransferRecord(_ record: FileTransferRecord) {
        transferHistory.insert(record, at: 0)
        if transferHistory.count > 100 {
            transferHistory.removeLast(transferHistory.count - 100)
        }
        HistoryPersistenceStore.shared.saveTransfers(transferHistory)
    }

    func showToast(_ msg: String) {
        toastTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            toastMessage = msg
        }
        toastTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 2_800_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                self?.toastMessage = nil
            }
        }
    }
}
