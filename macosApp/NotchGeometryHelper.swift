import AppKit
import SwiftUI

struct HardwareNotchMetrics: Equatable {
    let screenFrame: CGRect
    let visibleFrame: CGRect
    let hasHardwareNotch: Bool
    let notchWidth: CGFloat
    let notchHeight: CGFloat
    let notchCenterX: CGFloat
    let auxLeftWidth: CGFloat
    let auxRightWidth: CGFloat
    let rightStatusMinX: CGFloat
    let backingScale: CGFloat

    static let compactWingWidth: CGFloat = 28
    static let stealthWingWidth: CGFloat = 12

    var screenTopY: CGFloat { screenFrame.maxY }

    /// Compact bezel ears hugging the physical camera cutout without intruding into app menus or status icons.
    var safeCollapsedWingWidth: CGFloat {
        guard hasHardwareNotch else { return 20 }
        let usableSide = min(auxLeftWidth, auxRightWidth)
        let rightGap = max(20, (rightStatusMinX - (notchCenterX + notchWidth / 2.0)) - 20)
        return max(18, min(Self.compactWingWidth, min(floor(usableSide * 0.08), rightGap)))
    }

    var collapsedContentWidth: CGFloat {
        hasHardwareNotch ? (notchWidth + safeCollapsedWingWidth * 2) : 136
    }

    var stealthCollapsedWidth: CGFloat {
        hasHardwareNotch ? (notchWidth + Self.stealthWingWidth * 2) : 92
    }

    /// Strictly flush with the physical camera notch / menu bar height so it never hangs over app tabs or toolbars.
    var collapsedContentHeight: CGFloat {
        hasHardwareNotch ? notchHeight : min(max(notchHeight - 2, 28), 34)
    }

    /// Maximum symmetric top-bar width centered on the notch that keeps Chrome/IDE menus and Control Centre clear.
    var maxClearExpandedWidth: CGFloat {
        let rightClearHalf = max(235, (rightStatusMinX - notchCenterX) - 10)
        let leftClearHalf = max(235, (notchCenterX - screenFrame.minX) - 24)
        return floor(min(rightClearHalf, leftClearHalf) * 2.0)
    }

    func panelFrame(forWidth width: CGFloat, height: CGFloat, horizontalPadding: CGFloat = 0, bottomPadding: CGFloat = 0) -> CGRect {
        let totalWidth = width + (horizontalPadding * 2)
        let totalHeight = height + bottomPadding
        let x = round(notchCenterX - (totalWidth / 2.0))
        let y = screenTopY - totalHeight
        return CGRect(x: x, y: y, width: totalWidth, height: totalHeight)
    }
}

struct NotchLayoutSpec: Equatable {
    let width: CGFloat
    let height: CGFloat
    let topCornerRadius: CGFloat
    let bottomCornerRadius: CGFloat
    let wingWidth: CGFloat
    let neckWidth: CGFloat
    let neckHeight: CGFloat
    let isStealthCollapsed: Bool

    static let initial = NotchLayoutSpec(
        width: 227,
        height: 32,
        topCornerRadius: 6,
        bottomCornerRadius: 10,
        wingWidth: HardwareNotchMetrics.compactWingWidth,
        neckWidth: 227,
        neckHeight: 32,
        isStealthCollapsed: false
    )
}

