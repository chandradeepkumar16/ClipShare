import Combine
import Foundation
import Photos
import PhotosUI
import SwiftUI
import UIKit

struct RemoteSessionTarget: Identifiable, Equatable {
    let id: String
    let transportPeer: DevicePeer
    let targetId: String?
    let displayName: String
    let os: String
}

@MainActor
final class ClipShareViewModel: ObservableObject {
    @Published var peers: [DevicePeer] = []
    @Published var pairingState = PairingManager.shared.snapshot()
    @Published var groupConnectionState: GroupConnectionState = .disconnected
    @Published var groupMembers: [GroupDeviceInfo] = []
    @Published var mediaState = MediaState()
    @Published var receivedFiles: [ReceivedFileRecord] = []
    @Published var clipboardHistory: [ClipboardHistoryItem] = []
    @Published var mirroredNotifications: [MirroredNotificationItem] = []
    @Published var activeCallBanner: ActiveCallBanner?
    @Published var selectedDesktopTargetId: String?
    @Published var toastMessage: String?
    @Published var pendingScreenshot: PendingScreenshot?
    @Published var showPhotosPermissionAlert = false
    @Published var activeTouchpadTarget: RemoteSessionTarget?
    @Published var activeMirrorTarget: RemoteSessionTarget?

    @Published var autoSyncScreenshots: Bool = ClipSharePreferences.shared.autoSyncScreenshots {
        didSet { ClipSharePreferences.shared.autoSyncScreenshots = autoSyncScreenshots }
    }
    @Published var mirroredNotificationsEnabled: Bool = ClipSharePreferences.shared.mirroredNotificationsEnabled {
        didSet { ClipSharePreferences.shared.mirroredNotificationsEnabled = mirroredNotificationsEnabled }
    }
    @Published var dynamicIslandEnabled: Bool = ClipSharePreferences.shared.dynamicIslandEnabled {
        didSet {
            ClipSharePreferences.shared.dynamicIslandEnabled = dynamicIslandEnabled
            if dynamicIslandEnabled {
                recomputeGroupConnectionState()
            } else {
                IosDynamicIslandManager.shared.endAll()
            }
        }
    }

    let phoneShareService = PhoneScreenShareService.shared
    let discoveryManager = NetworkDiscoveryManager(localPort: 52520)
    let syncEngine = ClipboardSyncEngine(port: 52520)

    private var cancellables = Set<AnyCancellable>()
    private var mediaPollTask: Task<Void, Never>?
    private var groupPollTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var servicesRunning = false
    private var backgroundTaskId: UIBackgroundTaskIdentifier = .invalid
    private var lastAutoUploadedAssetId: String?
    private var lastDynamicIslandNotificationToken: String?
    private var lastDynamicIslandCallToken: String?
    private var lastDynamicIslandInviteId: String?

    init() {
        receivedFiles = DocumentStorageService.shared.loadRecords()
        clipboardHistory = IosClipboardHistoryStore.shared.loadAll()
        refreshNotificationState(announceToIsland: false)
        IosMirroredNotificationStore.shared.configureUserNotifications()

        phoneShareService.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.objectWillChange.send()
            }
            .store(in: &cancellables)

