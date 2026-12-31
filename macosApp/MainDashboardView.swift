import AppKit
import ImageIO
import PDFKit
import SwiftUI
import UniformTypeIdentifiers

enum DashboardTab: String, CaseIterable {
    case history = "History"
    case photos = "Photos"
    case devices = "Devices"
    case transfers = "Transfers"
    case calls = "Calls"
    case notifications = "Notifications"
}

struct MainDashboardView: View {
    @ObservedObject var vm: ClipShareMacViewModel

    @State private var selectedTab: DashboardTab = .devices
    @State private var searchQuery = ""
    @State private var textInput = ""
    @State private var showAddIpSheet = false
    @State private var manualIpText = ""
    @State private var showActivityConsole = true
    @State private var previewPhoto: RecentPhotoItem?
    @State private var previewTransfer: FileTransferRecord?
    @State private var dismissedPairInviteId: String?

    private let bgColor = Color(red: 0x05 / 255, green: 0x07 / 255, blue: 0x0D / 255)
    private let islandColor = Color(red: 0x0E / 255, green: 0x0E / 255, blue: 0x12 / 255).opacity(0.95)
    private let appleBlue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    private let statusGreen = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    private let secondaryText = Color(red: 0x86 / 255, green: 0x86 / 255, blue: 0x8B / 255)
    private let mutedText = Color(red: 0x63 / 255, green: 0x63 / 255, blue: 0x66 / 255)

    var body: some View {
        ZStack(alignment: .bottom) {
            bgColor.ignoresSafeArea()

            VStack(spacing: 14) {
                mainIslandCard
                if showActivityConsole {
                    ActivityConsoleCardView()
                }
            }
            .padding(16)

            if let pending = vm.pendingScreenshots.first {
                incomingScreenshotBanner(pending)
                    .padding(20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let toast = vm.toastMessage {
                Text(toast)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(statusGreen)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 9)
                    .background(
                        Capsule()
                            .fill(Color(red: 0x14 / 255, green: 0x14 / 255, blue: 0x18 / 255).opacity(0.95))
                            .overlay(Capsule().stroke(statusGreen.opacity(0.35), lineWidth: 1))
                    )
                    .shadow(color: .black.opacity(0.5), radius: 12)
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .preferredColorScheme(.dark)
        .alert("NearBind trust request", isPresented: Binding(
            get: { vm.pairingState.role == "unpaired" && vm.pairingState.incoming?.code == nil &&
                vm.pairingState.incoming != nil && vm.pairingState.incoming?.requestId != dismissedPairInviteId },
            set: { isPresented in
                if !isPresented, let reqId = vm.pairingState.incoming?.requestId {
                    dismissedPairInviteId = reqId
                }
            }
        )) {
            Button("Trust and show code") { dismissedPairInviteId = vm.pairingState.incoming?.requestId; vm.acceptInvite() }
            Button("Decline", role: .cancel) { dismissedPairInviteId = vm.pairingState.incoming?.requestId; vm.declineInvite() }
        } message: {
            Text("\(vm.pairingState.incoming?.name ?? "A nearby device") wants to connect. Compare the code on both devices before confirming.")
        }
        .sheet(isPresented: $showAddIpSheet) {
            addIpSheet
        }
        .sheet(item: $previewPhoto) { photo in
            MacPhotoPreviewSheet(photo: photo, vm: vm)
        }
        .sheet(item: $previewTransfer) { record in
            MacTransferPreviewSheet(record: record, vm: vm)
        }
        .sheet(item: $vm.activePhoneMirrorPeer) { peer in
            MacPhoneMirrorSheet(peer: peer, phoneMirrorModel: vm.phoneMirrorModel)
        }
        .sheet(item: $vm.pendingCallbackEdit) { record in
            MacCallbackNumberSheet(record: record, vm: vm)
        }
    }

    // MARK: - Main Dynamic Island Card

    private var mainIslandCard: some View {
        VStack(spacing: 0) {
            topHeaderBar
            Divider().overlay(Color.white.opacity(0.06))
            quickGuideBar
            Divider().overlay(Color.white.opacity(0.05))

            if let call = vm.activeCallBanner, !call.ended {
                activeCallDashboardBanner(call)
                Divider().overlay(Color.white.opacity(0.06))
            }

            if !vm.remoteSessionSnapshot.pending.isEmpty || !vm.remoteSessionSnapshot.active.isEmpty {
                remoteControlDashboardBanner
                Divider().overlay(Color.white.opacity(0.06))
            }

            if vm.mediaState.hasMedia,
               !vm.mediaState.title.isEmpty,
               (vm.mediaState.playing || ["Playing", "Paused", "Active", "Buffering", "Tab"].contains(vm.mediaState.status)) {
                mediaIslandBanner
                Divider().overlay(Color.white.opacity(0.06))
            }

            if !vm.activeTransfers.isEmpty {
                activeTransfersBanner
                Divider().overlay(Color.white.opacity(0.06))
            }

            searchBar
            Divider().overlay(Color.white.opacity(0.05))
            segmentedTabsBar
            Divider().overlay(Color.white.opacity(0.05))

            tabBodyContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(
            RoundedRectangle(cornerRadius: 24)
                .fill(islandColor)
                .overlay(RoundedRectangle(cornerRadius: 24).stroke(Color.white.opacity(0.12), lineWidth: 1))
        )
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: .black.opacity(0.55), radius: 24)
    }

    private var connectionDotColor: Color {
        switch vm.groupConnectionState {
        case .connected: return statusGreen
        case .connecting: return .orange
        case .disconnected: return .red
        }
    }

    private var connectionLabel: String {
        switch vm.groupConnectionState {
        case .connected: return "Connected"
        case .connecting: return "Connecting"
        case .disconnected: return "Disconnected"
        }
    }

    private var topHeaderBar: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(connectionDotColor)
                .frame(width: 9, height: 9)
                .shadow(color: connectionDotColor.opacity(0.7), radius: 5)

            Text("NearBind Dynamic Island")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.white)

            Text("\(vm.discoveryManager.deviceName) • Port \(vm.activePort)")
                .font(.system(size: 11.5))
                .foregroundStyle(secondaryText)
                .padding(.horizontal, 10)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.white.opacity(0.06)))