enum NotchLayoutEngine {
    static func compute(
        presentation: NotchPresentationState,
        metrics: HardwareNotchMetrics,
        tab: NotchTab,
        activeTransfers: [ActiveTransferProgress],
        pendingScreenshotsCount: Int,
        transferHistoryCount: Int,
        droppedURLsCount: Int,
        recentCallsCount: Int = 0,
        peersCount: Int,
        activity: NotchActivityAlert?,
        clipboardPreviewLength: Int,
        showQuickNoteInput: Bool,
        showManualIPInput: Bool,
        fullScreenStealthActive: Bool,
        hasActiveCall: Bool = false,
        hasRemoteControlBanner: Bool = false,
        hasPairingPrompt: Bool = false
    ) -> NotchLayoutSpec {
        let screenCapWidth = max(440, metrics.screenFrame.width - 80)
        let nonOverlapWidth = max(468, metrics.maxClearExpandedWidth)
        let maxAllowedWidth = min(screenCapWidth, min(nonOverlapWidth, 560))
        let hasPriorityBanner = hasActiveCall || hasRemoteControlBanner || hasPairingPrompt
        let maxAllowedHeight = max(168, min(hasPriorityBanner ? 344 : 256, metrics.visibleFrame.height * (hasPriorityBanner ? 0.42 : 0.30)))
        let standardNeckWidth = fullScreenStealthActive ? metrics.stealthCollapsedWidth : metrics.collapsedContentWidth
        let standardNeckHeight = metrics.collapsedContentHeight

        switch presentation {
        case .hidden, .collapsed:
            if fullScreenStealthActive {
                return NotchLayoutSpec(
                    width: metrics.stealthCollapsedWidth,
                    height: metrics.collapsedContentHeight,
                    topCornerRadius: 5,
                    bottomCornerRadius: 9,
                    wingWidth: HardwareNotchMetrics.stealthWingWidth,
                    neckWidth: metrics.stealthCollapsedWidth,
                    neckHeight: standardNeckHeight,
                    isStealthCollapsed: true
                )
            }
            return NotchLayoutSpec(
                width: metrics.collapsedContentWidth,
                height: metrics.collapsedContentHeight,
                topCornerRadius: 6,
                bottomCornerRadius: 11,
                wingWidth: metrics.safeCollapsedWingWidth,
                neckWidth: metrics.collapsedContentWidth,
                neckHeight: standardNeckHeight,
                isStealthCollapsed: false
            )

        case .peek:
            if hasActiveCall {
                let desiredW = min(max(488, metrics.notchWidth + 296), maxAllowedWidth)
                let desiredH = min(standardNeckHeight + 98, maxAllowedHeight)
                return NotchLayoutSpec(
                    width: round(desiredW),
                    height: round(desiredH),
                    topCornerRadius: 11,
                    bottomCornerRadius: 21,
                    wingWidth: metrics.safeCollapsedWingWidth,
                    neckWidth: round(desiredW),
                    neckHeight: standardNeckHeight,
                    isStealthCollapsed: false
                )
            }

            if hasRemoteControlBanner || hasPairingPrompt {
                let desiredW = min(max(464, metrics.notchWidth + 276), maxAllowedWidth)
                let desiredH = min(standardNeckHeight + 74, maxAllowedHeight)
                return NotchLayoutSpec(
                    width: round(desiredW),
                    height: round(desiredH),
                    topCornerRadius: 11,
                    bottomCornerRadius: 21,
                    wingWidth: metrics.safeCollapsedWingWidth,
                    neckWidth: round(desiredW),
                    neckHeight: standardNeckHeight,
                    isStealthCollapsed: false
                )
            }

            if !activeTransfers.isEmpty {
                let maxFileChars = activeTransfers.prefix(3).map { $0.fileName.count }.max() ?? 12
                let extraNameWidth = CGFloat(min(max(0, maxFileChars - 14), 24)) * 3.0
                let desiredW = min(max(442 + extraNameWidth, metrics.notchWidth + 256), min(512, maxAllowedWidth))
                let visibleRows = min(activeTransfers.count, 3)
                let overflowBonus: CGFloat = activeTransfers.count > 3 ? 13 : 0
                let rowStackHeight: CGFloat = CGFloat(visibleRows) * 28 + CGFloat(max(0, visibleRows - 1)) * 4 + overflowBonus
                let desiredH = min(max(standardNeckHeight + 18 + rowStackHeight, 84), maxAllowedHeight)
                return NotchLayoutSpec(
                    width: round(desiredW),
                    height: round(desiredH),
                    topCornerRadius: 11,
                    bottomCornerRadius: 20,
                    wingWidth: metrics.safeCollapsedWingWidth,
                    neckWidth: round(desiredW),
                    neckHeight: standardNeckHeight,
                    isStealthCollapsed: false
                )
            }

            if let activity {
                let textChars = max(activity.title.count, min(activity.subtitle.count, 42))
                let hasReveal = activity.localPath != nil
                let textWidth = CGFloat(min(max(0, textChars - 16), 22)) * 3.2 + (hasReveal ? 48 : 0)
                let desiredW = min(max(436 + textWidth, metrics.notchWidth + 248), min(510, maxAllowedWidth))
                let isLongBody = activity.subtitle.count > 38
                let desiredH: CGFloat = standardNeckHeight + (isLongBody ? 56 : 46)
                return NotchLayoutSpec(
                    width: round(desiredW),
                    height: round(min(desiredH, maxAllowedHeight)),
                    topCornerRadius: 11,
                    bottomCornerRadius: 20,
                    wingWidth: metrics.safeCollapsedWingWidth,
                    neckWidth: round(desiredW),
                    neckHeight: standardNeckHeight,
                    isStealthCollapsed: false
                )
            }

            let defaultPeekW = round(min(440, maxAllowedWidth))
            return NotchLayoutSpec(
                width: defaultPeekW,
                height: round(standardNeckHeight + 46),
                topCornerRadius: 11,
                bottomCornerRadius: 20,
                wingWidth: metrics.safeCollapsedWingWidth,
                neckWidth: defaultPeekW,
                neckHeight: standardNeckHeight,
                isStealthCollapsed: false
            )

        case .expanded:
            let screenshotBannerHeight: CGFloat = pendingScreenshotsCount > 0 ? 40 : 0
            let callBannerHeight: CGFloat = hasActiveCall ? 70 : 0
            let remoteBannerHeight: CGFloat = hasRemoteControlBanner ? 44 : 0
            let pairingBannerHeight: CGFloat = hasPairingPrompt ? 48 : 0
            let transferRows = min(activeTransfers.count, 3)
            let transferBannerHeight: CGFloat = transferRows > 0
                ? (CGFloat(transferRows) * 22 + CGFloat(max(0, transferRows - 1)) * 4 + (activeTransfers.count > 3 ? 12 : 0) + 8)
                : 0
            let maxActiveFileLen = activeTransfers.prefix(3).map { $0.fileName.count }.max() ?? 0
            let bannerItems = [callBannerHeight, remoteBannerHeight, pairingBannerHeight, screenshotBannerHeight, transferBannerHeight].filter { $0 > 0 }
            let topBannersHeight = bannerItems.reduce(0, +) + CGFloat(max(0, bannerItems.count - 1)) * 5
            let bannerGap: CGFloat = topBannersHeight > 0 ? 6 : 0

            let desiredW: CGFloat
            let contentH: CGFloat

            switch tab {
            case .notch:
                let baseW: CGFloat = (maxActiveFileLen > 24 || showQuickNoteInput || hasPriorityBanner) ? 536 : 510
                desiredW = max(baseW, metrics.notchWidth + 318)
                let extraClipHeight: CGFloat = (!showQuickNoteInput && clipboardPreviewLength > 68) ? 8 : 0
                contentH = 136 + extraClipHeight

            case .tray:
                desiredW = max(hasPriorityBanner ? 536 : 508, metrics.notchWidth + 316)
                if droppedURLsCount > 0 {
                    contentH = 114
                } else {
                    let shownRows = min(max(transferHistoryCount, 1), 3)
                    contentH = min(148, max(116, 36 + CGFloat(shownRows) * 32))
                }

            case .calls:
                desiredW = max(536, metrics.notchWidth + 318)
                if recentCallsCount == 0 {
                    contentH = 108
                } else {
                    let shownCalls = min(recentCallsCount, 5)
                    contentH = min(192, max(124, 34 + CGFloat(shownCalls) * 34))
                }

            case .devices:
                desiredW = max((showManualIPInput || peersCount > 0 || hasPriorityBanner) ? 536 : 508, metrics.notchWidth + 316)
                if peersCount == 0 {
                    contentH = 104
                } else {
                    let visiblePeers = min(peersCount, 3)
                    contentH = min(160, max(116, 34 + CGFloat(visiblePeers) * 38))
                }
            }

            let clampedW = round(min(max(desiredW, metrics.notchWidth + 310), maxAllowedWidth))
            let totalH = standardNeckHeight + 34 + topBannersHeight + bannerGap + contentH
            let clampedH = round(min(max(totalH, standardNeckHeight + 138), maxAllowedHeight))

            return NotchLayoutSpec(
                width: clampedW,
                height: clampedH,
                topCornerRadius: 12,
                bottomCornerRadius: 24,
                wingWidth: metrics.safeCollapsedWingWidth,
                neckWidth: clampedW,
                neckHeight: standardNeckHeight,
                isStealthCollapsed: false
            )
        }
    }
}

