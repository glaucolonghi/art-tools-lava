import SwiftUI

struct LibraryView: View {
    let category: RefCategory?
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library
    @State private var search = ""
    @State private var tileSize: Double = 190
    @State private var dropTargeted = false
    @State private var selection: Set<String> = []
    @State private var anchor: String?
    /// Not Used only: show one reason, or all when nil.
    @State private var reason: SkipReason?

    private var inCategory: [RefItem] { library.items(in: category).filter { $0.category != .pending || category == nil } }

    private var shown: [RefItem] {
        var all = inCategory
        if category == .skip, let reason { all = all.filter { $0.skipReason == reason } }
        guard !search.isEmpty else { return all }
        let q = search.lowercased()
        return all.filter { $0.name.lowercased().contains(q) || $0.tags.contains { $0.lowercased().contains(q) } || $0.path.lowercased().contains(q) }
    }

    var body: some View {
        let items = shown
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if category != .skip { DropBanner(targeted: dropTargeted) }

                if category == nil, !library.reviewItems.isEmpty {
                    ReviewStrip()
                }

                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(category?.title ?? "All References").font(.title2.weight(.semibold))
                    Text("\(items.count)").foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                    if let category, RefCategory.studyModes.contains(category), !items.isEmpty {
                        Button {
                            model.modes = [category]
                            model.startSession(mode: category, from: items)
                        } label: { Label("Start a session from these", systemImage: "play.fill") }
                        .buttonStyle(.borderedProminent).clipShape(Capsule())
                    }
                }

                if category == .skip {
                    reasonFilter
                    NotUsedSettings()
                }

                if items.isEmpty {
                    EmptyState(symbol: category?.symbol ?? "photo.on.rectangle.angled",
                               title: library.items.isEmpty ? "Bring in your references" : "Nothing here yet",
                               message: library.items.isEmpty
                                ? "Drop images or whole folders here, or link the folders you already use. Everything is sorted into Heads, Figure and Landscape & City on your Mac."
                                : "New images in your watched folders are sorted automatically.")
                        .frame(minHeight: 320)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: tileSize, maximum: tileSize * 1.5), spacing: 14)], spacing: 14) {
                        ForEach(items) { item in
                            RefTile(item: item, selected: selection.contains(item.path)) { GridSelection.click(item, in: items, selection: &selection, anchor: &anchor) }
                        }
                    }
                }
            }
            .padding(28)
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted) { library.handleDrop($0) }
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty { SelectionBar(selection: $selection, items: items) }
        }
        .background(SelectAllShortcut { selection = Set(items.map(\.path)) })
        .onChange(of: category) { selection = []; anchor = nil; reason = nil }
        .onChange(of: reason) { selection = []; anchor = nil }
        .searchable(text: $search, placement: .toolbar, prompt: "Search names, tags, folders")
        .navigationTitle(category?.title ?? "Library")
        .toolbar {
            ToolbarItemGroup {
                Slider(value: $tileSize, in: 120...320).frame(width: 120).help("Thumbnail size")
                Button { model.startQuickSort(shown) } label: { Label("Quick Sort", systemImage: "rectangle.stack.badge.person.crop") }
                    .help("Sort these by hand, one at a time, with the number keys")
                    .disabled(shown.isEmpty)
                Button { library.addWithPanel() } label: { Label("Add", systemImage: "plus") }.help("Add images or folders (⌘O)")
                Button { library.rescan() } label: { Label("Rescan", systemImage: "arrow.clockwise") }.help("Rescan watched folders")
            }
        }
    }
}

extension LibraryView {
    /// All · Back view · Duplicate · Other, with counts.
    var reasonFilter: some View {
        let all = inCategory
        return Picker("Reason", selection: $reason) {
            Text("All \(all.count)").tag(SkipReason?.none)
            ForEach(SkipReason.allCases) { r in
                Text("\(r.rawValue) \(all.filter { $0.skipReason == r }.count)").tag(SkipReason?.some(r))
            }
        }
        .pickerStyle(.segmented).labelsHidden().fixedSize()
    }
}

/// The two automatic Not Used rules, as sliders. The library re-sorts as soon as one settles.
struct NotUsedSettings: View {
    @Environment(LibraryStore.self) private var library
    /// The sliders move these; the library only takes the value when a drag ends, so laying the
    /// sliders out can never write a value into the settings.
    @State private var backView: Double?
    @State private var similar: Double?

