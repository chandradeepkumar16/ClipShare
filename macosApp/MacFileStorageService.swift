import AppKit
import Foundation
import UniformTypeIdentifiers

struct StagedMacUpload {
    let tempURL: URL
    let fileName: String
    let mimeType: String
    let kind: ReceivedFileKind
    let byteCount: Int64
}

final class MacFileStorageService {
    static let shared = MacFileStorageService()

    private let lock = NSLock()
    private let fm = FileManager.default
    private var activeSecurityScopedDir: URL?

    private init() {
        _ = resolveDownloadDirectory()
    }

    var stagingDirectory: URL {
        let dir = fm.temporaryDirectory.appendingPathComponent("ClipShareMacStaging", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    var pendingScreenshotsDirectory: URL {
        let dir = fm.temporaryDirectory.appendingPathComponent("ClipSharePendingScreenshots", isDirectory: true)
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    func resolveDownloadDirectory() -> URL {
        if let bookmarkData = MacPreferences.shared.downloadFolderBookmark {
            var isStale = false
            if let url = try? URL(
                resolvingBookmarkData: bookmarkData,
                options: [.withSecurityScope],
                relativeTo: nil,
                bookmarkDataIsStale: &isStale
            ) {
                if activeSecurityScopedDir != url {
                    activeSecurityScopedDir?.stopAccessingSecurityScopedResource()
                    _ = url.startAccessingSecurityScopedResource()
                    activeSecurityScopedDir = url
                }
                if isStale, let fresh = try? url.bookmarkData(options: [.withSecurityScope]) {
                    MacPreferences.shared.downloadFolderBookmark = fresh
                }
                try? fm.createDirectory(at: url, withIntermediateDirectories: true)
                return url
            }
        }

        let downloads = fm.urls(for: .downloadsDirectory, in: .userDomainMask)[0]
        let clipshareDir = downloads.appendingPathComponent("ClipShare", isDirectory: true)
        try? fm.createDirectory(at: clipshareDir, withIntermediateDirectories: true)
        return clipshareDir
    }

    func setCustomDownloadDirectory(_ url: URL) -> Bool {
        do {
            let bookmark = try url.bookmarkData(options: [.withSecurityScope])
            MacPreferences.shared.downloadFolderBookmark = bookmark
            _ = resolveDownloadDirectory()
            return true
        } catch {
            return false
        }
    }

    func resetDownloadDirectoryToDefault() {
        activeSecurityScopedDir?.stopAccessingSecurityScopedResource()
        activeSecurityScopedDir = nil
        MacPreferences.shared.downloadFolderBookmark = nil
    }

    func saveIncomingFile(data: Data, desiredName: String) throws -> URL {
        lock.lock()
        defer { lock.unlock() }

        let destDir = resolveDownloadDirectory()
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let uniqueName = uniqueFileName(for: desiredName, in: destDir)
        let destURL = destDir.appendingPathComponent(uniqueName)
        try data.write(to: destURL, options: [.atomic])
        return destURL
    }

    func saveIncomingFile(fromTempURL tempURL: URL, desiredName: String) throws -> URL {
        lock.lock()
        defer { lock.unlock() }

        let destDir = resolveDownloadDirectory()
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
        let uniqueName = uniqueFileName(for: desiredName, in: destDir)
        let destURL = destDir.appendingPathComponent(uniqueName)
        do {
            try fm.moveItem(at: tempURL, to: destURL)
        } catch {
            try fm.copyItem(at: tempURL, to: destURL)
            try? fm.removeItem(at: tempURL)
        }
        return destURL
    }

    func uniqueFileName(for desiredName: String, in directory: URL) -> String {
        let baseURL = URL(fileURLWithPath: desiredName)
        let ext = baseURL.pathExtension
        let stem = baseURL.deletingPathExtension().lastPathComponent

        var candidate = desiredName
        var counter = 1
        while fm.fileExists(atPath: directory.appendingPathComponent(candidate).path) {
            if ext.isEmpty {
                candidate = "\(stem) (\(counter))"
            } else {
                candidate = "\(stem) (\(counter)).\(ext)"
            }
            counter += 1
        }
        return candidate
    }

    // MARK: - Stage Files & Folders for Outgoing Transfer

    func stageURLsForUpload(_ urls: [URL]) -> (staged: [StagedMacUpload], errors: [String]) {
        var expandedFiles: [URL] = []

        for url in urls {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }

            var isDir: ObjCBool = false
            if fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: [.isRegularFileKey],
                    options: [.skipsHiddenFiles]
                ) {
                    for case let childURL as URL in enumerator {
                        let vals = try? childURL.resourceValues(forKeys: [.isRegularFileKey])
                        if vals?.isRegularFile == true {
                            expandedFiles.append(childURL)
                        }
                    }
                }
            } else {
                expandedFiles.append(url)
            }
        }

        var staged: [StagedMacUpload] = []
        var errors: [String] = []

        for fileURL in expandedFiles {
            do {
                let item = try stageSingleFile(fileURL)
                staged.append(item)
            } catch {
                errors.append(error.localizedDescription)
            }
        }

        return (staged, errors)
    }

