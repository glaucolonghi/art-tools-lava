import Foundation

/// Swift port of NotanStudio's engine.js and color-design.js.
enum NotanDesign: String, CaseIterable, Identifiable {
    case faithful, spotlight, silhouette, left, right, frame, diagonal
    var id: String { rawValue }
    var title: String {
        switch self {
        case .faithful: return "Original light"
        case .spotlight: return "Light focal"
        case .silhouette: return "Dark focal"
        case .left: return "Dark left"
        case .right: return "Dark right"
        case .frame: return "Grounded"
        case .diagonal: return "Diagonal"
        }
    }
}

struct NotanSettings: Equatable {
    var design: NotanDesign = .faithful
    var threshold: Double = 118      // 0...255; in redesigns it is the target dark coverage
    var simplify: Double = 4         // 0...20
    var group: Double = 4            // 0...20
    var invert = false
    var freedom: Double = 75         // 0...100
    var focus = CGPoint(x: 0.5, y: 0.45)
}

struct NotanResult {
    var image: PixelImage
    var dark: Double
}

enum NotanEngine {
    static func boxBlur(_ data: [Float], _ width: Int, _ height: Int, _ radius: Int) -> [Float] {
        if radius <= 0 { return data }
        var horizontal = [Float](repeating: 0, count: data.count)
        var output = [Float](repeating: 0, count: data.count)
        for row in 0..<height {
            var sum: Float = 0
            for column in 0..<width {
                if column == 0 {
                    for sample in 0...min(radius, width - 1) { sum += data[row * width + sample] }
                } else {
                    if column + radius < width { sum += data[row * width + column + radius] }
                    if column - radius - 1 >= 0 { sum -= data[row * width + column - radius - 1] }
                }
                horizontal[row * width + column] = sum / Float(min(width - 1, column + radius) - max(0, column - radius) + 1)
            }
        }
        for column in 0..<width {
            var sum: Float = 0
            for row in 0..<height {
                if row == 0 {
                    for sample in 0...min(radius, height - 1) { sum += horizontal[sample * width + column] }
                } else {
                    if row + radius < height { sum += horizontal[(row + radius) * width + column] }
                    if row - radius - 1 >= 0 { sum -= horizontal[(row - radius - 1) * width + column] }
                }
                output[row * width + column] = sum / Float(min(height - 1, row + radius) - max(0, row - radius) + 1)
            }
        }
        return output
    }

    static func render(_ source: PixelImage, _ settings: NotanSettings) -> NotanResult {
        if settings.design != .faithful { return renderColorDesign(source, settings) }
        let width = source.width, height = source.height
        let scale = Double(max(width, height)) / 1200
        let smooth = boxBlur(source.gray, width, height, Int((settings.simplify * scale).rounded()))
        var mask = smooth.map { $0 < Float(settings.threshold) ? Float(1) : Float(0) }
        let radius = Int((settings.group * scale).rounded())
        if radius > 0 {
            let expanded = boxBlur(mask, width, height, radius).map { $0 > 0 ? Float(1) : Float(0) }
            mask = boxBlur(expanded, width, height, radius).map { $0 > 0.999999 ? Float(1) : Float(0) }
        }
        var gray = [UInt8](repeating: 255, count: mask.count)
        var dark = 0
        for i in 0..<mask.count {
            let black = settings.invert ? mask[i] == 0 : mask[i] == 1
            if black { gray[i] = 0; dark += 1 }
        }
        return NotanResult(image: PixelImage(width: width, height: height, gray: gray), dark: Double(dark) / Double(max(1, mask.count)))
    }

    // MARK: Color-family redesign (color-design.js)

    struct Group { var area = 0.0; var horizontal = 0.0; var vertical = 0.0; var light = 0.0 }
    struct Segmentation { var labels: [UInt8]; var groups: [Group]; var columns: Int; var rows: Int }

