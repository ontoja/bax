import SwiftUI

struct LayerList: View {
    @State private var closed: Set<String> = []
    @State private var opened: Set<String> = []
    @State private var renaming: Layer?
    @State private var name = ""
    let canvas: Canvas

    var body: some View {
        let picked = Set(canvas.state.picked)
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(shown(picked)) { layer in
                        LayerRow(
                            layer: layer, number: canvas.artifact.isDeck ? number(layer) : nil, picked: picked.contains(layer.id), open: isOpen(layer, picked)
                        ) {
                            pick(layer, picked)
                        } toggle: {
                            toggle(layer, picked)
                        }
                        .contextMenu {
                            Button("Rename…") {
                                name = layer.name
                                renaming = layer
                            }
                            Button("Duplicate") { act("duplicate", layer) }
                            Button("Move Up") { act("backward", layer) }
                            Button("Move Down") { act("forward", layer) }
                            Divider()
                            Button("Delete", role: .destructive) { act("remove", layer) }
                        }
                        .draggable(layer.id)
                        .dropDestination(for: String.self) { ids, _ in
                            guard let id = ids.first, let other = canvas.layers.first(where: { $0.id == id }), other.parent == layer.parent else { return false }
                            canvas.shift(id, before: layer.id)
                            return true
                        }
                        .id(layer.id)
                    }
                }
                .padding(6)
            }
            .scrollIndicators(.never)
            .onChange(of: canvas.state.picked) { _, picked in
                if let first = picked.first { proxy.scrollTo(first) }
            }
        }
        .alert("Rename layer", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { layer in
            TextField("Name", text: $name)
            Button("Rename") { canvas.renameLayer(layer.id, name) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func number(_ layer: Layer) -> Int? {
        layer.kind == "board" ? canvas.boards.firstIndex { $0.id == layer.id }.map { $0 + 1 } : nil
    }

    private func shown(_ picked: Set<String>) -> [Layer] {
        let paths = path(to: picked)
        var visible: Set<String> = [""]
        return canvas.layers.filter { layer in
            guard visible.contains(layer.parent) else { return false }
            if opened.contains(layer.id) || paths.contains(layer.id) && !closed.contains(layer.id) { visible.insert(layer.id) }
            return true
        }
    }

    private func path(to picked: Set<String>) -> Set<String> {
        let parents = Dictionary(canvas.layers.map { ($0.id, $0.parent) }) { first, _ in first }
        var out: Set<String> = []
        for id in picked {
            var next = parents[id]
            while let up = next, !up.isEmpty {
                out.insert(up)
                next = parents[up]
            }
        }
        return out
    }

    private func isOpen(_ layer: Layer, _ picked: Set<String>) -> Bool {
        opened.contains(layer.id) || path(to: picked).contains(layer.id) && !closed.contains(layer.id)
    }

    private func toggle(_ layer: Layer, _ picked: Set<String>) {
        if isOpen(layer, picked) {
            opened.remove(layer.id)
            closed.insert(layer.id)
        } else {
            closed.remove(layer.id)
            opened.insert(layer.id)
        }
    }

    private func pick(_ layer: Layer, _ picked: Set<String>) {
        if NSEvent.modifierFlags.contains(.shift), layer.kind != "board" {
            canvas.pick(picked.contains(layer.id) ? canvas.state.picked.filter { $0 != layer.id } : canvas.state.picked + [layer.id])
        } else {
            canvas.pick([layer.id], show: layer.kind == "board")
        }
    }

    private func act(_ name: String, _ layer: Layer) {
        canvas.pick([layer.id])
        canvas.act(name)
    }
}

struct LayerRow: View {
    let layer: Layer
    let number: Int?
    let picked: Bool
    let open: Bool
    let pick: () -> Void
    let toggle: () -> Void

    var body: some View {
        Button(action: pick) {
            HStack(spacing: 5) {
                Button(action: toggle) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .semibold))
                        .rotationEffect(.degrees(open ? 90 : 0))
                        .foregroundStyle(Theme.muted)
                        .frame(width: 13, height: 24)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .opacity(layer.children > 0 ? 1 : 0)
                .disabled(layer.children == 0)
                .accessibilityLabel(open ? "Collapse" : "Expand")
                if let number {
                    Text("\(number)").foregroundStyle(Theme.muted).monospacedDigit().frame(minWidth: 14)
                } else {
                    Image(systemName: layer.symbol).font(.system(size: 10.5)).foregroundStyle(Theme.muted).frame(width: 15)
                }
                Text(layer.name).lineLimit(1).fontWeight(layer.kind == "board" ? .medium : .regular)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12.5))
            .opacity(layer.hidden ? 0.5 : 1)
            .padding(.leading, CGFloat(min(layer.depth, 8)) * 10)
            .padding(.trailing, 6)
            .frame(height: 26)
        }
        .buttonStyle(RowButton(selected: picked, radius: 7))
        .accessibilityAddTraits(picked ? .isSelected : [])
    }
}

