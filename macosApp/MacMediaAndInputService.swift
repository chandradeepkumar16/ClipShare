import AppKit
import ApplicationServices
import AudioToolbox
import CoreAudio
import CoreGraphics
import Foundation
import ScreenCaptureKit

final class MacMediaAndInputService {
    static let shared = MacMediaAndInputService()

    private struct ExtensionClientBucket {
        let clientId: String
        let browserName: String
        var sessions: [MediaSessionItem]
        var lastSeen: Date
    }

    private struct QueuedBrowserCommand {
        let sessionId: String
        let action: String
        let value: Double?
        let position: Double?
        let issuedAtMs: Int64

        func toDict() -> [String: Any] {
            var dict: [String: Any] = [
                "sessionId": sessionId,
                "action": action,
                "issuedAtMs": issuedAtMs
            ]
            if let value { dict["value"] = value }
            if let position { dict["position"] = position }
            return dict
        }
    }

    private var cachedMedia = MediaState()
    private var lastMediaPoll = Date.distantPast
    private let mediaQueue = DispatchQueue(label: "com.clipshare.mac.media", qos: .utility)
    private let mediaLock = NSLock()

    private var extensionBuckets: [String: ExtensionClientBucket] = [:]
    private var sessionOwnerClient: [String: String] = [:]
    private var commandQueues: [String: [QueuedBrowserCommand]] = [:]
    private var longPollWaiters: [String: [UUID: ([[String: Any]]) -> Void]] = [:]
    private var selectedSessionId: String?

    private var appleScriptJSBlockedCache: [String: Date] = [:]
    private var appleEventDeniedCache: [String: Date] = [:]
    private var browserTabCache: [String: (at: Date, hadMedia: Bool, sessions: [MediaSessionItem])] = [:]
    private var cachedLocalSessions: [MediaSessionItem] = []
    private var isLocalPollInFlight = false
    private var pendingForceRefresh = false
    private var lastCommandSentAt: [String: Date] = [:]

    var onMediaStateUpdated: ((MediaState) -> Void)?

    private var lastArtworkKey = ""
    private var cachedArtwork: NSImage?

    private var lastScreenJPEG: Data?
    private var lastScreenCapture = Date.distantPast

    private init() {}

    // MARK: - Native CoreAudio System Output Volume & Mute (0ms latency)

