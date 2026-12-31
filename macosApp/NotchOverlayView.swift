import AppKit
import SwiftUI

struct HardwareNotchView: View {
    @ObservedObject var vm: ClipShareMacViewModel
    unowned let controller: MacNotchWindowController

    @State private var manualHostInput = ""
    @State private var quickNoteText = ""
    @State private var liveClipboardPreview = ""
    @State private var isSystemDarkAppearance: Bool = {
        NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }()

    private let accentBlue = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
    private let accentGreen = Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
    private let accentRed = Color(red: 0xFF / 255, green: 0x45 / 255, blue: 0x3A / 255)
    private let accentAmber = Color(red: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255)

    private var presentation: NotchPresentationState { vm.notchPresentation }
    private var metrics: HardwareNotchMetrics { vm.notchMetrics }
    private var layout: NotchLayoutSpec { vm.notchLayout }
    private var peers: [DevicePeer] { vm.deduplicatedPeers() }
    private var nearbyPeers: [DevicePeer] { vm.discoveredPeers() }

    private var fluidSpring: Animation {
        .spring(response: 0.20, dampingFraction: 0.86, blendDuration: 0.05)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.clear
            if presentation != .hidden && !vm.isNotchHiddenByFullScreen {
                notchBody
                    .frame(width: layout.width, height: layout.height, alignment: .top)
                    .background(
                        NotchLiquidGlassBackground(
                            presentation: presentation,
                            topCornerRadius: layout.topCornerRadius,
                            bottomCornerRadius: layout.bottomCornerRadius,
                            notchHeight: layout.neckHeight,
                            neckWidth: nil,
                            isDragTargeted: vm.notchDragTargeted,
                            isSystemDarkAppearance: isSystemDarkAppearance
                        )
                    )
                    .shadow(
                        color: presentation == .collapsed
                            ? .clear
                            : Color.black.opacity(isSystemDarkAppearance ? 0.48 : 0.34),
                        radius: presentation == .expanded ? 10 : 5,
                        x: 0,
                        y: presentation == .expanded ? 4 : 2
                    )
                    .environment(\.colorScheme, .dark)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(fluidSpring, value: presentation)
        .animation(.easeOut(duration: 0.12), value: vm.selectedNotchTab)
        .animation(.easeInOut(duration: 0.10), value: vm.notchDragTargeted)
        .onAppear {
            refreshClipboardSnapshot()
            updateSystemAppearanceFlag()
        }
        .onReceive(
            DistributedNotificationCenter.default().publisher(for: Notification.Name("AppleInterfaceThemeChangedNotification"))
        ) { _ in
            updateSystemAppearanceFlag()
        }
        .onChange(of: presentation) { _, newValue in
            if newValue == .expanded {
                refreshClipboardSnapshot()
            } else {
                vm.notchShowManualIP = false
                vm.notchShowQuickNote = false
                controller.setKeyFocusAllowed(false)
            }
        }
        .onChange(of: vm.clipboardHistory.count) { _, _ in
            refreshClipboardSnapshot()
        }
    }

    private func updateSystemAppearanceFlag() {
        isSystemDarkAppearance = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
    }

    private func refreshClipboardSnapshot() {
        let current = vm.readMacClipboard().trimmingCharacters(in: .whitespacesAndNewlines)
        if !current.isEmpty {
            liveClipboardPreview = String(current.prefix(240))
        } else if let latest = vm.clipboardHistory.first {
            liveClipboardPreview = latest.preview
        } else {
            liveClipboardPreview = ""
        }
        vm.notchClipboardPreviewLength = liveClipboardPreview.count
    }

    @ViewBuilder
    private var notchBody: some View {
        switch presentation {
        case .hidden, .collapsed:
            collapsedWingsView
                .transition(.opacity)
        case .peek:
            peekView
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
        case .expanded:
            expandedView
                .transition(.opacity.combined(with: .scale(scale: 0.97, anchor: .top)))
        }
    }

    // MARK: - Collapsed Compact Bezel Wings (Standard & Full-Screen Stealth)

    private var statusAccentColor: Color {
        if vm.activeCallBanner != nil { return accentGreen }
        if !vm.activeTransfers.isEmpty { return accentBlue }
        if !vm.remoteSessionSnapshot.active.isEmpty || !vm.remoteSessionSnapshot.pending.isEmpty || !vm.pendingScreenshots.isEmpty {
            return accentAmber
        }
        switch vm.groupConnectionState {
        case .connected: return accentGreen
        case .connecting: return accentAmber
        case .disconnected: return Color.white.opacity(0.38)
        }
    }

    private var collapsedWingsView: some View {
        Group {
            if !metrics.hasHardwareNotch {
                Button {
                    controller.expandInteractive(pin: true)
                } label: {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusAccentColor)
                            .frame(width: 6, height: 6)
                        if !layout.isStealthCollapsed {
                            Text(vm.activeCallBanner != nil ? "Call" : "NearBind")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.92))
                        }
                        if vm.activeCallBanner != nil {
                            Image(systemName: "phone.fill")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(accentGreen)
                        } else if vm.mediaState.hasMedia && vm.mediaState.playing {
                            Image(systemName: "waveform")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(accentGreen)
                        } else if peers.count > 0 {
                            Text("\(peers.count)")
                                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle(accentGreen)
                                .contentTransition(.numericText())
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                HStack(spacing: 0) {
                    if layout.isStealthCollapsed {
                        stealthLeftWing
                        Color.clear
                            .frame(width: metrics.notchWidth, height: layout.neckHeight)
                        stealthRightWing
                    } else {
                        standardLeftWing
                        // Strictly open space behind the physical MacBook Air camera housing
                        Color.clear
                            .frame(width: metrics.notchWidth, height: layout.neckHeight)
                        standardRightWing
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: layout.neckHeight, alignment: .top)
            }
        }
    }

    private var stealthLeftWing: some View {
        Button {
            controller.expandInteractive(pin: true)
        } label: {
            Circle()
                .fill(statusAccentColor)
                .frame(width: 5, height: 5)
                .frame(width: layout.wingWidth, height: layout.neckHeight, alignment: .center)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var stealthRightWing: some View {
        Button {
            controller.expandInteractive(pin: true)
        } label: {
            Group {
                if vm.activeCallBanner != nil {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(accentGreen)
                } else if let transfer = vm.activeTransfers.first {
                    ProgressView(value: transfer.progress)
                        .progressViewStyle(.circular)
                        .controlSize(.mini)
                        .tint(accentBlue)
                } else if vm.mediaState.playing {
                    Image(systemName: "waveform")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(accentGreen)
                } else {
                    Circle()
                        .fill(Color.white.opacity(0.28))
                        .frame(width: 4, height: 4)
                }
            }
            .frame(width: layout.wingWidth, height: layout.neckHeight, alignment: .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var standardLeftWing: some View {
        Button {
            controller.expandInteractive(pin: true)
        } label: {
            HStack(spacing: 0) {
                if vm.activeCallBanner != nil {
                    Image(systemName: "phone.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accentGreen)
                } else if vm.mediaState.hasMedia, let art = vm.mediaArtwork {
                    Image(nsImage: art)
                        .resizable()
                        .scaledToFill()
                        .frame(width: 15, height: 15)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else if vm.mediaState.hasMedia && vm.mediaState.playing {
                    Image(systemName: "music.note")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(accentGreen)
                } else {
                    ZStack {
                        Circle()
                            .fill(statusAccentColor.opacity(0.26))
                            .frame(width: 11, height: 11)
                        Circle()
                            .fill(statusAccentColor)
                            .frame(width: 6, height: 6)
                    }
                }
            }
            .padding(.leading, layout.topCornerRadius + 2)
            .frame(width: layout.wingWidth, height: layout.neckHeight, alignment: .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var standardRightWing: some View {
        Button {
            controller.expandInteractive(pin: true)
        } label: {
            HStack(spacing: 0) {
                if let transfer = vm.activeTransfers.first {
                    ProgressView(value: transfer.progress)
                        .progressViewStyle(.circular)
                        .controlSize(.mini)
                        .tint(accentBlue)
                } else if !vm.remoteSessionSnapshot.active.isEmpty {
                    Image(systemName: "cursorarrow.click.2")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(accentAmber)
                } else if !vm.pendingScreenshots.isEmpty {
                    Text("\(vm.pendingScreenshots.count)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(.black)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(accentAmber, in: Circle())
                        .contentTransition(.numericText())
                } else if vm.mediaState.playing {
                    Image(systemName: "waveform")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accentGreen)
                } else if peers.count > 0 {
                    Text("\(peers.count)")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(accentGreen)
                        .contentTransition(.numericText())
                } else {
                    Image(systemName: "dot.radiowaves.left.and.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.42))
                }
            }
            .padding(.trailing, layout.topCornerRadius + 2)
            .frame(width: layout.wingWidth, height: layout.neckHeight, alignment: .center)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Dynamic Content-Aware Peek View

    private var peekView: some View {
        VStack(spacing: 0) {
            broadTopBezelBar(showControls: false)

            Group {
                if let call = vm.activeCallBanner {
                    notchCallBannerView(call, compact: true)
                } else if let pendingRemote = vm.remoteSessionSnapshot.pending.first {
                    notchRemotePendingRow(pendingRemote)
                } else if vm.hasInteractivePairingPrompt {
                    notchPairingPromptRow
                } else if !vm.activeTransfers.isEmpty {
                    VStack(spacing: 5) {
                        ForEach(vm.activeTransfers.prefix(3)) { transfer in
                            TransferProgressRowView(transfer: transfer, accentBlue: accentBlue, compact: false)
                        }
                        if vm.activeTransfers.count > 3 {
                            Text("+\(vm.activeTransfers.count - 3) more in queue")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.56))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                } else if let alert = vm.notchActivity {
                    HStack(spacing: 9) {
                        Image(systemName: peekAlertIcon(alert.kind))
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(peekTint)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 1.5) {
                            Text(alert.title)
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Text(alert.subtitle)
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.72))
                                .lineLimit(2)
                                .truncationMode(.tail)
                        }
                        Spacer(minLength: 4)
                        if let path = alert.localPath, FileManager.default.fileExists(atPath: path) {
                            Button("Reveal") {
                                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                            }
                            .font(.system(size: 10, weight: .semibold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(glassPillFill, in: Capsule())
                            .overlay(Capsule().stroke(glassCardRim, lineWidth: 0.6))
                            .buttonStyle(.plain)
                            .foregroundStyle(.white)
                        }
                    }
                }
            }
            .padding(.horizontal, layout.topCornerRadius + 10)
            .padding(.top, 7)
            .padding(.bottom, 9)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            controller.expandInteractive(pin: true)
        }
    }

    private var peekTint: Color {
        if !vm.activeTransfers.isEmpty { return accentBlue }
        switch vm.notchActivity?.kind {
        case .success: return accentGreen
        case .error: return accentRed
        case .clipboard: return accentBlue
        case .info, .none: return accentAmber
        }
    }

    private func peekAlertIcon(_ kind: NotchActivityAlert.Kind) -> String {
        switch kind {
        case .success: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        case .clipboard: return "doc.on.clipboard.fill"
        case .info: return "bell.badge.fill"
        }
    }

    // MARK: - Expanded Compact Obsidian Liquid Glass Notch

    private var expandedView: some View {
        VStack(spacing: 0) {
            broadTopBezelBar(showControls: true)

            VStack(spacing: 7) {
                segmentedTabBar

                if let call = vm.activeCallBanner {
                    notchCallBannerView(call, compact: true)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let pendingRemote = vm.remoteSessionSnapshot.pending.first {
                    notchRemotePendingRow(pendingRemote)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                } else if let activeRemote = vm.remoteSessionSnapshot.active.first {
                    notchRemoteActiveRow(activeRemote)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if vm.hasInteractivePairingPrompt {
                    notchPairingPromptRow
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if let pending = vm.pendingScreenshots.first {
                    pendingScreenshotBanner(pending)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                if !vm.activeTransfers.isEmpty {
                    activeTransfersStack
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                switch vm.selectedNotchTab {
                case .notch:
                    mainNotchHubView
                case .tray:
                    trayTabView
                case .calls:
                    callsTabView
                case .devices:
                    devicesTabView
                }
            }
            .padding(.horizontal, layout.topCornerRadius + 8)
            .padding(.top, 6)
            .padding(.bottom, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
    }

    @ViewBuilder
    private func broadTopBezelBar(showControls: Bool) -> some View {
        let sidePad = layout.topCornerRadius + 6
        if metrics.hasHardwareNotch {
            let sideWidth = max(92, (layout.width - metrics.notchWidth) / 2.0 - sidePad)
            HStack(spacing: 0) {
                HStack(spacing: 6) {
                    Circle()
                        .fill(statusAccentColor)
                        .frame(width: 6.5, height: 6.5)
                        .shadow(color: statusAccentColor.opacity(0.65), radius: 3)
                    Text("NearBind")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.94))
                        .lineLimit(1)
                    if let call = vm.activeCallBanner, !call.ended {
                        Text(call.phase == "outgoing" ? "Dialing" : "Call")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(call.phase == "outgoing" ? accentBlue : accentGreen)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background((call.phase == "outgoing" ? accentBlue : accentGreen).opacity(0.18), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: sideWidth, height: layout.neckHeight, alignment: .leading)

                Color.black
                    .frame(width: metrics.notchWidth, height: layout.neckHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                HStack(spacing: 4.5) {
                    Spacer(minLength: 0)
                    if showControls {
                        notchTopControlsCluster
                    } else {
                        Text(peers.isEmpty ? "Ready" : "\(peers.count) online")
                            .font(.system(size: 10, weight: .semibold, design: .rounded))
                            .foregroundStyle(peers.isEmpty ? .white.opacity(0.58) : accentGreen)
                            .lineLimit(1)
                    }
                }
                .frame(width: sideWidth, height: layout.neckHeight, alignment: .trailing)
            }
            .padding(.horizontal, sidePad)
            .frame(width: layout.width, height: layout.neckHeight, alignment: .top)
        } else {
            HStack(spacing: 8) {
                Circle()
                    .fill(statusAccentColor)
                    .frame(width: 6.5, height: 6.5)
                    .shadow(color: statusAccentColor.opacity(0.65), radius: 3)
                Text("NearBind")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.94))
                Text(peers.isEmpty ? "Ready" : "\(peers.count) online")
                    .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(peers.isEmpty ? .white.opacity(0.56) : accentGreen)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(Color.white.opacity(0.08), in: Capsule())
                Spacer(minLength: 4)
                if showControls {
                    notchTopControlsCluster
                }
            }
            .padding(.horizontal, sidePad)
            .frame(width: layout.width, height: layout.neckHeight, alignment: .center)
        }
    }

    private var notchTopControlsCluster: some View {
        HStack(spacing: 4.5) {
            headerIconButton(
                icon: vm.isNotchPinnedOpen ? "pin.fill" : "pin",
                tint: vm.isNotchPinnedOpen ? accentBlue : .white.opacity(0.80),
                help: vm.isNotchPinnedOpen ? "Unpin notch (auto-collapse on leave)" : "Keep notch open"
            ) {
                vm.isNotchPinnedOpen.toggle()
            }

            headerIconButton(
                icon: "eye.slash",
                tint: .white.opacity(0.80),
                help: "Tuck notch for 25 seconds"
            ) {
                controller.tuckTemporarily(seconds: 25)
            }

            headerIconButton(
                icon: "macwindow",
                tint: .white.opacity(0.84),
                help: "Open full NearBind Dashboard"
            ) {
                vm.restoreFromNotchMode()
            }

            headerIconButton(
                icon: "gearshape.fill",
                tint: .white.opacity(0.84),
                help: "NearBind Settings"
            ) {
                controller.openSettingsWindow()
            }
        }
    }

    private var segmentedTabBar: some View {
        HStack(spacing: 5) {
            ForEach(NotchTab.allCases, id: \.self) { tab in
                notchTabPill(tab)
            }

            Spacer(minLength: 4)

            if let alert = vm.notchActivity {
                HStack(spacing: 4) {
                    Circle()
                        .fill(peekTint)
                        .frame(width: 5, height: 5)
                    Text(alert.title)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.88))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(glassPillFill, in: Capsule())
                .overlay(Capsule().stroke(glassCardRim, lineWidth: 0.5))
                .frame(maxWidth: 140, alignment: .trailing)
            }
        }
    }

    private func notchTabPill(_ tab: NotchTab) -> some View {
        let selected = vm.selectedNotchTab == tab
        let badgeCount: Int = {
            switch tab {
            case .notch: return 0
            case .tray: return vm.pendingScreenshots.count + (vm.notchDroppedURLs.isEmpty ? 0 : 1)
            case .calls: return vm.recentCalls.count
            case .devices: return nearbyPeers.count
            }
        }()

        return Button {
            vm.selectedNotchTab = tab
        } label: {
            HStack(spacing: 4) {
                Image(systemName: tabIcon(tab))
                    .font(.system(size: 9, weight: .semibold))
                Text(tab.rawValue)
                    .font(.system(size: 10.5, weight: selected ? .semibold : .medium))
                    .lineLimit(1)
                    .fixedSize()
                if badgeCount > 0 {
                    Text("\(badgeCount)")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(tab == .tray ? Color.black : Color.white)
                        .padding(.horizontal, 4.5)
                        .padding(.vertical, 0.5)
                        .background(
                            tab == .tray ? accentAmber : (selected ? Color.white.opacity(0.24) : accentGreen.opacity(0.36)),
                            in: Capsule()
                        )
                        .contentTransition(.numericText())
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(
                LinearGradient(
                    colors: selected ? [Color.white.opacity(0.16), Color.white.opacity(0.07)] : [.clear],
                    startPoint: .top,
                    endPoint: .bottom
                ),
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .stroke(selected ? glassCardRim : LinearGradient(colors: [.clear], startPoint: .top, endPoint: .bottom), lineWidth: 0.65)
            )
            .foregroundStyle(selected ? .white : .white.opacity(0.58))
        }
        .buttonStyle(.plain)
    }

    private func tabIcon(_ tab: NotchTab) -> String {
        switch tab {
        case .notch: return "sparkles"
        case .tray: return "tray.fill"
        case .calls: return "phone.fill"
        case .devices: return "laptopcomputer.and.iphone"
        }
    }

    private func headerIconButton(icon: String, tint: Color, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 19, height: 19)
                .background(glassPillFill, in: Circle())
                .overlay(Circle().stroke(glassCardRim, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private var glassPillFill: some ShapeStyle {
        LinearGradient(
            colors: [Color.white.opacity(0.16), Color.white.opacity(0.06)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var glassCardFill: some ShapeStyle {
        LinearGradient(
            colors: [Color.white.opacity(0.10), Color.white.opacity(0.035)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var glassCardRim: LinearGradient {
        LinearGradient(
            stops: [
                .init(color: Color.white.opacity(0.28), location: 0.0),
                .init(color: Color(red: 0.75, green: 0.88, blue: 1.0).opacity(0.09), location: 0.52),
                .init(color: Color.white.opacity(0.15), location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    // MARK: - Priority Banners (Calls, Remote Control, Pairing, Screenshots & Transfers)

    private func notchCallBannerView(_ call: ActiveCallBanner, compact: Bool) -> some View {
        let callTint: Color = {
            if call.ended { return accentRed }
            if call.phase == "outgoing" || call.phase == "connecting" { return accentBlue }
            return accentGreen
        }()
        let callIcon: String = {
            if call.ended { return "phone.down.fill" }
            if call.phase == "outgoing" { return "phone.arrow.up.right.fill" }
            return "phone.fill"
        }()

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Image(systemName: callIcon)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(callTint)

                VStack(alignment: .leading, spacing: 1) {
                    Text(call.title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(call.subtitle)
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.72))
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                if call.phase == "active", call.startedAtMs > 0 {
                    TimelineView(.periodic(from: .now, by: 1.0)) { ctx in
                        let elapsed = max(0, Int(ctx.date.timeIntervalSince1970 - Double(call.startedAtMs) / 1000.0))
                        Text(formatCallDuration(elapsed))
                            .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                            .foregroundStyle(accentGreen)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(accentGreen.opacity(0.16), in: Capsule())
                    }
                } else {
                    let badgeText: String = {
                        if call.ended { return "Ended" }
                        switch call.phase {
                        case "incoming": return "Incoming"
                        case "outgoing": return "Dialing…"
                        case "active": return "Live"
                        default: return "Connecting…"
                        }
                    }()
                    Text(badgeText)
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .foregroundStyle(callTint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(callTint.opacity(0.16), in: Capsule())
                }
            }

            if !call.actions.isEmpty && !call.ended {
                HStack(spacing: 5) {
                    if call.phase == "incoming", let ans = call.actions.first(where: { $0.id == "answer" }) {
                        callActionPill(ans.label.isEmpty ? "Answer" : ans.label, tint: accentGreen) {
                            vm.performCallAction(sourceId: call.sourceId, notificationId: call.notificationId, action: "answer")
                        }
                    }
                    if let mute = call.actions.first(where: { $0.id == "mute" || $0.id == "unmute" }) {
                        callActionPill(mute.label.isEmpty ? mute.id.capitalized : mute.label, tint: Color.white.opacity(0.22)) {
                            vm.performCallAction(sourceId: call.sourceId, notificationId: call.notificationId, action: mute.id)
                        }
                    }
                    if let decline = call.actions.first(where: { $0.id == "decline" }) {
                        callActionPill(decline.label.isEmpty ? "Decline" : decline.label, tint: accentRed) {
                            vm.performCallAction(sourceId: call.sourceId, notificationId: call.notificationId, action: "decline")
                        }
                    }
                    if let end = call.actions.first(where: { $0.id == "end" }) {
                        callActionPill(end.label.isEmpty ? "End" : end.label, tint: accentRed) {
                            vm.performCallAction(sourceId: call.sourceId, notificationId: call.notificationId, action: "end")
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(callTint.opacity(0.15), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(callTint.opacity(0.40), lineWidth: 0.7))
    }

    private func callActionPill(_ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(tint, in: Capsule())
                .foregroundStyle(.white)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func formatCallDuration(_ seconds: Int) -> String {
        let h = seconds / 3600
        let m = (seconds % 3600) / 60
        let s = seconds % 60
        return String(format: "%02d:%02d:%02d", h, m, s)
    }

    private func notchRemotePendingRow(_ req: RemoteControlPending) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "cursorarrow.click.2")
                .foregroundStyle(accentAmber)
                .font(.system(size: 12, weight: .semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text("Remote Control Request")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                Text("\(req.name) wants screen & input access")
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
            }
            Spacer()
            Button("Allow 5m") { vm.decideRemoteControl(requestId: req.id, accept: true) }
                .font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(accentBlue, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)
            Button("Decline") { vm.decideRemoteControl(requestId: req.id, accept: false) }
                .font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(Color.white.opacity(0.14), in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(accentAmber.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accentAmber.opacity(0.4), lineWidth: 0.7))
    }

    private func notchRemoteActiveRow(_ active: RemoteControlActive) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "cursorarrow.click.2")
                .foregroundStyle(accentAmber)
                .font(.system(size: 11, weight: .semibold))
            Text("REMOTE ACTIVE • \(active.name)")
                .font(.system(size: 9.5, weight: .bold))
                .foregroundStyle(accentAmber)
                .lineLimit(1)
            Spacer()
            Button("Stop") { vm.revokeRemoteControl(peerId: active.peerId) }
                .font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(accentRed, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(accentAmber.opacity(0.14), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(accentAmber.opacity(0.35), lineWidth: 0.6))
    }

    @ViewBuilder
    private var notchPairingPromptRow: some View {
        if vm.pairingState.role == "unpaired", let invite = vm.pairingState.incoming {
            HStack(spacing: 7) {
                Image(systemName: "lock.shield.fill")
                    .foregroundStyle(accentBlue)
                    .font(.system(size: 12))
                VStack(alignment: .leading, spacing: 1) {
                    Text(invite.code == nil ? "Trust Request from \(invite.name)" : "Pairing Code: \(invite.code ?? "")")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(invite.code == nil ? "Join private sync group?" : "Confirm on admin device")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(1)
                }
                Spacer()
                if invite.code == nil {
                    Button("Trust") { vm.acceptInvite() }
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3.5)
                        .background(accentBlue, in: Capsule())
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                    Button("Decline") { vm.declineInvite() }
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.14), in: Capsule())
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(accentBlue.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accentBlue.opacity(0.4), lineWidth: 0.7))
        } else if vm.pairingState.role == "admin", let out = vm.pairingState.outgoing.first(where: { $0.code != nil }) {
            HStack(spacing: 7) {
                Image(systemName: "checkmark.shield.fill")
                    .foregroundStyle(accentGreen)
                    .font(.system(size: 12))
                VStack(alignment: .leading, spacing: 1) {
                    Text("\(out.name): \(out.code ?? "")")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text("Verify codes match to connect")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.7))
                }
                Spacer()
                Button("Connect") { vm.confirmInvite(out.requestId) }
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(accentGreen, in: Capsule())
                    .foregroundStyle(.black)
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(accentGreen.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accentGreen.opacity(0.4), lineWidth: 0.7))
        }
    }

    private func pendingScreenshotBanner(_ pending: PendingScreenshot) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "camera.viewfinder")
                .foregroundStyle(accentAmber)
                .font(.system(size: 12, weight: .semibold))
            VStack(alignment: .leading, spacing: 1) {
                Text("Screenshot from \(pending.senderName)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(pending.originalName)
                    .font(.system(size: 9.5))
                    .foregroundStyle(.white.opacity(0.68))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer()
            Button("Accept") { vm.acceptScreenshot(pending, alwaysTrust: false) }
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(accentBlue, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)

            Button("Trust") { vm.acceptScreenshot(pending, alwaysTrust: true) }
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 3.5)
                .background(glassPillFill, in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)

            Button {
                vm.dismissScreenshot(pending)
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white.opacity(0.76))
                    .frame(width: 18, height: 18)
                    .background(Color.white.opacity(0.12), in: Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(accentAmber.opacity(0.16), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(accentAmber.opacity(0.38), lineWidth: 0.7))
    }

    private var activeTransfersStack: some View {
        VStack(spacing: 4) {
            ForEach(vm.activeTransfers.prefix(3)) { transfer in
                TransferProgressRowView(transfer: transfer, accentBlue: accentBlue, compact: true)
            }
            if vm.activeTransfers.count > 3 {
                Text("+\(vm.activeTransfers.count - 3) more queued")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.58))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 5)
        .background(glassCardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(glassCardRim, lineWidth: 0.65))
    }

    // MARK: - Tab 1: Compact Bento Media + CoreAudio Volume + ClipShare Hub

    private var mainNotchHubView: some View {
        HStack(alignment: .center, spacing: 10) {
            mediaColumn
                .frame(width: 192, alignment: .leading)

            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.18), .clear],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 1, height: 112)

            clipShareColumn
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: .infinity)
    }

    private var mediaColumn: some View {
        let isMuted = vm.effectiveIsMuted
        let dispVol = isMuted ? Float(0) : vm.effectiveDisplayVolume

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 7) {
                Button {
                    if ["extension", "browserTab", "mediaremote", "native"].contains(vm.mediaState.sourceType) {
                        vm.focusActiveMediaTab()
                    }
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        Group {
                            if let artwork = vm.mediaArtwork {
                                Image(nsImage: artwork)
                                    .resizable()
                                    .scaledToFill()
                            } else {
                                ZStack {
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.14), Color.white.opacity(0.04)],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    )
                                    Image(systemName: vm.mediaState.hasMedia ? "music.note" : "apple.logo")
                                        .font(.system(size: 14, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.46))
                                }
                            }
                        }
                        .frame(width: 34, height: 34)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .stroke(glassCardRim, lineWidth: 0.65)
                        )

                        if vm.mediaState.hasMedia {
                            Image(systemName: mediaAppSymbol)
                                .font(.system(size: 6.5, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 13, height: 13)
                                .background(mediaBadgeColor, in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                                .offset(x: 2, y: 2)
                        }
                    }
                }
                .buttonStyle(.plain)
                .help(vm.mediaState.tabUrl.isEmpty ? "Current Media" : "Focus browser tab")

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(vm.mediaState.hasMedia ? vm.mediaState.title : "No Media")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Text(vm.mediaState.hasMedia ? (vm.mediaState.artist.isEmpty ? vm.mediaState.app : vm.mediaState.artist) : "Browsers / Apps")
                        .font(.system(size: 9))
                        .foregroundStyle(.white.opacity(0.64))
                        .lineLimit(1)

                    HStack(spacing: 4) {
                        Text(vm.mediaState.hasMedia ? "\(vm.mediaState.app) • \(vm.mediaState.status)" : "Ready")
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(vm.mediaState.playing ? (vm.mediaState.buffering ? accentAmber : accentGreen) : .white.opacity(0.46))
                            .lineLimit(1)

                        if vm.mediaState.sessions.count > 1 {
                            Button {
                                showMediaSessionMenu()
                            } label: {
                                HStack(spacing: 1.5) {
                                    Text("\(vm.mediaState.sessions.count)")
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 6.5, weight: .bold))
                                }
                                .font(.system(size: 8, weight: .bold, design: .rounded))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(glassPillFill, in: Capsule())
                                .foregroundStyle(.white.opacity(0.88))
                            }
                            .buttonStyle(.plain)
                            .help("Switch active media tab or app")
                        } else if !vm.mediaState.hasMedia, let runningBrowser = vm.activeRunningBrowserName {
                            Button {
                                vm.requestAndConnectBrowser()
                            } label: {
                                Text("Connect \(runningBrowser)")
                                    .font(.system(size: 7.5, weight: .semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(accentBlue.opacity(0.24), in: Capsule())
                                    .foregroundStyle(accentBlue)
                            }
                            .buttonStyle(.plain)
                            .help("Grant Automation permission or install the NearBind Browser Extension")
                        } else if vm.mediaState.sourceType == "browserTab" && !vm.mediaState.extensionConnected {
                            Button {
                                vm.requestAndConnectBrowser()
                            } label: {
                                Text("Bridge")
                                    .font(.system(size: 7.5, weight: .semibold))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(accentBlue.opacity(0.24), in: Capsule())
                                    .foregroundStyle(accentBlue)
                            }
                            .buttonStyle(.plain)
                            .help("Load browser extension for timeline, tab mute & multi-tab sync")
                        }
                    }
                }
            }

            if vm.mediaState.hasMedia && vm.mediaState.duration > 0 {
                NotchMediaProgressSection(
                    progressModel: vm.progressModel,
                    duration: vm.mediaState.duration,
                    canSeek: vm.mediaState.canSeek,
                    onSeek: { vm.seekMedia(toSeconds: $0) }
                )
            }

            let seekEnabled = !vm.mediaState.hasMedia || vm.mediaState.canSeek
            let skipEnabled = !vm.mediaState.hasMedia || vm.mediaState.canNextPrev

            HStack(spacing: 6) {
                mediaControlIcon("gobackward.10", size: 9.5, enabled: seekEnabled) { vm.controlMedia("seek_-10") }
                mediaControlIcon("backward.fill", size: 10, enabled: skipEnabled) { vm.controlMedia("prev") }
                Button {
                    vm.controlMedia("playpause")
                } label: {
                    Image(systemName: vm.mediaState.playing ? "pause.fill" : "play.fill")
                        .font(.system(size: 10.5, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 26, height: 19)
                        .background(Color.white, in: Capsule())
                        .shadow(color: Color.white.opacity(0.24), radius: 3, y: 1)
                }
                .buttonStyle(.plain)
                mediaControlIcon("forward.fill", size: 10, enabled: skipEnabled) { vm.controlMedia("next") }
                mediaControlIcon("goforward.10", size: 9.5, enabled: seekEnabled) { vm.controlMedia("seek_10") }
            }
            .frame(maxWidth: .infinity, alignment: .center)

            HStack(spacing: 5) {
                Button {
                    vm.toggleEffectiveMute()
                } label: {
                    Image(systemName: isMuted ? "speaker.slash.fill" : volumeIconName(dispVol))
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(isMuted ? accentRed : (vm.volumeControlAvailable ? .white.opacity(0.84) : .white.opacity(0.32)))
                        .frame(width: 13)
                }
                .buttonStyle(.plain)
                .help(isMuted ? "Unmute" : "Mute")

                NotchVolumeSlider(
                    value: Binding(
                        get: { Double(dispVol) },
                        set: { vm.setEffectiveMediaVolume(Float($0)) }
                    ),
                    enabled: vm.mediaState.sourceType == "extension" || vm.volumeControlAvailable
                )
                .frame(height: 12)

                Text((vm.mediaState.sourceType == "extension" || vm.volumeControlAvailable) ? "\(Int(round(dispVol * 100)))%" : "—")
                    .font(.system(size: 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62))
                    .frame(width: 24, alignment: .trailing)
                    .contentTransition(.numericText())
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(glassCardFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(glassCardRim, lineWidth: 0.55))
        }
    }

    private var mediaAppSymbol: String {
        let lowerApp = vm.mediaState.app.lowercased()
        let lowerSite = vm.mediaState.siteName.lowercased()
        if lowerSite.contains("youtube") { return "play.rectangle.fill" }
        if lowerSite.contains("spotify") || lowerApp.contains("spotify") { return "dot.radiowaves.left.and.right" }
        if lowerApp.contains("chrome") || lowerApp.contains("brave") || lowerApp.contains("edge") || lowerApp.contains("firefox") || lowerApp.contains("safari") {
            return "globe"
        }
        return "music.note"
    }

    private var mediaBadgeColor: Color {
        let lowerApp = vm.mediaState.app.lowercased()
        let lowerSite = vm.mediaState.siteName.lowercased()
        if lowerSite.contains("youtube") || lowerSite.contains("netflix") {
            return Color(red: 0xFF / 255, green: 0x00 / 255, blue: 0x33 / 255)
        }
        if lowerSite.contains("spotify") || lowerApp.contains("spotify") {
            return Color(red: 0x1D / 255, green: 0xB9 / 255, blue: 0x54 / 255)
        }
        if lowerApp.contains("music") {
            return Color(red: 0xFA / 255, green: 0x24 / 255, blue: 0x3C / 255)
        }
        return accentBlue
    }

    private func formatMediaTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }

    private func showMediaSessionMenu() {
        vm.notchHasOpenMenu = true
        let menu = NSMenu()
        for session in vm.mediaState.sessions {
            let prefix = session.playing ? "▶ " : "⏸ "
            let label = "\(prefix)\(session.title) (\(session.browserOrApp))"
            let item = NSMenuItem(
                title: String(label.prefix(58)),
                action: #selector(NotchMediaSessionCoordinator.selectSession(_:)),
                keyEquivalent: ""
            )
            item.target = NotchMediaSessionCoordinator.shared
            item.representedObject = session
            item.state = (session.sessionId == vm.mediaState.sessionId) ? .on : .off
            menu.addItem(item)
        }
        NotchMediaSessionCoordinator.shared.viewModel = vm
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        vm.notchHasOpenMenu = false
    }

    private func mediaControlIcon(_ symbol: String, size: CGFloat, enabled: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.90 : 0.30))
                .frame(width: 20, height: 18)
                .background(glassPillFill, in: Circle())
                .overlay(Circle().stroke(glassCardRim, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
    }

    private func volumeIconName(_ volume: Float) -> String {
        if volume <= 0.01 { return "speaker.slash.fill" }
        if volume < 0.34 { return "speaker.wave.1.fill" }
        if volume < 0.67 { return "speaker.wave.2.fill" }
        return "speaker.wave.3.fill"
    }

    private var clipShareColumn: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 3.5) {
                HStack {
                    Text(clipBadgeTitle)
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(accentBlue)
                        .tracking(0.5)
                        .lineLimit(1)
                    Spacer()
                    Button {
                        vm.notchShowQuickNote.toggle()
                        controller.setKeyFocusAllowed(vm.notchShowQuickNote)
                    } label: {
                        Text(vm.notchShowQuickNote ? "Preview" : "Quick Note")
                            .font(.system(size: 8.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.72))
                    }
                    .buttonStyle(.plain)
                }

                if vm.notchShowQuickNote {
                    HStack(spacing: 5) {
                        TextField("Send note...", text: $quickNoteText)
                            .textFieldStyle(.plain)
                            .font(.system(size: 10))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                            .background(Color.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(glassCardRim, lineWidth: 0.55))
                            .onSubmit { submitQuickNote() }

                        Button("Send") { submitQuickNote() }
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3.5)
                            .background(accentBlue, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .foregroundStyle(.white)
                            .buttonStyle(.plain)
                            .disabled(quickNoteText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                } else {
                    Text(liveClipboardPreview.isEmpty ? "Copy text to sync across devices..." : liveClipboardPreview)
                        .font(.system(size: 10))
                        .foregroundStyle(liveClipboardPreview.isEmpty ? .white.opacity(0.40) : .white.opacity(0.90))
                        .lineLimit(2)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, minHeight: 26, alignment: .topLeading)
                }
            }
            .padding(7)
            .background(glassCardFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(glassCardRim, lineWidth: 0.6))

            HStack(spacing: 5) {
                Button {
                    refreshClipboardSnapshot()
                    vm.syncClipboardFromNotch()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "doc.on.clipboard")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text("Sync Clip")
                            .lineLimit(1)
                            .fixedSize()
                    }
                    .font(.system(size: 10, weight: .semibold))
                    .padding(.horizontal, 8.5)
                    .padding(.vertical, 5)
                    .background(accentBlue, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(Color.white.opacity(0.28), lineWidth: 0.5)
                    )
                    .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .fixedSize()

                if peers.count == 1, let single = peers.first {
                    Button {
                        vm.pickAndSendFiles(to: single, allowFolders: true)
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Send File")
                                .lineLimit(1)
                                .fixedSize()
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 5)
                        .background(glassPillFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(glassCardRim, lineWidth: 0.6))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                } else {
                    Button {
                        showSendFileMenu()
                    } label: {
                        HStack(spacing: 3.5) {
                            Image(systemName: "paperplane.fill")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text("Send")
                                .lineLimit(1)
                                .fixedSize()
                            Image(systemName: "chevron.down")
                                .font(.system(size: 7.5, weight: .bold))
                        }
                        .font(.system(size: 10, weight: .semibold))
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 5)
                        .background(glassPillFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(glassCardRim, lineWidth: 0.6))
                        .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                    .fixedSize()
                }

                Spacer(minLength: 2)

                Button {
                    vm.openDownloadFolderInFinder()
                } label: {
                    Image(systemName: "folder.fill")
                        .font(.system(size: 10))
                        .frame(width: 24, height: 24)
                        .background(glassPillFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(glassCardRim, lineWidth: 0.55))
                        .foregroundStyle(.white.opacity(0.84))
                }
                .buttonStyle(.plain)
                .help("Open NearBind Downloads folder")
            }
        }
    }

    private func showSendFileMenu() {
        vm.notchHasOpenMenu = true
        let menu = NSMenu()
        if peers.isEmpty {
            let empty = NSMenuItem(title: "No Connected Devices", action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        } else {
            for peer in peers {
                let item = NSMenuItem(title: "Send to \(peer.name)...", action: #selector(NotchSendMenuCoordinator.sendToPeer(_:)), keyEquivalent: "")
                item.target = NotchSendMenuCoordinator.shared
                item.representedObject = peer
                menu.addItem(item)
            }
            menu.addItem(NSMenuItem.separator())
            let allItem = NSMenuItem(title: "Broadcast to All (\(peers.count))...", action: #selector(NotchSendMenuCoordinator.broadcastAll), keyEquivalent: "")
            allItem.target = NotchSendMenuCoordinator.shared
            menu.addItem(allItem)
        }
        NotchSendMenuCoordinator.shared.viewModel = vm
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        vm.notchHasOpenMenu = false
    }

    private var clipBadgeTitle: String {
        if let first = vm.clipboardHistory.first {
            return "CLIPBOARD • \(first.senderName.uppercased())"
        }
        return "MAC CLIPBOARD"
    }

    private func submitQuickNote() {
        let trimmed = quickNoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        vm.broadcastText(trimmed)
        quickNoteText = ""
        vm.notchShowQuickNote = false
        controller.setKeyFocusAllowed(false)
    }

    // MARK: - Tab 2: Tray (Drop Zone + Recent Files & Transfers)

    private var trayTabView: some View {
        Group {
            if !vm.notchDroppedURLs.isEmpty {
                droppedDeliveryView
            } else {
                HStack(spacing: 9) {
                    Button {
                        vm.pickAndSendFilesToAll(allowFolders: true)
                    } label: {
                        VStack(spacing: 4) {
                            Image(systemName: vm.notchDragTargeted ? "arrow.down.doc.fill" : "tray.and.arrow.down.fill")
                                .font(.system(size: 17, weight: .semibold))
                                .foregroundStyle(vm.notchDragTargeted ? accentBlue : .white.opacity(0.88))
                            Text(vm.notchDragTargeted ? "Release" : "Drop Files")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white)
                            Text("Click to send")
                                .font(.system(size: 9))
                                .foregroundStyle(.white.opacity(0.54))
                        }
                        .frame(width: 114)
                        .frame(maxHeight: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .fill(vm.notchDragTargeted ? accentBlue.opacity(0.22) : Color.white.opacity(0.05))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 11, style: .continuous)
                                .strokeBorder(
                                    vm.notchDragTargeted ? accentBlue : Color.white.opacity(0.18),
                                    style: StrokeStyle(lineWidth: 1.0, dash: [4, 3])
                                )
                        )
                    }
                    .buttonStyle(.plain)

                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text("Recent Transfers")
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.90))
                            Spacer()
                            Button("Folder") {
                                vm.openDownloadFolderInFinder()
                            }
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(accentBlue)
                            .buttonStyle(.plain)
                        }

                        if vm.transferHistory.isEmpty {
                            Text("No transfers yet.")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.white.opacity(0.46))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        } else if vm.transferHistory.count <= 3 {
                            VStack(spacing: 4) {
                                ForEach(vm.transferHistory.prefix(3)) { rec in
                                    trayRecordRow(rec)
                                }
                            }
                            .frame(maxHeight: .infinity, alignment: .top)
                        } else {
                            ScrollView {
                                VStack(spacing: 4) {
                                    ForEach(vm.transferHistory.prefix(16)) { rec in
                                        trayRecordRow(rec)
                                    }
                                }
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var droppedDeliveryView: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Image(systemName: "doc.on.doc.fill")
                    .foregroundStyle(accentBlue)
                    .font(.system(size: 11))
                Text("\(vm.notchDroppedURLs.count) Ready to Send")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
                Button("Cancel") {
                    vm.notchDroppedURLs = []
                }
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .buttonStyle(.plain)
            }

            Text(vm.notchDroppedURLs.map(\.lastPathComponent).joined(separator: ", "))
                .font(.system(size: 10))
                .foregroundStyle(.white.opacity(0.70))
                .lineLimit(1)
                .truncationMode(.middle)

            if peers.isEmpty {
                Text("No connected devices yet. Switch to Devices to add an IP.")
                    .font(.system(size: 10))
                    .foregroundStyle(accentAmber)
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button {
                            vm.sendNotchDroppedURLs(to: nil)
                        } label: {
                            Label("All (\(peers.count))", systemImage: "dot.radiowaves.left.and.right")
                                .font(.system(size: 10, weight: .semibold))
                                .padding(.horizontal, 10).padding(.vertical, 5)
                                .background(accentBlue, in: Capsule())
                                .foregroundStyle(.white)
                        }
                        .buttonStyle(.plain)

                        ForEach(peers) { peer in
                            Button {
                                vm.sendNotchDroppedURLs(to: peer)
                            } label: {
                                Label(peer.name, systemImage: peerSymbol(peer.os))
                                    .font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(glassPillFill, in: Capsule())
                                    .overlay(Capsule().stroke(glassCardRim, lineWidth: 0.6))
                                    .foregroundStyle(.white)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(9)
        .background(glassCardFill, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(glassCardRim, lineWidth: 0.65))
    }

    private func trayRecordRow(_ rec: FileTransferRecord) -> some View {
        HStack(spacing: 6) {
            Image(systemName: rec.direction == .sent ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .font(.system(size: 11))
                .foregroundStyle(rec.status == .failed ? accentRed : (rec.direction == .sent ? accentBlue : accentGreen))

            VStack(alignment: .leading, spacing: 1) {
                Text(rec.fileName)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text("\(rec.peerName) • \(ByteCountFormatter.string(fromByteCount: rec.byteCount, countStyle: .file))")
                    .font(.system(size: 8.5))
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)
            }

            Spacer()

            if rec.status == .failed {
                Text("Failed")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(accentRed)
            } else if rec.localPath != nil {
                Button("Open") { vm.openTransferFile(rec) }
                    .font(.system(size: 9, weight: .semibold))
                    .padding(.horizontal, 6).padding(.vertical, 2.5)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)

                Button {
                    vm.revealTransferInFinder(rec)
                } label: {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                        .padding(3)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(glassCardFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).stroke(glassCardRim, lineWidth: 0.5))
    }

    // MARK: - Tab 3: Combined Recent Calls Tray (Top 5 Phone & WhatsApp Calls)

    private var callsTabView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Recent Calls (Top 5)")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.84))
                Spacer()
                if !vm.recentCalls.isEmpty {
                    Button("Clear") {
                        vm.clearRecentCalls()
                    }
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.72))
                    .buttonStyle(.plain)
                }
            }

            if vm.recentCalls.isEmpty {
                Spacer()
                Text("No recent phone or WhatsApp calls captured yet.")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .center)
                Spacer()
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: 4) {
                        ForEach(vm.recentCalls.prefix(5)) { call in
                            notchCallHistoryRow(call)
                        }
                    }
                }
                .frame(maxHeight: 158)
            }
        }
    }

    private func notchCallHistoryRow(_ call: RecentCallRecord) -> some View {
        let isWhatsApp = call.callKind == .whatsapp
        let kindTint = isWhatsApp ? Color(red: 0x25 / 255, green: 0xD3 / 255, blue: 0x66 / 255) : accentBlue
        let phaseLabel = call.lastPhase == "missed" ? "Missed"
            : call.lastPhase == "incoming" ? "Incoming"
            : call.lastPhase == "outgoing" ? "Outgoing"
            : "Call"

        return HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(kindTint.opacity(0.18))
                    .frame(width: 24, height: 24)
                Image(systemName: isWhatsApp ? "phone.bubble.left.fill" : "phone.fill")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(kindTint)
            }

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(call.displayName)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Text(isWhatsApp ? "WhatsApp" : "Phone")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(kindTint)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(kindTint.opacity(0.16), in: Capsule())
                }
                HStack(spacing: 4) {
                    Text(phaseLabel)
                        .foregroundStyle(call.lastPhase == "missed" ? accentRed : .white.opacity(0.62))
                    if !call.phoneNumber.isEmpty && call.phoneNumber != call.displayName {
                        Text("• \(call.phoneNumber)")
                            .foregroundStyle(.white.opacity(0.54))
                    }
                    Text("• \(Date(timeIntervalSince1970: TimeInterval(call.timestampMs) / 1000.0), style: .time)")
                        .foregroundStyle(.white.opacity(0.50))
                }
                .font(.system(size: 9))
                .lineLimit(1)
            }

            Spacer(minLength: 4)

            Button {
                vm.callBack(call)
            } label: {
                HStack(spacing: 3.5) {
                    Image(systemName: "phone.arrow.up.right.fill")
                        .font(.system(size: 8.5, weight: .bold))
                    Text("Call Back")
                        .font(.system(size: 9.5, weight: .semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(kindTint, in: Capsule())
                .foregroundStyle(isWhatsApp ? Color.black : Color.white)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4.5)
        .background(glassCardFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(glassCardRim, lineWidth: 0.5))
    }

    // MARK: - Tab 4: Connected Devices & Network Control

    private var devicesTabView: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(vm.discoveryManager.networkAvailable ? "LAN Discovery Active" : "Network Unavailable")
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(vm.discoveryManager.networkAvailable ? accentGreen : accentRed)

                Spacer()

                if vm.notchShowManualIP {
                    HStack(spacing: 4) {
                        TextField("192.168.1.x", text: $manualHostInput)
                            .textFieldStyle(.plain)
                            .font(.system(size: 10))
                            .foregroundStyle(.white)
                            .frame(width: 96)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 3.5)
                            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .onSubmit { addManualHost() }

                        Button("Add") { addManualHost() }
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 7).padding(.vertical, 3.5)
                            .background(accentBlue, in: Capsule())
                            .foregroundStyle(.white)
                            .buttonStyle(.plain)

                        Button {
                            vm.notchShowManualIP = false
                            controller.setKeyFocusAllowed(false)
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundStyle(.white.opacity(0.70))
                        }
                        .buttonStyle(.plain)
                    }
                } else {
                    Button {
                        vm.notchShowManualIP = true
                        controller.setKeyFocusAllowed(true)
                    } label: {
                        Label("Add IP", systemImage: "plus")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 7.5).padding(.vertical, 3.5)
                            .background(glassPillFill, in: Capsule())
                            .overlay(Capsule().stroke(glassCardRim, lineWidth: 0.5))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)

                    Button {
                        vm.discoveryManager.triggerImmediateScan()
                        vm.refreshGroupMembers()
                        vm.showToast("Scanning Wi-Fi...")
                    } label: {
                        Label("Scan", systemImage: "arrow.clockwise")
                            .font(.system(size: 9.5, weight: .semibold))
                            .padding(.horizontal, 7.5).padding(.vertical, 3.5)
                            .background(glassPillFill, in: Capsule())
                            .overlay(Capsule().stroke(glassCardRim, lineWidth: 0.5))
                            .foregroundStyle(.white)
                    }
                    .buttonStyle(.plain)
                }
            }

            if nearbyPeers.isEmpty {
                VStack(spacing: 4) {
                    Text("No NearBind devices found on Wi-Fi")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.78))
                    Text("Open NearBind on another device or add an IP.")
                        .font(.system(size: 9.5))
                        .foregroundStyle(.white.opacity(0.50))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if nearbyPeers.count <= 3 {
                VStack(spacing: 5) {
                    ForEach(nearbyPeers) { peer in
                        devicePeerRow(peer)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
            } else {
                ScrollView {
                    VStack(spacing: 5) {
                        ForEach(nearbyPeers) { peer in
                            devicePeerRow(peer)
                        }
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func devicePeerRow(_ peer: DevicePeer) -> some View {
        let isTrusted = vm.pairingState.peers.contains(where: { $0.id == peer.id })
        let groupMember = vm.groupMembers.first(where: { $0.id == peer.id })

        let isDesktop = peer.os.localizedCaseInsensitiveContains("win")
            || peer.os.localizedCaseInsensitiveContains("mac")
            || peer.os.localizedCaseInsensitiveContains("linux")

        return HStack(spacing: 7) {
            Image(systemName: peerSymbol(peer.os))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(isTrusted ? accentGreen : (groupMember != nil ? accentBlue : .white.opacity(0.65)))
                .frame(width: 20)

            VStack(alignment: .leading, spacing: 1) {
                Text(peer.name)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("\(peer.os.uppercased()) • \(peer.host):\(peer.port)")
                    .font(.system(size: 9))
                    .foregroundStyle(.white.opacity(0.56))
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if isTrusted {
                Button("Clip") {
                    let clip = vm.readMacClipboard()
                    if clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        vm.showToast("Mac clipboard is empty")
                    } else {
                        vm.sendText(clip, to: peer)
                    }
                }
                .font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 7).padding(.vertical, 3.5)
                .background(Color.white.opacity(0.12), in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)

                Button("Ping") { vm.pingPeer(peer) }
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 7).padding(.vertical, 3.5)
                    .background(Color.white.opacity(0.12), in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)

                if !isDesktop {
                    Button("View") { vm.openPhoneMirrorViewer(for: peer) }
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                }

                Button("Send") { vm.pickAndSendFiles(to: peer, allowFolders: true) }
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(accentBlue, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
            } else if let member = groupMember, member.online {
                Button("Text") {
                    let clip = vm.readMacClipboard()
                    if !clip.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        vm.sendTextToGroupMember(clip, target: member)
                    } else {
                        vm.showToast("Mac clipboard is empty")
                    }
                }
                .font(.system(size: 9.5, weight: .semibold))
                .padding(.horizontal, 7).padding(.vertical, 3.5)
                .background(Color.white.opacity(0.12), in: Capsule())
                .foregroundStyle(.white)
                .buttonStyle(.plain)

                if !isDesktop {
                    Button("View") { vm.openPhoneMirrorViewer(forGroupMember: member) }
                        .font(.system(size: 9.5, weight: .semibold))
                        .padding(.horizontal, 7).padding(.vertical, 3.5)
                        .background(Color.white.opacity(0.12), in: Capsule())
                        .foregroundStyle(.white)
                        .buttonStyle(.plain)
                }

                Button("Send") { vm.pickAndSendFilesToGroupMember(member) }
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(accentBlue, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
            } else if vm.pairingState.role == "admin" {
                Button("Invite") { vm.invite(peer) }
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(accentBlue, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
            } else if vm.pairingState.role == "unpaired" {
                Button("Invite") { vm.becomeAdminAndInvite(peer) }
                    .font(.system(size: 9.5, weight: .semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3.5)
                    .background(accentBlue, in: Capsule())
                    .foregroundStyle(.white)
                    .buttonStyle(.plain)
            } else {
                Text("Unpaired")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.62))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(Color.white.opacity(0.10), in: Capsule())
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(glassCardFill, in: RoundedRectangle(cornerRadius: 8.5, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 8.5, style: .continuous).stroke(glassCardRim, lineWidth: 0.55))
    }

    private func addManualHost() {
        let host = manualHostInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !host.isEmpty else { return }
        vm.discoveryManager.addManualPeer(ip: host)
        manualHostInput = ""
        vm.notchShowManualIP = false
        controller.setKeyFocusAllowed(false)
        vm.showToast("Probing \(host)...")
    }

    private func peerSymbol(_ os: String) -> String {
        let lower = os.lowercased()
        if lower.contains("win") { return "desktopcomputer" }
        if lower.contains("mac") { return "laptopcomputer" }
        return "iphone"
    }

    private func shortPeerName(_ name: String) -> String {
        if let first = name.split(separator: " ").first {
            return String(first)
        }
        return name
    }
}

private struct TransferProgressRowView: View {
    let transfer: ActiveTransferProgress
    let accentBlue: Color
    let compact: Bool

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: transfer.direction == .sent ? "arrow.up.circle.fill" : "arrow.down.circle.fill")
                .font(.system(size: compact ? 13 : 15))
                .foregroundStyle(accentBlue)

            VStack(alignment: .leading, spacing: 2.5) {
                HStack(spacing: 6) {
                    Text("\(transfer.direction == .sent ? "Sending" : "Receiving") \(transfer.fileName)")
                        .font(.system(size: compact ? 10.5 : 11.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.middle)

                    Spacer(minLength: 4)

                    if !compact && transfer.totalBytes > 0 {
                        Text(
                            "\(ByteCountFormatter.string(fromByteCount: transfer.bytesTransferred, countStyle: .file)) / \(ByteCountFormatter.string(fromByteCount: transfer.totalBytes, countStyle: .file))"
                        )
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                    }

                    Text("\(Int(round(transfer.progress * 100)))%")
                        .font(.system(size: compact ? 10 : 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(accentBlue)
                        .contentTransition(.numericText())
                }

                ProgressView(value: transfer.progress)
                    .tint(accentBlue)
                    .animation(.easeOut(duration: 0.14), value: transfer.progress)
            }
        }
    }
}

private struct NotchVolumeSlider: View {
    @Binding var value: Double
    let enabled: Bool
    var knobSize: CGFloat = 11
    var trackHeight: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let clamped = min(max(value, 0), 1)
            let fillWidth = max(0, min(w, w * CGFloat(clamped)))

            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(height: trackHeight)

                Capsule()
                    .fill(enabled ? Color.white : Color.white.opacity(0.35))
                    .frame(width: fillWidth, height: trackHeight)

                if enabled {
                    Circle()
                        .fill(Color.white)
                        .frame(width: knobSize, height: knobSize)
                        .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
                        .offset(x: max(0, min(w - knobSize, fillWidth - knobSize / 2)))
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        guard enabled else { return }
                        let pct = min(max(gesture.location.x / w, 0), 1)
                        value = Double(pct)
                    }
            )
        }
    }
}

// MARK: - Menu Bar Popover

struct MenuBarPopoverView: View {
    @ObservedObject var vm: ClipShareMacViewModel
    let onOpenMainWindow: () -> Void

    @State private var quickText = ""

    var body: some View {
        let uniquePeers = vm.deduplicatedPeers()

        VStack(alignment: .leading, spacing: 12) {
            HStack {
                let connColor: Color = {
                    switch vm.groupConnectionState {
                    case .connected: return Color(red: 0x30 / 255, green: 0xD1 / 255, blue: 0x58 / 255)
                    case .connecting: return Color(red: 0xFF / 255, green: 0x9F / 255, blue: 0x0A / 255)
                    case .disconnected: return Color.secondary
                    }
                }()
                let connLabel: String = {
                    switch vm.groupConnectionState {
                    case .connected: return "\(uniquePeers.count) connected"
                    case .connecting: return "Reconnecting"
                    case .disconnected: return vm.pairingState.role == "unpaired" ? "Not paired" : "Offline"
                    }
                }()
                Circle()
                    .fill(connColor)
                    .frame(width: 8, height: 8)
                Text("NearBind")
                    .font(.headline)
                Spacer()
                Text(connLabel)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(connColor)
            }

            Toggle("Show Top MacBook Notch", isOn: $vm.alwaysShowNotch)
                .toggleStyle(.switch)
                .controlSize(.small)

            HStack(spacing: 6) {
                TextField("Quick send text...", text: $quickText)
                    .textFieldStyle(.roundedBorder)
                Button("Send") {
                    vm.broadcastText(quickText)
                    quickText = ""
                }
                .disabled(quickText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || uniquePeers.isEmpty)
            }

            if !uniquePeers.isEmpty {
                Divider()
                Text("Connected Devices")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                ForEach(uniquePeers) { peer in
                    let isDesktop = peer.os.localizedCaseInsensitiveContains("win")
                        || peer.os.localizedCaseInsensitiveContains("mac")
                        || peer.os.localizedCaseInsensitiveContains("linux")
                    HStack {
                        Image(systemName: isDesktop ? "desktopcomputer" : "iphone")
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
                Button("Dashboard") {
                    onOpenMainWindow()
                }
                .buttonStyle(.borderedProminent)

                Button("Notch") {
                    vm.enterNotchMode()
                }

                Button("Scan") {
                    vm.discoveryManager.triggerImmediateScan()
                }

                Spacer()

                Button("Settings") {
                    MacNotchWindowController.shared.openSettingsWindow()
                }

                Button("Quit") {
                    vm.stopAllServices()
                    NSApp.terminate(nil)
                }
            }
        }
        .padding(14)
        .frame(width: 348)
    }
}

@MainActor
private final class NotchMediaSessionCoordinator: NSObject {
    static let shared = NotchMediaSessionCoordinator()
    weak var viewModel: ClipShareMacViewModel?

    @objc func selectSession(_ sender: NSMenuItem) {
        guard let session = sender.representedObject as? MediaSessionItem else { return }
        viewModel?.selectMediaSession(session)
    }
}

@MainActor
private final class NotchSendMenuCoordinator: NSObject {
    static let shared = NotchSendMenuCoordinator()
    weak var viewModel: ClipShareMacViewModel?

    @objc func sendToPeer(_ sender: NSMenuItem) {
        guard let peer = sender.representedObject as? DevicePeer else { return }
        viewModel?.pickAndSendFiles(to: peer, allowFolders: true)
    }

    @objc func broadcastAll() {
        viewModel?.pickAndSendFilesToAll(allowFolders: true)
    }
}

private struct NotchMediaProgressSection: View {
    @ObservedObject var progressModel: MediaProgressModel
    let duration: Double
    let canSeek: Bool
    let onSeek: (Double) -> Void

    var body: some View {
        let dur = max(duration, 1)
        let cur = min(max(progressModel.seconds, 0), dur)
        VStack(spacing: 1.5) {
            NotchVolumeSlider(
                value: Binding(
                    get: { cur / dur },
                    set: { ratio in onSeek(ratio * dur) }
                ),
                enabled: canSeek,
                knobSize: 8,
                trackHeight: 3
            )
            .frame(height: 9)

            HStack {
                Text(formatTime(cur))
                Spacer()
                Text(formatTime(dur))
            }
            .font(.system(size: 8, weight: .medium, design: .monospaced))
            .foregroundStyle(.white.opacity(0.54))
        }
    }

    private func formatTime(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}
