import SwiftUI

struct GraphPage: View {
    @Environment(Store.self) private var store
    @State private var width: CGFloat = 1000

    var body: some View {
        let graph = store.graph
        let roomy = width >= 780
        HStack(spacing: 0) {
            if store.note == nil || roomy {
                ZStack {
                    if let failure = graph.failure {
                        Text(failure).foregroundStyle(Theme.muted).padding(40)
                    } else if graph.data?.nodes.isEmpty == true {
                        VStack(spacing: 14) {
                            Ghost(pixel: 4)
                            Text("Notes show up here once your brain has some").foregroundStyle(Theme.muted)
                        }
                    } else {
                        GraphCanvas(graph: graph)
                        GraphSurface(graph: graph) { index in
                            if let index, let node = graph.data?.nodes[index] {
                                store.openNote(node.path)
                            } else {
                                store.note = nil
                            }
                        }
                        GraphControls(graph: graph)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }
            if let note = store.note {
                if roomy { Rectangle().fill(Theme.divider).frame(width: 1) }
                VStack(spacing: 0) {
                    HStack {
                        Text(note.path)
                            .font(Theme.small)
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .truncationMode(.head)
                        Spacer(minLength: 8)
                        IconButton(symbol: "xmark", help: "Close note", size: 12) { store.note = nil }
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 8)
                    .frame(height: 38)
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    NoteReader()
                }
                .frame(width: roomy ? min(width * 0.42, 440) : nil)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: store.brain) { await store.refreshGraph() }
        .onChange(of: store.note?.path, initial: true) { _, path in graph.pick(path) }
    }
}

struct GraphControls: View {
    @Environment(Store.self) private var store
    @Bindable var graph: GraphModel
    @State private var width: CGFloat = 1000

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                TextField("Find a note", text: $graph.query)
                    .textFieldStyle(.plain)
                    .font(Theme.small)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 110, maxWidth: 190)
                    .frame(height: 30)
                    .background(Theme.code, in: .capsule)
                    .onSubmit(openFirst)
                    .onKeyPress(.escape) {
                        graph.query = ""
                        return .handled
                    }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                if width >= 640 { GraphLegend(graph: graph) }
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    IconButton(symbol: "minus", help: "Zoom out", size: 12) { graph.zoom(by: 1 / 1.5, slow: true) }
                    IconButton(symbol: "plus", help: "Zoom in", size: 12) { graph.zoom(by: 1.5, slow: true) }
                    IconButton(symbol: "arrow.up.left.and.arrow.down.right", help: "Show the whole graph", size: 11) { graph.fit() }
                }
                .padding(2)
                .background(Theme.main, in: .rect(cornerRadius: 10))
            }
        }
        .padding(14)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func openFirst() {
        guard let data = graph.data, let shape = graph.shape,
              let best = graph.matches?.max(by: { shape.neighbors[$0].count < shape.neighbors[$1].count }) else { return }
        store.openNote(data.nodes[best].path)
    }
}

struct GraphLegend: View {
    let graph: GraphModel

