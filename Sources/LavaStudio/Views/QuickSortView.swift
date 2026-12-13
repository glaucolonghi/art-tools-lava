import SwiftUI

/// Full-window manual sorting: one image at a time, number keys file it.
struct QuickSortView: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library
    let paths: [String]
    @State private var index = 0
    @State private var sorted = 0
    @State private var rotating = false
    @State private var error: String?

    private var item: RefItem? {
        guard index < paths.count else { return nil }
        return library.items.first { $0.path == paths[index] }
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let item {
                FullImage(url: item.url, revision: library.revision(item.path))
                    .id("\(item.id)#\(library.revision(item.path))")
                    .padding(.horizontal, 30).padding(.top, 74).padding(.bottom, 130)
                VStack {
                    top(item)
                    Spacer()
                    bar(item)
                }
                .padding(22)
            } else {
                VStack(spacing: 14) {
                    Image(systemName: "checkmark.circle").font(.system(size: 54, weight: .light))
                    Text("All done").font(.title.weight(.semibold))
                    Text("You sorted \(sorted) of \(paths.count) references.").foregroundStyle(.secondary)
                    Button("Close") { model.quickSort = nil }.buttonStyle(.borderedProminent)
                }
            }
        }
        .preferredColorScheme(.dark)
        .background(shortcuts)
    }

    private func top(_ item: RefItem) -> some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Text("Quick Sort").fontWeight(.semibold)
                Text("\(index + 1) of \(paths.count)").foregroundStyle(.secondary).monospacedDigit()
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())
            ProgressView(value: Double(index), total: Double(max(1, paths.count))).frame(width: 200).tint(Theme.hudAccent)
            Spacer()
            if let error { Text(error).foregroundStyle(.orange).lineLimit(1) }
            Text(item.name).foregroundStyle(.secondary).lineLimit(1)
            HStack(spacing: 2) {
                Button { rotate(item, clockwise: false) } label: { Image(systemName: "rotate.left").frame(width: 30, height: 26) }
                    .help("Rotate left ([)")
                Button { rotate(item, clockwise: true) } label: { Image(systemName: "rotate.right").frame(width: 30, height: 26) }
                    .help("Rotate right (]) · saves to the original file")
            }
            .buttonStyle(.plain).disabled(rotating)
            .background(.ultraThinMaterial, in: Capsule())
            Button("Done") { model.quickSort = nil }.buttonStyle(.bordered).help("Close (Esc)")
        }
    }

    private func bar(_ item: RefItem) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 8) {
                if item.category != .pending {
                    Text("Guess:").foregroundStyle(.secondary)
                    CategoryPill(category: item.category)
                    if !item.tags.isEmpty { Text(item.tags.joined(separator: " · ")).foregroundStyle(.secondary) }
                } else {
                    Text("Not sorted yet").foregroundStyle(.secondary)
                }
            }
            .font(.callout)
            HStack(spacing: 8) {
                Button { back() } label: { Image(systemName: "arrow.left").frame(width: 40, height: 44) }
                    .buttonStyle(.plain).background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    .disabled(index == 0).help("Back (←)")
                ForEach(RefCategory.studyModes + [.skip]) { category in
                    Button { file(item, as: category) } label: {
                        HStack(spacing: 8) {
                            Text(String(category.key ?? " ")).font(.caption.weight(.bold)).frame(width: 20, height: 20)
                                .background(Color.white.opacity(0.15), in: RoundedRectangle(cornerRadius: 5))
                            Text(category.short).fontWeight(.medium)
                        }
                        .padding(.horizontal, 12).frame(height: 44)
                        .background(item.category == category ? category.tint : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
                Button { file(item, as: item.category) } label: {
                    Label("Keep guess", systemImage: "arrow.right").padding(.horizontal, 14).frame(height: 44)
                }
                .buttonStyle(.plain)
                .background(Theme.hudAccent, in: RoundedRectangle(cornerRadius: 12))
                .foregroundStyle(Color(red: 0.11, green: 0.07, blue: 0.03))
                .disabled(item.category == .pending)
                .help("Keep the guess and go on (→ or Return)")
            }
            .padding(8)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        }
    }

    private func file(_ item: RefItem, as category: RefCategory) {
        guard category != .pending else { return }
        library.setCategory(category, for: item.path)
        sorted += 1
        index += 1
    }

    private func back() { if index > 0 { index -= 1 } }

    private func rotate(_ item: RefItem, clockwise: Bool) {
        guard !rotating else { return }
        rotating = true
        Task {
            error = await library.rotate(item.path, clockwise: clockwise)
            rotating = false
        }
    }

    private var shortcuts: some View {
        ZStack {
            ForEach(RefCategory.studyModes + [.skip]) { category in
                if let key = category.key {
                    Button("") { if let item { file(item, as: category) } }.keyboardShortcut(KeyEquivalent(key), modifiers: [])
                }
            }
            Button("") { if let item { file(item, as: item.category) } }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { if let item { file(item, as: item.category) } }.keyboardShortcut(.return, modifiers: [])
            Button("") { back() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { if let item { rotate(item, clockwise: false) } }.keyboardShortcut("[", modifiers: [])
            Button("") { if let item { rotate(item, clockwise: true) } }.keyboardShortcut("]", modifiers: [])
            Button("") { model.quickSort = nil }.keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
    }
}