    private static func feature(_ r: UInt8, _ g: UInt8, _ b: UInt8) -> [Double] {
        func lin(_ v: UInt8) -> Double { let x = Double(v) / 255; return x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        let rl = lin(r), gl = lin(g), bl = lin(b)
        func curve(_ v: Double) -> Double { v > 0.008856 ? cbrt(v) : 7.787 * v + 16.0 / 116 }
        let light = curve(0.2126 * rl + 0.7152 * gl + 0.0722 * bl)
        return [(116 * light - 16) * 0.55,
                500 * (curve((0.4124 * rl + 0.3576 * gl + 0.1805 * bl) / 0.95047) - light),
                200 * (light - curve((0.0193 * rl + 0.1192 * gl + 0.9505 * bl) / 1.08883))]
    }

    private static func dist(_ a: [Double], _ b: [Double]) -> Double {
        (a[0] - b[0]) * (a[0] - b[0]) + (a[1] - b[1]) * (a[1] - b[1]) + (a[2] - b[2]) * (a[2] - b[2])
    }

    static func segmentColors(_ source: PixelImage, simplify: Double, group: Double) -> Segmentation {
        let width = source.width, height = source.height, rgba = source.rgba
        let scale = min(1, 480 / Double(max(width, height)))
        let columns = max(1, Int((Double(width) * scale).rounded())), rows = max(1, Int((Double(height) * scale).rounded()))
        let count = columns * rows
        var features = [[Double]](repeating: [0, 0, 0], count: count)
        var samples: [[Double]] = []
        let sampleStride = max(1, count / 8000)
        for row in 0..<rows {
            for column in 0..<columns {
                let index = row * columns + column
                let sy = min(height - 1, Int((Double(row) + 0.5) * Double(height) / Double(rows)))
                let sx = min(width - 1, Int((Double(column) + 0.5) * Double(width) / Double(columns)))
                let s = (sy * width + sx) * 4
                features[index] = feature(rgba[s], rgba[s + 1], rgba[s + 2])
                if index % sampleStride == 0 { samples.append(features[index]) }
            }
        }
        let groupCount = max(3, 8 - Int(group / 2))
        var centers: [[Double]] = [samples[0]]
        while centers.count < groupCount {
            var largest = -1.0, candidate = samples[0]
            for sample in samples {
                let nearest = centers.map { dist(sample, $0) }.min() ?? 0
                if nearest > largest { largest = nearest; candidate = sample }
            }
            if largest < 4 { break }
            centers.append(candidate)
        }
        func nearest(_ sample: [Double]) -> Int {
            var winner = 0, best = Double.infinity
            for g in 0..<centers.count { let d = dist(sample, centers[g]); if d < best { best = d; winner = g } }
            return winner
        }
        for _ in 0..<8 {
            var sums = [[Double]](repeating: [0, 0, 0, 0], count: centers.count)
            for sample in samples { let n = nearest(sample); for c in 0..<3 { sums[n][c] += sample[c] }; sums[n][3] += 1 }
            for g in 0..<centers.count where sums[g][3] > 0 { centers[g] = (0..<3).map { sums[g][$0] / sums[g][3] } }
        }
        var labels = features.map { UInt8(nearest($0)) }
        let filterPasses = 1 + Int(simplify / 3)
        if rows > 2 && columns > 2 {
            for _ in 0..<filterPasses {
                var filtered = labels
                for row in 1..<(rows - 1) {
                    for column in 1..<(columns - 1) {
                        var votes = [Int](repeating: 0, count: centers.count)
                        let index = row * columns + column
                        for dy in -1...1 { for dx in -1...1 { votes[Int(labels[index + dy * columns + dx])] += 1 } }
                        var winner = Int(labels[index])
                        for g in 0..<votes.count where votes[g] > votes[winner] { winner = g }
                        if votes[winner] >= 5 { filtered[index] = UInt8(winner) }
                    }
                }
                labels = filtered
            }
        }
        // Absorb small fragments into their largest neighbour.
        var visited = [Bool](repeating: false, count: count)
        var queue = [Int](repeating: 0, count: count)
        var cleaned = labels
        let minimum = Double(count) * (0.00015 + simplify * 0.00012)
        for start in 0..<count where !visited[start] {
            var head = 0, tail = 1
            queue[0] = start; visited[start] = true
            var boundary = [Int](repeating: 0, count: centers.count)
            let g = labels[start]
            while head < tail {
                let index = queue[head]; head += 1
                let column = index % columns, row = index / columns
                for next in [column > 0 ? index - 1 : -1, column < columns - 1 ? index + 1 : -1, row > 0 ? index - columns : -1, row < rows - 1 ? index + columns : -1] {
                    if next < 0 { continue }
                    if labels[next] != g { boundary[Int(labels[next])] += 1 }
                    else if !visited[next] { visited[next] = true; queue[tail] = next; tail += 1 }
                }
            }
            if Double(tail) < minimum {
                var winner = Int(g)
                for c in 0..<boundary.count where boundary[c] > boundary[winner] { winner = c }
                for i in 0..<tail { cleaned[queue[i]] = UInt8(winner) }
            }
        }
        labels = cleaned
        var groups = centers.map { Group(light: $0[0] / 0.55) }
        for index in 0..<count {
            let l = Int(labels[index])
            groups[l].area += 1
            groups[l].horizontal += (Double(index % columns) + 0.5) / Double(columns)
            groups[l].vertical += (Double(index / columns) + 0.5) / Double(rows)
        }
        for i in 0..<groups.count {
            let a = max(1, groups[i].area)
            groups[i].horizontal /= a; groups[i].vertical /= a
        }
        return Segmentation(labels: labels, groups: groups, columns: columns, rows: rows)
    }

    static func renderColorDesign(_ source: PixelImage, _ settings: NotanSettings, segmentation: Segmentation? = nil) -> NotanResult {
        let seg = segmentation ?? segmentColors(source, simplify: settings.simplify, group: settings.group)
        let labels = seg.labels, groups = seg.groups, columns = seg.columns, rows = seg.rows
        let focus = settings.focus, strength = settings.freedom / 100
        let fy = min(rows - 1, max(0, Int(focus.y * Double(rows)))), fx = min(columns - 1, max(0, Int(focus.x * Double(columns))))
        let focalGroup = Int(labels[fy * columns + fx])
        let preferences: [Double] = groups.enumerated().map { index, group in
            var intent = 0.0
            switch settings.design {
            case .spotlight: intent = index == focalGroup ? -1 : 1
            case .silhouette: intent = index == focalGroup ? 1 : -1
            case .left: intent = (0.5 - group.horizontal) * 2
            case .right: intent = (group.horizontal - 0.5) * 2
            case .frame: intent = group.vertical > 0.7 ? 1 : -0.6
            case .diagonal: intent = group.horizontal + group.vertical - 1
            case .faithful: intent = 0
            }
            return (50 - group.light) / 50 * (1 - strength) + intent * strength
        }
        let target = settings.threshold / 255, total = Double(labels.count)
        var bestMask = 0, bestCost = Double.infinity
        for mask in 0..<(1 << groups.count) {
            var coverage = 0.0, fit = 0.0
            for g in 0..<groups.count {
                let black = Double((mask >> g) & 1), weight = groups[g].area / total
                coverage += black * weight
                fit += weight * (black > 0 ? -preferences[g] : preferences[g])
            }
            var cost = fit + abs(coverage - target) * 0.65
            if target > 0 && target < 1 && (coverage == 0 || coverage == 1) { cost += 3 }
            if cost < bestCost { bestCost = cost; bestMask = mask }
        }
        let width = source.width, height = source.height
        var gray = [UInt8](repeating: 255, count: width * height)
        var dark = 0
        for row in 0..<height {
            let ly = min(rows - 1, row * rows / height)
            for column in 0..<width {
                let label = Int(labels[ly * columns + min(columns - 1, column * columns / width)])
                var black = (bestMask >> label) & 1
                if settings.invert { black = 1 - black }
                if black == 1 { gray[row * width + column] = 0; dark += 1 }
            }
        }
        return NotanResult(image: PixelImage(width: width, height: height, gray: gray), dark: Double(dark) / Double(max(1, width * height)))
    }
}
