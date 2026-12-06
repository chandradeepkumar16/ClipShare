import AppKit
import Foundation
#if canImport(ServiceManagement)
import ServiceManagement
#endif

struct ClipShareUninstallOptions: Sendable {
    var targetAppPaths: [String] = []
    var removeReceivedDownloads: Bool = false
    var allowAdminPrompt: Bool = true
    var waitForPID: Int32? = nil
    var selfExcludedBundlePath: String? = nil

    init(
        targetAppPaths: [String] = [],
        removeReceivedDownloads: Bool = false,
        allowAdminPrompt: Bool = true,
        waitForPID: Int32? = nil,
        selfExcludedBundlePath: String? = nil
    ) {
        self.targetAppPaths = targetAppPaths
        self.removeReceivedDownloads = removeReceivedDownloads
        self.allowAdminPrompt = allowAdminPrompt
        self.waitForPID = waitForPID
        self.selfExcludedBundlePath = selfExcludedBundlePath
    }
}

struct ClipShareUninstallReport: Codable, Sendable {
    let passed: Bool
    let timestampISO: String
    let removedItems: [String]
    let preservedItems: [String]
    let remainingFailures: [String]
    let logs: [String]
}

final class ClipShareMacUninstallerEngine: @unchecked Sendable {
    static let shared = ClipShareMacUninstallerEngine()

    static let mainBundleID = "com.clipshare.macos"
    static let uninstallerBundleID = "com.clipshare.macos.uninstaller"
    static let pkgPrefix = "com.clipshare."

    private let fm = FileManager.default

    private init() {}

    // MARK: - Canonical ClipShare Paths & Identifiers

    func standardAppCandidates(explicitTargets: [String], selfExcludedPath: String?) -> [String] {
        let home = fm.homeDirectoryForCurrentUser.path
        var raw: [String] = explicitTargets + [
            "/Applications/ClipShare.app",
            "\(home)/Applications/ClipShare.app"
        ]

        // Include any currently running main ClipShare.app path
        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.mainBundleID) {
            if let path = app.bundleURL?.path, !path.isEmpty {
                raw.append(path)
            }
        }

