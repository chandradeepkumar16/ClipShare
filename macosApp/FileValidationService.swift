import AppKit
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

enum FileValidationError: LocalizedError {
    case emptyFile
    case unsupportedFormat
    case corruptedImage
    case corruptedPDF

    var errorDescription: String? {
        switch self {
        case .emptyFile: return "File is empty."
        case .unsupportedFormat: return "File format not supported."
        case .corruptedImage: return "Unable to save image: file is corrupted."
        case .corruptedPDF: return "Unable to save PDF: file is corrupted."
        }
    }
}

struct ValidatedFile {
    let sanitizedFileName: String
    let kind: ReceivedFileKind
    let mimeType: String
    let data: Data
}

struct ValidatedFileInfo {
    let sanitizedFileName: String
    let kind: ReceivedFileKind
    let mimeType: String
}

final class FileValidationService {
    static let shared = FileValidationService()
    private init() {}

    private let supportedOtherExtensions: Set<String> = [
        "txt", "log", "md", "csv", "json", "xml", "yaml", "yml",
        "zip", "tar", "gz", "7z", "rar",
        "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf",
        "pages", "numbers", "key",
        "mp4", "mov", "m4v", "mkv", "mp3", "m4a", "wav", "aac", "flac", "svg"
    ]

    private let blockedExecutableExtensions: Set<String> = [
        "exe", "bat", "cmd", "msi", "scr", "vbs", "jse", "wsf", "com", "pif", "dll", "sys", "drv", "app", "dmg", "pkg"
    ]

    let photoExtensions: Set<String> = [
        "jpg", "jpeg", "png", "gif", "bmp", "webp", "heic", "heif", "tiff", "tif"
    ]

    func sanitizeFileName(_ raw: String) -> String {
        // Strip path traversal components and control characters
        let last = URL(fileURLWithPath: raw.replacingOccurrences(of: "\\", with: "/")).lastPathComponent
        let cleaned = last
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: ":", with: "_")
            .replacingOccurrences(of: "\"", with: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.isEmpty || cleaned == "." || cleaned == ".." {
            return "clipshare_file"
        }
        return cleaned
    }

    func validate(data: Data, originalFileName: String, declaredContentType: String? = nil, allowAnyNonEmptyDocument: Bool = false) -> Result<ValidatedFile, FileValidationError> {
        guard !data.isEmpty else {
            return .failure(.emptyFile)
        }

        let cleanedName = sanitizeFileName(originalFileName)
        let ext = (cleanedName as NSString).pathExtension.lowercased()

        if blockedExecutableExtensions.contains(ext) {
            return .failure(.unsupportedFormat)
        }

        if let imgInfo = detectImageFormat(data: data) {
            guard isValidImageData(data) else {
                return .failure(.corruptedImage)
            }
            let finalName = ensureExtension(cleanedName, preferredExt: imgInfo.ext, allowedExts: imgInfo.aliases)
            return .success(ValidatedFile(
                sanitizedFileName: finalName,
                kind: .image,
                mimeType: imgInfo.mime,
                data: data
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
                data: data
            ))
        }

        let lowerMime = (declaredContentType ?? "").lowercased()
        if photoExtensions.contains(ext) || lowerMime.hasPrefix("image/") {
            return .failure(.corruptedImage)
        }
        if ext == "pdf" || lowerMime == "application/pdf" {
            return .failure(.corruptedPDF)
        }

        if supportedOtherExtensions.contains(ext) || lowerMime.hasPrefix("text/") || allowAnyNonEmptyDocument {
            let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? declaredContentType ?? "application/octet-stream"
            return .success(ValidatedFile(
                sanitizedFileName: cleanedName,
                kind: .other,
                mimeType: mime,
                data: data
            ))
        }

        return .failure(.unsupportedFormat)
    }

