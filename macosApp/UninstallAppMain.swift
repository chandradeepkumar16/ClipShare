import AppKit
import SwiftUI

struct UninstallerCLIArgs {
    var silent = false
    var verifyOnly = false
    var autoStart = false
    var noAdmin = false
    var removeDownloads = false
    var waitPID: Int32? = nil
    var appPaths: [String] = []
    var runnerCleanupDir: String? = nil

    static func parse(_ args: [String] = CommandLine.arguments) -> UninstallerCLIArgs {
        var parsed = UninstallerCLIArgs()
        var i = 1
        while i < args.count {
            let arg = args[i]
            switch arg {
            case "--silent":
                parsed.silent = true
            case "--verify-only":
                parsed.verifyOnly = true
            case "--auto-start":
                parsed.autoStart = true
            case "--no-admin":
                parsed.noAdmin = true
            case "--remove-downloads":
                parsed.removeDownloads = true
            case "--app-path":
                if i + 1 < args.count {
                    parsed.appPaths.append(args[i + 1])
                    i += 1
                }
            case "--wait-pid":
                if i + 1 < args.count {
                    parsed.waitPID = Int32(args[i + 1])
                    i += 1
                }
            case "--runner-cleanup-dir":
                if i + 1 < args.count {
                    parsed.runnerCleanupDir = args[i + 1]
                    i += 1
                }
            default:
                break
            }
            i += 1
        }
        return parsed
    }
}

@MainActor
final class UninstallerViewModel: ObservableObject {
    enum Phase {
        case confirm
        case running
        case completed(ClipShareUninstallReport)
    }

    @Published var phase: Phase = .confirm
    @Published var progress: Double = 0.0
    @Published var statusText: String = "Ready to uninstall ClipShare."
    @Published var removeReceivedDownloads: Bool = false

    let args: UninstallerCLIArgs

    init(args: UninstallerCLIArgs) {
        self.args = args
        self.removeReceivedDownloads = args.removeDownloads
        if args.autoStart {
            startUninstall(allowAdminPrompt: !args.noAdmin)
        }
    }

    func startUninstall(allowAdminPrompt: Bool) {
        phase = .running
        progress = 0.02
        statusText = "Preparing uninstaller..."

        let options = ClipShareUninstallOptions(
            targetAppPaths: args.appPaths,
            removeReceivedDownloads: removeReceivedDownloads,
            allowAdminPrompt: allowAdminPrompt,
            waitForPID: args.waitPID,
            selfExcludedBundlePath: Bundle.main.bundlePath
        )

        DispatchQueue.global(qos: .userInitiated).async {
            let report = ClipShareMacUninstallerEngine.shared.runUninstall(options: options) { pct, msg in
                DispatchQueue.main.async {
                    self.progress = pct
                    self.statusText = msg
                }
            }
            DispatchQueue.main.async {
                self.phase = .completed(report)
            }
        }
    }

    func finishAndQuit() {
        if let dir = args.runnerCleanupDir, !dir.isEmpty {
            let escaped = dir.replacingOccurrences(of: "'", with: "'\"'\"'")
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = ["-c", "sleep 0.6 && /bin/rm -rf '\(escaped)'"]
            try? proc.run()
        }
        NSApp.terminate(nil)
    }
}

struct UninstallerRootView: View {
    @ObservedObject var vm: UninstallerViewModel

