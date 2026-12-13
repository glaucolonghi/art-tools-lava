import SwiftUI
import AppKit
import Observation
import UniformTypeIdentifiers

enum Route: Hashable {
    case study
    case library(RefCategory?)
    case review
    case log
    case artists
}

@MainActor
@Observable
final class AppModel {
    let library = LibraryStore()
    let artists = ArtistStore()
    var route: Route = .study
    var session: SessionState?
    var studyItem: RefItem?
    /// The add-photos sheet: the end-of-session summary, or "Add Photos…" from the Log.
    var photoTarget: PhotoTarget?
    /// Paths queued for Quick Sort; nil when closed.
    var quickSort: [String]?

    // Study setup, remembered between launches.
    /// Reference groups a session draws from. Never empty.
    var modes: Set<RefCategory> = AppModel.savedModes() {
        didSet {
            if modes.isEmpty { modes = oldValue.isEmpty ? [.heads] : oldValue; return }
            UserDefaults.standard.set(modes.map(\.rawValue), forKey: "modes")
        }
    }

    private static func savedModes() -> Set<RefCategory> {
        if let raw = UserDefaults.standard.stringArray(forKey: "modes") {
            let set = Set(raw.compactMap(RefCategory.init(rawValue:)).filter { RefCategory.studyModes.contains($0) })
            if !set.isEmpty { return set }
        }
        // Earlier versions saved a single mode.
        return [RefCategory(rawValue: UserDefaults.standard.string(forKey: "mode") ?? "") ?? .heads]
    }

    /// Selected groups in sidebar order.
    var orderedModes: [RefCategory] { RefCategory.studyModes.filter { modes.contains($0) } }
    var modesTitle: String { orderedModes.map(\.title).joined(separator: " + ") }

    /// Every reference in the selected groups.
    var modePool: [RefItem] { orderedModes.flatMap { library.items(in: $0) } }

    func toggleMode(_ category: RefCategory) {
        if modes.contains(category) { if modes.count > 1 { modes.remove(category) } } else { modes.insert(category) }
    }
    var secondsPerRef: Int = UserDefaults.standard.object(forKey: "secondsPerRef") as? Int ?? 300 {
        didSet { UserDefaults.standard.set(secondsPerRef, forKey: "secondsPerRef") }
    }
    var refCount: Int = UserDefaults.standard.object(forKey: "refCount") as? Int ?? 5 {
        didSet { UserDefaults.standard.set(refCount, forKey: "refCount") }
    }
    /// How hard Squint blurs, in points. Remembered between sessions.
    var squintAmount: Double = UserDefaults.standard.object(forKey: "squintAmount") as? Double ?? 14 {
        didSet { UserDefaults.standard.set(squintAmount, forKey: "squintAmount") }
    }
    /// Plumb line position across the window, 0...1.
    var plumbX: Double = UserDefaults.standard.object(forKey: "plumbX") as? Double ?? 0.5 {
        didSet { UserDefaults.standard.set(plumbX, forKey: "plumbX") }
    }
    var fullScreenSessions: Bool = UserDefaults.standard.object(forKey: "fullScreenSessions") as? Bool ?? true {
        didSet { UserDefaults.standard.set(fullScreenSessions, forKey: "fullScreenSessions") }
    }

    @ObservationIgnored private var enteredFullScreen = false

