import SwiftUI
import AppKit

/// Zoom shared by the Original and the breakdown panels, so they always show the same spot.
/// `center` is the image point (0...1) shown in the middle of the panel.
struct ImageZoom: Equatable {
    var scale: CGFloat = 1
    var center = CGPoint(x: 0.5, y: 0.5)

    static let range: ClosedRange<CGFloat> = 1...8

    var isFit: Bool { scale <= 1.001 }

    /// Where the image is drawn inside a panel of `view` size.
    func frame(image: CGSize, in view: CGSize) -> CGRect {
        let fit = min(view.width / max(1, image.width), view.height / max(1, image.height))
        let w = image.width * fit * scale, h = image.height * fit * scale
        let c = clampedCenter(w: w, h: h, view: view)
        return CGRect(x: view.width / 2 - c.x * w, y: view.height / 2 - c.y * h, width: w, height: h)
    }

    /// Keeps the image covering the panel when it is larger than it, centred when smaller.
    private func clampedCenter(w: CGFloat, h: CGFloat, view: CGSize) -> CGPoint {
        func clamp(_ v: CGFloat, _ size: CGFloat, _ span: CGFloat) -> CGFloat {
            guard size > span else { return 0.5 }
            let half = span / (2 * size)
            return min(max(v, half), 1 - half)
        }
        return CGPoint(x: clamp(center.x, w, view.width), y: clamp(center.y, h, view.height))
    }

    /// Zooms to `newScale`, keeping the image point under `location` where it is.
    mutating func zoom(to newScale: CGFloat, at location: CGPoint, image: CGSize, in view: CGSize) {
        let before = frame(image: image, in: view)
        let px = (location.x - before.minX) / max(1, before.width)
        let py = (location.y - before.minY) / max(1, before.height)
        scale = min(max(newScale, Self.range.lowerBound), Self.range.upperBound)
        let after = frame(image: image, in: view)
        center = CGPoint(x: px + (view.width / 2 - location.x) / max(1, after.width),
                         y: py + (view.height / 2 - location.y) / max(1, after.height))
        settle(image: image, in: view)
    }

    /// Moves the view by `delta` points, starting from `start` (a settled zoom).
    mutating func pan(from start: ImageZoom, by delta: CGSize, image: CGSize, in view: CGSize) {
        let f = start.frame(image: image, in: view)
        center = CGPoint(x: start.center.x - delta.width / max(1, f.width), y: start.center.y - delta.height / max(1, f.height))
        settle(image: image, in: view)
    }

    /// Stores the clamped centre so later pans start from what is on screen.
    mutating func settle(image: CGSize, in view: CGSize) {
        let f = frame(image: image, in: view)
        center = CGPoint(x: (view.width / 2 - f.minX) / max(1, f.width), y: (view.height / 2 - f.minY) / max(1, f.height))
        if isFit { center = CGPoint(x: 0.5, y: 0.5) }
    }

    mutating func step(_ factor: CGFloat) {
        scale = min(max(scale * factor, Self.range.lowerBound), Self.range.upperBound)
        if isFit { center = CGPoint(x: 0.5, y: 0.5) }
    }
}

/// An image that zooms (pinch, ⌘-scroll or mouse wheel) and pans (drag or two-finger scroll).
/// Several of these bound to the same `ImageZoom` move together.
struct ZoomableImage: View {
    let image: NSImage
    @Binding var zoom: ImageZoom
    /// Notan focus marker, in image coordinates (0...1).
    var focus: CGPoint? = nil
    /// Picked-color marker, in image coordinates (0...1).
    var marker: CGPoint? = nil
    /// Vertical plumb line at this image x (0...1); nil hides it.
    var plumb: Binding<Double>? = nil
    /// Shown mirrored left to right. Taps, drags and zoom still work in image coordinates.
    var mirrored = false
    var onTap: ((CGPoint) -> Void)? = nil

    @State private var dragStart: ImageZoom?
    @State private var plumbStart: Double?
    @State private var pinchStart: ImageZoom?
    @State private var scroll = ScrollCatcher()