    private let accentBlue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    private let accentGreen = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    private let accentRed = Color(red: 0xFF / 255, green: 0x45 / 255, blue: 0x3A / 255)
    private let accentAmber = Color(red: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255)

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(colors: [accentRed.opacity(0.28), accentRed.opacity(0.12)], startPoint: .topLeading, endPoint: .bottomTrailing))
                        .frame(width: 44, height: 44)
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(accentRed.opacity(0.45), lineWidth: 0.8))
                    Image(systemName: "trash.fill")
                        .font(.system(size: 19, weight: .semibold))
                        .foregroundStyle(accentRed)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text("ClipShare Uninstaller")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(.white)
                    Text("Complete system cleanup for macOS")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.65))
                }
                Spacer()
            }

            Divider().overlay(Color.white.opacity(0.10))

            switch vm.phase {
            case .confirm:
                confirmView
            case .running:
                runningView
            case .completed(let report):
                completedView(report)
            }
        }
        .padding(20)
        .frame(width: 500, height: 410, alignment: .topLeading)
        .background(Color(red: 0x0D / 255, green: 0x0E / 255, blue: 0x12 / 255))
        .preferredColorScheme(.dark)
    }

    private var confirmView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("This will stop all ClipShare processes and completely remove ClipShare from your Mac:")
                .font(.system(size: 13))
                .foregroundStyle(.white.opacity(0.88))

            VStack(alignment: .leading, spacing: 6) {
                bulletRow("Quit ClipShare, the Notch overlay, HTTP/UDP & mDNS services")
                bulletRow("Unregister Login Items, LaunchAgents, LaunchDaemons & LaunchServices")
                bulletRow("Delete ClipShare.app and any installer package receipts")
                bulletRow("Delete ~/Library preferences, history, caches, logs & temp files")
                bulletRow("Preserve personal received files unless selected below")
            }
            .padding(12)
            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white.opacity(0.09), lineWidth: 0.7))

            Toggle("Also delete ClipShare Downloads folder (~/Downloads/ClipShare)", isOn: $vm.removeReceivedDownloads)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.84))

            Spacer()

            HStack {
                Button("Cancel") {
                    vm.finishAndQuit()
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button {
                    vm.startUninstall(allowAdminPrompt: !vm.args.noAdmin)
                } label: {
                    Text("Uninstall ClipShare")
                        .fontWeight(.semibold)
                }
                .buttonStyle(.borderedProminent)
                .tint(accentRed)
            }
        }
    }

    private var runningView: some View {
        VStack(alignment: .leading, spacing: 14) {
            Spacer()
            ProgressView(value: vm.progress)
                .progressViewStyle(.linear)
                .tint(accentBlue)
            Text(vm.statusText)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.white.opacity(0.9))
            Text("Please wait while ClipShare stops background services and verifies removal.")
                .font(.system(size: 11.5))
                .foregroundStyle(.white.opacity(0.55))
            Spacer()
        }
    }

    private func completedView(_ report: ClipShareUninstallReport) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 9) {
                Image(systemName: report.passed ? "checkmark.seal.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 20))
                    .foregroundStyle(report.passed ? accentGreen : accentAmber)
                VStack(alignment: .leading, spacing: 1) {
                    Text(report.passed ? "ClipShare Completely Uninstalled" : "Partial Removal — Action Needed")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.white)
                    Text(report.passed
                         ? "\(report.removedItems.count) items cleaned and verified with zero remaining processes or agents."
                         : "\(report.remainingFailures.count) remaining item(s) could not be removed automatically.")
                        .font(.system(size: 11.5))
                        .foregroundStyle(.white.opacity(0.68))
                }
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if !report.remainingFailures.isEmpty {
                        Text("Remaining Items (Permissions / Lock)")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(accentRed)
                        ForEach(report.remainingFailures, id: \.self) { item in
                            Text("• \(item)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(accentRed.opacity(0.9))
                        }
                    }

                    if !report.preservedItems.isEmpty {
                        Text("Preserved User Data")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(accentAmber)
                        ForEach(report.preservedItems, id: \.self) { item in
                            Text("• \(item)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.76))
                        }
                    }

                    Text("Removal Log")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white.opacity(0.75))
                    if report.removedItems.isEmpty && report.logs.isEmpty {
                        Text("• No ClipShare components were found on this Mac.")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(.white.opacity(0.65))
                    } else {
                        ForEach(report.logs, id: \.self) { line in
                            Text("• \(line)")
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(.white.opacity(0.68))
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.08), lineWidth: 0.7))

            HStack {
                if !report.passed {
                    Button("Retry with Admin Privileges") {
                        vm.startUninstall(allowAdminPrompt: true)
                    }
                    .buttonStyle(.bordered)
                }
                Spacer()
                Button("Close") {
                    vm.finishAndQuit()
                }
                .buttonStyle(.borderedProminent)
                .tint(report.passed ? accentGreen : accentBlue)
                .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func bulletRow(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Circle().fill(accentRed).frame(width: 5, height: 5).padding(.top, 5)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(.white.opacity(0.82))
        }
    }
}

final class UninstallerAppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow?
    let vm: UninstallerViewModel

    init(vm: UninstallerViewModel) {
        self.vm = vm
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let hosting = NSHostingController(rootView: UninstallerRootView(vm: vm))
        let win = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 500, height: 410),
            styleMask: [.titled, .closable, .miniaturizable],
            backing: .buffered,
            defer: false
        )
        win.title = "Uninstall ClipShare"
        win.contentViewController = hosting
        win.center()
        win.isReleasedWhenClosed = false
        win.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        self.window = win
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
enum UninstallClipShareAppMain {
    static func main() {
        let args = UninstallerCLIArgs.parse()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]

        if args.verifyOnly {
            let report = ClipShareMacUninstallerEngine.shared.verifyOnly(expectedRemovedApps: args.appPaths)
            if let data = try? encoder.encode(report), let str = String(data: data, encoding: .utf8) {
                print(str)
            }
            exit(report.passed ? 0 : 1)
        }

        if args.silent {
            let options = ClipShareUninstallOptions(
                targetAppPaths: args.appPaths,
                removeReceivedDownloads: args.removeDownloads,
                allowAdminPrompt: !args.noAdmin,
                waitForPID: args.waitPID,
                selfExcludedBundlePath: Bundle.main.bundlePath
            )
            let report = ClipShareMacUninstallerEngine.shared.runUninstall(options: options) { _, _ in }
            if let data = try? encoder.encode(report), let str = String(data: data, encoding: .utf8) {
                print(str)
            }
            if let dir = args.runnerCleanupDir, !dir.isEmpty {
                let escaped = dir.replacingOccurrences(of: "'", with: "'\"'\"'")
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/sh")
                proc.arguments = ["-c", "sleep 0.4 && /bin/rm -rf '\(escaped)'"]
                try? proc.run()
            }
            exit(report.passed ? 0 : 1)
        }

        let app = NSApplication.shared
        app.setActivationPolicy(.regular)
        let vm = MainActor.assumeIsolated { UninstallerViewModel(args: args) }
        let delegate = MainActor.assumeIsolated { UninstallerAppDelegate(vm: vm) }
        app.delegate = delegate
        app.run()
    }
}
