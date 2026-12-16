import Foundation
import AppKit
import Observation
import UniformTypeIdentifiers

/// One thing on an artist's art board: a reference image or a post-it note.
/// Positions and sizes are in board ("world") points; the camera maps them to the screen.
struct BoardItem: Codable, Identifiable, Hashable {
    enum Kind: String, Codable { case image, note }

    var id = UUID()
    var kind: Kind
    var x: Double
    var y: Double
    var width: Double
    var height: Double
    /// File name inside the board's Images folder (images only).
    var file: String?
    /// Note text (notes only).
    var text: String?
    /// Index into `NoteColor.all` (notes only).
    var color: Int?

    var rect: CGRect {
        get { CGRect(x: x, y: y, width: width, height: height) }
        set { x = newValue.minX; y = newValue.minY; width = newValue.width; height = newValue.height }
    }
    var aspect: Double { width / max(1, height) }
}

/// Where the board is looked at from: screen = world * scale + offset.
struct BoardCamera: Codable, Equatable {
    var offsetX: Double = 0
    var offsetY: Double = 0
    var scale: Double = 1

    static let range: ClosedRange<Double> = 0.05...8

    func toScreen(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * scale + offsetX, y: p.y * scale + offsetY) }
    func toWorld(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - offsetX) / scale, y: (p.y - offsetY) / scale) }
    func toScreen(_ r: CGRect) -> CGRect {
        CGRect(origin: toScreen(r.origin), size: CGSize(width: r.width * scale, height: r.height * scale))
    }

    /// Zooms to `newScale`, keeping the board point under `anchor` (a screen point) where it is.
    mutating func zoom(to newScale: Double, anchor: CGPoint) {
        let world = toWorld(anchor)
        scale = min(max(newScale, Self.range.lowerBound), Self.range.upperBound)
        offsetX = anchor.x - world.x * scale
        offsetY = anchor.y - world.y * scale
    }
}

enum NoteColor {
    static let all: [(name: String, color: NSColor)] = [
        ("Yellow", NSColor(red: 1.00, green: 0.91, blue: 0.48, alpha: 1)),
        ("Pink", NSColor(red: 1.00, green: 0.74, blue: 0.80, alpha: 1)),
        ("Blue", NSColor(red: 0.70, green: 0.85, blue: 1.00, alpha: 1)),
        ("Green", NSColor(red: 0.74, green: 0.93, blue: 0.70, alpha: 1)),
        ("Orange", NSColor(red: 1.00, green: 0.80, blue: 0.58, alpha: 1))
    ]
    static func color(_ index: Int?) -> NSColor { all[(index ?? 0) % all.count].color }
}

private struct BoardFile: Codable {
    var items: [BoardItem] = []
    var camera: BoardCamera?
}

/// The art board of one artist, saved in Application Support/LAVA Studio/Boards/<artist id>/.
/// Dropped images are copied in, so the board keeps working if the originals move.
@MainActor
@Observable
final class ArtistBoard {
    let artistID: UUID
    var items: [BoardItem] = [] { didSet { scheduleSave() } }
    /// nil until the view has placed the camera (fit to content, or the saved one).
    var camera: BoardCamera? { didSet { scheduleSave() } }
    var selection: Set<UUID> = []
    /// The item last clicked: "Match Size" matches the other selected items to it.
    var keyItem: UUID?
    /// Decoded images, by file name.
    private(set) var images: [String: NSImage] = [:]

    @ObservationIgnored private var undoStack: [[BoardItem]] = []
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored private var loaded = false

