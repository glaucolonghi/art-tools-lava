import Foundation

/// Swift port of NotanStudio's color-simplify.js, shape-smoothing.js, color-breakdown.js,
/// color-inspector.js, value-view.js and munsell-match.js.
enum ColorScience {
    static let linearTable: [Double] = (0..<256).map { c in
        let v = Double(c) / 255
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    /// Approximate Munsell Value (0...10) via the ASTM D1535 polynomial, inverted numerically.
    static func munsellValue(_ rgb: [UInt8]) -> Double {
        let luminance = 100 * (0.2126 * linearTable[Int(rgb[0])] + 0.7152 * linearTable[Int(rgb[1])] + 0.0722 * linearTable[Int(rgb[2])])
        return munsellValue(luminance: luminance)
    }

    static func munsellValue(luminance: Double) -> Double {
        var low = 0.0, high = 10.0
        for _ in 0..<32 {
            let v = (low + high) / 2
            let reflectance = 1.1914 * v - 0.22533 * v * v + 0.23352 * pow(v, 3) - 0.020484 * pow(v, 4) + 0.00081939 * pow(v, 5)
            if reflectance < luminance { low = v } else { high = v }
        }
        return (low + high) / 2
    }

    static func rgbLab(_ rgb: [UInt8]) -> [Double] {
        let v = rgb.map { linearTable[Int($0)] }
        let x = 0.4124564 * v[0] + 0.3575761 * v[1] + 0.1804375 * v[2]
        let y = 0.2126729 * v[0] + 0.7151522 * v[1] + 0.072175 * v[2]
        let z = 0.0193339 * v[0] + 0.119192 * v[1] + 0.9503041 * v[2]
        return xyzLab([x, y, z])
    }

    static let d65 = [0.95047, 1.0, 1.08883]

    static func xyzLab(_ xyz: [Double]) -> [Double] {
        let f = xyz.enumerated().map { i, value -> Double in
            let t = value / d65[i]
            return t > pow(6.0 / 29, 3) ? cbrt(t) : t / (3 * pow(6.0 / 29, 2)) + 4.0 / 29
        }
        return [116 * f[1] - 16, 500 * (f[0] - f[1]), 200 * (f[1] - f[2])]
    }

    /// CIELAB C*ab chroma (not Munsell chroma).
    static func labChroma(_ rgb: [UInt8]) -> Double {
        let lab = rgbLab(rgb)
        return hypot(lab[1], lab[2])
    }

    /// Luminance-matched gray, gamma encoded.
    static func valueGray(_ rgb: [UInt8]) -> UInt8 {
        let l = 0.2126 * linearTable[Int(rgb[0])] + 0.7152 * linearTable[Int(rgb[1])] + 0.0722 * linearTable[Int(rgb[2])]
        let g = l <= 0.0031308 ? 12.92 * l : 1.055 * pow(l, 1 / 2.4) - 0.055
        return UInt8(max(0, min(255, (255 * g).rounded())))
    }

    static func valueOnly(_ image: PixelImage) -> PixelImage {
        var out = image.rgba
        for i in stride(from: 0, to: out.count, by: 4) {
            let g = valueGray([out[i], out[i + 1], out[i + 2]])
            out[i] = g; out[i + 1] = g; out[i + 2] = g
        }
        return PixelImage(width: image.width, height: image.height, rgba: out)
    }

    static func rgb(hex: String) -> [UInt8] {
        let v = UInt32(hex.trimmingCharacters(in: CharacterSet(charactersIn: "#")), radix: 16) ?? 0
        return [UInt8((v >> 16) & 255), UInt8((v >> 8) & 255), UInt8(v & 255)]
    }

    static func hex(_ rgb: [UInt8]) -> String {
        "#" + rgb.map { String(format: "%02X", $0) }.joined()
    }
}

// MARK: Munsell renotation lookup

struct MunsellReference {
    struct Row { var hue: String; var value: Double; var chroma: Double; var lab: [Double] }
    let rows: [Row]

    static let shared: MunsellReference? = {
        guard let url = Resources.url("munsell-real", "dat"), let text = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return MunsellReference(text: text)
    }()

