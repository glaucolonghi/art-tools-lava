import SwiftUI
import AppKit

struct ArtistsView: View {
    @Environment(ArtistStore.self) private var store
    @State private var search = ""
    @State private var tagFilter: String?
    @State private var editing: Artist?
    @State private var showing: Artist?

    private var shown: [Artist] {
        store.artists
            .filter { tagFilter == nil || $0.tags.contains(tagFilter!) }
            .filter { search.isEmpty || $0.name.localizedCaseInsensitiveContains(search) || $0.tags.contains { $0.localizedCaseInsensitiveContains(search) } || $0.note.localizedCaseInsensitiveContains(search) }
            .sorted { $0.favorite != $1.favorite ? $0.favorite : $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Artists I Admire").font(.system(size: 32, weight: .bold)).tracking(-0.6)
                    Text("Names, what you love about them, and a folder of their work if you keep one.").foregroundStyle(.secondary)
                }
                if !store.allTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            chip("All", selected: tagFilter == nil) { tagFilter = nil }
                            ForEach(store.allTags, id: \.self) { tag in
                                chip(tag, selected: tagFilter == tag) { tagFilter = tagFilter == tag ? nil : tag }
                            }
                        }
                    }
                }
                if store.artists.isEmpty {
                    EmptyState(symbol: "person.2.crop.square.stack", title: "Start your catalog",
                               message: "Add the artists you keep coming back to. A name and a few tags is enough to start.")
                        .frame(minHeight: 300)
                    Button { editing = Artist(name: "") } label: { Label("Add an Artist", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).frame(maxWidth: .infinity)
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 14)], spacing: 14) {
                        ForEach(shown) { artist in
                            ArtistCard(artist: artist)
                                .onTapGesture { showing = artist }
                                .contextMenu {
                                    Button("Edit…") { editing = artist }
                                    Button(artist.favorite ? "Remove Star" : "Star") { store.toggleFavorite(artist) }
                                    if let url = artist.folderURL { Button("Show Folder in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                                    Divider()
                                    Button("Delete", role: .destructive) { store.delete(artist) }
                                }
                        }
                    }
                }
            }
            .padding(32)
        }
        .searchable(text: $search, placement: .toolbar, prompt: "Search artists or tags")
        .navigationTitle("Artists")
        .toolbar {
            Button { editing = Artist(name: "") } label: { Label("Add Artist", systemImage: "plus") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        }
        .sheet(item: $editing) { artist in ArtistEditor(artist: artist) }
        .sheet(item: $showing) { artist in ArtistDetail(artistID: artist.id) { showing = nil; editing = $0 } }
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.callout.weight(.medium)).padding(.horizontal, 12).padding(.vertical, 6)
                .background(selected ? Color.primary : Color.secondary.opacity(0.12), in: Capsule())
                .foregroundStyle(selected ? Color(nsColor: .windowBackgroundColor) : .primary)
        }
        .buttonStyle(.plain)
    }
}

struct ArtistCard: View {
    let artist: Artist
    @State private var cover: URL?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if let cover {
                    Thumbnail(url: cover)
                } else {
                    Rectangle().fill(LinearGradient(colors: [Theme.accent.opacity(0.18), Theme.accent.opacity(0.06)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Text(artist.initials).font(.system(size: 40, weight: .semibold, design: .serif)).foregroundStyle(Theme.accent)
                }
            }
            .frame(height: 150).clipped()
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(artist.name).font(.headline).lineLimit(1)
                    Spacer()
                    if artist.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                }
                if !artist.tags.isEmpty {
                    Text(artist.tags.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                }
                if !artist.note.isEmpty {
                    Text(artist.note).font(.callout).lineLimit(2).foregroundStyle(.primary.opacity(0.85))
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator.opacity(0.5)))
        .contentShape(RoundedRectangle(cornerRadius: 14))
        .task(id: artist.folderPath) {
            guard let folder = artist.folderURL else { cover = nil; return }
            cover = await Task.detached(priority: .utility) { ArtistStore.works(in: folder).first }.value
        }
    }
}

