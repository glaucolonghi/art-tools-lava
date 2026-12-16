import XCTest
import CoreGraphics
@testable import LavaStudio

final class DuplicateTests: XCTestCase {
    /// A test picture: soft light-and-dark waves (clear changes in brightness from cell to cell, like a
    /// real photo, so the hash bits aren't near-ties) with a few blocks, drawn at any size.
    private func picture(width: Int, height: Int, seed: Int = 0, brightness: Double = 0) -> CGImage {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for y in 0..<height {
            for x in stride(from: 0, to: width, by: 4) {
                let u = Double(x) / Double(width), v = Double(y) / Double(height)
                let base = 0.45 + 0.35 * sin(u * 23) * cos(v * 17)
                context.setFillColor(red: base + brightness, green: base * 0.8 + 0.1 + brightness, blue: base * 0.6 + brightness, alpha: 1)
                context.fill(CGRect(x: x, y: y, width: 4, height: 1))
            }
        }
        for i in 0..<4 {
            let s = Double((seed * 7 + i * 13) % 10) / 10
            context.setFillColor(red: s + brightness, green: 1 - s + brightness, blue: 0.2 + brightness, alpha: 1)
            context.fill(CGRect(x: Double(width) * s * 0.8, y: Double(height) * Double(i) / 4, width: Double(width) / 5, height: Double(height) / 6))
        }
        return context.makeImage()!
    }

    private func flat(gray: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 64, height: 64, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
        context.setFillColor(gray: gray, alpha: 1)
        context.fill(CGRect(x: 0, y: 0, width: 64, height: 64))
        return context.makeImage()!
    }

    func testResizedCopyIsNear() throws {
        let big = try XCTUnwrap(Duplicates.fingerprint(picture(width: 800, height: 600)).flatMap(Duplicates.parse))
        let small = try XCTUnwrap(Duplicates.fingerprint(picture(width: 320, height: 240)).flatMap(Duplicates.parse))
        let brighter = try XCTUnwrap(Duplicates.fingerprint(picture(width: 400, height: 300, brightness: 0.04)).flatMap(Duplicates.parse))
        XCTAssertTrue(Duplicates.isNear(big, small))
        XCTAssertTrue(Duplicates.isNear(big, brighter))
    }

    func testDifferentPicturesAreNotNear() throws {
        let a = try XCTUnwrap(Duplicates.fingerprint(picture(width: 400, height: 300, seed: 1)).flatMap(Duplicates.parse))
        let b = try XCTUnwrap(Duplicates.fingerprint(picture(width: 300, height: 400, seed: 5)).flatMap(Duplicates.parse))
        XCTAssertFalse(Duplicates.isNear(a, b))
    }

    func testFlatImagesGetNoFingerprint() {
        XCTAssertNil(Duplicates.fingerprint(flat(gray: 0)))
        XCTAssertNil(Duplicates.fingerprint(flat(gray: 1)))
    }

    private func fakePrint(bits: Int) -> Duplicates.Print {
        // The lowest `bits` bits set, spread over the four words.
        var words = [UInt64](repeating: 0, count: 4)
        for bit in 0..<bits { words[bit / 64] |= 1 << UInt64(bit % 64) }
        return Duplicates.Print(words: words)
    }

    func testSimilarityDoesNotChain() {
        // b is within tolerance of a, c is within tolerance of b but twice that from a: c must not join a's set through b.
        let step = Duplicates.tolerance
        let a = fakePrint(bits: 0), b = fakePrint(bits: step), c = fakePrint(bits: 2 * step)
        let far = Duplicates.Print(words: [~0, ~0, ~0, ~0])
        let result = Duplicates.assign([a, b, c, far], bestFirst: [0, 1, 2, 3])
        XCTAssertEqual(result[1], 0)          // b is a copy of a
        XCTAssertNil(result[2])               // c is kept: too far from a, and b isn't kept
        XCTAssertNil(result[3])
        XCTAssertEqual(result.count, 1)
    }

    func testBestCopyIsKept() {
        let a = fakePrint(bits: 0), b = fakePrint(bits: 3)
        XCTAssertEqual(Duplicates.assign([a, b], bestFirst: [1, 0]), [0: 1])
    }

    func testOldShortFingerprintsAreIgnored() {
        XCTAssertNil(Duplicates.parse(String(repeating: "a", count: 32)))
    }

    func testFingerprintRoundTrips() throws {
        let text = try XCTUnwrap(Duplicates.fingerprint(picture(width: 200, height: 150)))
        XCTAssertEqual(text.count, 64)
        XCTAssertNotNil(Duplicates.parse(text))
    }
}
