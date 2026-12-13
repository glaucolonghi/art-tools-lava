import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import LavaStudio

final class RotateTests: XCTestCase {
    /// A 60×40 image: red on the left half, blue on the right.
    private func write(_ type: UTType, to url: URL) throws {
        let w = 60, h = 40
        var rgba = [UInt8](repeating: 255, count: w * h * 4)
        for y in 0..<h { for x in 0..<w {
            let i = (y * w + x) * 4
            rgba[i] = x < w / 2 ? 230 : 20; rgba[i + 1] = 20; rgba[i + 2] = x < w / 2 ? 20 : 230
        } }
        let cg = try XCTUnwrap(PixelImage(width: w, height: h, rgba: rgba).cgImage)
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cg, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    private func pixel(_ url: URL, x: Int, y: Int) throws -> (w: Int, h: Int, r: UInt8, b: UInt8) {
        let cg = try XCTUnwrap(ImageLoader.cgImage(at: url, maxEdge: 1000))
        let image = try XCTUnwrap(PixelImage(cgImage: cg, maxEdge: 1000))
        let i = (y * image.width + x) * 4
        return (image.width, image.height, image.rgba[i], image.rgba[i + 2])
    }

    func testRotateWritesUprightFileAndKeepsBackup() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("lava-rotate-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        ImageEditor.backupFolder = folder.appendingPathComponent("Originals")
        try FileManager.default.createDirectory(at: ImageEditor.backupFolder!, withIntermediateDirectories: true)
        defer { ImageEditor.backupFolder = nil }

        for (type, ext) in [(UTType.jpeg, "jpg"), (UTType.png, "png")] {
            let file = folder.appendingPathComponent("test.\(ext)")
            try write(type, to: file)
            try ImageEditor.rotate(file, clockwise: true)
            // Clockwise: the left (red) half ends up on top.
            var p = try pixel(file, x: 20, y: 5)
            XCTAssertEqual(p.w, 40); XCTAssertEqual(p.h, 60)
            XCTAssertGreaterThan(p.r, 150, ext); XCTAssertLessThan(p.b, 100, ext)
            try ImageEditor.rotate(file, clockwise: false)
            p = try pixel(file, x: 5, y: 20)
            XCTAssertEqual(p.w, 60); XCTAssertEqual(p.h, 40)
            XCTAssertGreaterThan(p.r, 150, ext)
        }
        let backups = try FileManager.default.contentsOfDirectory(atPath: ImageEditor.backupFolder!.path)
        XCTAssertEqual(backups.count, 2, "one untouched copy per file, made on the first edit only")
        XCTAssertFalse(try FileManager.default.contentsOfDirectory(atPath: folder.path).contains { $0.hasSuffix(".lava-rotate") })
    }
}