enum NotchGeometryHelper {
    static func targetScreen() -> NSScreen? {
        if let builtInNotched = NSScreen.screens.first(where: {
            $0.safeAreaInsets.top > 0 && $0.auxiliaryTopLeftArea != nil && $0.auxiliaryTopRightArea != nil
        }) {
            return builtInNotched
        }
        return NSScreen.main ?? NSScreen.screens.first
    }

    static func metrics(for screen: NSScreen? = targetScreen()) -> HardwareNotchMetrics {
        guard let screen else {
            let fallback = CGRect(x: 0, y: 0, width: 1470, height: 956)
            return HardwareNotchMetrics(
                screenFrame: fallback,
                visibleFrame: fallback,
                hasHardwareNotch: false,
                notchWidth: 179,
                notchHeight: 32,
                notchCenterX: fallback.midX,
                auxLeftWidth: 646,
                auxRightWidth: 645,
                rightStatusMinX: 955,
                backingScale: 2.0
            )
        }

        let frame = screen.frame
        let safeTop = screen.safeAreaInsets.top
        let auxLeft = screen.auxiliaryTopLeftArea
        let auxRight = screen.auxiliaryTopRightArea
        let centerGuess = (auxLeft != nil && auxRight != nil)
            ? (auxLeft!.maxX + auxRight!.minX) / 2.0
            : frame.midX
        let rightStatusX = detectRightStatusMinX(for: screen, centerX: centerGuess)

        if let auxLeft, let auxRight, safeTop > 0 {
            let gapWidth = max(120, auxRight.minX - auxLeft.maxX)
            let notchCenter = (auxLeft.maxX + auxRight.minX) / 2.0
            let height = max(safeTop, 32)
            return HardwareNotchMetrics(
                screenFrame: frame,
                visibleFrame: screen.visibleFrame,
                hasHardwareNotch: true,
                notchWidth: gapWidth,
                notchHeight: height,
                notchCenterX: notchCenter,
                auxLeftWidth: auxLeft.width,
                auxRightWidth: auxRight.width,
                rightStatusMinX: rightStatusX,
                backingScale: screen.backingScaleFactor
            )
        }

        let menuBarHeight = max(26, frame.maxY - screen.visibleFrame.maxY)
        return HardwareNotchMetrics(
            screenFrame: frame,
            visibleFrame: screen.visibleFrame,
            hasHardwareNotch: false,
            notchWidth: 116,
            notchHeight: min(max(menuBarHeight, 26), 34),
            notchCenterX: frame.midX,
            auxLeftWidth: (frame.width - 116) / 2.0,
            auxRightWidth: (frame.width - 116) / 2.0,
            rightStatusMinX: rightStatusX,
            backingScale: screen.backingScaleFactor
        )
    }

