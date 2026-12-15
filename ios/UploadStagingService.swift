import Foundation
import PhotosUI
import UniformTypeIdentifiers

struct StagedUploadFile {
    let tempURL: URL
    let fileName: String
    let mimeType: String
    let byteCount: Int64
}

enum UploadStagingError: LocalizedError {
    case unreadableFile(String)
    case emptyFile(String)
    case invalidFile(String)

    var errorDescription: String? {
        switch self {
        case .unreadableFile(let name): return "Could not read \(name)"
        case .emptyFile(let name): return "\(name) is empty"
        case .invalidFile(let msg): return msg
        }
    }
}

final class UploadStagingService {
    static let shared = UploadStagingService()
    private init() {}

    private var stagingDir: URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ClipShareUploads", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    // MARK: - Stage from PHPickerResult (Photos Library)

    func stagePhotos(from results: [PHPickerResult]) async -> (staged: [StagedUploadFile], errors: [String]) {
        var staged: [StagedUploadFile] = []
        var errors: [String] = []

        for (index, result) in results.enumerated() {
            do {
                let file = try await stageSinglePhoto(result: result, index: index)
                staged.append(file)
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        return (staged, errors)
    }

    private func stageSinglePhoto(result: PHPickerResult, index: Int) async throws -> StagedUploadFile {
        let provider = result.itemProvider
        let preferredTypeId = pickBestImageTypeIdentifier(for: provider)

        let rawCopied: (url: URL, suggestedName: String, typeId: String) = try await withCheckedThrowingContinuation { continuation in
            provider.loadFileRepresentation(forTypeIdentifier: preferredTypeId) { url, error in
                if let error {
                    continuation.resume(throwing: UploadStagingError.unreadableFile(error.localizedDescription))
                    return
                }
                guard let url else {
                    continuation.resume(throwing: UploadStagingError.unreadableFile("image #\(index + 1)"))
                    return
                }

                // Must copy synchronously before loadFileRepresentation returns and deletes `url`
                let extFromURL = url.pathExtension
                let extFromUTType = UTType(preferredTypeId)?.preferredFilenameExtension ?? "jpg"
                let chosenExt = extFromURL.isEmpty ? extFromUTType : extFromURL

                let baseName = provider.suggestedName?.trimmingCharacters(in: .whitespacesAndNewlines)
                let rawName: String
                if let baseName, !baseName.isEmpty {
                    let currentExt = (baseName as NSString).pathExtension
                    rawName = currentExt.isEmpty ? "\(baseName).\(chosenExt)" : baseName
                } else if !url.lastPathComponent.isEmpty {
                    rawName = url.lastPathComponent
                } else {
                    rawName = "photo_\(Int(Date().timeIntervalSince1970))_\(index + 1).\(chosenExt)"
                }

                let destURL = self.stagingDir.appendingPathComponent("\(UUID().uuidString)_\(self.sanitizeFileName(rawName))")
                do {
                    try FileManager.default.copyItem(at: url, to: destURL)
                    continuation.resume(returning: (destURL, rawName, preferredTypeId))
                } catch {
                    continuation.resume(throwing: UploadStagingError.unreadableFile(rawName))
                }
            }
        }

        return try validateAndFinalizeStagedFile(
            tempURL: rawCopied.url,
            originalName: rawCopied.suggestedName,
            declaredMime: UTType(rawCopied.typeId)?.preferredMIMEType
        )
    }

    private func pickBestImageTypeIdentifier(for provider: NSItemProvider) -> String {
        let preferredOrder = [
            UTType.jpeg.identifier,
            UTType.png.identifier,
            UTType.heic.identifier,
            UTType.heif.identifier,
            UTType.webP.identifier,
            UTType.gif.identifier,
            UTType.tiff.identifier,
            UTType.bmp.identifier,
            UTType.mpeg4Movie.identifier,
            UTType.quickTimeMovie.identifier,
            UTType.movie.identifier,
            UTType.video.identifier,
            UTType.image.identifier
        ]
        for typeId in preferredOrder where provider.hasItemConformingToTypeIdentifier(typeId) {
            return typeId
        }
        return provider.registeredTypeIdentifiers.first ?? UTType.image.identifier
    }

    // MARK: - Stage from Files / Document Picker URLs

    func stageDocumentURLs(_ urls: [URL]) async -> (staged: [StagedUploadFile], errors: [String]) {
        var staged: [StagedUploadFile] = []
        var errors: [String] = []

        for url in urls {
            do {
                let file = try await Task.detached(priority: .userInitiated) {
                    try self.stageSingleDocumentURL(url)
                }.value
                staged.append(file)
            } catch {
                errors.append(error.localizedDescription)
            }
        }
        return (staged, errors)
    }

    private func stageSingleDocumentURL(_ url: URL) throws -> StagedUploadFile {
        let accessed = url.startAccessingSecurityScopedResource()
        defer {
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
        }

        let fileName = url.lastPathComponent.isEmpty ? "document" : url.lastPathComponent
        let destURL = stagingDir.appendingPathComponent("\(UUID().uuidString)_\(sanitizeFileName(fileName))")

        var coordinationError: NSError?
        var copyError: Error?

        let coordinator = NSFileCoordinator()
        coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError) { coordinatedURL in
            do {
                if FileManager.default.fileExists(atPath: destURL.path) {
                    try FileManager.default.removeItem(at: destURL)
                }
                try FileManager.default.copyItem(at: coordinatedURL, to: destURL)
            } catch {
                copyError = error
            }
        }

        if let coordinationError {
            throw UploadStagingError.unreadableFile(coordinationError.localizedDescription)
        }
        if let copyError {
            throw UploadStagingError.unreadableFile(copyError.localizedDescription)
        }

        let ext = (fileName as NSString).pathExtension.lowercased()
        let mime = UTType(filenameExtension: ext)?.preferredMIMEType
        return try validateAndFinalizeStagedFile(tempURL: destURL, originalName: fileName, declaredMime: mime)
    }

    // MARK: - Validation & Cleanup

    private func validateAndFinalizeStagedFile(tempURL: URL, originalName: String, declaredMime: String?) throws -> StagedUploadFile {
        let attrs = try? FileManager.default.attributesOfItem(atPath: tempURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            try? FileManager.default.removeItem(at: tempURL)
            throw UploadStagingError.emptyFile(originalName)
        }

        let data = try Data(contentsOf: tempURL, options: [.mappedIfSafe])
        switch FileValidationService.shared.validate(data: data, originalFileName: originalName, declaredContentType: declaredMime) {
        case .success(let validated):
            return StagedUploadFile(
                tempURL: tempURL,
                fileName: validated.sanitizedFileName,
                mimeType: validated.mimeType,
                byteCount: size
            )
        case .failure(let err):
            // Allow generic documents selected explicitly from Files if non-empty and not a corrupted image/PDF
            if case .unsupportedFormat = err {
                let safeName = sanitizeFileName(originalName)
                let ext = (safeName as NSString).pathExtension.lowercased()
                let mime = declaredMime ?? UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
                return StagedUploadFile(tempURL: tempURL, fileName: safeName, mimeType: mime, byteCount: size)
            }
            try? FileManager.default.removeItem(at: tempURL)
            throw UploadStagingError.invalidFile(err.localizedDescription)
        }
    }

    func cleanup(_ staged: StagedUploadFile) {
        try? FileManager.default.removeItem(at: staged.tempURL)
    }

    private func sanitizeFileName(_ name: String) -> String {
        let base = URL(fileURLWithPath: name).lastPathComponent
        let cleaned = base
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "file" : cleaned
    }
}
