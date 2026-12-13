import Foundation

final class DocumentStorageService {
    static let shared = DocumentStorageService()

    private let lock = NSLock()
    private let fm = FileManager.default

    private init() {
        ensureDirectories()
    }

    var documentsDirectory: URL {
        fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }

    /// Exposed in the iOS Files app under "On My iPhone -> ClipShare -> Received"
    var receivedDirectory: URL {
        documentsDirectory.appendingPathComponent("Received", isDirectory: true)
    }

    private var metadataURL: URL {
        let appSupport = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipShare", isDirectory: true)
        return appSupport.appendingPathComponent("received_files.json")
    }

    private func ensureDirectories() {
        try? fm.createDirectory(at: receivedDirectory, withIntermediateDirectories: true)
        try? fm.createDirectory(at: metadataURL.deletingLastPathComponent(), withIntermediateDirectories: true)
    }

    func saveToPersistentStorage(validated: ValidatedFile, savedToPhotos: Bool = false, photoLocalId: String? = nil, statusMessage: String) throws -> ReceivedFileRecord {
        lock.lock()
        defer { lock.unlock() }

        ensureDirectories()
        let uniqueName = uniqueFileName(for: validated.sanitizedFileName)
        let destURL = receivedDirectory.appendingPathComponent(uniqueName)

        try validated.data.write(to: destURL, options: [.atomic])

        let record = ReceivedFileRecord(
            id: UUID(),
            fileName: uniqueName,
            relativePath: "Received/\(uniqueName)",
            kind: validated.kind,
            mimeType: validated.mimeType,
            byteCount: Int64(validated.data.count),
            receivedAt: Date(),
            savedToPhotos: savedToPhotos,
            photoLocalIdentifier: photoLocalId,
            exportedToFiles: false,
            statusMessage: statusMessage
        )

        var records = loadRecordsLocked()
        records.insert(record, at: 0)
        saveRecordsLocked(records)
        return record
    }

    func loadRecords() -> [ReceivedFileRecord] {
        lock.lock()
        defer { lock.unlock() }

        let existing = loadRecordsLocked().filter { record in
            let url = documentsDirectory.appendingPathComponent(record.relativePath)
            return fm.fileExists(atPath: url.path)
        }
        return existing
    }

    func fileURL(for record: ReceivedFileRecord) -> URL {
        documentsDirectory.appendingPathComponent(record.relativePath)
    }

    func updateRecord(_ updated: ReceivedFileRecord) {
        lock.lock()
        defer { lock.unlock() }
        var records = loadRecordsLocked()
        if let idx = records.firstIndex(where: { $0.id == updated.id }) {
            records[idx] = updated
            saveRecordsLocked(records)
        }
    }

    func deleteRecord(_ record: ReceivedFileRecord) {
        lock.lock()
        defer { lock.unlock() }
        let url = documentsDirectory.appendingPathComponent(record.relativePath)
        try? fm.removeItem(at: url)
        var records = loadRecordsLocked()
        records.removeAll { $0.id == record.id }
        saveRecordsLocked(records)
    }

    func clearAllRecords() {
        lock.lock()
        defer { lock.unlock() }
        let records = loadRecordsLocked()
        for record in records {
            let url = documentsDirectory.appendingPathComponent(record.relativePath)
            try? fm.removeItem(at: url)
        }
        saveRecordsLocked([])
    }

    // MARK: - Helpers

    private func uniqueFileName(for desiredName: String) -> String {
        let baseURL = URL(fileURLWithPath: desiredName)
        let ext = baseURL.pathExtension
        let stem = baseURL.deletingPathExtension().lastPathComponent

        var candidate = desiredName
        var counter = 1
        while fm.fileExists(atPath: receivedDirectory.appendingPathComponent(candidate).path) {
            if ext.isEmpty {
                candidate = "\(stem) (\(counter))"
            } else {
                candidate = "\(stem) (\(counter)).\(ext)"
            }
            counter += 1
        }
        return candidate
    }

    private func loadRecordsLocked() -> [ReceivedFileRecord] {
        guard let data = try? Data(contentsOf: metadataURL) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([ReceivedFileRecord].self, from: data)) ?? []
    }

    private func saveRecordsLocked(_ records: [ReceivedFileRecord]) {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        if let data = try? encoder.encode(records) {
            try? data.write(to: metadataURL, options: [.atomic])
        }
    }
}
