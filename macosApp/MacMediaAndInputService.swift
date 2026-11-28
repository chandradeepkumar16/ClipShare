import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit

final class MacMediaAndInputService {
    static let shared = MacMediaAndInputService()

    private var cachedMedia = MediaState()
    private var lastMediaPoll = Date.distantPast
    private let mediaQueue = DispatchQueue(label: "com.clipshare.mac.media", qos: .utility)

    private var lastScreenJPEG: Data?
    private var lastScreenCapture = Date.distantPast

    private init() {}

    // MARK: - Media Controller (Apple Music & Spotify)

    func getMediaState(forceRefresh: Bool = false) async -> MediaState {
        if !forceRefresh && Date().timeIntervalSince(lastMediaPoll) < 1.5 {
            return cachedMedia
        }
        return await withCheckedContinuation { continuation in
            mediaQueue.async {
                let state = self.queryMusicOrSpotify()
                self.cachedMedia = state
                self.lastMediaPoll = Date()
                continuation.resume(returning: state)
            }
        }
    }

    func controlMedia(action: String) async -> MediaState {
        await withCheckedContinuation { continuation in
            mediaQueue.async {
                self.executeMediaAction(action)
                let updated = self.queryMusicOrSpotify()
                self.cachedMedia = updated
                self.lastMediaPoll = Date()
                continuation.resume(returning: updated)
            }
        }
    }

    private func queryMusicOrSpotify() -> MediaState {
        // Check running apps first to avoid launching Music/Spotify unnecessarily
        let running = NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier }

        if running.contains("com.apple.Music") {
            let script = """
            tell application "Music"
                if player state is playing or player state is paused then
                    set t to name of current track
                    set a to artist of current track
                    set s to (player state as string)
                    return s & "||" & t & "||" & a & "||Apple Music"
                end if
            end tell
            """
            if let state = parseAppleScriptMedia(script) { return state }
        }

        if running.contains("com.spotify.client") {
            let script = """
            tell application "Spotify"
                if player state is playing or player state is paused then
                    set t to name of current track
                    set a to artist of current track
                    set s to (player state as string)
                    return s & "||" & t & "||" & a & "||Spotify"
                end if
            end tell
            """
            if let state = parseAppleScriptMedia(script) { return state }
        }

