import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Copies a photo of your work into LAVA's folder as a JPEG, upright, at most 3000 px on the long edge.
enum PhotoImporter {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static func importPhoto(_ url: URL, into folder: URL) throws -> String {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { throw Failure(errorDescription: "Not an image.") }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true, // applies the EXIF orientation
            kCGImageSourceThumbnailMaxPixelSize: 3000,
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure(errorDescription: "The image couldn't be read.")
        }
        let name = UUID().uuidString + ".jpg"
        let target = folder.appendingPathComponent(name)
        guard let destination = CGImageDestinationCreateWithURL(target as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
            throw Failure(errorDescription: "The copy couldn't be written.")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure(errorDescription: "The copy couldn't be written.") }
        return name
    }

    /// Writes image data (from a drop or the iPhone camera) to a temporary file so it can be imported.
    static func temporaryFile(for data: Data, type: UTType) -> URL? {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("LAVA Photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(UUID().uuidString).appendingPathExtension(type.preferredFilenameExtension ?? "img")
        return (try? data.write(to: url)) != nil ? url : nil
    }
}
