import AppKit
import CoreGraphics
import ImageIO

/// An 8-bit RGBA image (alpha always 255) used by every breakdown.
struct PixelImage {
    var width: Int
    var height: Int
    var rgba: [UInt8]

    var count: Int { width * height }

    /// Average color around a point given in 0...1 image coordinates (a small eyedropper, not a single noisy pixel).
    func sample(at point: CGPoint, radius: Int = 2) -> [UInt8] {
        let cx = min(width - 1, max(0, Int(point.x * CGFloat(width)))), cy = min(height - 1, max(0, Int(point.y * CGFloat(height))))
        var sum = [0, 0, 0], n = 0
        for y in max(0, cy - radius)...min(height - 1, cy + radius) {
            for x in max(0, cx - radius)...min(width - 1, cx + radius) {
                let i = (y * width + x) * 4
                sum[0] += Int(rgba[i]); sum[1] += Int(rgba[i + 1]); sum[2] += Int(rgba[i + 2]); n += 1
            }
        }
        return sum.map { UInt8($0 / max(1, n)) }
    }

    init(width: Int, height: Int, rgba: [UInt8]) {
        self.width = width
        self.height = height
        self.rgba = rgba
    }

    init(width: Int, height: Int, gray: [UInt8]) {
        self.width = width
        self.height = height
        var out = [UInt8](repeating: 255, count: width * height * 4)
        for i in 0..<(width * height) {
            out[i * 4] = gray[i]; out[i * 4 + 1] = gray[i]; out[i * 4 + 2] = gray[i]
        }
        self.rgba = out
    }

    /// Draws a CGImage onto white at the given size.
    init?(cgImage: CGImage, maxEdge: Int) {
        let scale = min(1, Double(maxEdge) / Double(max(cgImage.width, cgImage.height)))
        let w = max(1, Int((Double(cgImage.width) * scale).rounded()))
        let h = max(1, Int((Double(cgImage.height) * scale).rounded()))
        var data = [UInt8](repeating: 255, count: w * h * 4)
        let ok: Bool = data.withUnsafeMutableBytes { buffer in
            guard let ctx = CGContext(data: buffer.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
            ctx.fill(CGRect(x: 0, y: 0, width: w, height: h))
            ctx.interpolationQuality = .high
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard ok else { return nil }
        for i in stride(from: 3, to: data.count, by: 4) { data[i] = 255 }
        self.width = w
        self.height = h
        self.rgba = data
    }

    var cgImage: CGImage? {
        let data = Data(rgba) as CFData
        guard let provider = CGDataProvider(data: data) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }

    var nsImage: NSImage? {
        guard let cg = cgImage else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: width, height: height))
    }

    /// Gamma-encoded luma, 0...255 (same weighting as NotanStudio).
    var gray: [Float] {
        var g = [Float](repeating: 0, count: count)
        for i in 0..<count {
            g[i] = 0.2126 * Float(rgba[i * 4]) + 0.7152 * Float(rgba[i * 4 + 1]) + 0.0722 * Float(rgba[i * 4 + 2])
        }
        return g
    }

    func pngData() -> Data? {
        guard let cg = cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        return rep.representation(using: .png, properties: [:])
    }
}

enum ImageLoader {
    /// Loads an image file with EXIF orientation applied, downsampled to maxEdge.
    static func cgImage(at url: URL, maxEdge: Int) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxEdge
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}
