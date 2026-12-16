import Foundation
import AppKit
import SwiftUI
import UniformTypeIdentifiers
import ImageIO
import Observation

/// The reference library: linked folders, auto-tagged items, the study log and settings.
@MainActor
@Observable
final class LibraryStore {
    private(set) var folders: [LinkedFolder] = []
    private(set) var items: [RefItem] = []
    private(set) var log: [StudyLogEntry] = []
    var ownedPaints: [String] = PaintMixer.defaultOwned { didSet { scheduleSave() } }

    private(set) var isScanning = false
    private(set) var taggingTotal = 0
    private(set) var taggingDone = 0
    var lastError: String?
    /// Bumped when a file is edited (rotated), so views showing it reload.
    private(set) var revisions: [String: Int] = [:]
    func revision(_ path: String) -> Int { revisions[path] ?? 0 }

    /// Back view setting: a person whose head is turned at least this many degrees (90 profile,
    /// 135 lost profile, 180 back of the head) goes to Not Used. Changing it re-sorts right away.
    var backViewFrom: Double = Tagger.defaultBackViewFrom {
        didSet { UserDefaults.standard.set(backViewFrom, forKey: "rules.backViewFrom"); scheduleRules() }
    }
    /// Similar images setting: 0 off, 1 near-identical only, 100 loosely alike (see Similarity).
    var similarImages: Double = Similarity.defaultSetting {
        didSet { UserDefaults.standard.set(similarImages, forKey: "rules.similarImages"); scheduleRules() }
    }

    @ObservationIgnored private var prints: [String: Similarity.Vector] = [:]
    @ObservationIgnored private var printsLoaded = false
    @ObservationIgnored private var rulesTask: Task<Void, Never>?
    @ObservationIgnored private var rulesGeneration = 0
    @ObservationIgnored private var watcher: FolderWatcher?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var rescanTask: Task<Void, Never>?
    @ObservationIgnored private var tagTask: Task<Void, Never>?
    @ObservationIgnored private var tagQueue: [String] = []

    init() {
        let defaults = UserDefaults.standard
        backViewFrom = defaults.object(forKey: "rules.backViewFrom") as? Double ?? Tagger.defaultBackViewFrom
        similarImages = defaults.object(forKey: "rules.similarImages") as? Double ?? Similarity.defaultSetting
        load()
        releaseAgreeingHandSorts()
        if !folders.contains(where: \.isInbox) {
            folders.insert(LinkedFolder(path: AppPaths.inbox.path, isInbox: true), at: 0)
        }
        restartWatcher()
        rescan()
        resortIfRulesChanged()
        loadPrints()
    }

    /// One-off: images moved by hand into the group auto-sorting had already picked (such as a bulk
    /// move) go back to auto-sorting, so the Back view and Similar images settings can reach them.
    /// Hand-sorts that disagree with auto-sorting, and anything put in Not Used by hand, stay locked.
    private func releaseAgreeingHandSorts() {
        let key = "rules.releasedAgreeingHandSorts"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        var released = 0
        for i in items.indices where items[i].manual && items[i].category != .skip {
            if let base = items[i].base, base.category == items[i].category {
                items[i].manual = false
                released += 1
            }
        }
        UserDefaults.standard.set(true, forKey: key)
        if released > 0 { scheduleSave() }
    }

    /// Reads the cached feature prints, then applies the settings.
    private func loadPrints() {
        let paths = items.map(\.path)
        Task { [weak self] in
            let loaded = await Task.detached(priority: .utility) { () -> [String: Similarity.Vector] in
                var result: [String: Similarity.Vector] = [:]
                for path in paths {
                    if let v = Similarity.load(key: Thumbnails.key(for: URL(fileURLWithPath: path))) { result[path] = v }
                }
                return result
            }.value
            guard let self else { return }
            self.prints.merge(loaded) { current, _ in current }
            self.printsLoaded = true
            self.scheduleRules()
        }
    }

