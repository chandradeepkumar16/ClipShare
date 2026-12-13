import SwiftUI

struct SettingsView: View {
    @ObservedObject var vm: ClipShareMacViewModel
    @State private var showUninstallConfirmation = false
    @State private var alsoDeleteDownloads = false

    var body: some View {
        TabView {
            generalTab
                .tabItem {
                    Label("General", systemImage: "gearshape")
                }

            syncAndNotchTab
                .tabItem {
                    Label("Notch & Sync", systemImage: "sparkles")
                }

            browserBridgeTab
                .tabItem {
                    Label("Browser Bridge", systemImage: "globe")
                }
        }
        .frame(width: 520, height: 470)
        .sheet(isPresented: $showUninstallConfirmation) {
            uninstallConfirmationSheet
        }
    }

    private var generalTab: some View {
        Form {
            Section("This Mac") {
                LabeledContent("Device Name", value: vm.discoveryManager.deviceName)
                LabeledContent("Device ID", value: vm.discoveryManager.deviceId)
                LabeledContent("HTTP / UDP Port", value: "\(vm.activePort)")
            }

            Section("Startup & Background Behaviour") {
                Toggle("Launch ClipShare at login", isOn: $vm.launchAtLogin)
                Toggle("Keep ClipShare running in Menu Bar when closed", isOn: $vm.keepRunningInMenuBar)
                Toggle("Show native macOS notifications", isOn: $vm.notificationsEnabled)
            }

            Section("Remote Control & Screen Mirroring Permissions") {
                HStack {
                    Label(
                        vm.hasScreenRecordingAccess ? "Screen Recording Granted" : "Screen Recording Needed",
                        systemImage: vm.hasScreenRecordingAccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(vm.hasScreenRecordingAccess ? .green : .orange)
                    Spacer()
                    if !vm.hasScreenRecordingAccess {
                        Button("Grant") { vm.requestScreenRecordingAccess() }
                    }
                }
                HStack {
                    Label(
                        vm.hasAccessibilityAccess ? "Accessibility Input Granted" : "Accessibility Input Needed",
                        systemImage: vm.hasAccessibilityAccess ? "checkmark.circle.fill" : "exclamationmark.triangle.fill"
                    )
                    .foregroundStyle(vm.hasAccessibilityAccess ? .green : .orange)
                    Spacer()
                    if !vm.hasAccessibilityAccess {
                        Button("Grant") { vm.requestAccessibilityAccess() }
                    }
                }
                Button("Refresh Permission Status") { vm.refreshPermissionStates() }
                    .font(.caption)
            }

            Section("Received Files Storage") {
                Text(vm.downloadFolderPath)
                    .font(.caption.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)

                HStack {
                    Button("Choose Folder...") {
                        vm.chooseDownloadFolder()
                    }
                    Button("Open in Finder") {
                        vm.openDownloadFolderInFinder()
                    }
                    Button("Reset Default") {
                        vm.resetDownloadFolder()
                    }
                }
            }

            Section("Uninstall ClipShare") {
                Text("Completely removes ClipShare.app, background services, startup entries, preferences, caches, logs, and installer receipts.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Uninstall ClipShare...", role: .destructive) {
                        alsoDeleteDownloads = false
                        showUninstallConfirmation = true
                    }
                    Spacer()
                }
            }
        }
        .formStyle(.grouped)
    }

    private var syncAndNotchTab: some View {
        Form {
            Section("Notch Overlay") {
                Toggle("Show MacBook hardware notch overlay", isOn: $vm.alwaysShowNotch)
                Picker("When using full-screen apps", selection: $vm.fullScreenNotchBehavior) {
                    ForEach(FullScreenNotchBehavior.allCases) { mode in
                        Text(mode.label).tag(mode)
                    }
                }
            }

            Section("Automatic Sync") {
                Toggle("Auto-sync Mac clipboard changes", isOn: $vm.autoSyncClipboard)
                Toggle("Auto-broadcast Mac screenshots", isOn: $vm.autoSyncScreenshots)
            }
        }
        .formStyle(.grouped)
    }

    private var browserBridgeTab: some View {
        Form {
            Section("Browser Media Bridge (Chrome, Brave, Edge, Firefox)") {
                Text("Enables live browser tab artwork, timeline scrubbing, mute, and multi-tab session switching.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    Button("Connect Running Browser") {
                        vm.requestAndConnectBrowser()
                    }
                    Button("Open Extension Folder") {
                        vm.openBrowserExtensionFolder()
                    }
                }
                Text("Load unpacked in chrome://extensions or brave://extensions (no reload needed).")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var uninstallConfirmationSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.red)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Uninstall ClipShare?")
                        .font(.headline)
                    Text("ClipShare will close and launch the dedicated macOS uninstaller.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                Text("The following items will be stopped and permanently deleted:")
                    .font(.caption.weight(.semibold))
                Text("• ClipShare.app and all background network/notch services")
                    .font(.caption)
                Text("• Login items, LaunchAgents, LaunchDaemons & LaunchServices registration")
                    .font(.caption)
                Text("• Preferences, clipboard/transfer history, caches, logs & temp staging files")
                    .font(.caption)
                Text("• Personal files in Downloads or custom folders are preserved unless checked below")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(10)
            .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))

            Toggle("Also delete received files in ~/Downloads/ClipShare", isOn: $alsoDeleteDownloads)
                .font(.caption)

            HStack {
                Button("Cancel") {
                    showUninstallConfirmation = false
                }
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Quit & Uninstall", role: .destructive) {
                    showUninstallConfirmation = false
                    vm.uninstallClipShare(removeReceivedDownloads: alsoDeleteDownloads)
                }
                .buttonStyle(.borderedProminent)
                .tint(.red)
            }
        }
        .padding(20)
        .frame(width: 440)
    }
}
