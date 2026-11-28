import Foundation
import Photos
import UIKit

enum PhotoSaveResult: Equatable {
    case saved(localIdentifier: String)
    case permissionDenied
    case failed(String)
}

final class PhotoLibraryService {
    static let shared = PhotoLibraryService()
    private init() {}

    func saveImageToPhotos(fileURL: URL, imageData: Data, requiresConversion: Bool) async -> PhotoSaveResult {
        let authorized = await ensureAddAuthorization()
        guard authorized else {
            return .permissionDenied
        }

        // If format needs conversion (e.g., WebP/BMP), create a temporary PNG/JPG
        var uploadURL = fileURL
        var tempConvertedURL: URL?

        if requiresConversion {
            guard let converted = FileValidationService.shared.makePhotoLibraryCompatibleData(from: imageData) else {
                return .failed("Unable to convert image for Photos library.")
            }
            let tmp = FileManager.default.temporaryDirectory
                .appendingPathComponent("clipshare_photo_\(UUID().uuidString).\(converted.fileExtension)")
            do {
                try converted.data.write(to: tmp, options: [.atomic])
                uploadURL = tmp
                tempConvertedURL = tmp
            } catch {
                return .failed("Unable to prepare image for Photos library.")
            }
        }

        defer {
            if let tempConvertedURL {
                try? FileManager.default.removeItem(at: tempConvertedURL)
            }
        }

        return await withCheckedContinuation { continuation in
            var createdIdentifier: String?
            PHPhotoLibrary.shared().performChanges({
                let request = PHAssetCreationRequest.forAsset()
                let options = PHAssetResourceCreationOptions()
                options.originalFilename = uploadURL.lastPathComponent
                request.addResource(with: .photo, fileURL: uploadURL, options: options)
                createdIdentifier = request.placeholderForCreatedAsset?.localIdentifier
            }, completionHandler: { success, error in
                if success, let createdIdentifier {
                    continuation.resume(returning: .saved(localIdentifier: createdIdentifier))
                } else {
                    let msg = error?.localizedDescription ?? "Unable to save image to Photos."
                    continuation.resume(returning: .failed(msg))
                }
            })
        }
    }

    func verifyAssetExists(localIdentifier: String) -> Bool {
        let readStatus = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        guard readStatus == .authorized || readStatus == .limited else {
            return false
        }
        let result = PHAsset.fetchAssets(withLocalIdentifiers: [localIdentifier], options: nil)
        return result.count > 0
    }

    private func ensureAddAuthorization() async -> Bool {
        let currentAdd = PHPhotoLibrary.authorizationStatus(for: .addOnly)
        let currentReadWrite = PHPhotoLibrary.authorizationStatus(for: .readWrite)

        if currentAdd == .authorized || currentAdd == .limited ||
           currentReadWrite == .authorized || currentReadWrite == .limited {
            return true
        }

        if currentAdd == .denied || currentAdd == .restricted {
            return false
        }

        let grantedStatus = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        return grantedStatus == .authorized || grantedStatus == .limited
    }
}