    /// When the sorting rules change, sorts auto-sorted references again in the background.
    /// They stay in their group until the new result comes in; hand-sorted ones are never touched.
    private func resortIfRulesChanged() {
        let key = "taggerVersion"
        guard UserDefaults.standard.integer(forKey: key) < Tagger.version else { return }
        UserDefaults.standard.set(Tagger.version, forKey: key)
        // Hand-sorted images keep their group but still need a head-turn estimate and a print for finding similar images.
        enqueueTagging(also: items.filter { $0.category != .pending }.map(\.path))
    }

    // MARK: Queries

    func items(in category: RefCategory?) -> [RefItem] {
        guard let category else { return items.filter { $0.category != .skip }.sorted { $0.added > $1.added } }
        return items.filter { $0.category == category }.sorted { $0.added > $1.added }
    }

    var reviewItems: [RefItem] { items.filter { $0.needsReview && !$0.manual && $0.category != .pending } }

    func count(_ category: RefCategory) -> Int { items.reduce(0) { $0 + ($1.category == category ? 1 : 0) } }

    var isTagging: Bool { taggingDone < taggingTotal }

    func folderItemCount(_ folder: LinkedFolder) -> Int { items.reduce(0) { $0 + ($1.folderID == folder.id ? 1 : 0) } }

    // MARK: Folders

