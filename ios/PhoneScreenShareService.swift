import CoreImage
import Foundation
import ReplayKit
import UIKit

/// Streams compressed JPEG frames of the iOS ClipShare screen to a paired desktop (or group sibling via Admin),
/// matching Windows/Android's `/api/phone-mirror/frame` & `/api/phone-mirror/stop` protocol.
/// Uses ReplayKit in-app screen capture on hardware devices with automatic UIWindow snapshot fallback on Simulators.
@MainActor
final class PhoneScreenShareService: ObservableObject {
    static let shared = PhoneScreenShareService()

    @Published private(set) var isSharing: Bool = false
    @Published private(set) var currentFPS: Int = 0
    @Published private(set) var targetName: String = ""
    @Published private(set) var statusMessage: String = ""
    @Published private(set) var usingSnapshotFallback: Bool = false

    private let ciContext = CIContext(options: [.useSoftwareRenderer: false])
    private let frameSendQueue = DispatchQueue(label: "com.clipshare.ios.phoneshare", qos: .userInitiated)
    private var lastFrameSentAt: TimeInterval = 0
    private let minFrameInterval: TimeInterval = 1.0 / 7.0
    private var inFlightFrame = false
    private var fallbackTimer: Timer?
    private var sentTimestamps: [TimeInterval] = []

    private var activePeer: DevicePeer?
    private var activeTargetId: String?
    private weak var syncEngine: ClipboardSyncEngine?

    private init() {}

    func startSharing(to peer: DevicePeer, targetId: String? = nil, targetDisplayName: String? = nil, syncEngine: ClipboardSyncEngine) {
        stopSharing(notifyRemote: true)

        self.activePeer = peer
        self.activeTargetId = targetId
        self.syncEngine = syncEngine
        self.targetName = targetDisplayName ?? peer.name
        self.sentTimestamps.removeAll()
        self.currentFPS = 0
        self.isSharing = true

        let recorder = RPScreenRecorder.shared()
        if recorder.isAvailable {
            usingSnapshotFallback = false
            statusMessage = "Starting ReplayKit capture..."
            recorder.startCapture { [weak self] sampleBuffer, sampleType, error in
                guard let self else { return }
                if let error {
                    Task { @MainActor [weak self] in
                        self?.handleCaptureFailure(error.localizedDescription)
                    }
                    return
                }
                guard sampleType == .video, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else {
                    return
                }
                self.processPixelBuffer(pixelBuffer)
            } completionHandler: { [weak self] error in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    if let error {
                        self.startWindowSnapshotFallback(reason: "ReplayKit unavailable (\(error.localizedDescription)) — sharing app view")
                    } else {
                        self.statusMessage = "Sharing live screen to \(self.targetName)"
                    }
                }
            }
        } else {
            startWindowSnapshotFallback(reason: "Sharing app screen to \(self.targetName)")
        }
    }

    func stopSharing(notifyRemote: Bool = true) {
        let wasSharing = isSharing
        let peerToStop = activePeer
        let targetToStop = activeTargetId
        let engine = syncEngine

        fallbackTimer?.invalidate()
        fallbackTimer = nil

        if RPScreenRecorder.shared().isRecording {
            RPScreenRecorder.shared().stopCapture { _ in }
        }

        isSharing = false
        usingSnapshotFallback = false
        currentFPS = 0
        statusMessage = ""
        activePeer = nil
        activeTargetId = nil
        sentTimestamps.removeAll()

        if notifyRemote, wasSharing, let peerToStop, let engine {
            Task {
                await engine.stopPhoneMirror(peer: peerToStop, targetId: targetToStop)
            }
        }
    }

    private func handleCaptureFailure(_ message: String) {
        if isSharing {
            startWindowSnapshotFallback(reason: "Switched to app view stream (\(message))")
        }
    }

    private func startWindowSnapshotFallback(reason: String) {
        usingSnapshotFallback = true
        statusMessage = reason
        fallbackTimer?.invalidate()
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: 0.16, repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.captureKeyWindowFrame()
            }
        }
    }

    private func captureKeyWindowFrame() {
        guard isSharing else { return }
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows)
            .first(where: { $0.isKeyWindow }) else { return }

        let bounds = window.bounds
        guard bounds.width > 10, bounds.height > 10 else { return }
        let maxDim: CGFloat = 720
        let scale = min(1.0, maxDim / max(bounds.width, bounds.height))
        let format = UIGraphicsImageRendererFormat()
        format.scale = scale * UIScreen.main.scale
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        let image = renderer.image { _ in
            window.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
        let scaledImage = resizeImage(image, maxDimension: 720)
        guard let jpeg = scaledImage.jpegData(compressionQuality: 0.55) else { return }
        enqueueFrameSend(jpeg)
    }

    private nonisolated func processPixelBuffer(_ pixelBuffer: CVPixelBuffer) {
        let now = Date().timeIntervalSince1970
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        let extent = ciImage.extent
        guard extent.width > 10, extent.height > 10 else { return }

        let maxDim: CGFloat = 720
        let ratio = min(1.0, maxDim / max(extent.width, extent.height))
        let scaled = ratio < 0.99
            ? ciImage.transformed(by: CGAffineTransform(scaleX: ratio, y: ratio))
            : ciImage

        guard let cgImage = ciContext.createCGImage(scaled, from: scaled.extent) else { return }
        let uiImage = UIImage(cgImage: cgImage)
        guard let jpeg = uiImage.jpegData(compressionQuality: 0.55) else { return }

        Task { @MainActor [weak self] in
            guard let self, self.isSharing else { return }
            guard now - self.lastFrameSentAt >= self.minFrameInterval else { return }
            self.enqueueFrameSend(jpeg)
        }
    }

    private func enqueueFrameSend(_ jpeg: Data) {
        guard isSharing, !inFlightFrame, let peer = activePeer, let engine = syncEngine else { return }
        let now = Date().timeIntervalSince1970
        guard now - lastFrameSentAt >= minFrameInterval else { return }
        lastFrameSentAt = now
        inFlightFrame = true

        let targetId = activeTargetId
        Task {
            let ok = await engine.sendPhoneMirrorFrame(jpegData: jpeg, peer: peer, targetId: targetId)
            await MainActor.run {
                self.inFlightFrame = false
                if ok {
                    let ts = Date().timeIntervalSince1970
                    self.sentTimestamps.append(ts)
                    self.sentTimestamps.removeAll { ts - $0 > 1.0 }
                    self.currentFPS = self.sentTimestamps.count
                }
            }
        }
    }

    private func resizeImage(_ image: UIImage, maxDimension: CGFloat) -> UIImage {
        let size = image.size
        let longest = max(size.width, size.height)
        guard longest > maxDimension, longest > 0 else { return image }
        let scale = maxDimension / longest
        let target = CGSize(width: floor(size.width * scale), height: floor(size.height * scale))
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1.0
        return UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
    }
}
