import SwiftUI

struct ModesView: View {
    @Environment(AppModel.self) private var model
    @Environment(LibraryStore.self) private var library

    private let times: [(String, Int)] = [("30 s", 30), ("1 m", 60), ("2 m", 120), ("5 m", 300), ("10 m", 600), ("20 m", 1200), ("30 m", 1800), ("1 h", 3600)]

    var body: some View {
        @Bindable var model = model
        ScrollView {
            VStack(alignment: .leading, spacing: 30) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("What are we studying today?").font(.system(size: 38, weight: .bold)).tracking(-0.8)
                    Text("Pick one or more groups. The timer pulls references from your library, already sorted for you.")
                        .font(.title3).foregroundStyle(.secondary)
                }

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 5), spacing: 16) {
                    ForEach(RefCategory.studyModes) { category in
                        ModeCard(category: category, selected: model.modes.contains(category), count: library.count(category),
                                 sample: library.items(in: category).first) { model.toggleMode(category) }
                    }
                }

                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .bottom, spacing: 36) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("Time per reference").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            Picker("Time per reference", selection: $model.secondsPerRef) {
                                ForEach(times, id: \.1) { Text($0.0).tag($0.1) }
                            }
                            .pickerStyle(.segmented).labelsHidden().frame(width: 460)
                        }
                        VStack(alignment: .leading, spacing: 8) {
                            Text("References").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                            Stepper(value: $model.refCount, in: 1...100) {
                                Text("\(model.refCount)").font(.title3.weight(.semibold)).monospacedDigit().frame(minWidth: 34)
                            }
                        }
                        Spacer()
                        let available = model.modePool.count
                        Button {
                            model.startSession()
                        } label: {
                            Label("Start · \(model.refCount) × \(label(for: model.secondsPerRef))", systemImage: "play.fill")
                                .font(.headline).padding(.horizontal, 14).padding(.vertical, 6)
                        }
                        .buttonStyle(.borderedProminent).controlSize(.large).clipShape(Capsule())
                        .keyboardShortcut(.return, modifiers: [])
                        .disabled(available == 0)
                        .help(available == 0 ? "No \(model.modesTitle.lowercased()) references yet. Link a folder or drop images in the Library." : "Start (Return)")
                    }
                    HStack(spacing: 8) {
                        Toggle("Open sessions in full screen", isOn: $model.fullScreenSessions).toggleStyle(.checkbox)
                        Spacer()
                        Text("\(model.modesTitle) · \(model.modePool.count) references · \(totalLabel)")
                            .foregroundStyle(.secondary)
                    }
                    .font(.callout)
                }
                .padding(24)
                .background(.background, in: RoundedRectangle(cornerRadius: 18))
                .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(.separator.opacity(0.6)))

                RecentStudies()
            }
            .padding(36)
            .frame(maxWidth: 1320)
            .frame(maxWidth: .infinity)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .navigationTitle("Study")
    }

    private var totalLabel: String {
        let total = model.secondsPerRef * model.refCount
        return total >= 3600 ? String(format: "%.1f h total", Double(total) / 3600) : "\(max(1, total / 60)) min total"
    }

    private func label(for seconds: Int) -> String { times.first { $0.1 == seconds }?.0 ?? SessionState.format(seconds) }
}

struct ModeCard: View {
    let category: RefCategory
    let selected: Bool
    let count: Int
    let sample: RefItem?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack {
                    if let sample {
                        Thumbnail(url: sample.url)
                    } else {
                        Rectangle().fill(category.tint.opacity(0.12))
                        Image(systemName: category.symbol).font(.system(size: 54, weight: .light)).foregroundStyle(category.tint)
                    }
                }
                .aspectRatio(4 / 3, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 14))
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(category.title).font(.title3.weight(.semibold)).tracking(-0.3).lineLimit(1).minimumScaleFactor(0.8)
                        Text("\(count) references").font(.callout).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                        .font(.title2).foregroundStyle(selected ? Theme.accent : Color.secondary.opacity(0.5))
                }
                .padding(.horizontal, 6).padding(.top, 14).padding(.bottom, 4)
            }
            .padding(10)
            .background(.background, in: RoundedRectangle(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(selected ? Theme.accent : Color.secondary.opacity(0.2), lineWidth: selected ? 2.5 : 1))
            .shadow(color: .black.opacity(selected ? 0.12 : 0.04), radius: selected ? 14 : 3, y: selected ? 8 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 22))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct RecentStudies: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppModel.self) private var model

    var body: some View {
        let sessions = library.log.filter(\.isSession).prefix(3)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text("Recent sessions").font(.title2.weight(.semibold))
                if library.streak > 0 { Text("\(library.streak)-day streak").foregroundStyle(.secondary) }
                Spacer()
                Button("Open Log") { model.route = .log }.buttonStyle(.link)
            }
            if sessions.isEmpty {
                Text("Finished sessions show up here, with every reference you drew.").foregroundStyle(.secondary)
            } else {
                ForEach(Array(sessions)) { SessionLogRow(entry: $0) }
            }
        }
    }
}

struct StudyLogImage: View {
    let entry: StudyLogEntry
    var body: some View {
        Rectangle().fill(Color.secondary.opacity(0.12))
            .overlay {
                if let image = NSImage(contentsOf: AppPaths.studies.appendingPathComponent(entry.imageFile)) {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                }
            }
            .clipped()
    }
}
