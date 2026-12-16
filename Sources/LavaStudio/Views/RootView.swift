import SwiftUI

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library

    var body: some View {
        @Bindable var model = model
        ZStack {
            NavigationSplitView {
                Sidebar(route: $model.route)
                    .navigationSplitViewColumnWidth(min: 210, ideal: 230, max: 280)
            } detail: {
                Group {
                    switch model.route {
                    case .study: ModesView()
                    case .library(let category): LibraryView(category: category)
                    case .review: ReviewView()
                    case .log: LogView()
                    case .artists: ArtistsView()
                    }
                }
                .onDrop(of: [.fileURL, .image], isTargeted: nil) { library.handleDrop($0) }
            }
            // Study, sessions and Quick Sort cover the window; the library toolbar would show through.
            .toolbar(model.studyItem == nil && model.session == nil && model.quickSort == nil ? .automatic : .hidden, for: .windowToolbar)

            if let session = model.session {
                SessionView(session: session)
                    .transition(.opacity)
                    .zIndex(1)
            }
            if let paths = model.quickSort {
                QuickSortView(paths: paths)
                    .transition(.opacity)
                    .zIndex(3)
            }
            if let item = model.studyItem {
                StudyView(item: item)
                    .id(item.id)
                    .transition(.opacity)
                    .zIndex(2)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: model.session != nil)
        .animation(.easeInOut(duration: 0.2), value: model.studyItem?.id)
        .animation(.easeInOut(duration: 0.2), value: model.quickSort != nil)
        .sheet(item: $model.photoTarget) { AddPhotosSheet(target: $0) }
    }
}

struct Sidebar: View {
    @Binding var route: Route
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var appModel
    @AppStorage("sidebar.watchedFoldersExpanded") private var foldersExpanded = false

    var body: some View {
        List(selection: Binding(get: { Optional(route) }, set: { if let r = $0 { route = r } })) {
            BrandHeader().selectionDisabled()
            Section {
                Label("Study", systemImage: "timer").tag(Route.study)
                Button { appModel.analyzeWithPanel() } label: { Label("Analyze an Image…", systemImage: "wand.and.stars") }
                    .buttonStyle(.plain)
                Label("Log", systemImage: "calendar").tag(Route.log)
                Label("Artists I Admire", systemImage: "star.square.on.square").tag(Route.artists)
            }
            Section("Library") {
                row("All References", "photo.on.rectangle.angled", nil)
                ForEach(RefCategory.studyModes) { category in row(category.title, category.symbol, category) }
                let review = library.reviewItems.count
                Label("Needs a Look", systemImage: "questionmark.circle")
                    .badge(review)
                    .tag(Route.review)
                row("Not Used", "eye.slash", .skip)
                Button { appModel.startQuickSort() } label: { Label("Quick Sort…", systemImage: "rectangle.stack.badge.person.crop") }
                    .buttonStyle(.borderless)
                    .help("Sort references by hand, one at a time, with the number keys")
            }
            // Collapsed by default; the sidebar remembers if you open it.
            Section("Watched Folders", isExpanded: $foldersExpanded) {
                ForEach(library.folders) { folder in
                    HStack(spacing: 8) {
                        Image(systemName: folder.isInbox ? "tray.and.arrow.down" : "folder").foregroundStyle(.secondary)
                        Text(folder.name).lineLimit(1)
                        Spacer()
                        Text("\(library.folderItemCount(folder))").foregroundStyle(.secondary).monospacedDigit()
                    }
                    .help(folder.path)
                    .contextMenu {
                        Button("Show in Finder") { library.reveal(folder) }
                        if !folder.isInbox { Button("Stop Watching", role: .destructive) { library.unlink(folder) } }
                    }
                }
                Button { library.linkFolderWithPanel() } label: { Label("Link a Folder…", systemImage: "plus") }
                    .buttonStyle(.borderless)
                    .foregroundStyle(Theme.accent)
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom) { StatusFooter() }
    }

    private func row(_ title: String, _ symbol: String, _ category: RefCategory?) -> some View {
        Label(title, systemImage: symbol)
            .badge(category.map { library.count($0) } ?? library.items(in: nil).count)
            .tag(Route.library(category))
    }
}

struct StatusFooter: View {
    @Environment(LibraryStore.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if library.isTagging {
                Text("Sorting \(library.taggingDone) of \(library.taggingTotal)…").font(.caption).foregroundStyle(.secondary)
                ProgressView(value: Double(library.taggingDone), total: Double(max(1, library.taggingTotal))).controlSize(.small)
            } else {
                HStack(spacing: 6) {
                    Circle().fill(.green).frame(width: 7, height: 7)
                    Text("Watching \(library.folders.count) folders").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
    }
}

/// Longhi Academy mark and the app name, small, at the top of the sidebar.
struct BrandHeader: View {
    private static let mark: NSImage? = {
        guard let url = Resources.url("longhi-mark", "svg"), let image = NSImage(contentsOf: url) else { return nil }
        image.isTemplate = true
        return image
    }()

    var body: some View {
        HStack(spacing: 8) {
            if let mark = Self.mark {
                Image(nsImage: mark).resizable().interpolation(.high).frame(width: 22, height: 22)
                    .foregroundStyle(Color(red: 0.49, green: 0.62, blue: 0.82))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("LAVA Studio").font(.headline)
                Text("Longhi Academy of Visual Arts").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}