    private func stageSingleFile(_ url: URL) throws -> StagedMacUpload {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let fileName = FileValidationService.shared.sanitizeFileName(url.lastPathComponent)
        let destURL = stagingDirectory.appendingPathComponent("\(UUID().uuidString)_\(fileName)")

        var coordError: NSError?
        var copyError: Error?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordError) { coordinated in
            do {
                try fm.copyItem(at: coordinated, to: destURL)
            } catch {
                copyError = error
            }
        }

        if let coordError { throw coordError }
        if let copyError { throw copyError }

        let attrs = try fm.attributesOfItem(atPath: destURL.path)
        let size = (attrs[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? fm.removeItem(at: destURL)
            throw FileValidationError.emptyFile
        }

        let ext = (fileName as NSString).pathExtension.lowercased()
        let declaredMime = UTType(filenameExtension: ext)?.preferredMIMEType

        switch FileValidationService.shared.validateFile(
            at: destURL,
            originalFileName: fileName,
            declaredContentType: declaredMime,
            allowAnyNonEmptyDocument: true
        ) {
        case .success(let validated):
            return StagedMacUpload(
                tempURL: destURL,
                fileName: validated.sanitizedFileName,
                mimeType: validated.mimeType,
                kind: validated.kind,
                byteCount: size
            )
        case .failure(let err):
            try? fm.removeItem(at: destURL)
            throw err
        }
    }

    func cleanupStaged(_ staged: StagedMacUpload) {
        try? fm.removeItem(at: staged.tempURL)
    }

    // MARK: - Recent Photos Scanner (matches desktop/server.js 5-minute window)

    func scanRecentPhotos(windowSeconds: TimeInterval = 300) -> [RecentPhotoItem] {
        let cutoff = Date().addingTimeInterval(-windowSeconds)
        let home = fm.homeDirectoryForCurrentUser
        let candidates: [URL] = [
            resolveDownloadDirectory(),
            home.appendingPathComponent("Downloads", isDirectory: true),
            home.appendingPathComponent("Desktop", isDirectory: true),
            home.appendingPathComponent("Pictures", isDirectory: true)
        ]

        var seenPaths = Set<String>()
        var results: [RecentPhotoItem] = []
        let photoExts = FileValidationService.shared.photoExtensions

        for dir in candidates {
            guard let items = try? fm.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for itemURL in items {
                guard !seenPaths.contains(itemURL.path) else { continue }
                let ext = itemURL.pathExtension.lowercased()
                guard photoExts.contains(ext) else { continue }

                guard let vals = try? itemURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]),
                      vals.isRegularFile == true,
                      let modDate = vals.contentModificationDate,
                      modDate >= cutoff else { continue }

                let fileSize = Int64(vals.fileSize ?? 0)
                if MacPhotoDismissalStore.shared.isDismissed(path: itemURL.path, modifiedAt: modDate, size: fileSize) {
                    continue
                }

                seenPaths.insert(itemURL.path)
                results.append(RecentPhotoItem(
                    id: itemURL.path,
                    name: itemURL.lastPathComponent,
                    url: itemURL,
                    modifiedAt: modDate,
                    size: fileSize
                ))
            }
        }

        return results.sorted { $0.modifiedAt > $1.modifiedAt }
    }
}