            Text(connectionLabel)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(connectionDotColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(connectionDotColor.opacity(0.14)))

            if !vm.hasScreenRecordingAccess || !vm.hasAccessibilityAccess {
                Menu {
                    if !vm.hasScreenRecordingAccess {
                        Button("Grant Screen Recording Access") {
                            vm.requestScreenRecordingAccess()
                        }
                    }
                    if !vm.hasAccessibilityAccess {
                        Button("Grant Accessibility Access") {
                            vm.requestAccessibilityAccess()
                        }
                    }
                } label: {
                    Label("Permissions", systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.yellow)
                }
                .menuStyle(.borderlessButton)
            }

            Spacer()

            Button {
                vm.openDownloadFolderInFinder()
            } label: {
                Label("Downloads", systemImage: "folder")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                vm.discoveryManager.triggerImmediateScan()
                vm.refreshGroupMembers()
                vm.showToast("Scanning local Wi-Fi...")
            } label: {
                Label(vm.discoveryManager.isScanning ? "Scanning" : "Scan", systemImage: "arrow.clockwise")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                showAddIpSheet = true
            } label: {
                Label("Add IP", systemImage: "plus")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                vm.enterNotchMode()
            } label: {
                Text("Notch Mode")
                    .font(.system(size: 11.5, weight: .medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                showActivityConsole.toggle()
            } label: {
                Image(systemName: "terminal")
                    .font(.system(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .help("Toggle Terminal Activity Console")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    private var quickGuideBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                guidePill(icon: "doc.on.clipboard", title: "Paste from Mac") {
                    vm.pasteMacClipboardIntoHistory()
                    selectedTab = .history
                }
                guidePill(icon: "photo.on.rectangle", title: "Instant Photos") {
                    vm.refreshRecentPhotos()
                    selectedTab = .photos
                }
                let uniquePeers = vm.deduplicatedPeers()
                guidePill(icon: "laptopcomputer.and.iphone", title: "Connected Devices (\(uniquePeers.count))") {
                    selectedTab = .devices
                }
                guidePill(icon: "bell.badge", title: "Notifications (\(vm.unreadNotificationsCount))") {
                    selectedTab = .notifications
                }
                guidePill(icon: "phone.fill", title: "Recent Calls (\(vm.recentCalls.count))") {
                    selectedTab = .calls
                }
                guidePill(icon: "arrow.up.arrow.down.circle", title: "Transfer History (\(vm.transferHistory.count))") {
                    selectedTab = .transfers
                }
                if let first = uniquePeers.first {
                    guidePill(icon: "paperclip", title: "Quick Send File to \(first.name)") {
                        vm.pickAndSendFiles(to: first)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
        .background(Color.black.opacity(0.35))
    }

    private func guidePill(icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Color(red: 0xA1 / 255, green: 0xA1 / 255, blue: 0xA6 / 255))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.white.opacity(0.06))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color.white.opacity(0.08), lineWidth: 1))
                )
        }
        .buttonStyle(.plain)
    }

    private var mediaIslandBanner: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(appleBlue.opacity(0.18))
                    .frame(width: 38, height: 38)
                Image(systemName: "music.note")
                    .foregroundStyle(appleBlue)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(vm.mediaState.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(vm.mediaState.artist.isEmpty ? vm.mediaState.app : vm.mediaState.artist)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            }

            Spacer()

