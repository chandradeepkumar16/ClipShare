import AppKit
import Combine
import CoreGraphics
import SwiftUI

enum NotchTab: String, CaseIterable {
    case notch = "Notch"
    case tray = "Tray"
    case devices = "Devices"
}

enum NotchPresentationState: Equatable {
    case hidden
    case collapsed
    case peek
    case expanded
}

struct NotchActivityAlert: Equatable {
    enum Kind: Equatable {
        case info
        case success
        case error
        case clipboard
    }

    let id = UUID()
    let title: String
    let subtitle: String
    let kind: Kind
    let localPath: String?
}

final class ClipShareNotchPanel: NSPanel {
    var allowsKeyFocus = false

    override var canBecomeKey: Bool { allowsKeyFocus }
    override var canBecomeMain: Bool { false }

    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

@MainActor
final class MacNotchWindowController: NSObject {
    static let shared = MacNotchWindowController()

    private var panel: ClipShareNotchPanel?
    private var containerView: NotchHostContainerView?
    private var hostingView: NSHostingView<HardwareNotchView>?
    private weak var viewModel: ClipShareMacViewModel?

    private var cancellables = Set<AnyCancellable>()
    private var hoverExpandWork: DispatchWorkItem?
    private var hoverCollapseWork: DispatchWorkItem?
    private var shrinkPanelFrameWork: DispatchWorkItem?
    private var tuckRestoreWork: DispatchWorkItem?
    private var contextDebounceWork: DispatchWorkItem?

    private(set) var isVisible = false
    var openMainWindowAction: (() -> Void)?
    var openSettingsAction: (() -> Void)?

    private override init() {
        super.init()
        observeSystemEvents()
    }

    func attach(
        viewModel: ClipShareMacViewModel,
        openMainWindow: @escaping () -> Void,
        openSettings: @escaping () -> Void
    ) {
        let firstAttach = (self.viewModel !== viewModel)
        self.viewModel = viewModel
        self.openMainWindowAction = openMainWindow
        self.openSettingsAction = openSettings

        if firstAttach {
            bindViewModel(viewModel)
        }

        refreshFullScreenContext()

        if (viewModel.isNotchMode || viewModel.alwaysShowNotch) && !viewModel.isNotchHiddenByFullScreen {
            showPanel(initialState: viewModel.isNotchMode ? .expanded : .collapsed)
        }
    }

    func showPanel(initialState: NotchPresentationState? = nil) {
        guard let vm = viewModel else { return }

        let targetState: NotchPresentationState
        if let initialState {
            targetState = initialState
        } else if vm.notchPresentation == .hidden {
            targetState = .collapsed
        } else {
            targetState = vm.notchPresentation
        }

        vm.notchMetrics = NotchGeometryHelper.metrics()
        vm.notchPresentation = targetState
        vm.recomputeNotchLayout(animated: false)

        if panel == nil {
            createPanel(vm: vm)
        }

        applyPanelFrameImmediately(for: targetState, layout: vm.notchLayout, metrics: vm.notchMetrics)
        if !vm.isNotchHiddenByFullScreen {
            panel?.orderFrontRegardless()
            isVisible = true
        }
    }

    func hidePanel() {
        hoverExpandWork?.cancel()
        hoverCollapseWork?.cancel()
        shrinkPanelFrameWork?.cancel()
        panel?.orderOut(nil)
        isVisible = false
        viewModel?.notchPresentation = .hidden
    }

    func enterNotchMode() {
        guard let vm = viewModel else { return }
        vm.isNotchMode = true
        vm.isNotchHovered = false
        vm.isNotchHiddenByFullScreen = false
        showPanel(initialState: .expanded)
        let exitedFullScreen = hideDashboardWindows()

        let collapseDelay: TimeInterval = exitedFullScreen ? 3.5 : 2.6
        DispatchQueue.main.asyncAfter(deadline: .now() + collapseDelay) { [weak self] in
            guard let self, let vm = self.viewModel else { return }
            if !vm.isNotchHovered && !vm.notchDragTargeted && vm.pendingScreenshots.isEmpty && !vm.isNotchPinnedOpen {
                self.collapseToRestingState()
            }
        }
    }