    init?(text: String) {
        func mul(_ m: [[Double]], _ v: [Double]) -> [Double] { m.map { row in zip(row, v).reduce(0) { $0 + $1.0 * $1.1 } } }
        let bradford = [[0.8951, 0.2664, -0.1614], [-0.7502, 1.7135, 0.0367], [0.0389, -0.0685, 1.0296]]
        let inverse = [[0.9869929, -0.1470543, 0.1599627], [0.4323053, 0.5183603, 0.0492912], [-0.0085287, 0.0400428, 0.9684867]]
        let cWhite = [0.31006 / 0.31616, 1, (1 - 0.31006 - 0.31616) / 0.31616]
        let source = mul(bradford, cWhite), target = mul(bradford, ColorScience.d65)
        func adapt(_ xyz: [Double]) -> [Double] {
            let b = mul(bradford, xyz)
            return mul(inverse, (0..<3).map { b[$0] * target[$0] / source[$0] })
        }
        var rows: [Row] = []
        for line in text.split(whereSeparator: \.isNewline).dropFirst() {
            let parts = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            guard parts.count >= 6, let v = Double(parts[1]), let c = Double(parts[2]), let x = Double(parts[3]), let y = Double(parts[4]), let bigY = Double(parts[5]), y > 0 else { continue }
            let yy = bigY * 0.00975
            rows.append(Row(hue: String(parts[0]), value: v, chroma: c, lab: ColorScience.xyzLab(adapt([x * yy / y, yy, (1 - x - y) * yy / y]))))
        }
        guard rows.count > 100 else { return nil }
        for i in 0...100 {
            let value = Double(i) / 10
            let yValue = min(1, 0.00975 * (1.1914 * value - 0.22533 * value * value + 0.23352 * pow(value, 3) - 0.020484 * pow(value, 4) + 0.00081939 * pow(value, 5)))
            rows.append(Row(hue: "N", value: value, chroma: 0, lab: ColorScience.xyzLab(ColorScience.d65.map { $0 * yValue })))
        }
        self.rows = rows
    }

    func nearest(_ rgb: [UInt8]) -> (notation: String, deltaE: Double)? {
        guard let (b, distance) = nearestRow(rgb) else { return nil }
        let notation = b.hue == "N" ? String(format: "N %.1f/", b.value) : "\(b.hue) \(Self.trim(b.value))/\(Self.trim(b.chroma))"
        return (notation, distance)
    }

    /// The closest Munsell chip, with its hue, value and chroma, and the ΔE to it.
    func nearestRow(_ rgb: [UInt8]) -> (Row, Double)? {
        let lab = ColorScience.rgbLab(rgb)
        var best: Row?
        var distance = Double.infinity
        for row in rows {
            let d = (row.lab[0] - lab[0]) * (row.lab[0] - lab[0]) + (row.lab[1] - lab[1]) * (row.lab[1] - lab[1]) + (row.lab[2] - lab[2]) * (row.lab[2] - lab[2])
            if d < distance { distance = d; best = row }
        }
        guard let b = best else { return nil }
        return (b, sqrt(distance))
    }

    private static func trim(_ v: Double) -> String { v == v.rounded() ? String(Int(v)) : String(format: "%.1f", v) }
}

// MARK: Simplification

enum ColorEngine {
    /// k-means on sampled RGB, then maps every pixel to its center (limitedPalette).
    static func limitedPalette(_ pixels: [UInt8], count: Int) -> [UInt8] {
        var samples: [[Int]] = []
        let stride = max(1, pixels.count / 4 / 4096)
        var i = 0
        while i < pixels.count { samples.append([Int(pixels[i]), Int(pixels[i + 1]), Int(pixels[i + 2])]); i += stride * 4 }
        guard !samples.isEmpty else { return pixels }
        func dist(_ a: [Int], _ b: [Int]) -> Int { (a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1]) + (a[2] - b[2]) * (a[2] - b[2]) }
        var centers = [samples[0]]
        while centers.count < count {
            var best = 0
            var candidate: [Int]?
            for s in samples {
                let d = centers.map { dist(s, $0) }.min() ?? 0
                if d > best { best = d; candidate = s }
            }
            guard let c = candidate else { break }
            centers.append(c)
        }
        func nearest(_ s: [Int]) -> Int {
            var best = Int.max, chosen = 0
            for (index, c) in centers.enumerated() { let d = dist(s, c); if d < best { best = d; chosen = index } }
            return chosen
        }
        for _ in 0..<7 {
            var sums = [[Int]](repeating: [0, 0, 0, 0], count: centers.count)
            for s in samples { let n = nearest(s); for c in 0..<3 { sums[n][c] += s[c] }; sums[n][3] += 1 }
            for index in 0..<centers.count where sums[index][3] > 0 {
                centers[index] = (0..<3).map { Int((Double(sums[index][$0]) / Double(sums[index][3])).rounded()) }
            }
        }
        var lookup = [Int16](repeating: -1, count: 32768)
        var out = pixels
        var p = 0
        while p < out.count {
            let key = (Int(out[p] >> 3) << 10) | (Int(out[p + 1] >> 3) << 5) | Int(out[p + 2] >> 3)
            if lookup[key] < 0 { lookup[key] = Int16(nearest([((key >> 10) & 31) * 8 + 4, ((key >> 5) & 31) * 8 + 4, (key & 31) * 8 + 4])) }
            let color = centers[Int(lookup[key])]
            out[p] = UInt8(color[0]); out[p + 1] = UInt8(color[1]); out[p + 2] = UInt8(color[2])
            p += 4
        }
        return out
    }