            HStack(spacing: 6) {
                Button { vm.controlMedia("prev") } label: {
                    Image(systemName: "backward.end.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button { vm.controlMedia("playpause") } label: {
                    Image(systemName: vm.mediaState.playing ? "pause.fill" : "play.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(appleBlue)
                .controlSize(.small)

                Button { vm.controlMedia("next") } label: {
                    Image(systemName: "forward.end.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(
            LinearGradient(colors: [appleBlue.opacity(0.12), Color.black.opacity(0.25)], startPoint: .leading, endPoint: .trailing)
        )
    }

    private var activeTransfersBanner: some View {
        ScrollView(.vertical) {
        VStack(spacing: 6) {
            ForEach(vm.activeTransfers) { transfer in
                HStack(spacing: 10) {
                    Image(systemName: transfer.direction == .sent ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                        .foregroundStyle(appleBlue)
                    Text("\(transfer.direction == .sent ? "Sending" : "Receiving") \(transfer.fileName) · \(transfer.peerName)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    ProgressView(value: transfer.progress)
                        .progressViewStyle(.linear)
                        .frame(minWidth: 60, maxWidth: 160)
                    Text("\(min(99, max(0, Int(transfer.progress * 100))))%")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(secondaryText)
                    if transfer.direction == .sent {
                        Button(vm.cancellingTransferIDs.contains(transfer.id) ? "Cancelling…" : "Cancel") {
                            vm.cancelTransfer(transfer.id)
                        }
                        .disabled(vm.cancellingTransferIDs.contains(transfer.id))
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }
        }
        }
        .frame(maxHeight: 150)
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(appleBlue.opacity(0.08))
    }

    private var searchBar: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(secondaryText)
                .font(.system(size: 13))
            TextField("Search synced clips, devices, photos, or files...", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(.white)
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(secondaryText)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.25))
    }

    private var segmentedTabsBar: some View {
        HStack(spacing: 6) {
            ForEach(DashboardTab.allCases, id: \.self) { tab in
                let count = countForTab(tab)
                Button {
                    selectedTab = tab
                } label: {
                    HStack(spacing: 6) {
                        Text(tab.rawValue)
                        Text("\(count)")
                            .font(.system(size: 10.5, weight: .semibold))
                            .opacity(0.75)
                    }
                    .font(.system(size: 12, weight: selectedTab == tab ? .semibold : .medium))
                    .foregroundStyle(selectedTab == tab ? .white : secondaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 6)
                    .background(Capsule().fill(selectedTab == tab ? Color.white.opacity(0.15) : Color.clear))
                }
                .buttonStyle(.plain)
            }

            Spacer()

            if selectedTab == .history && !vm.clipboardHistory.isEmpty {
                Button("Clear History") {
                    vm.clearClipboardHistory()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            } else if selectedTab == .photos {
                HStack(spacing: 6) {
                    if !vm.recentPhotos.isEmpty {
                        Button("Clear") {
                            vm.clearRecentPhotos()
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                    Button("Refresh") {
                        vm.refreshRecentPhotos()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            } else if selectedTab == .transfers && !vm.transferHistory.isEmpty {
                Button("Clear Transfers") {
                    vm.clearTransferHistory()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            } else if selectedTab == .calls && !vm.recentCalls.isEmpty {
                Button("Clear Calls") {
                    vm.clearRecentCalls()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            } else if selectedTab == .notifications && !vm.mirroredNotifications.isEmpty {
                Button("Clear All") {
                    vm.clearMirroredNotifications()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
    }

    private func countForTab(_ tab: DashboardTab) -> Int {
        switch tab {
        case .history: return vm.clipboardHistory.count
        case .photos: return vm.recentPhotos.count
        case .devices: return vm.discoveredPeers().count
        case .transfers: return vm.transferHistory.count
        case .calls: return vm.recentCalls.count
        case .notifications: return vm.mirroredNotifications.count
        }
    }

    // MARK: - Tab Contents

    @ViewBuilder
    private var tabBodyContent: some View {
        switch selectedTab {
        case .history:
            historyTabView
        case .photos:
            photosTabView
        case .devices:
            devicesTabView
        case .transfers:
            transfersTabView
        case .calls:
            callsTabView
        case .notifications:
            notificationsTabView
        }
    }

    private var historyTabView: some View {
        VStack(spacing: 12) {
            // Clipboard composer
            VStack(spacing: 8) {
                TextEditor(text: $textInput)
                    .font(.system(size: 13))
                    .scrollContentBackground(.hidden)
                    .frame(height: 68)
                    .padding(8)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.black.opacity(0.35)))

                HStack {
                    Spacer()
                    Button {
                        let clip = vm.readMacClipboard()
                        if !clip.isEmpty { textInput = clip }
                        else { vm.showToast("Mac clipboard is empty") }
                    } label: {
                        Label("Paste from Mac", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        vm.broadcastText(textInput)
                    } label: {
                        Label("Send to All", systemImage: "paperplane.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(appleBlue)
                    .controlSize(.small)
                    .disabled(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.deduplicatedPeers().isEmpty)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)

            let filtered = vm.clipboardHistory.filter {
                searchQuery.isEmpty || $0.text.localizedCaseInsensitiveContains(searchQuery) || $0.senderName.localizedCaseInsensitiveContains(searchQuery)
            }

            if filtered.isEmpty {
                Spacer()
                Text("No clips yet. Copy text on your phone, PC, or Mac to sync instantly.")
                    .font(.system(size: 13))
                    .foregroundStyle(mutedText)
                Spacer()
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) {
                        ForEach(filtered) { item in
                            Button {
                                vm.copyHistoryItemToClipboard(item)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack {
                                        Text(item.senderName)
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(appleBlue)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(item.timestamp, style: .relative)
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(mutedText)
                                    }
                                    Text(item.preview)
                                        .font(.system(size: 12))
                                        .foregroundStyle(.white)
                                        .lineLimit(3)
                                        .multilineTextAlignment(.leading)
                                    Spacer(minLength: 0)
                                }
                                .padding(12)
                                .frame(maxWidth: .infinity, minHeight: 96, alignment: .topLeading)
                                .background(
                                    RoundedRectangle(cornerRadius: 14)
                                        .fill(Color.white.opacity(0.04))
                                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private var photosTabView: some View {
        let filtered = vm.recentPhotos.filter {
            searchQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(searchQuery)
        }

        return Group {
            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: 34))
                        .foregroundStyle(mutedText)
                    Text("No recent photos found in the last 5 minutes.")
                        .font(.system(size: 13))
                        .foregroundStyle(mutedText)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                        ForEach(filtered) { photo in
                            Button {
                                previewPhoto = photo
                            } label: {
                                VStack(spacing: 6) {
                                    AsyncPhotoThumbnailView(url: photo.url)
                                    Text(photo.name)
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(.white)
                                        .lineLimit(1)
                                }
                                .padding(8)
                                .background(
                                    RoundedRectangle(cornerRadius: 14)
                                        .fill(Color.white.opacity(0.04))
                                        .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
                                )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(18)
                }
            }
        }
    }

    private var devicesTabView: some View {
        let allDiscovered = vm.discoveredPeers()
        let filtered = allDiscovered.filter {
            searchQuery.isEmpty || $0.name.localizedCaseInsensitiveContains(searchQuery) || $0.host.localizedCaseInsensitiveContains(searchQuery)
        }
        let trustedCount = allDiscovered.filter { peer in vm.pairingState.peers.contains(where: { $0.id == peer.id }) }.count
        let nearbyCount = max(0, allDiscovered.count - trustedCount)

        return VStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text(vm.pairingState.role == "admin" ? "Admin device · private sync" :
                         vm.pairingState.role == "member" ? "Connected to admin · private sync" : "Private sync is off")
                        .font(.system(size: 13, weight: .semibold))
                    Spacer()
                    if vm.pairingState.role == "unpaired" {
                        Button("Make this device admin") { vm.becomeAdmin() }
                    } else if vm.pairingState.role == "admin" {
                        Button("Remove admin role") { vm.relinquishAdmin() }
                    } else if vm.pairingState.role == "member", let admin = vm.pairingState.adminId {
                        Button("Leave group") { vm.revokePair(admin) }
                    }
                }
                if let invite = vm.pairingState.incoming {
                    if let code = invite.code {
                        Text("Compare code \(code) on both devices. Waiting for admin confirmation.")
                    } else {
                        Text("\(invite.name) wants to join your private sync group. Trust this device?")
                        HStack {
                            Button("Trust and show code") { vm.acceptInvite() }
                            Button("Decline") { vm.declineInvite() }
                        }
                    }
                }
                ForEach(vm.pairingState.outgoing, id: \.requestId) { item in
                    HStack {
                        Text("\(item.name): \(item.code ?? "Waiting for approval")")
                        if item.code != nil {
                            Button("Codes match · connect") { vm.confirmInvite(item.requestId) }
                        }
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.06)))
            .padding(.horizontal, 18)

            // Quick text bar directly in Devices view too
            HStack(spacing: 8) {
                TextField("Share text, links, or prompts...", text: $textInput)
                    .textFieldStyle(.roundedBorder)
                Button("Paste") {
                    let clip = vm.readMacClipboard()
                    if !clip.isEmpty { textInput = clip }
                }
                Button("Send to All") {
                    vm.broadcastText(textInput)
                }
                .buttonStyle(.borderedProminent)
                .tint(appleBlue)
                .disabled(textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || vm.deduplicatedPeers().isEmpty)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)

            if vm.pairingState.role == "member", !vm.groupMembers.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Group Members (via Admin)")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(secondaryText)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(vm.groupMembers) { member in
                                HStack(spacing: 8) {
                                    Circle()
                                        .fill(member.online ? statusGreen : mutedText)
                                        .frame(width: 7, height: 7)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(member.name)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(.white)
                                        Text(member.os.uppercased())
                                            .font(.system(size: 9.5))
                                            .foregroundStyle(secondaryText)
                                    }
                                    if member.online {
                                        let isMemberDesktop = member.os.localizedCaseInsensitiveContains("win")
                                            || member.os.localizedCaseInsensitiveContains("mac")
                                            || member.os.localizedCaseInsensitiveContains("linux")
                                        Button("Text") {
                                            let content = textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? vm.readMacClipboard() : textInput
                                            if !content.isEmpty { vm.sendTextToGroupMember(content, target: member) }
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        Button("File") {
                                            vm.pickAndSendFilesToGroupMember(member)
                                        }
                                        .buttonStyle(.bordered)
                                        .controlSize(.mini)
                                        if !isMemberDesktop {
                                            Button("Screen") {
                                                vm.openPhoneMirrorViewer(forGroupMember: member)
                                            }
                                            .buttonStyle(.bordered)
                                            .controlSize(.mini)
                                        }
                                    }
                                }
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.05)))
                            }
                        }
                    }
                }
                .padding(.horizontal, 18)
            }

            if nearbyCount > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "wifi")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(appleBlue)
                    Text("\(trustedCount) connected • \(nearbyCount) nearby on Wi-Fi")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(secondaryText)
                    Spacer()
                }
                .padding(.horizontal, 18)
            }

            if filtered.isEmpty {
                Spacer()
                VStack(spacing: 10) {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.system(size: 38))
                        .foregroundStyle(mutedText)
                    Text("Scanning local Wi-Fi for Android, iOS, and Windows devices...")
                        .font(.system(size: 13))
                        .foregroundStyle(mutedText)
                }
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { peer in
                            deviceRow(peer)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 16)
                }
            }
        }
    }

    private func deviceRow(_ peer: DevicePeer) -> some View {
        let isTrusted = vm.pairingState.peers.contains(where: { $0.id == peer.id })
        let groupMember = vm.groupMembers.first(where: { $0.id == peer.id })
        let isDesktop = peer.os.localizedCaseInsensitiveContains("win")
            || peer.os.localizedCaseInsensitiveContains("mac")
            || peer.os.localizedCaseInsensitiveContains("linux")

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill((isTrusted ? statusGreen : (groupMember != nil ? appleBlue : Color.white)).opacity(0.14))
                    .frame(width: 40, height: 40)
                Image(systemName: isDesktop ? "desktopcomputer" : "iphone")
                    .font(.system(size: 17))
                    .foregroundStyle(isTrusted ? statusGreen : (groupMember != nil ? appleBlue : secondaryText))
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(peer.name)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    if isTrusted {
                        Text("Trusted")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(statusGreen)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(statusGreen.opacity(0.14), in: Capsule())
                    } else if groupMember != nil {
                        Text("Group Member")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(appleBlue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(appleBlue.opacity(0.14), in: Capsule())
                    }
                }
                Text("\(peer.os.uppercased()) • \(peer.host):\(peer.port) • \(isTrusted ? "Drop files here" : "Discovered on Wi-Fi")")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)
            }

            Spacer()

            if isTrusted {
            Button {
                vm.pickAndSendFiles(to: peer, allowFolders: false)
            } label: {
                Label("Send File", systemImage: "paperclip")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                vm.pickAndSendFiles(to: peer, allowFolders: true)
            } label: {
                Label("Folder", systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                vm.sendText(textInput.isEmpty ? vm.readMacClipboard() : textInput, to: peer)
            } label: {
                Text("Send Text")
            }
            .buttonStyle(.borderedProminent)
            .tint(appleBlue)
            .controlSize(.small)

            Button {
                vm.pingPeer(peer)
            } label: {
                Text("Ping")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            if !isDesktop {
                Button {
                    vm.openPhoneMirrorViewer(for: peer)
                } label: {
                    Label("View Screen", systemImage: "iphone.radiowaves.left.and.right")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            Button("Remove") { vm.revokePair(peer.id) }
                .buttonStyle(.bordered).controlSize(.small)
            } else if let member = groupMember, member.online {
                Button("Send File") {
                    vm.pickAndSendFilesToGroupMember(member)
                }
                .buttonStyle(.bordered).controlSize(.small)
                Button("Send Text") {
                    let content = textInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? vm.readMacClipboard() : textInput
                    if !content.isEmpty { vm.sendTextToGroupMember(content, target: member) }
                }
                .buttonStyle(.borderedProminent).tint(appleBlue).controlSize(.small)
                if !isDesktop {
                    Button {
                        vm.openPhoneMirrorViewer(forGroupMember: member)
                    } label: {
                        Label("View Screen", systemImage: "iphone.radiowaves.left.and.right")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            } else if vm.pairingState.role == "admin" {
                Button("Invite") { vm.invite(peer) }
                    .buttonStyle(.borderedProminent).tint(appleBlue).controlSize(.small)
            } else if vm.pairingState.role == "unpaired" {
                Button("Invite (Make Admin)") { vm.becomeAdminAndInvite(peer) }
                    .buttonStyle(.borderedProminent).tint(appleBlue).controlSize(.small)
            } else {
                Text("Unpaired · Invite from Admin")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(secondaryText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.06), in: Capsule())
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
        )
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in
            guard vm.pairingState.peers.contains(where: { $0.id == peer.id }) else { return false }
            handleDrop(providers: providers, peer: peer)
            return true
        }
    }

    private func handleDrop(providers: [NSItemProvider], peer: DevicePeer) {
        var droppedURLs: [URL] = []
        let group = DispatchGroup()
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                if let data = item as? Data, let url = URL(dataRepresentation: data, relativeTo: nil) {
                    droppedURLs.append(url)
                } else if let url = item as? URL {
                    droppedURLs.append(url)
                }
                group.leave()
            }
        }
        group.notify(queue: .main) {
            if !droppedURLs.isEmpty {
                vm.sendURLs(droppedURLs, to: peer)
            }
        }
    }

    private var transfersTabView: some View {
        let filtered = vm.transferHistory.filter {
            searchQuery.isEmpty || $0.fileName.localizedCaseInsensitiveContains(searchQuery) || $0.peerName.localizedCaseInsensitiveContains(searchQuery)
        }

        return Group {
            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "arrow.up.arrow.down.circle")
                        .font(.system(size: 34))
                        .foregroundStyle(mutedText)
                    Text("No files sent or received yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(mutedText)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { record in
                            transferHistoryRow(record)
                        }
                    }
                    .padding(18)
                }
            }
        }
    }

    private func transferHistoryRow(_ record: FileTransferRecord) -> some View {
        let isReceived = record.direction == .received
        let sizeStr = ByteCountFormatter.string(fromByteCount: record.byteCount, countStyle: .file)
        let statusColor: Color = record.status == .failed ? .red : (isReceived ? statusGreen : appleBlue)
        let icon: String
        switch record.kind {
        case .image: icon = "photo.fill"
        case .pdf: icon = "doc.richtext.fill"
        case .other: icon = "doc.fill"
        }

        return HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 10)
                    .fill(appleBlue.opacity(0.14))
                    .frame(width: 38, height: 38)
                Image(systemName: icon)
                    .foregroundStyle(appleBlue)
            }