    func startSession(mode: RefCategory? = nil, from pool: [RefItem]? = nil) {
        let source = pool ?? (mode.map { library.items(in: $0) } ?? modePool)
        guard !source.isEmpty else { return }
        let refs = Array(source.shuffled().prefix(max(1, refCount)))
        let groups = mode.map { [$0] } ?? (pool == nil ? orderedModes : RefCategory.studyModes.filter { c in refs.contains { $0.category == c } })
        session = SessionState(refs: refs, secondsPerRef: secondsPerRef, groups: groups) { [weak self] state in
            self?.finish(state)
        }
        session?.start()
        if fullScreenSessions, let window = NSApp.keyWindow ?? NSApp.windows.first, !window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
            enteredFullScreen = true
        }
    }

    func endSession() {
        guard let session else { return }
        session.stop()
        finish(session)
    }

    private func finish(_ state: SessionState) {
        var logged: UUID?
        if state.elapsed >= 20 {
            logged = library.logSession(refs: state.shownRefs, groups: state.groups, secondsPerRef: state.secondsPerRef, seconds: state.elapsed)
        }
        session = nil
        var leavingFullScreen = false
        if enteredFullScreen, let window = NSApp.keyWindow ?? NSApp.windows.first, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
            leavingFullScreen = true
        }
        enteredFullScreen = false
        // Summary with photos of your work; wait for the window to leave full screen first.
        if let logged {
            Task { @MainActor in
                if leavingFullScreen { try? await Task.sleep(for: .milliseconds(900)) }
                self.photoTarget = PhotoTarget(entryID: logged, summary: true)
            }
        }
    }

    /// Opens Quick Sort. With no list: unsure ones first, then everything else not yet sorted by hand.
    func startQuickSort(_ items: [RefItem]? = nil) {
        let list: [RefItem]
        if let items { list = items } else {
            let review = library.reviewItems
            let rest = library.items.filter { !$0.manual && !$0.needsReview && $0.category != .pending }.sorted { $0.added > $1.added }
            list = review + rest
        }
        guard !list.isEmpty else { return }
        quickSort = list.map(\.path)
    }

    func openStudy(_ item: RefItem) {
        session?.pause()
        studyItem = item
    }

    func closeStudy() {
        studyItem = nil
    }

    /// Opens any image in Study, no timer or session needed. Images already in
    /// the library keep their sorting; others open as-is and stay where they are.
    func analyze(_ url: URL) {
        guard ImageFiles.isImage(url) else { return }
        if let known = library.items.first(where: { $0.path == url.path }) {
            openStudy(known)
        } else {
            openStudy(RefItem(path: url.path, folderID: UUID(), size: 0, modified: 0, category: .skip))
        }
    }

    func analyzeWithPanel() {
        let panel = NSOpenPanel()
        panel.title = "Analyze an Image"
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        if panel.runModal() == .OK, let url = panel.url { analyze(url) }
    }
}

@MainActor
@Observable
final class SessionState {
    let refs: [RefItem]
    let secondsPerRef: Int
    var index = 0
    var remaining: Int
    var running = false
    var squint = false
    var valueView = false
    var grid = false
    var mirror = false
    var plumb = false
    var elapsed = 0
    var finished = false
    let groups: [RefCategory]
    /// Seconds spent on each reference; a revisited one keeps adding up.
    private(set) var spent: [Int]
    /// Furthest reference reached.
    private(set) var reached = 0

    @ObservationIgnored private var ticker: Task<Void, Never>?
    @ObservationIgnored private let onFinish: (SessionState) -> Void

    init(refs: [RefItem], secondsPerRef: Int, groups: [RefCategory] = [], onFinish: @escaping (SessionState) -> Void) {
        self.refs = refs
        self.groups = groups
        self.spent = Array(repeating: 0, count: refs.count)
        self.secondsPerRef = secondsPerRef
        self.remaining = secondsPerRef
        self.onFinish = onFinish
    }

    var current: RefItem { refs[index] }
    var progress: Double { 1 - Double(remaining) / Double(max(1, secondsPerRef)) }
    var clock: String { Self.format(remaining) }

    static func format(_ seconds: Int) -> String {
        let m = seconds / 60, s = seconds % 60
        return m >= 60 ? String(format: "%d:%02d:%02d", m / 60, m % 60, s) : String(format: "%d:%02d", m, s)
    }

    func start() {
        running = true
        ticker?.cancel()
        ticker = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self, !Task.isCancelled, self.running else { continue }
                self.tick()
            }
        }
    }

    /// Every reference that was on screen, in order, with its time.
    var shownRefs: [LoggedRef] {
        refs.prefix(reached + 1).enumerated().map { LoggedRef(path: $1.path, category: $1.category, seconds: spent[$0]) }
    }

    private func tick() {
        elapsed += 1
        spent[index] += 1
        remaining -= 1
        if remaining <= 0 {
            NSSound(named: "Tink")?.play()
            if index + 1 < refs.count { next() } else { complete() }
        }
    }

    func toggle() { running ? pause() : resume() }
    func pause() { running = false }
    func resume() { if ticker == nil { start() } else { running = true } }

    func next() {
        guard index + 1 < refs.count else { complete(); return }
        index += 1
        reached = max(reached, index)
        remaining = secondsPerRef
    }

    func previous() {
        guard index > 0 else { remaining = secondsPerRef; return }
        index -= 1
        remaining = secondsPerRef
    }

    func addTime(_ seconds: Int) { remaining += seconds }

    private func complete() {
        guard !finished else { return }
        finished = true
        stop()
        onFinish(self)
    }

    func stop() {
        running = false
        ticker?.cancel()
        ticker = nil
    }
}
