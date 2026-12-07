import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct MainView: View {
    @ObservedObject var vm: ClipShareViewModel

    @State private var textInput = ""
    @State private var showIpDialog = false
    @State private var manualIpText = ""
    @State private var selectedPeerForFile: DevicePeer?
    @State private var photosPickerPeer: DevicePeer?
    @State private var showFileImporter = false
    @State private var previewRecord: ReceivedFileRecord?
    @State private var exportRecord: ReceivedFileRecord?
    @State private var dismissedPairInviteId: String?

    private let bgColor = Color(red: 0x05 / 255, green: 0x07 / 255, blue: 0x0D / 255)
    private let cardColor = Color(red: 0x0E / 255, green: 0x0E / 255, blue: 0x14 / 255).opacity(0.92)
    private let appleBlue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    private let statusGreen = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    private let secondaryText = Color(red: 0x86 / 255, green: 0x86 / 255, blue: 0x8B / 255)
    private let mutedText = Color(red: 0x63 / 255, green: 0x63 / 255, blue: 0x66 / 255)

    var body: some View {
        ZStack(alignment: .bottom) {
            bgColor.ignoresSafeArea()

            VStack(spacing: 14) {
                topCapsuleHeader

                Text("Keep ClipShare open to receive nearby clips. Use Paste and Send to share from iPhone.")
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .frame(maxWidth: .infinity, alignment: .leading)

                ScrollView(showsIndicators: false) {
                    VStack(spacing: 14) {
                        if vm.mediaState.hasMedia,
                           !vm.mediaState.title.isEmpty,
                           (vm.mediaState.playing || vm.mediaState.status == "Playing" || vm.mediaState.status == "Paused") {
                            mediaIslandCard
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        inputCard

                        devicesSection

                        if !vm.receivedFiles.isEmpty {
                            receivedFilesSection
                        }
                    }
                    .padding(.bottom, 24)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)

            if let toast = vm.toastMessage {
                Text(toast)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(
                        Capsule()
                            .fill(Color(red: 0x1C / 255, green: 0x1C / 255, blue: 0x24 / 255))
                            .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
                    )
                    .padding(.horizontal, 16)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .preferredColorScheme(.dark)
        .alert("ClipShare trust request", isPresented: Binding(
            get: { vm.pairingState.role == "unpaired" && vm.pairingState.incoming?.code == nil &&
                vm.pairingState.incoming != nil && vm.pairingState.incoming?.requestId != dismissedPairInviteId },
            set: { _ in }
        )) {
            Button("Trust and show code") { dismissedPairInviteId = vm.pairingState.incoming?.requestId; vm.acceptInvite() }
            Button("Decline", role: .cancel) { dismissedPairInviteId = vm.pairingState.incoming?.requestId; vm.declineInvite() }
        } message: {
            Text("\(vm.pairingState.incoming?.name ?? "A nearby device") wants to connect. Compare the code on both devices before the admin confirms.")
        }
        .alert("Connect to Device IP", isPresented: $showIpDialog) {
            TextField("192.168.1.10", text: $manualIpText)
                .keyboardType(.decimalPad)
            Button("Connect") {
                if !manualIpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    vm.addManualPeer(ip: manualIpText)
                    manualIpText = ""
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Enter the IP address of a ClipShare peer on your Wi-Fi network.")
        }
        .alert(
            "Photos Permission Required",
            isPresented: $vm.showPhotosPermissionAlert
        ) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) {
                    UIApplication.shared.open(url)
                }
            }
            Button("Keep in App Storage", role: .cancel) {}
        } message: {
            Text("The received image was safely saved in ClipShare app storage. Grant Photos permission in Settings to also save images to your Photos library.")
        }
        .alert(
            "Incoming Screenshot",
            isPresented: Binding(
                get: { vm.pendingScreenshot != nil },
                set: { if !$0 { vm.declinePendingScreenshot() } }
            )
        ) {
            Button("Accept") {
                vm.acceptPendingScreenshot(alwaysTrust: false)
            }
            if let sender = vm.pendingScreenshot?.senderName {
                Button("Always accept from \(sender)") {
                    vm.acceptPendingScreenshot(alwaysTrust: true)
                }
            }
            Button("Decline", role: .cancel) {
                vm.declinePendingScreenshot()
            }
        } message: {
            if let pending = vm.pendingScreenshot {
                Text("\(pending.senderName) wants to send \(pending.fileName).")
            }
        }
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: [.pdf, .image, .text, .data, .item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result, let peer = selectedPeerForFile {
                vm.sendFiles(urls, to: peer)
            }
            selectedPeerForFile = nil
        }
        .sheet(item: $photosPickerPeer) { peer in
            PhotosPickerSheet { results in
                photosPickerPeer = nil
                if !results.isEmpty {
                    vm.sendPickedPhotos(results, to: peer)
                }
            }
        }
        .sheet(item: $previewRecord) { record in
            FileDetailPreviewView(record: record, vm: vm)
        }
        .sheet(item: $exportRecord) { record in
            DocumentExportPicker(fileURL: DocumentStorageService.shared.fileURL(for: record)) { exported in
                if exported {
                    vm.markExportedToFiles(record)
                }
            }
        }
        .fullScreenCover(item: $vm.activeTouchpadPeer) { peer in
            TouchpadView(peer: peer)
        }
        .fullScreenCover(item: $vm.activeMirrorPeer) { peer in
            ScreenMirrorView(peer: peer)
        }
    }

    // MARK: - Top Dynamic Island Capsule Header

    private var topCapsuleHeader: some View {
        HStack(spacing: 8) {
            Circle()
                .fill(statusGreen)
                .frame(width: 8, height: 8)

            Text("ClipShare")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .tracking(-0.3)

            Text("\(vm.peers.count) connected")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(statusGreen)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(statusGreen.opacity(0.12)))

            Spacer()

            Button {
                vm.openScreenMirror()
            } label: {
                Image(systemName: "desktopcomputer")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(appleBlue)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("Mirror")

            Button {
                vm.openTouchpad()
            } label: {
                Image(systemName: "ipad.and.iphone")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("Trackpad")

            Button {
                showIpDialog = true
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("Add IP")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(
            Capsule()
                .fill(cardColor)
                .overlay(Capsule().stroke(Color.white.opacity(0.13), lineWidth: 1))
        )
    }

    // MARK: - Live Media Island Card

    private var mediaIslandCard: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(appleBlue.opacity(0.15))
                    .frame(width: 36, height: 36)
                Image(systemName: "music.note")
                    .foregroundStyle(appleBlue)
                    .font(.system(size: 16, weight: .semibold))
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(vm.mediaState.title)
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                let subtitle = !vm.mediaState.artist.isEmpty
                    ? vm.mediaState.artist
                    : (!vm.mediaState.app.isEmpty ? vm.mediaState.app : "Windows Media")
                Text(subtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 6) {
                Button { vm.controlMedia("prev") } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                }

                Button { vm.controlMedia("playpause") } label: {
                    Image(systemName: vm.mediaState.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .frame(width: 32, height: 32)
                        .background(Circle().fill(appleBlue))
                }

                Button { vm.controlMedia("next") } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 30)
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 20)
                .fill(Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x1C / 255))
                .overlay(RoundedRectangle(cornerRadius: 20).stroke(appleBlue.opacity(0.25), lineWidth: 1))
        )
    }

    // MARK: - Dynamic Island Input Card

    private var inputCard: some View {
        VStack(spacing: 8) {
            ZStack(alignment: .topLeading) {
                if textInput.isEmpty {
                    Text("Share text, links, or prompts instantly...")
                        .font(.system(size: 14))
                        .foregroundStyle(mutedText)
                        .padding(.top, 8)
                        .padding(.leading, 5)
                        .allowsHitTesting(false)
                }

                TextEditor(text: $textInput)
                    .font(.system(size: 14))
                    .foregroundStyle(Color(red: 0xF5 / 255, green: 0xF5 / 255, blue: 0xF7 / 255))
                    .scrollContentBackground(.hidden)
                    .frame(height: 96)
            }

            HStack(spacing: 8) {
                Spacer()

                Button {
                    let clip = vm.readClipboard()
                    if !clip.isEmpty {
                        textInput = clip
                    } else {
                        vm.showToast("Clipboard is empty")
                    }
                } label: {
                    Label("Paste", systemImage: "doc.on.clipboard")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(Color.white.opacity(0.10)))
                }

                Button {
                    vm.broadcastText(textInput)
                } label: {
                    Label("Send to All", systemImage: "paperplane.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(Capsule().fill(appleBlue.opacity(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1.0)))
                }
                .disabled(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 22)
                .fill(cardColor)
                .overlay(RoundedRectangle(cornerRadius: 22).stroke(Color.white.opacity(0.12), lineWidth: 1))
        )
    }

    // MARK: - Connected Devices Section

    private var devicesSection: some View {
        VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(vm.pairingState.role == "admin" ? "Admin device · private sync" :
                         vm.pairingState.role == "member" ? "Connected to admin · private sync" : "Private sync is off")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Spacer()
                }
                if vm.pairingState.role == "unpaired" {
                    Button("Make this device admin") { vm.becomeAdmin() }
                    if let invite = vm.pairingState.incoming {
                        if let code = invite.code {
                            Text("Compare code \(code) on both devices. Waiting for admin confirmation.")
                                .foregroundStyle(.white)
                        } else {
                            Text("\(invite.name) wants to connect. Trust this device?")
                                .foregroundStyle(.white)
                            HStack {
                                Button("Trust and show code") { vm.acceptInvite() }
                                Button("Decline") { vm.declineInvite() }
                            }
                        }
                    }
                } else if vm.pairingState.role == "member", let admin = vm.pairingState.adminId {
                    Button("Leave group") { vm.revokePair(admin) }
                } else {
                    Button("Remove admin role") { vm.relinquishAdmin() }
                    ForEach(vm.pairingState.outgoing, id: \.requestId) { item in
                        Text("\(item.name): \(item.code ?? "Waiting for approval")")
                            .foregroundStyle(.white)
                        if item.code != nil {
                            Button("Codes match · connect") { vm.confirmInvite(item.requestId) }
                        }
                    }
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 16).fill(cardColor))

            HStack {
                Label("Connected Devices", systemImage: "laptopcomputer.and.iphone")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button("+ Add IP") {
                    showIpDialog = true
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(appleBlue)
            }

            if vm.peers.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 38))
                        .foregroundStyle(Color(red: 0x2C / 255, green: 0x2C / 255, blue: 0x32 / 255))
                    Text("Looking for devices on your Wi-Fi...")
                        .font(.system(size: 13))
                        .foregroundStyle(mutedText)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
            } else {
                LazyVStack(spacing: 8) {
                    ForEach(vm.peers) { peer in
                        deviceTile(peer)
                    }
                }
            }
        }
    }

    private func deviceTile(_ peer: DevicePeer) -> some View {
        let isDesktop = peer.os.localizedCaseInsensitiveContains("win")
            || peer.os.localizedCaseInsensitiveContains("mac")
            || peer.os.localizedCaseInsensitiveContains("linux")

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(appleBlue.opacity(0.12))
                    .frame(width: 40, height: 40)
                Image(systemName: isDesktop ? "desktopcomputer" : "iphone")
                    .font(.system(size: 18))
                    .foregroundStyle(appleBlue)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(peer.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Text(peer.port == 52520 ? "\(peer.os.uppercased()) • \(peer.host)" : "\(peer.os.uppercased()) • \(peer.host):\(peer.port)")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)
            }

            Spacer()

            if vm.pairingState.peers.contains(where: { $0.id == peer.id }) {
            Menu {
                Button {
                    photosPickerPeer = peer
                } label: {
                    Label("Photo Library", systemImage: "photo.on.rectangle.angled")
                }

                Button {
                    selectedPeerForFile = peer
                    showFileImporter = true
                } label: {
                    Label("Files & PDFs", systemImage: "folder")
                }
            } label: {
                Image(systemName: "paperclip")
                    .font(.system(size: 16))
                    .foregroundStyle(Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xA6 / 255))
                    .frame(width: 34, height: 34)
            }
            .accessibilityLabel("Send Photo or File")

            Button {
                vm.sendText(textInput, to: peer)
            } label: {
                Text("Send")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(appleBlue))
            }
            Button("Remove") { vm.revokePair(peer.id) }
            } else if vm.pairingState.role == "admin" {
                Button("Invite") { vm.invite(peer) }
            } else {
                Text("Unpaired").foregroundStyle(secondaryText)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(cardColor)
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.10), lineWidth: 1))
        )
    }

    // MARK: - Received Files Section (Photos + PDFs / Files)

    private var receivedFilesSection: some View {
        VStack(spacing: 10) {
            HStack {
                Label("Received Files (\(vm.receivedFiles.count))", systemImage: "tray.and.arrow.down.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
            }

            LazyVStack(spacing: 8) {
                ForEach(vm.receivedFiles) { record in
                    receivedFileTile(record)
                }
            }
        }
        .padding(.top, 6)
    }

    private func receivedFileTile(_ record: ReceivedFileRecord) -> some View {
        let iconName: String
        switch record.kind {
        case .image: iconName = "photo.fill"
        case .pdf: iconName = "doc.richtext.fill"
        case .other: iconName = "doc.fill"
        }

        let sizeStr = ByteCountFormatter.string(fromByteCount: record.byteCount, countStyle: .file)

        return HStack(spacing: 12) {
            Button {
                previewRecord = record
            } label: {
                HStack(spacing: 12) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10)
                            .fill(appleBlue.opacity(0.14))
                            .frame(width: 40, height: 40)
                        Image(systemName: iconName)
                            .font(.system(size: 17))
                            .foregroundStyle(appleBlue)
                    }

                    VStack(alignment: .leading, spacing: 2) {
                        Text(record.fileName)
                            .font(.system(size: 13.5, weight: .semibold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Text("\(sizeStr) • \(record.statusMessage)")
                            .font(.system(size: 11))
                            .foregroundStyle(record.savedToPhotos || record.exportedToFiles ? statusGreen : secondaryText)
                            .lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)

            Spacer()

            if record.kind == .image && !record.savedToPhotos {
                Button {
                    vm.retrySaveToPhotos(record)
                } label: {
                    Image(systemName: "photo.badge.plus")
                        .font(.system(size: 15))
                        .foregroundStyle(appleBlue)
                        .frame(width: 32, height: 32)
                }
                .accessibilityLabel("Save to Photos")
            }

            Button {
                exportRecord = record
            } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 15))
                    .foregroundStyle(appleBlue)
                    .frame(width: 32, height: 32)
            }
            .accessibilityLabel("Save to Files")

            Button(role: .destructive) {
                vm.deleteReceivedFile(record)
            } label: {
                Image(systemName: "trash")
                    .font(.system(size: 14))
                    .foregroundStyle(Color.red.opacity(0.8))
                    .frame(width: 30, height: 30)
            }
            .accessibilityLabel("Delete File")
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(cardColor)
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(Color.white.opacity(0.10), lineWidth: 1))
        )
    }
}
