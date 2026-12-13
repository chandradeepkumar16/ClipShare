import SwiftUI
import UIKit

struct TouchpadView: View {
    let target: RemoteSessionTarget
    @Environment(\.dismiss) private var dismiss

    @State private var inputClient: RemoteInputClient?
    @State private var shiftOn = false
    @State private var ctrlOn = false
    @State private var altOn = false
    @State private var capsOn = false

    @State private var lastDragLocation: CGPoint?
    @State private var lastScrollY: CGFloat?
    @State private var isDragging = false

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

            VStack(spacing: 10) {
                HStack {
                    Text("Trackpad & Keyboard • \(target.displayName)")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Done") { dismiss() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255))
                }

                GeometryReader { geo in
                    let isWide = geo.size.width > geo.size.height
                    if isWide {
                        HStack(spacing: 10) {
                            trackpadSection
                                .frame(width: geo.size.width * 0.38)
                            keyboardSection
                        }
                    } else {
                        VStack(spacing: 12) {
                            trackpadSection
                                .frame(height: geo.size.height * 0.48)
                            keyboardSection
                        }
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .onAppear {
            inputClient = RemoteInputClient(
                peerHost: target.transportPeer.host,
                peerPort: target.transportPeer.port,
                peerId: target.transportPeer.id,
                targetId: target.targetId
            )
        }
    }

    private var trackpadSection: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(Color(red: 0x1E / 255, green: 0x29 / 255, blue: 0x3B / 255))
                    Text("⬚ Trackpad\n(Swipe move • 2-finger scroll • Tap click • Hold drag)")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.45))
                        .multilineTextAlignment(.center)
                        .padding()
                    TwoFingerScrollRecognizer { deltaY in
                        inputClient?.sendScroll(deltaY)
                    }
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            if let prev = lastDragLocation {
                                let dx = value.location.x - prev.x
                                let dy = value.location.y - prev.y
                                let dist = hypot(dx, dy)
                                let accel: CGFloat = dist > 40 ? 2.6 : (dist > 20 ? 2.0 : (dist > 8 ? 1.5 : 1.1))
                                inputClient?.sendMove(dx: Int(dx * accel), dy: Int(dy * accel))
                            }
                            lastDragLocation = value.location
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
                            lastDragLocation = nil
                        }
                )
                .simultaneousGesture(
                    LongPressGesture(minimumDuration: 0.4)
                        .onEnded { _ in
                            isDragging = true
                            inputClient?.sendMouseDown("left")
                        }
                )

                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color(red: 0x16 / 255, green: 0x20 / 255, blue: 0x33 / 255))
                    VStack(spacing: 6) {
                        Image(systemName: "chevron.up")
                            .font(.caption2)
                        Text("Scroll")
                            .font(.system(size: 10, weight: .semibold))
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .foregroundStyle(.white.opacity(0.6))
                }
                .frame(width: 46)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { value in
                            if let prevY = lastScrollY {
                                let dy = value.location.y - prevY
                                let wheelSteps = Int(-dy * 4)
                                if wheelSteps != 0 {
                                    inputClient?.sendScroll(wheelSteps)
                                }
                            }
                            lastScrollY = value.location.y
                        }
                        .onEnded { _ in
                            lastScrollY = nil
                        }
                )
            }

            HStack(spacing: 6) {
                mouseButton("Left Click") { inputClient?.sendClick("left") }
                mouseButton("Middle") { inputClient?.sendClick("middle") }
                mouseButton("Right Click") { inputClient?.sendClick("right") }
            }
            .frame(height: 38)
        }
    }

    private var keyboardSection: some View {
        VStack(spacing: 4) {
            ForEach(Array(keyboardRows.enumerated()), id: \.offset) { _, row in
                HStack(spacing: 4) {
                    ForEach(Array(row.enumerated()), id: \.offset) { _, key in
                        let weight = keyWeight(key)
                        Button {
                            handleKeyPress(key)
                        } label: {
                            Text(displayLabel(key))
                                .font(.system(size: key == "Space" ? 12 : 13, weight: .bold))
                                .foregroundStyle(Color(red: 0xE2 / 255, green: 0xE8 / 255, blue: 0xF0 / 255))
                                .frame(maxWidth: .infinity, minHeight: 38)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(isModifierActive(key)
                                              ? Color(red: 0x3B / 255, green: 0x82 / 255, blue: 0xF6 / 255)
                                              : Color(red: 0x33 / 255, green: 0x41 / 255, blue: 0x55 / 255))
                                )
                        }
                        .layoutPriority(weight)
                    }
                }
            }
        }
    }

    private func mouseButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color(red: 0xE2 / 255, green: 0xE8 / 255, blue: 0xF0 / 255))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color(red: 0x33 / 255, green: 0x41 / 255, blue: 0x55 / 255))
                )
        }
    }

    private func displayLabel(_ key: String) -> String {
        if key.count == 1, let ch = key.first, ch >= "a" && ch <= "z" {
            return key.uppercased()
        }
        return key
    }

    private func keyWeight(_ key: String) -> Double {
        switch key {
        case "Space": return 3.5
        case "⇧": return 1.6
        case "⌫", "Tab", "Caps", "Enter": return 1.4
        case "Ctrl", "Alt", "Win", "Cmd": return 1.2
        default: return 1.0
        }
    }

    private func isModifierActive(_ key: String) -> Bool {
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
                    let isUpper = (shiftOn != capsOn)
                    mapped = isUpper ? String(ch).uppercased() : String(ch)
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
        if shiftOn && !(mapped.count == 1 && mapped >= "A" && mapped <= "Z") {
            prefix += "+"
        }
        inputClient?.sendKeyCommand(prefix + mapped)
        shiftOn = false
        ctrlOn = false
        altOn = false
    }
}

private struct TwoFingerScrollRecognizer: UIViewRepresentable {
    let onScroll: (Int) -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onScroll: onScroll)
    }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handlePan(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.cancelsTouchesInView = false
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onScroll = onScroll
    }

    final class Coordinator: NSObject {
        var onScroll: (Int) -> Void
        private var lastY: CGFloat = 0

        init(onScroll: @escaping (Int) -> Void) {
            self.onScroll = onScroll
        }

        @objc func handlePan(_ recognizer: UIPanGestureRecognizer) {
            let y = recognizer.translation(in: recognizer.view).y
            if recognizer.state == .began {
                lastY = y
                return
            }
            let dy = y - lastY
            lastY = y
            let delta = Int(-dy * 4)
            if delta != 0 {
                onScroll(delta)
            }
        }
    }
}