            VStack(alignment: .leading, spacing: 2) {
                Text(record.fileName)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(sizeStr) • \(record.direction.rawValue) • \(record.statusMessage)")
                    .font(.system(size: 11))
                    .foregroundStyle(statusColor)
                    .lineLimit(1)
            }

            Spacer()

            if record.localPath != nil {
                Button("Preview") {
                    previewTransfer = record
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button("Finder") {
                    vm.revealTransferInFinder(record)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            Button(role: .destructive) {
                vm.deleteTransferRecord(record)
            } label: {
                Image(systemName: "trash")
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .fill(Color.white.opacity(0.04))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Color.white.opacity(0.08), lineWidth: 1))
        )
    }

    // MARK: - Integrated Terminal Activity Console (moved to ActivityConsoleCardView)

    // MARK: - Incoming Screenshot Card & Add IP Sheet

    private func incomingScreenshotBanner(_ pending: PendingScreenshot) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "camera.viewfinder")
                .font(.title2)
                .foregroundStyle(appleBlue)

            VStack(alignment: .leading, spacing: 2) {
                Text("Screenshot from \(pending.senderName)")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(pending.originalName) — Save to Downloads?")
                    .font(.system(size: 11.5))
                    .foregroundStyle(secondaryText)
            }

            Spacer()

            Button("Accept") {
                vm.acceptScreenshot(pending, alwaysTrust: false)
            }
            .buttonStyle(.borderedProminent)
            .tint(appleBlue)
            .controlSize(.small)

            Button("Always Accept") {
                vm.acceptScreenshot(pending, alwaysTrust: true)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button("Dismiss") {
                vm.dismissScreenshot(pending)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(red: 0x12 / 255, green: 0x12 / 255, blue: 0x16 / 255).opacity(0.97))
                .overlay(RoundedRectangle(cornerRadius: 16).stroke(appleBlue.opacity(0.4), lineWidth: 1))
        )
        .shadow(color: .black.opacity(0.6), radius: 16)
    }

    private var addIpSheet: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Connect to Device IP")
                .font(.headline)
            Text("Enter the IP address shown in NearBind on your Android, iOS, or Windows device.")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("192.168.1.19", text: $manualIpText)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { showAddIpSheet = false }
                Button("Connect") {
                    vm.discoveryManager.addManualPeer(ip: manualIpText)
                    manualIpText = ""
                    showAddIpSheet = false
                }
                .buttonStyle(.borderedProminent)
                .disabled(manualIpText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
    }
}