struct StylePanel: View {
    let canvas: Canvas

    var body: some View {
        let state = canvas.state
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if !canvas.controls.isEmpty {
                    PanelGroup(state.style == nil ? "Adjust" : "Adjust the whole design") {
                        ForEach(canvas.controls) { ControlRow(control: $0, canvas: canvas) }
                    }
                }
                if let style = state.style, let box = state.box {
                    if state.kind == "board" {
                        BoardGroup(canvas: canvas, state: state, style: style, box: box)
                    } else {
                        ElementGroups(canvas: canvas, state: state, style: style, box: box)
                    }
                } else {
                    Text("Click an element to change it. Double-click text to rewrite it.")
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never)
        .font(.system(size: 12.5))
    }
}

struct PanelGroup<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).fontWeight(.semibold)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct ControlRow: View {
    @State private var sliding: Double?
    let control: Control
    let canvas: Canvas

    var body: some View {
        switch control.type {
        case "range":
            VStack(spacing: 3) {
                HStack {
                    Text(control.name).foregroundStyle(Theme.muted)
                    Spacer()
                    Text("\((sliding ?? control.number).formatted(.number.precision(.fractionLength(0...2))))\(control.unit)").monospacedDigit()
                }
                Slider(value: Binding(get: { sliding ?? control.number }, set: { value in
                    let step = control.max - control.min > 4 ? 1.0 : 0.05
                    let next = (value / step).rounded() * step
                    sliding = next
                    canvas.setControl(control, "\(next.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX"))))\(control.unit)")
                }), in: control.min...max(control.max, control.min + 0.01)) { if !$0 { sliding = nil } }
                    .controlSize(.small)
                    .labelsHidden()
                    .accessibilityLabel(control.name)
            }
        case "select":
            HStack {
                Text(control.name).foregroundStyle(Theme.muted)
                Spacer()
                Picker(control.name, selection: Binding(get: { control.value }, set: { canvas.setControl(control, $0) })) {
                    if !control.options.contains(where: { $0.value == control.value }) { Text("Custom").tag(control.value) }
                    ForEach(control.options, id: \.value) { Text($0.name).tag($0.value) }
                }
                .labelsHidden()
                .fixedSize()
                .controlSize(.small)
            }
        default:
            ColorRow(title: control.name, hex: control.value) { canvas.setControl(control, $0) }
        }
    }
}

