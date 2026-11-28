import Foundation

/// Thread-safe receiver-side transfer deduplication tracker keyed by unique transferId.
/// Deliberately does not block repeat transfers of the same filename or file contents when a
/// new transferId is issued by a separate user action.
final class TransferDeduplicationService {
    static let shared = TransferDeduplicationService()
    private init() {}

    enum State {
        case processing(startedAt: Date)
        case completed(fileName: String, completedAt: Date)
        case failed(reason: String, failedAt: Date)
    }

    enum AcquireDecision {
        case proceed
        case alreadyProcessing
        case alreadyCompleted(fileName: String)
    }

    private let lock = NSLock()
    private var states: [String: State] = [:]
    private let ttlSeconds: TimeInterval = 3600
    private let maxEntries = 500

    func tryAcquire(transferId: String?) -> AcquireDecision {
        guard let tid = transferId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tid.isEmpty else {
            return .proceed
        }

        lock.lock()
        defer { lock.unlock() }
        pruneLocked()

        if let existing = states[tid] {
            switch existing {
            case .processing:
                return .alreadyProcessing
            case .completed(let fileName, _):
                return .alreadyCompleted(fileName: fileName)
            case .failed:
                // Failed transfer is allowed to retry cleanly under the same transferId
                break
            }
        }

        states[tid] = .processing(startedAt: Date())
        return .proceed
    }

    func markCompleted(transferId: String?, fileName: String) {
        guard let tid = transferId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tid.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }
        states[tid] = .completed(fileName: fileName, completedAt: Date())
    }

    func markFailed(transferId: String?, reason: String) {
        guard let tid = transferId?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tid.isEmpty else { return }

        lock.lock()
        defer { lock.unlock() }
        states[tid] = .failed(reason: reason, failedAt: Date())
    }

    private func pruneLocked() {
        let cutoff = Date().addingTimeInterval(-ttlSeconds)
        states = states.filter { _, value in
            switch value {
            case .processing(let d), .completed(_, let d), .failed(_, let d):
                return d >= cutoff
            }
        }
        if states.count > maxEntries {
            let overflow = states.count - maxEntries
            for key in states.keys.prefix(overflow) {
                states.removeValue(forKey: key)
            }
        }
    }
}