// MARK: - Preview Modals (Images + PDFKit)

struct MacPDFKitView: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> PDFView {
        let view = PDFView()
        view.autoScales = true
        view.document = PDFDocument(url: url)
        return view
    }

    func updateNSView(_ nsView: PDFView, context: Context) {
        if nsView.document?.documentURL != url {
            nsView.document = PDFDocument(url: url)
        }
    }
}

struct MacPhotoPreviewSheet: View {
    let photo: RecentPhotoItem
    @ObservedObject var vm: ClipShareMacViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            HStack {
                Text(photo.name).font(.headline)
                Spacer()
                Button("Reveal in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([photo.url])
                }
                if let firstPeer = vm.deduplicatedPeers().first {
                    Button("Send to \(firstPeer.name)") {
                        vm.sendURLs([photo.url], to: firstPeer)
                        dismiss()
                    }
                    .buttonStyle(.borderedProminent)
                }
                Button("Close") { dismiss() }
            }

            if let img = NSImage(contentsOf: photo.url) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .padding(20)
        .frame(width: 700, height: 520)
    }
}

extension MainDashboardView {
    private func activeCallDashboardBanner(_ call: ActiveCallBanner) -> some View {
        HStack(spacing: 12) {
            Image(systemName: call.phase.lowercased() == "incoming" ? "phone.arrow.down.left.fill" : "phone.fill")
                .font(.system(size: 16))
                .foregroundStyle(call.phase.lowercased() == "incoming" ? statusGreen : appleBlue)
            VStack(alignment: .leading, spacing: 2) {
                Text("\(call.title) • \(call.appName)")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if call.phase.lowercased() == "active", call.startedAtMs > 0 {
                    TimelineView(.periodic(from: .now, by: 1.0)) { context in
                        let elapsed = max(0, Int(context.date.timeIntervalSince1970) - Int(call.startedAtMs / 1000))
                        Text("\(call.sourceName) • \(String(format: "%02d:%02d:%02d", elapsed / 3600, (elapsed % 3600) / 60, elapsed % 60))")
                            .font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(secondaryText)
                    }
                } else {
                    Text("\(call.sourceName) • \(call.subtitle)")
                        .font(.system(size: 11))
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                }
            }
            Spacer()
            ForEach(call.actions) { act in
                Button(act.label) {
                    vm.performCallAction(sourceId: call.sourceId, notificationId: call.notificationId, action: act.id)
                }
                .buttonStyle(.borderedProminent)
                .tint(act.id.lowercased().contains("decline") || act.id.lowercased().contains("end") ? .red : statusGreen)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
        .background(statusGreen.opacity(0.10))
    }

    private var remoteControlDashboardBanner: some View {
        VStack(spacing: 6) {
            ForEach(vm.remoteSessionSnapshot.pending) { req in
                HStack(spacing: 10) {
                    Image(systemName: "cursorarrow.click.2")
                        .foregroundStyle(.orange)
                    Text("\(req.name) wants to view & control this Mac screen.")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Allow 5m") {
                        vm.decideRemoteControl(requestId: req.id, accept: true)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(statusGreen)
                    .controlSize(.small)
                    Button("Decline") {
                        vm.decideRemoteControl(requestId: req.id, accept: false)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            ForEach(vm.remoteSessionSnapshot.active) { session in
                HStack(spacing: 10) {
                    Image(systemName: "display")
                        .foregroundStyle(appleBlue)
                    Text("Remote control active: \(session.name)")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white)
                    Spacer()
                    Button("Stop Access") {
                        vm.revokeRemoteControl(peerId: session.peerId)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.red)
                    .controlSize(.mini)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.08))
    }

    private var callsTabView: some View {
        let filtered = vm.recentCalls.filter { item in
            searchQuery.isEmpty
                || item.displayName.localizedCaseInsensitiveContains(searchQuery)
                || item.phoneNumber.localizedCaseInsensitiveContains(searchQuery)
                || item.appName.localizedCaseInsensitiveContains(searchQuery)
                || item.callKind.displayLabel.localizedCaseInsensitiveContains(searchQuery)
        }
        return Group {
            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "phone.badge.waveform")
                        .font(.system(size: 32))
                        .foregroundStyle(mutedText)
                    Text("No recent calls captured yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                    Text("Incoming, outgoing, and missed Phone & WhatsApp calls from your connected phone appear here (top 5).")
                        .font(.system(size: 11.5))
                        .foregroundStyle(secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 420)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered.prefix(5)) { call in
                            let isWhatsApp = call.callKind == .whatsapp
                            let kindTint = isWhatsApp ? Color(red: 0x25 / 255, green: 0xD3 / 255, blue: 0x66 / 255) : appleBlue
                            let phaseLabel = call.lastPhase == "missed" ? "Missed"
                                : call.lastPhase == "incoming" ? "Incoming"
                                : call.lastPhase == "outgoing" ? "Outgoing"
                                : call.lastPhase == "active" ? "Active"
                                : "Ended"

                            HStack(spacing: 12) {
                                CachedNotificationIconView(
                                    base64: call.appIconBase64,
                                    isCall: true,
                                    fallbackColor: kindTint
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(call.displayName)
                                            .font(.system(size: 13, weight: .semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)

                                        Label(
                                            isWhatsApp ? "WhatsApp Call" : "Normal Phone Call",
                                            systemImage: isWhatsApp ? "phone.bubble.left.fill" : "phone.fill"
                                        )
                                        .font(.system(size: 10, weight: .bold))
                                        .foregroundStyle(kindTint)
                                        .padding(.horizontal, 7)
                                        .padding(.vertical, 2)
                                        .background(kindTint.opacity(0.16), in: Capsule())
                                    }

                                    HStack(spacing: 6) {
                                        Text(phaseLabel)
                                            .foregroundStyle(call.lastPhase == "missed" ? .red : secondaryText)
                                        if !call.phoneNumber.isEmpty {
                                            Text("• \(call.phoneNumber)")
                                                .foregroundStyle(secondaryText)
                                        }
                                        Text("• \(call.sourceName)")
                                            .foregroundStyle(secondaryText)
                                        Text("• \(Date(timeIntervalSince1970: TimeInterval(call.timestampMs) / 1000.0), style: .time)")
                                            .foregroundStyle(mutedText)
                                    }
                                    .font(.system(size: 11))
                                    .lineLimit(1)
                                }

                                Spacer()

                                HStack(spacing: 6) {
                                    Button {
                                        vm.pendingCallbackEdit = call
                                    } label: {
                                        Image(systemName: "pencil")
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                                    .help("Edit or set phone number")

                                    Button {
                                        vm.callBack(call)
                                    } label: {
                                        Label("Call Back", systemImage: "phone.arrow.up.right.fill")
                                    }
                                    .buttonStyle(.borderedProminent)
                                    .tint(kindTint)
                                    .controlSize(.small)
                                }
                            }
                            .padding(11)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color.white.opacity(0.05))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))
                            )
                        }
                    }
                    .padding(18)
                }
            }
        }
    }

    private var notificationsTabView: some View {
        let filtered = vm.mirroredNotifications.filter { item in
            searchQuery.isEmpty
                || item.appName.localizedCaseInsensitiveContains(searchQuery)
                || item.title.localizedCaseInsensitiveContains(searchQuery)
                || item.message.localizedCaseInsensitiveContains(searchQuery)
                || item.sourceName.localizedCaseInsensitiveContains(searchQuery)
        }
        return Group {
            if filtered.isEmpty {
                VStack(spacing: 8) {
                    Spacer()
                    Image(systemName: "bell.slash")
                        .font(.system(size: 32))
                        .foregroundStyle(mutedText)
                    Text("No mirrored notifications yet.")
                        .font(.system(size: 13))
                        .foregroundStyle(mutedText)
                    Spacer()
                }
            } else {
                ScrollView {
                    LazyVStack(spacing: 8) {
                        ForEach(filtered) { item in
                            HStack(alignment: .top, spacing: 10) {
                                CachedNotificationIconView(
                                    base64: item.appIconBase64,
                                    isCall: item.callNotification,
                                    fallbackColor: item.isRead ? secondaryText : appleBlue
                                )

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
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
                                        Text(Date(timeIntervalSince1970: TimeInterval(item.timestampMs) / 1000.0), style: .time)
                                            .font(.system(size: 10))
                                            .foregroundStyle(mutedText)
                                    }
                                    if !item.title.isEmpty {
                                        Text(item.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(.white)
                                    }
                                    if !item.message.isEmpty {
                                        Text(item.message)
                                            .font(.system(size: 12))
                                            .foregroundStyle(secondaryText)
                                            .lineLimit(3)
                                    }
                                    if item.callNotification && !item.callActions.isEmpty {
                                        HStack(spacing: 6) {
                                            ForEach(item.callActions) { action in
                                                Button(action.label) {
                                                    vm.performCallAction(sourceId: item.sourceId, notificationId: item.notificationId, action: action.id)
                                                }
                                                .buttonStyle(.borderedProminent)
                                                .controlSize(.mini)
                                            }
                                        }
                                        .padding(.top, 4)
                                    }
                                }

                                VStack(spacing: 4) {
                                    Button(item.isRead ? "Unread" : "Read") {
                                        vm.markMirroredNotificationRead(item, read: !item.isRead)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                    Button("Dismiss") {
                                        vm.dismissMirroredNotification(item)
                                    }
                                    .buttonStyle(.bordered)
                                    .controlSize(.mini)
                                }
                            }
                            .padding(10)
                            .background(
                                RoundedRectangle(cornerRadius: 12)
                                    .fill(Color.white.opacity(item.isRead ? 0.03 : 0.07))
                                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.white.opacity(0.08), lineWidth: 1))
                            )
                        }
                    }
                    .padding(18)
                }
            }
        }
    }
}