    private static var cachedRightStatus: (displayId: CGDirectDisplayID?, value: CGFloat, at: Date) = (nil, 0, .distantPast)

    private static func detectRightStatusMinX(for screen: NSScreen, centerX: CGFloat) -> CGFloat {
        let screenID = (screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).map { CGDirectDisplayID($0.uint32Value) }
        if cachedRightStatus.displayId == screenID,
           cachedRightStatus.value > 0,
           Date().timeIntervalSince(cachedRightStatus.at) < 12.0 {
            return cachedRightStatus.value
        }

        let primaryMaxY = NSScreen.screens.first?.frame.maxY ?? screen.frame.maxY
        let screenTopCGY = primaryMaxY - screen.frame.maxY
        var minStatusX = screen.frame.maxX - 180

        if let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] {
            var earliest = CGFloat.greatestFiniteMagnitude
            for win in windowList {
                let layer = win[kCGWindowLayer as String] as? Int ?? 0
                guard layer == 25,
                      let b = win[kCGWindowBounds as String] as? [String: Any],
                      let x = b["X"] as? Double,
                      let y = b["Y"] as? Double,
                      let w = b["Width"] as? Double else { continue }
                let cgX = CGFloat(x)
                let cgY = CGFloat(y)
                let width = CGFloat(w)
                if cgX > centerX + 120 && cgX < screen.frame.maxX && width < 320 && cgY <= screenTopCGY + 42 {
                    earliest = min(earliest, cgX)
                }
            }
            if earliest < CGFloat.greatestFiniteMagnitude {
                minStatusX = earliest
            }
        }
        cachedRightStatus = (screenID, minStatusX, Date())
        return minStatusX
    }
}

