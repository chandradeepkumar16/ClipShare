import Foundation

@MainActor
final class ActivityLogger: ObservableObject {
    static let shared = ActivityLogger()

    @Published private(set) var entries: [ActivityLogEntry] = []
    private let maxEntries = 300
    private let formatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm:ss"
        return df
    }()

    private init() {}

    nonisolated func log(_ text: String, level: ActivityLogLevel = .info) {
        Task { @MainActor in
            let entry = ActivityLogEntry(
                timeString: formatter.string(from: Date()),
                text: text,
                level: level
            )
            entries.append(entry)
            if entries.count > maxEntries {
                entries.removeFirst(entries.count - maxEntries)
            }
        }
    }

    func clear() {
        entries.removeAll()
    }
}