struct ColorRow: View {
    @State private var text = ""
    @FocusState private var typing: Bool
    let title: String
    let hex: String
    let set: (String) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title).foregroundStyle(Theme.muted)
            Spacer(minLength: 4)
            TextField(title, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, design: .monospaced))
                .multilineTextAlignment(.trailing)
                .frame(width: 66)
                .focused($typing)
                .onSubmit(commit)
            ColorPicker(title, selection: Binding(get: { Paint.color(hex) }, set: { set(Paint.hex($0)) }), supportsOpacity: true)
                .labelsHidden()
                .controlSize(.small)
                .scaleEffect(0.8)
                .frame(width: 34, height: 22)
        }
        .onChange(of: hex, initial: true) { if !typing { text = Paint.short(hex) } }
        .onChange(of: typing) { _, now in if !now { commit() } }
    }

    private func commit() {
        let clean = text.trimmingCharacters(in: .whitespaces)
        let digits = clean.hasPrefix("#") ? String(clean.dropFirst()) : clean
        guard digits.allSatisfy(\.isHexDigit), [3, 6, 8].contains(digits.count) else {
            text = Paint.short(hex)
            return
        }
        if clean.lowercased() != Paint.short(hex) { set("#\(digits)") }
    }
}

enum Paint {
    static func color(_ hex: String) -> Color {
        guard hex.hasPrefix("#") else { return .clear }
        var digits = String(hex.dropFirst())
        if digits.count == 3 { digits = digits.map { "\($0)\($0)" }.joined() }
        if digits.count == 6 { digits += "ff" }
        guard digits.count == 8, let value = UInt32(digits, radix: 16) else { return .clear }
        return Color(
            .sRGB, red: Double(value >> 24 & 0xff) / 255, green: Double(value >> 16 & 0xff) / 255,
            blue: Double(value >> 8 & 0xff) / 255, opacity: Double(value & 0xff) / 255
        )
    }

    static func hex(_ color: Color) -> String {
        guard let real = NSColor(color).usingColorSpace(.sRGB) else { return "#000000" }
        let parts = [real.redComponent, real.greenComponent, real.blueComponent, real.alphaComponent].map { Int((min(max($0, 0), 1) * 255).rounded()) }
        let text = parts.map { String(format: "%02x", $0) }.joined()
        return "#" + (parts[3] == 255 ? String(text.prefix(6)) : text)
    }

    static func short(_ hex: String) -> String {
        if hex.count == 9, hex.hasSuffix("00") { return "none" }
        return hex.count == 9 && hex.hasSuffix("ff") ? String(hex.prefix(7)) : hex
    }
}

struct NumberBox: View {
    @State private var text = ""
    @State private var from: Double?
    @FocusState private var typing: Bool
    let label: String
    let value: Double
    var help = ""
    var step = 1.0
    var range = -20000.0...20000.0
    let set: (Double) -> Void

    var body: some View {
        HStack(spacing: 5) {
            Text(label)
                .foregroundStyle(Theme.muted)
                .fixedSize()
                .contentShape(.rect)
                .pointerStyle(.columnResize)
                .gesture(
                    DragGesture(minimumDistance: 1)
                        .onChanged { drag in
                            let start = from ?? value
                            from = start
                            send(start + (drag.translation.width / 2).rounded() * step)
                        }
                        .onEnded { _ in from = nil }
                )
            TextField(label, text: $text)
                .textFieldStyle(.plain)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .focused($typing)
                .onSubmit(commit)
                .onKeyPress(.upArrow, phases: [.down, .repeat]) { nudge($0, 1) }
                .onKeyPress(.downArrow, phases: [.down, .repeat]) { nudge($0, -1) }
        }
        .padding(.horizontal, 8)
        .frame(height: 25)
        .background(Theme.code, in: .rect(cornerRadius: 7))
        .help(help.isEmpty ? label : help)
        .accessibilityLabel(help.isEmpty ? label : help)
        .onChange(of: value, initial: true) { text = shown(value) }
        .onChange(of: typing) { _, now in if !now { commit() } }
    }

    private func shown(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(0...2)).grouping(.never).locale(Locale(identifier: "en_US_POSIX")))
    }

    private func commit() {
        guard let next = Double(text.replacing(",", with: ".")) else {
            text = shown(value)
            return
        }
        if shown(next) != shown(value) { send(next) }
    }

    private func nudge(_ press: KeyPress, _ way: Double) -> KeyPress.Result {
        let now = Double(text.replacing(",", with: ".")) ?? value
        send(now + way * step * (press.modifiers.contains(.shift) ? 10 : 1))
        return .handled
    }

    private func send(_ next: Double) {
        let next = min(max((next * 100).rounded() / 100, range.lowerBound), range.upperBound)
        text = shown(next)
        set(next)
    }
}