/// Hardware-matched Apple MacBook notch shape featuring a narrow bezel neck (menu-bar safe),
/// smooth S-curve shoulders below the menu bar, and continuous rounded bottom corners.
struct MacHardwareNotchShape: InsettableShape {
    var topCornerRadius: CGFloat
    var bottomCornerRadius: CGFloat
    var neckWidth: CGFloat? = nil
    var neckHeight: CGFloat = 0
    var insetAmount: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get {
            AnimatablePair(
                AnimatablePair(topCornerRadius, bottomCornerRadius),
                AnimatablePair(neckWidth ?? 0, neckHeight)
            )
        }
        set {
            topCornerRadius = newValue.first.first
            bottomCornerRadius = newValue.first.second
            neckWidth = newValue.second.first > 1 ? newValue.second.first : nil
            neckHeight = newValue.second.second
        }
    }

    func inset(by amount: CGFloat) -> MacHardwareNotchShape {
        var copy = self
        copy.insetAmount += amount
        return copy
    }

    func path(in bounds: CGRect) -> Path {
        let rect = bounds.insetBy(dx: insetAmount, dy: insetAmount)
        guard rect.width > 8, rect.height > 8 else { return Path() }

        let rawNeckW = (neckWidth ?? 0) > 1 ? max(40, (neckWidth ?? rect.width) - insetAmount * 2) : rect.width
        let useSteppedNeck = false

        if useSteppedNeck {
            let effectiveNeckW = min(rect.width - 16, rawNeckW)
            let neckL = rect.midX - effectiveNeckW / 2.0
            let neckR = rect.midX + effectiveNeckW / 2.0
            let topR = min(topCornerRadius, effectiveNeckW / 6, rect.height / 4)
            let neckWallL = neckL + topR
            let neckWallR = neckR - topR
            let botR = min(bottomCornerRadius, rect.width / 2 - 4, max(6, rect.height - neckHeight - 10))
            let shelfY = min(rect.maxY - botR - 14, rect.minY + neckHeight + 1.0)
            let spanSide = max(4, neckWallL - rect.minX)
            let filletR = min(9, spanSide * 0.25, max(3, shelfY - (rect.minY + topR) - 2))
            let cardTopR = min(15, max(5, (spanSide - filletR) * 0.48), max(5, rect.maxY - botR - shelfY - 2))

            var p = Path()
            p.move(to: CGPoint(x: neckL, y: rect.minY))
            p.addQuadCurve(
                to: CGPoint(x: neckWallL, y: rect.minY + topR),
                control: CGPoint(x: neckWallL, y: rect.minY)
            )
            p.addLine(to: CGPoint(x: neckWallL, y: shelfY - filletR))
            p.addQuadCurve(
                to: CGPoint(x: neckWallL - filletR, y: shelfY),
                control: CGPoint(x: neckWallL, y: shelfY)
            )
            p.addLine(to: CGPoint(x: rect.minX + cardTopR, y: shelfY))
            p.addQuadCurve(
                to: CGPoint(x: rect.minX, y: shelfY + cardTopR),
                control: CGPoint(x: rect.minX, y: shelfY)
            )
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY - botR))
            p.addQuadCurve(
                to: CGPoint(x: rect.minX + botR, y: rect.maxY),
                control: CGPoint(x: rect.minX, y: rect.maxY)
            )
            p.addLine(to: CGPoint(x: rect.maxX - botR, y: rect.maxY))
            p.addQuadCurve(
                to: CGPoint(x: rect.maxX, y: rect.maxY - botR),
                control: CGPoint(x: rect.maxX, y: rect.maxY)
            )
            p.addLine(to: CGPoint(x: rect.maxX, y: shelfY + cardTopR))
            p.addQuadCurve(
                to: CGPoint(x: rect.maxX - cardTopR, y: shelfY),
                control: CGPoint(x: rect.maxX, y: shelfY)
            )
            p.addLine(to: CGPoint(x: neckWallR + filletR, y: shelfY))
            p.addQuadCurve(
                to: CGPoint(x: neckWallR, y: shelfY - filletR),
                control: CGPoint(x: neckWallR, y: shelfY)
            )
            p.addLine(to: CGPoint(x: neckWallR, y: rect.minY + topR))
            p.addQuadCurve(
                to: CGPoint(x: neckR, y: rect.minY),
                control: CGPoint(x: neckWallR, y: rect.minY)
            )
            p.closeSubpath()
            return p
        }

        let topR = min(topCornerRadius, rect.width / 8, rect.height / 3)
        let botR = min(bottomCornerRadius, (rect.width - 2 * topR) / 2, max(0, rect.height - topR))

        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.minY))

        p.addQuadCurve(
            to: CGPoint(x: rect.minX + topR, y: rect.minY + topR),
            control: CGPoint(x: rect.minX + topR * 0.85, y: rect.minY)
        )

        p.addLine(to: CGPoint(x: rect.minX + topR, y: rect.maxY - botR))
        p.addQuadCurve(
            to: CGPoint(x: rect.minX + topR + botR, y: rect.maxY),
            control: CGPoint(x: rect.minX + topR, y: rect.maxY)
        )

        p.addLine(to: CGPoint(x: rect.maxX - topR - botR, y: rect.maxY))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX - topR, y: rect.maxY - botR),
            control: CGPoint(x: rect.maxX - topR, y: rect.maxY)
        )

        p.addLine(to: CGPoint(x: rect.maxX - topR, y: rect.minY + topR))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: rect.minY),
            control: CGPoint(x: rect.maxX - topR * 0.85, y: rect.minY)
        )

        p.closeSubpath()
        return p
    }
}

