import Foundation
#if canImport(ActivityKit)
import ActivityKit

@available(iOS 16.2, *)
struct ClipShareLiveActivityAttributes: ActivityAttributes {
    public struct ContentState: Codable, Hashable {
        var statusTitle: String
        var statusSubtitle: String
        var badgeText: String
        var category: String
        var onlineCount: Int
        var isConnected: Bool
        var sourceName: String
        var updatedAt: Date
    }

    var deviceName: String
}
#endif