        let excludedStd = selfExcludedPath.map { URL(fileURLWithPath: $0).standardizedFileURL.path }
        var seen = Set<String>()
        var result: [String] = []
        for candidate in raw where !candidate.isEmpty {
            let std = URL(fileURLWithPath: candidate).standardizedFileURL.path
            guard std.hasSuffix("/ClipShare.app") || std == "/Applications/ClipShare.app" else { continue }
            if let excludedStd, std == excludedStd { continue }
            if !seen.contains(std) {
                seen.insert(std)
                result.append(std)
            }
        }
        return result
    }

    func userDataPaths() -> [String] {
        let home = fm.homeDirectoryForCurrentUser.path
        let lib = "\(home)/Library"
        var paths = [
            "\(lib)/Application Support/ClipShare",
            "\(lib)/Application Support/\(Self.mainBundleID)",
            "\(lib)/Preferences/\(Self.mainBundleID).plist",
            "\(lib)/Caches/\(Self.mainBundleID)",
            "\(lib)/HTTPStorages/\(Self.mainBundleID)",
            "\(lib)/HTTPStorages/\(Self.mainBundleID).binarycookies",
            "\(lib)/Saved Application State/\(Self.mainBundleID).savedState",
            "\(lib)/Logs/ClipShare",
            "\(lib)/Logs/\(Self.mainBundleID)",
            "\(lib)/Containers/\(Self.mainBundleID)",
            "\(lib)/WebKit/\(Self.mainBundleID)",
            "\(home)/.clipshare_id",
            "\(home)/.clipshare_trusted.json",
            "\(home)/.clipshare_transfers.json",
            "\(home)/.clipshare_ss_state.json"
        ]

        // Preferences matching com.clipshare.macos.*
        let prefsDir = "\(lib)/Preferences"
        if let items = try? fm.contentsOfDirectory(atPath: prefsDir) {
            for item in items where item.hasPrefix(Self.mainBundleID) && item.hasSuffix(".plist") {
                let p = "\(prefsDir)/\(item)"
                if !paths.contains(p) { paths.append(p) }
            }
        }

        // Group Containers referencing com.clipshare
        let gcDir = "\(lib)/Group Containers"
        if let items = try? fm.contentsOfDirectory(atPath: gcDir) {
            for item in items where item.lowercased().contains("com.clipshare") {
                paths.append("\(gcDir)/\(item)")
            }
        }

        return paths
    }

    func userLaunchAgentPlists() -> [String] {
        let dir = fm.homeDirectoryForCurrentUser.appendingPathComponent("Library/LaunchAgents").path
        guard let items = try? fm.contentsOfDirectory(atPath: dir) else { return [] }
        return items
            .filter { $0.lowercased().hasPrefix("com.clipshare") && $0.hasSuffix(".plist") }
            .map { "\(dir)/\($0)" }
    }

    func systemLevelPaths() -> [String] {
        var list = [
            "/Library/Application Support/ClipShare",
            "/Library/Preferences/\(Self.mainBundleID).plist",
            "/Library/Logs/ClipShare"
        ]
        for dir in ["/Library/LaunchAgents", "/Library/LaunchDaemons"] {
            if let items = try? fm.contentsOfDirectory(atPath: dir) {
                for item in items where item.lowercased().hasPrefix("com.clipshare") && item.hasSuffix(".plist") {
                    list.append("\(dir)/\(item)")
                }
            }
        }
        return list
    }

    func temporaryClipSharePaths(excludingStagingPath: String? = nil) -> [String] {
        let tmp = NSTemporaryDirectory()
        var found: [String] = []
        let known = [
            "\(tmp)/ClipShareMacStaging",
            "\(tmp)/ClipSharePendingScreenshots"
        ]
        for p in known {
            let std = URL(fileURLWithPath: p).standardizedFileURL.path
            if fm.fileExists(atPath: std) { found.append(std) }
        }
        if let items = try? fm.contentsOfDirectory(atPath: tmp) {
            for item in items {
                let lower = item.lowercased()
                if lower.hasPrefix("clipshare_") || lower.hasPrefix("clipsharemac") {
                    let full = URL(fileURLWithPath: tmp).appendingPathComponent(item).standardizedFileURL.path
                    if let excludingStagingPath,
                       full == URL(fileURLWithPath: excludingStagingPath).standardizedFileURL.path {
                        continue
                    }
                    if !found.contains(full) { found.append(full) }
                }
            }
        }
        return found
    }

    // MARK: - Detach Uninstaller from Running ClipShare.app

    /// Launches an isolated external copy of Uninstall ClipShare.app in NSTemporaryDirectory so the main
    /// app bundle is never deleted while its own executable is mapped into memory.
    @MainActor
    static func launchDetachedFromMainApp(removeReceivedDownloads: Bool) -> Bool {
        let fm = FileManager.default
        let mainBundlePath = Bundle.main.bundlePath
        let myPID = ProcessInfo.processInfo.processIdentifier

        var sourceCandidates: [URL] = []
        if let resURL = Bundle.main.resourceURL {
            sourceCandidates.append(resURL.appendingPathComponent("Uninstall ClipShare.app", isDirectory: true))
        }
        let parentDir = Bundle.main.bundleURL.deletingLastPathComponent()
        sourceCandidates.append(parentDir.appendingPathComponent("Uninstall ClipShare.app", isDirectory: true))

        let sourceUninstaller = sourceCandidates.first(where: { fm.fileExists(atPath: $0.path) })

        if let sourceUninstaller {
            let runnerDir = fm.temporaryDirectory.appendingPathComponent("ClipShareUninstallerRunner-\(UUID().uuidString)", isDirectory: true)
            let stagedUninstaller = runnerDir.appendingPathComponent("Uninstall ClipShare.app", isDirectory: true)

            do {
                try fm.createDirectory(at: runnerDir, withIntermediateDirectories: true)
                try fm.copyItem(at: sourceUninstaller, to: stagedUninstaller)
                let execURL = stagedUninstaller.appendingPathComponent("Contents/MacOS/UninstallClipShare")
                let proc = Process()
                proc.executableURL = execURL
                var args = [
                    "--app-path", mainBundlePath,
                    "--wait-pid", String(myPID),
                    "--auto-start",
                    "--runner-cleanup-dir", runnerDir.path
                ]
                if removeReceivedDownloads {
                    args.append("--remove-downloads")
                }
                proc.arguments = args
                try proc.run()
                return true
            } catch {
                // Fall through to detached script fallback below
            }
        }

        return launchDetachedScriptFallback(
            mainBundlePath: mainBundlePath,
            waitPID: myPID,
            removeReceivedDownloads: removeReceivedDownloads
        )
    }

    private static func launchDetachedScriptFallback(
        mainBundlePath: String,
        waitPID: Int32,
        removeReceivedDownloads: Bool
    ) -> Bool {
        let fm = FileManager.default
        let scriptURL = fm.temporaryDirectory.appendingPathComponent("clipshare_uninstall_runner_\(UUID().uuidString).sh")
        let rmDownloadsLine = removeReceivedDownloads ? "/bin/rm -rf \"$HOME/Downloads/ClipShare\"" : "# Preserved $HOME/Downloads/ClipShare"
        let escApp = mainBundlePath.replacingOccurrences(of: "'", with: "'\"'\"'")

        let script = """
        #!/bin/bash
        for _ in $(seq 1 40); do
          if ! kill -0 \(waitPID) 2>/dev/null; then break; fi
          sleep 0.1
        done
        killall -TERM ClipShare 2>/dev/null || true
        UID_VAL=$(id -u)
        for lbl in $(launchctl list | awk '$3 ~ /^com\\.clipshare\\./ {print $3}'); do
          launchctl bootout "gui/$UID_VAL/$lbl" 2>/dev/null || true
        done
        for plist in "$HOME"/Library/LaunchAgents/com.clipshare*.plist; do
          [ -e "$plist" ] || continue
          launchctl bootout "gui/$UID_VAL" "$plist" 2>/dev/null || launchctl unload -w "$plist" 2>/dev/null || true
          rm -f "$plist" 2>/dev/null || true
        done
        osascript -e 'tell application "System Events" to delete (every login item whose name is "ClipShare")' 2>/dev/null || true
        rm -rf '\(escApp)' /Applications/ClipShare.app "$HOME/Applications/ClipShare.app" 2>/dev/null || true
        defaults delete com.clipshare.macos 2>/dev/null || true
        rm -rf "$HOME/Library/Application Support/ClipShare" "$HOME/Library/Application Support/com.clipshare.macos" "$HOME/Library/Preferences/com.clipshare.macos"*.plist "$HOME/Library/Caches/com.clipshare.macos" "$HOME/Library/HTTPStorages/com.clipshare.macos"* "$HOME/Library/Saved Application State/com.clipshare.macos.savedState" "$HOME/Library/Logs/ClipShare" "$HOME/Library/Logs/com.clipshare.macos" "$HOME/Library/Containers/com.clipshare.macos" "$HOME/Library/WebKit/com.clipshare.macos" "$HOME/.clipshare_id" "$HOME/.clipshare_trusted.json" "$HOME/.clipshare_transfers.json" "$HOME/.clipshare_ss_state.json" 2>/dev/null || true
        \(rmDownloadsLine)
        if [ -e '/Applications/ClipShare.app' ] || [ -e '\(escApp)' ] || pkgutil --pkgs | grep -qi '^com\\.clipshare\\.'; then
          osascript -e 'do shell script "rm -rf \\"/Applications/ClipShare.app\\" \\"\(escApp)\\" /Library/Application\\\\ Support/ClipShare /Library/Preferences/com.clipshare.macos.plist /Library/Logs/ClipShare /Library/LaunchAgents/com.clipshare*.plist /Library/LaunchDaemons/com.clipshare*.plist; for p in $(pkgutil --pkgs | grep -i ^com\\\\.clipshare\\\\.); do pkgutil --forget \\"$p\\"; done" with administrator privileges' 2>/dev/null || true
        fi
        if [ ! -e '/Applications/ClipShare.app' ] && [ ! -e '\(escApp)' ]; then
          osascript -e 'display dialog "ClipShare has been completely uninstalled from this Mac." buttons {"OK"} default button "OK" with title "Uninstall ClipShare"' 2>/dev/null || true
        else
          osascript -e 'display dialog "Some ClipShare files could not be removed automatically. Please check /Applications or permissions." buttons {"OK"} default button "OK" with icon caution with title "Uninstall ClipShare"' 2>/dev/null || true
        fi
        rm -f "$0"
        """
        do {
            try script.write(to: scriptURL, atomically: true, encoding: .utf8)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/bash")
            proc.arguments = [scriptURL.path]
            try proc.run()
            return true
        } catch {
            return false
        }
    }

    // MARK: - Complete 8-Step Uninstallation + Verification

    func runUninstall(
        options: ClipShareUninstallOptions,
        onProgress: @escaping @Sendable (_ progress: Double, _ status: String) -> Void
    ) -> ClipShareUninstallReport {
        var logs: [String] = []
        var removed: [String] = []
        var preserved: [String] = []
        var adminCommands: [String] = []

        func log(_ msg: String) {
            logs.append(msg)
        }

        // Wait for invoking ClipShare.app process to finish shutting down if requested
        if let waitPID = options.waitForPID, waitPID > 0 {
            onProgress(0.05, "Waiting for ClipShare to close...")
            let deadline = Date().addingTimeInterval(4.0)
            while Date() < deadline && isProcessAlive(waitPID) {
                Thread.sleep(forTimeInterval: 0.1)
            }
        }

        // Step 1: Disable Login Items, LaunchAgents & LaunchDaemons FIRST so nothing relaunches
        onProgress(0.14, "Disabling startup items & background launch agents...")
        #if canImport(ServiceManagement)
        if #available(macOS 13.0, *) {
            if Bundle.main.bundleIdentifier == Self.mainBundleID {
                try? SMAppService.mainApp.unregister()
                log("Unregistered SMAppService mainApp login item (if active).")
            }
        }
        #endif

        removeAppleScriptLoginItem(log: log)

        let uid = getuid()
        let activeLabels = activeClipShareLaunchdLabels()
        for label in activeLabels {
            _ = shellOut("/bin/launchctl", ["bootout", "gui/\(uid)/\(label)"])
            log("Booted out launchd job gui/\(uid)/\(label)")
        }

        for plist in userLaunchAgentPlists() {
            _ = shellOut("/bin/launchctl", ["bootout", "gui/\(uid)", plist])
            _ = shellOut("/bin/launchctl", ["unload", "-w", plist])
            removePath(plist, removed: &removed, adminFallback: &adminCommands, log: log)
        }

        // Step 2: Terminate all running ClipShare processes safely (scoped strictly to ClipShare)
        onProgress(0.28, "Stopping ClipShare processes & background services...")
        stopClipShareProcesses(log: log)

        // Step 3: Unregister from LaunchServices & Remove ClipShare.app bundles
        onProgress(0.45, "Removing ClipShare application bundles...")
        let appTargets = standardAppCandidates(
            explicitTargets: options.targetAppPaths,
            selfExcludedPath: options.selfExcludedBundlePath
        )
        let lsregisterPath = "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister"
        for appPath in appTargets {
            if fm.fileExists(atPath: appPath) {
                if fm.fileExists(atPath: lsregisterPath) {
                    _ = shellOut(lsregisterPath, ["-u", appPath])
                }
                removePath(appPath, removed: &removed, adminFallback: &adminCommands, log: log)
            }
        }

        // Step 4: Clean user Preferences, Application Support, Caches, Logs, Saved State, Temp & dotfiles
        onProgress(0.62, "Cleaning preferences, caches, logs & temporary files...")
        UserDefaults.standard.removePersistentDomain(forName: Self.mainBundleID)
        UserDefaults.standard.synchronize()
        _ = shellOut("/usr/bin/defaults", ["delete", Self.mainBundleID])

        for path in userDataPaths() {
            if fm.fileExists(atPath: path) {
                removePath(path, removed: &removed, adminFallback: &adminCommands, log: log)
            }
        }

        for tmpPath in temporaryClipSharePaths(excludingStagingPath: options.selfExcludedBundlePath.map { URL(fileURLWithPath: $0).deletingLastPathComponent().path }) {
            removePath(tmpPath, removed: &removed, adminFallback: &adminCommands, log: log)
        }

        // Received Downloads folder handling (privacy-safe default: preserve unless user explicitly opted in)
        let downloadsClipShare = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/ClipShare").path
        if fm.fileExists(atPath: downloadsClipShare) {
            if options.removeReceivedDownloads {
                removePath(downloadsClipShare, removed: &removed, adminFallback: &adminCommands, log: log)
            } else {
                preserved.append(downloadsClipShare)
                log("Preserved user received files folder: \(downloadsClipShare)")
            }
        }

        // Step 5: Queue system-level paths (/Library/...) & PKG receipts
        onProgress(0.76, "Checking system launch agents, daemons & package receipts...")
        for sysPath in systemLevelPaths() where fm.fileExists(atPath: sysPath) {
            if sysPath.contains("/LaunchAgents/") || sysPath.contains("/LaunchDaemons/") {
                adminCommands.append("/bin/launchctl bootout system '\(shellEscape(sysPath))' 2>/dev/null || /bin/launchctl unload -w '\(shellEscape(sysPath))' 2>/dev/null || true")
            }
            removePath(sysPath, removed: &removed, adminFallback: &adminCommands, log: log)
        }

        let pkgReceipts = installedClipSharePackages()
        for pkgID in pkgReceipts {
            adminCommands.append("/usr/sbin/pkgutil --forget '\(shellEscape(pkgID))'")
        }

        // Step 6: Execute privileged cleanup batch cleanly via macOS Authorization dialog if needed
        if !adminCommands.isEmpty {
            if options.allowAdminPrompt {
                onProgress(0.84, "Requesting administrator permission for system cleanup...")
                let combined = adminCommands.joined(separator: " && ")
                let (ok, errText) = runPrivilegedShell(combined)
                if ok {
                    log("Elevated cleanup completed successfully.")
                    removed.append(contentsOf: pkgReceipts.map { "pkg-receipt:\($0)" })
                } else {
                    log("Elevated cleanup cancelled or failed: \(errText)")
                }
            } else {
                log("Skipped administrator prompt (--no-admin); system-owned targets deferred.")
            }
        }

        // Step 7: Post-Uninstallation Verification
        onProgress(0.94, "Verifying complete removal...")
        let failures = verifyRemainingComponents(
            expectedRemovedApps: appTargets,
            removeReceivedDownloads: options.removeReceivedDownloads
        )

        onProgress(1.0, failures.isEmpty ? "ClipShare completely uninstalled." : "Uninstallation finished with remaining items.")
        return ClipShareUninstallReport(
            passed: failures.isEmpty,
            timestampISO: ISO8601DateFormatter().string(from: Date()),
            removedItems: Array(Set(removed)).sorted(),
            preservedItems: preserved,
            remainingFailures: failures,
            logs: logs
        )
    }

    func verifyOnly(expectedRemovedApps: [String] = []) -> ClipShareUninstallReport {
        let targets = standardAppCandidates(explicitTargets: expectedRemovedApps, selfExcludedPath: nil)
        let failures = verifyRemainingComponents(expectedRemovedApps: targets, removeReceivedDownloads: false)
        var preserved: [String] = []
        let downloadsClipShare = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/ClipShare").path
        if fm.fileExists(atPath: downloadsClipShare) {
            preserved.append(downloadsClipShare)
        }
        return ClipShareUninstallReport(
            passed: failures.isEmpty,
            timestampISO: ISO8601DateFormatter().string(from: Date()),
            removedItems: [],
            preservedItems: preserved,
            remainingFailures: failures,
            logs: []
        )
    }

    // MARK: - Verification Internals

    private func verifyRemainingComponents(expectedRemovedApps: [String], removeReceivedDownloads: Bool) -> [String] {
        var remaining: [String] = []

        for pid in findClipSharePIDs() {
            remaining.append("Running process PID \(pid)")
        }

        for label in activeClipShareLaunchdLabels() {
            remaining.append("Registered launchd service: \(label)")
        }

        for plist in userLaunchAgentPlists() {
            remaining.append("User LaunchAgent file: \(plist)")
        }

        for appPath in expectedRemovedApps where fm.fileExists(atPath: appPath) {
            remaining.append("Installed app bundle: \(appPath)")
        }

        for path in userDataPaths() where fm.fileExists(atPath: path) {
            remaining.append("User data file/folder: \(path)")
        }

        for sysPath in systemLevelPaths() where fm.fileExists(atPath: sysPath) {
            remaining.append("System file/folder: \(sysPath)")
        }

        for pkgID in installedClipSharePackages() {
            remaining.append("Installer PKG receipt: \(pkgID)")
        }

        if removeReceivedDownloads {
            let downloadsClipShare = fm.homeDirectoryForCurrentUser.appendingPathComponent("Downloads/ClipShare").path
            if fm.fileExists(atPath: downloadsClipShare) {
                remaining.append("Received files folder: \(downloadsClipShare)")
            }
        }

        // Verify defaults domain cleared
        let defOut = shellOut("/usr/bin/defaults", ["read", Self.mainBundleID])
        if defOut.status == 0 && !defOut.output.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            remaining.append("UserDefaults domain: \(Self.mainBundleID)")
        }

        return remaining
    }

    // MARK: - Process Management (Strictly Scoped to ClipShare)

    func findClipSharePIDs() -> [Int32] {
        let myPID = ProcessInfo.processInfo.processIdentifier
        let myPPID = getppid()
        var pids = Set<Int32>()

        for app in NSRunningApplication.runningApplications(withBundleIdentifier: Self.mainBundleID) {
            let p = app.processIdentifier
            if p > 0 && p != myPID && p != myPPID {
                pids.insert(p)
            }
        }

        // Inspect exact binary path via ps -axo pid=,command= so we never kill unrelated apps
        let ps = shellOut("/bin/ps", ["-axo", "pid=,command="])
        for line in ps.output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard let spaceIdx = trimmed.firstIndex(where: { $0.isWhitespace }) else { continue }
            let pidStr = String(trimmed[..<spaceIdx])
            let cmd = String(trimmed[spaceIdx...]).trimmingCharacters(in: .whitespaces)
            guard let pid = Int32(pidStr), pid > 0, pid != myPID, pid != myPPID else { continue }
            // Strictly match ClipShare.app main binary (NOT UninstallClipShare or editors/shells)
            if cmd.contains("/ClipShare.app/Contents/MacOS/ClipShare") && !cmd.contains("UninstallClipShare") {
                pids.insert(pid)
            }
        }

        return Array(pids).sorted()
    }

    private func stopClipShareProcesses(log: (String) -> Void) {
        let myPID = ProcessInfo.processInfo.processIdentifier

        // Ask NSRunningApplication cleanly first
        let runningApps = NSRunningApplication.runningApplications(withBundleIdentifier: Self.mainBundleID)
            .filter { $0.processIdentifier != myPID }
        for app in runningApps {
            app.terminate()
            log("Sent graceful terminate to \(app.localizedName ?? "ClipShare") (PID \(app.processIdentifier))")
        }

        let gracefulDeadline = Date().addingTimeInterval(2.5)
        while Date() < gracefulDeadline && !findClipSharePIDs().isEmpty {
            Thread.sleep(forTimeInterval: 0.1)
        }

        let afterGraceful = findClipSharePIDs()
        if !afterGraceful.isEmpty {
            for pid in afterGraceful {
                kill(pid, SIGTERM)
                log("Sent SIGTERM to PID \(pid)")
            }
            let termDeadline = Date().addingTimeInterval(1.5)
            while Date() < termDeadline && !findClipSharePIDs().isEmpty {
                Thread.sleep(forTimeInterval: 0.1)
            }
        }

        let stubborn = findClipSharePIDs()
        if !stubborn.isEmpty {
            for pid in stubborn {
                kill(pid, SIGKILL)
                log("Sent SIGKILL to PID \(pid)")
            }
            Thread.sleep(forTimeInterval: 0.4)
        }
    }

    private func isProcessAlive(_ pid: Int32) -> Bool {
        kill(pid, 0) == 0 || errno == EPERM
    }

    // MARK: - Launchd, Login Items, Packages & File Deletion Helpers

    private func activeClipShareLaunchdLabels() -> [String] {
        let list = shellOut("/bin/launchctl", ["list"])
        var labels: [String] = []
        for line in list.output.split(separator: "\n") {
            let cols = line.split(whereSeparator: { $0.isWhitespace })
            guard cols.count >= 3 else { continue }
            let label = String(cols[2])
            if label.lowercased().hasPrefix("com.clipshare.") && !label.lowercased().contains("uninstaller") {
                labels.append(label)
            }
        }
        return labels
    }

    private func installedClipSharePackages() -> [String] {
        let out = shellOut("/usr/sbin/pkgutil", ["--pkgs"])
        guard out.status == 0 else { return [] }
        return out.output
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.lowercased().hasPrefix(Self.pkgPrefix) }
    }

    private func removeAppleScriptLoginItem(log: (String) -> Void) {
        let script = """
        tell application "System Events"
            if exists login item "ClipShare" then
                delete every login item whose name is "ClipShare"
            end if
        end tell
        """
        _ = shellOut("/usr/bin/osascript", ["-e", script])
        log("Checked & removed legacy System Events Login Item (if present).")
    }

    private func removePath(
        _ path: String,
        removed: inout [String],
        adminFallback: inout [String],
        log: (String) -> Void
    ) {
        guard fm.fileExists(atPath: path) else { return }
        do {
            try fm.removeItem(atPath: path)
            removed.append(path)
            log("Removed: \(path)")
        } catch {
            // Clear immutable flags if locked, retry user-level remove, otherwise escalate cleanly
            _ = shellOut("/usr/bin/chflags", ["-R", "nouchg,noschg", path])
            do {
                try fm.removeItem(atPath: path)
                removed.append(path)
                log("Removed after unlocking flags: \(path)")
            } catch {
                adminFallback.append("/usr/bin/chflags -R nouchg,noschg '\(shellEscape(path))' 2>/dev/null || true; /bin/rm -rf '\(shellEscape(path))'")
                log("Queued for administrator removal: \(path) (\(error.localizedDescription))")
            }
        }
    }

    private func runPrivilegedShell(_ command: String) -> (Bool, String) {
        let escapedForAppleScript = command
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escapedForAppleScript)\" with administrator privileges"
        let res = shellOut("/usr/bin/osascript", ["-e", appleScript])
        return (res.status == 0, res.output)
    }

    private func shellEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "'", with: "'\"'\"'")
    }

    @discardableResult
    private func shellOut(_ launchPath: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: launchPath)
        proc.arguments = arguments
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = pipe
        do {
            try proc.run()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            proc.waitUntilExit()
            return (proc.terminationStatus, String(data: data, encoding: .utf8) ?? "")
        } catch {
            return (-1, error.localizedDescription)
        }
    }
}
