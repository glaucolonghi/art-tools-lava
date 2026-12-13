import SwiftUI

struct LogView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var model

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 14) {
                    stat("\(library.streak)", "day streak")
                    stat("\(sessions.count)", sessions.count == 1 ? "session" : "sessions")
                    stat("\(sessions.reduce(0) { $0 + $1.allRefs.count })", "references")
                    stat(SessionState.format(sessions.reduce(0) { $0 + $1.seconds }), "time studied")
                }
                if sessions.isEmpty {
                    EmptyState(symbol: "calendar", title: "No sessions yet", message: "Timed sessions are logged here, with every reference you drew.")
                        .frame(minHeight: 320)
                } else {
                    ForEach(groupedDays, id: \.0) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            Text(group.0, style: .date).font(.headline)
                            ForEach(group.1) { entry in SessionLogRow(entry: entry) }
                        }
                    }
                }
                if !savedStudies.isEmpty {
                    DisclosureGroup("Saved studies (older) · \(savedStudies.count)") {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 14)], spacing: 14) {
                            ForEach(savedStudies) { entry in LogCard(entry: entry) }
                        }
                        .padding(.top, 10)
                    }
                    .font(.headline)
                }
            }
            .padding(28)
        }
        .navigationTitle("Log")
    }

    private var groupedDays: [(Date, [StudyLogEntry])] {
        let calendar = Calendar.current
        let groups = Dictionary(grouping: sessions) { calendar.startOfDay(for: $0.date) }
        return groups.keys.sorted(by: >).map { ($0, groups[$0]!.sorted { $0.date > $1.date }) }
    }

    private var sessions: [StudyLogEntry] { library.log.filter(\.isSession) }
    private var savedStudies: [StudyLogEntry] { library.log.filter { !$0.isSession } }

    private func stat(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.system(size: 28, weight: .semibold, design: .rounded)).monospacedDigit()
            Text(label).foregroundStyle(.secondary)
        }
        .padding(18).frame(minWidth: 170, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
    }
}

struct LogCard: View {
    let entry: StudyLogEntry
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                if entry.imageFile.isEmpty {
                    Thumbnail(url: URL(fileURLWithPath: entry.refPath))
                } else {
                    StudyLogImage(entry: entry)
                }
            }
            .aspectRatio(1, contentMode: .fit).clipped()
            VStack(alignment: .leading, spacing: 3) {
                HStack { CategoryPill(category: entry.category); Spacer(); Text(entry.date, style: .time).font(.caption).foregroundStyle(.secondary) }
                Text(entry.breakdown).font(.callout.weight(.medium))
                if entry.seconds > 0 { Text(SessionState.format(entry.seconds)).font(.caption).foregroundStyle(.secondary) }
            }
            .padding(10)
        }
        .background(Color(nsColor: .controlBackgroundColor))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contextMenu {
            if let item = library.items.first(where: { $0.path == entry.refPath }) {
                Button("Study the Reference Again") { model.openStudy(item) }
            }
            if !entry.imageFile.isEmpty {
                Button("Show Image in Finder") { NSWorkspace.shared.activateFileViewerSelecting([AppPaths.studies.appendingPathComponent(entry.imageFile)]) }
            }
            Button("Delete", role: .destructive) { library.deleteLog(entry) }
        }
    }
}

/// One timed session: its groups, time, and every reference shown.
struct SessionLogRow: View {
    let entry: StudyLogEntry
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var model
    @State private var viewing: ViewedPhoto?

    var body: some View {
        let refs = entry.allRefs
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(entry.groupsTitle).font(.title3.weight(.semibold))
                Text(entry.date, style: .time).foregroundStyle(.secondary)
                Spacer()
                Text(summary(refs)).foregroundStyle(.secondary).monospacedDigit()
                Menu {
                    Button("Add Photos…") { model.photoTarget = PhotoTarget(entryID: entry.id) }
                    Divider()
                    Button("Delete Session", role: .destructive) { library.deleteLog(entry) }
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            }
            ScrollView(.horizontal) {
                LazyHStack(spacing: 10) {
                    ForEach(Array(refs.enumerated()), id: \.offset) { _, ref in refTile(ref) }
                }
                .padding(.bottom, 6)
            }
            photoStrip
        }
        .padding(16)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 16))
        .contextMenu {
            Button("Add Photos…") { model.photoTarget = PhotoTarget(entryID: entry.id) }
            Button("Delete Session", role: .destructive) { library.deleteLog(entry) }
        }
        .sheet(item: $viewing) { PhotoViewer(url: $0.url) }
    }

    /// Photos of your work from this session, plus a tile to add more.
    private var photoStrip: some View {
        HStack(spacing: 10) {
            Text("Your work").font(.caption.weight(.semibold)).foregroundStyle(.secondary).frame(width: 64, alignment: .leading)
            ScrollView(.horizontal) {
                HStack(spacing: 10) {
                    ForEach(entry.photoNames, id: \.self) { name in
                        let url = AppPaths.photos.appendingPathComponent(name)
                        Button { viewing = ViewedPhoto(url: url) } label: {
                            Rectangle().fill(Color.secondary.opacity(0.12))
                                .overlay { Thumbnail(url: url) }
                                .frame(width: 90, height: 90).clipShape(RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                        .help("Click to view")
                        .contextMenu {
                            Button("View") { viewing = ViewedPhoto(url: url) }
                            Button("Remove Photo", role: .destructive) { library.removePhoto(name, from: entry.id) }
                        }
                    }
                    Button { model.photoTarget = PhotoTarget(entryID: entry.id) } label: {
                        RoundedRectangle(cornerRadius: 10).strokeBorder(Color.secondary.opacity(0.4), style: StrokeStyle(lineWidth: 1.2, dash: [5, 4]))
                            .overlay { Image(systemName: "plus").font(.title3).foregroundStyle(.secondary) }
                            .frame(width: 90, height: 90).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Add photos of your work")
                }
            }
        }
    }

    private func summary(_ refs: [LoggedRef]) -> String {
        var parts = ["\(refs.count) \(refs.count == 1 ? "reference" : "references")", SessionState.format(entry.seconds)]
        if let per = entry.secondsPerRef { parts.append("\(SessionState.format(per)) each") }
        return parts.joined(separator: " · ")
    }

    private func refTile(_ ref: LoggedRef) -> some View {
        let item = library.items.first { $0.path == ref.path }
        return Button {
            if let item { model.openStudy(item) }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                Rectangle().fill(Color.secondary.opacity(0.12))
                    .overlay { Thumbnail(url: ref.url) }
                    .frame(width: 120, height: 120).clipShape(RoundedRectangle(cornerRadius: 10))
                    .opacity(item == nil ? 0.4 : 1)
                HStack(spacing: 4) {
                    Circle().fill(ref.category.tint).frame(width: 7, height: 7)
                    Text(SessionState.format(ref.seconds)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(item == nil)
        .help(item == nil ? "\(ref.url.lastPathComponent) is no longer in the library"
                          : "\(ref.url.lastPathComponent) · \(ref.category.title) · \(SessionState.format(ref.seconds)) — click to analyze")
    }
}

struct ViewedPhoto: Identifiable { let url: URL; var id: URL { url } }
