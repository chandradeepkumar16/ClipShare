import ActivityKit
import SwiftUI
import WidgetKit

struct ClipShareDynamicIslandWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ClipShareLiveActivityAttributes.self) { context in
            lockScreenView(state: context.state)
                .activityBackgroundTint(Color(red: 0.04, green: 0.05, blue: 0.09))
                .activitySystemActionForegroundColor(Color(red: 0.31, green: 0.55, blue: 1.0))
        } dynamicIsland: { context in
            let state = context.state
            let accent = tintColor(for: state)
            let symbol = symbolName(for: state)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(accent)
                            .frame(width: 7, height: 7)
                        Image(systemName: symbol)
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .padding(.leading, 4)
                }

                DynamicIslandExpandedRegion(.trailing) {
                    Text(state.badgeText)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(accent.opacity(0.18), in: Capsule())
                        .padding(.trailing, 4)
                }

                DynamicIslandExpandedRegion(.center) {
                    Text(state.statusTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(state.statusSubtitle)
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(2)

                        HStack(spacing: 8) {
                            Link(destination: URL(string: "clipshare://sync-clipboard")!) {
                                Label("Send Clip", systemImage: "doc.on.clipboard")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color(red: 0.04, green: 0.52, blue: 1.0), in: Capsule())
                            }

                            Link(destination: URL(string: "clipshare://open")!) {
                                Label("Open", systemImage: "arrow.up.forward.app")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.white.opacity(0.9))
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.white.opacity(0.14), in: Capsule())
                            }

                            Spacer(minLength: 0)

                            if !state.sourceName.isEmpty {
                                Text(state.sourceName)
                                    .font(.caption2)
                                    .foregroundStyle(.white.opacity(0.55))
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                HStack(spacing: 4) {
                    Circle()
                        .fill(accent)
                        .frame(width: 6, height: 6)
                    Image(systemName: symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                }
            } compactTrailing: {
                Text(state.badgeText)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accent)
                    .lineLimit(1)
            } minimal: {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(accent)
            }
            .widgetURL(URL(string: "clipshare://open")!)
            .keylineTint(accent)
        }
    }

    private func lockScreenView(state: ClipShareLiveActivityAttributes.ContentState) -> some View {
        let accent = tintColor(for: state)
        let symbol = symbolName(for: state)

        return HStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accent.opacity(0.18))
                    .frame(width: 40, height: 40)
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(accent)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(state.statusTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(state.badgeText)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.16), in: Capsule())
                }
                Text(state.statusSubtitle)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(2)
            }

            Link(destination: URL(string: "clipshare://sync-clipboard")!) {
                Image(systemName: "paperplane.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 32, height: 32)
                    .background(Color(red: 0.04, green: 0.52, blue: 1.0), in: Circle())
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }

    private func symbolName(for state: ClipShareLiveActivityAttributes.ContentState) -> String {
        switch state.category {
        case "clipboard": return "doc.on.clipboard.fill"
        case "file": return "arrow.down.doc.fill"
        case "call": return "phone.fill"
        case "notification": return "bell.badge.fill"
        case "pairing": return "lock.shield.fill"
        case "ring": return "iphone.radiowaves.left.and.right"
        default: return state.isConnected ? "dot.radiowaves.left.and.right" : "wifi"
        }
    }

    private func tintColor(for state: ClipShareLiveActivityAttributes.ContentState) -> Color {
        switch state.category {
        case "clipboard": return Color(red: 0.21, green: 0.84, blue: 0.91)
        case "file": return Color(red: 0.31, green: 0.55, blue: 1.0)
        case "call": return Color(red: 0.19, green: 0.82, blue: 0.35)
        case "notification": return Color(red: 1.0, green: 0.62, blue: 0.04)
        case "pairing": return Color(red: 0.55, green: 0.44, blue: 1.0)
        case "ring": return Color(red: 1.0, green: 0.27, blue: 0.23)
        default: return state.isConnected
            ? Color(red: 0.19, green: 0.82, blue: 0.35)
            : Color(red: 0.31, green: 0.55, blue: 1.0)
        }
    }
}