    /// Memory-safe validation from a file URL (reads only header bytes for type/signature detection).
    func validateFile(at fileURL: URL, originalFileName: String, declaredContentType: String? = nil, allowAnyNonEmptyDocument: Bool = false) -> Result<ValidatedFileInfo, FileValidationError> {
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else {
            return .failure(.emptyFile)
        }

        let cleanedName = sanitizeFileName(originalFileName)
        let ext = (cleanedName as NSString).pathExtension.lowercased()

        if blockedExecutableExtensions.contains(ext) {
            return .failure(.unsupportedFormat)
        }

        let prefixData: Data
        if let fh = try? FileHandle(forReadingFrom: fileURL) {
            defer { try? fh.close() }
            prefixData = (try? fh.read(upToCount: 4096)) ?? Data()
        } else {
            return .failure(.emptyFile)
        }

        if let imgInfo = detectImageFormat(data: prefixData) {
            guard isValidImageFile(at: fileURL) else {
                return .failure(.corruptedImage)
            }
            let finalName = ensureExtension(cleanedName, preferredExt: imgInfo.ext, allowedExts: imgInfo.aliases)
            return .success(ValidatedFileInfo(
                sanitizedFileName: finalName,
                kind: .image,
                mimeType: imgInfo.mime
            ))
        }

        if isPDFData(prefixData) {
            guard let pdf = PDFDocument(url: fileURL), pdf.pageCount > 0 else {
                return .failure(.corruptedPDF)
            }
            let finalName = ensureExtension(cleanedName, preferredExt: "pdf", allowedExts: ["pdf"])
            return .success(ValidatedFileInfo(
                sanitizedFileName: finalName,
                kind: .pdf,
                mimeType: "application/pdf"
            ))
        }

        let lowerMime = (declaredContentType ?? "").lowercased()
        if photoExtensions.contains(ext) || lowerMime.hasPrefix("image/") {
            return .failure(.corruptedImage)
        }
        if ext == "pdf" || lowerMime == "application/pdf" {
            return .failure(.corruptedPDF)
        }

        if supportedOtherExtensions.contains(ext) || lowerMime.hasPrefix("text/") || allowAnyNonEmptyDocument {
            let mime = UTType(filenameExtension: ext)?.preferredMIMEType ?? declaredContentType ?? "application/octet-stream"
            return .success(ValidatedFileInfo(
                sanitizedFileName: cleanedName,
                kind: .other,
                mimeType: mime
            ))
        }

        return .failure(.unsupportedFormat)
    }

    // MARK: - Helpers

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
    }

    private func detectImageFormat(data: Data) -> ImageFormatInfo? {
        let bytes = [UInt8](data.prefix(16))
        guard bytes.count >= 4 else { return nil }

        if bytes[0] == 0xFF && bytes[1] == 0xD8 && bytes[2] == 0xFF {
            return ImageFormatInfo(ext: "jpg", mime: "image/jpeg", aliases: ["jpg", "jpeg"])
        }
        if bytes[0] == 0x89 && bytes[1] == 0x50 && bytes[2] == 0x4E && bytes[3] == 0x47 {
            return ImageFormatInfo(ext: "png", mime: "image/png", aliases: ["png"])
        }
        if bytes[0] == 0x47 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x38 {
            return ImageFormatInfo(ext: "gif", mime: "image/gif", aliases: ["gif"])
        }
        if bytes.count >= 12,
           bytes[0] == 0x52 && bytes[1] == 0x49 && bytes[2] == 0x46 && bytes[3] == 0x46,
           bytes[8] == 0x57 && bytes[9] == 0x45 && bytes[10] == 0x42 && bytes[11] == 0x50 {
            return ImageFormatInfo(ext: "webp", mime: "image/webp", aliases: ["webp"])
        }
        if bytes.count >= 12,
           bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70 {
            let brand = String(bytes: bytes[8..<12], encoding: .ascii) ?? ""
            if ["heic", "heix", "hevc", "hevx", "mif1", "msf1"].contains(brand) {
                return ImageFormatInfo(ext: "heic", mime: "image/heic", aliases: ["heic", "heif"])
            }
        }
        if bytes[0] == 0x42 && bytes[1] == 0x4D {
            return ImageFormatInfo(ext: "bmp", mime: "image/bmp", aliases: ["bmp"])
        }
        if (bytes[0] == 0x49 && bytes[1] == 0x49 && bytes[2] == 0x2A && bytes[3] == 0x00) ||
           (bytes[0] == 0x4D && bytes[1] == 0x4D && bytes[2] == 0x00 && bytes[3] == 0x2A) {
            return ImageFormatInfo(ext: "tiff", mime: "image/tiff", aliases: ["tif", "tiff"])
        }
        return nil
    }

    private func isValidImageData(_ data: Data) -> Bool {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              CGImageSourceGetCount(source) > 0 else {
            return NSImage(data: data) != nil
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = props[kCGImagePropertyPixelWidth] as? Int,
           let height = props[kCGImagePropertyPixelHeight] as? Int {
            return width > 0 && height > 0
        }
        return NSImage(data: data) != nil
    }

    private func isValidImageFile(at url: URL) -> Bool {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              CGImageSourceGetCount(source) > 0 else {
            return NSImage(contentsOf: url) != nil
        }
        if let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = props[kCGImagePropertyPixelWidth] as? Int,
           let height = props[kCGImagePropertyPixelHeight] as? Int {
            return width > 0 && height > 0
        }
        return NSImage(contentsOf: url) != nil
    }

    private func isPDFData(_ data: Data) -> Bool {
        data.prefix(1024).range(of: Data("%PDF-".utf8)) != nil
    }
}