struct MacCallbackNumberSheet: View {
    let record: RecentCallRecord
    @ObservedObject var vm: ClipShareMacViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var phoneInput: String

    init(record: RecentCallRecord, vm: ClipShareMacViewModel) {
        self.record = record
        self.vm = vm
        _phoneInput = State(initialValue: record.phoneNumber)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: record.callKind == .whatsapp ? "phone.bubble.left.fill" : "phone.fill")
                    .foregroundStyle(record.callKind == .whatsapp ? Color(red: 0x25 / 255, green: 0xD3 / 255, blue: 0x66 / 255) : .blue)
                Text("Call Back \(record.displayName)")
                    .font(.headline)
            }

            Text("Enter the phone number with country code to place this callback from \(record.sourceName):")
                .font(.caption)
                .foregroundStyle(.secondary)

            TextField("+919876543210", text: $phoneInput)
                .textFieldStyle(.roundedBorder)

            HStack {
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("WhatsApp (Phone)") {
                    let num = phoneInput
                    dismiss()
                    vm.callBack(record, overrideNumber: num, forceKind: .whatsapp)
                }
                .buttonStyle(.bordered)
                Button("Phone Call") {
                    let num = phoneInput
                    dismiss()
                    vm.callBack(record, overrideNumber: num, forceKind: .phone)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 400)
        .preferredColorScheme(.dark)
    }
}

