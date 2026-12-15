import SwiftUI
import UIKit

struct ScreenMirrorView: View {
    let target: RemoteSessionTarget
    @Environment(\.dismiss) private var dismiss

    @State private var inputClient: RemoteInputClient?
    @State private var currentFrame: UIImage?
    @State private var streamTask: Task<Void, Never>?
    @State private var streamStatusText: String?

    @State private var cursorPos = CGPoint(x: 150, y: 100)
    @State private var lastTrackpadPos: CGPoint?
    @State private var isDragging = false
    @State private var isMirrorDragging = false

    @State private var shiftOn = false
    @State private var ctrlOn = false
    @State private var altOn = false
    @State private var capsOn = false

    private var keyboardRows: [[String]] {
        let superLabel = target.os.lowercased().contains("mac") || target.os.lowercased().contains("darwin") ? "Cmd" : "Win"
        return [
            ["Esc", "1", "2", "3", "4", "5", "6", "7", "8", "9", "0", "-", "=", "⌫"],
            ["Tab", "q", "w", "e", "r", "t", "y", "u", "i", "o", "p", "[", "]", "\\"],
            ["Caps", "a", "s", "d", "f", "g", "h", "j", "k", "l", ";", "'", "Enter"],
            ["⇧", "z", "x", "c", "v", "b", "n", "m", ",", ".", "/", "⇧"],
            ["Ctrl", "Alt", superLabel, "Space", "←", "↓", "↑", "→"]
        ]
    }

