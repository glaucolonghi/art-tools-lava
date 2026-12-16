import Foundation
import AppKit
import Observation

struct Artist: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var tags: [String] = []
    var note: String = ""
    /// Optional folder with this artist's work; it is shown as their gallery.
    var folderPath: String?
    var favorite = false
    var added = Date()
    /// Custom card picture: a JPEG in the artist's board folder, and what it was cropped from.
    var coverFile: String?
    var coverSource: String?
    var coverCrop: CoverCrop?

    var coverURL: URL? { coverFile.map { ArtistBoard.folder(for: id).appendingPathComponent($0) } }

    var folderURL: URL? { folderPath.map { URL(fileURLWithPath: $0) } }
    var initials: String {
        name.split(separator: " ").prefix(2).compactMap { $0.first.map(String.init) }.joined().uppercased()
    }
}

/// "Artists I admire": a small catalog saved next to the library.
@MainActor
@Observable
final class ArtistStore {
    private(set) var artists: [Artist] = []

    static let suggestedTags = ["Portrait", "Figure", "Landscape", "Cityscape", "Color", "Values", "Edges", "Drawing",
                                "Brushwork", "Light", "Composition", "Plein air", "Academic", "Contemporary"]

    private var file: URL { AppPaths.support.appendingPathComponent("artists.json") }

    init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Artist].self, from: data) {
            artists = saved
        }
    }

    var allTags: [String] {
        var seen: [String: Int] = [:]
        for artist in artists { for tag in artist.tags { seen[tag, default: 0] += 1 } }
        return seen.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }

    func save(_ artist: Artist) {
        var cleaned = artist
        cleaned.name = artist.name.trimmingCharacters(in: .whitespacesAndNewlines)
        var unique: [String] = []
        for tag in artist.tags.map({ $0.trimmingCharacters(in: .whitespaces) }) where !tag.isEmpty && !unique.contains(tag) { unique.append(tag) }
        cleaned.tags = unique
        guard !cleaned.name.isEmpty else { return }
        if let index = artists.firstIndex(where: { $0.id == cleaned.id }) { artists[index] = cleaned } else { artists.append(cleaned) }
        persist()
    }

    func delete(_ artist: Artist) {
        artists.removeAll { $0.id == artist.id }
        persist()
        // The art board (copied images, notes, card picture) goes with the artist.
        try? FileManager.default.removeItem(at: ArtistBoard.folder(for: artist.id))
    }

    /// Crops `source` for the artist's card and saves it as their card picture.
    func setCover(_ artistID: UUID, source: URL, crop: CoverCrop) {
        guard let index = artists.firstIndex(where: { $0.id == artistID }) else { return }
        let folder = ArtistBoard.folder(for: artistID)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // A new name each time, so cached images of the old crop are never shown.
        let name = "cover-\(UUID().uuidString.prefix(8)).jpg"
        guard CoverCrop.render(source: source, crop: crop, to: folder.appendingPathComponent(name)) else { return }
        if let old = artists[index].coverURL { try? FileManager.default.removeItem(at: old) }
        artists[index].coverFile = name
        artists[index].coverSource = source.path
        artists[index].coverCrop = crop
        persist()
    }

    func clearCover(_ artistID: UUID) {
        guard let index = artists.firstIndex(where: { $0.id == artistID }) else { return }
        if let old = artists[index].coverURL { try? FileManager.default.removeItem(at: old) }
        artists[index].coverFile = nil
        artists[index].coverSource = nil
        artists[index].coverCrop = nil
        persist()
    }

    func toggleFavorite(_ artist: Artist) {
        guard let index = artists.firstIndex(where: { $0.id == artist.id }) else { return }
        artists[index].favorite.toggle()
        persist()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(artists) else { return }
        try? data.write(to: file, options: .atomic)
    }

    /// Images in the artist's folder (not recursive into packages), newest first.
    nonisolated static func works(in folder: URL) -> [URL] {
        let keys: [URLResourceKey] = [.contentModificationDateKey]
        guard let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var found: [(URL, Date)] = []
        for case let url as URL in e where ImageFiles.isImage(url) {
            found.append((url, (try? url.resourceValues(forKeys: Set(keys)).contentModificationDate) ?? .distantPast))
        }
        return found.sorted { $0.1 > $1.1 }.map(\.0)
    }
}