    var body: some View {
        if let shape = graph.shape {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(shape.keys) { row($0.name, $0.count, $0.slot) }
            }
            .padding(4)
            .background(Theme.main.opacity(0.86), in: .rect(cornerRadius: 14))
        }
    }

    private func row(_ name: String, _ count: Int, _ slot: Int) -> some View {
        let on = !graph.hidden.contains(slot)
        return Button { graph.toggle(slot) } label: {
            HStack(spacing: 8) {
                Circle()
                    .fill(on ? Theme.series(slot) : .clear)
                    .overlay { Circle().strokeBorder(Theme.series(slot), lineWidth: 1.5) }
                    .frame(width: 9, height: 9)
                Text(name).lineLimit(1).foregroundStyle(on ? Theme.text : Theme.muted)
                Text("\(count)").foregroundStyle(Theme.muted).monospacedDigit()
            }
            .font(.system(size: 12))
            .padding(.horizontal, 8)
            .frame(height: 22)
        }
        .buttonStyle(RowButton(radius: 7))
        .onHover { graph.spotlight = $0 && on ? slot : nil }
        .help(on ? "Hide \(name)" : "Show \(name)")
        .accessibilityLabel("\(name), \(count) notes")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct GraphCanvas: View {
    let graph: GraphModel

    var body: some View {
        if let data = graph.data, let shape = graph.shape {
            let scene = GraphScene(graph: graph, data: data, shape: shape)
            SwiftUI.Canvas { context, size in scene.draw(&context, size) }
                .onGeometryChange(for: CGSize.self) { $0.size } action: { graph.resize($0) }
                .accessibilityLabel("Graph of \(data.nodes.count) notes and \(shape.links.count) links")
        }
    }
}

struct GraphScene {
    let graph: GraphModel
    let data: GraphData
    let shape: GraphShape
    let plan: GraphPlan
    let layout: GraphLayout
    let camera: GraphCamera
    let zoom: Double
    let fade: Double
    let places: (CGSize) -> [Point3]
    let hidden: Set<Int>
    let active: Int?
    let picked: Int?
    let lit: Set<Int>?

    init(graph: GraphModel, data: GraphData, shape: GraphShape) {
        self.graph = graph
        self.data = data
        self.shape = shape
        plan = graph.plan
        layout = graph.layout
        camera = graph.camera
        zoom = graph.camera.scale / max(graph.fitted, 0.0001)
        fade = graph.progress
        hidden = graph.hidden
        active = graph.hovered ?? graph.picked
        picked = graph.picked
        _ = (graph.positions, graph.turn)
        places = { graph.placed(in: $0) }
        if let active {
            lit = Set(shape.neighbors[active] + [active])
        } else if let slot = graph.spotlight {
            lit = Set(shape.slot.indices.filter { shape.slot[$0] == slot })
        } else {
            lit = graph.matches
        }
    }

    func draw(_ context: inout GraphicsContext, _ size: CGSize) {
        let points = places(size)
        guard points.count == shape.count else { return }
        let middle = CGPoint(
            x: size.width / 2 - camera.center.x * camera.scale, y: size.height / 2 - camera.center.y * camera.scale
        )
        var taken: [CGRect] = []
        drawDecor(&context, middle, &taken)
        drawLinks(context, points, middle)
        drawNodes(context, points)
        drawLabels(&context, points, size, &taken)
    }

    private func drawDecor(_ context: inout GraphicsContext, _ middle: CGPoint, _ taken: inout [CGRect]) {
        var context = context
        context.opacity = fade * fade
        for reach in plan.rings {
            let box = CGRect(x: middle.x, y: middle.y, width: 0, height: 0).insetBy(dx: -reach * camera.scale, dy: -reach * camera.scale)
            context.stroke(Path(ellipseIn: box), with: .color(Theme.divider), lineWidth: 1)
        }
        for island in plan.islands where !hidden.contains(island.slot) {
            let center = CGPoint(x: middle.x + island.center.x * camera.scale, y: middle.y + island.center.y * camera.scale)
            let reach = island.radius * camera.scale
            let box = CGRect(x: center.x - reach, y: center.y - reach, width: reach * 2, height: reach * 2)
            context.fill(Path(ellipseIn: box), with: .color(Theme.series(island.slot).opacity(0.09)))
            guard reach > 15 else { continue }
            let text = context.resolve(Text(island.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted))
            let room = text.measure(in: CGSize(width: 220, height: 30))
            let place = CGRect(x: center.x - room.width / 2, y: box.minY - room.height - 1, width: room.width, height: room.height)
            guard !taken.contains(where: { $0.intersects(place) }) else { continue }
            taken.append(place)
            context.draw(text, in: place)
        }
        for arc in plan.arcs where !hidden.contains(arc.slot) {
            let reach = (plan.radius + 21) * camera.scale
            var path = Path()
            path.addArc(center: middle, radius: reach, startAngle: .radians(arc.start), endAngle: .radians(arc.end), clockwise: false)
            context.stroke(path, with: .color(Theme.series(arc.slot)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
            let angle = (arc.start + arc.end) / 2
            let text = context.resolve(Text(arc.name).font(.system(size: 11.5, weight: .medium)).foregroundStyle(Theme.muted))
            let room = text.measure(in: CGSize(width: 180, height: 30))
            let away = reach + 9
            let x = middle.x + cos(angle) * away, y = middle.y + sin(angle) * away
            let place = CGRect(
                x: x - room.width * (1 - cos(angle)) / 2, y: y - room.height * (1 - sin(angle)) / 2, width: room.width, height: room.height
            )
            guard !taken.contains(where: { $0.intersects(place) }) else { continue }
            taken.append(place)
            context.draw(text, in: place)
        }
    }

    private func drawLinks(_ context: GraphicsContext, _ points: [Point3], _ middle: CGPoint) {
        var plain = Path(), far = Path(), strong = Path()
        let bend = layout == .circle ? fade : 0
        for link in shape.links where !hidden.contains(shape.slot[link.x]) && !hidden.contains(shape.slot[link.y]) {
            let a = CGPoint(x: points[link.x].x, y: points[link.x].y), b = CGPoint(x: points[link.y].x, y: points[link.y].y)
            let on = active.map { $0 == link.x || $0 == link.y } ?? (lit.map { $0.contains(link.x) && $0.contains(link.y) } ?? false)
            let back = layout == .globe && points[link.x].z + points[link.y].z < 0
            func add(_ path: inout Path) {
                path.move(to: a)
                if bend > 0 {
                    let half = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2)
                    let pull = bend * 0.82
                    path.addQuadCurve(to: b, control: CGPoint(x: half.x + (middle.x - half.x) * pull, y: half.y + (middle.y - half.y) * pull))
                } else {
                    path.addLine(to: b)
                }
            }
            if on { add(&strong) } else if back { add(&far) } else { add(&plain) }
        }
        let base = layout.linkOpacity * (lit == nil ? 1 : 0.35)
        context.stroke(far, with: .color(Theme.text.opacity(base * 0.45)), lineWidth: 0.7)
        context.stroke(plain, with: .color(Theme.text.opacity(base)), lineWidth: 0.8)
        context.stroke(strong, with: .color(active == nil ? Theme.text.opacity(0.3) : Theme.accent.opacity(0.75)), lineWidth: active == nil ? 0.9 : 1.3)
    }

    private func drawNodes(_ context: GraphicsContext, _ points: [Point3]) {
        let depth = layout == .globe ? max(plan.radius, 1) : 0
        var back = [Path](repeating: Path(), count: GraphShape.slots + 1)
        var dim = back, front = back
        for (index, point) in points.enumerated() {
            let slot = shape.slot[index]
            if hidden.contains(slot) { continue }
            let near = depth > 0 ? 1 + 0.35 * point.z / depth : 1
            let box = dot(point, radius(index) * near)
            if let lit, !lit.contains(index) {
                dim[slot].addEllipse(in: box)
            } else if depth > 0, point.z < 0 {
                back[slot].addEllipse(in: box)
            } else {
                front[slot].addEllipse(in: box)
            }
        }
        for (paths, opacity) in [(dim, 0.16), (back, 0.38), (front, 1.0)] {
            for (slot, path) in paths.enumerated() where !path.isEmpty {
                context.fill(path, with: .color(Theme.main))
                context.fill(path, with: .color(Theme.series(slot).opacity(opacity)))
                context.stroke(path, with: .color(Theme.main), lineWidth: 1)
            }
        }
        for index in Set([picked, active].compactMap { $0 }) where !hidden.contains(shape.slot[index]) {
            let ring = dot(points[index], radius(index) + 3)
            context.stroke(Path(ellipseIn: ring), with: .color(Theme.text), lineWidth: 2)
        }
    }

    private func drawLabels(_ context: inout GraphicsContext, _ points: [Point3], _ size: CGSize, _ taken: inout [CGRect]) {
        let ranked = { (nodes: [Int]) in nodes.sorted { (shape.neighbors[$1].count, $0) < (shape.neighbors[$0].count, $1) } }
        var wanted: [Int]
        if let active {
            wanted = [active] + ranked(shape.neighbors[active]).prefix(36)
        } else if let lit {
            wanted = Array(ranked(Array(lit)).prefix(36))
        } else {
            let base = layout == .islands || layout == .circle ? (zoom < 1.4 ? 0.0 : 8.0) : 16.0
            let named = Set((plan.islands.map(\.name) + plan.arcs.map(\.name)))
            let inside = points.indices.filter { index in
                let point = points[index]
                return point.x > 0 && point.x < size.width && point.y > 0 && point.y < size.height
                    && !hidden.contains(shape.slot[index]) && (layout != .globe || point.z >= 0)
                    && !(named.contains(GraphShape.name(data.nodes[index].title)) && zoom < 2)
            }
            wanted = Array(ranked(inside).prefix(Int(min(base * pow(max(zoom, 1), 1.7), 110))))
        }
        wanted.removeAll { hidden.contains(shape.slot[$0]) || (layout == .globe && $0 != active && points[$0].z < 0) }
        let layer = context
        layer.drawLayer { layer in
            layer.addFilter(.shadow(color: Theme.main, radius: 1.5))
            layer.addFilter(.shadow(color: Theme.main, radius: 1.5))
            for index in wanted {
                let main = index == active
                let title = data.nodes[index].title.replacing("_", with: " ")
                let short = title.count > 34 && !main ? title.prefix(32) + "…" : title[...]
                let text = layer.resolve(
                    Text(short).font(.system(size: main ? 13 : 11, weight: main ? .semibold : .regular)).foregroundStyle(Theme.text)
                )
                let room = text.measure(in: CGSize(width: 420, height: 30))
                var place = CGRect(
                    x: points[index].x - room.width / 2, y: points[index].y + radius(index) + (main ? 5 : 2), width: room.width, height: room.height
                )
                if main { place.origin.x = min(max(place.minX, 8), max(size.width - room.width - 8, 8)) }
                guard main || !taken.contains(where: { $0.intersects(place) }) else { continue }
                taken.append(place)
                layer.draw(text, in: place)
            }
        }
    }

    private func radius(_ node: Int) -> Double { shape.radii[node] * pow(camera.scale, 0.75) }

    private func dot(_ point: Point3, _ radius: Double) -> CGRect {
        CGRect(x: point.x - radius, y: point.y - radius, width: radius * 2, height: radius * 2)
    }
}

struct GraphSurface: NSViewRepresentable {
    let graph: GraphModel
    let pick: (Int?) -> Void

    func makeNSView(context: Context) -> GraphInput { GraphInput(graph) }

    func updateNSView(_ view: GraphInput, context: Context) { view.pick = pick }
}

final class GraphInput: NSView {
    private let graph: GraphModel
    var pick: (Int?) -> Void = { _ in }
    private var link: CADisplayLink?
    private var last = 0.0
    private var down: CGPoint?
    private var node: Int?
    private var dragging = false
    private var speed = CGPoint.zero

    init(_ graph: GraphModel) {
        self.graph = graph
        super.init(frame: .zero)
        graph.wake = { [weak self] in self?.run() }
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        link?.invalidate()
        link = nil
        guard window != nil else { return }
        let made = displayLink(target: self, selector: #selector(frame(_:)))
        made.add(to: .main, forMode: .common)
        link = made
        last = 0
    }

    private func run() {
        guard link?.isPaused == true else { return }
        last = 0
        link?.isPaused = false
    }

    @objc private func frame(_ link: CADisplayLink) {
        graph.tick(last == 0 ? 1 / 60 : link.timestamp - last)
        last = link.timestamp
        if !graph.busy { link.isPaused = true }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited, .inVisibleRect], owner: self))
    }

    private func point(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    private func hover(_ next: Int?) {
        if graph.hovered != next { graph.hovered = next }
        (next == nil ? NSCursor.arrow : .pointingHand).set()
    }

    override func mouseMoved(with event: NSEvent) { hover(graph.node(at: point(event))) }

    override func mouseExited(with event: NSEvent) { hover(nil) }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        down = point(event)
        node = graph.node(at: point(event))
        dragging = false
        speed = .zero
    }

    override func mouseDragged(with event: NSEvent) {
        guard let down else { return }
        let now = point(event)
        if !dragging, hypot(now.x - down.x, now.y - down.y) < 4 { return }
        dragging = true
        if graph.layout == .globe {
            graph.rotate(event.deltaX, event.deltaY)
            speed = CGPoint(x: event.deltaX, y: event.deltaY)
        } else if graph.layout == .organic, let node {
            graph.hold(node, at: now)
        } else {
            graph.pan(event.deltaX, event.deltaY)
        }
    }

    override func mouseUp(with event: NSEvent) {
        if !dragging {
            pick(node)
        } else if graph.layout == .globe {
            graph.fling(speed.x, speed.y)
        }
        graph.release()
        down = nil
        node = nil
        dragging = false
    }

    override func scrollWheel(with event: NSEvent) {
        if event.hasPreciseScrollingDeltas, !event.modifierFlags.contains(.command) {
            if graph.layout == .globe {
                graph.rotate(event.scrollingDeltaX, event.scrollingDeltaY)
            } else {
                graph.pan(event.scrollingDeltaX, event.scrollingDeltaY)
            }
        } else {
            let amount = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 0.01 : 0.12)
            graph.zoom(by: exp(min(max(amount, -0.5), 0.5)), at: point(event))
        }
    }

    override func magnify(with event: NSEvent) {
        graph.zoom(by: 1 + event.magnification, at: point(event))
    }
}

