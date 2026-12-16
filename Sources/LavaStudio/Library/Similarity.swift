import Foundation
import Vision
import Accelerate
import ImageIO

/// Finds very similar images (the same photo resized or edited, burst frames, near-identical poses)
/// with Apple Vision's image feature print, on device. How similar counts as a duplicate is a setting.
enum Similarity {
    typealias Vector = [Float]

    /// The feature print for an image, scaled to unit length so distances run from 0 (same) to 2.
    static func vector(_ observation: VNFeaturePrintObservation) -> Vector? {
        let count = observation.elementCount
        guard count > 0 else { return nil }
        var v: Vector
        switch observation.elementType {
        case .float:
            v = observation.data.withUnsafeBytes { Array($0.bindMemory(to: Float.self).prefix(count)) }
        case .double:
            v = observation.data.withUnsafeBytes { $0.bindMemory(to: Double.self).prefix(count).map { Float($0) } }
        default:
            return nil
        }
        return normalized(v)
    }

    static func normalized(_ v: Vector) -> Vector? {
        var sum: Float = 0
        vDSP_svesq(v, 1, &sum, vDSP_Length(v.count))
        let length = sum.squareRoot()
        guard length > 0, length.isFinite else { return nil }
        return v.map { $0 / length }
    }

    static func distance(_ a: Vector, _ b: Vector) -> Float {
        guard a.count == b.count, !a.isEmpty else { return .infinity }
        var d: Float = 0
        vDSP_distancesq(a, 1, b, 1, &d, vDSP_Length(a.count))
        return d.squareRoot()
    }

    // MARK: The setting

    /// The Similar images slider: 0 is off, 1 only near-identical copies, 100 loosely alike.
    static let defaultSetting = 20.0

    /// Largest distance between two images that still counts as a duplicate, or nil when off.
    static func threshold(for setting: Double) -> Float? {
        guard setting >= 1 else { return nil }
        let t = (min(setting, 100) - 1) / 99
        return Float(0.03 + 0.77 * t)
    }

    /// The slider value whose threshold is `distance`, used when calibrating against known pairs.
    static func setting(for distance: Float) -> Double {
        max(1, min(100, 1 + Double((distance - 0.03) / 0.77) * 99))
    }

    /// Goes through the images best copy first. Each one is compared directly with the copies already
    /// kept: if one is within `threshold`, it is a duplicate of it; otherwise it is kept. Nothing is
    /// matched through a third image, so similarity can't chain from one picture to a different one.
    /// Returns duplicate index → kept index (indices into `vectors`).
    static func assign(_ vectors: [Vector], bestFirst order: [Int], threshold: Float) -> [Int: Int] {
        var kept: [Int] = []
        var duplicates: [Int: Int] = [:]
        for i in order {
            var best: (index: Int, distance: Float)?
            for k in kept {
                let d = distance(vectors[i], vectors[k])
                if d <= threshold, d < (best?.distance ?? .infinity) { best = (k, d) }
            }
            if let best { duplicates[i] = best.index } else { kept.append(i) }
        }
        return duplicates
    }

    // MARK: Cache

    /// Prints live beside the thumbnails, one small file per image version.
    static var folder: URL {
        let url = AppPaths.support.appendingPathComponent("Prints", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func save(_ vector: Vector, key: String) {
        let data = vector.withUnsafeBufferPointer { Data(buffer: $0) }
        try? data.write(to: folder.appendingPathComponent(key + ".f32"), options: .atomic)
    }

    static func load(key: String) -> Vector? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(key + ".f32")), data.count >= 4 else { return nil }
        return data.withUnsafeBytes { Array($0.bindMemory(to: Float.self)) }
    }

    /// Full pixel count of the file, used to keep the largest copy.
    static func pixelCount(_ url: URL) -> Int? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue else { return nil }
        return width * height
    }
}