    func restoreDashboard() {
        guard let vm = viewModel else { return }
        vm.isNotchMode = false
        vm.isNotchPinnedOpen = false
        if vm.alwaysShowNotch && !vm.isNotchHiddenByFullScreen {
            withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                vm.notchPresentation = .collapsed
            }
            vm.recomputeNotchLayout()
            syncPanelFrame(for: .collapsed, layout: vm.notchLayout, metrics: vm.notchMetrics)
        } else {
            hidePanel()
        }

        NSApp.activate(ignoringOtherApps: true)
        if let mainWin = findMainDashboardWindow() {
            if mainWin.isMiniaturized {
                mainWin.deminiaturize(nil)
            }
            mainWin.makeKeyAndOrderFront(nil)
        } else {
            openMainWindowAction?()
        }
    }

    func openSettingsWindow() {
        NSApp.activate(ignoringOtherApps: true)
        openSettingsAction?()
    }

    func tuckTemporarily(seconds: TimeInterval = 25) {
        guard let vm = viewModel else { return }
        tuckRestoreWork?.cancel()
        vm.isNotchHovered = false
        vm.isNotchPinnedOpen = false
        vm.isNotchTucked = true
        withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
            vm.notchPresentation = .collapsed
        }
        vm.recomputeNotchLayout()
        panel?.alphaValue = 0.08
        scheduleFrameTrim(for: .collapsed, layout: vm.notchLayout, metrics: vm.notchMetrics)

