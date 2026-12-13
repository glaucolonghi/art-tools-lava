import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers

/// Edits image files in place. The first time a file is edited, an untouched copy is kept in
/// Application Support/LAVA Studio/Originals, so an edit can always be undone by hand.
enum ImageEditor {
    enum EditError: LocalizedError {
        case unreadable, unsupportedFormat(String), writeFailed
        var errorDescription: String? {
            switch self {
            case .unreadable: return "This image could not be read."
            case .unsupportedFormat(let ext): return "Rotating .\(ext) files isn't supported. Try a JPEG, PNG, HEIC or TIFF."
            case .writeFailed: return "The rotated image could not be saved."
            }
        }
    }

    /// Tests point this at a temporary folder.
    nonisolated(unsafe) static var backupFolder: URL?

    static var backups: URL {
        if let backupFolder { return backupFolder }
        let url = AppPaths.support.appendingPathComponent("Originals", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// Rotates the pixels by 90° and writes the file back in its own format, with the orientation tag reset.
    static func rotate(_ url: URL, clockwise: Bool) throws {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil), let type = CGImageSourceGetType(source) else { throw EditError.unreadable }
        guard (CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []).contains(type as String) else {
            throw EditError.unsupportedFormat(url.pathExtension.lowercased())
        }
        // Full size, with any EXIF orientation already applied.
        let fullSize: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: 100_000
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, fullSize as CFDictionary),
              let rotated = rotate90(image, clockwise: clockwise) else { throw EditError.unreadable }

        var properties = (CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]) ?? [:]
        properties[kCGImagePropertyOrientation] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        properties[kCGImagePropertyPixelWidth] = nil
        properties[kCGImagePropertyPixelHeight] = nil
        properties[kCGImageDestinationLossyCompressionQuality] = 0.95

        backUpOnce(url)
        let temp = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).lava-rotate")
        guard let destination = CGImageDestinationCreateWithURL(temp as CFURL, type, 1, nil) else { throw EditError.writeFailed }
        CGImageDestinationAddImage(destination, rotated, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { try? FileManager.default.removeItem(at: temp); throw EditError.writeFailed }
        do {
            _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        } catch {
            try? FileManager.default.removeItem(at: temp)
            throw EditError.writeFailed
        }
    }

    private static func backUpOnce(_ url: URL) {
        var hash: UInt64 = 1469598103934665603
        for byte in url.path.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let copy = backups.appendingPathComponent(String(hash, radix: 16) + "-" + url.lastPathComponent)
        guard !FileManager.default.fileExists(atPath: copy.path) else { return }
        try? FileManager.default.copyItem(at: url, to: copy)
    }

    private static func rotate90(_ image: CGImage, clockwise: Bool) -> CGImage? {
        let w = image.width, h = image.height
        let space = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        let alpha = image.alphaInfo
        let hasAlpha = !(alpha == .none || alpha == .noneSkipFirst || alpha == .noneSkipLast)
        guard let context = CGContext(data: nil, width: h, height: w, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space.model == .rgb ? space : CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: hasAlpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue)
        else { return nil }
        context.interpolationQuality = .none
        if clockwise {
            context.translateBy(x: 0, y: CGFloat(w))
            context.rotate(by: -.pi / 2)
        } else {
            context.translateBy(x: CGFloat(h), y: 0)
            context.rotate(by: .pi / 2)
        }
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }
}