struct MacPhoneMirrorSheet: View {
    let peer: DevicePeer
    @ObservedObject var phoneMirrorModel: MacPhoneMirrorObserver
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let status = phoneMirrorModel.status
        let isMatchingPeer = status.active && (status.peerId == nil || status.peerId == peer.id)

        return VStack(spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Phone Screen: \(peer.name)")
                        .font(.headline)
                    Text(isMatchingPeer ? "Live • \(status.fps) FPS" : "Waiting for \(peer.name) to share screen...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Close") { dismiss() }
                    .buttonStyle(.bordered)
            }

            ZStack {
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color.black)
                if isMatchingPeer, let img = status.image {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                        .padding(6)
                } else {
                    VStack(spacing: 10) {
                        ProgressView()
                        Text("Tap 'Share screen' on \(peer.name) to stream to this Mac.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                    }
                    .padding()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16)
        .frame(width: 520, height: 760)
    }
}

struct MacTransferPreviewSheet: View {
    let record: FileTransferRecord
    @ObservedObject var vm: ClipShareMacViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            HStack {
                Text(record.fileName).font(.headline)
                Spacer()
                Button("Open Externally") { vm.openTransferFile(record) }
                Button("Reveal in Finder") { vm.revealTransferInFinder(record) }
                Button("Close") { dismiss() }
            }

            if let path = record.localPath {
                let url = URL(fileURLWithPath: path)
                if record.kind == .pdf {
                    MacPDFKitView(url: url)
                } else if record.kind == .image, let img = NSImage(contentsOf: url) {
                    Image(nsImage: img)
                        .resizable()
                        .scaledToFit()
                } else {
                    Text("Saved at: \(path)")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            }
        }
        .padding(20)
        .frame(width: 720, height: 540)
    }
}