        return MediaState()
    }

    private func parseAppleScriptMedia(_ source: String) -> MediaState? {
        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let result = script.executeAndReturnError(&error)
        guard error == nil, let raw = result.stringValue, !raw.isEmpty else { return nil }

        let parts = raw.components(separatedBy: "||")
        guard parts.count >= 4 else { return nil }
        let stateStr = parts[0].lowercased()
        let playing = stateStr == "playing"
        return MediaState(
            hasMedia: true,
            playing: playing,
            status: playing ? "Playing" : "Paused",
            title: parts[1],
            artist: parts[2],
            app: parts[3]
        )
    }

    private func executeMediaAction(_ action: String) {
        let running = NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier }
        let targetApp: String?
        if running.contains("com.spotify.client") {
            targetApp = "Spotify"
        } else if running.contains("com.apple.Music") {
            targetApp = "Music"
        } else {
            targetApp = nil
        }

        guard let app = targetApp else { return }
        let cmd: String
        switch action {
        case "playpause": cmd = "playpause"
        case "next": cmd = "next track"
        case "prev": cmd = "previous track"
        default: return
        }

        let source = "tell application \"\(app)\" to \(cmd)"
        var error: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&error)
    }

    // MARK: - Screen Frame Capture (ScreenCaptureKit)

    func captureScreenJPEG() async -> Data? {
        if let cached = lastScreenJPEG, Date().timeIntervalSince(lastScreenCapture) < 0.25 {
            return cached
        }

        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { return nil }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            config.width = min(display.width, 1440)
            config.height = min(display.height, 900)
            config.showsCursor = true

            let cgImage = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: cgImage)
            if let jpeg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.55]) {
                lastScreenJPEG = jpeg
                lastScreenCapture = Date()
                return jpeg
            }
        } catch {
            // Screen Recording permission not granted or headless
        }
        return lastScreenJPEG
    }

    func screenInfo() -> (width: Int, height: Int, cursorX: Int, cursorY: Int) {
        let bounds = CGDisplayBounds(CGMainDisplayID())
        let loc = CGEvent(source: nil)?.location ?? .zero
        return (Int(bounds.width), Int(bounds.height), Int(loc.x), Int(loc.y))
    }

    // MARK: - Remote Mouse & Keyboard Input (UDP & HTTP /api/input)

    func handleInputCommand(_ rawCommand: String) {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let parts = trimmed.split(separator: " ", maxSplits: 2).map(String.init)
        guard let op = parts.first else { return }

        let bounds = CGDisplayBounds(CGMainDisplayID())
        let currentPos = CGEvent(source: nil)?.location ?? .zero

        switch op {
        case "move":
            let dx = Double(parts.count > 1 ? parts[1] : "0") ?? 0
            let dy = Double(parts.count > 2 ? parts[2] : "0") ?? 0
            let target = CGPoint(
                x: min(max(currentPos.x + dx, 0), bounds.width - 1),
                y: min(max(currentPos.y + dy, 0), bounds.height - 1)
            )
            postMouseEvent(type: .mouseMoved, point: target, button: .left)

        case "setpos":
            let x = Double(parts.count > 1 ? parts[1] : "0") ?? 0
            let y = Double(parts.count > 2 ? parts[2] : "0") ?? 0
            postMouseEvent(type: .mouseMoved, point: CGPoint(x: x, y: y), button: .left)

        case "setpos_norm":
            let nx = Double(parts.count > 1 ? parts[1] : "0") ?? 0
            let ny = Double(parts.count > 2 ? parts[2] : "0") ?? 0
            let target = CGPoint(
                x: (nx / 65535.0) * bounds.width,
                y: (ny / 65535.0) * bounds.height
            )
            postMouseEvent(type: .mouseMoved, point: target, button: .left)

        case "click":
            let btn = parts.count > 1 ? parts[1] : "left"
            let (cgBtn, downType, upType) = mouseTypes(for: btn)
            postMouseEvent(type: downType, point: currentPos, button: cgBtn)
            postMouseEvent(type: upType, point: currentPos, button: cgBtn)

        case "mdown":
            let btn = parts.count > 1 ? parts[1] : "left"
            let (cgBtn, downType, _) = mouseTypes(for: btn)
            postMouseEvent(type: downType, point: currentPos, button: cgBtn)

        case "mup":
            let btn = parts.count > 1 ? parts[1] : "left"
            let (cgBtn, _, upType) = mouseTypes(for: btn)
            postMouseEvent(type: upType, point: currentPos, button: cgBtn)

        case "scroll":
            let dy = Int32(parts.count > 1 ? parts[1] : "0") ?? 0
            let wheelDelta = dy / 40
            if let evt = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: wheelDelta, wheel2: 0, wheel3: 0) {
                evt.post(tap: .cghidEventTap)
            }

        case "key", "keycombo":
            let keyPayload = trimmed.dropFirst(op.count).trimmingCharacters(in: .whitespaces)
            injectKeySequence(keyPayload)

        default:
            break
        }
    }

    private func mouseTypes(for button: String) -> (CGMouseButton, CGEventType, CGEventType) {
        switch button.lowercased() {
        case "right": return (.right, .rightMouseDown, .rightMouseUp)
        case "middle": return (.center, .otherMouseDown, .otherMouseUp)
        default: return (.left, .leftMouseDown, .leftMouseUp)
        }
    }

    private func postMouseEvent(type: CGEventType, point: CGPoint, button: CGMouseButton) {
        if let evt = CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: point, mouseButton: button) {
            evt.post(tap: .cghidEventTap)
        }
    }

    private func injectKeySequence(_ sequence: String) {
        var seq = sequence
        var flags: CGEventFlags = []
        if seq.contains("^") { flags.insert(.maskControl); seq = seq.replacingOccurrences(of: "^", with: "") }
        if seq.contains("%") { flags.insert(.maskAlternate); seq = seq.replacingOccurrences(of: "%", with: "") }
        if seq.contains("+") && seq != "{+}" { flags.insert(.maskShift); seq = seq.replacingOccurrences(of: "+", with: "") }

        let specialKeyCodes: [String: CGKeyCode] = [
            "{ESC}": 53, "{BACKSPACE}": 51, "{TAB}": 48, "{ENTER}": 36,
            "{SPACE}": 49, "SPACE": 49, "{LEFT}": 123, "{RIGHT}": 124,
            "{DOWN}": 125, "{UP}": 126
        ]

        if let code = specialKeyCodes[seq] {
            let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
            let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
            down?.flags = flags
            up?.flags = flags
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            return
        }

        let clean = seq.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        guard let scalar = clean.utf16.first else { return }
        if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
           let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
            var c = scalar
            down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
            up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
            down.flags = flags
            up.flags = flags
            down.post(tap: .cghidEventTap)
            up.post(tap: .cghidEventTap)
        }
    }
}