struct PairRow<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        HStack(spacing: 6) { content }
    }
}

struct BoardGroup: View {
    @State private var notes = ""
    @FocusState private var writing: Bool
    let canvas: Canvas
    let state: CanvasState
    let style: ElementStyle
    let box: ElementBox

    var body: some View {
        let id = state.picked.first ?? ""
        PanelGroup(state.name ?? "") {
            if !canvas.artifact.isDeck {
                PairRow {
                    NumberBox(label: "W", value: box.width, help: "Width", range: 40...6000) { canvas.setBox("width", $0) }
                    NumberBox(label: "H", value: box.height, help: "Height", range: 40...20000) { canvas.setBox("height", $0) }
                }
            }
            ColorRow(title: "Background", hex: style.background) { canvas.set("background-color", $0) }
        }
        if canvas.artifact.isDeck {
            PanelGroup("Speaker notes") {
                TextEditor(text: $notes)
                    .font(.system(size: 12.5))
                    .scrollContentBackground(.hidden)
                    .focused($writing)
                    .padding(6)
                    .frame(height: 170)
                    .background(Theme.code, in: .rect(cornerRadius: 9))
                    .onChange(of: id, initial: true) { notes = canvas.notes[id] ?? "" }
                    .onChange(of: writing) { _, now in if !now { save(id) } }
                    .onDisappear { save(id) }
            }
        }
    }

    private func save(_ id: String) {
        if notes != canvas.notes[id] ?? "" { canvas.setNotes(id, notes) }
    }
}

struct ElementGroups: View {
    let canvas: Canvas
    let state: CanvasState
    let style: ElementStyle
    let box: ElementBox