struct GraphLayoutCard: View {
    let graph: GraphModel
    let layout: GraphLayout

    var body: some View {
        let selected = graph.layout == layout
        Button { graph.choose(layout) } label: {
            VStack(spacing: 9) {
                GraphPreview(shape: graph.shape, plan: graph.previews[layout], layout: layout)
                    .frame(height: 124)
                    .background(Theme.card, in: .rect(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border) }
                    .padding(3)
                    .overlay {
                        RoundedRectangle(cornerRadius: 17).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2)
                    }
                VStack(spacing: 2) {
                    Text(layout.title)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .foregroundStyle(selected ? Theme.text : Theme.muted)
                    Text(layout.about)
                        .font(.system(size: 11.5))
                        .foregroundStyle(Theme.muted)
                        .multilineTextAlignment(.center)
                        .lineLimit(2, reservesSpace: true)
                }
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(layout.title), \(layout.about)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct GraphPreview: View {
    let shape: GraphShape?
    let plan: GraphPlan?
    let layout: GraphLayout

    var body: some View {
        SwiftUI.Canvas { context, size in
            guard let shape, let plan, shape.count == plan.positions.count, shape.count > 0 else { return }
            var low = SIMD2(Double.infinity, Double.infinity), high = -low
            for place in plan.positions {
                low = SIMD2(min(low.x, place.x), min(low.y, place.y))
                high = SIMD2(max(high.x, place.x), max(high.y, place.y))
            }
            let scale = min((size.width - 24) / max(high.x - low.x, 60), (size.height - 24) / max(high.y - low.y, 60))
            let points = plan.positions.map {
                CGPoint(
                    x: ($0.x - (low.x + high.x) / 2) * scale + size.width / 2,
                    y: ($0.y - (low.y + high.y) / 2) * scale + size.height / 2
                )
            }
            var lines = Path()
            for link in shape.links {
                lines.move(to: points[link.x])
                if layout == .circle {
                    lines.addQuadCurve(to: points[link.y], control: CGPoint(x: size.width / 2, y: size.height / 2))
                } else {
                    lines.addLine(to: points[link.y])
                }
            }
            context.stroke(lines, with: .color(Theme.text.opacity(layout.linkOpacity * 0.45)), lineWidth: 0.5)
            for (index, point) in points.enumerated() {
                let reach = max(shape.radii[index] * scale * 1.5, 1.1)
                let back = layout == .globe && plan.positions[index].z < 0
                context.fill(
                    Path(ellipseIn: CGRect(x: point.x - reach, y: point.y - reach, width: reach * 2, height: reach * 2)),
                    with: .color(Theme.series(shape.slot[index]).opacity(back ? 0.35 : 1))
                )
            }
        }
        .accessibilityHidden(true)
    }
}
