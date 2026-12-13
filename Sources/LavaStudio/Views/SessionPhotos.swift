import SwiftUI
import AppKit
import UniformTypeIdentifiers

/// Which entry the add-photos sheet is for; `summary` when it opens at the end of a session.
struct PhotoTarget: Identifiable, Hashable {
    let entryID: UUID
    var summary = false
    var id: UUID { entryID }
}

/// End-of-session summary, or "Add Photos…" for a logged session.
struct AddPhotosSheet: View {
    let target: PhotoTarget
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var pending: [URL] = []
    @State private var dropTargeted = false

    var body: some View {
        let entry = library.log.first { $0.id == target.entryID }
        VStack(alignment: .leading, spacing: 18) {
            if let entry {
                VStack(alignment: .leading, spacing: 4) {
                    Text(target.summary ? "Session done" : "Add photos").font(.title.weight(.bold))
                    Text("\(entry.groupsTitle) · \(entry.allRefs.count) \(entry.allRefs.count == 1 ? "reference" : "references") · \(SessionState.format(entry.seconds))")
                        .foregroundStyle(.secondary)
                }
                if target.summary {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(Array(entry.allRefs.enumerated()), id: \.offset) { _, ref in
                                VStack(alignment: .leading, spacing: 3) {
                                    Rectangle().fill(Color.secondary.opacity(0.12)).overlay { Thumbnail(url: ref.url) }
                                        .frame(width: 84, height: 84).clipShape(RoundedRectangle(cornerRadius: 8))
                                    Text(SessionState.format(ref.seconds)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                                }
                                .help(ref.url.lastPathComponent)
                            }
                        }
                    }
                }
                dropArea
            } else {
                Text("This session is no longer in the Log.").foregroundStyle(.secondary)
            }
            HStack {
                if let error = library.lastError, !error.isEmpty { Text(error).font(.caption).foregroundStyle(.red).lineLimit(2) }
                Spacer()
                Button(target.summary ? "Skip Photos" : "Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(target.summary ? "Save to Log" : "Add \(pending.count) \(pending.count == 1 ? "Photo" : "Photos")") {
                    if !pending.isEmpty { library.addPhotos(pending, to: target.entryID) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(entry == nil || (!target.summary && pending.isEmpty))
            }
        }
        .padding(24)
        .frame(width: 640)
    }

    private var dropArea: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Add photos of your work").font(.headline)
            if pending.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "photo.on.rectangle.angled").font(.system(size: 30)).foregroundStyle(.secondary)
                    Text("Drop photos here").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 130)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 10) {
                        ForEach(pending, id: \.self) { url in
                            Rectangle().fill(Color.secondary.opacity(0.12))
                                .overlay { if let image = NSImage(contentsOf: url) { Image(nsImage: image).resizable().aspectRatio(contentMode: .fill) } }
                                .frame(width: 120, height: 120).clipShape(RoundedRectangle(cornerRadius: 10))
                                .overlay(alignment: .topTrailing) {
                                    Button { pending.removeAll { $0 == url } } label: {
                                        Image(systemName: "xmark.circle.fill").font(.title3).symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, .black.opacity(0.6))
                                    }
                                    .buttonStyle(.plain).padding(5).help("Remove")
                                }
                        }
                    }
                }
                .frame(minHeight: 130)
            }
            HStack(spacing: 10) {
                Button { choose() } label: { Label("Choose…", systemImage: "folder") }
                ContinuityCameraButton { pending.append($0) }.fixedSize()
                Spacer()
                Text("LAVA keeps its own copies; your files stay as they are.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(dropTargeted ? Theme.accent.opacity(0.12) : Color.secondary.opacity(0.06)))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(dropTargeted ? Theme.accent : Color.secondary.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [6, 4])))
        .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted) { providers in
            PhotoDrop.load(providers) { pending.append($0) }
            return true
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.image]
        panel.message = "Choose photos of your work"
        if panel.runModal() == .OK { pending.append(contentsOf: panel.urls) }
    }
}

enum PhotoDrop {
    /// Dropped files are used where they are; dropped image data goes to a temporary file first.
    static func load(_ providers: [NSItemProvider], add: @escaping @MainActor (URL) -> Void) {
        for provider in providers {
            if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, (UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false) else { return }
                    Task { @MainActor in add(url) }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                    guard let data, let url = PhotoImporter.temporaryFile(for: data, type: .png) else { return }
                    Task { @MainActor in add(url) }
                }
            }
        }
    }
}

/// "Take Photo with iPhone": AppKit's Continuity Camera, which fills a menu item with nearby iPhones and iPads.
struct ContinuityCameraButton: NSViewRepresentable {
    var onPhoto: (URL) -> Void
    func makeNSView(context: Context) -> CaptureButton {
        let button = CaptureButton()
        button.onPhoto = onPhoto
        return button
    }
    func updateNSView(_ button: CaptureButton, context: Context) { button.onPhoto = onPhoto }
}

final class CaptureButton: NSButton, NSServicesMenuRequestor {
    var onPhoto: ((URL) -> Void)?

    init() {
        super.init(frame: .zero)
        title = "Take Photo with iPhone"
        image = NSImage(systemSymbolName: "iphone", accessibilityDescription: nil)
        imagePosition = .imageLeading
        bezelStyle = .rounded
        target = self
        action = #selector(showMenu)
    }
    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }

    @objc private func showMenu() {
        window?.makeFirstResponder(self)
        let menu = NSMenu()
        let item = NSMenuItem(title: "Import from iPhone or iPad", action: nil, keyEquivalent: "")
        item.identifier = NSMenuItem.importFromDeviceIdentifier
        menu.addItem(item)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: bounds.height + 4), in: self)
    }

    override func validRequestor(forSendType sendType: NSPasteboard.PasteboardType?, returnType: NSPasteboard.PasteboardType?) -> Any? {
        if sendType == nil, let returnType, NSImage.imageTypes.contains(returnType.rawValue) { return self }
        return super.validRequestor(forSendType: sendType, returnType: returnType)
    }

    func readSelection(from pasteboard: NSPasteboard) -> Bool {
        for type in [UTType.jpeg, .heic, .png, .tiff] {
            if let data = pasteboard.data(forType: NSPasteboard.PasteboardType(type.identifier)),
               let url = PhotoImporter.temporaryFile(for: data, type: type) {
                onPhoto?(url)
                return true
            }
        }
        return false
    }

    func writeSelection(to pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool { false }
}

/// A photo of your work, shown large. Esc closes.
struct PhotoViewer: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        ZStack(alignment: .topTrailing) {
            Color.black
            if let image = NSImage(contentsOf: url) {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fit).padding(12)
            }
            Button("Done") { dismiss() }.keyboardShortcut(.cancelAction).padding(14)
        }
        .frame(minWidth: 900, minHeight: 680)
    }
}
