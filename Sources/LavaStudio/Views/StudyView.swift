import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct StudyView: View {
    @Environment(AppModel.self) private var app
    @Environment(LibraryStore.self) private var library
    @State private var model: StudyModel
    @State private var showPaints = false
    @State private var zoom = ImageZoom()
    @State private var rotating = false

    init(item: RefItem) { _model = State(initialValue: StudyModel(item: item)) }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.4)
            HStack(spacing: 0) {
                sidebar
                Divider().opacity(0.4)
                canvas
                Divider().opacity(0.4)
                inspector
            }
        }
        .background(Theme.studyBackground)
        .preferredColorScheme(.dark)
        .task {
            model.ownedPaints = { [library] in library.ownedPaints }
            await model.load()
        }
        .sheet(isPresented: $showPaints, onDismiss: { model.paintsChanged() }) { PaintPicker() }
    }

    // MARK: Header

    private var header: some View {
        @Bindable var model = model
        return HStack(spacing: 14) {
            Button { app.closeStudy() } label: {
                Label(app.session != nil ? "Session" : "Back", systemImage: "chevron.left").fontWeight(.medium)
            }
            .buttonStyle(.plain).foregroundStyle(Theme.hudAccent)
            .keyboardShortcut(.escape, modifiers: [])
            .help("Back (Esc)")

            CategoryPill(category: model.item.category)
            Text(model.item.name).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle).layoutPriority(-1)
            Spacer()
            Picker("Compare", selection: $model.compare) {
                ForEach(CompareMode.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 250).fixedSize()
            // Labels when there is room, icons only in a narrow window.
            ViewThatFits(in: .horizontal) {
                viewToggles(labels: true)
                viewToggles(labels: false)
            }
            HStack(spacing: 2) {
                Button { rotate(clockwise: false) } label: { Image(systemName: "rotate.left").frame(width: 26, height: 24) }
                    .keyboardShortcut("[", modifiers: [.command]).help("Rotate left (⌘[) · saves to the original file")
                Button { rotate(clockwise: true) } label: { Image(systemName: "rotate.right").frame(width: 26, height: 24) }
                    .keyboardShortcut("]", modifiers: [.command]).help("Rotate right (⌘]) · saves to the original file")
            }
            .buttonStyle(.borderless).disabled(rotating || model.original == nil)
            Spacer()
            if model.busy || rotating || model.paintBusy { ProgressView().controlSize(.small) }
            Button { export() } label: { Label("Export…", systemImage: "square.and.arrow.up") }
                .keyboardShortcut("e", modifiers: [.command])
                .disabled(model.displayed == nil).help("Save a PNG of the breakdown (⌘E)").fixedSize()
        }
        .padding(.horizontal, 18)
        .frame(height: 54)
        .background(Theme.panel.opacity(0.6))
    }

    // MARK: Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("BREAKDOWNS").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 10).padding(.bottom, 4)
            ForEach(Array(BreakdownKind.allCases.enumerated()), id: \.element) { index, kind in
                Button { model.kind = kind } label: {
                    HStack(spacing: 10) {
                        Image(systemName: kind.symbol).frame(width: 20)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(kind.title).fontWeight(.medium)
                            Text(kind.subtitle).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("⌘\(index + 1)").font(.caption2).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 10).frame(height: 50)
                    .background(model.kind == kind ? Color.white.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 10))
                    .contentShape(RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [.command])
            }
            Spacer()
        }
        .padding(12)
        .frame(width: 220)
    }

    // MARK: Canvas

    private var canvas: some View {
        GeometryReader { _ in
            HStack(spacing: 14) {
                if model.compare != .study {
                    panel(label: "Original") {
                        if let original = model.original { ZoomableImage(image: original, zoom: $zoom, marker: model.picked?.point, plumb: model.plumb ? $model.plumbX : nil, mirrored: model.flipped) { model.pick(at: $0, fromOriginal: true) }.grayscale(model.grayscale ? 1 : 0) }
                    }
                }
                if model.compare != .original {
                    panel(label: model.paintView ? "\(model.kind.title) · in paint" : model.kind.title) {
                        if let image = model.displayed?.nsImage {
                            ZoomableImage(image: image, zoom: $zoom,
                                          focus: model.kind == .notan && model.notan.design != .faithful ? model.notan.focus : nil,
                                          marker: model.picked?.point,
                                          plumb: model.plumb ? $model.plumbX : nil,
                                          mirrored: model.flipped) { point in
                                // A notan redesign uses the click for its focal shape; everywhere else a click picks a color.
                                if model.kind == .notan && model.notan.design != .faithful { model.notan.focus = point }
                                else { model.pick(at: point, fromOriginal: false) }
                            }
                            .grayscale(model.grayscale ? 1 : 0)
                        } else if let error = model.loadError {
                            Text(error).foregroundStyle(.secondary)
                        } else {
                            ProgressView()
                        }
                    }
                }
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) { zoomBar }
    }

    private var zoomBar: some View {
        HStack(spacing: 4) {
            Button { zoom.step(1 / 1.5) } label: { Image(systemName: "minus.magnifyingglass").frame(width: 26, height: 24) }
                .keyboardShortcut("-", modifiers: [.command]).help("Zoom out (⌘-)").disabled(zoom.isFit)
            Button { zoom = ImageZoom() } label: { Text("\(Int((zoom.scale * 100).rounded()))%").monospacedDigit().frame(width: 48, height: 24) }
                .keyboardShortcut("0", modifiers: [.command]).help("Fit (⌘0)")
            Button { zoom.step(1.5) } label: { Image(systemName: "plus.magnifyingglass").frame(width: 26, height: 24) }
                .keyboardShortcut("=", modifiers: [.command]).help("Zoom in (⌘+)").disabled(zoom.scale >= ImageZoom.range.upperBound)
            Text(zoom.isFit ? "Click to pick a color · pinch or ⌘-scroll to zoom" : "Click to pick a color · drag or scroll to move")
                .font(.caption).foregroundStyle(.secondary).padding(.leading, 6).padding(.trailing, 4)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.ultraThinMaterial, in: Capsule())
        .padding(.bottom, 26)
    }

    private func panel<Content: View>(label: String, @ViewBuilder content: () -> Content) -> some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14).fill(Theme.panel)
            content().frame(maxWidth: .infinity, maxHeight: .infinity).padding(10)
            Text(label).font(.caption.weight(.medium))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 7))
                .padding(12)
        }
    }

    // MARK: Inspector

    private var inspector: some View {
        @Bindable var model = model
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if let picked = model.picked { pickedCard(picked) }
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.kind.title).font(.title2.weight(.semibold))
                    Text(model.kind.help).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                switch model.kind {
                case .notan: notanControls
                case .values: valueControls
                case .simplify: simplifyControls
                }
                Divider().opacity(0.4)
                HStack {
                    Image(systemName: "paintpalette").foregroundStyle(.secondary)
                    Text("Mixes use \(library.ownedPaints.count) of your paints").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("Edit Paints…") { showPaints = true }
                }
                .help("Picked colors and the Paint view mix from these paints")
            }
            .padding(20)
        }
        .frame(width: 330)
        .background(Theme.panel.opacity(0.5))
    }

    private func pickedCard(_ c: StudyModel.PickedColor) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Picked color").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                Text("· \(c.from)").font(.caption).foregroundStyle(.tertiary)
                Spacer()
                Button { model.clearPick() } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).help("Clear")
            }
            HStack(alignment: .center, spacing: 12) {
                VStack(spacing: 0) {
                    Rectangle().fill(Color(rgb: c.rgb)).frame(height: 40)
                    Rectangle().fill(Color(white: Double(ColorScience.valueGray(c.rgb)) / 255)).frame(height: 16)
                }
                .frame(width: 56).clipShape(RoundedRectangle(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(0.15)))
                .help("Top: the color. Bottom: its value as gray.")
                VStack(alignment: .leading, spacing: 3) {
                    Text(c.notation.isEmpty ? c.hex : c.notation).font(.title3.weight(.semibold)).textSelection(.enabled)
                    HStack(spacing: 14) {
                        stat("Value", String(format: "%.1f", c.value))
                        stat("Chroma", c.hue.isEmpty ? "–" : (c.chroma == c.chroma.rounded() ? "\(Int(c.chroma))" : String(format: "%.1f", c.chroma)))
                        stat("Hue", c.hue.isEmpty ? "–" : c.hue)
                    }
                    Text(c.hex).font(.caption.monospaced()).foregroundStyle(.tertiary).textSelection(.enabled)
                }
            }
            if model.pickHistory.count > 1 {
                HStack(spacing: 6) {
                    ForEach(model.pickHistory) { item in
                        Button { model.picked = item } label: {
                            RoundedRectangle(cornerRadius: 5).fill(Color(rgb: item.rgb)).frame(width: 20, height: 20)
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(item.hex == c.hex ? Theme.hudAccent : .white.opacity(0.15), lineWidth: item.hex == c.hex ? 2 : 1))
                        }
                        .buttonStyle(.plain).help(item.notation.isEmpty ? item.hex : item.notation)
                    }
                }
            }
            Divider().opacity(0.4)
            if let recipe = c.recipe {
                HStack(alignment: .top, spacing: 10) {
                    RoundedRectangle(cornerRadius: 6).fill(Color(hex: recipe.hex)).frame(width: 28, height: 28)
                        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(.white.opacity(0.15)))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recipe.text).font(.callout).fixedSize(horizontal: false, vertical: true)
                        Text(recipe.deltaE <= 5 ? "Close match with your paints" : String(format: "Closest your paints get · ΔE %.0f", recipe.deltaE))
                            .font(.caption).foregroundStyle(recipe.deltaE <= 5 ? .secondary : Color.orange)
                    }
                }
            } else if c.mixing {
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Mixing from your paints…").font(.caption).foregroundStyle(.secondary) }
            } else {
                HStack {
                    Text("No mix found with your paints.").font(.caption).foregroundStyle(.secondary)
                    Button("Edit Paints…") { showPaints = true }.buttonStyle(.link).font(.caption)
                }
            }
        }
        .padding(12)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
    }

    private func stat(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(value).font(.callout.weight(.medium)).monospacedDigit()
        }
    }

    private var notanControls: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 16) {
            Text("Designs").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 10) {
                ForEach(NotanDesign.allCases) { design in
                    Button { model.choose(design) } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Rectangle().fill(Color.white.opacity(0.06))
                                .overlay { if let thumb = model.notanThumbs[design] { Image(nsImage: thumb).resizable().aspectRatio(contentMode: .fill) } }
                            .aspectRatio(1, contentMode: .fit).clipShape(RoundedRectangle(cornerRadius: 7))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(model.notan.design == design ? Theme.hudAccent : .clear, lineWidth: 2))
                            Text(design.title).font(.caption).foregroundStyle(model.notan.design == design ? .primary : .secondary).lineLimit(1)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            slider(model.notan.design == .faithful ? "Light / dark split" : "Dark coverage", value: $model.notan.threshold, range: 0...255,
                   text: model.notan.design == .faithful ? "\(Int(model.notan.threshold))" : "\(Int(model.notan.threshold / 255 * 100))%")
            slider("Simplify detail", value: $model.notan.simplify, range: 0...20, text: "\(Int(model.notan.simplify))")
            slider("Group dark shapes", value: $model.notan.group, range: 0...20, text: "\(Int(model.notan.group))")
            if model.notan.design != .faithful {
                slider("Redesign freedom", value: $model.notan.freedom, range: 0...100, text: "\(Int(model.notan.freedom))%")
                Text("Click the study to pick the focal shape. Click the original to read a color.").font(.caption).foregroundStyle(.secondary)
            }
            Toggle("Invert", isOn: $model.notan.invert)
            reading("Dark area", String(format: "%.0f%% of the picture", model.darkCoverage * 100))
        }
    }

    private var valueControls: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 16) {
            Picker("Steps", selection: $model.valueSteps) { ForEach(2...6, id: \.self) { Text("\($0)").tag($0) } }
                .pickerStyle(.segmented)
            slider("Soften edges", value: $model.valueBlur, range: 0...12, text: "\(Int(model.valueBlur))")
            HStack(spacing: 0) {
                ForEach(model.bands) { band in
                    Rectangle().fill(Color(white: Double(band.gray) / 255)).frame(height: 40)
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 8))
            ForEach(model.bands.reversed()) { band in
                HStack {
                    RoundedRectangle(cornerRadius: 5).fill(Color(white: Double(band.gray) / 255)).frame(width: 26, height: 26)
                    Text(String(format: "Value %.1f", band.value))
                    Spacer()
                    Text(String(format: "%.0f%%", band.coverage)).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Text("Munsell value estimated from screen luminance (0 black, 10 white).").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var simplifyControls: some View {
        @Bindable var model = model
        return VStack(alignment: .leading, spacing: 16) {
            Picker("Method", selection: $model.simplifyMode) { ForEach(ColorEngine.SimplifyMode.allCases) { Text($0.rawValue).tag($0) } }
                .pickerStyle(.segmented)
            slider("Strength", value: $model.simplifyStrength, range: 0...100, text: "\(Int(model.simplifyStrength))%")
            slider("Detail reduction", value: $model.simplifyAmount, range: 0...100, text: model.simplifyAmount < 0.5 ? "Off" : "\(Int(model.simplifyAmount))%")
            Stepper(value: $model.simplifyColors, in: 0...24) {
                Text(model.simplifyColors == 0 ? "Color families · off" : "Color families · \(model.simplifyColors)")
            }
            if model.simplifyColors > 0 {
                slider("Color pull", value: $model.simplifyPull, range: 0...100, text: "\(Int(model.simplifyPull))%")
            }
            Text("Strength mixes the result back into the original. Lower Color pull, or more families, keeps more of the real color.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Text(model.simplifyMode == .shapes ? "Keeps edges between shapes and smooths inside them." : "A broad blur, like squinting hard.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func slider(_ title: String, value: Binding<Double>, range: ClosedRange<Double>, text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack { Text(title); Spacer(); Text(text).foregroundStyle(.secondary).monospacedDigit() }.font(.callout)
            Slider(value: value, in: range)
        }
    }

    private func reading(_ title: String, _ value: String) -> some View {
        HStack { Text(title).foregroundStyle(.secondary); Spacer(); Text(value) }.font(.callout)
    }

    // MARK: Actions

    private func viewToggles(labels: Bool) -> some View {
        HStack(spacing: 4) {
            toggleChip("B&W", symbol: "circle.lefthalf.filled", on: model.grayscale, label: labels) { model.grayscale.toggle() }
                .keyboardShortcut("b", modifiers: []).help("Black and white (B)")
            toggleChip("Flip", symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right", on: model.flipped, label: labels) { model.flipped.toggle() }
                .keyboardShortcut("f", modifiers: []).help("Mirror horizontally (F)")
            toggleChip("Plumb", symbol: "ruler", on: model.plumb, label: labels) { model.plumb.toggle() }
                .keyboardShortcut("l", modifiers: []).help("Plumb line over both sides (L)")
            toggleChip("Paint", symbol: "paintpalette", on: model.paintView, label: labels) { model.paintView.toggle() }
                .keyboardShortcut("p", modifiers: []).help("Show the study in colors mixed from your own paints (P)")
        }
        .fixedSize()
    }

    private func toggleChip(_ title: String, symbol: String, on: Bool, label: Bool = true, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if label { Label(title, systemImage: symbol) } else { Image(systemName: symbol) }
            }
            .font(.callout.weight(.medium)).lineLimit(1).fixedSize()
                .padding(.horizontal, 10).frame(height: 24)
                .background(on ? Theme.accent : Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 7))
                .foregroundStyle(on ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
    }

    private func rotate(clockwise: Bool) {
        rotating = true
        Task {
            if let failure = await library.rotate(model.item.path, clockwise: clockwise) {
                model.loadError = failure
            } else {
                zoom = ImageZoom()
                await model.load()
            }
            rotating = false
        }
    }

    private func export() {
        guard let png = model.displayed?.pngData() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = (model.item.name as NSString).deletingPathExtension + " – \(model.kind.title).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        try? png.write(to: url)
    }
}

/// Shows an image fitted to its frame and reports clicks in normalized image coordinates.
struct PaintPicker: View {
    @Environment(LibraryStore.self) private var library
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""

    var body: some View {
        let paints = PaintMixer.shared.paints.filter { search.isEmpty || ($0.name + " " + $0.brand).localizedCaseInsensitiveContains(search) }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("My Paints").font(.title2.weight(.semibold))
                Spacer()
                Button("Reset to basic palette") { library.ownedPaints = PaintMixer.defaultOwned }
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            Text("Palette mixes only use the paints you check here. Titanium White is used for lightening when it is checked.")
                .foregroundStyle(.secondary)
            TextField("Search paints", text: $search).textFieldStyle(.roundedBorder)
            List(paints) { paint in
                Toggle(isOn: Binding(
                    get: { library.ownedPaints.contains(paint.id) },
                    set: { on in
                        if on { library.ownedPaints.append(paint.id) } else { library.ownedPaints.removeAll { $0 == paint.id } }
                    })) {
                    HStack(spacing: 10) {
                        RoundedRectangle(cornerRadius: 5).fill(Color(hex: paint.hex)).frame(width: 22, height: 22)
                        Text(paint.name)
                        Text(paint.brand).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(paint.hue) \(String(format: "%g", paint.value))/\(String(format: "%g", paint.chroma))").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
        .padding(22)
        .frame(width: 560, height: 620)
    }
}

extension Color {
    init(rgb: [UInt8]) {
        self.init(.sRGB, red: Double(rgb[0]) / 255, green: Double(rgb[1]) / 255, blue: Double(rgb[2]) / 255, opacity: 1)
    }
    init(hex: String) {
        let s = hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        let v = UInt32(s, radix: 16) ?? 0
        self.init(.sRGB, red: Double((v >> 16) & 255) / 255, green: Double((v >> 8) & 255) / 255, blue: Double(v & 255) / 255, opacity: 1)
    }
}
