import SwiftUI

struct SettingsView: View {
    @ObservedObject var vm: ClipShareMacViewModel

    var body: some View {
        Form {
            Section("This Mac") {
                LabeledContent("Device Name", value: vm.discoveryManager.deviceName)
                LabeledContent("Device ID", value: vm.discoveryManager.deviceId)
                LabeledContent("HTTP / UDP Port", value: "\(vm.activePort)")
            }

            Section("Sync & Background Behaviour") {
                Toggle("Auto-sync Mac clipboard changes", isOn: $vm.autoSyncClipboard)
                Toggle("Auto-broadcast Mac screenshots", isOn: $vm.autoSyncScreenshots)
                Toggle("Keep ClipShare running in Menu Bar when closed", isOn: $vm.keepRunningInMenuBar)
                Toggle("Show native macOS notifications", isOn: $vm.notificationsEnabled)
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
        }
        .formStyle(.grouped)
        .frame(width: 500, height: 380)
    }
}
