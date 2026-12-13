import XCTest
import ImageIO
import UniformTypeIdentifiers
@testable import LavaStudio

final class LogTests: XCTestCase {
    func testOldEntryStillDecodes() throws {
        let json = """
        {"id":"6F9619FF-8B86-D011-B42D-00C04FC964FF","date":700000000,"refPath":"/tmp/a.jpg","category":"heads",
         "breakdown":"Session · 3 refs","imageFile":"","seconds":95,"note":""}
        """
        let entry = try JSONDecoder().decode(StudyLogEntry.self, from: Data(json.utf8))
        XCTAssertNil(entry.refs)
        XCTAssertEqual(entry.photoNames, [])
        XCTAssertEqual(entry.allRefs, [LoggedRef(path: "/tmp/a.jpg", category: .heads, seconds: 95)])
        XCTAssertEqual(entry.groupsTitle, "Heads")
        XCTAssertTrue(entry.isSession)
    }

    func testNewEntryRoundTrips() throws {
        let refs = [LoggedRef(path: "/tmp/a.jpg", category: .heads, seconds: 60),
                    LoggedRef(path: "/tmp/b.jpg", category: .figure, seconds: 42)]
        let entry = StudyLogEntry(refPath: "/tmp/a.jpg", category: .heads, breakdown: "Session · 2 refs", imageFile: "", seconds: 102,
                                  refs: refs, groups: [.heads, .figure], secondsPerRef: 60, photos: ["A.jpg", "B.jpg"])
        let back = try JSONDecoder().decode(StudyLogEntry.self, from: JSONEncoder().encode(entry))
        XCTAssertEqual(back, entry)
        XCTAssertEqual(back.allRefs, refs)
        XCTAssertEqual(back.groupsTitle, "Heads + Figure")
        XCTAssertEqual(back.photoNames, ["A.jpg", "B.jpg"])
    }

    @MainActor func testSessionCountsTimePerReference() {
        let items = ["a", "b", "c"].map { RefItem(path: "/tmp/\($0).jpg", folderID: UUID(), size: 0, modified: 0) }
        let state = SessionState(refs: items, secondsPerRef: 60, groups: [.heads]) { _ in }
        XCTAssertEqual(state.shownRefs.map(\.path), ["/tmp/a.jpg"])
        state.next()
        state.previous()
        XCTAssertEqual(state.shownRefs.map(\.path), ["/tmp/a.jpg", "/tmp/b.jpg"])
    }

    func testPhotoImportCopiesUprightJPEGAndLeavesOriginal() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("lava-photo-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        // 40×20 PNG tagged with EXIF orientation 6 (rotated 90°), so it should come out 20×40.
        let ctx = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1)); ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        let original = dir.appendingPathComponent("photo.png")
        let dest = CGImageDestinationCreateWithURL(original as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, [kCGImagePropertyOrientation: 6] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        let before = try Data(contentsOf: original)

        let out = dir.appendingPathComponent("Photos"); try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let name = try PhotoImporter.importPhoto(original, into: out)
        XCTAssertTrue(name.hasSuffix(".jpg"))
        let source = CGImageSourceCreateWithURL(out.appendingPathComponent(name) as CFURL, nil)!
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let image = CGImageSourceCreateImageAtIndex(source, 0, nil)!
        XCTAssertEqual(image.width, 20); XCTAssertEqual(image.height, 40)
        XCTAssertEqual(try Data(contentsOf: original), before)
    }
}
