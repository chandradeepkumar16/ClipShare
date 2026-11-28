import AppKit
import Combine
import Foundation
import SwiftUI

@MainActor
final class ClipShareMacViewModel: ObservableObject {
    @Published var peers: [DevicePeer] = []
    @Published var clipboardHistory: [ClipboardHistoryItem] = []
    @Published var transferHistory: [FileTransferRecord] = []
    @Published var activeTransfers: [ActiveTransferProgress] = []
    @Published var recentPhotos: [RecentPhotoItem] = []
    @Published var pendingScreenshots: [PendingScreenshot] = []
    @Published var mediaState = MediaState()
    @Published var toastMessage: String?
    @Published var isNotchMode = false
    @Published var downloadFolderPath: String = ""
    @Published var activePort: UInt16 = 52520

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
    private var receivedScreenshotHashes = Set<String>()

    init() {
        clipboardHistory = HistoryPersistenceStore.shared.loadClipboardHistory()
        transferHistory = HistoryPersistenceStore.shared.loadTransfers()
        downloadFolderPath = MacFileStorageService.shared.resolveDownloadDirectory().path

        discoveryManager.$peers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updated in
                self?.peers = updated
            }
            .store(in: &cancellables)

        wireCallbacks()
        startAllServices()
    }

    private func wireCallbacks() {
        syncEngine.getActivePeers = { [weak self] in
            self?.peers ?? []
        }

        syncEngine.onPortChanged = { [weak self] boundPort in
            self?.activePort = boundPort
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
            MacNotificationService.shared.notify(
                title: "File Receive Failed",
                subtitle: name,
                body: reason
            )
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
                MacNotificationService.shared.notify(
                    title: "Incoming Screenshot",
                    subtitle: "From \(pending.senderName)",
                    body: "\(pending.originalName) — Open ClipShare to Accept or Dismiss."
                )
            }
        }

        syncEngine.onRingRequested = { [weak self] in
            self?.showToast("🔔 Ping / Ring from remote device!")
            MacNotificationService.shared.notify(
                title: "ClipShare Ping",
                body: "A nearby device pinged this Mac."
            )
        }
    }

    func startAllServices() {
        MacNotificationService.shared.configure()
        syncEngine.start(deviceId: discoveryManager.deviceId, deviceName: discoveryManager.deviceName)
        discoveryManager.start()
        refreshRecentPhotos()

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

    private func deduplicatedPeers() -> [DevicePeer] {
        var seen = Set<String>()
        return peers.filter { $0.id != discoveryManager.deviceId && seen.insert($0.id).inserted }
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
    }

    func sendText(_ text: String, to peer: DevicePeer) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, peer.id != discoveryManager.deviceId else { return }
        watchers.recordLocalOrigin(text)
        Task {
            let ok = await syncEngine.sendClipboardText(text, to: peer)
            if ok {
                addClipboardEntry(text: text, senderName: "Sent -> \(peer.name)")
                ActivityLogger.shared.log("Sent clipboard to \(peer.name)", level: .success)
                showToast("Sent to \(peer.name)!")
            } else {
                ActivityLogger.shared.log("Failed sending clipboard to \(peer.name)", level: .error)
                showToast("Failed sending to \(peer.name)")
            }
        }
    }

    func broadcastText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let targets = deduplicatedPeers()
        guard !targets.isEmpty else {
            showToast("No connected devices on Wi-Fi")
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
            showToast(count > 0 ? "Sent to \(count) device(s)!" : "Failed sending to devices")
        }
    }

    // MARK: - File Sending (NSOpenPanel + Drag/Drop + Folders)

    func pickAndSendFiles(to peer: DevicePeer, allowFolders: Bool = false) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = allowFolders
        panel.allowsMultipleSelection = true
        panel.prompt = "Send to \(peer.name)"
        panel.message = allowFolders
            ? "Select files or folders to send to \(peer.name)."
            : "Select images, PDFs, or documents to send to \(peer.name)."

        if panel.runModal() == .OK, !panel.urls.isEmpty {
            sendURLs(panel.urls, to: peer)
        }
    }

    func sendURLs(_ urls: [URL], to peer: DevicePeer) {
        guard !urls.isEmpty else { return }
        showToast("Preparing files for \(peer.name)...")

        Task {
            let (staged, errors) = await Task.detached(priority: .userInitiated) {
                MacFileStorageService.shared.stageURLsForUpload(urls)
            }.value

            for err in errors {
                ActivityLogger.shared.log("Staging error: \(err)", level: .error)
            }

            if staged.isEmpty {
                showToast(errors.first ?? "No valid files selected.")
                return
            }

            var sentCount = 0
            for item in staged {
                defer { MacFileStorageService.shared.cleanupStaged(item) }

                let progressId = UUID()
                let initialProgress = ActiveTransferProgress(
                    id: progressId,
                    fileName: item.fileName,
                    peerName: peer.name,
                    direction: .sent,
                    progress: 0,
                    bytesTransferred: 0,
                    totalBytes: item.byteCount
                )
                activeTransfers.append(initialProgress)

                let transferId = UUID().uuidString
                ActivityLogger.shared.log("Sending \"\(item.fileName)\" to \(peer.name) (\(peer.host):\(peer.port), transferId=\(transferId))...")

                let (ok, info) = await syncEngine.sendStagedFile(item, to: peer, transferId: transferId) { [weak self] sent, total in
                    Task { @MainActor [weak self] in
                        guard let self,
                              let idx = self.activeTransfers.firstIndex(where: { $0.id == progressId }) else { return }
                        self.activeTransfers[idx].bytesTransferred = sent
                        self.activeTransfers[idx].totalBytes = total
                        self.activeTransfers[idx].progress = total > 0 ? min(Double(sent) / Double(total), 1.0) : 0
                    }
                }

                activeTransfers.removeAll { $0.id == progressId }

                let record = FileTransferRecord(
                    id: UUID(),
                    fileName: item.fileName,
                    direction: .sent,
                    peerName: peer.name,
                    localPath: nil,
                    kind: item.kind,
                    mimeType: item.mimeType,
                    byteCount: item.byteCount,
                    timestamp: Date(),
                    status: ok ? .completed : .failed,
                    statusMessage: ok ? "Sent to \(peer.name)" : info
                )
                prependTransferRecord(record)

                if ok {
                    sentCount += 1
                    ActivityLogger.shared.log("Sent \"\(item.fileName)\" to \(peer.name)", level: .success)
                } else {
                    ActivityLogger.shared.log("Failed sending \"\(item.fileName)\" to \(peer.name): \(info)", level: .error)
                }
            }

            if sentCount == staged.count {
                showToast(sentCount == 1 ? "Sent \(staged[0].fileName) to \(peer.name)!" : "Sent \(sentCount) files to \(peer.name)!")
            } else if sentCount > 0 {
                showToast("Sent \(sentCount)/\(staged.count) files to \(peer.name)")
            } else {
                showToast("Failed sending to \(peer.name)")
            }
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
        guard !peers.isEmpty else { return }
        ActivityLogger.shared.log("Detected Mac screenshot \(fileName), broadcasting to \(peers.count) peer(s)...")
        Task {
            await syncEngine.broadcastScreenshotFile(url, fileName: fileName, contentHash: contentHash, to: peers)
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
        recentPhotos = MacFileStorageService.shared.scanRecentPhotos()
    }

    func pingPeer(_ peer: DevicePeer) {
        Task {
            let ok = await syncEngine.ringPeer(peer)
            showToast(ok ? "Ping sent to \(peer.name)" : "Failed pinging \(peer.name)")
        }
    }

    func controlMedia(_ action: String) {
        Task {
            mediaState = await MacMediaAndInputService.shared.controlMedia(action: action)
        }
    }

    private func pollMedia() {
        Task {
            mediaState = await MacMediaAndInputService.shared.getMediaState()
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
        panel.message = "Choose where ClipShare saves received files."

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