struct ArtistEditor: View {
    @Environment(ArtistStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State var artist: Artist
    @State private var tagText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(store.artists.contains { $0.id == artist.id } ? "Edit Artist" : "New Artist").font(.title2.weight(.semibold))
            TextField("Name", text: $artist.name).textFieldStyle(.roundedBorder).font(.title3)

            VStack(alignment: .leading, spacing: 8) {
                Text("Tags").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                FlowTags(tags: artist.tags) { tag in artist.tags.removeAll { $0 == tag } }
                HStack {
                    TextField("Add a tag and press Return", text: $tagText).textFieldStyle(.roundedBorder).onSubmit(addTag)
                    Button("Add", action: addTag).disabled(tagText.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                let suggestions = (store.allTags + ArtistStore.suggestedTags).reduce(into: [String]()) { if !$0.contains($1) && !artist.tags.contains($1) { $0.append($1) } }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(suggestions.prefix(16), id: \.self) { tag in
                            Button("+ \(tag)") { artist.tags.append(tag) }.buttonStyle(.bordered).controlSize(.small)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("What I admire").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                TextEditor(text: $artist.note).font(.body).frame(height: 90)
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.separator))
            }

            HStack {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(artist.folderPath.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "No folder of their work").foregroundStyle(artist.folderPath == nil ? .secondary : .primary)
                Spacer()
                if artist.folderPath != nil { Button("Remove") { artist.folderPath = nil } }
                Button("Choose Folder…", action: chooseFolder)
            }

            HStack {
                Toggle("Star", isOn: $artist.favorite)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { addTag(); store.save(artist); dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(artist.name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(24)
        .frame(width: 520)
    }

    private func addTag() {
        let tag = tagText.trimmingCharacters(in: .whitespaces)
        guard !tag.isEmpty else { return }
        if !artist.tags.contains(tag) { artist.tags.append(tag) }
        tagText = ""
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Choose"
        panel.message = "Choose a folder with \(artist.name.isEmpty ? "this artist" : artist.name)'s work."
        if panel.runModal() == .OK, let url = panel.url { artist.folderPath = url.path }
    }
}

struct FlowTags: View {
    let tags: [String]
    let remove: (String) -> Void
    var body: some View {
        if tags.isEmpty {
            Text("No tags yet").font(.callout).foregroundStyle(.tertiary)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        HStack(spacing: 4) {
                            Text(tag)
                            Button { remove(tag) } label: { Image(systemName: "xmark").font(.caption2.weight(.bold)) }.buttonStyle(.plain)
                        }
                        .font(.callout).padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.accent.opacity(0.15), in: Capsule())
                    }
                }
            }
        }
    }
}

struct ArtistDetail: View {
    let artistID: UUID
    let onEdit: (Artist) -> Void
    @Environment(ArtistStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var works: [URL] = []

    var body: some View {
        if let artist = store.artists.first(where: { $0.id == artistID }) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text(artist.name).font(.system(size: 28, weight: .bold))
                    if artist.favorite { Image(systemName: "star.fill").foregroundStyle(.yellow) }
                    Spacer()
                    Button("Edit") { onEdit(artist) }
                    Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
                }
                if !artist.tags.isEmpty { Text(artist.tags.joined(separator: " · ")).foregroundStyle(.secondary) }
                if !artist.note.isEmpty { Text(artist.note).fixedSize(horizontal: false, vertical: true) }
                Divider()
                if artist.folderURL == nil {
                    Text("Link a folder of their work in Edit to see a gallery here.").foregroundStyle(.secondary)
                } else if works.isEmpty {
                    Text("No images in that folder yet.").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 10)], spacing: 10) {
                            ForEach(works, id: \.self) { url in
                                Thumbnail(url: url).aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 8))
                                    .onTapGesture(count: 2) { NSWorkspace.shared.open(url) }
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(width: 760, height: 600)
            .task(id: artist.folderPath) {
                guard let folder = artist.folderURL else { works = []; return }
                works = await Task.detached(priority: .userInitiated) { ArtistStore.works(in: folder) }.value
            }
        }
    }
}