    func getSystemVolume() -> (volume: Float, available: Bool) {
        guard let deviceId = defaultOutputDeviceID() else { return (0.5, false) }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceId, &address) else { return (0.5, false) }
        var volume: Float32 = 0.5
        var size = UInt32(MemoryLayout<Float32>.size)
        let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, &volume)
        return status == noErr ? (min(max(volume, 0), 1), true) : (0.5, false)
    }

    func setSystemVolume(_ value: Float) {
        guard let deviceId = defaultOutputDeviceID() else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwareServiceDeviceProperty_VirtualMainVolume,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceId, &address) else { return }
        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceId, &address, &isSettable) == noErr, isSettable.boolValue else { return }
        var clamped: Float32 = min(max(value, 0.0), 1.0)
        let size = UInt32(MemoryLayout<Float32>.size)
        AudioObjectSetPropertyData(deviceId, &address, 0, nil, size, &clamped)
        if clamped > 0.01 && getSystemMute() {
            setSystemMute(false)
        }
    }

    func getSystemMute() -> Bool {
        guard let deviceId = defaultOutputDeviceID() else { return false }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceId, &address) else { return false }
        var muted: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        let status = AudioObjectGetPropertyData(deviceId, &address, 0, nil, &size, &muted)
        return status == noErr && muted != 0
    }

    func setSystemMute(_ muted: Bool) {
        guard let deviceId = defaultOutputDeviceID() else { return }
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioDevicePropertyMute,
            mScope: kAudioDevicePropertyScopeOutput,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectHasProperty(deviceId, &address) else { return }
        var isSettable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceId, &address, &isSettable) == noErr, isSettable.boolValue else { return }
        var val: UInt32 = muted ? 1 : 0
        let size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectSetPropertyData(deviceId, &address, 0, nil, size, &val)
    }

    @discardableResult
    func toggleSystemMute() -> Bool {
        let next = !getSystemMute()
        setSystemMute(next)
        return next
    }

    private func defaultOutputDeviceID() -> AudioDeviceID? {
        var deviceId = AudioDeviceID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioDeviceID>.size)
        var address = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &deviceId)
        guard status == noErr, deviceId != kAudioObjectUnknown else { return nil }
        return deviceId
    }

    // MARK: - Browser Extension Bridge (Chrome, Brave, Edge, Firefox)

    func updateBrowserSessions(clientId: String, browserName: String, sessions: [MediaSessionItem]) -> [[String: Any]] {
        let validSessions = sessions.filter { $0.status != "Ended" }
        mediaLock.lock()
        extensionBuckets[clientId] = ExtensionClientBucket(
            clientId: clientId,
            browserName: browserName,
            sessions: validSessions,
            lastSeen: Date()
        )
        sessionOwnerClient = sessionOwnerClient.filter { $0.value != clientId }
        for s in validSessions {
            sessionOwnerClient[s.sessionId] = clientId
        }
        let queued = commandQueues.removeValue(forKey: clientId) ?? []
        let rebuilt = rebuildMergedMediaStateLocked()
        cachedMedia = rebuilt
        lastMediaPoll = Date()
        mediaLock.unlock()

        return queued.map { $0.toDict() }
    }

    func runningSupportedBrowserName() -> String? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let candidates: [(bundleId: String, name: String)] = [
            ("com.brave.Browser", "Brave"),
            ("com.google.Chrome", "Chrome"),
            ("com.microsoft.edgemac", "Edge"),
            ("com.apple.Safari", "Safari"),
            ("company.thebrowser.Browser", "Arc"),
            ("com.vivaldi.Vivaldi", "Vivaldi"),
            ("com.operasoftware.Opera", "Opera"),
            ("org.mozilla.firefox", "Firefox")
        ]
        for c in candidates where running.contains(c.bundleId) {
            return c.name
        }
        return nil
    }

    /// Triggers Apple's standard Automation permission prompt for currently running browsers & players.
    func requestBrowserAutomationPermissions() -> Bool {
        mediaLock.lock()
        appleEventDeniedCache.removeAll()
        mediaLock.unlock()

        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let targets = [
            "com.brave.Browser",
            "com.google.Chrome",
            "com.microsoft.edgemac",
            "com.apple.Safari",
            "company.thebrowser.Browser",
            "com.vivaldi.Vivaldi",
            "com.operasoftware.Opera",
            "com.apple.Music",
            "com.spotify.client",
            "org.videolan.vlc",
            "com.colliderli.iina",
            "com.apple.QuickTimePlayerX"
        ]
        var anyGranted = false
        for bundleId in targets where running.contains(bundleId) {
            let desc = NSAppleEventDescriptor(bundleIdentifier: bundleId)
            let status = AEDeterminePermissionToAutomateTarget(desc.aeDesc, typeWildCard, typeWildCard, true)
            if status == noErr {
                anyGranted = true
            }
        }
        return anyGranted
    }

    func enqueueBrowserCommand(clientId: String, sessionId: String, action: String, value: Double?, position: Double?) {
        let cmd = QueuedBrowserCommand(
            sessionId: sessionId,
            action: action,
            value: value,
            position: position,
            issuedAtMs: Int64(Date().timeIntervalSince1970 * 1000)
        )
        mediaLock.lock()
        let waiters = longPollWaiters.removeValue(forKey: clientId)
        if let waiters, !waiters.isEmpty {
            mediaLock.unlock()
            let list = [cmd.toDict()]
            for cb in waiters.values {
                cb(list)
            }
            return
        }
        var existing = commandQueues[clientId] ?? []
        existing.append(cmd)
        if existing.count > 20 {
            existing.removeFirst(existing.count - 20)
        }
        commandQueues[clientId] = existing
        mediaLock.unlock()
    }

    func registerCommandWaiter(clientId: String, waiterId: UUID, completion: @escaping ([[String: Any]]) -> Void) {
        mediaLock.lock()
        if let queued = commandQueues.removeValue(forKey: clientId), !queued.isEmpty {
            mediaLock.unlock()
            completion(queued.map { $0.toDict() })
            return
        }
        var bucket = longPollWaiters[clientId] ?? [:]
        bucket[waiterId] = completion
        longPollWaiters[clientId] = bucket
        mediaLock.unlock()
    }

    func cancelCommandWaiter(clientId: String, waiterId: UUID) {
        mediaLock.lock()
        longPollWaiters[clientId]?.removeValue(forKey: waiterId)
        mediaLock.unlock()
    }

    // MARK: - Unified Media State, Multi-Session Selection & Artwork

    func selectSession(_ sessionId: String) -> MediaState {
        mediaLock.lock()
        selectedSessionId = sessionId
        let state = rebuildMergedMediaStateLocked()
        cachedMedia = state
        mediaLock.unlock()
        return state
    }

    func currentCachedMediaState() -> MediaState {
        mediaLock.lock()
        let state = rebuildMergedMediaStateLocked()
        cachedMedia = state
        mediaLock.unlock()
        return state
    }

    func fetchArtworkIfNeeded(for state: MediaState) async -> NSImage? {
        guard state.hasMedia, !state.title.isEmpty else {
            lastArtworkKey = ""
            cachedArtwork = nil
            return nil
        }
        let key = "\(state.sessionId)|\(state.app)|\(state.title)|\(state.artworkUrl)"
        if key == lastArtworkKey {
            return cachedArtwork
        }
        lastArtworkKey = key

        if !state.artworkUrl.isEmpty {
            if state.artworkUrl.hasPrefix("data:image/"),
               let commaIdx = state.artworkUrl.firstIndex(of: ",") {
                let b64 = String(state.artworkUrl[state.artworkUrl.index(after: commaIdx)...])
                if let data = Data(base64Encoded: b64), let img = NSImage(data: data) {
                    cachedArtwork = img
                    return img
                }
            } else if let url = URL(string: state.artworkUrl),
                      url.scheme == "https" || url.scheme == "http" {
                var req = URLRequest(url: url)
                req.timeoutInterval = 4.0
                if let (data, _) = try? await URLSession.shared.data(for: req),
                   let nsImg = NSImage(data: data) {
                    cachedArtwork = nsImg
                    return nsImg
                }
            }
        }

        if state.app == "Apple Music" {
            let img: NSImage? = await withCheckedContinuation { continuation in
                mediaQueue.async {
                    let source = """
                    tell application "Music"
                        if (count of artworks of current track) > 0 then
                            return raw data of artwork 1 of current track
                        end if
                    end tell
                    """
                    var err: NSDictionary?
                    let res = NSAppleScript(source: source)?.executeAndReturnError(&err)
                    if err == nil, let data = res?.data, let nsImg = NSImage(data: data) {
                        continuation.resume(returning: nsImg)
                    } else {
                        continuation.resume(returning: nil)
                    }
                }
            }
            cachedArtwork = img
            return img
        }

        if state.app == "Spotify" {
            let artUrlStr: String? = await withCheckedContinuation { continuation in
                mediaQueue.async {
                    let source = """
                    tell application "Spotify"
                        return artwork url of current track
                    end tell
                    """
                    var err: NSDictionary?
                    let res = NSAppleScript(source: source)?.executeAndReturnError(&err)
                    continuation.resume(returning: err == nil ? res?.stringValue : nil)
                }
            }
            if let artUrlStr, let url = URL(string: artUrlStr),
               let (data, _) = try? await URLSession.shared.data(from: url),
               let nsImg = NSImage(data: data) {
                cachedArtwork = nsImg
                return nsImg
            }
        }

        cachedArtwork = nil
        return nil
    }

    func getMediaState(forceRefresh: Bool = false) async -> MediaState {
        mediaLock.lock()
        let tooRecent = !forceRefresh && Date().timeIntervalSince(lastMediaPoll) < 1.2
        let busy = isLocalPollInFlight
        if !tooRecent && !busy {
            isLocalPollInFlight = true
        } else if busy && forceRefresh {
            pendingForceRefresh = true
        }
        let snapshot = rebuildMergedMediaStateLocked()
        mediaLock.unlock()

        if tooRecent || busy {
            return snapshot
        }

        // Wait up to 900ms cleanly so slow browser IPC never stalls /api/media callers, while still updating UI when poll completes
        return await withCheckedContinuation { continuation in
            let doneLock = NSLock()
            var resumed = false
            let finish: (MediaState) -> Void = { st in
                doneLock.lock()
                let first = !resumed
                resumed = true
                doneLock.unlock()
                if first { continuation.resume(returning: st) }
            }

            mediaQueue.async {
                let localSessions = self.pollNativeAndBrowserFallbackSessions(forceRefresh: forceRefresh)
                self.mediaLock.lock()
                self.cachedLocalSessions = localSessions
                self.isLocalPollInFlight = false
                let shouldRerun = self.pendingForceRefresh
                self.pendingForceRefresh = false
                let merged = self.rebuildMergedMediaStateLocked()
                self.cachedMedia = merged
                self.lastMediaPoll = Date()
                let callback = self.onMediaStateUpdated
                self.mediaLock.unlock()

                callback?(merged)
                finish(merged)

                if shouldRerun {
                    DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.35) {
                        Task {
                            _ = await self.getMediaState(forceRefresh: true)
                        }
                    }
                }
            }

            DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.45) {
                finish(self.currentCachedMediaState())
            }
        }
    }

    func controlMedia(action: String, sessionId: String? = nil, value: Double? = nil, position: Double? = nil) async -> MediaState {
        let targetId = sessionId ?? currentCachedMediaState().sessionId

        if action == "select_session", let explicit = sessionId {
            return selectSession(explicit)
        }

        mediaLock.lock()
        let activeSessions = rebuildMergedMediaStateLocked().sessions
        let chosen = activeSessions.first(where: { $0.sessionId == targetId }) ?? activeSessions.first
        let ownerClientId = chosen.flatMap { sessionOwnerClient[$0.sessionId] }
        let discreteActions: Set<String> = ["playpause", "next", "prev", "toggle_mute", "toggle"]
        let debounceKey = "\(chosen?.sessionId ?? "global")|\(action)"
        let now = Date()
        var deniedDuplicate = false
        if discreteActions.contains(action),
           let prevAt = lastCommandSentAt[debounceKey],
           now.timeIntervalSince(prevAt) < 0.18 {
            deniedDuplicate = true
        } else if discreteActions.contains(action) {
            lastCommandSentAt[debounceKey] = now
        }
        let currentSnapshot = cachedMedia
        mediaLock.unlock()

        if deniedDuplicate {
            return currentSnapshot
        }

        if let chosen, chosen.sourceType == "extension", let clientId = ownerClientId {
            let normalizedAction = action == "setvol" ? "set_media_volume" : action
            enqueueBrowserCommand(
                clientId: clientId,
                sessionId: chosen.sessionId,
                action: normalizedAction,
                value: value,
                position: position
            )
            // Do not fake optimistic state; the browser content script reports real DOM/media state immediately on command execution.
            return currentCachedMediaState()
        }

        return await withCheckedContinuation { continuation in
            mediaQueue.async {
                self.executeNativeOrFallbackAction(
                    action: action,
                    target: chosen,
                    value: value,
                    position: position
                )
                let localSessions = self.pollNativeAndBrowserFallbackSessions(forceRefresh: true)
                self.mediaLock.lock()
                self.cachedLocalSessions = localSessions
                let updated = self.rebuildMergedMediaStateLocked()
                self.cachedMedia = updated
                self.lastMediaPoll = Date()
                self.mediaLock.unlock()
                continuation.resume(returning: updated)
            }
        }
    }

    private func rebuildMergedMediaStateLocked() -> MediaState {
        let now = Date()
        extensionBuckets = extensionBuckets.filter { now.timeIntervalSince($0.value.lastSeen) <= 14.0 }
        let liveClientIds = Set(extensionBuckets.keys)
        sessionOwnerClient = sessionOwnerClient.filter { liveClientIds.contains($0.value) }
        let extSessions = extensionBuckets.values.flatMap(\.sessions)
        let extBrowsers = Set(extSessions.map { $0.browserOrApp.lowercased() })

        // Avoid duplicating browser sessions when Extension is live for that browser
        let filteredLocal = cachedLocalSessions.filter { local in
            if local.sourceType == "browserTab" && extBrowsers.contains(local.browserOrApp.lowercased()) {
                return false
            }
            return true
        }

        let all = (extSessions + filteredLocal).sorted { a, b in
            if a.playing != b.playing { return a.playing && !b.playing }
            if a.sourceType != b.sourceType {
                if a.sourceType == "extension" { return true }
                if b.sourceType == "extension" { return false }
                if a.sourceType == "native" { return true }
                if b.sourceType == "native" { return false }
            }
            if a.isActiveTab != b.isActiveTab { return a.isActiveTab && !b.isActiveTab }
            return a.updatedAtMs > b.updatedAtMs
        }

        guard !all.isEmpty else {
            return MediaState(
                hasMedia: false,
                extensionConnected: !extensionBuckets.isEmpty,
                sessions: []
            )
        }

        let primary = all.first(where: { $0.sessionId == selectedSessionId }) ?? all[0]
        if selectedSessionId != primary.sessionId {
            selectedSessionId = primary.sessionId
        }

        return MediaState(
            hasMedia: true,
            playing: primary.playing,
            buffering: primary.buffering,
            status: primary.status,
            title: primary.title,
            artist: primary.artist,
            app: primary.browserOrApp,
            siteName: primary.siteName,
            sessionId: primary.sessionId,
            sourceType: primary.sourceType,
            currentTime: primary.currentTime,
            duration: primary.duration,
            volume: primary.volume,
            muted: primary.muted,
            artworkUrl: primary.artworkUrl,
            tabUrl: primary.tabUrl,
            canSeek: primary.canSeek,
            canControlVolume: primary.canControlVolume,
            canNextPrev: primary.canNextPrev,
            extensionConnected: !extensionBuckets.isEmpty,
            sessions: all
        )
    }

    // MARK: - Native Apple Music / Spotify + Zero-Install Chromium & Safari Tab Discovery

    // MARK: - CoreAudio Background Output Detection & Media Discovery

    private struct ActiveAudioProcess {
        let bundleId: String
        let displayName: String
        let pid: pid_t
    }

    private func canonicalAppBundleId(for rawBundleId: String) -> String {
        let lower = rawBundleId.lowercased()
        let mappings: [(prefix: String, canonical: String)] = [
            ("com.brave.browser", "com.brave.Browser"),
            ("com.google.chrome", "com.google.Chrome"),
            ("com.microsoft.edgemac", "com.microsoft.edgemac"),
            ("company.thebrowser.browser", "company.thebrowser.Browser"),
            ("com.vivaldi.vivaldi", "com.vivaldi.Vivaldi"),
            ("com.operasoftware.opera", "com.operasoftware.Opera"),
            ("org.mozilla.firefox", "org.mozilla.firefox"),
            ("org.mozilla.plugincontainer", "org.mozilla.firefox"),
            ("com.apple.webkit", "com.apple.Safari"),
            ("com.apple.safari", "com.apple.Safari"),
            ("com.apple.music", "com.apple.Music"),
            ("com.spotify.client", "com.spotify.client"),
            ("org.videolan.vlc", "org.videolan.vlc"),
            ("com.colliderli.iina", "com.colliderli.iina"),
            ("com.apple.quicktimeplayerx", "com.apple.QuickTimePlayerX"),
            ("com.apple.tv", "com.apple.TV")
        ]
        for m in mappings where lower.hasPrefix(m.prefix) {
            return m.canonical
        }
        return rawBundleId
    }

    private func displayNameForBundleId(_ bundleId: String, pid: pid_t) -> String {
        switch bundleId {
        case "com.brave.Browser": return "Brave"
        case "com.google.Chrome": return "Chrome"
        case "com.microsoft.edgemac": return "Edge"
        case "company.thebrowser.Browser": return "Arc"
        case "com.vivaldi.Vivaldi": return "Vivaldi"
        case "com.operasoftware.Opera": return "Opera"
        case "org.mozilla.firefox": return "Firefox"
        case "com.apple.Safari": return "Safari"
        case "com.apple.Music": return "Apple Music"
        case "com.spotify.client": return "Spotify"
        case "org.videolan.vlc": return "VLC"
        case "com.colliderli.iina": return "IINA"
        case "com.apple.QuickTimePlayerX": return "QuickTime Player"
        case "com.apple.TV": return "Apple TV"
        default:
            if let app = NSRunningApplication(processIdentifier: pid),
               let loc = app.localizedName, !loc.isEmpty {
                return loc
            }
            if let app = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == bundleId }),
               let loc = app.localizedName, !loc.isEmpty {
                return loc
            }
            return bundleId.split(separator: ".").last.map(String.init) ?? "Audio"
        }
    }

    private func detectActiveOutputAudio() -> (bundleIds: Set<String>, processes: [ActiveAudioProcess]) {
        guard #available(macOS 14.2, *) else {
            return ([], [])
        }
        var addr = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyProcessObjectList,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size) == noErr,
              size >= UInt32(MemoryLayout<AudioObjectID>.size) else {
            return ([], [])
        }
        let count = Int(size) / MemoryLayout<AudioObjectID>.size
        var objects = [AudioObjectID](repeating: 0, count: count)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &objects) == noErr else {
            return ([], [])
        }

        let ignoredBundlePrefixes = [
            "com.clipshare.",
            "com.apple.audio.",
            "com.apple.coreaudio",
            "com.apple.airplay",
            "com.apple.rapportd",
            "com.apple.avconferenced",
            "com.apple.soundanalysis"
        ]

        var bundleIds = Set<String>()
        var processes: [ActiveAudioProcess] = []
        var seenCanonical = Set<String>()

        for obj in objects {
            var runAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyIsRunningOutput,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var isRunning: UInt32 = 0
            var runSize = UInt32(MemoryLayout<UInt32>.size)
            guard AudioObjectGetPropertyData(obj, &runAddr, 0, nil, &runSize, &isRunning) == noErr,
                  isRunning != 0 else {
                continue
            }

            var pidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyPID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var pid: pid_t = 0
            var pidSize = UInt32(MemoryLayout<pid_t>.size)
            _ = AudioObjectGetPropertyData(obj, &pidAddr, 0, nil, &pidSize, &pid)

            var bidAddr = AudioObjectPropertyAddress(
                mSelector: kAudioProcessPropertyBundleID,
                mScope: kAudioObjectPropertyScopeGlobal,
                mElement: kAudioObjectPropertyElementMain
            )
            var bidRef: Unmanaged<CFString>?
            var bidSize = UInt32(MemoryLayout<CFString?>.size)
            let bidStatus = AudioObjectGetPropertyData(obj, &bidAddr, 0, nil, &bidSize, &bidRef)
            let rawBundle = (bidStatus == noErr ? bidRef?.takeRetainedValue() as String? : nil)
                ?? NSRunningApplication(processIdentifier: pid)?.bundleIdentifier
                ?? ""
            guard !rawBundle.isEmpty else { continue }
            let lowerRaw = rawBundle.lowercased()
            if ignoredBundlePrefixes.contains(where: { lowerRaw.hasPrefix($0) }) { continue }

            let canonical = canonicalAppBundleId(for: rawBundle)
            bundleIds.insert(canonical)
            if seenCanonical.insert(canonical).inserted {
                let targetPid = NSWorkspace.shared.runningApplications.first(where: { $0.bundleIdentifier == canonical })?.processIdentifier ?? pid
                processes.append(ActiveAudioProcess(
                    bundleId: canonical,
                    displayName: displayNameForBundleId(canonical, pid: targetPid),
                    pid: targetPid
                ))
            }
        }
        return (bundleIds, processes)
    }

    private func collectWindowTitlesByPID() -> [pid_t: [String]] {
        var result: [pid_t: [String]] = [:]
        guard let list = CGWindowListCopyWindowInfo([.optionAll, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return result
        }
        for entry in list {
            guard let pidNum = entry[kCGWindowOwnerPID as String] as? NSNumber,
                  let name = entry[kCGWindowName as String] as? String else { continue }
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count >= 2 else { continue }
            let pid = pid_t(pidNum.int32Value)
            var arr = result[pid] ?? []
            if !arr.contains(trimmed) {
                arr.append(trimmed)
                result[pid] = arr
            }
        }
        return result
    }

    private func pollNativeAndBrowserFallbackSessions(forceRefresh: Bool = false) -> [MediaSessionItem] {
        var found: [MediaSessionItem] = []
        let running = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleIdentifier })
        let activeAudio = detectActiveOutputAudio()
        let sysVol = Double(getSystemVolume().volume)
        let sysMute = getSystemMute()

        if running.contains("com.apple.Music"), let music = queryAppleMusic() {
            found.append(music)
        }
        if running.contains("com.spotify.client"), let spotify = querySpotify() {
            found.append(spotify)
        }
        if running.contains("org.videolan.vlc"), let vlc = queryVLC(sysVol: sysVol, sysMute: sysMute) {
            found.append(vlc)
        }
        if running.contains("com.colliderli.iina"), let iina = queryIINA(sysVol: sysVol, sysMute: sysMute) {
            found.append(iina)
        }
        if running.contains("com.apple.QuickTimePlayerX"), let qt = queryQuickTime(sysVol: sysVol, sysMute: sysMute) {
            found.append(qt)
        }

        let extSessionBrowsers: Set<String> = {
            mediaLock.lock()
            defer { mediaLock.unlock() }
            return Set(
                extensionBuckets.values
                    .filter { Date().timeIntervalSince($0.lastSeen) <= 14.0 && !$0.sessions.isEmpty }
                    .map { $0.browserName.lowercased() }
            )
        }()

        let chromiumBrowsers: [(bundleId: String, appName: String, displayName: String)] = [
            ("com.google.Chrome", "Google Chrome", "Chrome"),
            ("com.brave.Browser", "Brave Browser", "Brave"),
            ("com.microsoft.edgemac", "Microsoft Edge", "Edge"),
            ("company.thebrowser.Browser", "Arc", "Arc"),
            ("com.vivaldi.Vivaldi", "Vivaldi", "Vivaldi"),
            ("com.operasoftware.Opera", "Opera", "Opera")
        ]

        let now = Date()
        for browser in chromiumBrowsers where running.contains(browser.bundleId) {
            if extSessionBrowsers.contains(browser.displayName.lowercased()) { continue }
            let hasAudio = activeAudio.bundleIds.contains(browser.bundleId)
            mediaLock.lock()
            let cached = browserTabCache[browser.bundleId]
            mediaLock.unlock()
            let shouldScan = forceRefresh
                || hasAudio
                || (cached?.hadMedia == true && now.timeIntervalSince(cached?.at ?? .distantPast) >= 4.0)
                || cached == nil
                || now.timeIntervalSince(cached?.at ?? .distantPast) >= 12.0

            let sessions: [MediaSessionItem]
            if shouldScan {
                sessions = queryChromiumBrowserTabs(
                    appName: browser.appName,
                    displayName: browser.displayName,
                    bundleId: browser.bundleId,
                    browserHasActiveAudio: hasAudio,
                    sysVol: sysVol,
                    sysMute: sysMute
                )
                mediaLock.lock()
                browserTabCache[browser.bundleId] = (now, !sessions.isEmpty, sessions)
                mediaLock.unlock()
            } else {
                sessions = cached?.sessions ?? []
            }
            found.append(contentsOf: sessions)
        }

        if running.contains("com.apple.Safari") && !extSessionBrowsers.contains("safari") {
            let safariAudio = activeAudio.bundleIds.contains("com.apple.Safari")
            mediaLock.lock()
            let cached = browserTabCache["com.apple.Safari"]
            mediaLock.unlock()
            let shouldScan = forceRefresh
                || safariAudio
                || (cached?.hadMedia == true && now.timeIntervalSince(cached?.at ?? .distantPast) >= 4.0)
                || cached == nil
                || now.timeIntervalSince(cached?.at ?? .distantPast) >= 12.0
            let sessions: [MediaSessionItem]
            if shouldScan {
                sessions = querySafariTabs(browserHasActiveAudio: safariAudio, sysVol: sysVol, sysMute: sysMute)
                mediaLock.lock()
                browserTabCache["com.apple.Safari"] = (now, !sessions.isEmpty, sessions)
                mediaLock.unlock()
            } else {
                sessions = cached?.sessions ?? []
            }
            found.append(contentsOf: sessions)
        }

        // Universal CoreAudio fallback for Firefox, unknown streaming sites, or browsers without Automation permission
        if !activeAudio.processes.isEmpty {
            let extAllSessions: [MediaSessionItem] = {
                mediaLock.lock()
                defer { mediaLock.unlock() }
                return extensionBuckets.values
                    .filter { Date().timeIntervalSince($0.lastSeen) <= 14.0 }
                    .flatMap(\.sessions)
            }()
            let playingApps = Set((found + extAllSessions).filter { $0.playing }.map { $0.browserOrApp.lowercased() })
            let unmatched = activeAudio.processes.filter { proc in
                if playingApps.contains(proc.displayName.lowercased()) { return false }
                if proc.bundleId == "com.apple.Music" && found.contains(where: { $0.sessionId == "native:applemusic" }) { return false }
                if proc.bundleId == "com.spotify.client" && found.contains(where: { $0.sessionId == "native:spotify" }) { return false }
                return true
            }
            if !unmatched.isEmpty {
                let windowTitles = collectWindowTitlesByPID()
                for proc in unmatched {
                    let titles = windowTitles[proc.pid] ?? []
                    let candidateTitle = titles.first(where: { title in
                        let l = title.lowercased()
                        return l != proc.displayName.lowercased() && l != "window" && l != "main window"
                    }) ?? "\(proc.displayName) Media"

                    found.append(MediaSessionItem(
                        sessionId: "audio:\(proc.bundleId)",
                        sourceType: "native",
                        browserOrApp: proc.displayName,
                        siteName: proc.displayName,
                        title: candidateTitle,
                        artist: "Playing in Background",
                        status: "Playing",
                        playing: true,
                        volume: sysVol,
                        muted: sysMute,
                        isActiveTab: false,
                        canSeek: false,
                        canControlVolume: true,
                        canNextPrev: true
                    ))
                }
            }
        }

        return found
    }

    private func queryAppleMusic() -> MediaSessionItem? {
        let script = """
        tell application "Music"
            if player state is playing or player state is paused then
                set t to "Apple Music"
                set a to ""
                set pos to 0
                set dur to 0
                set vol to 100
                try
                    set t to name of current track
                end try
                try
                    set a to artist of current track
                end try
                set s to (player state as string)
                try
                    set pos to (player position as real)
                end try
                try
                    set dur to (duration of current track as real)
                end try
                try
                    set vol to (sound volume as integer)
                end try
                return s & "||" & t & "||" & a & "||" & (pos as string) & "||" & (dur as string) & "||" & (vol as string)
            end if
        end tell
        """
        guard let raw = runAppleScript(script) else { return nil }
        let parts = raw.components(separatedBy: "||")
        guard parts.count >= 3 else { return nil }
        let playing = parts[0].lowercased() == "playing"
        let pos = parts.count > 3 ? (Double(parts[3].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
        let dur = parts.count > 4 ? (Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
        let volPct = parts.count > 5 ? (Double(parts[5]) ?? 100) : 100
        return MediaSessionItem(
            sessionId: "native:applemusic",
            sourceType: "native",
            browserOrApp: "Apple Music",
            siteName: "Apple Music",
            title: parts[1],
            artist: parts[2],
            status: playing ? "Playing" : "Paused",
            playing: playing,
            currentTime: pos,
            duration: dur,
            volume: min(max(volPct / 100.0, 0), 1),
            muted: volPct <= 0,
            isActiveTab: true,
            canSeek: dur > 0,
            canControlVolume: true,
            canNextPrev: true
        )
    }

    private func querySpotify() -> MediaSessionItem? {
        let script = """
        tell application "Spotify"
            if player state is playing or player state is paused then
                set t to "Spotify"
                set a to ""
                set pos to 0
                set durMs to 0
                set vol to 100
                try
                    set t to name of current track
                end try
                try
                    set a to artist of current track
                end try
                set s to (player state as string)
                try
                    set pos to (player position as real)
                end try
                try
                    set durMs to (duration of current track as real)
                end try
                try
                    set vol to (sound volume as integer)
                end try
                return s & "||" & t & "||" & a & "||" & (pos as string) & "||" & (durMs as string) & "||" & (vol as string)
            end if
        end tell
        """
        guard let raw = runAppleScript(script) else { return nil }
        let parts = raw.components(separatedBy: "||")
        guard parts.count >= 3 else { return nil }
        let playing = parts[0].lowercased() == "playing"
        let pos = parts.count > 3 ? (Double(parts[3].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
        let durMs = parts.count > 4 ? (Double(parts[4].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
        let dur = durMs > 1000 ? durMs / 1000.0 : durMs
        let volPct = parts.count > 5 ? (Double(parts[5]) ?? 100) : 100
        return MediaSessionItem(
            sessionId: "native:spotify",
            sourceType: "native",
            browserOrApp: "Spotify",
            siteName: "Spotify",
            title: parts[1],
            artist: parts[2],
            status: playing ? "Playing" : "Paused",
            playing: playing,
            currentTime: pos,
            duration: dur,
            volume: min(max(volPct / 100.0, 0), 1),
            muted: volPct <= 0,
            isActiveTab: true,
            canSeek: dur > 0,
            canControlVolume: true,
            canNextPrev: true
        )
    }

    private func queryVLC(sysVol: Double, sysMute: Bool) -> MediaSessionItem? {
        let script = """
        tell application "VLC"
            if (count of windows) > 0 then
                set t to ""
                try
                    set t to name of current item
                end try
                if t is "" then
                    try
                        set t to name of window 1
                    end try
                end if
                set isPlay to false
                try
                    set isPlay to playing
                end try
                set pos to 0
                set dur to 0
                try
                    set pos to (current time as real)
                end try
                try
                    set dur to (duration of current item as real)
                end try
                if t is not "" then
                    return (isPlay as string) & "||" & t & "||" & (pos as string) & "||" & (dur as string)
                end if
            end if
        end tell
        """
        guard let raw = runAppleScript(script) else { return nil }
        let parts = raw.components(separatedBy: "||")
        guard parts.count >= 2 else { return nil }
        let playing = parts[0].lowercased() == "true"
        let pos = parts.count > 2 ? (Double(parts[2].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
        let dur = parts.count > 3 ? (Double(parts[3].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
        return MediaSessionItem(
            sessionId: "native:vlc",
            sourceType: "native",
            browserOrApp: "VLC",
            siteName: "VLC Media Player",
            title: parts[1],
            artist: "VLC",
            status: playing ? "Playing" : "Paused",
            playing: playing,
            currentTime: pos,
            duration: dur,
            volume: sysVol,
            muted: sysMute,
            isActiveTab: true,
            canSeek: dur > 0,
            canControlVolume: true,
            canNextPrev: true
        )
    }

    private func queryIINA(sysVol: Double, sysMute: Bool) -> MediaSessionItem? {
        let script = """
        tell application "IINA"
            if (count of windows) > 0 then
                set t to ""
                try
                    set t to name of window 1
                end try
                if t is not "" then return t
            end if
        end tell
        """
        guard let title = runAppleScript(script), !title.isEmpty else { return nil }
        return MediaSessionItem(
            sessionId: "native:iina",
            sourceType: "native",
            browserOrApp: "IINA",
            siteName: "IINA",
            title: title,
            artist: "IINA Media Player",
            status: "Playing",
            playing: true,
            volume: sysVol,
            muted: sysMute,
            isActiveTab: true,
            canSeek: false,
            canControlVolume: true,
            canNextPrev: true
        )
    }

    private func queryQuickTime(sysVol: Double, sysMute: Bool) -> MediaSessionItem? {
        let script = """
        tell application "QuickTime Player"
            if (count of documents) > 0 then
                set d to document 1
                set t to name of d
                set isPlay to false
                try
                    set isPlay to playing of d
                end try
                set pos to 0
                set dur to 0
                try
                    set pos to (current time of d as real)
                end try
                try
                    set dur to (duration of d as real)
                end try
                return (isPlay as string) & "||" & t & "||" & (pos as string) & "||" & (dur as string)
            end if
        end tell
        """
        guard let raw = runAppleScript(script) else { return nil }
        let parts = raw.components(separatedBy: "||")
        guard parts.count >= 2 else { return nil }
        let playing = parts[0].lowercased() == "true"
        let pos = parts.count > 2 ? (Double(parts[2].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
        let dur = parts.count > 3 ? (Double(parts[3].replacingOccurrences(of: ",", with: ".")) ?? 0) : 0
        return MediaSessionItem(
            sessionId: "native:quicktime",
            sourceType: "native",
            browserOrApp: "QuickTime Player",
            siteName: "QuickTime",
            title: parts[1],
            artist: "QuickTime Player",
            status: playing ? "Playing" : "Paused",
            playing: playing,
            currentTime: pos,
            duration: dur,
            volume: sysVol,
            muted: sysMute,
            isActiveTab: true,
            canSeek: dur > 0,
            canControlVolume: true,
            canNextPrev: true
        )
    }

    private func queryChromiumBrowserTabs(appName: String, displayName: String, bundleId: String, browserHasActiveAudio: Bool, sysVol: Double, sysMute: Bool) -> [MediaSessionItem] {
        // Bulk property fetch executes ~10x faster than per-tab loops when users have 20+ open tabs
        let script = """
        tell application "\(appName)"
            if (count of windows) is 0 then return ""
            set outStr to ""
            set wLimit to count of windows
            if wLimit > 4 then set wLimit to 4
            repeat with wi from 1 to wLimit
                set w to window wi
                set actIdx to 0
                try
                    set actIdx to active tab index of w
                end try
                set wId to ""
                try
                    set wId to id of w as string
                end try
                set urlList to {}
                set titleList to {}
                try
                    set urlList to URL of tabs of w
                    set titleList to title of tabs of w
                end try
                set n to count of urlList
                if n > 25 then set n to 25
                repeat with ti from 1 to n
                    set isAct to "0"
                    if wi is 1 and ti is actIdx then set isAct to "1"
                    set outStr to outStr & wId & "|" & (ti as string) & "|" & isAct & "|" & (item ti of titleList) & "|" & (item ti of urlList) & "\n"
                end repeat
            end repeat
            return outStr
        end tell
        """
        guard let raw = runAppleScript(script), !raw.isEmpty else { return [] }

        var sessions: [MediaSessionItem] = []
        var jsProbeCount = 0
        var hasDomPlaying = false

        for line in raw.split(separator: "\n") {
            let parts = String(line).components(separatedBy: "|")
            guard parts.count >= 5 else { continue }
            let winId = parts[0]
            let tabIdx = parts[1]
            let isActive = parts[2] == "1"
            let rawTitle = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
            let urlStr = parts[4...].joined(separator: "|").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let siteInfo = detectKnownMediaSite(urlString: urlStr, rawTitle: rawTitle) else { continue }

            let sid = "browser:\(displayName.lowercased()):\(winId):\(tabIdx)"
            let frontBrowser = NSWorkspace.shared.frontmostApplication?.bundleIdentifier == bundleId

            var isPlaying = isActive && browserHasActiveAudio
            var curTime: Double = 0
            var duration: Double = 0
            var domVolume: Double = sysVol
            var domMuted = sysMute

            if (isActive || (browserHasActiveAudio && jsProbeCount < 2)) && shouldAttemptAppleScriptJS(bundleId: bundleId),
               let domInfo = probeChromiumDOMViaAppleScript(appName: appName, windowId: winId, tabIndex: tabIdx, bundleId: bundleId) {
                jsProbeCount += 1
                isPlaying = domInfo.playing
                curTime = domInfo.currentTime
                duration = domInfo.duration
                domVolume = domInfo.volume
                domMuted = domInfo.muted
                if domInfo.playing { hasDomPlaying = true }
            } else if isActive && frontBrowser {
                isPlaying = browserHasActiveAudio || isActive
            }

            sessions.append(MediaSessionItem(
                sessionId: sid,
                sourceType: "browserTab",
                browserOrApp: displayName,
                siteName: siteInfo.siteName,
                title: siteInfo.cleanTitle,
                artist: "\(siteInfo.siteName) • \(displayName)",
                status: isPlaying ? "Playing" : "Paused",
                playing: isPlaying,
                currentTime: curTime,
                duration: duration,
                volume: domVolume,
                muted: domMuted,
                artworkUrl: siteInfo.artworkUrl,
                tabUrl: urlStr,
                isActiveTab: isActive && frontBrowser,
                canSeek: duration > 0,
                canControlVolume: true,
                canNextPrev: true
            ))
        }

        // CoreAudio confirmed this browser is actively playing audio in background, but AppleScript JS is disabled/unprobed
        if browserHasActiveAudio && !hasDomPlaying, !sessions.isEmpty {
            if let promoteIdx = sessions.firstIndex(where: { $0.playing }) ?? sessions.indices.first {
                let s = sessions[promoteIdx]
                sessions[promoteIdx] = MediaSessionItem(
                    sessionId: s.sessionId,
                    sourceType: s.sourceType,
                    browserOrApp: s.browserOrApp,
                    siteName: s.siteName,
                    title: s.title,
                    artist: s.artist,
                    status: "Playing",
                    playing: true,
                    currentTime: s.currentTime,
                    duration: s.duration,
                    volume: s.volume,
                    muted: s.muted,
                    artworkUrl: s.artworkUrl,
                    tabUrl: s.tabUrl,
                    isActiveTab: s.isActiveTab,
                    canSeek: s.canSeek,
                    canControlVolume: s.canControlVolume,
                    canNextPrev: s.canNextPrev
                )
            }
        }
        return sessions
    }

    private func querySafariTabs(browserHasActiveAudio: Bool, sysVol: Double, sysMute: Bool) -> [MediaSessionItem] {
        let script = """
        tell application "Safari"
            if (count of windows) is 0 then return ""
            set outStr to ""
            set wLimit to count of windows
            if wLimit > 4 then set wLimit to 4
            repeat with wi from 1 to wLimit
                set w to window wi
                set actIdx to 0
                try
                    set actIdx to index of current tab of w
                end try
                set wId to ""
                try
                    set wId to id of w as string
                end try
                set urlList to {}
                set titleList to {}
                try
                    set urlList to URL of tabs of w
                    set titleList to name of tabs of w
                end try
                set n to count of urlList
                if n > 25 then set n to 25
                repeat with ti from 1 to n
                    set isAct to "0"
                    if wi is 1 and ti is actIdx then set isAct to "1"
                    set outStr to outStr & wId & "|" & (ti as string) & "|" & isAct & "|" & (item ti of titleList) & "|" & (item ti of urlList) & "\n"
                end repeat
            end repeat
            return outStr
        end tell
        """
        guard let raw = runAppleScript(script), !raw.isEmpty else { return [] }
        var sessions: [MediaSessionItem] = []
        for line in raw.split(separator: "\n") {
            let parts = String(line).components(separatedBy: "|")
            guard parts.count >= 5 else { continue }
            let winId = parts[0]
            let tabIdx = parts[1]
            let isActive = parts[2] == "1"
            let rawTitle = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
            let urlStr = parts[4...].joined(separator: "|").trimmingCharacters(in: .whitespacesAndNewlines)
            guard let siteInfo = detectKnownMediaSite(urlString: urlStr, rawTitle: rawTitle) else { continue }

            let isPlaying = isActive || (browserHasActiveAudio && sessions.isEmpty)
            sessions.append(MediaSessionItem(
                sessionId: "browser:safari:\(winId):\(tabIdx)",
                sourceType: "browserTab",
                browserOrApp: "Safari",
                siteName: siteInfo.siteName,
                title: siteInfo.cleanTitle,
                artist: "\(siteInfo.siteName) • Safari",
                status: isPlaying ? "Playing" : "Tab",
                playing: isPlaying,
                volume: sysVol,
                muted: sysMute,
                artworkUrl: siteInfo.artworkUrl,
                tabUrl: urlStr,
                isActiveTab: isActive,
                canSeek: false,
                canControlVolume: true,
                canNextPrev: true
            ))
        }
        return sessions
    }

    private func detectKnownMediaSite(urlString: String, rawTitle: String) -> (siteName: String, cleanTitle: String, artworkUrl: String)? {
        guard let url = URL(string: urlString), let host = url.host?.lowercased() else { return nil }
        let cleanHost = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        let path = url.path.lowercased()

        var siteName: String?
        var artworkUrl = ""

        if cleanHost.contains("youtube.com") || cleanHost == "youtu.be" {
            let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
            let videoId = comps?.queryItems?.first(where: { $0.name == "v" })?.value
                ?? (cleanHost == "youtu.be" ? String(url.path.dropFirst()) : nil)
            if path.hasPrefix("/watch") || path.hasPrefix("/shorts/") || path.hasPrefix("/live/") || cleanHost.hasPrefix("music.youtube") || (videoId?.isEmpty == false) {
                siteName = cleanHost.hasPrefix("music.") ? "YouTube Music" : "YouTube"
                if let vid = videoId, !vid.isEmpty {
                    artworkUrl = "https://i.ytimg.com/vi/\(vid)/hqdefault.jpg"
                }
            }
        } else if cleanHost.contains("netflix.com") && path.contains("/watch") {
            siteName = "Netflix"
        } else if cleanHost.contains("open.spotify.com") {
            siteName = "Spotify Web"
        } else if cleanHost.contains("music.apple.com") {
            siteName = "Apple Music Web"
        } else if cleanHost.contains("soundcloud.com") && path.count > 2 {
            siteName = "SoundCloud"
        } else if (cleanHost.contains("twitch.tv") || cleanHost.contains("kick.com")) && path.count > 2 {
            siteName = cleanHost.contains("kick.com") ? "Kick" : "Twitch"
        } else if cleanHost.contains("vimeo.com") && path.range(of: #"/\d+"#, options: .regularExpression) != nil {
            siteName = "Vimeo"
        } else if cleanHost.contains("primevideo.com") && (path.contains("detail") || path.contains("watch")) {
            siteName = "Prime Video"
        } else if cleanHost.contains("hotstar.com") || cleanHost.contains("jiocinema.com") || cleanHost.contains("sonyliv.com") || cleanHost.contains("zee5.com") {
            siteName = cleanHost.contains("hotstar.com") ? "JioHotstar" : (cleanHost.contains("jiocinema.com") ? "JioCinema" : (cleanHost.contains("zee5.com") ? "ZEE5" : "SonyLIV"))
        } else if cleanHost.contains("disneyplus.com") || cleanHost.contains("hulu.com") || cleanHost.contains("max.com") || cleanHost.contains("dailymotion.com") || cleanHost.contains("bilibili.com") || cleanHost.contains("udemy.com") || cleanHost.contains("coursera.org") || cleanHost.contains("bandcamp.com") || cleanHost.contains("mixcloud.com") {
            siteName = cleanHost.split(separator: ".").first.map { String($0).capitalized } ?? "Web Media"
        }

        guard let siteName else { return nil }
        var title = rawTitle
        for suffix in [" - YouTube", " - YouTube Music", " - Netflix", " - Twitch", " - Vimeo"] {
            if title.hasSuffix(suffix) {
                title = String(title.dropLast(suffix.count))
                break
            }
        }
        return (siteName, title.isEmpty ? siteName : title, artworkUrl)
    }

    private func shouldAttemptAppleScriptJS(bundleId: String) -> Bool {
        mediaLock.lock()
        let blockedUntil = appleScriptJSBlockedCache[bundleId]
        mediaLock.unlock()
        if let blockedUntil, Date().timeIntervalSince(blockedUntil) < 60 {
            return false
        }
        return true
    }

    private func probeChromiumDOMViaAppleScript(
        appName: String,
        windowId: String,
        tabIndex: String,
        bundleId: String
    ) -> (playing: Bool, currentTime: Double, duration: Double, volume: Double, muted: Bool)? {
        let js = "(function(){var v=document.querySelector('video,audio');if(!v)return '';return (!v.paused&&!v.ended?'1':'0')+'|'+v.currentTime+'|'+(isFinite(v.duration)?v.duration:0)+'|'+v.volume+'|'+(v.muted?'1':'0');})()"
        let script = """
        tell application "\(appName)"
            tell tab \(tabIndex) of window id \(windowId)
                return execute javascript "\(js)"
            end tell
        end tell
        """
        var error: NSDictionary?
        guard let sc = NSAppleScript(source: script) else { return nil }
        let res = sc.executeAndReturnError(&error)
        if error != nil {
            mediaLock.lock()
            appleScriptJSBlockedCache[bundleId] = Date()
            mediaLock.unlock()
            return nil
        }
        guard let raw = res.stringValue, !raw.isEmpty else { return nil }
        let p = raw.components(separatedBy: "|")
        guard p.count >= 5 else { return nil }
        return (
            playing: p[0] == "1",
            currentTime: Double(p[1]) ?? 0,
            duration: Double(p[2]) ?? 0,
            volume: Double(p[3]) ?? 1,
            muted: p[4] == "1"
        )
    }

    private func executeNativeOrFallbackAction(action: String, target: MediaSessionItem?, value: Double?, position: Double?) {
        if let target, target.sourceType == "native",
           ["native:applemusic", "native:spotify", "native:vlc", "native:iina", "native:quicktime"].contains(target.sessionId) {
            let app: String
            switch target.sessionId {
            case "native:applemusic": app = "Music"
            case "native:spotify": app = "Spotify"
            case "native:vlc": app = "VLC"
            case "native:iina": app = "IINA"
            default: app = "QuickTime Player"
            }
            if target.sessionId == "native:applemusic" || target.sessionId == "native:spotify" {
                let source: String?
                switch action {
                case "playpause": source = "tell application \"\(app)\" to playpause"
                case "play": source = "tell application \"\(app)\" to play"
                case "pause": source = "tell application \"\(app)\" to pause"
                case "next": source = "tell application \"\(app)\" to next track"
                case "prev": source = "tell application \"\(app)\" to previous track"
                case "seek_-10":
                    source = "tell application \"\(app)\"\nset newPos to (player position) - 10\nif newPos < 0 then set newPos to 0\nset player position to newPos\nend tell"
                case "seek_10":
                    source = "tell application \"\(app)\" to set player position to ((player position) + 10)"
                case "seek_to":
                    source = "tell application \"\(app)\" to set player position to \(max(0, position ?? 0))"
                case "setvol", "set_media_volume":
                    let volInt = Int(round(min(max((value ?? 0.5) * 100.0, 0), 100)))
                    source = "tell application \"\(app)\" to set sound volume to \(volInt)"
                case "toggle_mute":
                    source = "tell application \"\(app)\" to set sound volume to \(target.muted ? 75 : 0)"
                default:
                    source = nil
                }
                if let source {
                    _ = runAppleScript(source)
                    return
                }
            } else if target.sessionId == "native:vlc" {
                let source: String? = switch action {
                case "playpause", "play", "pause": "tell application \"VLC\" to play"
                case "next": "tell application \"VLC\" to next"
                case "prev": "tell application \"VLC\" to previous"
                case "seek_-10": "tell application \"VLC\" to step backward"
                case "seek_10": "tell application \"VLC\" to step forward"
                default: nil
                }
                if let source {
                    _ = runAppleScript(source)
                    return
                }
            }
        }

        // Handle browserTab fallback commands (OS HID media keys + optional AppleScript JS + focus tab)
        if let target, target.sourceType == "browserTab" {
            if action == "focus_tab" {
                focusBrowserTab(target: target)
                return
            }
            if action == "setvol" || action == "set_media_volume" {
                setSystemVolume(Float(value ?? 0.5))
                return
            }
            if action == "toggle_mute" {
                _ = toggleSystemMute()
                return
            }
            if executeChromiumJSCommandIfAllowed(action: action, target: target, value: value, position: position) {
                return
            }
        }

        // Fallback to standard macOS hardware HID Media Keys (works across Brave, Chrome, Safari, Edge, Firefox)
        switch action {
        case "playpause", "play", "pause":
            postHIDMediaKey(16) // NX_KEYTYPE_PLAY
        case "next":
            postHIDMediaKey(17) // NX_KEYTYPE_NEXT
        case "prev":
            postHIDMediaKey(18) // NX_KEYTYPE_PREVIOUS
        case "seek_-10":
            handleInputCommand("key Left")
        case "seek_10":
            handleInputCommand("key Right")
        case "toggle_mute":
            _ = toggleSystemMute()
        case "setvol", "set_media_volume":
            setSystemVolume(Float(value ?? 0.5))
        default:
            break
        }
    }

    private func focusBrowserTab(target: MediaSessionItem) {
        let parts = target.sessionId.components(separatedBy: ":") // browser:brand:winId:tabId
        guard parts.count >= 4 else { return }
        let appMap: [String: String] = [
            "chrome": "Google Chrome",
            "brave": "Brave Browser",
            "edge": "Microsoft Edge",
            "arc": "Arc",
            "vivaldi": "Vivaldi",
            "opera": "Opera",
            "safari": "Safari"
        ]
        guard let appName = appMap[parts[1]] else { return }
        let script = """
        tell application "\(appName)"
            activate
        end tell
        """
        _ = runAppleScript(script)
    }

    private func executeChromiumJSCommandIfAllowed(action: String, target: MediaSessionItem, value: Double?, position: Double?) -> Bool {
        let parts = target.sessionId.components(separatedBy: ":")
        guard parts.count >= 4 else { return false }
        let map: [String: (app: String, bundle: String)] = [
            "chrome": ("Google Chrome", "com.google.Chrome"),
            "brave": ("Brave Browser", "com.brave.Browser"),
            "edge": ("Microsoft Edge", "com.microsoft.edgemac"),
            "arc": ("Arc", "company.thebrowser.Browser"),
            "vivaldi": ("Vivaldi", "com.vivaldi.Vivaldi"),
            "opera": ("Opera", "com.operasoftware.Opera")
        ]
        guard let entry = map[parts[1]], shouldAttemptAppleScriptJS(bundleId: entry.bundle) else { return false }

        let js: String
        switch action {
        case "playpause":
            js = "(function(){var v=document.querySelector('video,audio');if(v){if(v.paused)v.play();else v.pause();}})()"
        case "seek_-10":
            js = "(function(){var v=document.querySelector('video,audio');if(v)v.currentTime=Math.max(0,v.currentTime-10);})()"
        case "seek_10":
            js = "(function(){var v=document.querySelector('video,audio');if(v)v.currentTime=v.currentTime+10;})()"
        case "seek_to":
            js = "(function(){var v=document.querySelector('video,audio');if(v)v.currentTime=\(max(0, position ?? 0));})()"
        case "set_media_volume":
            js = "(function(){var v=document.querySelector('video,audio');if(v){v.volume=\(min(max(value ?? 1, 0), 1));v.muted=false;}})()"
        case "toggle_mute":
            js = "(function(){var v=document.querySelector('video,audio');if(v)v.muted=!v.muted;})()"
        default:
            return false
        }

        let script = """
        tell application "\(entry.app)"
            tell tab \(parts[3]) of window id \(parts[2])
                execute javascript "\(js)"
            end tell
        end tell
        """
        var err: NSDictionary?
        NSAppleScript(source: script)?.executeAndReturnError(&err)
        if err != nil {
            mediaLock.lock()
            appleScriptJSBlockedCache[entry.bundle] = Date()
            mediaLock.unlock()
            return false
        }
        return true
    }

    private func postHIDMediaKey(_ key: Int32) {
        for state in [Int32(0xa), Int32(0xb)] {
            let flags = NSEvent.ModifierFlags(rawValue: state == 0xa ? 0xa00 : 0xb00)
            let data1 = Int((key << 16) | (state << 8))
            if let evt = NSEvent.otherEvent(
                with: .systemDefined,
                location: .zero,
                modifierFlags: flags,
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                subtype: 8,
                data1: data1,
                data2: -1
            )?.cgEvent {
                evt.post(tap: .cghidEventTap)
            }
        }
    }

    private func runAppleScript(_ source: String) -> String? {
        let targetTag: String = {
            if let q1 = source.range(of: "tell application \"")?.upperBound,
               let q2 = source[q1...].firstIndex(of: "\"") {
                return String(source[q1..<q2])
            }
            return "default"
        }()

        mediaLock.lock()
        let deniedAt = appleEventDeniedCache[targetTag]
        mediaLock.unlock()
        if let deniedAt, Date().timeIntervalSince(deniedAt) < 120 {
            return nil
        }

        var error: NSDictionary?
        guard let script = NSAppleScript(source: source) else { return nil }
        let res = script.executeAndReturnError(&error)
        if let error {
            let code = (error[NSAppleScript.errorNumber] as? Int) ?? 0
            if code == -1743 {
                mediaLock.lock()
                let firstLog = (appleEventDeniedCache[targetTag] == nil)
                appleEventDeniedCache[targetTag] = Date()
                mediaLock.unlock()
                if firstLog {
                    DispatchQueue.main.async {
                        ActivityLogger.shared.log(
                            "Automation permission denied for \(targetTag). Allow in System Settings > Privacy & Security > Automation or load browser-extension.",
                            level: .warn
                        )
                    }
                }
            }
            return nil
        }
        return res.stringValue?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: - Permissions (Screen Recording & Accessibility)

    func hasScreenRecordingPermission() -> Bool {
        CGPreflightScreenCaptureAccess()
    }

    @discardableResult
    func requestScreenRecordingPermission() -> Bool {
        CGRequestScreenCaptureAccess()
    }

    func hasAccessibilityPermission(prompt: Bool = false) -> Bool {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: prompt] as CFDictionary
        return AXIsProcessTrustedWithOptions(options)
    }

    // MARK: - Screen Frame Capture (ScreenCaptureKit)

    func captureScreenJPEG() async -> Data? {
        mediaLock.lock()
        let cached = lastScreenJPEG
        let cachedAt = lastScreenCapture
        mediaLock.unlock()
        if let cached, Date().timeIntervalSince(cachedAt) < 0.05 {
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
                mediaLock.lock()
                lastScreenJPEG = jpeg
                lastScreenCapture = Date()
                mediaLock.unlock()
                return jpeg
            }
        } catch {
            // Screen Recording permission not granted or headless
        }
        mediaLock.lock()
        let fallback = lastScreenJPEG
        mediaLock.unlock()
        return fallback
    }

    func virtualDisplayBounds() -> CGRect {
        var displayCount: UInt32 = 0
        CGGetActiveDisplayList(0, nil, &displayCount)
        guard displayCount > 0 else { return CGDisplayBounds(CGMainDisplayID()) }
        var displays = [CGDirectDisplayID](repeating: 0, count: Int(displayCount))
        CGGetActiveDisplayList(displayCount, &displays, &displayCount)
        var union = CGRect.null
        for d in displays.prefix(Int(displayCount)) {
            union = union.union(CGDisplayBounds(d))
        }
        return union.isNull ? CGDisplayBounds(CGMainDisplayID()) : union
    }

    func screenInfo() -> (originX: Int, originY: Int, width: Int, height: Int, cursorX: Int, cursorY: Int) {
        let bounds = virtualDisplayBounds()
        let loc = CGEvent(source: nil)?.location ?? .zero
        return (Int(bounds.origin.x), Int(bounds.origin.y), Int(bounds.width), Int(bounds.height), Int(loc.x), Int(loc.y))
    }

    // MARK: - Remote Mouse & Keyboard Input (UDP & HTTP /api/input)

    func handleInputCommand(_ rawCommand: String) {
        let trimmed = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let parts = trimmed.split(separator: " ", maxSplits: 2).map(String.init)
        guard let op = parts.first else { return }

        let bounds = virtualDisplayBounds()
        let currentPos = CGEvent(source: nil)?.location ?? .zero

        switch op {
        case "move":
            let dx = Double(parts.count > 1 ? parts[1] : "0") ?? 0
            let dy = Double(parts.count > 2 ? parts[2] : "0") ?? 0
            let target = CGPoint(
                x: min(max(currentPos.x + dx, bounds.minX), bounds.maxX - 1),
                y: min(max(currentPos.y + dy, bounds.minY), bounds.maxY - 1)
            )
            postMouseEvent(type: .mouseMoved, point: target, button: .left)

        case "setpos":
            let x = Double(parts.count > 1 ? parts[1] : "0") ?? 0
            let y = Double(parts.count > 2 ? parts[2] : "0") ?? 0
            postMouseEvent(type: .mouseMoved, point: CGPoint(x: x, y: y), button: .left)

        case "setpos_norm":
            let nx = min(max(Double(parts.count > 1 ? parts[1] : "0") ?? 0, 0), 65535)
            let ny = min(max(Double(parts.count > 2 ? parts[2] : "0") ?? 0, 0), 65535)
            let target = CGPoint(
                x: bounds.origin.x + (nx / 65535.0) * bounds.width,
                y: bounds.origin.y + (ny / 65535.0) * bounds.height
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

        if seq == "^{ESC}" || seq == "{CMD}" || seq == "{SUPER}" {
            // Command+Space opens Spotlight on macOS when the phone sends the Win/Cmd launcher shortcut
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: 49, keyDown: false) {
                down.flags = .maskCommand
                up.flags = .maskCommand
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
            return
        }

        let unescapedSpecials: [String: String] = [
            "{+}": "+", "{^}": "^", "{%}": "%", "{~}": "~",
            "{(}": "(", "{)}": ")", "{{}": "{", "{}}": "}"
        ]
        if let literal = unescapedSpecials[seq] {
            seq = literal
        } else {
            if seq.hasPrefix("@") { flags.insert(.maskCommand); seq.removeFirst() }
            while let first = seq.first, ["^", "%", "+", "@"].contains(first) {
                if first == "^" { flags.insert(.maskControl) }
                else if first == "%" { flags.insert(.maskAlternate) }
                else if first == "+" { flags.insert(.maskShift) }
                else if first == "@" { flags.insert(.maskCommand) }
                seq.removeFirst()
            }
        }

        let specialKeyCodes: [String: CGKeyCode] = [
            "{ESC}": 53, "{BACKSPACE}": 51, "{BS}": 51, "{TAB}": 48, "{ENTER}": 36,
            "{SPACE}": 49, "SPACE": 49, "{LEFT}": 123, "{RIGHT}": 124,
            "{DOWN}": 125, "{UP}": 126, "{DEL}": 117, "{DELETE}": 117,
            "{HOME}": 115, "{END}": 119, "{PGUP}": 116, "{PGDN}": 121
        ]

        if let code = specialKeyCodes[seq.uppercased()] {
            let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
            let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
            down?.flags = flags
            up?.flags = flags
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            return
        }

        let clean = seq.replacingOccurrences(of: "{", with: "").replacingOccurrences(of: "}", with: "")
        let utf16Units = Array(clean.utf16)
        guard !utf16Units.isEmpty else { return }

        let letterKeyCodes: [Character: CGKeyCode] = [
            "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9,
            "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17, "1": 18, "2": 19,
            "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "9": 25, "7": 26, "-": 27, "8": 28,
            "0": 29, "]": 30, "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "l": 37, "j": 38,
            "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44, "n": 45, "m": 46, ".": 47,
            "`": 50
        ]

        if !flags.isEmpty, clean.count == 1, let ch = clean.lowercased().first, let code = letterKeyCodes[ch] {
            let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)
            let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false)
            down?.flags = flags
            up?.flags = flags
            down?.post(tap: .cghidEventTap)
            up?.post(tap: .cghidEventTap)
            return
        }

        for unit in utf16Units {
            if let down = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true),
               let up = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: false) {
                var c = unit
                down.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
                up.keyboardSetUnicodeString(stringLength: 1, unicodeString: &c)
                down.flags = flags
                up.flags = flags
                down.post(tap: .cghidEventTap)
                up.post(tap: .cghidEventTap)
            }
        }
    }
}
