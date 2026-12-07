import Combine
import Foundation
import PhotosUI
import SwiftUI
import UIKit

@MainActor
final class ClipShareViewModel: ObservableObject {
    @Published var peers: [DevicePeer] = []
    @Published var pairingState = PairingManager.shared.snapshot()
    @Published var mediaState = MediaState()
    @Published var receivedFiles: [ReceivedFileRecord] = []
    @Published var toastMessage: String?
    @Published var pendingScreenshot: PendingScreenshot?
    @Published var showPhotosPermissionAlert = false
    @Published var activeTouchpadPeer: DevicePeer?
    @Published var activeMirrorPeer: DevicePeer?

    let discoveryManager = NetworkDiscoveryManager(localPort: 52520)
    let syncEngine = ClipboardSyncEngine(port: 52520)

    private var cancellables = Set<AnyCancellable>()
    private var mediaPollTask: Task<Void, Never>?
    private var toastDismissTask: Task<Void, Never>?
    private var servicesRunning = false

    init() {
        receivedFiles = DocumentStorageService.shared.loadRecords()

        discoveryManager.$peers
            .receive(on: DispatchQueue.main)
            .sink { [weak self] updated in
                self?.peers = updated
            }
            .store(in: &cancellables)

        NotificationCenter.default.publisher(for: PairingManager.changed)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.pairingState = PairingManager.shared.snapshot() }
            .store(in: &cancellables)

        syncEngine.getActivePeers = { [weak self] in
            PairingManager.shared.trustedPeers(self?.peers ?? [])
        }

        syncEngine.onIncomingClipboard = { [weak self] payload in
            self?.showToast("📋 Clipboard from \(payload.senderName)")
        }

        syncEngine.onIncomingFileOutcome = { [weak self] outcome in
            guard let self else { return }
            self.receivedFiles = DocumentStorageService.shared.loadRecords()
            self.showToast(outcome.userMessage)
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
            }
        }

        syncEngine.onRingRequested = { [weak self] in
            self?.showToast("🔔 Ringing from remote device!")
        }

        startServices()
    }

    func startServices() {
        guard !servicesRunning else { return }
        servicesRunning = true
        syncEngine.startServer(deviceId: discoveryManager.deviceId, deviceName: discoveryManager.deviceName)
        discoveryManager.start()
        startMediaPolling()
    }

    func stopServices() {
        guard servicesRunning else { return }
        servicesRunning = false
        mediaPollTask?.cancel()
        mediaPollTask = nil
        discoveryManager.stop()
        syncEngine.stop()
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
        Task {
            let ok = await syncEngine.sendTextToPeer(
                text: text,
                peer: peer,
                deviceId: discoveryManager.deviceId,
                deviceName: discoveryManager.deviceName
            )
            showToast(ok ? "Sent to \(peer.name)!" : "Failed sending to \(peer.name)")
        }
    }

    func broadcastText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var seen = Set<String>()
        let uniquePeers = PairingManager.shared.trustedPeers(peers).filter { $0.id != discoveryManager.deviceId && seen.insert($0.id).inserted }
        guard !uniquePeers.isEmpty else {
            showToast("No devices connected on Wi-Fi")
            return
        }
        for peer in uniquePeers {
            sendText(text, to: peer)
        }
    }

    func sendPickedPhotos(_ results: [PHPickerResult], to peer: DevicePeer) {
        guard PairingManager.shared.isTrusted(peer.id) else { showToast("Trust this device first"); return }
        guard !results.isEmpty else { return }
        showToast("Preparing \(results.count) image\(results.count == 1 ? "" : "s")...")

        Task {
            let (staged, stagingErrors) = await UploadStagingService.shared.stagePhotos(from: results)
            await transferStagedFiles(staged, stagingErrors: stagingErrors, to: peer)
        }
    }

    func sendFiles(_ urls: [URL], to peer: DevicePeer) {
        guard PairingManager.shared.isTrusted(peer.id) else { showToast("Trust this device first"); return }
        guard !urls.isEmpty else { return }
        showToast("Preparing \(urls.count) file\(urls.count == 1 ? "" : "s")...")

        Task {
            let (staged, stagingErrors) = await UploadStagingService.shared.stageDocumentURLs(urls)
            await transferStagedFiles(staged, stagingErrors: stagingErrors, to: peer)
        }
    }

    private func transferStagedFiles(_ staged: [StagedUploadFile], stagingErrors: [String], to peer: DevicePeer) async {
        var successNames: [String] = []
        var failureMessages: [String] = stagingErrors

        for item in staged {
            defer { UploadStagingService.shared.cleanup(item) }
            showToast("Sending \(item.fileName) to \(peer.name)...")
            let (ok, info) = await syncEngine.sendStagedFileToPeer(staged: item, peer: peer)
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
                showToast("Sent \(successNames[0]) to \(peer.name)!")
            } else {
                showToast("Sent \(successNames.count) files to \(peer.name)!")
            }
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
        do { try PairingManager.shared.relinquishAdmin() } catch { showToast(error.localizedDescription) }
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
        if let target = preferredDesktopPeer() {
            activeTouchpadPeer = target
        } else {
            showToast("No device connected")
        }
    }

    func openScreenMirror() {
        if let target = preferredDesktopPeer() {
            activeMirrorPeer = target
        } else {
            showToast("No device connected")
        }
    }

    func controlMedia(_ action: String) {
        guard let target = preferredDesktopPeer() else { return }
        Task {
            if let updated = await syncEngine.controlMedia(peer: target, action: action) {
                mediaState = updated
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
            if outcome.needsPhotosPermission {
                showPhotosPermissionAlert = true
            }
        }
    }

    private func preferredDesktopPeer() -> DevicePeer? {
        let trusted = PairingManager.shared.trustedPeers(peers)
        return trusted.first(where: { $0.os.localizedCaseInsensitiveContains("win") }) ?? trusted.first
    }

    private func startMediaPolling() {
        mediaPollTask?.cancel()
        mediaPollTask = Task { [weak self] in
            while let self, !Task.isCancelled {
                if let peer = self.preferredDesktopPeer(),
                   let updated = await self.syncEngine.fetchMediaState(peer: peer) {
                    self.mediaState = updated
                }
                try? await Task.sleep(nanoseconds: 2_500_000_000)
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