    nonisolated static func folder(for artistID: UUID) -> URL {
        AppPaths.support.appendingPathComponent("Boards", isDirectory: true).appendingPathComponent(artistID.uuidString, isDirectory: true)
    }
    var folder: URL { Self.folder(for: artistID) }
    var imagesFolder: URL {
        let url = folder.appendingPathComponent("Images", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    private var boardFile: URL { folder.appendingPathComponent("board.json") }

    init(artistID: UUID) {
        self.artistID = artistID
        if let data = try? Data(contentsOf: boardFile), let saved = try? JSONDecoder().decode(BoardFile.self, from: data) {
            items = saved.items
            camera = saved.camera
        }
        loaded = true
    }

    func url(of item: BoardItem) -> URL? { item.file.map { imagesFolder.appendingPathComponent($0) } }

    // MARK: Saving and undo

    private func scheduleSave() {
        guard loaded else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        saveTask?.cancel()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(BoardFile(items: items, camera: camera)) else { return }
        try? data.write(to: boardFile, options: .atomic)
    }

    /// Call before a change the user may want to take back with ⌘Z.
    func checkpoint() {
        undoStack.append(items)
        if undoStack.count > 60 { undoStack.removeFirst() }
    }

    var canUndo: Bool { !undoStack.isEmpty }

    func undo() {
        guard let previous = undoStack.popLast() else { return }
        items = previous
        selection = selection.filter { id in items.contains { $0.id == id } }
    }

    // MARK: Images

    func image(for item: BoardItem) -> NSImage? {
        guard let file = item.file else { return nil }
        if let image = images[file] { return image }
        guard !loading.contains(file) else { return nil }
        loading.insert(file)
        let url = imagesFolder.appendingPathComponent(file)
        Task {
            let image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let cg = ImageLoader.cgImage(at: url, maxEdge: 2048) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
            if let image { images[file] = image }
            loading.remove(file)
        }
        return nil
    }

    /// Copies image files onto the board, laid out in a row starting at `point` (world).
    func addImages(_ urls: [URL], at point: CGPoint) {
        let folder = imagesFolder
        Task {
            let added = await Task.detached(priority: .userInitiated) { () -> [(String, CGSize, NSImage)] in
                var result: [(String, CGSize, NSImage)] = []
                for url in urls where ImageFiles.isImage(url) {
                    let name = UUID().uuidString + "." + url.pathExtension.lowercased()
                    let destination = folder.appendingPathComponent(name)
                    guard (try? FileManager.default.copyItem(at: url, to: destination)) != nil,
                          let cg = ImageLoader.cgImage(at: destination, maxEdge: 2048) else { continue }
                    result.append((name, CGSize(width: cg.width, height: cg.height), NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))))
                }
                return result
            }.value
            place(added, at: point)
        }
    }

