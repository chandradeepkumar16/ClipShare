import Foundation
import Combine
#if canImport(ActivityKit)
import ActivityKit
#endif

@MainActor
final class IosDynamicIslandManager: ObservableObject {
    static let shared = IosDynamicIslandManager()

    @Published private(set) var isActivityActive: Bool = false

    private var transientGeneration: Int = 0
    private var transientResetTask: Task<Void, Never>?
    private var currentOnlineCount: Int = 0
    private var currentConnected: Bool = false
    private var currentStatusText: String = "Ready for local Wi-Fi"
    private var currentDeviceName: String = "ClipShare"
    private var hasLiveCallBanner: Bool = false
    private var activeCallState: (title: String, subtitle: String, badgeText: String, sourceName: String)?

    private init() {}

    var supportedAndAuthorized: Bool {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            return ActivityAuthorizationInfo().areActivitiesEnabled
        }
        #endif
        return false
    }

    func syncStatus(
        onlineCount: Int,
        isConnected: Bool,
        statusText: String,
        deviceName: String
    ) {
        currentOnlineCount = onlineCount
        currentConnected = isConnected
        currentStatusText = statusText
        currentDeviceName = deviceName

        guard ClipSharePreferences.shared.dynamicIslandEnabled else {
            endAll()
            return
        }

        // Preserve foreground transient toast / live call banner while active.
        if transientResetTask != nil || hasLiveCallBanner {
            return
        }

        let stateTitle = onlineCount > 0 ? "ClipShare Connected" : "ClipShare"
        let badge = onlineCount > 0 ? "\(onlineCount)" : "LAN"
        pushState(
            title: stateTitle,
            subtitle: statusText,
            badgeText: badge,
            category: "status",
            onlineCount: onlineCount,
            isConnected: isConnected,
            sourceName: deviceName
        )
    }

    func publishEvent(
        title: String,
        subtitle: String,
        category: String,
        badgeText: String,
        sourceName: String = "",
        durationSeconds: TimeInterval = 4.5,
        stickyCall: Bool = false
    ) {
        guard ClipSharePreferences.shared.dynamicIslandEnabled else { return }

        transientResetTask?.cancel()
        transientResetTask = nil
        transientGeneration += 1
        let gen = transientGeneration
        if stickyCall {
            hasLiveCallBanner = true
            activeCallState = (title, subtitle, badgeText, sourceName)
        }

        let cleanTitle = String(title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        let cleanSubtitle = String(subtitle.trimmingCharacters(in: .whitespacesAndNewlines).prefix(96))

        pushState(
            title: cleanTitle.isEmpty ? "ClipShare" : cleanTitle,
            subtitle: cleanSubtitle.isEmpty ? currentStatusText : cleanSubtitle,
            badgeText: String(badgeText.prefix(10)),
            category: category,
            onlineCount: currentOnlineCount,
            isConnected: currentConnected,
            sourceName: sourceName
        )

        if !stickyCall {
            transientResetTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: UInt64(max(1.8, min(durationSeconds, 12.0)) * 1_000_000_000))
                guard !Task.isCancelled, let self, gen == self.transientGeneration else { return }
                self.transientResetTask = nil
                if self.hasLiveCallBanner, let call = self.activeCallState {
                    self.pushState(
                        title: call.title,
                        subtitle: call.subtitle,
                        badgeText: call.badgeText,
                        category: "call",
                        onlineCount: self.currentOnlineCount,
                        isConnected: self.currentConnected,
                        sourceName: call.sourceName
                    )
                } else {
                    self.syncStatus(
                        onlineCount: self.currentOnlineCount,
                        isConnected: self.currentConnected,
                        statusText: self.currentStatusText,
                        deviceName: self.currentDeviceName
                    )
                }
            }
        }
    }

    func clearLiveCallAndRestore() {
        hasLiveCallBanner = false
        activeCallState = nil
        transientResetTask?.cancel()
        transientResetTask = nil
        syncStatus(
            onlineCount: currentOnlineCount,
            isConnected: currentConnected,
            statusText: currentStatusText,
            deviceName: currentDeviceName
        )
    }

    func endAll() {
        transientResetTask?.cancel()
        transientResetTask = nil
        hasLiveCallBanner = false
        activeCallState = nil
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            let active = Activity<ClipShareLiveActivityAttributes>.activities
            isActivityActive = false
            Task {
                for activity in active {
                    await activity.end(nil, dismissalPolicy: .immediate)
                }
            }
        }
        #endif
    }

    private func pushState(
        title: String,
        subtitle: String,
        badgeText: String,
        category: String,
        onlineCount: Int,
        isConnected: Bool,
        sourceName: String
    ) {
        #if canImport(ActivityKit)
        if #available(iOS 16.2, *) {
            guard ActivityAuthorizationInfo().areActivitiesEnabled else {
                isActivityActive = false
                return
            }

            let state = ClipShareLiveActivityAttributes.ContentState(
                statusTitle: title,
                statusSubtitle: subtitle,
                badgeText: badgeText,
                category: category,
                onlineCount: onlineCount,
                isConnected: isConnected,
                sourceName: sourceName,
                updatedAt: Date()
            )
            let content = ActivityContent(state: state, staleDate: nil)
            let existing = Activity<ClipShareLiveActivityAttributes>.activities

            if let primary = existing.first {
                isActivityActive = true
                Task {
                    await primary.update(content)
                    if existing.count > 1 {
                        for duplicate in existing.dropFirst() {
                            await duplicate.end(nil, dismissalPolicy: .immediate)
                        }
                    }
                }
            } else {
                let attrs = ClipShareLiveActivityAttributes(deviceName: currentDeviceName)
                do {
                    _ = try Activity<ClipShareLiveActivityAttributes>.request(
                        attributes: attrs,
                        content: content,
                        pushType: nil
                    )
                    isActivityActive = true
                } catch {
                    isActivityActive = false
                }
            }
        }
        #endif
    }
}