    var body: some View {
        ZStack {
            Color(red: 0x0F / 255, green: 0x17 / 255, blue: 0x2A / 255)
                .ignoresSafeArea()

            VStack(spacing: 8) {
                // Top Dynamic Island Notch Header
                HStack(spacing: 8) {
                    Circle()
                        .fill(Color(red: 0x22 / 255, green: 0xC5 / 255, blue: 0x5E / 255))
                        .frame(width: 8, height: 8)
                    Text("ClipShare Mirror • \(target.displayName)")
                        .font(.caption.bold())
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer()
                    Button("Close") { dismiss() }
                        .font(.caption.bold())
                        .foregroundStyle(Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(
                    Capsule()
                        .fill(Color(red: 0x09 / 255, green: 0x0D / 255, blue: 0x16 / 255).opacity(0.93))
                        .overlay(Capsule().stroke(Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255).opacity(0.25), lineWidth: 1))
                )

                GeometryReader { geo in
                    let isWide = geo.size.width > geo.size.height
                    if isWide {
                        HStack(spacing: 8) {
                            mirrorCanvas
                                .frame(width: geo.size.width * 0.55)
                            controlPanel
                        }
                    } else {
                        VStack(spacing: 10) {
                            mirrorCanvas
                                .frame(height: geo.size.height * 0.42)
                            controlPanel
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .onAppear {
            inputClient = RemoteInputClient(
                peerHost: target.transportPeer.host,
                peerPort: target.transportPeer.port,
                peerId: target.transportPeer.id,
                targetId: target.targetId
            )
            startStream()
        }
        .onDisappear {
            streamTask?.cancel()
            streamTask = nil
        }
    }

    private var mirrorCanvas: some View {
        GeometryReader { geo in
            let activeRect = fittedImageRect(in: geo.size, imageSize: currentFrame?.size)
            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.black)
                    .overlay(
                        RoundedRectangle(cornerRadius: 12)
                            .stroke(Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255).opacity(0.3), lineWidth: 1)
                    )

                if let currentFrame {
                    Image(uiImage: currentFrame)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                } else {
                    VStack(spacing: 8) {
                        ProgressView().tint(.white)
                        Text(streamStatusText ?? "Connecting to \(target.displayName)...")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                }

                // On-screen pointer cursor
                Image(systemName: "location.north.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.white)
                    .shadow(color: .black, radius: 2)
                    .rotationEffect(.degrees(-45))
                    .position(
                        x: min(max(cursorPos.x, 8), max(geo.size.width - 8, 8)),
                        y: min(max(cursorPos.y, 8), max(geo.size.height - 8, 8))
                    )
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let clampedX = min(max(value.location.x, activeRect.minX), activeRect.maxX)
                        let clampedY = min(max(value.location.y, activeRect.minY), activeRect.maxY)
                        cursorPos = CGPoint(x: clampedX, y: clampedY)
                        let relX = (clampedX - activeRect.minX) / max(activeRect.width, 1)
                        let relY = (clampedY - activeRect.minY) / max(activeRect.height, 1)
                        inputClient?.sendSetPosNorm(
                            x: Int(min(max(relX, 0), 1) * 65535),
                            y: Int(min(max(relY, 0), 1) * 65535)
                        )
                        let moved = hypot(value.translation.width, value.translation.height)
                        if moved >= 8 && !isMirrorDragging {
                            isMirrorDragging = true
                            inputClient?.sendMouseDown("left")
                        }
                    }
                    .onEnded { value in
                        let moved = hypot(value.translation.width, value.translation.height)
                        if isMirrorDragging {
                            inputClient?.sendMouseUp("left")
                            isMirrorDragging = false
                        } else if moved < 6 {
                            inputClient?.sendClick("left")
                        }
                    }
            )
        }
    }

    private func fittedImageRect(in container: CGSize, imageSize: CGSize?) -> CGRect {
        guard container.width > 1, container.height > 1 else {
            return CGRect(origin: .zero, size: CGSize(width: 1, height: 1))
        }
        guard let imageSize, imageSize.width > 1, imageSize.height > 1 else {
            return CGRect(origin: .zero, size: container)
        }
        let scale = min(container.width / imageSize.width, container.height / imageSize.height)
        let w = imageSize.width * scale
        let h = imageSize.height * scale
        return CGRect(
            x: (container.width - w) * 0.5,
            y: (container.height - h) * 0.5,
            width: w,
            height: h
        )
    }

    private var controlPanel: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(red: 0x1E / 255, green: 0x29 / 255, blue: 0x3B / 255))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(Color(red: 0x33 / 255, green: 0x41 / 255, blue: 0x55 / 255).opacity(0.35), lineWidth: 1)
                        )
                    Text("⬚ Trackpad\n(Swipe to move • Tap click • Hold drag)")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.55))
                        .multilineTextAlignment(.center)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if let prev = lastTrackpadPos {
                                let dx = value.location.x - prev.x
                                let dy = value.location.y - prev.y
                                let newX = min(max(cursorPos.x + dx * 1.5, 0), max(geo.size.width * 2, 400))
                                let newY = min(max(cursorPos.y + dy * 1.5, 0), max(geo.size.height * 2, 260))
                                cursorPos = CGPoint(x: newX, y: newY)
                                inputClient?.sendMove(dx: Int(dx * 1.5), dy: Int(dy * 1.5))
                            }
                            lastTrackpadPos = value.location
                        }
                        .onEnded { value in
                            let moved = hypot(value.translation.width, value.translation.height)
                            if moved < 5 && !isDragging {
                                inputClient?.sendClick("left")
                            }
                            if isDragging {
                                inputClient?.sendMouseUp("left")
                                isDragging = false
                            }
                            lastTrackpadPos = nil
                        }
                )
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.3)
                        .onEnded { _ in
                            isDragging = true
                            inputClient?.sendMouseDown("left")
                        }
                )
            }

            HStack(spacing: 4) {
                mouseBtn("Left Click") { inputClient?.sendClick("left") }
                mouseBtn("Middle") { inputClient?.sendClick("middle") }
                mouseBtn("Right Click") { inputClient?.sendClick("right") }
            }
            .frame(height: 32)

            VStack(spacing: 3) {
                ForEach(Array(keyboardRows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 3) {
                        ForEach(Array(row.enumerated()), id: \.offset) { _, key in
                            Button {
                                handleKeyPress(key)
                            } label: {
                                Text(key.count == 1 ? key.uppercased() : key)
                                    .font(.system(size: key == "Space" ? 10 : 11, weight: .bold))
                                    .foregroundStyle(Color(red: 0xE2 / 255, green: 0xE8 / 255, blue: 0xF0 / 255))
                                    .frame(maxWidth: .infinity, minHeight: 28)
                                    .background(
                                        RoundedRectangle(cornerRadius: 4)
                                            .fill(isModActive(key)
                                                  ? Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255)
                                                  : Color(red: 0x33 / 255, green: 0x41 / 255, blue: 0x55 / 255))
                                    )
                            }
                        }
                    }
                }
            }
        }
    }

    private func mouseBtn(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(Color(red: 0xE2 / 255, green: 0xE8 / 255, blue: 0xF0 / 255))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(red: 0x1E / 255, green: 0x29 / 255, blue: 0x3B / 255))
                )
        }
    }

    private func isModActive(_ key: String) -> Bool {
        switch key {
        case "⇧": return shiftOn
        case "Caps": return capsOn
        case "Ctrl": return ctrlOn
        case "Alt": return altOn
        default: return false
        }
    }

    private func handleKeyPress(_ label: String) {
        switch label {
        case "⇧": shiftOn.toggle(); return
        case "Caps": capsOn.toggle(); return
        case "Ctrl": ctrlOn.toggle(); return
        case "Alt": altOn.toggle(); return
        default: break
        }
        let mapped: String
        switch label {
        case "Esc": mapped = "{ESC}"
        case "⌫": mapped = "{BACKSPACE}"
        case "Tab": mapped = "{TAB}"
        case "Enter": mapped = "{ENTER}"
        case "Space": mapped = "{SPACE}"
        case "Win", "Cmd": mapped = "^{ESC}"
        case "←": mapped = "{LEFT}"
        case "→": mapped = "{RIGHT}"
        case "↑": mapped = "{UP}"
        case "↓": mapped = "{DOWN}"
        case "+": mapped = "{+}"
        case "^": mapped = "{^}"
        case "%": mapped = "{%}"
        case "~": mapped = "{~}"
        case "(": mapped = "{(}"
        case ")": mapped = "{)}"
        case "{": mapped = "{{}"
        case "}": mapped = "{}}"
        default:
            if label.count == 1, let ch = label.lowercased().first {
                if ch >= "a" && ch <= "z" {
                    mapped = (shiftOn != capsOn) ? String(ch).uppercased() : String(ch)
                } else {
                    mapped = label
                }
            } else {
                mapped = ""
            }
        }
        guard !mapped.isEmpty else { return }
        var prefix = ""
        if ctrlOn { prefix += "^" }
        if altOn { prefix += "%" }
        if shiftOn && !(mapped.count == 1 && mapped >= "A" && mapped <= "Z") { prefix += "+" }
        inputClient?.sendKeyCommand(prefix + mapped)
        shiftOn = false
        ctrlOn = false
        altOn = false
    }

    private func startStream() {
        streamTask?.cancel()
        streamTask = Task {
            let cfg = URLSessionConfiguration.ephemeral
            cfg.timeoutIntervalForRequest = 1.5
            let session = URLSession(configuration: cfg)
            let norm = PairingManager.normalizeAddress(target.transportPeer.host)
            let urlHost = norm.contains(":") ? "[\(norm)]" : norm
            guard let url = URL(string: "http://\(urlHost):\(target.transportPeer.port)/api/screen-frame") else { return }

            while !Task.isCancelled {
                var request = URLRequest(url: url)
                if let tid = target.targetId, !tid.isEmpty {
                    request.setValue(tid, forHTTPHeaderField: "X-ClipShare-Target-Id")
                }
                guard PairingManager.shared.authorize(&request, peerId: target.transportPeer.id) else {
                    await MainActor.run {
                        streamStatusText = "Device must be paired before mirroring."
                    }
                    break
                }
                if let (data, resp) = try? await session.data(for: request),
                   let http = resp as? HTTPURLResponse {
                    if http.statusCode == 200, let img = UIImage(data: data) {
                        await MainActor.run {
                            streamStatusText = nil
                            currentFrame = img
                        }
                    } else if http.statusCode == 403,
                              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                              let errCode = json["error"] as? String {
                        await MainActor.run {
                            if errCode == "remote_control_approval_required" {
                                streamStatusText = "Waiting for user approval on \(target.displayName)..."
                            } else if errCode == "remote_control_denied" {
                                streamStatusText = "Remote control declined on \(target.displayName). Retry shortly."
                            }
                        }
                        try? await Task.sleep(nanoseconds: 900_000_000)
                        continue
                    }
                }
                try? await Task.sleep(nanoseconds: 80_000_000)
            }
        }
    }
}