    /// Adds image data (dragged from a browser, or pasted) to the board.
    func addImageData(_ datas: [Data], at point: CGPoint) {
        let folder = imagesFolder
        Task {
            let added = await Task.detached(priority: .userInitiated) { () -> [(String, CGSize, NSImage)] in
                var result: [(String, CGSize, NSImage)] = []
                for data in datas {
                    guard let rep = NSBitmapImageRep(data: data), let png = rep.representation(using: .png, properties: [:]) else { continue }
                    let name = UUID().uuidString + ".png"
                    let destination = folder.appendingPathComponent(name)
                    guard (try? png.write(to: destination)) != nil, let cg = ImageLoader.cgImage(at: destination, maxEdge: 2048) else { continue }
                    result.append((name, CGSize(width: cg.width, height: cg.height), NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))))
                }
                return result
            }.value
            place(added, at: point)
        }
    }

    private func place(_ added: [(String, CGSize, NSImage)], at point: CGPoint) {
        guard !added.isEmpty else { return }
        checkpoint()
        var x = point.x
        var newIDs: Set<UUID> = []
        let longest = 360.0
        for (n, (name, size, image)) in added.enumerated() {
            images[name] = image
            let fit = longest / max(size.width, size.height)
            let w = size.width * fit, h = size.height * fit
            // The first image is centred on the drop point; the rest follow to its right.
            let left = n == 0 ? point.x - w / 2 : x
            let item = BoardItem(kind: .image, x: left, y: point.y - h / 2, width: w, height: h, file: name)
            x = left + w + 24
            items.append(item)
            newIDs.insert(item.id)
        }
        selection = newIDs
        keyItem = nil
    }

    // MARK: Editing

    func addNote(at point: CGPoint) -> UUID {
        checkpoint()
        let note = BoardItem(kind: .note, x: point.x - 100, y: point.y - 80, width: 200, height: 160, text: "", color: 0)
        items.append(note)
        selection = [note.id]
        return note.id
    }

    func index(of id: UUID) -> Int? { items.firstIndex { $0.id == id } }

    func deleteSelection() {
        guard !selection.isEmpty else { return }
        checkpoint()
        items.removeAll { selection.contains($0.id) }
        selection = []
    }

    func bringSelectionToFront() {
        checkpoint()
        let moving = items.filter { selection.contains($0.id) }
        items.removeAll { selection.contains($0.id) }
        items.append(contentsOf: moving)
    }

    func sendSelectionToBack() {
        checkpoint()
        let moving = items.filter { selection.contains($0.id) }
        items.removeAll { selection.contains($0.id) }
        items.insert(contentsOf: moving, at: 0)
    }

    enum MatchMode { case height, width, area }

    /// Resizes every selected item to match the key item (the last one clicked), or the largest one.
    /// Each item keeps its own proportions and its top-left corner.
    func matchSize(_ mode: MatchMode) {
        let selected = items.filter { selection.contains($0.id) }
        guard selected.count > 1 else { return }
        let target = selected.first { $0.id == keyItem } ?? selected.max { $0.width * $0.height < $1.width * $1.height }!
        checkpoint()
        for i in items.indices where selection.contains(items[i].id) && items[i].id != target.id {
            let a = items[i].aspect
            switch mode {
            case .height: items[i].height = target.height; items[i].width = target.height * a
            case .width: items[i].width = target.width; items[i].height = target.width / a
            case .area:
                let area = target.width * target.height
                items[i].height = (area / a).squareRoot(); items[i].width = items[i].height * a
            }
        }
    }

    /// Lays the selected items out left to right in their current order, tops aligned.
    func arrangeSelectionInRow() {
        let selected = items.filter { selection.contains($0.id) }.sorted { $0.x < $1.x }
        guard selected.count > 1, let first = selected.first else { return }
        checkpoint()
        var x = first.x
        let top = selected.map(\.y).min() ?? first.y
        for item in selected {
            guard let i = index(of: item.id) else { continue }
            items[i].x = x; items[i].y = top
            x += item.width + 24
        }
    }

    var contentBounds: CGRect? {
        guard let first = items.first else { return nil }
        return items.dropFirst().reduce(first.rect) { $0.union($1.rect) }
    }
}

/// A crop of an image used as the artist's card picture.
/// `scale` 1 fills the card; `centerX/Y` is the image point (0...1) in the middle of the card.
struct CoverCrop: Codable, Hashable {
    var scale: Double = 1
    var centerX: Double = 0.5
    var centerY: Double = 0.5

    /// The card's picture is this wide for each point of height.
    static let aspect: Double = 5.0 / 3.0

    /// The part of an image of `size` pixels that shows on the card.
    func sourceRect(imageSize size: CGSize) -> CGRect {
        let frame = CGSize(width: Self.aspect, height: 1)
        let fill = max(frame.width / size.width, frame.height / size.height) * scale
        let w = frame.width / fill, h = frame.height / fill
        var x = centerX * size.width - w / 2, y = centerY * size.height - h / 2
        x = min(max(0, x), size.width - w); y = min(max(0, y), size.height - h)
        return CGRect(x: x, y: y, width: w, height: h)
    }

    /// Renders the crop as a JPEG, 1000 × 600.
    static func render(source: URL, crop: CoverCrop, to destination: URL) -> Bool {
        guard let cg = ImageLoader.cgImage(at: source, maxEdge: 4000) else { return false }
        let rect = crop.sourceRect(imageSize: CGSize(width: cg.width, height: cg.height)).integral
        guard let cropped = cg.cropping(to: rect) else { return false }
        let out = CGSize(width: 1000, height: 600)
        guard let ctx = CGContext(data: nil, width: Int(out.width), height: Int(out.height), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return false }
        ctx.interpolationQuality = .high
        ctx.draw(cropped, in: CGRect(origin: .zero, size: out))
        guard let image = ctx.makeImage(),
              let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.9]) else { return false }
        return (try? data.write(to: destination, options: .atomic)) != nil
    }
}