    /// Three passes of separable box blur, approximating a gaussian (softMasses).
    static func softMasses(_ source: [UInt8], _ width: Int, _ height: Int, radius: Int) -> [UInt8] {
        var channels = (0..<3).map { c in (0..<(width * height)).map { Float(source[$0 * 4 + c]) } }
        for _ in 0..<3 { for c in 0..<3 { channels[c] = NotanEngine.boxBlur(channels[c], width, height, radius) } }
        var out = source
        for i in 0..<(width * height) {
            for c in 0..<3 { out[i * 4 + c] = UInt8(max(0, min(255, channels[c][i].rounded()))) }
        }
        return out
    }

    /// Recursive edge-aware smoothing that keeps shape boundaries (smoothWithinShapes).
    static func smoothWithinShapes(_ source: [UInt8], _ width: Int, _ height: Int, detail: Double, protection: Double, passes: Int = 3) -> [UInt8] {
        var pixels = source.map { Float($0) }
        var horizontal = [Float](repeating: 0, count: width * height)
        var vertical = [Float](repeating: 0, count: width * height)
        let radius = max(1, min(400, detail))
        let edgeProtection = max(0, min(150, protection))
        let tolerance = edgeProtection <= 100 ? 8 + (100 - edgeProtection) * 0.75 : 8 / (1 + (edgeProtection - 100) / 10)
        func difference(_ a: Int, _ b: Int) -> Float {
            let r = Float(source[a]) - Float(source[b]), g = Float(source[a + 1]) - Float(source[b + 1]), bl = Float(source[a + 2]) - Float(source[b + 2])
            let mean = (r + g + bl) / 3
            return sqrt(mean * mean + ((r - mean) * (r - mean) + (g - mean) * (g - mean) + (bl - mean) * (bl - mean)) / 3)
        }
        for row in 0..<height {
            for column in 0..<width {
                let index = row * width + column
                if column > 0 { horizontal[index] = difference(index * 4, (index - 1) * 4) }
                if row > 0 { vertical[index] = difference(index * 4, (index - width) * 4) }
            }
        }
        var alternate = [Float](repeating: 0, count: pixels.count)
        for pass in 0..<passes {
            let sigma = radius * sqrt(3) * pow(2, Double(passes - 1 - pass)) / sqrt(pow(4, Double(passes)) - 1)
            let spatial = -sqrt(2) / sigma
            func coefficient(_ edge: Float) -> Float { Float(exp(spatial - sqrt(2) * Double(edge) / tolerance)) }
            func mix(_ buffer: inout [Float], _ index: Int, _ neighbor: Int, _ weight: Float) {
                for c in 0..<3 { buffer[index * 4 + c] += weight * (buffer[neighbor * 4 + c] - buffer[index * 4 + c]) }
            }
            func sweepHorizontal(_ buffer: inout [Float]) {
                for row in 0..<height {
                    if width > 1 {
                        for column in 1..<width { let i = row * width + column; mix(&buffer, i, i - 1, coefficient(horizontal[i])) }
                        for column in stride(from: width - 2, through: 0, by: -1) { let i = row * width + column; mix(&buffer, i, i + 1, coefficient(horizontal[i + 1])) }
                    }
                }
            }
            func sweepVertical(_ buffer: inout [Float]) {
                for column in 0..<width {
                    if height > 1 {
                        for row in 1..<height { let i = row * width + column; mix(&buffer, i, i - width, coefficient(vertical[i])) }
                        for row in stride(from: height - 2, through: 0, by: -1) { let i = row * width + column; mix(&buffer, i, i + width, coefficient(vertical[i + width])) }
                    }
                }
            }
            alternate = pixels
            sweepHorizontal(&pixels); sweepVertical(&pixels)
            sweepVertical(&alternate); sweepHorizontal(&alternate)
            for i in 0..<pixels.count { pixels[i] = (pixels[i] + alternate[i]) / 2 }
        }
        var out = source
        for i in stride(from: 0, to: out.count, by: 4) {
            for c in 0..<3 { out[i + c] = UInt8(max(0, min(255, pixels[i + c].rounded()))) }
        }
        return out
    }