    func linkFolderWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = true
        panel.prompt = "Link folder"
        panel.message = "Choose folders of references. LAVA Studio watches them and sorts new images automatically."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { link(folder: url) }
    }

    func link(folder url: URL) {
        let path = url.standardizedFileURL.resolvingSymlinksInPath().path
        guard !folders.contains(where: { path == $0.path || path.hasPrefix($0.path + "/") }) else { return }
        // A parent folder replaces children already linked.
        let children = folders.filter { !$0.isInbox && $0.path.hasPrefix(path + "/") }
        for child in children { unlink(child, keepItems: true) }
        let folder = LinkedFolder(path: path)
        folders.append(folder)
        for i in items.indices where children.contains(where: { $0.id == items[i].folderID }) { items[i].folderID = folder.id }
        restartWatcher()
        rescan()
    }

    func unlink(_ folder: LinkedFolder, keepItems: Bool = false) {
        guard !folder.isInbox else { return }
        folders.removeAll { $0.id == folder.id }
        if !keepItems { items.removeAll { $0.folderID == folder.id } }
        restartWatcher()
        scheduleSave()
    }

    func reveal(_ folder: LinkedFolder) { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }

    private func restartWatcher() {
        watcher = FolderWatcher(paths: folders.map(\.path)) { [weak self] in
            Task { @MainActor in self?.scheduleRescan() }
        }
    }

    private func scheduleRescan() {
        rescanTask?.cancel()
        rescanTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard !Task.isCancelled else { return }
            self?.rescan()
        }
    }

    // MARK: Scanning

    struct FoundFile: Sendable { var path: String; var size: Int64; var modified: Double }

    func rescan() {
        guard !isScanning else { scheduleRescan(); return }
        isScanning = true
        let snapshot = folders
        Task.detached(priority: .utility) {
            var found: [UUID: [FoundFile]] = [:]
            for folder in snapshot { found[folder.id] = Self.enumerate(folder.url) }
            let result = found
            await MainActor.run { self.merge(result) }
        }
    }

    nonisolated private static func enumerate(_ folder: URL) -> [FoundFile] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .fileSizeKey, .contentModificationDateKey]
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys,
                                                               options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var files: [FoundFile] = []
        for case let url as URL in enumerator where ImageFiles.isImage(url) {
            guard let values = try? url.resourceValues(forKeys: Set(keys)), values.isRegularFile == true else { continue }
            files.append(FoundFile(path: url.standardizedFileURL.path, size: Int64(values.fileSize ?? 0),
                                   modified: values.contentModificationDate?.timeIntervalSince1970 ?? 0))
        }
        return files
    }

    private func merge(_ found: [UUID: [FoundFile]]) {
        isScanning = false
        var byPath = Dictionary(uniqueKeysWithValues: items.map { ($0.path, $0) })
        var seen = Set<String>()
        for (folderID, files) in found {
            for file in files {
                seen.insert(file.path)
                if var existing = byPath[file.path] {
                    if existing.modified != file.modified || existing.size != file.size {
                        existing.size = file.size; existing.modified = file.modified
                        if !existing.manual { existing.category = .pending }
                        byPath[file.path] = existing
                    }
                } else {
                    byPath[file.path] = RefItem(path: file.path, folderID: folderID, size: file.size, modified: file.modified)
                }
            }
        }
        // Keep items from folders that are currently unreadable (e.g. unplugged drive); drop deleted files.
        let scannedFolders = Set(found.filter { !$0.value.isEmpty || FileManager.default.fileExists(atPath: folderPath($0.key) ?? "") }.keys)
        items = byPath.values.filter { seen.contains($0.path) || !scannedFolders.contains($0.folderID) }
        scheduleRules()
        enqueueTagging()
        scheduleSave()
    }

    private func folderPath(_ id: UUID) -> String? { folders.first { $0.id == id }?.path }

    // MARK: Tagging

    private func enqueueTagging(also extra: [String] = []) {
        let pending = items.filter { $0.category == .pending }.map(\.path) + extra
        let newOnes = pending.filter { !tagQueue.contains($0) }
        guard !newOnes.isEmpty else { return }
        if !isTagging { taggingTotal = 0; taggingDone = 0 }
        tagQueue.append(contentsOf: newOnes)
        taggingTotal += newOnes.count
        guard tagTask == nil else { return }
        tagTask = Task { [weak self] in
            while let self, !self.tagQueue.isEmpty {
                let path = self.tagQueue.removeFirst()
                let url = URL(fileURLWithPath: path)
                let result = await Task.detached(priority: .utility) { () -> Tagger.Result? in
                    _ = Thumbnails.ensure(for: url)
                    let result = Tagger.classify(url: url)
                    if let v = result?.featurePrint { Similarity.save(v, key: Thumbnails.key(for: url)) }
                    return result
                }.value
                self.apply(result, to: path)
                self.taggingDone += 1
                if self.taggingDone % 20 == 0 { self.scheduleSave() }
                if self.taggingDone % 100 == 0 { self.scheduleRules() }
            }
            self?.tagTask = nil
            self?.scheduleRules()
            self?.scheduleSave()
        }
    }

    private func apply(_ result: Tagger.Result?, to path: String) {
        guard let index = items.firstIndex(where: { $0.path == path }) else { return }
        if let result {
            items[index].pixels = result.pixels
            items[index].headTurn = result.headTurn
            items[index].fullBody = result.fullBody
            items[index].personSubject = result.personSubject
            items[index].base = BaseSort(category: result.category, tags: result.tags, confidence: result.confidence)
            prints[path] = result.featurePrint
        }
        // Hand-sorted images keep their group.
        guard !items[index].manual else { return }
        items[index].duplicateOf = nil
        if result != nil, let sorted = rulesOutcome(items[index]) {
            items[index].category = sorted.category
            items[index].tags = sorted.tags
            items[index].confidence = sorted.confidence
            items[index].needsReview = sorted.needsReview
        } else {
            items[index].category = .skip
            items[index].tags = ["Could not read"]
            items[index].needsReview = true
        }
    }

    // MARK: Back view and Similar images

    private struct Outcome: Equatable {
        var category: RefCategory
        var tags: [String]
        var confidence: Double
        var needsReview: Bool
    }

    /// Where an auto-sorted image goes with the Back view setting, before similar images are looked at.
    private func rulesOutcome(_ item: RefItem) -> Outcome? {
        guard let base = item.base else { return nil }
        if Tagger.isBackView(headTurn: item.headTurn, personSubject: item.personSubject ?? false,
                             fullBody: item.fullBody ?? false, from: backViewFrom) {
            return Outcome(category: .skip, tags: ["Back view"] + base.tags.filter { !$0.hasSuffix("?") }, confidence: 0.85, needsReview: false)
        }
        return Outcome(category: base.category, tags: base.tags, confidence: base.confidence, needsReview: base.confidence < 0.7)
    }

    /// Applies the settings again shortly, so dragging a slider re-sorts once it settles.
    func scheduleRules() {
        guard printsLoaded else { return }
        rulesTask?.cancel()
        rulesTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.25))
            guard !Task.isCancelled else { return }
            await self?.applyRules()
        }
    }

    /// Re-sorts auto-sorted images by the Back view and Similar images settings. Back views go to
    /// Not Used; then, among the images still shown, in each set of very similar images the best
    /// copy stays and the others go to Not Used tagged "Duplicate". Hand-sorted images never move,
    /// and an image that stops matching (a setting changed, its twin was deleted) comes back.
    func applyRules() async {
        rulesGeneration += 1
        let generation = rulesGeneration
        var outcomes: [String: Outcome] = [:]
        for item in items where !item.manual {
            if let outcome = rulesOutcome(item) { outcomes[item.path] = outcome }
        }
        // Only images that are still shown are compared.
        let candidates = items.filter { item in
            guard prints[item.path] != nil else { return false }
            if item.manual { return item.category != .skip && item.category != .pending }
            guard let outcome = outcomes[item.path] else { return false }
            return outcome.category != .skip
        }
        var keeperFor: [String: String] = [:]
        if let threshold = Similarity.threshold(for: similarImages), candidates.count > 1 {
            let vectors = candidates.map { prints[$0.path]! }
            let order = candidates.indices.sorted { keepRank(candidates[$0]) > keepRank(candidates[$1]) }
            let pairs = await Task.detached(priority: .userInitiated) {
                Similarity.assign(vectors, bestFirst: order, threshold: threshold)
            }.value
            guard generation == rulesGeneration else { return }
            for (duplicate, kept) in pairs { keeperFor[candidates[duplicate].path] = candidates[kept].path }
        }
        var changed = false
        for i in items.indices where !items[i].manual {
            guard var outcome = outcomes[items[i].path] else { continue }
            let keeper = keeperFor[items[i].path]
            if keeper != nil {
                outcome = Outcome(category: .skip, tags: ["Duplicate"] + outcome.tags.filter { !$0.hasSuffix("?") },
                                  confidence: 0.9, needsReview: false)
            }
            let current = Outcome(category: items[i].category, tags: items[i].tags, confidence: items[i].confidence, needsReview: items[i].needsReview)
            if current != outcome || items[i].duplicateOf != keeper {
                items[i].category = outcome.category
                items[i].tags = outcome.tags
                items[i].confidence = outcome.confidence
                items[i].needsReview = outcome.needsReview
                items[i].duplicateOf = keeper
                changed = true
            }
        }
        if changed { scheduleSave() }
    }

    /// How far apart two references are for the Similar images setting (nil until both are sorted).
    func similarityDistance(_ a: String, _ b: String) -> Float? {
        guard let x = prints[a], let y = prints[b] else { return nil }
        return Similarity.distance(x, y)
    }

    /// Which copy of a duplicate set to keep: one you sorted by hand into a group, then the largest, then the oldest.
    private func keepRank(_ item: RefItem) -> (Int, Int, Int64, Double) {
        (item.manual && item.category != .skip ? 1 : 0, item.pixels ?? 0, item.size, -item.added.timeIntervalSince1970)
    }

    func setCategory(_ category: RefCategory, for path: String) {
        guard let index = items.firstIndex(where: { $0.path == path }) else { return }
        items[index].category = category
        items[index].manual = true
        items[index].needsReview = false
        if category == .skip, let i = items[index].tags.firstIndex(of: "Back view?") { items[index].tags[i] = "Back view" }
        items[index].tags.removeAll { $0.hasSuffix("?") }
        if category != .skip { items[index].tags.removeAll { $0 == "Duplicate" }; items[index].duplicateOf = nil }
        scheduleSave()
    }

    func setCategory(_ category: RefCategory, for paths: Set<String>) {
        for index in items.indices where paths.contains(items[index].path) {
            items[index].category = category
            items[index].manual = true
            items[index].needsReview = false
            if category == .skip, let i = items[index].tags.firstIndex(of: "Back view?") { items[index].tags[i] = "Back view" }
            items[index].tags.removeAll { $0.hasSuffix("?") }
            if category != .skip { items[index].tags.removeAll { $0 == "Duplicate" }; items[index].duplicateOf = nil }
        }
        scheduleSave()
    }

    /// Moves references to Not Used by hand, with the reason shown on their tiles.
    func setNotUsed(_ reason: SkipReason, for paths: Set<String>) {
        for index in items.indices where paths.contains(items[index].path) {
            items[index].category = .skip
            items[index].manual = true
            items[index].needsReview = false
            items[index].tags.removeAll { SkipReason.reasonTags.contains($0) || $0.hasSuffix("?") }
            if reason != .other { items[index].tags.insert(reason.rawValue, at: 0) }
            if reason != .duplicate { items[index].duplicateOf = nil }
        }
        scheduleSave()
    }

    /// Rotates the file on disk by 90°. Returns an error message, or nil on success.
    func rotate(_ path: String, clockwise: Bool) async -> String? {
        let url = URL(fileURLWithPath: path)
        let oldThumb = AppPaths.thumbnails.appendingPathComponent(Thumbnails.key(for: url) + ".jpg")
        let failure: String? = await Task.detached(priority: .userInitiated) {
            do { try ImageEditor.rotate(url, clockwise: clockwise); return nil } catch { return error.localizedDescription }
        }.value
        if let failure { lastError = failure; return failure }
        try? FileManager.default.removeItem(at: oldThumb)
        revisions[path, default: 0] += 1
        if let index = items.firstIndex(where: { $0.path == path }) {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
            items[index].size = Int64(values?.fileSize ?? 0)
            items[index].modified = values?.contentModificationDate?.timeIntervalSince1970 ?? 0
            // Faces and bodies read differently once upright, so sort again unless you sorted it by hand.
            if !items[index].manual { items[index].category = .pending; enqueueTagging() } else { enqueueTagging(also: [path]) }
            scheduleSave()
        }
        return nil
    }

    func retag(_ path: String) {
        guard let index = items.firstIndex(where: { $0.path == path }) else { return }
        items[index].manual = false
        items[index].duplicateOf = nil
        items[index].category = .pending
        enqueueTagging()
    }

    // MARK: Drops

    /// Folders get linked. Image files and dragged web images are copied into the LAVA Inbox.
    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var accepted = false
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                accepted = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in self.importURL(url) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                accepted = true
                let suggested = provider.suggestedName
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data else { return }
                    Task { @MainActor in self.importImageData(data, suggestedName: suggested) }
                }
            }
        }
        return accepted
    }

    func importURL(_ url: URL) {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        if isDirectory.boolValue { link(folder: url); return }
        guard ImageFiles.isImage(url) else { return }
        // Already inside a linked folder: nothing to copy.
        if folders.contains(where: { url.standardizedFileURL.path.hasPrefix($0.path + "/") }) { return }
        let destination = uniqueInboxURL(name: url.lastPathComponent)
        do { try FileManager.default.copyItem(at: url, to: destination) } catch { lastError = error.localizedDescription }
        scheduleRescan()
    }

    func importImageData(_ data: Data, suggestedName: String?) {
        let ext: String
        if let source = CGImageSourceCreateWithData(data as CFData, nil), let type = CGImageSourceGetType(source),
           let utType = UTType(type as String), let preferred = utType.preferredFilenameExtension {
            ext = preferred
        } else { ext = "png" }
        let base = (suggestedName?.isEmpty == false ? suggestedName! : "Reference \(Int(Date().timeIntervalSince1970))")
        let name = (base as NSString).pathExtension.isEmpty ? base + "." + ext : base
        do { try data.write(to: uniqueInboxURL(name: name)) } catch { lastError = error.localizedDescription }
        scheduleRescan()
    }

    func addWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image, .folder]
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { importURL(url) }
    }

    private func uniqueInboxURL(name: String) -> URL {
        let inbox = AppPaths.inbox
        var candidate = inbox.appendingPathComponent(name)
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var n = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = inbox.appendingPathComponent("\(stem) \(n)" + (ext.isEmpty ? "" : ".\(ext)"))
            n += 1
        }
        return candidate
    }

    // MARK: Study log

    @discardableResult
    func logSession(refs: [LoggedRef], groups: [RefCategory], secondsPerRef: Int, seconds: Int) -> UUID? {
        guard let first = refs.first else { return nil }
        let entry = StudyLogEntry(refPath: first.path, category: first.category, breakdown: "Session · \(refs.count) refs", imageFile: "", seconds: seconds,
                                 refs: refs, groups: groups, secondsPerRef: secondsPerRef)
        log.insert(entry, at: 0)
        scheduleSave()
        return entry.id
    }

    /// Copies photos into Studies/Photos as JPEGs and attaches them to a log entry. Originals are never touched.
    @discardableResult
    func addPhotos(_ urls: [URL], to id: UUID) -> Int {
        guard let index = log.firstIndex(where: { $0.id == id }) else { return 0 }
        var added: [String] = []
        for url in urls {
            do { added.append(try PhotoImporter.importPhoto(url, into: AppPaths.photos)) }
            catch { lastError = "Couldn't add \(url.lastPathComponent): \(error.localizedDescription)" }
        }
        log[index].photos = log[index].photoNames + added
        scheduleSave()
        return added.count
    }

    /// Removes a photo from an entry and deletes LAVA's copy of it.
    func removePhoto(_ name: String, from id: UUID) {
        guard let index = log.firstIndex(where: { $0.id == id }) else { return }
        log[index].photos = log[index].photoNames.filter { $0 != name }
        try? FileManager.default.removeItem(at: AppPaths.photos.appendingPathComponent(name))
        scheduleSave()
    }

    func deleteLog(_ entry: StudyLogEntry) {
        log.removeAll { $0.id == entry.id }
        if !entry.imageFile.isEmpty { try? FileManager.default.removeItem(at: AppPaths.studies.appendingPathComponent(entry.imageFile)) }
        for name in entry.photoNames { try? FileManager.default.removeItem(at: AppPaths.photos.appendingPathComponent(name)) }
        scheduleSave()
    }

    var streak: Int {
        let calendar = Calendar.current
        let days = Set(log.map { calendar.startOfDay(for: $0.date) })
        var day = calendar.startOfDay(for: Date())
        if !days.contains(day) { day = calendar.date(byAdding: .day, value: -1, to: day)! }
        var count = 0
        while days.contains(day) { count += 1; day = calendar.date(byAdding: .day, value: -1, to: day)! }
        return count
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: AppPaths.libraryFile) else { return }
        do {
            let file = try JSONDecoder().decode(LibraryFile.self, from: data)
            folders = file.folders
            items = file.items.map { item in var i = item; if i.category == .pending { i.category = .pending }; return i }
            log = file.log
            ownedPaints = file.ownedPaints
        } catch {
            // Keep a copy of an unreadable library instead of overwriting it.
            let backup = AppPaths.support.appendingPathComponent("library-unreadable-\(Int(Date().timeIntervalSince1970)).json")
            try? FileManager.default.copyItem(at: AppPaths.libraryFile, to: backup)
            lastError = "The library file could not be read. A copy was kept in Application Support."
        }
    }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(0.8))
            guard !Task.isCancelled, let self else { return }
            self.saveNow()
        }
    }

    func saveNow() {
        let file = LibraryFile(folders: folders, items: items, log: log, ownedPaints: ownedPaints)
        guard let data = try? JSONEncoder().encode(file) else { return }
        try? data.write(to: AppPaths.libraryFile, options: .atomic)
    }
}

/// Small JPEG thumbnails cached in Application Support.
enum Thumbnails {
    static func key(for url: URL) -> String {
        var hash: UInt64 = 1469598103934665603
        for byte in url.path.utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        let modified = (attrs?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return String(hash, radix: 16) + "-" + String(Int(modified * 1000))
    }

    @discardableResult
    static func ensure(for url: URL) -> URL? {
        let file = AppPaths.thumbnails.appendingPathComponent(key(for: url) + ".jpg")
        if FileManager.default.fileExists(atPath: file.path) { return file }
        guard let cg = ImageLoader.cgImage(at: url, maxEdge: 480) else { return nil }
        let rep = NSBitmapImageRep(cgImage: cg)
        guard let data = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82]) else { return nil }
        try? data.write(to: file)
        return file
    }
}