        discoveryManager.$peers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updated in
                self?.peers = updated
                self?.recomputeGroupConnectionState()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: PairingManager.changed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self else { return }
                self.pairingState = PairingManager.shared.snapshot()
                self.recomputeGroupConnectionState()
                if let incoming = self.pairingState.incoming {
                    let inviteToken = "\(incoming.requestId):\(incoming.code ?? "")"
                    if inviteToken != self.lastDynamicIslandInviteId {
                        self.lastDynamicIslandInviteId = inviteToken
                        let codeSuffix = incoming.code.map { " • Code \($0)" } ?? ""
                        IosDynamicIslandManager.shared.publishEvent(
                            title: "Pairing Invite",
                            subtitle: "\(incoming.name)\(codeSuffix)",
                            category: "pairing",
                            badgeText: "PAIR",
                            sourceName: incoming.name,
                            durationSeconds: 7.0
                        )
                    }
                } else {
                    self.lastDynamicIslandInviteId = nil
                }
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: IosMirroredNotificationStore.changedNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshNotificationState()
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: UIApplication.userDidTakeScreenshotNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.handleLocalScreenshotTaken()
            }
            .store(in: &cancellables)

        IosMirroredNotificationStore.shared.onCallActionRequested = { [weak self] sourceId, notificationId, action in
            Task { @MainActor [weak self] in
                self?.performCallAction(sourceId: sourceId, notificationId: notificationId, action: action)
            }
        }

        IosMirroredNotificationStore.shared.onNotificationDismissedLocally = { [weak self] sourceId, notificationId, revision in
            Task { @MainActor [weak self] in
                await self?.propagateDismissToGroup(sourceId: sourceId, notificationId: notificationId, revision: revision)
            }
        }

        syncEngine.onPortChanged = { [weak self] newPort in
            self?.discoveryManager.updateLocalPort(Int(newPort))
        }

        syncEngine.getActivePeers = { [weak self] in
            PairingManager.shared.trustedPeers(self?.peers ?? [])
        }

        syncEngine.onIncomingClipboard = { [weak self] payload in
            guard let self else { return }
            self.clipboardHistory = IosClipboardHistoryStore.shared.prepend(text: payload.text, senderName: payload.senderName)
            self.showToast("Clipboard from \(payload.senderName)")
            let singleLine = payload.text.replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            IosDynamicIslandManager.shared.publishEvent(
                title: "Clipboard • \(payload.senderName)",
                subtitle: singleLine.isEmpty ? "Clipboard synced" : String(singleLine.prefix(96)),
                category: "clipboard",
                badgeText: "CLIP",
                sourceName: payload.senderName,
                durationSeconds: 4.5
            )
        }

        syncEngine.onIncomingFileOutcome = { [weak self] outcome in
            guard let self else { return }
            self.receivedFiles = DocumentStorageService.shared.loadRecords()
            self.showToast(outcome.userMessage)
            let fileTitle = outcome.record?.fileName ?? "Incoming File"
            let badge = outcome.record?.kind == .pdf ? "PDF" : (outcome.record?.kind == .image ? "IMG" : "FILE")
            IosDynamicIslandManager.shared.publishEvent(
                title: fileTitle,
                subtitle: outcome.userMessage,
                category: "file",
                badgeText: badge,
                sourceName: "Transfer",
                durationSeconds: 4.5
            )
            if outcome.needsPhotosPermission {
                self.showPhotosPermissionAlert = true
            }
        }

        syncEngine.onIncomingScreenshot = { [weak self] pending in
            guard let self else { return }
            if TrustStore.shared.isTrusted(deviceName: pending.senderName) {
                self.saveScreenshot(pending)
            } else {
                self.pendingScreenshot = pending
                IosDynamicIslandManager.shared.publishEvent(
                    title: "Screenshot Request",
                    subtitle: "\(pending.senderName) wants to share \(pending.fileName)",
                    category: "file",
                    badgeText: "SHOT",
                    sourceName: pending.senderName,
                    durationSeconds: 6.0
                )
            }
        }

        syncEngine.onRingRequested = { [weak self] in
            self?.showToast("Ringing from remote device!")
            IosDynamicIslandManager.shared.publishEvent(
                title: "Find My iPhone",
                subtitle: "Ping alert from connected NearBind device",
                category: "ring",
                badgeText: "RING",
                sourceName: "NearBind",
                durationSeconds: 6.0
            )
        }

        recomputeGroupConnectionState()
        startServices()
    }

    func handleAppDidBecomeActive() {
        if backgroundTaskId != .invalid {
            UIApplication.shared.endBackgroundTask(backgroundTaskId)
            backgroundTaskId = .invalid
        }
        startServices()
        recomputeGroupConnectionState()
    }

    func handleAppDidEnterBackground() {
        guard backgroundTaskId == .invalid else { return }
        backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "ClipShareSync") { [weak self] in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.stopServices()
                if self.backgroundTaskId != .invalid {
                    UIApplication.shared.endBackgroundTask(self.backgroundTaskId)
                    self.backgroundTaskId = .invalid
                }
            }
        }
    }

    func startServices() {
        guard !servicesRunning else { return }
        servicesRunning = true
        syncEngine.startServer(deviceId: discoveryManager.deviceId, deviceName: discoveryManager.deviceName)
        discoveryManager.start()
        startMediaPolling()
        startGroupPolling()
        recomputeGroupConnectionState()
    }

    func stopServices() {
        guard servicesRunning else { return }
        servicesRunning = false
        mediaPollTask?.cancel()
        mediaPollTask = nil
        groupPollTask?.cancel()
        groupPollTask = nil
        phoneShareService.stopSharing(notifyRemote: true)
        discoveryManager.stop()
        syncEngine.stop()
    }

    func deduplicatedPeers() -> [DevicePeer] {
        var seen = Set<String>()
        return peers.filter { seen.insert($0.id).inserted }
    }

    func availableDesktopTargets() -> [RemoteSessionTarget] {
        var results: [RemoteSessionTarget] = []
        var seen = Set<String>()
        for peer in PairingManager.shared.trustedPeers(deduplicatedPeers()) where isDesktopOS(peer.os) {
            if seen.insert(peer.id).inserted {
                results.append(RemoteSessionTarget(
                    id: peer.id,
                    transportPeer: peer,
                    targetId: nil,
                    displayName: peer.name,
                    os: peer.os
                ))
            }
        }
        if pairingState.role == "member",
           let adminId = pairingState.adminId,
           let adminPeer = deduplicatedPeers().first(where: { $0.id == adminId }) ?? storedAdminPeer() {
            for member in groupMembers where member.online && member.id != discoveryManager.deviceId && isDesktopOS(member.os) {
                if seen.insert(member.id).inserted {
                    results.append(RemoteSessionTarget(
                        id: member.id,
                        transportPeer: adminPeer,
                        targetId: member.id,
                        displayName: member.name,
                        os: member.os
                    ))
                }
            }
        }
        return results
    }

    func resolvedAdminPeer() -> DevicePeer? {
        guard let adminId = pairingState.adminId else { return nil }
        return deduplicatedPeers().first(where: { $0.id == adminId }) ?? storedAdminPeer()
    }

    private func storedAdminPeer() -> DevicePeer? {
        guard let adminId = pairingState.adminId,
              let stored = PairingManager.shared.peer(for: adminId),
              !stored.host.isEmpty else { return nil }
        return DevicePeer(id: stored.id, name: stored.name, os: "", host: stored.host, port: stored.port)
    }

    private func isDesktopOS(_ os: String) -> Bool {
        let lower = os.lowercased()
        return lower.contains("win") || lower.contains("mac") || lower.contains("darwin") || lower.contains("linux")
    }

    func reloadReceivedFiles() {
        receivedFiles = DocumentStorageService.shared.loadRecords()
    }

    func readClipboard() -> String {
        UIPasteboard.general.string ?? ""
    }

    func sendText(_ text: String, to peer: DevicePeer) {
        guard PairingManager.shared.isTrusted(peer.id) else { showToast("Trust this device first"); return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        clipboardHistory = IosClipboardHistoryStore.shared.prepend(text: text, senderName: "This iPhone")
        Task {
            let ok = await syncEngine.sendTextToPeer(
                text: text,
                peer: peer,
                deviceId: discoveryManager.deviceId,
                deviceName: discoveryManager.deviceName
            )
            showToast(ok ? "Sent to \(peer.name)!" : "Failed sending to \(peer.name)")
            if ok {
                let preview = trimmed.replacingOccurrences(of: "\n", with: " ")
                IosDynamicIslandManager.shared.publishEvent(
                    title: "Sent to \(peer.name)",
                    subtitle: String(preview.prefix(96)),
                    category: "clipboard",
                    badgeText: "SENT",
                    sourceName: peer.name,
                    durationSeconds: 3.5
                )
            }
        }
    }

    func sendText(_ text: String, toGroupMember member: GroupDeviceInfo) {
        guard let adminId = pairingState.adminId,
              let adminPeer = deduplicatedPeers().first(where: { $0.id == adminId }) ?? storedAdminPeer() else {
            showToast("Admin device is offline")
            return
        }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        clipboardHistory = IosClipboardHistoryStore.shared.prepend(text: text, senderName: "This iPhone")
        Task {
            let ok = await syncEngine.sendTextToPeer(
                text: text,
                peer: adminPeer,
                deviceId: discoveryManager.deviceId,
                deviceName: discoveryManager.deviceName,
                targetId: member.id
            )
            showToast(ok ? "Sent to \(member.name)!" : "Failed sending to \(member.name)")
            if ok {
                let preview = trimmed.replacingOccurrences(of: "\n", with: " ")
                IosDynamicIslandManager.shared.publishEvent(
                    title: "Sent to \(member.name)",
                    subtitle: String(preview.prefix(96)),
                    category: "clipboard",
                    badgeText: "SENT",
                    sourceName: member.name,
                    durationSeconds: 3.5
                )
            }
        }
    }

    func broadcastText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let uniquePeers = PairingManager.shared.trustedPeers(deduplicatedPeers())
            .filter { $0.id != discoveryManager.deviceId }
        guard !uniquePeers.isEmpty else {
            showToast("No paired devices connected on Wi-Fi")
            return
        }
        clipboardHistory = IosClipboardHistoryStore.shared.prepend(text: text, senderName: "This iPhone")
        for peer in uniquePeers {
            Task {
                _ = await syncEngine.sendTextToPeer(
                    text: text,
                    peer: peer,
                    deviceId: discoveryManager.deviceId,
                    deviceName: discoveryManager.deviceName
                )
            }
        }
        showToast("Sent clipboard to \(uniquePeers.count) device(s)")
        let preview = trimmed.replacingOccurrences(of: "\n", with: " ")
        IosDynamicIslandManager.shared.publishEvent(
            title: "Shared to \(uniquePeers.count) Device\(uniquePeers.count == 1 ? "" : "s")",
            subtitle: String(preview.prefix(96)),
            category: "clipboard",
            badgeText: "SENT",
            sourceName: "This iPhone",
            durationSeconds: 3.8
        )
    }

    func sendPickedPhotos(_ results: [PHPickerResult], to peer: DevicePeer, targetId: String? = nil, targetDisplayName: String? = nil) {
        guard PairingManager.shared.isTrusted(peer.id) else { showToast("Trust this device first"); return }
        guard !results.isEmpty else { return }
        showToast("Preparing \(results.count) item\(results.count == 1 ? "" : "s")...")

        Task {
            let (staged, stagingErrors) = await UploadStagingService.shared.stagePhotos(from: results)
            await transferStagedFiles(staged, stagingErrors: stagingErrors, to: peer, targetId: targetId, displayName: targetDisplayName)
        }
    }

    func sendFiles(_ urls: [URL], to peer: DevicePeer, targetId: String? = nil, targetDisplayName: String? = nil) {
        guard PairingManager.shared.isTrusted(peer.id) else { showToast("Trust this device first"); return }
        guard !urls.isEmpty else { return }
        showToast("Preparing \(urls.count) file\(urls.count == 1 ? "" : "s")...")

        Task {
            let (staged, stagingErrors) = await UploadStagingService.shared.stageDocumentURLs(urls)
            await transferStagedFiles(staged, stagingErrors: stagingErrors, to: peer, targetId: targetId, displayName: targetDisplayName)
        }
    }

    private func transferStagedFiles(
        _ staged: [StagedUploadFile],
        stagingErrors: [String],
        to peer: DevicePeer,
        targetId: String? = nil,
        displayName: String? = nil
    ) async {
        var successNames: [String] = []
        var failureMessages: [String] = stagingErrors
        let label = displayName ?? peer.name

        for item in staged {
            defer { UploadStagingService.shared.cleanup(item) }
            showToast("Sending \(item.fileName) to \(label)...")
            let (ok, info) = await syncEngine.sendStagedFileToPeer(staged: item, peer: peer, targetId: targetId)
            if ok {
                successNames.append(info)
            } else {
                failureMessages.append("Failed sending \(info)")
            }
        }

        if successNames.isEmpty {
            showToast(failureMessages.first ?? "Transfer failed.")
        } else if failureMessages.isEmpty {
            if successNames.count == 1 {
                showToast("Sent \(successNames[0]) to \(label)!")
            } else {
                showToast("Sent \(successNames.count) files to \(label)!")
            }
            IosDynamicIslandManager.shared.publishEvent(
                title: successNames.count == 1 ? successNames[0] : "\(successNames.count) Files Sent",
                subtitle: "Sent to \(label)",
                category: "file",
                badgeText: "SENT",
                sourceName: label,
                durationSeconds: 4.0
            )
        } else {
            showToast("Sent \(successNames.count) file(s), \(failureMessages.count) failed.")
        }
    }

    func addManualPeer(ip: String) {
        discoveryManager.addManualPeer(ip: ip)
        showToast("Probing \(ip)...")
    }

    func becomeAdmin() {
        do { try PairingManager.shared.becomeAdmin() } catch { showToast(error.localizedDescription) }
    }
    func relinquishAdmin() {
        Task {
            do {
                try await PairingManager.shared.relinquishAdmin()
            } catch {
                showToast(error.localizedDescription)
            }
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
    func revokePair(_ id: String) { Task { await PairingManager.shared.revoke(id) } }

    func openTouchpad() {
        if let target = preferredDesktopTarget() {
            activeTouchpadTarget = target
        } else {
            showToast("No paired desktop connected")
        }
    }

    func openTouchpad(for member: GroupDeviceInfo) {
        guard let adminId = pairingState.adminId,
              let adminPeer = deduplicatedPeers().first(where: { $0.id == adminId }) ?? storedAdminPeer() else {
            showToast("Admin device is offline")
            return
        }
        activeTouchpadTarget = RemoteSessionTarget(
            id: member.id,
            transportPeer: adminPeer,
            targetId: member.id,
            displayName: member.name,
            os: member.os
        )
    }

    func openScreenMirror() {
        if let target = preferredDesktopTarget() {
            activeMirrorTarget = target
        } else {
            showToast("No paired desktop connected")
        }
    }

    func openScreenMirror(for member: GroupDeviceInfo) {
        guard let adminId = pairingState.adminId,
              let adminPeer = deduplicatedPeers().first(where: { $0.id == adminId }) ?? storedAdminPeer() else {
            showToast("Admin device is offline")
            return
        }
        activeMirrorTarget = RemoteSessionTarget(
            id: member.id,
            transportPeer: adminPeer,
            targetId: member.id,
            displayName: member.name,
            os: member.os
        )
    }

    func togglePhoneScreenShare() {
        if phoneShareService.isSharing {
            phoneShareService.stopSharing(notifyRemote: true)
            showToast("Stopped screen sharing")
            IosDynamicIslandManager.shared.publishEvent(
                title: "Screen Share Ended",
                subtitle: "Phone screen broadcast stopped",
                category: "status",
                badgeText: "SHARE",
                sourceName: "This iPhone",
                durationSeconds: 3.0
            )
            return
        }
        guard let target = preferredDesktopTarget() else {
            showToast("Connect a paired PC or Mac to share screen")
            return
        }
        phoneShareService.startSharing(
            to: target.transportPeer,
            targetId: target.targetId,
            targetDisplayName: target.displayName,
            syncEngine: syncEngine
        )
        showToast("Sharing screen to \(target.displayName)")
        IosDynamicIslandManager.shared.publishEvent(
            title: "Screen Sharing Live",
            subtitle: "Streaming screen to \(target.displayName)",
            category: "file",
            badgeText: "LIVE",
            sourceName: target.displayName,
            durationSeconds: 4.5
        )
    }

    func pingPeer(_ peer: DevicePeer) {
        Task {
            let ok = await syncEngine.pingPeer(peer)
            showToast(ok ? "Pinged \(peer.name)" : "Unable to ping \(peer.name)")
        }
    }

    func controlMedia(_ action: String, value: Double? = nil, position: Double? = nil, sessionId: String? = nil) {
        guard let target = preferredDesktopTarget() else { return }
        Task {
            if let updated = await syncEngine.controlMedia(
                peer: target.transportPeer,
                action: action,
                value: value,
                position: position,
                sessionId: sessionId,
                targetId: target.targetId
            ) {
                mediaState = updated
            }
        }
    }

    func copyHistoryItem(_ item: ClipboardHistoryItem) {
        UIPasteboard.general.string = item.text
        showToast("Copied clip to iPhone clipboard")
    }

    func clearClipboardHistory() {
        IosClipboardHistoryStore.shared.clearAll()
        clipboardHistory = []
    }

    func clearReceivedFiles() {
        DocumentStorageService.shared.clearAllRecords()
        receivedFiles = []
        showToast("Cleared received files")
    }

    func markMirroredNotificationRead(_ item: MirroredNotificationItem, read: Bool) {
        IosMirroredNotificationStore.shared.markRead(key: item.key, read: read)
    }

    func dismissMirroredNotification(_ item: MirroredNotificationItem) {
        IosMirroredNotificationStore.shared.remove(sourceId: item.sourceId, notificationId: item.notificationId)
        Task {
            await propagateDismissToGroup(sourceId: item.sourceId, notificationId: item.notificationId, revision: item.revision)
        }
    }

    func clearMirroredNotifications() {
        IosMirroredNotificationStore.shared.clearAll()
    }

    func performCallAction(sourceId: String, notificationId: String, action: String) {
        let candidatePeers = PairingManager.shared.trustedPeers(deduplicatedPeers())
        guard let relayPeer = candidatePeers.first(where: { $0.id == sourceId })
            ?? (pairingState.adminId.flatMap { aid in candidatePeers.first(where: { $0.id == aid }) })
            ?? candidatePeers.first else {
            showToast("No paired peer online to send call action")
            return
        }
        Task {
            let ok = await syncEngine.sendCallAction(
                sourceId: sourceId,
                notificationId: notificationId,
                action: action,
                via: relayPeer
            )
            if !ok {
                showToast("Unable to send call action")
            }
        }
    }

    func acceptPendingScreenshot(alwaysTrust: Bool) {
        guard let pending = pendingScreenshot else { return }
        if alwaysTrust {
            TrustStore.shared.setTrusted(deviceName: pending.senderName, trusted: true)
        }
        saveScreenshot(pending)
        pendingScreenshot = nil
    }

    func declinePendingScreenshot() {
        if let pending = pendingScreenshot {
            try? FileManager.default.removeItem(at: pending.tempURL)
        }
        pendingScreenshot = nil
    }

    func retrySaveToPhotos(_ record: ReceivedFileRecord) {
        Task {
            let outcome = await IncomingFileHandler.shared.retrySaveToPhotos(record: record)
            receivedFiles = DocumentStorageService.shared.loadRecords()
            showToast(outcome.userMessage)
            IosDynamicIslandManager.shared.publishEvent(
                title: record.fileName,
                subtitle: outcome.userMessage,
                category: "file",
                badgeText: "IMG",
                sourceName: "Photos",
                durationSeconds: 4.0
            )
            if outcome.needsPhotosPermission {
                showPhotosPermissionAlert = true
            }
        }
    }

    func markExportedToFiles(_ record: ReceivedFileRecord) {
        var updated = record
        updated.exportedToFiles = true
        updated.statusMessage = "Exported to Files."
        DocumentStorageService.shared.updateRecord(updated)
        receivedFiles = DocumentStorageService.shared.loadRecords()
        showToast("PDF exported to Files: \(record.fileName)")
    }

    func deleteReceivedFile(_ record: ReceivedFileRecord) {
        DocumentStorageService.shared.deleteRecord(record)
        receivedFiles = DocumentStorageService.shared.loadRecords()
    }

    private func saveScreenshot(_ pending: PendingScreenshot) {
        Task {
            defer { try? FileManager.default.removeItem(at: pending.tempURL) }
            guard let data = try? Data(contentsOf: pending.tempURL) else {
                showToast("Unable to read incoming screenshot.")
                return
            }
            let outcome = await IncomingFileHandler.shared.handleIncomingFile(
                data: data,
                originalFileName: pending.fileName,
                contentType: "image/png"
            )
            receivedFiles = DocumentStorageService.shared.loadRecords()
            showToast(outcome.userMessage)
            IosDynamicIslandManager.shared.publishEvent(
                title: pending.fileName,
                subtitle: outcome.userMessage,
                category: "file",
                badgeText: "SHOT",
                sourceName: pending.senderName,
                durationSeconds: 4.5
            )
            if outcome.needsPhotosPermission {
                showPhotosPermissionAlert = true
            }
        }
    }

    func preferredDesktopTarget() -> RemoteSessionTarget? {
        let targets = availableDesktopTargets()
        if let selectedId = selectedDesktopTargetId,
           let matched = targets.first(where: { $0.id == selectedId }) {
            return matched
        }
        return targets.first
    }

    private func preferredDesktopPeer() -> DevicePeer? {
        preferredDesktopTarget()?.transportPeer
    }

    private func refreshNotificationState(announceToIsland: Bool = true) {
        let snap = IosMirroredNotificationStore.shared.snapshot()
        mirroredNotifications = snap.items
        activeCallBanner = snap.activeCall

        guard announceToIsland else {
            lastDynamicIslandNotificationToken = snap.items.first.map { "\($0.key):\($0.revision)" }
            lastDynamicIslandCallToken = snap.activeCall.map { "\($0.key):\($0.phase):\($0.ended)" }
            return
        }

        if let call = snap.activeCall, !call.ended {
            let callToken = "\(call.key):\(call.phase):\(call.ended)"
            if callToken != lastDynamicIslandCallToken {
                lastDynamicIslandCallToken = callToken
                let cleanApp = call.appName.isEmpty ? "Call" : call.appName
                let phaseLabel = call.phase.isEmpty ? "Active" : call.phase.capitalized
                let caller = call.title.isEmpty ? call.subtitle : call.title
                IosDynamicIslandManager.shared.publishEvent(
                    title: "\(cleanApp) • \(phaseLabel)",
                    subtitle: "\(caller.isEmpty ? "Call" : caller) on \(call.sourceName)",
                    category: "call",
                    badgeText: "CALL",
                    sourceName: call.sourceName,
                    stickyCall: true
                )
            }
        } else {
            if lastDynamicIslandCallToken != nil {
                lastDynamicIslandCallToken = nil
                IosDynamicIslandManager.shared.clearLiveCallAndRestore()
            }
            if let latest = snap.items.first {
                let token = "\(latest.key):\(latest.revision)"
                if token != lastDynamicIslandNotificationToken {
                    lastDynamicIslandNotificationToken = token
                    if !latest.callNotification {
                        let header = [latest.appName, latest.title]
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                            .joined(separator: " • ")
                        let body = latest.message.isEmpty ? "From \(latest.sourceName)" : "\(latest.message) • \(latest.sourceName)"
                        IosDynamicIslandManager.shared.publishEvent(
                            title: header.isEmpty ? "Notification • \(latest.sourceName)" : header,
                            subtitle: body,
                            category: "notification",
                            badgeText: "NOTIF",
                            sourceName: latest.sourceName,
                            durationSeconds: 5.5
                        )
                    }
                }
            }
        }
    }

    private func recomputeGroupConnectionState() {
        let activeCount = deduplicatedPeers().count
        let trustedOnline = PairingManager.shared.trustedPeers(deduplicatedPeers()).count
        let adminOnline = pairingState.adminId.map { adminId in
            deduplicatedPeers().contains { $0.id == adminId }
        } ?? false
        let memberOnlineCount = pairingState.role == "member" && adminOnline
            ? groupMembers.filter { $0.online && $0.id != discoveryManager.deviceId }.count
            : 0

        let effectiveOnlineCount: Int
        if pairingState.role == "unpaired" {
            if activeCount > 0 {
                groupConnectionState = .connected
            } else if discoveryManager.isScanning {
                groupConnectionState = .connecting
            } else {
                groupConnectionState = .disconnected
            }
            groupMembers = []
            effectiveOnlineCount = activeCount
        } else {
            if trustedOnline > 0 {
                groupConnectionState = .connected
            } else if discoveryManager.isScanning {
                groupConnectionState = .connecting
            } else {
                groupConnectionState = .disconnected
            }
            effectiveOnlineCount = max(trustedOnline, memberOnlineCount)
        }

        let islandSubtitle: String
        if effectiveOnlineCount > 0 {
            islandSubtitle = "\(effectiveOnlineCount) device\(effectiveOnlineCount == 1 ? "" : "s") online on LAN"
        } else if groupConnectionState == .connecting {
            islandSubtitle = "Scanning local Wi-Fi..."
        } else {
            islandSubtitle = "Ready on local Wi-Fi"
        }

        IosDynamicIslandManager.shared.syncStatus(
            onlineCount: effectiveOnlineCount,
            isConnected: groupConnectionState == .connected,
            statusText: islandSubtitle,
            deviceName: discoveryManager.deviceName
        )
    }

    func handleDeepLink(_ url: URL) {
        guard url.scheme?.lowercased() == "clipshare" else { return }
        switch (url.host ?? "").lowercased() {
        case "sync-clipboard":
            let text = readClipboard()
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                showToast("iPhone clipboard is empty")
                IosDynamicIslandManager.shared.publishEvent(
                    title: "Clipboard Empty",
                    subtitle: "Copy text on iPhone first, then tap Sync",
                    category: "clipboard",
                    badgeText: "CLIP",
                    sourceName: "This iPhone",
                    durationSeconds: 3.5
                )
            } else {
                broadcastText(text)
            }
        default:
            recomputeGroupConnectionState()
        }
    }

    func refreshDynamicIsland() {
        guard dynamicIslandEnabled else {
            IosDynamicIslandManager.shared.endAll()
            showToast("Enable Live Dynamic Island first")
            return
        }
        IosDynamicIslandManager.shared.clearLiveCallAndRestore()
        recomputeGroupConnectionState()
        if let call = activeCallBanner, !call.ended {
            lastDynamicIslandCallToken = nil
            refreshNotificationState(announceToIsland: true)
        } else if !IosDynamicIslandManager.shared.supportedAndAuthorized {
            showToast("Enable Live Activities in iPhone Settings > NearBind")
        } else {
            showToast("Dynamic Island Live Activity refreshed")
        }
    }

    private func propagateDismissToGroup(sourceId: String, notificationId: String, revision: Int64) async {
        let candidatePeers = PairingManager.shared.trustedPeers(deduplicatedPeers())
        let targets: [DevicePeer]
        if pairingState.role == "member",
           let adminId = pairingState.adminId,
           let admin = candidatePeers.first(where: { $0.id == adminId }) ?? storedAdminPeer() {
            targets = [admin]
        } else {
            targets = candidatePeers
        }
        for peer in targets {
            await syncEngine.propagateNotificationDismiss(
                sourceId: sourceId,
                notificationId: notificationId,
                revision: revision,
                via: peer
            )
        }
    }

    private func startGroupPolling() {
        groupPollTask?.cancel()
        groupPollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                let snap = self.pairingState
                if snap.role == "member",
                   let adminId = snap.adminId,
                   let adminPeer = self.deduplicatedPeers().first(where: { $0.id == adminId }) {
                    let members = await self.syncEngine.fetchGroupDevices(adminPeer: adminPeer)
                    self.groupMembers = members.filter { $0.id != self.discoveryManager.deviceId }
                } else {
                    self.groupMembers = []
                }
                self.recomputeGroupConnectionState()
                try? await Task.sleep(nanoseconds: 5_000_000_000)
            }
        }
    }

    private func startMediaPolling() {
        mediaPollTask?.cancel()
        mediaPollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                if let target = self.preferredDesktopTarget(),
                   let updated = await self.syncEngine.fetchMediaState(peer: target.transportPeer, targetId: target.targetId) {
                    self.mediaState = updated
                } else {
                    self.mediaState = MediaState()
                }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
            }
        }
    }

    private func handleLocalScreenshotTaken() {
        guard autoSyncScreenshots else { return }
        let trustedTargets = PairingManager.shared.trustedPeers(deduplicatedPeers())
        guard !trustedTargets.isEmpty else { return }
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }

        let options = PHFetchOptions()
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        options.fetchLimit = 1
        let assets = PHAsset.fetchAssets(with: .image, options: options)
        guard let latest = assets.firstObject,
              (latest.mediaSubtypes.contains(.photoScreenshot) || (latest.creationDate.map { Date().timeIntervalSince($0) < 10 } ?? false)),
              latest.localIdentifier != lastAutoUploadedAssetId else {
            return
        }
        lastAutoUploadedAssetId = latest.localIdentifier

        let reqOpts = PHImageRequestOptions()
        reqOpts.isSynchronous = false
        reqOpts.deliveryMode = .highQualityFormat
        reqOpts.isNetworkAccessAllowed = false
        PHImageManager.default().requestImageDataAndOrientation(for: latest, options: reqOpts) { [weak self] data, _, _, _ in
            guard let self, let data else { return }
            let fileName = "Screenshot_\(Int(Date().timeIntervalSince1970)).png"
            Task { @MainActor in
                var sentCount = 0
                for peer in trustedTargets {
                    if await self.syncEngine.sendScreenshot(imageData: data, fileName: fileName, contentHash: "", peer: peer) {
                        sentCount += 1
                    }
                }
                if sentCount > 0 {
                    self.showToast("Auto-synced screenshot to \(sentCount) device(s)")
                    IosDynamicIslandManager.shared.publishEvent(
                        title: "Screenshot Synced",
                        subtitle: "Auto-synced to \(sentCount) device(s)",
                        category: "file",
                        badgeText: "SHOT",
                        sourceName: "This iPhone",
                        durationSeconds: 4.0
                    )
                }
            }
        }
    }

    func showToast(_ message: String) {
        toastDismissTask?.cancel()
        withAnimation(.easeInOut(duration: 0.2)) {
            toastMessage = message
        }
        toastDismissTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                self?.toastMessage = nil
            }
        }
    }
}