    enum SimplifyMode: String, CaseIterable, Identifiable {
        case shapes = "Keep shapes", masses = "Soft masses"
        var id: String { rawValue }
    }

    /// - amount: detail reduction, 0 (untouched) ... 100 (only the biggest masses), gentle at the low end.
    /// - colors: color families to pull toward, 0 = off.
    /// - colorPull: how far each pixel moves toward its family color (0...1).
    /// - strength: final mix with the original (0 = original, 1 = full effect).
    static func simplify(_ image: PixelImage, mode: SimplifyMode, amount: Double, colors: Int,
                         colorPull: Double = 0.7, strength: Double = 1) -> PixelImage {
        let w = image.width, h = image.height
        let t = max(0, min(100, amount)) / 100
        var result: [UInt8]
        switch mode {
        case .shapes:
            // 1 → about 1 px, 25 → about 12 px, 50 → about 40 px, 100 → about 160 px of smoothing.
            let smoothed = t > 0 ? smoothWithinShapes(image.rgba, w, h, detail: max(1, 160 * pow(t, 1.8)), protection: 70) : image.rgba
            result = smoothed
            if colors > 0 && colorPull > 0 {
                let grouped = limitedPalette(smoothed, count: colors)
                result = blend(smoothed, grouped, colorPull)
            }
        case .masses:
            let radius = Int((Double(max(w, h)) / 22 * pow(t, 1.8)).rounded())
            let broad = radius > 0 ? softMasses(image.rgba, w, h, radius: radius) : image.rgba
            result = broad
            if colors > 0 && colorPull > 0 {
                let grouped = softMasses(limitedPalette(broad, count: colors), w, h, radius: max(1, radius / 2))
                result = blend(broad, grouped, colorPull)
            }
        }
        if strength < 1 { result = blend(image.rgba, result, max(0, strength)) }
        return PixelImage(width: w, height: h, rgba: result)
    }

    /// a + t * (b - a) per RGB channel; alpha from a.
    private static func blend(_ a: [UInt8], _ b: [UInt8], _ t: Double) -> [UInt8] {
        guard t < 1 else { var out = b; for i in stride(from: 3, to: out.count, by: 4) { out[i] = a[i] }; return out }
        var out = a
        for i in stride(from: 0, to: out.count, by: 4) {
            for c in 0..<3 { out[i + c] = UInt8(max(0, min(255, (Double(a[i + c]) + t * (Double(b[i + c]) - Double(a[i + c]))).rounded()))) }
        }
        return out
    }

    // MARK: Breakdown

    struct ColorGroup: Identifiable {
        var id: Int
        var rgb: [UInt8]
        var coverage: Double
        var value: Double
        var chroma: Double
        var hex: String { ColorScience.hex(rgb) }
        var gray: UInt8 { ColorScience.valueGray(rgb) }
    }

    struct Breakdown {
        var image: PixelImage
        var groups: [ColorGroup]
        var map: [UInt8]
    }