    var body: some View {
        let isText = state.kind == "text"
        PanelGroup(state.picked.count > 1 ? "\(state.picked.count) elements" : state.name ?? "") {
            Picker("Position", selection: Binding(get: { state.free == true }, set: { canvas.act($0 ? "loosen" : "fasten") })) {
                Text("In layout").tag(false)
                Text("Free").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .help("In layout follows its neighbours. Free can be dragged anywhere")
            if state.free == true {
                PairRow {
                    NumberBox(label: "X", value: box.x) { canvas.setBox("x", $0) }
                    NumberBox(label: "Y", value: box.y) { canvas.setBox("y", $0) }
                }
            }
            PairRow {
                NumberBox(label: "W", value: box.width, help: "Width", range: 1...6000) { canvas.setBox("width", $0) }
                NumberBox(label: "H", value: box.height, help: "Height", range: 1...20000) { canvas.setBox("height", $0) }
            }
        }
        if isText {
            PanelGroup("Text") {
                FontMenu(family: style.family) { canvas.set("font-family", $0) }
                PairRow {
                    NumberBox(label: "Size", value: style.size, range: 1...600) { canvas.set("font-size", "\($0)px") }
                    Picker("Weight", selection: Binding(get: { Int(style.weight) }, set: { canvas.set("font-weight", "\($0)") })) {
                        ForEach(Array(stride(from: 100, through: 900, by: 100)), id: \.self) { Text(Self.weights[$0 / 100 - 1]).tag($0) }
                        if Int(style.weight) % 100 != 0 { Text("\(Int(style.weight))").tag(Int(style.weight)) }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                }
                PairRow {
                    NumberBox(label: "Line", value: style.line, help: "Line height", step: 0.05, range: 0.5...4) { canvas.set("line-height", "\($0)") }
                    NumberBox(label: "Gap", value: style.spacing, help: "Letter spacing", step: 0.1, range: -20...60) { canvas.set("letter-spacing", "\($0)px") }
                }
                Picker("Align", selection: Binding(get: { style.align }, set: { canvas.set("text-align", $0) })) {
                    Image(systemName: "text.alignleft").tag("left")
                    Image(systemName: "text.aligncenter").tag("center")
                    Image(systemName: "text.alignright").tag("right")
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
                ColorRow(title: "Color", hex: style.color) { canvas.set("color", $0) }
            }
        }
        PanelGroup("Look") {
            if state.kind == "icon" { ColorRow(title: "Color", hex: style.color) { canvas.set("color", $0) } }
            ColorRow(title: "Fill", hex: style.background) { canvas.set("background-color", $0) }
            if style.picture { Button("Remove background picture") { canvas.set("background-image", "none") }.buttonStyle(PillButton()) }
            PairRow {
                NumberBox(label: "Corners", value: style.radius, range: 0...2000) { canvas.set("border-radius", "\($0)px") }
                NumberBox(label: "Opacity", value: (style.opacity * 100).rounded(), range: 0...100) { canvas.set("opacity", "\($0 / 100)") }
            }
            NumberBox(label: "Border", value: style.border, range: 0...80) { canvas.set("border", $0 == 0 ? "0" : "\($0)px solid \(style.border == 0 ? "currentColor" : style.borderColor)") }
            if style.border > 0 { ColorRow(title: "Border color", hex: style.borderColor) { canvas.set("border-color", $0) } }
        }
        PanelGroup("Spacing") {
            PairRow {
                NumberBox(label: "Sides", value: style.padX, help: "Space inside, left and right", range: 0...2000) { canvas.set("padding-inline", "\($0)px") }
                NumberBox(label: "Ends", value: style.padY, help: "Space inside, top and bottom", range: 0...2000) { canvas.set("padding-block", "\($0)px") }
            }
            if state.flexible == true {
                NumberBox(label: "Between items", value: style.gap, range: 0...2000) { canvas.set("gap", "\($0)px") }
                Picker("Direction", selection: Binding(get: { style.direction.hasPrefix("column") }, set: { canvas.set("flex-direction", $0 ? "column" : "row") })) {
                    Text("Row").tag(false)
                    Text("Column").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .controlSize(.small)
            }
        }
        if !canvas.artifact.isDeck, canvas.boards.count > 1 {
            PanelGroup("On click") {
                Picker("On click", selection: Binding(get: { state.go ?? "" }, set: { canvas.setAttribute("data-go", $0) })) {
                    Text("Nothing").tag("")
                    ForEach(canvas.boards.filter { $0.id != state.board }) { Text("Open \($0.name)").tag($0.name) }
                    if let go = state.go, !go.isEmpty, !canvas.boards.contains(where: { $0.name == go && $0.id != state.board }) { Text("Open \(go)").tag(go) }
                }
                .labelsHidden()
                .controlSize(.small)
            }
        }
    }

    private static let weights = ["Thin", "Extra light", "Light", "Regular", "Medium", "Semibold", "Bold", "Extra bold", "Black"]
}

struct FontMenu: View {
    let family: String
    let set: (String) -> Void

    private static let basics = [("System", "system-ui"), ("System serif", "ui-serif, Georgia"), ("System rounded", "ui-rounded, system-ui"), ("System mono", "ui-monospace, Menlo")]
    private static let installed = NSFontManager.shared.availableFontFamilies.filter { !$0.hasPrefix(".") }

    var body: some View {
        Menu {
            ForEach(Self.basics, id: \.0) { name, value in Button(name) { set(value) } }
            Divider()
            ForEach(Self.installed, id: \.self) { name in Button(name) { set("\"\(name)\", system-ui") } }
        } label: {
            HStack {
                Text(Self.basics.first { $0.1.hasPrefix(family) }?.0 ?? (family == "-apple-system" ? "System" : family)).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 8)
            .frame(height: 25)
            .background(Theme.code, in: .rect(cornerRadius: 7))
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .accessibilityLabel("Font")
    }
}
