import PhotosUI
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct MainView: View {
    @ObservedObject var vm: ClipShareViewModel

    private enum MainAlertItem: Identifiable {
        case pairInvite(requestId: String, name: String)
        case photosPermission
        case incomingScreenshot(PendingScreenshot)

        var id: String {
            switch self {
            case .pairInvite(let requestId, _): return "pair_\(requestId)"
            case .photosPermission: return "photos"
            case .incomingScreenshot(let p): return "shot_\(p.id.uuidString)"
            }
        }
    }

    @State private var textInput = ""
    @State private var showIpDialog = false
    @State private var manualIpText = ""
    @State private var selectedPeerForFile: DevicePeer?
    @State private var selectedMemberForFile: GroupDeviceInfo?
    @State private var photosPickerPeer: DevicePeer?
    @State private var photosPickerMember: GroupDeviceInfo?
    @State private var showFileImporter = false
    @State private var showMemberFileImporter = false
    @State private var previewRecord: ReceivedFileRecord?
    @State private var exportRecord: ReceivedFileRecord?
    @State private var dismissedPairInviteId: String?
    @State private var showSettingsSheet = false
    @State private var showHistoryExpanded = true
    @State private var showNotificationsExpanded = true

    private let bgColor = Color(red: 0x05 / 255, green: 0x07 / 255, blue: 0x0D / 255)
    private let cardColor = Color(red: 0x0E / 255, green: 0x0E / 255, blue: 0x14 / 255).opacity(0.92)
    private let appleBlue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    private let statusGreen = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    private let secondaryText = Color(red: 0x86 / 255, green: 0x86 / 255, blue: 0x8B / 255)
    private let mutedText = Color(red: 0x63 / 255, green: 0x63 / 255, blue: 0x66 / 255)

    private var activeAlertItem: Binding<MainAlertItem?> {
        Binding(
            get: {
                if let pending = vm.pendingScreenshot {
                    return .incomingScreenshot(pending)
                }
                if vm.showPhotosPermissionAlert {
                    return .photosPermission
                }
                if vm.pairingState.role == "unpaired",
                   let incoming = vm.pairingState.incoming,
                   incoming.code == nil,
                   incoming.requestId != dismissedPairInviteId {
                    return .pairInvite(requestId: incoming.requestId, name: incoming.name)
                }
                return nil
            },
            set: { next in
                if next == nil {
                    if vm.pendingScreenshot != nil { vm.declinePendingScreenshot() }
                    if vm.showPhotosPermissionAlert { vm.showPhotosPermissionAlert = false }
                }
            }
        )
    }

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
                        if let call = vm.activeCallBanner, !call.ended {
                            activeCallCard(call)
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        if vm.mediaState.hasMedia,
                           !vm.mediaState.title.isEmpty,
                           (vm.mediaState.playing || vm.mediaState.status == "Playing" || vm.mediaState.status == "Paused") {
                            mediaIslandCard
                                .transition(.move(edge: .top).combined(with: .opacity))
                        }

                        screenMirrorAndShareCard

                        inputCard

                        devicesSection

                        if !vm.mirroredNotifications.isEmpty {
                            notificationsSection
                        }

                        if !vm.clipboardHistory.isEmpty {
                            clipboardHistorySection
                        }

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

            Color.clear
                .frame(width: 0, height: 0)
                .alert("Connect to Device IP", isPresented: $showIpDialog) {
                    TextField("192.168.1.10", text: $manualIpText)
                        .keyboardType(.numbersAndPunctuation)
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
        }
        .preferredColorScheme(.dark)
        .alert(item: activeAlertItem) { item in
            switch item {
            case .pairInvite(let requestId, let name):
                return Alert(
                    title: Text("ClipShare trust request"),
                    message: Text("\(name) wants to connect. Compare the code on both devices before the admin confirms."),
                    primaryButton: .default(Text("Trust and show code")) {
                        dismissedPairInviteId = requestId
                        vm.acceptInvite()
                    },
                    secondaryButton: .cancel(Text("Decline")) {
                        dismissedPairInviteId = requestId
                        vm.declineInvite()
                    }
                )
            case .photosPermission:
                return Alert(
                    title: Text("Photos Permission Required"),
                    message: Text("The received image was safely saved in ClipShare app storage. Grant Photos permission in Settings to also save images to your Photos library."),
                    primaryButton: .default(Text("Open Settings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    },
                    secondaryButton: .cancel(Text("Keep in App Storage"))
                )
            case .incomingScreenshot(let pending):
                return Alert(
                    title: Text("Incoming Screenshot"),
                    message: Text("\(pending.senderName) wants to send \(pending.fileName)."),
                    primaryButton: .default(Text("Accept & Trust \(pending.senderName)")) {
                        vm.acceptPendingScreenshot(alwaysTrust: true)
                    },
                    secondaryButton: .cancel(Text("Decline")) {
                        vm.declinePendingScreenshot()
                    }
                )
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
        .fileImporter(
            isPresented: $showMemberFileImporter,
            allowedContentTypes: [.pdf, .image, .text, .data, .item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result,
               let member = selectedMemberForFile,
               let adminPeer = vm.resolvedAdminPeer() {
                vm.sendFiles(urls, to: adminPeer, targetId: member.id, targetDisplayName: member.name)
            }
            selectedMemberForFile = nil
        }
        .sheet(item: $photosPickerPeer) { peer in
            PhotosPickerSheet { results in
                photosPickerPeer = nil
                if !results.isEmpty {
                    vm.sendPickedPhotos(results, to: peer)
                }
            }
        }
        .sheet(item: $photosPickerMember) { member in
            PhotosPickerSheet { results in
                photosPickerMember = nil
                if !results.isEmpty,
                   let adminPeer = vm.resolvedAdminPeer() {
                    vm.sendPickedPhotos(results, to: adminPeer, targetId: member.id, targetDisplayName: member.name)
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
        .sheet(isPresented: $showSettingsSheet) {
            IosSettingsSheet(vm: vm)
        }
        .fullScreenCover(item: $vm.activeTouchpadTarget) { target in
            TouchpadView(target: target)
        }
        .fullScreenCover(item: $vm.activeMirrorTarget) { target in
            ScreenMirrorView(target: target)
        }
    }

    // MARK: - Top Dynamic Island Capsule Header

    private var connectionColor: Color {
        switch vm.groupConnectionState {
        case .connected: return statusGreen
        case .connecting: return .orange
        case .disconnected: return .red
        }
    }

    private var connectionText: String {
        let count = vm.deduplicatedPeers().count
        switch vm.groupConnectionState {
        case .connected: return count == 1 ? "1 online" : "\(count) online"
        case .connecting: return "Connecting"
        case .disconnected: return "Offline"
        }
    }

    private var topCapsuleHeader: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(connectionColor)
                .frame(width: 8, height: 8)
                .shadow(color: connectionColor.opacity(0.6), radius: 4)

            Text("ClipShare")
                .font(.system(size: 15.5, weight: .bold))
                .foregroundStyle(.white)
                .tracking(-0.3)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            HStack(spacing: 4) {
                Text(connectionText)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .foregroundStyle(connectionColor)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Capsule().fill(connectionColor.opacity(0.14)))

            Spacer(minLength: 6)

            HStack(spacing: 4) {
                Button {
                    showIpDialog = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .accessibilityLabel("Add IP")

                Button {
                    showSettingsSheet = true
                } label: {
                    Image(systemName: "gearshape.fill")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.82))
                        .frame(width: 30, height: 30)
                        .background(Circle().fill(Color.white.opacity(0.08)))
                }
                .accessibilityLabel("Settings")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(
            Capsule()
                .fill(cardColor)
                .overlay(Capsule().stroke(Color.white.opacity(0.13), lineWidth: 1))
        )
    }

    // MARK: - Live Media Island Card

    private var mediaIslandCard: some View {
        VStack(spacing: 8) {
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
                        : (!vm.mediaState.siteName.isEmpty ? vm.mediaState.siteName : (!vm.mediaState.app.isEmpty ? vm.mediaState.app : "Desktop Media"))
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                }

                Spacer()

                HStack(spacing: 4) {
                    Button { vm.controlMedia("prev") } label: {
                        Image(systemName: "backward.end.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                    }

                    if vm.mediaState.canSeek {
                        Button {
                            vm.controlMedia("seek", position: max(0, vm.mediaState.currentTime - 10), sessionId: vm.mediaState.sessionId)
                        } label: {
                            Image(systemName: "gobackward.10")
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                        }
                    }

                    Button { vm.controlMedia("playpause") } label: {
                        Image(systemName: vm.mediaState.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(Circle().fill(appleBlue))
                    }

                    if vm.mediaState.canSeek {
                        Button {
                            let next = vm.mediaState.duration > 0
                                ? min(vm.mediaState.duration, vm.mediaState.currentTime + 10)
                                : vm.mediaState.currentTime + 10
                            vm.controlMedia("seek", position: next, sessionId: vm.mediaState.sessionId)
                        } label: {
                            Image(systemName: "goforward.10")
                                .font(.system(size: 13))
                                .foregroundStyle(.white)
                                .frame(width: 28, height: 28)
                        }
                    }

                    Button { vm.controlMedia("next") } label: {
                        Image(systemName: "forward.end.fill")
                            .font(.system(size: 13))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                    }

                    if vm.mediaState.canControlVolume {
                        Button { vm.controlMedia("mute", sessionId: vm.mediaState.sessionId) } label: {
                            Image(systemName: vm.mediaState.muted ? "speaker.slash.fill" : "speaker.wave.2.fill")
                                .font(.system(size: 12))
                                .foregroundStyle(vm.mediaState.muted ? .red : secondaryText)
                                .frame(width: 26, height: 28)
                        }
                    }
                }
            }

            if vm.mediaState.duration > 0 {
                HStack(spacing: 8) {
                    Text(formatDuration(vm.mediaState.currentTime))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(secondaryText)
                    ProgressView(value: min(max(vm.mediaState.currentTime / max(vm.mediaState.duration, 1), 0), 1))
                        .tint(appleBlue)
                    Text(formatDuration(vm.mediaState.duration))
                        .font(.system(size: 10, design: .monospaced))
                        .foregroundStyle(secondaryText)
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

    private func formatDuration(_ secs: Double) -> String {
        let total = max(0, Int(secs))
        let mins = total / 60
        let rem = total % 60
        return String(format: "%d:%02d", mins, rem)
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

            if vm.deduplicatedPeers().isEmpty {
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
                    ForEach(vm.deduplicatedPeers()) { peer in
                        deviceTile(peer)
                    }
                }
            }

            if vm.pairingState.role == "member", !vm.groupMembers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Group Members (via Admin)")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .padding(.top, 4)

                    LazyVStack(spacing: 8) {
                        ForEach(vm.groupMembers) { member in
                            groupMemberTile(member)
                        }
                    }
                }
            }
        }
    }

    private func deviceTile(_ peer: DevicePeer) -> some View {
        let isDesktop = peer.os.localizedCaseInsensitiveContains("win")
            || peer.os.localizedCaseInsensitiveContains("mac")
            || peer.os.localizedCaseInsensitiveContains("linux")
        let isPaired = vm.pairingState.peers.contains(where: { $0.id == peer.id })
        let sendDisabled = textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(appleBlue.opacity(0.14))
                        .frame(width: 40, height: 40)
                    Image(systemName: isDesktop ? "desktopcomputer" : "iphone")
                        .font(.system(size: 18, weight: .medium))
                        .foregroundStyle(appleBlue)
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(peer.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(peer.port == 52520 ? "\(peer.os.uppercased()) • \(peer.host)" : "\(peer.os.uppercased()) • \(peer.host):\(peer.port)")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 6)

                if isPaired {
                    Menu {
                        Button {
                            vm.pingPeer(peer)
                        } label: {
                            Label("Ping Device", systemImage: "bell.badge")
                        }
                        Button(role: .destructive) {
                            vm.revokePair(peer.id)
                        } label: {
                            Label("Remove from Group", systemImage: "trash")
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle.fill")
                            .font(.system(size: 20))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(secondaryText)
                            .frame(width: 30, height: 30)
                    }
                } else if vm.pairingState.role == "admin" {
                    Button("Invite") { vm.invite(peer) }
                        .buttonStyle(.borderedProminent)
                        .tint(appleBlue)
                        .controlSize(.small)
                } else {
                    Text("Unpaired")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(secondaryText)
                }
            }

            if isPaired {
                HStack(spacing: 8) {
                    Button {
                        photosPickerPeer = peer
                    } label: {
                        Label("Photos", systemImage: "photo.on.rectangle.angled")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        selectedPeerForFile = peer
                        showFileImporter = true
                    } label: {
                        Label("Files", systemImage: "folder")
                            .font(.system(size: 12, weight: .medium))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        vm.sendText(textInput, to: peer)
                    } label: {
                        Label("Send", systemImage: "paperplane.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appleBlue)
                    .controlSize(.small)
                    .disabled(sendDisabled)
                }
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
                Button("Clear") {
                    vm.clearReceivedFiles()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.red.opacity(0.85))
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

// MARK: - Group, Calls, Notifications, History & Settings Subviews

extension MainView {
    private var screenMirrorAndShareCard: some View {
        let targets = vm.availableDesktopTargets()
        let selected = vm.preferredDesktopTarget()

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("Screen Mirror & Control", systemImage: "rectangle.on.rectangle")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                if targets.count > 1 {
                    Menu {
                        ForEach(targets) { item in
                            Button(item.displayName) {
                                vm.selectedDesktopTargetId = item.id
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(selected?.displayName ?? "Select Desktop")
                            Image(systemName: "chevron.down")
                        }
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(appleBlue)
                    }
                } else if let selected {
                    Text(selected.displayName)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(secondaryText)
                }
            }

            if let selected {
                HStack(spacing: 8) {
                    Button {
                        vm.openScreenMirror()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "desktopcomputer")
                                .font(.system(size: 15, weight: .semibold))
                            Text("View Screen")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appleBlue)

                    Button {
                        vm.openTouchpad()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "hand.point.up.left.fill")
                                .font(.system(size: 15, weight: .semibold))
                            Text("Trackpad")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.bordered)

                    Button {
                        vm.togglePhoneScreenShare()
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: vm.phoneShareService.isSharing ? "stop.circle.fill" : "iphone.radiowaves.left.and.right")
                                .font(.system(size: 15, weight: .semibold))
                            Text(vm.phoneShareService.isSharing ? "Stop (\(vm.phoneShareService.currentFPS) FPS)" : "Share Phone")
                                .font(.system(size: 11, weight: .semibold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 4)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(vm.phoneShareService.isSharing ? .red : statusGreen)
                }
                if vm.phoneShareService.isSharing, !vm.phoneShareService.statusMessage.isEmpty {
                    Text(vm.phoneShareService.statusMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                }
                if selected.targetId == nil {
                    Text("Targeting direct desktop • Tap Share Screen to cast to \(selected.displayName)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(mutedText)
                }
            } else {
                Text("Connect a paired PC or Mac to mirror desktop screens, use trackpad, or share your iPhone screen.")
                    .font(.system(size: 12))
                    .foregroundStyle(secondaryText)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(cardColor)
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.10), lineWidth: 1))
        )
    }

    private func activeCallCard(_ call: ActiveCallBanner) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: call.phase.lowercased() == "incoming" ? "phone.arrow.down.left.fill" : "phone.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(statusGreen)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(call.title) • \(call.appName)")
                        .font(.system(size: 13.5, weight: .bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    if call.phase.lowercased() == "active", call.startedAtMs > 0 {
                        TimelineView(.periodic(from: .now, by: 1.0)) { context in
                            let elapsed = max(0, Int(context.date.timeIntervalSince1970) - Int(call.startedAtMs / 1000))
                            Text("\(call.sourceName) • \(String(format: "%02d:%02d:%02d", elapsed / 3600, (elapsed % 3600) / 60, elapsed % 60))")
                                .font(.system(size: 11.5, design: .monospaced))
                                .foregroundStyle(secondaryText)
                        }
                    } else {
                        Text("\(call.sourceName) • \(call.subtitle)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                    }
                }
                Spacer()
            }

            if !call.actions.isEmpty {
                HStack(spacing: 8) {
                    ForEach(call.actions) { act in
                        Button(act.label) {
                            vm.performCallAction(sourceId: call.sourceId, notificationId: call.notificationId, action: act.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(act.id.lowercased().contains("decline") || act.id.lowercased().contains("end") ? .red : statusGreen)
                        .controlSize(.small)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(statusGreen.opacity(0.14))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(statusGreen.opacity(0.35), lineWidth: 1))
        )
    }

    private func groupMemberTile(_ member: GroupDeviceInfo) -> some View {
        let lowerOS = member.os.lowercased()
        let isDesktop = lowerOS.contains("win") || lowerOS.contains("mac") || lowerOS.contains("darwin") || lowerOS.contains("linux")
        let sendDisabled = textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        return HStack(spacing: 10) {
            Circle()
                .fill(member.online ? statusGreen : mutedText)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(member.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(member.os.uppercased()) • \(member.online ? "Online via Admin" : "Offline")")
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
            }
            Spacer()
            if member.online {
                if isDesktop {
                    Button {
                        vm.openScreenMirror(for: member)
                    } label: {
                        Image(systemName: "desktopcomputer")
                            .font(.system(size: 14))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Menu {
                    Button { photosPickerMember = member } label: {
                        Label("Photo / Video", systemImage: "photo.on.rectangle")
                    }
                    Button {
                        selectedMemberForFile = member
                        showMemberFileImporter = true
                    } label: {
                        Label("Files & PDFs", systemImage: "folder")
                    }
                } label: {
                    Image(systemName: "paperclip")
                        .font(.system(size: 14))
                        .frame(width: 28, height: 28)
                }
                Button("Send") {
                    vm.sendText(textInput, toGroupMember: member)
                }
                .buttonStyle(.borderedProminent)
                .tint(appleBlue)
                .controlSize(.mini)
                .disabled(sendDisabled)
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
        )
    }

    private var notificationsSection: some View {
        let unreadCount = vm.mirroredNotifications.filter { !$0.isRead }.count
        return VStack(spacing: 10) {
            HStack {
                Button {
                    withAnimation { showNotificationsExpanded.toggle() }
                } label: {
                    Label(
                        "Mirrored Notifications (\(unreadCount) unread)",
                        systemImage: showNotificationsExpanded ? "bell.badge.fill" : "bell"
                    )
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                Spacer()
                Button("Clear") {
                    vm.clearMirroredNotifications()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.red.opacity(0.85))
            }

            if showNotificationsExpanded {
                LazyVStack(spacing: 8) {
                    ForEach(vm.mirroredNotifications.prefix(20)) { item in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                if !item.isRead {
                                    Circle().fill(appleBlue).frame(width: 6, height: 6)
                                }
                                Text(item.appName.isEmpty ? item.packageName : item.appName)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(appleBlue)
                                Text("• \(item.sourceName)")
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(secondaryText)
                                Spacer()
                                Button(item.isRead ? "Unread" : "Read") {
                                    vm.markMirroredNotificationRead(item, read: !item.isRead)
                                }
                                .font(.system(size: 10.5))
                                Button("Dismiss") {
                                    vm.dismissMirroredNotification(item)
                                }
                                .font(.system(size: 10.5))
                                .foregroundStyle(.red.opacity(0.85))
                            }
                            if !item.title.isEmpty {
                                Text(item.title)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                            if !item.message.isEmpty {
                                Text(item.message)
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(secondaryText)
                                    .lineLimit(3)
                            }
                        }
                        .padding(10)
                        .background(
                            RoundedRectangle(cornerRadius: 14)
                                .fill(cardColor)
                                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
                        )
                    }
                }
            }
        }
        .padding(.top, 4)
    }

    private var clipboardHistorySection: some View {
        VStack(spacing: 10) {
            HStack {
                Button {
                    withAnimation { showHistoryExpanded.toggle() }
                } label: {
                    Label("Clipboard History (\(vm.clipboardHistory.count))", systemImage: "clock.arrow.circlepath")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                Spacer()
                Button("Clear") {
                    vm.clearClipboardHistory()
                }
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.red.opacity(0.85))
            }

            if showHistoryExpanded {
                LazyVStack(spacing: 8) {
                    ForEach(vm.clipboardHistory.prefix(15)) { item in
                        Button {
                            vm.copyHistoryItem(item)
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack {
                                        Text(item.senderName)
                                            .font(.system(size: 10.5, weight: .semibold))
                                            .foregroundStyle(appleBlue)
                                        Spacer()
                                        Text(item.timestamp, style: .relative)
                                            .font(.system(size: 10))
                                            .foregroundStyle(mutedText)
                                    }
                                    Text(item.preview)
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(.white)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.leading)
                                }
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 13))
                                    .foregroundStyle(secondaryText)
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 14)
                                    .fill(cardColor)
                                    .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(.top, 4)
    }
}

struct IosSettingsSheet: View {
    @ObservedObject var vm: ClipShareViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            Form {
                Section("Sync & Notifications") {
                    Toggle("Auto-Sync iPhone Screenshots", isOn: $vm.autoSyncScreenshots)
                    Toggle("Mirrored Notification Banners", isOn: $vm.mirroredNotificationsEnabled)
                    Toggle("Live Dynamic Island", isOn: $vm.dynamicIslandEnabled)
                    if vm.dynamicIslandEnabled {
                        Button("Refresh Dynamic Island") {
                            vm.refreshDynamicIsland()
                        }
                    }
                }
                Section("Device Info") {
                    LabeledContent("Name", value: vm.discoveryManager.deviceName)
                    LabeledContent("OS", value: "iOS")
                    LabeledContent("Port", value: "\(vm.discoveryManager.localPort)")
                    LabeledContent("Device ID", value: vm.discoveryManager.deviceId)
                }
                Section("iOS Platform Behavior") {
                    Text("iOS receives mirrored notifications and call banners from paired Android or desktop devices, and lets you dismiss or trigger remote call actions. Apple iOS sandboxing prevents third-party apps from reading other apps' notifications or controlling cellular calls locally.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    Text("Screen sharing streams the active ClipShare screen using ReplayKit in-app capture (or app snapshot on Simulator) without requiring extra provisioning profiles.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("ClipShare Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