    var body: some View {
        HStack(alignment: .top, spacing: 32) {
            setting("Back view", symbol: SkipReason.backView.symbol, detail: backViewDetail) {
                Slider(value: Binding(get: { backView ?? library.backViewFrom }, set: { backView = $0 }), in: 90...190, step: 5) {
                    EmptyView()
                } minimumValueLabel: { Text("Profile").font(.caption2) } maximumValueLabel: { Text("Off").font(.caption2) } onEditingChanged: { editing in
                    if !editing, let value = backView { library.backViewFrom = value; backView = nil }
                }
            }
            setting("Similar images", symbol: SkipReason.duplicate.symbol, detail: similarDetail) {
                Slider(value: Binding(get: { similar ?? library.similarImages }, set: { similar = $0 }), in: 0...100, step: 1) {
                    EmptyView()
                } minimumValueLabel: { Text("Off").font(.caption2) } maximumValueLabel: { Text("Loose").font(.caption2) } onEditingChanged: { editing in
                    if !editing, let value = similar { library.similarImages = value; similar = nil }
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 12))
        .help("Applies to automatically sorted images. Ones you sorted by hand stay where you put them.")
    }

    private var backViewDetail: String {
        let from = backView ?? library.backViewFrom
        if from > 180 { return "Off: heads turned away stay in Heads" }
        let what = from <= 95 ? "profiles, lost profiles and backs" : from < 160 ? "lost profiles and backs" : "only the back of the head"
        return "Hide heads turned \(Int(from))° or more: \(what)"
    }

    private var similarDetail: String {
        let v = similar ?? library.similarImages
        guard v >= 1 else { return "Off: every image is shown" }
        let what = v < 15 ? "near-identical copies only" : v < 45 ? "very similar images" : v < 75 ? "similar images" : "loosely alike images"
        return "Keep the best copy of \(what) (\(Int(v)))"
    }

    private func setting(_ title: String, symbol: String, detail: String, @ViewBuilder control: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.subheadline.weight(.semibold))
            control().frame(width: 260)
            Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }
}

/// Click selects one, ⌘-click toggles, ⇧-click selects a range. Shared by the Library grid and Needs a Look.
enum GridSelection {
    static func click(_ item: RefItem, in items: [RefItem], selection: inout Set<String>, anchor: inout String?) {
        let flags = NSEvent.modifierFlags
        if flags.contains(.command) {
            if selection.contains(item.path) { selection.remove(item.path) } else { selection.insert(item.path) }
            anchor = item.path
        } else if flags.contains(.shift), let a = items.firstIndex(where: { $0.path == anchor }), let b = items.firstIndex(where: { $0.path == item.path }) {
            selection.formUnion(items[min(a, b)...max(a, b)].map(\.path))
        } else {
            selection = selection == [item.path] ? [] : [item.path]
            anchor = item.path
        }
    }
}

/// Floating bar for a multi-selection: Select All, Analyze (one), Move to a group, clear.
struct SelectionBar: View {
    @Binding var selection: Set<String>
    let items: [RefItem]
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library

    var body: some View {
        HStack(spacing: 8) {
            Text("\(selection.count) selected").fontWeight(.semibold).monospacedDigit().fixedSize()
            Button("Select All") { selection = Set(items.map(\.path)) }.buttonStyle(.link).fixedSize()
            if selection.count == 1, let item = items.first(where: { selection.contains($0.path) }) {
                Button { model.openStudy(item) } label: { Label("Analyze", systemImage: "wand.and.stars") }
                    .buttonStyle(.borderedProminent).padding(.leading, 6)
            }
            Spacer(minLength: 8)
            Text("Move to").foregroundStyle(.secondary).fixedSize()
            // Names when there is room, icons only in a narrow window.
            ViewThatFits(in: .horizontal) {
                moveButtons(labels: true)
                moveButtons(labels: false)
            }
            Button { selection = [] } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).keyboardShortcut(.escape, modifiers: []).help("Clear selection (Esc)")
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .lineLimit(1)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.15), radius: 12, y: 4)
        .padding(14)
    }
}