    static func breakdown(_ image: PixelImage, count: Int) -> Breakdown {
        let softened = smoothWithinShapes(image.rgba, image.width, image.height, detail: 30, protection: 70, passes: 2)
        let quantized = limitedPalette(softened, count: max(1, min(16, count)))
        var index: [Int: Int] = [:]
        var groups: [ColorGroup] = []
        var map = [UInt8](repeating: 0, count: image.count)
        var counts: [Int] = []
        for p in 0..<image.count {
            let r = quantized[p * 4], g = quantized[p * 4 + 1], b = quantized[p * 4 + 2]
            let key = (Int(r) << 16) | (Int(g) << 8) | Int(b)
            if index[key] == nil {
                index[key] = groups.count
                let rgb = [r, g, b]
                groups.append(ColorGroup(id: groups.count, rgb: rgb, coverage: 0, value: ColorScience.munsellValue(rgb), chroma: ColorScience.labChroma(rgb)))
                counts.append(0)
            }
            let gi = index[key]!
            counts[gi] += 1
            map[p] = UInt8(gi)
        }
        for i in 0..<groups.count { groups[i].coverage = Double(counts[i]) / Double(image.count) * 100 }
        return Breakdown(image: PixelImage(width: image.width, height: image.height, rgba: quantized), groups: groups, map: map)
    }

    /// Paints each color group with the given color (used to show the paint mixes).
    static func recolor(_ image: PixelImage, map: [UInt8], colors: [Int: [UInt8]]) -> PixelImage {
        var out = image.rgba
        for p in 0..<min(image.count, map.count) {
            guard let c = colors[Int(map[p])] else { continue }
            out[p * 4] = c[0]; out[p * 4 + 1] = c[1]; out[p * 4 + 2] = c[2]
        }
        return PixelImage(width: image.width, height: image.height, rgba: out)
    }

    /// Dims every group except the selected one (palette-study isolateGroup).
    static func isolate(_ image: PixelImage, map: [UInt8], group: Int) -> PixelImage {
        var out = image.rgba
        for i in 0..<map.count where Int(map[i]) != group {
            for c in 0..<3 { out[i * 4 + c] = UInt8(24 + Double(out[i * 4 + c]) * 0.1) }
        }
        return PixelImage(width: image.width, height: image.height, rgba: out)
    }

    // MARK: Value steps

    struct ValueBand: Identifiable { var id: Int; var value: Double; var gray: UInt8; var coverage: Double }

    /// Groups the image into N value steps with equal Munsell intervals across the image's own range.
    static func valueSteps(_ image: PixelImage, steps: Int, blur: Int) -> (PixelImage, [ValueBand]) {
        let w = image.width, h = image.height
        var lum = [Float](repeating: 0, count: image.count)
        for i in 0..<image.count {
            lum[i] = Float(0.2126 * ColorScience.linearTable[Int(image.rgba[i * 4])] + 0.7152 * ColorScience.linearTable[Int(image.rgba[i * 4 + 1])] + 0.0722 * ColorScience.linearTable[Int(image.rgba[i * 4 + 2])])
        }
        lum = NotanEngine.boxBlur(lum, w, h, blur)
        var valueTable = [Double](repeating: 0, count: 1001)
        for i in 0...1000 { valueTable[i] = ColorScience.munsellValue(luminance: Double(i) / 10) }
        let values = lum.map { valueTable[Int(max(0, min(1000, ($0 * 1000).rounded())))] }
        let sorted = values.sorted()
        let lo = sorted[Int(Double(sorted.count - 1) * 0.02)], hi = sorted[Int(Double(sorted.count - 1) * 0.98)]
        let span = max(0.5, hi - lo)
        var sums = [Double](repeating: 0, count: steps), counts = [Int](repeating: 0, count: steps)
        var bandOf = [Int](repeating: 0, count: values.count)
        for i in 0..<values.count {
            let band = min(steps - 1, max(0, Int((values[i] - lo) / span * Double(steps))))
            bandOf[i] = band; sums[band] += values[i]; counts[band] += 1
        }
        var bands: [ValueBand] = []
        var grays = [UInt8](repeating: 0, count: steps)
        for b in 0..<steps {
            let v = counts[b] > 0 ? sums[b] / Double(counts[b]) : lo + span * (Double(b) + 0.5) / Double(steps)
            let y = min(1, 0.01 * (1.1914 * v - 0.22533 * v * v + 0.23352 * pow(v, 3) - 0.020484 * pow(v, 4) + 0.00081939 * pow(v, 5)))
            let g = y <= 0.0031308 ? 12.92 * y : 1.055 * pow(y, 1 / 2.4) - 0.055
            grays[b] = UInt8(max(0, min(255, (255 * g).rounded())))
            bands.append(ValueBand(id: b, value: v, gray: grays[b], coverage: Double(counts[b]) / Double(values.count) * 100))
        }
        let out = bandOf.map { grays[$0] }
        return (PixelImage(width: w, height: h, gray: out), bands)
    }
}
