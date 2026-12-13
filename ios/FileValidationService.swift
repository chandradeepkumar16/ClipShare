import Foundation
import ImageIO
import PDFKit
import UIKit
import UniformTypeIdentifiers

enum FileValidationError: LocalizedError {
    case emptyFile
    case unsupportedFormat
    case corruptedImage
    case corruptedPDF

    var errorDescription: String? {
        switch self {
        case .emptyFile:
            return "Unable to save empty file."
        case .unsupportedFormat:
            return "File format not supported."
        case .corruptedImage:
            return "Unable to save image: file is corrupted."
        case .corruptedPDF:
            return "Unable to save PDF: file is corrupted."
        }
    }
}

struct ValidatedFile {
    let sanitizedFileName: String
    let kind: ReceivedFileKind
    let mimeType: String
    let data: Data
    let requiresPhotoConversion: Bool
}

final class FileValidationService {
    static let shared = FileValidationService()
    private init() {}

    private let supportedOtherExtensions: Set<String> = [
        "txt", "md", "csv", "json", "xml", "zip", "rar", "7z", "tar", "gz",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf",
        "mp4", "mov", "m4v", "mkv", "webm", "avi",
        "mp3", "m4a", "wav", "aac", "flac", "ogg",
        "html", "htm", "log", "yaml", "yml", "apk"
    ]

    func validate(
        data: Data,
        originalFileName: String,
        declaredContentType: String? = nil,
        allowAnyNonEmptyDocument: Bool = true
    ) -> Result<ValidatedFile, FileValidationError> {
        guard !data.isEmpty else {
            return .failure(.emptyFile)
        }

        let cleanedName = sanitizeFileName(originalFileName)
        let ext = (cleanedName as NSString).pathExtension.lowercased()

        // 1. Check magic bytes first (reliable even if Android sends extensionless filename)
        if let imageDetection = detectImageFormat(data: data) {
            guard isValidImageData(data) else {
                return .failure(.corruptedImage)
            }
            let finalName = ensureExtension(cleanedName, preferredExt: imageDetection.ext, allowedExts: imageDetection.aliases)
            return .success(ValidatedFile(
                sanitizedFileName: finalName,
                kind: .image,
                mimeType: imageDetection.mime,
                data: data,
                requiresPhotoConversion: imageDetection.needsConversionForPhotos
            ))
        }

        if isPDFData(data) {
            guard let pdf = PDFDocument(data: data), pdf.pageCount > 0 else {
                return .failure(.corruptedPDF)
            }
            let finalName = ensureExtension(cleanedName, preferredExt: "pdf", allowedExts: ["pdf"])
            return .success(ValidatedFile(
                sanitizedFileName: finalName,
                kind: .pdf,
                mimeType: "application/pdf",
                data: data,
                requiresPhotoConversion: false
            ))
        }

        // 2. If filename or MIME explicitly claims image/pdf but magic bytes failed -> corrupted!
        let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp", "tif", "tiff"]
        let lowerMime = (declaredContentType ?? "").lowercased()
        if imageExts.contains(ext) || lowerMime.hasPrefix("image/") {
            return .failure(.corruptedImage)
        }
        if ext == "pdf" || lowerMime == "application/pdf" {
            return .failure(.corruptedPDF)
        }

        // 3. Other safe document formats or any non-empty generic file when allowed
        if supportedOtherExtensions.contains(ext) || lowerMime.hasPrefix("text/") || allowAnyNonEmptyDocument {
            let fallbackMime = (declaredContentType?.isEmpty == false ? declaredContentType : nil) ?? "application/octet-stream"
            let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? fallbackMime
            let finalName = ext.isEmpty && lowerMime.hasPrefix("text/") ? "\(cleanedName).txt" : cleanedName
            return .success(ValidatedFile(
                sanitizedFileName: finalName,
                kind: .other,
                mimeType: mime,
                data: data,
                requiresPhotoConversion: false
            ))
        }

        return .failure(.unsupportedFormat)
    }

