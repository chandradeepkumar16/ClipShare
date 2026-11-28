import Foundation

final class IncomingFileHandler {
    static let shared = IncomingFileHandler()

    private let validator = FileValidationService.shared
    private let storage = DocumentStorageService.shared
    private let photos = PhotoLibraryService.shared

    private init() {}

    func handleIncomingFile(data: Data, originalFileName: String, contentType: String? = nil) async -> IncomingFileOutcome {
        switch validator.validate(data: data, originalFileName: originalFileName, declaredContentType: contentType) {
        case .failure(let err):
            return IncomingFileOutcome(
                success: false,
                record: nil,
                userMessage: err.localizedDescription,
                needsPhotosPermission: false
            )

        case .success(let validated):
            do {
                let initialStatus: String
                switch validated.kind {
                case .image: initialStatus = "Image received. Saving to Photos..."
                case .pdf: initialStatus = "PDF saved successfully."
                case .other: initialStatus = "File saved to ClipShare storage."
                }

                var record = try storage.saveToPersistentStorage(
                    validated: validated,
                    savedToPhotos: false,
                    photoLocalId: nil,
                    statusMessage: initialStatus
                )
                let savedURL = storage.fileURL(for: record)

                if validated.kind == .image {
                    let photoResult = await photos.saveImageToPhotos(
                        fileURL: savedURL,
                        imageData: validated.data,
                        requiresConversion: validated.requiresPhotoConversion
                    )

                    switch photoResult {
                    case .saved(let localId):
                        record.savedToPhotos = true
                        record.photoLocalIdentifier = localId
                        record.statusMessage = "Image saved to Photos."
                        storage.updateRecord(record)
                        return IncomingFileOutcome(
                            success: true,
                            record: record,
                            userMessage: "Image saved to Photos: \(record.fileName)",
                            needsPhotosPermission: false
                        )

                    case .permissionDenied:
                        record.savedToPhotos = false
                        record.statusMessage = "Photos permission required (saved in app storage)."
                        storage.updateRecord(record)
                        return IncomingFileOutcome(
                            success: true,
                            record: record,
                            userMessage: "Photos permission required. Saved \(record.fileName) in app storage.",
                            needsPhotosPermission: true
                        )

                    case .failed(let reason):
                        record.savedToPhotos = false
                        record.statusMessage = "Saved in app storage (\(reason))."
                        storage.updateRecord(record)
                        return IncomingFileOutcome(
                            success: true,
                            record: record,
                            userMessage: "Unable to save to Photos (\(reason)). Kept in app storage.",
                            needsPhotosPermission: false
                        )
                    }
                } else if validated.kind == .pdf {
                    return IncomingFileOutcome(
                        success: true,
                        record: record,
                        userMessage: "PDF saved successfully: \(record.fileName)",
                        needsPhotosPermission: false
                    )
                } else {
                    return IncomingFileOutcome(
                        success: true,
                        record: record,
                        userMessage: "File saved successfully: \(record.fileName)",
                        needsPhotosPermission: false
                    )
                }
            } catch {
                return IncomingFileOutcome(
                    success: false,
                    record: nil,
                    userMessage: "Storage operation failed: \(error.localizedDescription)",
                    needsPhotosPermission: false
                )
            }
        }
    }

    func retrySaveToPhotos(record: ReceivedFileRecord) async -> IncomingFileOutcome {
        let url = storage.fileURL(for: record)
        guard let data = try? Data(contentsOf: url) else {
            return IncomingFileOutcome(
                success: false,
                record: nil,
                userMessage: "Unable to read retained image file.",
                needsPhotosPermission: false
            )
        }
        let requiresConv = record.mimeType == "image/webp" || record.mimeType == "image/bmp"
        let result = await photos.saveImageToPhotos(fileURL: url, imageData: data, requiresConversion: requiresConv)
        var updated = record
        switch result {
        case .saved(let localId):
            updated.savedToPhotos = true
            updated.photoLocalIdentifier = localId
            updated.statusMessage = "Image saved to Photos."
            storage.updateRecord(updated)
            return IncomingFileOutcome(
                success: true,
                record: updated,
                userMessage: "Image saved to Photos: \(updated.fileName)",
                needsPhotosPermission: false
            )
        case .permissionDenied:
            return IncomingFileOutcome(
                success: false,
                record: updated,
                userMessage: "Photos permission required. Enable Photos access in Settings.",
                needsPhotosPermission: true
            )
        case .failed(let reason):
            return IncomingFileOutcome(
                success: false,
                record: updated,
                userMessage: "Unable to save image: \(reason)",
                needsPhotosPermission: false
            )
        }
    }
}