    var body: some View {
        GeometryReader { geo in
            let view = geo.size
            let f = zoom.frame(image: image.size, in: view)
            let _ = scroll.update(image: image.size, view: view, zoom: $zoom, mirrored: mirrored)
            ZStack(alignment: .topLeading) {
                Image(nsImage: image).resizable().interpolation(zoom.scale > 3 ? .medium : .high)
                    .frame(width: f.width, height: f.height)
                    .offset(x: f.minX, y: f.minY)
                if let focus {
                    Circle().strokeBorder(Theme.hudAccent, lineWidth: 2.5).background(Circle().fill(Theme.hudAccent.opacity(0.25)))
                        .frame(width: 22, height: 22)
                        .offset(x: f.minX + focus.x * f.width - 11, y: f.minY + focus.y * f.height - 11)
                        .allowsHitTesting(false)
                }
                if let plumb {
                    let x = f.minX + plumb.wrappedValue * f.width
                    ZStack(alignment: .top) {
                        // White with a dark edge so it reads on any part of the image.
                        Rectangle().fill(.black.opacity(0.55)).frame(width: 3.5)
                        Rectangle().fill(.white).frame(width: 1.5)
                        Circle().fill(.white).frame(width: 14, height: 14)
                            .overlay(Circle().strokeBorder(.black.opacity(0.6), lineWidth: 1.5))
                            .padding(.top, 12)
                    }
                    .frame(width: 22, height: view.height)
                    .contentShape(Rectangle())
                    .offset(x: x - 11)
                    // Only the line itself drags; clicks elsewhere still pick colors.
                    .gesture(
                        DragGesture(minimumDistance: 1)
                            .onChanged { value in
                                if plumbStart == nil { plumbStart = plumb.wrappedValue }
                                plumb.wrappedValue = min(1, max(0, (plumbStart ?? 0.5) + value.translation.width / max(1, f.width)))
                            }
                            .onEnded { _ in plumbStart = nil }
                    )
                    .onTapGesture(count: 2) { plumb.wrappedValue = 0.5 }
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .help("Drag the plumb line, double-click to centre it")
                }
                if let marker {
                    ZStack {
                        Circle().strokeBorder(.black.opacity(0.6), lineWidth: 4)
                        Circle().strokeBorder(.white, lineWidth: 2)
                    }
                    .frame(width: 18, height: 18)
                    .offset(x: f.minX + marker.x * f.width - 9, y: f.minY + marker.y * f.height - 9)
                    .allowsHitTesting(false)
                }
            }
            .frame(width: view.width, height: view.height, alignment: .topLeading)
            .clipped()
            .contentShape(Rectangle())
            .onContinuousHover { phase in
                if case .active(let p) = phase { scroll.location = p } else { scroll.location = nil }
            }
            .gesture(
                DragGesture(minimumDistance: 4)
                    .onChanged { value in
                        guard !zoom.isFit else { return }
                        if dragStart == nil { dragStart = zoom }
                        zoom.pan(from: dragStart!, by: value.translation, image: image.size, in: view)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        if pinchStart == nil { pinchStart = zoom }
                        var z = pinchStart!
                        z.zoom(to: pinchStart!.scale * value.magnification, at: value.startLocation, image: image.size, in: view)
                        zoom = z
                    }
                    .onEnded { _ in pinchStart = nil }
            )
            .onTapGesture(coordinateSpace: .local) { location in
                guard let onTap else { return }
                let x = (location.x - f.minX) / max(1, f.width), y = (location.y - f.minY) / max(1, f.height)
                guard (0...1).contains(x), (0...1).contains(y) else { return }
                onTap(CGPoint(x: x, y: y))
            }
            // Mirrored last, so taps and drags above are read in the image's own (unmirrored) space.
            .scaleEffect(x: mirrored ? -1 : 1, y: 1)
        }
        .onAppear { scroll.start() }
        .onDisappear { scroll.stop() }
    }
}

/// Catches scroll-wheel events over one image: two-finger scroll pans, ⌘/⌥-scroll or a mouse wheel zooms.
@MainActor
final class ScrollCatcher {
    var location: CGPoint?
    private var image = CGSize(width: 1, height: 1)
    private var view = CGSize(width: 1, height: 1)
    private var zoom: Binding<ImageZoom>?
    private var mirrored = false
    private var monitor: Any?

    func update(image: CGSize, view: CGSize, zoom: Binding<ImageZoom>, mirrored: Bool) {
        self.image = image; self.view = view; self.zoom = zoom; self.mirrored = mirrored
    }

    func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            MainActor.assumeIsolated { self?.handle(event) ?? event }
        }
    }

    func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let location, let zoom else { return event }
        var z = zoom.wrappedValue
        let wantsZoom = !event.hasPreciseScrollingDeltas || event.modifierFlags.contains(.command) || event.modifierFlags.contains(.option)
        if wantsZoom {
            let dy = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
            guard dy != 0 else { return nil }
            z.zoom(to: z.scale * exp(dy), at: location, image: image, in: view)
        } else {
            guard !z.isFit else { return event }
            z.settle(image: image, in: view)
            let start = z
            z.pan(from: start, by: CGSize(width: mirrored ? -event.scrollingDeltaX : event.scrollingDeltaX, height: event.scrollingDeltaY), image: image, in: view)
        }
        zoom.wrappedValue = z
        return nil
    }
}