        let work = DispatchWorkItem { [weak self] in
            guard let self, let vm = self.viewModel else { return }
            vm.isNotchTucked = false
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.28
                self.panel?.animator().alphaValue = 1.0
            }
        }
        tuckRestoreWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: work)
    }

    func wakeNotchIfNeeded() {
        guard let vm = viewModel else { return }
        tuckRestoreWork?.cancel()
        tuckRestoreWork = nil
        if vm.isNotchTucked {
            vm.isNotchTucked = false
        }
        panel?.alphaValue = 1.0
        if (vm.alwaysShowNotch || vm.isNotchMode) && !vm.isNotchHiddenByFullScreen && panel?.isVisible == false {
            panel?.orderFrontRegardless()
            isVisible = true
        }
    }

    func expandInteractive(tab: NotchTab? = nil, pin: Bool = false) {
        guard let vm = viewModel else { return }
        tuckRestoreWork?.cancel()
        vm.isNotchTucked = false
        vm.isNotchHiddenByFullScreen = false
        panel?.alphaValue = 1.0
        shrinkPanelFrameWork?.cancel()
        hoverCollapseWork?.cancel()

        if let tab {
            vm.selectedNotchTab = tab
        }
        if pin {
            vm.isNotchPinnedOpen = true
        }

        if panel == nil {
            showPanel(initialState: .expanded)
        } else {
            vm.notchMetrics = NotchGeometryHelper.metrics()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.84, blendDuration: 0.08)) {
                vm.notchPresentation = .expanded
            }
            vm.recomputeNotchLayout()
            syncPanelFrame(for: .expanded, layout: vm.notchLayout, metrics: vm.notchMetrics)
            panel?.orderFrontRegardless()
            isVisible = true
        }
        vm.pollMediaImmediate()
    }

    func collapseToRestingState() {
        guard let vm = viewModel else { return }
        guard !vm.notchDragTargeted, vm.pendingScreenshots.isEmpty else { return }
        vm.isNotchPinnedOpen = false

        let hasUrgentPeek = vm.notchActivity != nil
            || !vm.activeTransfers.isEmpty
            || (vm.activeCallBanner?.ended == false)
            || !vm.remoteSessionSnapshot.pending.isEmpty
            || vm.hasInteractivePairingPrompt
        let nextState: NotchPresentationState = hasUrgentPeek ? .peek : .collapsed
        withAnimation(.spring(response: 0.34, dampingFraction: 0.86, blendDuration: 0.08)) {
            vm.notchPresentation = nextState
        }
        vm.recomputeNotchLayout()
        syncPanelFrame(for: nextState, layout: vm.notchLayout, metrics: vm.notchMetrics)
    }

    // MARK: - Pointer & Drag Events

    func isPointerInsideInteractiveZone(cushion: CGFloat = 8) -> Bool {
        guard let panel, let containerView, panel.isVisible else { return false }
        let screenPoint = NSEvent.mouseLocation
        let windowPoint = panel.convertPoint(fromScreen: screenPoint)
        let localPoint = containerView.convert(windowPoint, from: nil)
        return containerView.isPointInsideVisualNotch(localPoint, cushion: cushion)
    }

    func handleMouseEntered() {
        guard let vm = viewModel else { return }
        hoverCollapseWork?.cancel()
        vm.isNotchHovered = true
        if vm.isNotchTucked { return }
        if vm.notchPresentation == .expanded { return }

        hoverExpandWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let vm = self.viewModel else { return }
            if vm.isNotchHovered || self.isPointerInsideInteractiveZone(cushion: 4) {
                self.expandInteractive()
            }
        }
        hoverExpandWork = work
        let delay: TimeInterval
        if vm.notchPresentation == .peek && vm.activeCallBanner != nil {
            // Keep Answer / Mute / Decline / End pills stationary under the cursor during active call peeks.
            delay = 0.45
        } else {
            delay = (vm.notchPresentation == .peek) ? 0.03 : 0.04
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func handleMouseMoved() {
        guard let vm = viewModel else { return }
        if vm.isNotchHovered && vm.notchPresentation == .expanded {
            return
        }
        if isPointerInsideInteractiveZone(cushion: 4) {
            hoverCollapseWork?.cancel()
            if !vm.isNotchHovered {
                vm.isNotchHovered = true
            }
            if vm.notchPresentation == .collapsed && !vm.isNotchTucked {
                handleMouseEntered()
            }
        }
    }

    func handleMouseExited() {
        guard let vm = viewModel else { return }
        hoverExpandWork?.cancel()

        // Never drop hover mid-drag (e.g. timeline/volume slider scrubbing) or if cursor is still within visual cushion
        if NSEvent.pressedMouseButtons != 0 || isPointerInsideInteractiveZone(cushion: 8) {
            vm.isNotchHovered = true
            scheduleHoverCollapseCheck(delay: 0.22)
            return
        }

        vm.isNotchHovered = false
        if vm.isNotchPinnedOpen || vm.notchDragTargeted || !vm.pendingScreenshots.isEmpty || vm.notchHasOpenMenu {
            return
        }
        scheduleHoverCollapseCheck(delay: 0.28)
    }

    private func scheduleHoverCollapseCheck(delay: TimeInterval) {
        hoverCollapseWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let vm = self.viewModel else { return }
            if vm.isNotchPinnedOpen || vm.notchDragTargeted || !vm.pendingScreenshots.isEmpty || vm.notchHasOpenMenu {
                return
            }
            if NSEvent.pressedMouseButtons != 0 || self.isPointerInsideInteractiveZone(cushion: 8) {
                vm.isNotchHovered = true
                self.scheduleHoverCollapseCheck(delay: 0.22)
                return
            }
            vm.isNotchHovered = false
            self.collapseToRestingState()
        }
        hoverCollapseWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    func setKeyFocusAllowed(_ allowed: Bool) {
        panel?.allowsKeyFocus = allowed
        if allowed {
            panel?.makeKey()
        }
    }

    // MARK: - Full-Screen, Menu Bar & Multi-Space Intelligence

    func refreshFullScreenContext() {
        guard let vm = viewModel else { return }
        let metrics = NotchGeometryHelper.metrics()
        vm.notchMetrics = metrics

        let fullScreen = detectFullScreenContext(for: metrics)
        let shouldUpdateFS = vm.isFullScreenContext != fullScreen
        if shouldUpdateFS {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                vm.isFullScreenContext = fullScreen
            }
        }

        let shouldHide = fullScreen && vm.fullScreenNotchBehavior == .hideInFullScreen && !vm.isNotchMode && vm.pendingScreenshots.isEmpty
        if shouldHide != vm.isNotchHiddenByFullScreen {
            vm.isNotchHiddenByFullScreen = shouldHide
            if shouldHide {
                panel?.orderOut(nil)
                isVisible = false
            } else if vm.alwaysShowNotch || vm.isNotchMode {
                showPanel(initialState: vm.notchPresentation == .hidden ? .collapsed : vm.notchPresentation)
            }
        }

        vm.recomputeNotchLayout()
    }

    private func detectFullScreenContext(for metrics: HardwareNotchMetrics) -> Bool {
        // Auto-hidden menu bar on a notched display indicates a Full-Screen Space or auto-hide desktop bar
        let menuBarInset = metrics.screenFrame.maxY - metrics.visibleFrame.maxY
        let menuBarAutoHidden = menuBarInset < 4

        guard let frontApp = NSWorkspace.shared.frontmostApplication else {
            return menuBarAutoHidden
        }
        let frontPid = frontApp.processIdentifier
        let ownPid = ProcessInfo.processInfo.processIdentifier
        if frontPid == ownPid || frontApp.bundleIdentifier == "com.apple.finder" {
            return false
        }

        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return menuBarAutoHidden
        }

        var menubarZIndex: Int?
        var frontFullWindowZIndex: Int?

        for (idx, win) in windowList.enumerated() {
            let ownerName = win[kCGWindowOwnerName as String] as? String ?? ""
            let layer = win[kCGWindowLayer as String] as? Int ?? 0
            let ownerPid = win[kCGWindowOwnerPID as String] as? Int32 ?? 0
            let boundsDict = win[kCGWindowBounds as String] as? [String: Any]

            if ownerName == "Window Server" && layer == 24 && menubarZIndex == nil {
                menubarZIndex = idx
            }

            if ownerPid == frontPid && layer == 0, let boundsDict {
                let w = CGFloat(boundsDict["Width"] as? Double ?? 0)
                let h = CGFloat(boundsDict["Height"] as? Double ?? 0)
                let cgY = CGFloat(boundsDict["Y"] as? Double ?? 999)

                let coversScreenWidth = w >= metrics.screenFrame.width - 4
                let coversFullHeight = h >= metrics.screenFrame.height - metrics.notchHeight - 6
                let sitsAboveMenuBar = cgY <= 4

                if coversScreenWidth && coversFullHeight && (sitsAboveMenuBar || menuBarAutoHidden) {
                    frontFullWindowZIndex = idx
                    break
                }
            }
        }

        if let fIdx = frontFullWindowZIndex {
            if let mIdx = menubarZIndex {
                return fIdx < mIdx || menuBarAutoHidden
            }
            return true
        }
        return false
    }

    // MARK: - Window Creation & Dynamic Geometry Sync

    private func createPanel(vm: ClipShareMacViewModel) {
        let initialMetrics = NotchGeometryHelper.metrics()
        vm.notchMetrics = initialMetrics
        vm.recomputeNotchLayout(animated: false)
        let frame = panelFrame(for: vm.notchPresentation, layout: vm.notchLayout, metrics: initialMetrics)

        let p = ClipShareNotchPanel(
            contentRect: frame,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        p.isFloatingPanel = true
        p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.statusWindow)) + 2)
        p.appearance = NSAppearance(named: .darkAqua)
        p.hidesOnDeactivate = false
        p.becomesKeyOnlyIfNeeded = true
        p.isMovable = false
        p.hasShadow = false
        p.isOpaque = false
        p.backgroundColor = .clear
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.setFrame(frame, display: false)

        let rootView = HardwareNotchView(vm: vm, controller: self)
        let host = NSHostingView(rootView: rootView)
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor

        let container = NotchHostContainerView(frame: CGRect(origin: .zero, size: frame.size))
        container.controller = self
        container.viewModel = vm
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        host.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])

        p.contentView = container
        self.panel = p
        self.containerView = container
        self.hostingView = host
    }

    private func panelFrame(for state: NotchPresentationState, layout: NotchLayoutSpec, metrics: HardwareNotchMetrics) -> CGRect {
        let hPad: CGFloat
        let bPad: CGFloat
        switch state {
        case .hidden, .collapsed:
            hPad = 2
            bPad = 2
        case .peek:
            hPad = 10
            bPad = 12
        case .expanded:
            hPad = 14
            bPad = 18
        }
        return metrics.panelFrame(
            forWidth: layout.width,
            height: layout.height,
            horizontalPadding: hPad,
            bottomPadding: bPad
        )
    }

    private func applyPanelFrameImmediately(for state: NotchPresentationState, layout: NotchLayoutSpec, metrics: HardwareNotchMetrics) {
        guard let panel else { return }
        shrinkPanelFrameWork?.cancel()
        containerView?.cachedInteractiveSize = CGSize(width: layout.width, height: layout.height)
        let frame = panelFrame(for: state, layout: layout, metrics: metrics)
        if panel.frame != frame {
            panel.setFrame(frame, display: false)
        }
        containerView?.updateTrackingAreas()
    }

    private func syncPanelFrame(for state: NotchPresentationState, layout: NotchLayoutSpec, metrics: HardwareNotchMetrics) {
        guard let panel else { return }
        containerView?.cachedInteractiveSize = CGSize(width: layout.width, height: layout.height)
        let targetFrame = panelFrame(for: state, layout: layout, metrics: metrics)
        let curFrame = panel.frame

        if targetFrame.width > curFrame.width + 0.5 || targetFrame.height > curFrame.height + 0.5 {
            // Grow immediately so SwiftUI spring overshoot is never clipped
            shrinkPanelFrameWork?.cancel()
            panel.setFrame(targetFrame, display: false)
            containerView?.updateTrackingAreas()
        } else if abs(targetFrame.width - curFrame.width) > 0.5
                    || abs(targetFrame.height - curFrame.height) > 0.5
                    || abs(targetFrame.minX - curFrame.minX) > 0.5
                    || abs(targetFrame.maxY - curFrame.maxY) > 0.5 {
            // Trim only after spring animation settles
            scheduleFrameTrim(for: state, layout: layout, metrics: metrics)
        } else {
            containerView?.updateTrackingAreas()
        }
    }

    private func scheduleFrameTrim(for state: NotchPresentationState, layout: NotchLayoutSpec, metrics: HardwareNotchMetrics) {
        shrinkPanelFrameWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let vm = self.viewModel else { return }
            if vm.notchPresentation == state {
                self.containerView?.cachedInteractiveSize = CGSize(width: vm.notchLayout.width, height: vm.notchLayout.height)
                let latestFrame = self.panelFrame(for: state, layout: vm.notchLayout, metrics: vm.notchMetrics)
                if let panel = self.panel, panel.frame != latestFrame {
                    panel.setFrame(latestFrame, display: false)
                }
                self.containerView?.updateTrackingAreas()
            }
        }
        shrinkPanelFrameWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.24, execute: work)
    }

    private func bindViewModel(_ vm: ClipShareMacViewModel) {
        cancellables.removeAll()

        vm.$notchPresentation
            .receive(on: DispatchQueue.main)
            .sink { [weak self] state in
                guard let self, let panel = self.panel else { return }
                vm.recomputeNotchLayout()
                if state == .expanded || state == .peek {
                    self.syncPanelFrame(for: state, layout: vm.notchLayout, metrics: vm.notchMetrics)
                    if !panel.isVisible && !vm.isNotchHiddenByFullScreen {
                        panel.orderFrontRegardless()
                        self.isVisible = true
                    }
                } else if state == .collapsed {
                    self.syncPanelFrame(for: .collapsed, layout: vm.notchLayout, metrics: vm.notchMetrics)
                }
            }
            .store(in: &cancellables)

        vm.$notchLayout
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] layout in
                guard let self else { return }
                self.syncPanelFrame(for: vm.notchPresentation, layout: layout, metrics: vm.notchMetrics)
            }
            .store(in: &cancellables)

        // Content counts that affect dynamic layout dimensions (progress percentages excluded cleanly)
        Publishers.CombineLatest4(
            vm.$selectedNotchTab,
            vm.$activeTransfers.map(\.count).removeDuplicates(),
            vm.$pendingScreenshots.map(\.count).removeDuplicates(),
            vm.$transferHistory.map(\.count).removeDuplicates()
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak vm] _ in
            vm?.recomputeNotchLayout()
        }
        .store(in: &cancellables)

        Publishers.CombineLatest4(
            vm.$notchDroppedURLs.map(\.count).removeDuplicates(),
            vm.$peers.map(\.count).removeDuplicates(),
            vm.$notchShowQuickNote,
            vm.$notchShowManualIP
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak vm] _ in
            vm?.recomputeNotchLayout()
        }
        .store(in: &cancellables)

        vm.$notchClipboardPreviewLength
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak vm] _ in
                vm?.recomputeNotchLayout()
            }
            .store(in: &cancellables)

        vm.$alwaysShowNotch
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled || vm.isNotchMode {
                    self.refreshFullScreenContext()
                    if !vm.isNotchHiddenByFullScreen {
                        self.showPanel()
                    }
                } else {
                    self.hidePanel()
                }
            }
            .store(in: &cancellables)

        vm.$pendingScreenshots
            .receive(on: DispatchQueue.main)
            .sink { [weak self] pending in
                guard let self, let vm = self.viewModel else { return }
                if !pending.isEmpty && (vm.alwaysShowNotch || vm.isNotchMode) {
                    self.expandInteractive(tab: .notch, pin: false)
                }
            }
            .store(in: &cancellables)

        Publishers.CombineLatest3(
            vm.$activeCallBanner,
            vm.$remoteSessionSnapshot,
            vm.$pairingState
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] call, remote, _ in
            guard let self, let vm = self.viewModel else { return }
            vm.recomputeNotchLayout()
            let hasLiveCall = (call != nil && call?.ended == false)
            if hasLiveCall && vm.isNotchTucked {
                self.wakeNotchIfNeeded()
            }
            let needsAttention = hasLiveCall || !remote.pending.isEmpty || vm.hasInteractivePairingPrompt
            if needsAttention && (vm.alwaysShowNotch || vm.isNotchMode) && vm.notchPresentation == .collapsed && !vm.isNotchHiddenByFullScreen {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.85)) {
                    vm.notchPresentation = .peek
                }
                self.syncPanelFrame(for: .peek, layout: vm.notchLayout, metrics: vm.notchMetrics)
            } else if !needsAttention && (call == nil || call?.ended == true) && vm.notchPresentation == .peek && !vm.isNotchHovered && !vm.isNotchPinnedOpen && vm.activeTransfers.isEmpty && vm.notchActivity == nil && vm.pendingScreenshots.isEmpty {
                if call == nil {
                    self.collapseToRestingState()
                }
            }
        }
        .store(in: &cancellables)
    }

    private func observeSystemEvents() {
        NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let vm = self.viewModel else { return }
                self.refreshFullScreenContext()
                self.applyPanelFrameImmediately(for: vm.notchPresentation, layout: vm.notchLayout, metrics: vm.notchMetrics)
            }
        }

        let wsCenter = NSWorkspace.shared.notificationCenter
        wsCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self, let vm = self.viewModel else { return }
                self.refreshFullScreenContext()
                if (vm.alwaysShowNotch || vm.isNotchMode) && !vm.isNotchHiddenByFullScreen {
                    self.showPanel()
                }
                vm.pollMediaImmediate()
            }
        }

        wsCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleContextRefresh()
            }
        }

        wsCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleContextRefresh()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.viewModel?.notchHasOpenMenu = true
                self?.hoverCollapseWork?.cancel()
            }
        }

        NotificationCenter.default.addObserver(
            forName: NSMenu.didEndTrackingNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.viewModel?.notchHasOpenMenu = false
                if let self, !self.isPointerInsideInteractiveZone(cushion: 8) {
                    self.handleMouseExited()
                }
            }
        }
    }

    private func scheduleContextRefresh() {
        contextDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self, let vm = self.viewModel else { return }
            self.refreshFullScreenContext()
            if (vm.alwaysShowNotch || vm.isNotchMode) && !vm.isNotchHiddenByFullScreen {
                self.applyPanelFrameImmediately(for: vm.notchPresentation, layout: vm.notchLayout, metrics: vm.notchMetrics)
                if self.panel?.isVisible == false {
                    self.panel?.orderFrontRegardless()
                    self.isVisible = true
                }
            }
        }
        contextDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16, execute: work)
    }

    private func findMainDashboardWindow() -> NSWindow? {
        NSApp.windows.first { win in
            !(win is ClipShareNotchPanel)
            && !String(describing: type(of: win)).contains("StatusBar")
            && (win.identifier?.rawValue.contains("main") == true || win.title == "ClipShare")
        }
    }

    @discardableResult
    private func hideDashboardWindows() -> Bool {
        var exitedFullScreen = false
        for win in NSApp.windows {
            if !(win is ClipShareNotchPanel) && !String(describing: type(of: win)).contains("StatusBar") {
                if win.title == "ClipShare" || win.identifier?.rawValue.contains("main") == true {
                    if win.styleMask.contains(.fullScreen) {
                        exitedFullScreen = true
                        dismissFullScreenDashboardWindow(win)
                    } else {
                        win.orderOut(nil)
                    }
                }
            }
        }
        return exitedFullScreen
    }

    private func dismissFullScreenDashboardWindow(_ win: NSWindow) {
        var completed = false
        var observer: NSObjectProtocol?

        let finishHide: () -> Void = { [weak self, weak win] in
            guard !completed else { return }
            completed = true
            if let obs = observer {
                NotificationCenter.default.removeObserver(obs)
                observer = nil
            }
            if let win, !win.styleMask.contains(.fullScreen) {
                win.orderOut(nil)
            }
            self?.refreshFullScreenContext()
            if let vm = self?.viewModel, vm.isNotchMode {
                self?.panel?.orderFrontRegardless()
                self?.isVisible = true
            }
        }

        observer = NotificationCenter.default.addObserver(
            forName: NSWindow.didExitFullScreenNotification,
            object: win,
            queue: .main
        ) { _ in
            Task { @MainActor in
                finishHide()
            }
        }

        win.toggleFullScreen(nil)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.25) {
            finishHide()
        }
    }
}

