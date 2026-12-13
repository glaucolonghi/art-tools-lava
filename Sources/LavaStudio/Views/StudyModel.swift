import SwiftUI
import AppKit
import Observation

enum BreakdownKind: String, CaseIterable, Identifiable {
    case notan, values, simplify
    var id: String { rawValue }
    var title: String {
        switch self {
        case .notan: return "Notan"
        case .values: return "Values"
        case .simplify: return "Simplify"
        }
    }
    var subtitle: String {
        switch self {
        case .notan: return "2 values, 7 designs"
        case .values: return "2 to 6 value steps"
        case .simplify: return "Big masses only"
        }
    }
    var symbol: String {
        switch self {
        case .notan: return "circle.lefthalf.filled"
        case .values: return "square.stack.3d.down.right"
        case .simplify: return "drop"
        }
    }
    var help: String {
        switch self {
        case .notan: return "Big light and dark shapes. Pick a design, then move the split until the shadow reads as one shape. Click the study to choose the focal shape."
        case .values: return "Groups the reference into a few value steps, the way you would mass them in paint."
        case .simplify: return "Melts texture and detail so only the large color masses are left."
        }
    }
}

enum CompareMode: String, CaseIterable, Identifiable {
    case original = "Original", side = "Side by Side", study = "Study"
    var id: String { rawValue }
}

@MainActor
@Observable
final class StudyModel {
    let item: RefItem
    var kind: BreakdownKind = .notan { didSet { process() } }
    var compare: CompareMode = .side
    /// View-only aids, shown on both panels and remembered between images. Never baked into exports.
    var grayscale = UserDefaults.standard.bool(forKey: "study.grayscale") { didSet { UserDefaults.standard.set(grayscale, forKey: "study.grayscale") } }
    var flipped = UserDefaults.standard.bool(forKey: "study.flipped") { didSet { UserDefaults.standard.set(flipped, forKey: "study.flipped") } }
    var plumb = UserDefaults.standard.bool(forKey: "study.plumb") { didSet { UserDefaults.standard.set(plumb, forKey: "study.plumb") } }
    /// Plumb line position in image coordinates (0...1), shared by both panels.
    var plumbX = 0.5

    var notan = NotanSettings() { didSet { process(); if notan.simplify != oldValue.simplify || notan.group != oldValue.group { makeNotanThumbnails() } } }
    var valueSteps = 3 { didSet { process() } }
    var valueBlur = 3.0 { didSet { process() } }
    var simplifyMode: ColorEngine.SimplifyMode = .shapes { didSet { process() } }
    var simplifyAmount = 15.0 { didSet { process() } }
    var simplifyColors = 0 { didSet { process() } }
    /// How far colors snap to their family, 0...100.
    var simplifyPull = 50.0 { didSet { process() } }
    /// Overall mix with the original, 0...100.
    var simplifyStrength = 100.0 { didSet { process() } }

    private(set) var original: NSImage?
    private(set) var source: PixelImage?
    private(set) var result: PixelImage?
    private(set) var darkCoverage = 0.0
    private(set) var bands: [ColorEngine.ValueBand] = []
    /// "Paint": whatever the breakdown shows, repainted in colors mixed from your own paints.
    var paintView = UserDefaults.standard.bool(forKey: "study.paint") {
        didSet { UserDefaults.standard.set(paintView, forKey: "study.paint"); makePaintImage() }
    }
    private(set) var paintImage: PixelImage?
    private(set) var paintBusy = false
    @ObservationIgnored private var paintJob: Task<Void, Never>?
    @ObservationIgnored private var paintRecipeCache: [String: PaintRecipe] = [:]
    /// The color under the last click, with its Munsell reading and a mix from your paints.
    var picked: PickedColor?
    private(set) var pickHistory: [PickedColor] = []
    @ObservationIgnored private var pickJob: Task<Void, Never>?
    private(set) var notanThumbs: [NotanDesign: NSImage] = [:]
    private(set) var busy = false
    var loadError: String?

