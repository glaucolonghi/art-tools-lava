import SwiftUI

struct SessionView: View {
    @Environment(AppModel.self) private var model
    @Bindable var session: SessionState
    @State private var hudVisible = true

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()

            FullImage(url: session.current.url, grid: session.grid)
                .id(session.current.id)
                .scaleEffect(x: session.mirror ? -1 : 1, y: 1)
                .blur(radius: session.squint ? model.squintAmount : 0)
                .saturation(session.valueView ? 0 : 1)
                .animation(.easeInOut(duration: 0.2), value: session.squint)
                .animation(.easeInOut(duration: 0.2), value: session.valueView)
                .padding(.horizontal, 24).padding(.top, 70).padding(.bottom, 110)

            if session.plumb { PlumbLine(x: Binding(get: { model.plumbX }, set: { model.plumbX = $0 })) }

            VStack {
                topBar
                Spacer()
                hud
            }
            .padding(22)
            .opacity(hudVisible ? 1 : 0.0)
        }
        .preferredColorScheme(.dark)
        .onContinuousHover { phase in
            if case .active = phase { if !hudVisible { withAnimation { hudVisible = true } } }
        }
        .background(shortcuts)
    }

    private var topBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 10) {
                Image(systemName: session.current.category.symbol)
                Text(session.current.category.title).fontWeight(.semibold)
                Text("Reference \(session.index + 1) of \(session.refs.count)").foregroundStyle(.secondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .background(.ultraThinMaterial, in: Capsule())

            HStack(spacing: 5) {
                ForEach(0..<min(session.refs.count, 40), id: \.self) { i in
                    Capsule().fill(i < session.index ? Theme.hudAccent : i == session.index ? Color.white : Color.white.opacity(0.3))
                        .frame(width: i == session.index ? 20 : 7, height: 7)
                }
            }
            Spacer()
            Text(session.current.name).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            Button { model.endSession() } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 34, height: 34)
            }
            .buttonStyle(.plain).background(.ultraThinMaterial, in: Circle())
            .help("End session (Esc)")
        }
    }

    private var hud: some View {
        HStack(spacing: 8) {
            ZStack {
                Circle().stroke(Color.white.opacity(0.18), lineWidth: 4)
                Circle().trim(from: 0, to: session.progress).stroke(Theme.hudAccent, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                    .rotationEffect(.degrees(-90)).animation(.linear(duration: 1), value: session.progress)
            }
            .frame(width: 46, height: 46)
            Text(session.clock).font(.system(size: 30, weight: .semibold, design: .rounded)).monospacedDigit()
                .frame(minWidth: 96)

            roundButton(session.running ? "pause.fill" : "play.fill", filled: true, help: "Pause or resume (Space)") { session.toggle() }
            roundButton("forward.fill", help: "Next reference (→)") { session.next() }
            roundButton("plus", help: "Add one minute") { session.addTime(60) }

            Divider().frame(height: 30).padding(.horizontal, 4)
            toggle("Squint", "Q", $session.squint)
            if session.squint {
                HStack(spacing: 6) {
                    Image(systemName: "eye").font(.caption).foregroundStyle(.secondary)
                    Slider(value: Binding(get: { model.squintAmount }, set: { model.squintAmount = $0 }), in: 2...40)
                        .frame(width: 110).tint(Theme.hudAccent)
                    Image(systemName: "eye.slash").font(.caption).foregroundStyle(.secondary)
                }
                .help("How hard to squint")
                .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .leading)))
            }
            toggle("Value", "V", $session.valueView)
            toggle("Grid", "G", $session.grid)
            toggle("Mirror", "M", $session.mirror)
            toggle("Plumb", "L", $session.plumb)
        }
        .padding(8)
        .animation(.easeOut(duration: 0.15), value: session.squint)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
        .shadow(color: .black.opacity(0.4), radius: 20, y: 8)
    }

    private func roundButton(_ symbol: String, filled: Bool = false, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
        }
        .buttonStyle(.plain)
        .background(filled ? Color.white : Color.clear, in: Circle())
        .foregroundStyle(filled ? Color.black : Color.white)
        .help(help)
    }

    private func toggle(_ title: String, _ key: String, _ value: Binding<Bool>) -> some View {
        Button { value.wrappedValue.toggle() } label: {
            Text(title).fontWeight(.medium).padding(.horizontal, 12).frame(height: 36)
        }
        .buttonStyle(.plain)
        .background(value.wrappedValue ? Color.white : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .foregroundStyle(value.wrappedValue ? Color.black : Color.white)
        .help("\(title) (\(key))")
    }

    /// Invisible buttons that carry the keyboard shortcuts.
    private var shortcuts: some View {
        ZStack {
            Button("") { session.toggle() }.keyboardShortcut(.space, modifiers: [])
            Button("") { session.next() }.keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { session.previous() }.keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { session.squint.toggle() }.keyboardShortcut("q", modifiers: [])
            Button("") { session.valueView.toggle() }.keyboardShortcut("v", modifiers: [])
            Button("") { session.grid.toggle() }.keyboardShortcut("g", modifiers: [])
            Button("") { session.mirror.toggle() }.keyboardShortcut("m", modifiers: [])
            Button("") { session.plumb.toggle() }.keyboardShortcut("l", modifiers: [])
            Button("") { withAnimation { hudVisible.toggle() } }.keyboardShortcut("h", modifiers: [])
            Button("") { model.endSession() }.keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .disabled(model.studyItem != nil)
    }
}

/// A vertical plumb line you drag left and right across the reference. Never blurred or mirrored.
struct PlumbLine: View {
    @Binding var x: Double
    @State private var dragStart: Double?

    var body: some View {
        GeometryReader { geo in
            let px = x * geo.size.width
            ZStack(alignment: .top) {
                // White with a dark edge, so it reads on light and dark parts of the image.
                Rectangle().fill(.black.opacity(0.55)).frame(width: 3.5)
                Rectangle().fill(.white).frame(width: 1.5)
                Circle().fill(.white).frame(width: 14, height: 14)
                    .overlay(Circle().strokeBorder(.black.opacity(0.6), lineWidth: 1.5))
                    .padding(.top, 62)
                // Plumb bob at the bottom.
                VStack { Spacer(); Image(systemName: "triangle.fill").rotationEffect(.degrees(180)).font(.system(size: 13)).foregroundStyle(.white).shadow(color: .black.opacity(0.7), radius: 1).padding(.bottom, 100) }
            }
            .frame(width: 24)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .position(x: px, y: geo.size.height / 2)
            .gesture(
                DragGesture(coordinateSpace: .named("plumb"))
                    .onChanged { value in
                        if dragStart == nil { dragStart = x }
                        x = min(1, max(0, (dragStart ?? x) + value.translation.width / max(1, geo.size.width)))
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .onTapGesture(count: 2) { x = 0.5 }
            .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
            .help("Drag to move the plumb line, double-click to centre it (L to hide)")
        }
        .coordinateSpace(name: "plumb")
        .ignoresSafeArea()
    }
}