extension SelectionBar {
    func moveButtons(labels: Bool) -> some View {
        HStack(spacing: 6) {
            ForEach(RefCategory.studyModes) { category in
                Button {
                    library.setCategory(category, for: selection)
                    selection = []
                } label: {
                    if labels { Label(category.short, systemImage: category.symbol) } else { Image(systemName: category.symbol) }
                }
                .buttonStyle(.bordered)
                .help("Move to \(category.title)")
            }
            Menu {
                ForEach(SkipReason.allCases) { reason in
                    Button { library.setNotUsed(reason, for: selection); selection = [] } label: { Label(reason.rawValue, systemImage: reason.symbol) }
                }
            } label: {
                if labels { Label(RefCategory.skip.short, systemImage: RefCategory.skip.symbol) } else { Image(systemName: RefCategory.skip.symbol) }
            }
            .menuStyle(.button).buttonStyle(.bordered).fixedSize()
            .help("Move to Not Used: back view, duplicate or other")
        }
        .fixedSize()
    }
}

/// ⌘A selects everything shown.
struct SelectAllShortcut: View {
    let action: () -> Void
    var body: some View {
        Button("Select All", action: action).keyboardShortcut("a", modifiers: .command).opacity(0).frame(width: 0, height: 0).accessibilityHidden(true)
    }
}

struct DropBanner: View {
    var targeted: Bool
    @Environment(LibraryStore.self) private var library

    var body: some View {
        HStack(spacing: 16) {
            Image(systemName: "square.and.arrow.down").font(.system(size: 26, weight: .light))
                .frame(width: 52, height: 52).background(Color.secondary.opacity(0.1), in: Circle())
            VStack(alignment: .leading, spacing: 3) {
                Text("Drop images or whole folders anywhere").font(.headline)
                Text("Images are copied to your LAVA Inbox in Pictures, folders are watched. Images dragged from a browser work too. Sorting runs on this Mac, nothing is uploaded.")
                    .foregroundStyle(.secondary).font(.callout)
            }
            Spacer()
            if library.isTagging {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Sorting \(library.taggingDone) of \(library.taggingTotal)").font(.caption)
                    ProgressView(value: Double(library.taggingDone), total: Double(max(1, library.taggingTotal))).frame(width: 180)
                }
            }
            Button("Link a Folder…") { library.linkFolderWithPanel() }
        }
        .padding(18)
        .background(targeted ? Theme.accent.opacity(0.08) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 18))
        .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
            .foregroundStyle(targeted ? Theme.accent : Color.secondary.opacity(0.4)))
    }
}

struct RefTile: View {
    let item: RefItem
    var selected = false
    var onSelect: () -> Void = {}
    @State private var hovering = false
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Thumbnail(url: item.url, revision: library.revision(item.path))
                .aspectRatio(1, contentMode: .fit)
                .clipped()
            HStack(spacing: 6) {
                if item.category == .pending {
                    ProgressView().controlSize(.mini)
                    Text("Sorting…").font(.caption).foregroundStyle(.secondary)
                } else {
                    CategoryPill(category: item.category)
                    Text(item.tags.first ?? "").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if item.manual { Image(systemName: "hand.point.up.left").font(.caption2).foregroundStyle(.secondary).help("Sorted by you") }
            }
            .padding(.horizontal, 9).padding(.vertical, 8)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(selected ? Theme.accent : Color.secondary.opacity(0.25), lineWidth: selected ? 3 : 1))
        .overlay(alignment: .topTrailing) {
            if selected { Image(systemName: "checkmark.circle.fill").font(.title2).foregroundStyle(.white, Theme.accent).padding(8) }
        }
        .overlay(alignment: .topLeading) {
            if hovering {
                Button { model.openStudy(item) } label: {
                    Label("Analyze", systemImage: "wand.and.stars").font(.caption.weight(.semibold))
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(.ultraThinMaterial, in: Capsule())
                }
                .buttonStyle(.plain).padding(8).help("Open in Study, no timer (or double-click)")
            }
        }
        .onHover { hovering = $0 }
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture(count: 2) { model.openStudy(item) }
        .onTapGesture { onSelect() }
        .help(item.name + (item.tags.isEmpty ? "" : " · " + item.tags.joined(separator: ", ")))
        .contextMenu { RefMenu(item: item) }
    }
}

struct RefMenu: View {
    let item: RefItem
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library