final class NotchHostContainerView: NSView {
    weak var controller: MacNotchWindowController?
    weak var viewModel: ClipShareMacViewModel?
    var cachedInteractiveSize: CGSize = CGSize(width: NotchLayoutSpec.initial.width, height: NotchLayoutSpec.initial.height)
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    private func activeInteractiveLayout() -> (rect: CGRect, neckWidth: CGFloat, neckHeight: CGFloat, stepped: Bool) {
        let size: CGSize
        let neckW: CGFloat
        let neckH: CGFloat
        let stepped: Bool
        if Thread.isMainThread, let vm = MainActor.assumeIsolated({ viewModel }) {
            let layout = MainActor.assumeIsolated { vm.notchLayout }
            size = CGSize(width: layout.width, height: layout.height)
            neckW = layout.width
            neckH = layout.neckHeight
            stepped = false
        } else {
            size = cachedInteractiveSize
            neckW = size.width
            neckH = 32
            stepped = false
        }
        let w = min(bounds.width, size.width)
        let h = min(bounds.height, size.height)
        let x = (bounds.width - w) / 2.0
        let y = bounds.height - h
        return (CGRect(x: x, y: y, width: w, height: h), neckW, neckH, stepped)
    }

    func isPointInsideVisualNotch(_ localPoint: NSPoint, cushion: CGFloat = 2) -> Bool {
        let info = activeInteractiveLayout()
        let full = info.rect.insetBy(dx: -cushion, dy: -cushion)
        guard full.contains(localPoint) else { return false }
        if info.stepped && localPoint.y > bounds.height - info.neckHeight + 4 {
            let neckMinX = (bounds.width - info.neckWidth) / 2.0 - cushion
            let neckMaxX = (bounds.width + info.neckWidth) / 2.0 + cushion
            return localPoint.x >= neckMinX && localPoint.x <= neckMaxX
        }
        return true
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = convert(point, from: superview)
        guard isPointInsideVisualNotch(local, cushion: 2) else { return nil }
        return super.hitTest(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let existing = trackingArea {
            removeTrackingArea(existing)
        }
        let rect = activeInteractiveLayout().rect.insetBy(dx: -4, dy: -4)
        let area = NSTrackingArea(
            rect: rect,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        MainActor.assumeIsolated {
            controller?.handleMouseEntered()
        }
    }

    override func mouseMoved(with event: NSEvent) {
        MainActor.assumeIsolated {
            controller?.handleMouseMoved()
        }
    }

    override func mouseExited(with event: NSEvent) {
        MainActor.assumeIsolated {
            controller?.handleMouseExited()
        }
    }

    override func rightMouseUp(with event: NSEvent) {
        Task { @MainActor in
            guard let vm = viewModel, let ctrl = controller else { return }
            vm.notchHasOpenMenu = true
            let menu = NSMenu()
            if vm.notchPresentation == .expanded {
                let collapseItem = NSMenuItem(title: "Collapse Notch", action: #selector(NotchMenuTarget.collapseNotch), keyEquivalent: "")
                collapseItem.target = NotchMenuTarget.shared
                menu.addItem(collapseItem)
            } else {
                let expandItem = NSMenuItem(title: "Expand Notch", action: #selector(NotchMenuTarget.expandNotch), keyEquivalent: "")
                expandItem.target = NotchMenuTarget.shared
                menu.addItem(expandItem)
            }
            let syncItem = NSMenuItem(title: "Sync Clipboard to All", action: #selector(NotchMenuTarget.syncClip), keyEquivalent: "")
            syncItem.target = NotchMenuTarget.shared
            menu.addItem(syncItem)

            let scanItem = NSMenuItem(title: "Scan Wi-Fi Devices", action: #selector(NotchMenuTarget.scanWifi), keyEquivalent: "")
            scanItem.target = NotchMenuTarget.shared
            menu.addItem(scanItem)

            menu.addItem(NSMenuItem.separator())

            let dashItem = NSMenuItem(title: "Open ClipShare Dashboard", action: #selector(NotchMenuTarget.openDash), keyEquivalent: "")
            dashItem.target = NotchMenuTarget.shared
            menu.addItem(dashItem)

            let tuckItem = NSMenuItem(title: "Tuck Notch for 25 Seconds", action: #selector(NotchMenuTarget.tuckNotch), keyEquivalent: "")
            tuckItem.target = NotchMenuTarget.shared
            menu.addItem(tuckItem)

            menu.addItem(NSMenuItem.separator())

            let quitItem = NSMenuItem(title: "Quit ClipShare", action: #selector(NotchMenuTarget.quitApp), keyEquivalent: "")
            quitItem.target = NotchMenuTarget.shared
            menu.addItem(quitItem)

            NotchMenuTarget.shared.controller = ctrl
            NotchMenuTarget.shared.viewModel = vm
            NSMenu.popUpContextMenu(menu, with: event, for: self)
            vm.notchHasOpenMenu = false
        }
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        Task { @MainActor in
            viewModel?.notchDragTargeted = true
            controller?.expandInteractive(tab: .tray, pin: false)
        }
        return .copy
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        Task { @MainActor in
            viewModel?.notchDragTargeted = false
            controller?.handleMouseExited()
        }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []
        Task { @MainActor in
            viewModel?.notchDragTargeted = false
            if !urls.isEmpty {
                viewModel?.handleNotchDroppedURLs(urls)
            }
        }
        return !urls.isEmpty
    }
}

@MainActor
private final class NotchMenuTarget: NSObject {
    static let shared = NotchMenuTarget()
    weak var controller: MacNotchWindowController?
    weak var viewModel: ClipShareMacViewModel?

    @objc func expandNotch() { controller?.expandInteractive(pin: true) }
    @objc func collapseNotch() { controller?.collapseToRestingState() }
    @objc func syncClip() {
        viewModel?.syncClipboardFromNotch()
    }
    @objc func scanWifi() {
        viewModel?.discoveryManager.triggerImmediateScan()
        viewModel?.showToast("Scanning Wi-Fi devices...")
    }
    @objc func openDash() { controller?.restoreDashboard() }
    @objc func tuckNotch() { controller?.tuckTemporarily(seconds: 25) }
    @objc func quitApp() {
        viewModel?.stopAllServices()
        NSApp.terminate(nil)
    }
}