/// Native AppKit real-time behind-window backdrop blur for macOS 14-15 compatibility.
struct NotchVisualEffectBackdrop: NSViewRepresentable {
    let material: NSVisualEffectView.Material
    let state: NSVisualEffectView.State

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.wantsLayer = true
        view.material = material
        view.blendingMode = .behindWindow
        view.state = state
        view.appearance = NSAppearance(named: .darkAqua)
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {
        if nsView.material != material {
            nsView.material = material
        }
        if nsView.state != state {
            nsView.state = state
        }
    }
}

/// Pure-#000000 Camera-Weld + Real Translucent Apple Liquid Glass Surface:
/// Keeps the top camera-bezel neck (0..notchHeight) 100% pure black (#000000) so it fuses seamlessly
/// with the physical MacBook camera notch, then transitions cleanly below the menu bar into real
/// behind-window Liquid Glass refraction (.glassEffect / .hudWindow), Fresnel highlights, and curved caustics.
struct NotchLiquidGlassBackground: View {
    let presentation: NotchPresentationState
    let topCornerRadius: CGFloat
    let bottomCornerRadius: CGFloat
    let notchHeight: CGFloat
    let neckWidth: CGFloat?
    let isDragTargeted: Bool
    let isSystemDarkAppearance: Bool

    private var shape: MacHardwareNotchShape {
        MacHardwareNotchShape(
            topCornerRadius: topCornerRadius,
            bottomCornerRadius: bottomCornerRadius,
            neckWidth: presentation == .collapsed ? nil : neckWidth,
            neckHeight: presentation == .collapsed ? 0 : notchHeight
        )
    }