    var body: some View {
        Button("Study This Reference") { model.openStudy(item) }
        Divider()
        ForEach(RefCategory.studyModes) { category in
            Button {
                library.setCategory(category, for: item.path)
            } label: {
                Label("Move to \(category.title)", systemImage: item.category == category ? "checkmark" : category.symbol)
            }
        }
        Menu("Move to Not Used") {
            ForEach(SkipReason.allCases) { reason in
                Button { library.setNotUsed(reason, for: [item.path]) } label: {
                    Label(reason.rawValue, systemImage: item.category == .skip && item.skipReason == reason ? "checkmark" : reason.symbol)
                }
            }
        }
        Button("Sort Again Automatically") { library.retag(item.path) }
        Divider()
        Button("Rotate Left") { Task { await library.rotate(item.path, clockwise: false) } }
        Button("Rotate Right") { Task { await library.rotate(item.path, clockwise: true) } }
        Divider()
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
        if let kept = item.duplicateOf {
            Button("Show Kept Copy in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: kept)]) }
        }
    }
}

struct ReviewStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("Needs a look").font(.title2.weight(.semibold))
                Text("Not sure about these. One click files them.").foregroundStyle(.secondary)
                Spacer()
                Button("See all \(library.reviewItems.count)") { model.route = .review }.buttonStyle(.link)
            }
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 14)], spacing: 14) {
                ForEach(library.reviewItems.prefix(3)) { item in ReviewCard(item: item) }
            }
        }
    }
}

struct ReviewCard: View {
    let item: RefItem
    var selected = false
    var onSelect: () -> Void = {}
    @Environment(LibraryStore.self) private var library

    var body: some View {
        HStack(spacing: 14) {
            Thumbnail(url: item.url, revision: library.revision(item.path)).frame(width: 96, height: 96).clipShape(RoundedRectangle(cornerRadius: 10))
            VStack(alignment: .leading, spacing: 8) {
                Text(guess).font(.callout).lineLimit(2)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), alignment: .leading, spacing: 6) {
                    ForEach(RefCategory.studyModes + [.skip]) { category in
                        Button { library.setCategory(category, for: item.path) } label: {
                            Text(category.short).lineLimit(1).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                        .tint(category == item.category ? category.tint : nil)
                    }
                }
                .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(selected ? Theme.accent : Color.secondary.opacity(0.25), lineWidth: selected ? 2.5 : 1))
        .overlay(alignment: .topLeading) {
            if selected {
                Image(systemName: "checkmark.circle.fill").font(.title3).symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Theme.accent).padding(6)
            }
        }
        // Clicks on the group buttons go to the buttons; anywhere else selects the card.
        .contentShape(RoundedRectangle(cornerRadius: 16))
        .onTapGesture { onSelect() }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var guess: String {
        let hint = item.tags.first { $0.hasSuffix("?") } ?? item.tags.first ?? ""
        return "Looks like \(item.category.title)" + (hint.isEmpty ? "" : " · \(hint)")
    }
}

struct ReviewView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var model
    @State private var selection: Set<String> = []
    @State private var anchor: String?

    var body: some View {
        let items = library.reviewItems
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack {
                    Text("These were hard to sort automatically. Confirm or change each one, or select several (⌘-click, ⇧-click, ⌘A) and move them together.")
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Select All") { selection = Set(items.map(\.path)) }.disabled(items.isEmpty)
                    Button { model.startQuickSort(library.reviewItems) } label: { Label("Quick Sort These", systemImage: "rectangle.stack.badge.person.crop") }
                        .buttonStyle(.borderedProminent).disabled(library.reviewItems.isEmpty)
                }
                if library.reviewItems.isEmpty {
                    EmptyState(symbol: "checkmark.circle", title: "All sorted", message: "New references that are hard to sort will wait here.")
                        .frame(minHeight: 360)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 400), spacing: 14)], spacing: 14) {
                        ForEach(items) { item in
                            ReviewCard(item: item, selected: selection.contains(item.path)) {
                                GridSelection.click(item, in: items, selection: &selection, anchor: &anchor)
                            }
                        }
                    }
                }
            }
            .padding(28)
        }
        .safeAreaInset(edge: .bottom) {
            if !selection.isEmpty { SelectionBar(selection: $selection, items: items) }
        }
        .background(SelectAllShortcut { selection = Set(items.map(\.path)) })
        // Sorted ones leave the list; drop them from the selection too.
        .onChange(of: items.map(\.path)) { _, paths in selection.formIntersection(paths) }
        .navigationTitle("Needs a Look")
    }
}