    @ObservationIgnored private var job: Task<Void, Never>?
    @ObservationIgnored private var thumbJob: Task<Void, Never>?
    @ObservationIgnored private var segmentationCache: (key: String, value: NotanEngine.Segmentation)?
    @ObservationIgnored var ownedPaints: () -> [String] = { PaintMixer.defaultOwned }

    init(item: RefItem) { self.item = item }

    struct PickedColor: Identifiable {
        let id = UUID()
        var point: CGPoint
        var rgb: [UInt8]
        var from: String
        var fromOriginal = true
        var hue = ""
        var chroma = 0.0
        var notation = ""
        var munsellDeltaE = 0.0
        var recipe: PaintRecipe?
        var mixing = true
        var value: Double { ColorScience.munsellValue(rgb) }
        var hex: String { ColorScience.hex(rgb) }
    }

    func load() async {
        let url = item.url
        let loaded = await Task.detached(priority: .userInitiated) { () -> (NSImage?, PixelImage?) in
            guard let big = ImageLoader.cgImage(at: url, maxEdge: 2400) else { return (nil, nil) }
            return (NSImage(cgImage: big, size: NSSize(width: big.width, height: big.height)), PixelImage(cgImage: big, maxEdge: 900))
        }.value
        original = loaded.0
        source = loaded.1
        picked = nil
        if source == nil { loadError = "This image could not be opened." }
        // Default notan split at the image's median gray, like a first squint.
        if let source {
            let sorted = source.gray.sorted()
            notan.threshold = Double(sorted[sorted.count / 2]).rounded()
        }
        makeNotanThumbnails()
        process()
    }

    var displayed: PixelImage? {
        guard let result else { return nil }
        if paintView, let paintImage { return paintImage }
        return result
    }

    /// Groups the current result into 16 colors and repaints each with its closest mix from your paints.
    func makePaintImage() {
        paintJob?.cancel()
        paintImage = nil
        guard paintView, let base = result else { paintBusy = false; return }
        paintBusy = true
        let owned = ownedPaints()
        let ownedKey = owned.sorted().joined(separator: ",")
        paintJob = Task { [weak self] in
            let b = await Task.detached(priority: .userInitiated) { ColorEngine.breakdown(base, count: 16) }.value
            guard !Task.isCancelled, let self else { return }
            var colors: [Int: [UInt8]] = [:]
            for g in b.groups {
                let key = g.hex + "|" + ownedKey
                var recipe = self.paintRecipeCache[key]
                if recipe == nil {
                    let rgb = g.rgb
                    recipe = await Task.detached(priority: .userInitiated) { PaintMixer.shared.recipe(for: rgb, owned: owned) }.value
                    guard !Task.isCancelled else { return }
                    if let recipe { self.paintRecipeCache[key] = recipe }
                }
                colors[g.id] = recipe.map { ColorScience.rgb(hex: $0.hex) } ?? g.rgb
            }
            let painted = await Task.detached(priority: .userInitiated) { ColorEngine.recolor(b.image, map: b.map, colors: colors) }.value
            guard !Task.isCancelled else { return }
            self.paintImage = painted
            self.paintBusy = false
        }
    }

    /// Reads the color at `point` (0...1) from the original, or from what the breakdown panel shows.
    func pick(at point: CGPoint, fromOriginal: Bool) {
        guard let image = fromOriginal ? source : displayed else { return }
        let rgb = image.sample(at: point, radius: fromOriginal ? 2 : 1)
        var color = PickedColor(point: point, rgb: rgb, from: fromOriginal ? "Original" : kind.title, fromOriginal: fromOriginal)
        if let (row, deltaE) = MunsellReference.shared?.nearestRow(rgb) {
            color.hue = row.hue
            color.chroma = row.chroma
            color.notation = row.hue == "N" ? String(format: "N %.1f/", color.value) : String(format: "%@ %.1f/%@", row.hue, color.value, row.chroma == row.chroma.rounded() ? String(Int(row.chroma)) : String(format: "%.1f", row.chroma))
            color.munsellDeltaE = deltaE
        }
        picked = color
        let owned = ownedPaints()
        pickJob?.cancel()
        pickJob = Task { [weak self] in
            let recipe = await Task.detached(priority: .userInitiated) { PaintMixer.shared.recipe(for: rgb, owned: owned) }.value
            guard !Task.isCancelled, let self, self.picked?.point == point else { return }
            self.picked?.recipe = recipe
            self.picked?.mixing = false
            if let done = self.picked {
                self.pickHistory.removeAll { $0.hex == done.hex }
                self.pickHistory.insert(done, at: 0)
                if self.pickHistory.count > 10 { self.pickHistory.removeLast() }
            }
        }
    }