    var body: some View {
        let accentGlow = Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
        let coolPrism = Color(red: 0.74, green: 0.89, blue: 1.0)
        let warmPrism = Color(red: 1.0, green: 0.87, blue: 0.76)

        let outerSpecularRim = LinearGradient(
            stops: isDragTargeted
                ? [
                    .init(color: accentGlow.opacity(0.95), location: 0.0),
                    .init(color: coolPrism.opacity(0.65), location: 0.5),
                    .init(color: accentGlow.opacity(0.92), location: 1.0)
                ]
                : presentation == .collapsed
                    ? [
                        .init(color: .clear, location: 0.0),
                        .init(color: .clear, location: 0.55),
                        .init(color: Color.white.opacity(0.11), location: 1.0)
                    ]
                    : [
                        .init(color: .clear, location: 0.0),
                        .init(color: Color.white.opacity(0.10), location: 0.14),
                        .init(color: Color.white.opacity(0.36), location: 0.24),
                        .init(color: coolPrism.opacity(0.18), location: 0.58),
                        .init(color: Color.white.opacity(0.32), location: 1.0)
                    ],
            startPoint: .top,
            endPoint: .bottom
        )

        let innerCausticRim = LinearGradient(
            stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .clear, location: 0.16),
                .init(color: Color.white.opacity(0.18), location: 0.28),
                .init(color: coolPrism.opacity(0.10), location: 0.62),
                .init(color: warmPrism.opacity(0.06), location: 0.86),
                .init(color: Color.white.opacity(0.18), location: 1.0)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )

        ZStack(alignment: .top) {
            if presentation == .collapsed {
                Color.black
            } else {
                // Layer 1: Compositor-accelerated behind-window Liquid Glass vibrancy without WindowServer fence stalls
                NotchVisualEffectBackdrop(material: .hudWindow, state: .active)

                // Layer 2: Consistent dark smoky Liquid Glass tint across the entire broadened notch
                Color.black.opacity(isSystemDarkAppearance ? 0.56 : 0.64)

                // Layer 3: Fresnel glass sheen, top-shoulder catchlight & lower curved meniscus refraction
                LinearGradient(
                    stops: [
                        .init(color: Color.white.opacity(isSystemDarkAppearance ? 0.08 : 0.12), location: 0.0),
                        .init(color: coolPrism.opacity(0.03), location: 0.18),
                        .init(color: .clear, location: 0.52),
                        .init(color: coolPrism.opacity(0.04), location: 0.88),
                        .init(color: Color.white.opacity(0.08), location: 1.0)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Layer 4: Sharp inner optical caustic lens stroke along curved shoulders and corners
                shape
                    .inset(by: 1.35)
                    .strokeBorder(innerCausticRim, lineWidth: 0.85)
            }
        }
        .clipShape(shape)
        .overlay(
            shape
                .strokeBorder(outerSpecularRim, lineWidth: isDragTargeted ? 1.4 : (presentation == .collapsed ? 0.55 : 0.95))
        )
    }
}
