import Foundation
import CoreGraphics
import ImageIO

/// Finds duplicate images (the same picture resized, recompressed or lightly edited) with a
/// 256-bit perceptual hash. Deliberately strict: frames of the same photo shoot are not duplicates.
enum Duplicates {
    /// A 256-bit difference hash: on a 17 × 16 grid of gray cells, is each cell brighter than its right neighbour.
    struct Print: Equatable {
        var words: [UInt64]
        func distance(to other: Print) -> Int {
            zip(words, other.words).reduce(0) { $0 + ($1.0 ^ $1.1).nonzeroBitCount }
        }
    }

    /// Bits (of 256) two images may differ by and still count as the same picture. Resized or
    /// recompressed copies land around 0–4; different frames of the same photo shoot start near 7.
    static let tolerance = 5

    /// A 64-character hex fingerprint, or nil for near-uniform images whose hashes mean nothing.
    static func fingerprint(_ image: CGImage) -> String? {
        guard let grid = cells(image, columns: 17, rows: 16) else { return nil }
        let mean = grid.reduce(0, +) / Double(grid.count)
        let variance = grid.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(grid.count)
        guard variance > 9 else { return nil }
        var words = [UInt64](repeating: 0, count: 4)
        for row in 0..<16 {
            for column in 0..<16 {
                let bit = row * 16 + column
                if grid[row * 17 + column] > grid[row * 17 + column + 1] { words[bit / 64] |= 1 << UInt64(63 - bit % 64) }
            }
        }
        return words.map { String(format: "%016llx", $0) }.joined()
    }

    /// Older, coarser fingerprints (32 characters) are not accepted, so those images get fingerprinted again.
    static func parse(_ fingerprint: String) -> Print? {
        guard fingerprint.count == 64 else { return nil }
        var words: [UInt64] = []
        var rest = Substring(fingerprint)
        while !rest.isEmpty {
            guard let word = UInt64(rest.prefix(16), radix: 16) else { return nil }
            words.append(word)
            rest = rest.dropFirst(16)
        }
        return Print(words: words)
    }

    static func isNear(_ a: Print, _ b: Print) -> Bool { a.distance(to: b) <= tolerance }

    /// Goes through the images best copy first. Each one is compared directly with the copies already
    /// kept: if it matches one, it is a duplicate of it; otherwise it is kept. Because nothing is matched
    /// through a third image, similarity can never chain from one picture to a different one.
    /// Returns duplicate index → kept index (indices into `prints`).
    static func assign(_ prints: [Print], bestFirst order: [Int]) -> [Int: Int] {
        var kept: [Int] = []
        var duplicates: [Int: Int] = [:]
        for i in order {
            if let match = kept.first(where: { isNear(prints[i], prints[$0]) }) {
                duplicates[i] = match
            } else {
                kept.append(i)
            }
        }
        return duplicates
    }

    /// Full pixel count of the file, used to keep the largest copy.
    static func pixelCount(_ url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
        return width * height
    }

    /// Gray values averaged over a columns × rows grid (drawn at 8× and box-averaged, so it doesn't alias).
    private static func cells(_ image: CGImage, columns: Int, rows: Int) -> [Double]? {
        let width = columns * 8, height = rows * 8
        var pixels = [UInt8](repeating: 0, count: width * height)
        let drawn: Bool = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width,
                                          space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.interpolationQuality = .high
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        var out = [Double](repeating: 0, count: columns * rows)
        for row in 0..<rows {
            for column in 0..<columns {
                var sum = 0
                for y in 0..<8 { for x in 0..<8 { sum += Int(pixels[(row * 8 + y) * width + column * 8 + x]) } }
                out[row * columns + column] = Double(sum) / 64
            }
        }
        return out
    }
}
