import Foundation
import SwiftUI

enum RefCategory: String, Codable, CaseIterable, Identifiable {
    case heads, figure, places, animation, creature, skip, pending
    var id: String { rawValue }

    static let studyModes: [RefCategory] = [.heads, .figure, .places, .animation, .creature]

    /// Short label for buttons.
    var short: String { self == .places ? "Place" : self == .skip ? "Not used" : title }

    /// Number key used in Quick Sort (0 = not used).
    var key: Character? {
        switch self {
        case .heads: return "1"
        case .figure: return "2"
        case .places: return "3"
        case .animation: return "4"
        case .creature: return "5"
        case .skip: return "0"
        case .pending: return nil
        }
    }

    var title: String {
        switch self {
        case .heads: return "Heads"
        case .figure: return "Figure"
        case .places: return "Landscape & City"
        case .animation: return "Animation"
        case .creature: return "Creature"
        case .skip: return "Not used"
        case .pending: return "Sorting…"
        }
    }

    var symbol: String {
        switch self {
        case .heads: return "person.crop.circle"
        case .figure: return "figure.stand"
        case .places: return "mountain.2"
        case .animation: return "sparkles.tv"
        case .creature: return "pawprint"
        case .skip: return "eye.slash"
        case .pending: return "hourglass"
        }
    }

    var tint: Color {
        switch self {
        case .heads: return Color(red: 0.77, green: 0.28, blue: 0.10)
        case .figure: return Color(red: 0.04, green: 0.49, blue: 0.42)
        case .places: return Color(red: 0.17, green: 0.37, blue: 0.72)
        case .animation: return Color(red: 0.55, green: 0.27, blue: 0.75)
        case .creature: return Color(red: 0.55, green: 0.45, blue: 0.10)
        case .skip: return .gray
        case .pending: return .secondary
        }
    }
}

struct RefItem: Codable, Identifiable, Hashable {
    var path: String
    var folderID: UUID
    var size: Int64
    var modified: Double
    var category: RefCategory = .pending
    var tags: [String] = []
    var confidence: Double = 0
    var needsReview = false
    var manual = false
    var added: Date = Date()
    /// What auto-sorting found before the Back view and Similar images settings were applied, so the
    /// settings can be changed and applied again without sorting every image again.
    var base: BaseSort?
    /// Estimated head turn in degrees (see Tagger.headTurn).
    var headTurn: Double?
    var fullBody: Bool?
    var personSubject: Bool?
    /// Full pixel count, so the largest copy of a duplicate set is kept.
    var pixels: Int?
    /// Set when this image was hidden as a near-duplicate of another: the kept copy's path.
    var duplicateOf: String?

    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { url.lastPathComponent }
}

struct BaseSort: Codable, Hashable {
    var category: RefCategory
    var tags: [String]
    var confidence: Double
}

struct LinkedFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var path: String
    var isInbox = false
    var url: URL { URL(fileURLWithPath: path) }
    var name: String { isInbox ? "LAVA Inbox" : url.lastPathComponent }
}

struct StudyLogEntry: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var refPath: String
    var category: RefCategory
    var breakdown: String
    var imageFile: String
    var seconds: Int
    var note: String = ""
    /// Timed sessions: every reference shown, in order. Missing in older entries.
    var refs: [LoggedRef]? = nil
    /// Timed sessions: the groups picked for the session.
    var groups: [RefCategory]? = nil
    /// Timed sessions: the time setting per reference.
    var secondsPerRef: Int? = nil
    /// Photos of your work: JPEG file names inside Studies/Photos.
    var photos: [String]? = nil

    var photoNames: [String] { photos ?? [] }
    var isSession: Bool { imageFile.isEmpty }
    /// References in this entry; older entries only know their first one.
    var allRefs: [LoggedRef] { refs ?? [LoggedRef(path: refPath, category: category, seconds: seconds)] }
    var groupsTitle: String {
        let list = groups ?? Array(NSOrderedSet(array: allRefs.map(\.category)).array as! [RefCategory])
        return list.map(\.title).joined(separator: " + ")
    }
}

struct LoggedRef: Codable, Hashable, Identifiable {
    var path: String
    var category: RefCategory
    var seconds: Int
    var id: String { path }
    var url: URL { URL(fileURLWithPath: path) }
}

struct LibraryFile: Codable {
    var folders: [LinkedFolder] = []
    var items: [RefItem] = []
    var log: [StudyLogEntry] = []
    var ownedPaints: [String] = PaintMixer.defaultOwned
}

enum AppPaths {
    static var support: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("LAVA Studio", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        return base
    }
    static var libraryFile: URL { support.appendingPathComponent("library.json") }
    static var thumbnails: URL {
        let url = support.appendingPathComponent("Thumbnails", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// Copies of photos of your work, attached to sessions.
    static var photos: URL {
        let url = studies.appendingPathComponent("Photos", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    static var studies: URL {
        let url = support.appendingPathComponent("Studies", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
    /// A visible folder where dropped images are copied. Created on first launch.
    static var inbox: URL {
        let url = FileManager.default.urls(for: .picturesDirectory, in: .userDomainMask)[0].appendingPathComponent("LAVA Inbox", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }
}

enum ImageFiles {
    static let extensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "webp", "gif", "bmp"]
    static func isImage(_ url: URL) -> Bool { extensions.contains(url.pathExtension.lowercased()) }
}

/// Why a reference is in Not Used. Stored as a tag, so it shows on the tile and in search.
enum SkipReason: String, CaseIterable, Identifiable {
    case backView = "Back view"
    case duplicate = "Duplicate"
    case other = "Other"
    var id: String { rawValue }
    var symbol: String {
        switch self {
        case .backView: return "person.fill.turn.left"
        case .duplicate: return "square.on.square"
        case .other: return "eye.slash"
        }
    }
    /// The tags that mean this reason (auto-sorting may add a "?" when unsure).
    static let reasonTags: Set<String> = ["Back view", "Back view?", "Duplicate"]
}

extension RefItem {
    var skipReason: SkipReason {
        if tags.contains("Duplicate") { return .duplicate }
        if tags.contains("Back view") || tags.contains("Back view?") { return .backView }
        return .other
    }
}