    /// Converts WebP (or exotic image data) to JPEG/PNG for Photos library compatibility while preserving orientation.
    func makePhotoLibraryCompatibleData(from imageData: Data) -> (data: Data, fileExtension: String)? {
        guard let image = UIImage(data: imageData) else { return nil }
        let normalized = normalizeOrientation(image)
        if let png = normalized.pngData() {
            return (png, "png")
        }
        if let jpg = normalized.jpegData(compressionQuality: 0.95) {
            return (jpg, "jpg")
        }
        return nil
    }

    // MARK: - Helpers

    private func sanitizeFileName(_ raw: String) -> String {
        let base = URL(fileURLWithPath: raw).lastPathComponent
        let cleaned = base
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? "received_file" : cleaned
    }

    private func ensureExtension(_ name: String, preferredExt: String, allowedExts: Set<String>) -> String {
        let currentExt = (name as NSString).pathExtension.lowercased()
        if allowedExts.contains(currentExt) {
            return name
        }
        let stem = (name as NSString).deletingPathExtension
        let safeStem = stem.isEmpty ? "file" : stem
        return "\(safeStem).\(preferredExt)"
    }

    private struct ImageFormatInfo {
        let ext: String
        let mime: String
        let aliases: Set<String>
        let needsConversionForPhotos: Bool
    }

    private func detectImageFormat(data: Data) -> ImageFormatInfo? {
        let bytes = [UInt8](data.prefix(16))
        guard bytes.count >= 4 else { return nil }

        // JPEG: FF D8 FF
        if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return ImageFormatInfo(ext: "jpg", mime: "image/jpeg", aliases: ["jpg", "jpeg"], needsConversionForPhotos: false)
        }
        // PNG: 89 50 4E 47
        if bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            return ImageFormatInfo(ext: "png", mime: "image/png", aliases: ["png"], needsConversionForPhotos: false)
        }
        // GIF: GIF8
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 {
            return ImageFormatInfo(ext: "gif", mime: "image/gif", aliases: ["gif"], needsConversionForPhotos: false)
        }
        // WebP: RIFF....WEBP
        if bytes.count >= 12,
           bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46,
           bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 {
            return ImageFormatInfo(ext: "webp", mime: "image/webp", aliases: ["webp"], needsConversionForPhotos: true)
        }
        // HEIC/HEIF: ....ftypheic / heix / mif1 / msf1
        if bytes.count >= 12,
           bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii) ?? ""
            if ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(brand) {
                return ImageFormatInfo(ext: "heic", mime: "image/heic", aliases: ["heic", "heif"], needsConversionForPhotos: false)
            }
        }
        // BMP: BM
        if bytes[0] == 0x42 && bytes[1] == 0x4D {
            return ImageFormatInfo(ext: "bmp", mime: "image/bmp", aliases: ["bmp"], needsConversionForPhotos: true)
        }
        // TIFF: II*\0 or MM\0*
        if (bytes[0] == 0x49 && bytes[1] == 0x49 && bytes[2] == 0x2A && bytes[3] == 0x00) ||
           (bytes[0] == 0x4D && bytes[1] == 0x4D && bytes[2] == 0x00 && bytes[3] == 0x2A) {
            return ImageFormatInfo(ext: "tiff", mime: "image/tiff", aliases: ["tif", "tiff"], needsConversionForPhotos: false)
        }

        return nil
    }

    private func isValidImageData(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return false
        }
        guard CGImageSourceGetCount(source) > 0 else {
            return false
        }
        // Verify metadata/properties can be read without decoding the full bitmap into RAM
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int else {
            return UIImage(data: data) != nil
        }
        return width > 0 && height > 0
    }

    private func isPDFData(_ data: Data) -> Bool {
        let prefix = data.prefix(1024)
        return prefix.range(of: Data("%PDF-".utf8)) != nil
    }

    private func normalizeOrientation(_ image: UIImage) -> UIImage {
        if image.imageOrientation == .up { return image }
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        let renderer = UIGraphicsImageRenderer(size: image.size, format: format)
        return renderer.image { _ in
            image.draw(in: CGRect(origin: .zero, size: image.size))
        }
    }
}