@MainActor
private enum MacDashboardMediaCache {
    static let photoThumbCache: NSCache<NSURL, NSImage> = {
        let cache = NSCache<NSURL, NSImage>()
        cache.countLimit = 120
        return cache
    }()

    static let notificationIconCache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 100
        return cache
    }()

    nonisolated static func decodeThumbnail(for url: URL, maxPixelSize: CGFloat = 360) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixelSize,
        ]
        if let source = CGImageSourceCreateWithURL(url as CFURL, nil),
           let cgImg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) {
            return NSImage(cgImage: cgImg, size: NSSize(width: cgImg.width, height: cgImg.height))
        }
        return NSImage(contentsOf: url)
    }
}

private struct AsyncPhotoThumbnailView: View {
    let url: URL
    @State private var thumbnail: NSImage?

    init(url: URL) {
        self.url = url
        _thumbnail = State(initialValue: MacDashboardMediaCache.photoThumbCache.object(forKey: url as NSURL))
    }

    var body: some View {
        Group {
            if let thumbnail {
                Image(nsImage: thumbnail)
                    .resizable()
                    .scaledToFill()
                    .frame(height: 105)
                    .frame(maxWidth: .infinity)
                    .clipShape(RoundedRectangle(cornerRadius: 10))
            } else {
                RoundedRectangle(cornerRadius: 10)
                    .fill(Color.white.opacity(0.05))
                    .frame(height: 105)
            }
        }
        .task(id: url) {
            let key = url as NSURL
            if let cached = MacDashboardMediaCache.photoThumbCache.object(forKey: key) {
                thumbnail = cached
                return
            }
            let targetUrl = url
            let decoded = await Task.detached(priority: .utility) {
                MacDashboardMediaCache.decodeThumbnail(for: targetUrl)
            }.value
            if !Task.isCancelled, let decoded {
                MacDashboardMediaCache.photoThumbCache.setObject(decoded, forKey: key)
                thumbnail = decoded
            }
        }
    }
}

private struct CachedNotificationIconView: View {
    let base64: String
    let isCall: Bool
    let fallbackColor: Color
    @State private var iconImage: NSImage?

    init(base64: String, isCall: Bool, fallbackColor: Color) {
        self.base64 = base64
        self.isCall = isCall
        self.fallbackColor = fallbackColor
        if !base64.isEmpty {
            _iconImage = State(initialValue: MacDashboardMediaCache.notificationIconCache.object(forKey: base64 as NSString))
        }
    }

    var body: some View {
        Group {
            if let iconImage {
                Image(nsImage: iconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 28, height: 28)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            } else {
                Image(systemName: isCall ? "phone.fill" : "bell.fill")
                    .frame(width: 28, height: 28)
                    .foregroundStyle(fallbackColor)
            }
        }
        .task(id: base64) {
            guard !base64.isEmpty else { return }
            let key = base64 as NSString
            if let cached = MacDashboardMediaCache.notificationIconCache.object(forKey: key) {
                iconImage = cached
                return
            }
            let raw = base64
            let decoded = await Task.detached(priority: .utility) { () -> NSImage? in
                guard let data = Data(base64Encoded: raw),
                      let img = NSImage(data: data) else { return nil }
                return img
            }.value
            if !Task.isCancelled, let decoded {
                MacDashboardMediaCache.notificationIconCache.setObject(decoded, forKey: key)
                iconImage = decoded
            }
        }
    }
}

private struct ActivityConsoleCardView: View {
    @ObservedObject private var logger = ActivityLogger.shared
    @State private var logFilter = ""
    @State private var autoScrollLogs = true

    private let islandColor = Color(red: 0x0E / 255, green: 0x0E / 255, blue: 0x12 / 255).opacity(0.95)
    private let appleBlue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    private let statusGreen = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    private let secondaryText = Color(red: 0x86 / 255, green: 0x86 / 255, blue: 0x8B / 255)
    private let mutedText = Color(red: 0x63 / 255, green: 0x63 / 255, blue: 0x66 / 255)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("📟 Terminal Activity")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white)
                Text("LIVE OUTPUT")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(appleBlue)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(appleBlue.opacity(0.16)))
                Text("\(logger.entries.count) lines")
                    .font(.system(size: 10.5))
                    .foregroundStyle(secondaryText)

                Spacer()

                TextField("Filter logs...", text: $logFilter)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 170)

                Toggle("Auto-scroll", isOn: $autoScrollLogs)
                    .toggleStyle(.checkbox)
                    .font(.system(size: 11))
                    .foregroundStyle(secondaryText)

                Button("Clear") {
                    logger.clear()
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Color.white.opacity(0.04))

            Divider().overlay(Color.white.opacity(0.07))

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 3) {
                        let visible = logger.entries.filter {
                            logFilter.isEmpty || $0.text.localizedCaseInsensitiveContains(logFilter)
                        }
                        ForEach(visible) { entry in
                            HStack(alignment: .top, spacing: 8) {
                                Text("[\(entry.timeString)]")
                                    .foregroundStyle(mutedText)
                                Text(entry.text)
                                    .foregroundStyle(colorForLogLevel(entry.level))
                                    .textSelection(.enabled)
                            }
                            .font(.system(size: 11, design: .monospaced))
                            .id(entry.id)
                        }
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .background(Color.black.opacity(0.45))
                .onChange(of: logger.entries.count) { _, _ in
                    if autoScrollLogs, let last = logger.entries.last {
                        proxy.scrollTo(last.id, anchor: .bottom)
                    }
                }
            }
            .frame(height: 150)
        }
        .background(
            RoundedRectangle(cornerRadius: 18)
                .fill(islandColor)
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Color.white.opacity(0.10), lineWidth: 1))
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private func colorForLogLevel(_ level: ActivityLogLevel) -> Color {
        switch level {
        case .info: return Color(red: 0xE5 / 255, green: 0xE5 / 255, blue: 0xEA / 255)
        case .success: return statusGreen
        case .warn: return .yellow
        case .error: return .red
        }
    }
}
