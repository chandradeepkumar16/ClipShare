import SwiftUI

struct MenuBarPopoverView: View {
    @ObservedObject var vm: ClipShareMacViewModel
    let onOpenMainWindow: () -> Void

    @State private var quickText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Circle()
                    .fill(Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255))
                    .frame(width: 8, height: 8)
                Text("ClipShare")
                    .font(.headline)
                Spacer()
                Text("\(vm.peers.count) connected")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255))
            }

            HStack(spacing: 6) {
                TextField("Quick send text...", text: $quickText)
                    .textFieldStyle(.roundedBorder)
                Button("Send") {
                    vm.broadcastText(quickText)
                    quickText = ""
                }
                .disabled(quickText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.peers.isEmpty)
            }

            if !vm.peers.isEmpty {
                Divider()
                Text("Connected Devices")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(vm.peers) { peer in
                    HStack {
                        Image(systemName: peer.os.localizedCaseInsensitiveContains("win") ? "desktopcomputer" : "iphone")
                            .foregroundStyle(Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255))
                        VStack(alignment: .leading, spacing: 1) {
                            Text(peer.name).font(.subheadline.weight(.medium))
                            Text("\(peer.os.uppercased()) • \(peer.host)").font(.caption2).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Send File") {
                            vm.pickAndSendFiles(to: peer)
                        }
                        .controlSize(.small)
                    }
                }
            }

            Divider()

            HStack {
                Button("Open Dashboard") {
                    onOpenMainWindow()
                }
                .buttonStyle(.borderedProminent)

                Button("Scan") {
                    vm.discoveryManager.triggerImmediateScan()
                }

                Spacer()

                Button("Quit") {
                    vm.stopAllServices()
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(14)
        .frame(width: 340)
    }
}