    /// After your paints change: new paint view, and a new mix for the picked color.
    func paintsChanged() {
        makePaintImage()
        if let picked { pick(at: picked.point, fromOriginal: picked.fromOriginal) }
    }

    func clearPick() { pickJob?.cancel(); picked = nil }

    func process() {
        guard let source else { return }
        job?.cancel()
        busy = true
        let kind = self.kind, notan = self.notan, steps = valueSteps, vblur = Int(valueBlur)
        let sMode = simplifyMode, sAmount = simplifyAmount, sColors = simplifyColors, sPull = simplifyPull / 100, sStrength = simplifyStrength / 100
        let segKey = "\(notan.simplify)-\(notan.group)"
        let cachedSeg = segmentationCache?.key == segKey ? segmentationCache?.value : nil
        job = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(90))
            guard !Task.isCancelled else { return }
            let output = await Task.detached(priority: .userInitiated) { () -> Output in
                var out = Output()
                switch kind {
                case .notan:
                    if notan.design == .faithful {
                        let r = NotanEngine.render(source, notan)
                        out.image = r.image; out.dark = r.dark
                    } else {
                        let seg = cachedSeg ?? NotanEngine.segmentColors(source, simplify: notan.simplify, group: notan.group)
                        out.segmentation = seg
                        let r = NotanEngine.renderColorDesign(source, notan, segmentation: seg)
                        out.image = r.image; out.dark = r.dark
                    }
                case .values:
                    let (img, bands) = ColorEngine.valueSteps(source, steps: steps, blur: vblur)
                    out.image = img; out.bands = bands
                case .simplify:
                    out.image = ColorEngine.simplify(source, mode: sMode, amount: sAmount, colors: sColors, colorPull: sPull, strength: sStrength)
                }
                return out
            }.value
            guard !Task.isCancelled, let self else { return }
            self.result = output.image
            self.darkCoverage = output.dark
            self.bands = output.bands
            if let seg = output.segmentation { self.segmentationCache = (segKey, seg) }
            self.busy = false
            self.makePaintImage()
        }
    }

    struct Output: Sendable {
        var image: PixelImage?
        var dark = 0.0
        var bands: [ColorEngine.ValueBand] = []
        var segmentation: NotanEngine.Segmentation?
    }

    func makeNotanThumbnails() {
        guard let source else { return }
        thumbJob?.cancel()
        let base = notan
        thumbJob = Task { [weak self] in
            let thumbs = await Task.detached(priority: .utility) { () -> [NotanDesign: NSImage] in
                guard let cg = source.cgImage, let small = PixelImage(cgImage: cg, maxEdge: 260) else { return [:] }
                let seg = NotanEngine.segmentColors(small, simplify: base.simplify, group: base.group)
                var out: [NotanDesign: NSImage] = [:]
                for design in NotanDesign.allCases {
                    var s = base
                    s.design = design
                    s.invert = false
                    if design != .faithful { s.threshold = 118 }
                    let r = design == .faithful ? NotanEngine.render(small, s) : NotanEngine.renderColorDesign(small, s, segmentation: seg)
                    out[design] = r.image.nsImage
                }
                return out
            }.value
            guard !Task.isCancelled, let self else { return }
            self.notanThumbs = thumbs
        }
    }

    /// Choosing a redesign resets the split to a balanced dark coverage.
    func choose(_ design: NotanDesign) {
        guard design != notan.design else { return }
        var next = notan
        if (design == .faithful) != (notan.design == .faithful) {
            if design == .faithful, let source {
                let sorted = source.gray.sorted()
                next.threshold = Double(sorted[sorted.count / 2]).rounded()
            } else {
                next.threshold = 118
            }
        }
        next.design = design
        notan = next
    }
}
