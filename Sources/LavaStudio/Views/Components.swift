import SwiftUI
import AppKit

/// Loads a cached thumbnail off the main thread.
struct Thumbnail: View {
    let url: URL
    var contentMode: ContentMode = .fill
    /// Change to reload after the file is edited.
    var revision = 0
    @State private var image: NSImage?

    var body: some View {
        // The image sits in an overlay so it never sets the tile's size: the tile takes the space it
        // is offered, and a filling image is cropped to it instead of spilling over its neighbours.
        Rectangle()
            .fill(Color.secondary.opacity(0.12))
            .overlay {
                if let image {
                    Image(nsImage: image).resizable().aspectRatio(contentMode: contentMode)
                }
            }
            .clipped()
            .contentShape(Rectangle())
        .task(id: "\(url.path)#\(revision)") {
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let file = Thumbnails.ensure(for: target) else { return nil }
                return NSImage(contentsOf: file)
            }.value
            image = loaded
        }
    }
}

/// Loads a large version of a reference for full-screen viewing.
struct FullImage: View {
    let url: URL
    var grid = false
    var revision = 0
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .overlay { if grid { RuleOfThirds() } }
            } else {
                ProgressView().controlSize(.large).tint(.white)
            }
        }
        .task(id: "\(url.path)#\(revision)") {
            let target = url
            let loaded = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let cg = ImageLoader.cgImage(at: target, maxEdge: 3200) else { return nil }
                return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            }.value
            image = loaded
        }
    }
}

struct CategoryPill: View {
    let category: RefCategory
    var body: some View {
        Text(category.title)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(category.tint, in: RoundedRectangle(cornerRadius: 5))
            .foregroundStyle(.white)
    }
}

struct EmptyState: View {
    let symbol: String
    let title: String
    let message: String
    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 44, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.title2.weight(.semibold))
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(40)
    }
}

struct RuleOfThirds: View {
    var body: some View {
        GeometryReader { geo in
            Path { p in
                for i in 1...2 {
                    let x = geo.size.width * CGFloat(i) / 3, y = geo.size.height * CGFloat(i) / 3
                    p.move(to: CGPoint(x: x, y: 0)); p.addLine(to: CGPoint(x: x, y: geo.size.height))
                    p.move(to: CGPoint(x: 0, y: y)); p.addLine(to: CGPoint(x: geo.size.width, y: y))
                }
            }
            .stroke(Color.white.opacity(0.45), lineWidth: 1)
        }
        .allowsHitTesting(false)
    }
}
