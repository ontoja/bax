import AppKit
import Observation
import simd

nonisolated struct GraphCamera: Equatable, Sendable {
    var scale = 1.0
    var center = SIMD2<Double>.zero

    func mix(_ other: GraphCamera, _ part: Double) -> GraphCamera {
        GraphCamera(scale: scale * pow(other.scale / scale, part), center: center + (other.center - center) * part)
    }
}

@Observable
final class GraphModel {
    private(set) var data: GraphData?
    private(set) var shape: GraphShape?
    private(set) var plan = GraphPlan(positions: [])
    private(set) var positions: [Point3] = []
    private(set) var progress = 1.0
    private(set) var camera = GraphCamera()
    private(set) var fitted = 1.0
    private(set) var turn = SIMD2<Double>.zero
    private(set) var layout: GraphLayout
    private(set) var failure: String?
    private(set) var previews: [GraphLayout: GraphPlan] = [:]
    var hovered: Int?
    var spotlight: Int?
    var hidden: Set<Int> = []
    var query = "" { didSet { if query != oldValue { matches = found() } } }
    private(set) var matches: Set<Int>?
    private(set) var picked: Int?

    @ObservationIgnored var wake: () -> Void = {}
    @ObservationIgnored private var size = CGSize.zero
    @ObservationIgnored private var start: [Point3] = []
    @ObservationIgnored private var cameraStart = GraphCamera()
    @ObservationIgnored private var cameraEnd: GraphCamera?
    @ObservationIgnored private var cameraPart = 1.0
    @ObservationIgnored private var moved = false
    @ObservationIgnored private var spin = SIMD2<Double>.zero
    @ObservationIgnored private var field: ForceField?
    @ObservationIgnored private var heat = 0.0
    @ObservationIgnored private var held: Int?
    @ObservationIgnored private var job: Task<Void, Never>?

    init() {
        layout = GraphLayout(rawValue: UserDefaults.standard.string(forKey: "graphLayout") ?? "") ?? .organic
    }

    private var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    var busy: Bool { progress < 1 || cameraEnd != nil || field != nil || simd_length(spin) > 0.001 }

    func show(_ next: GraphData) {
        failure = nil
        guard next != data else { return }
        let known = Dictionary(zip(data?.nodes.map(\.path) ?? [], positions)) { first, _ in first }
        let made = GraphShape(next)
        data = next
        shape = made
        previews = [:]
        field = nil
        hovered = nil
        picked = nil
        matches = found()
        positions = next.nodes.indices.map { index in
            known[next.nodes[index].path] ?? made.neighbors[index].lazy.compactMap { known[next.nodes[$0].path] }.first ?? .zero
        }
        arrange()
    }

    func fail(_ text: String) {
        if data == nil { failure = text }
    }

    func pick(_ path: String?) {
        let next = path.flatMap { path in data?.nodes.firstIndex { $0.path == path } }
        guard next != picked else { return }
        picked = next
        if layout == .orbit, next != nil { arrange() }
    }

    func choose(_ next: GraphLayout) {
        guard next != layout else { return }
        if layout == .globe {
            positions = positions.map { turned($0) }
            turn = .zero
            spin = .zero
        }
        layout = next
        UserDefaults.standard.set(next.rawValue, forKey: "graphLayout")
        arrange()
    }

    private func arrange() {
        guard let shape else { return }
        job?.cancel()
        let layout = layout, center = picked
        job = Task {
            let work = Task.detached(priority: .userInitiated) { shape.plan(layout, center: center) }
            let next = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            if !Task.isCancelled { begin(next) }
        }
    }

    private func begin(_ next: GraphPlan) {
        field = nil
        held = nil
        start = positions
        plan = next
        progress = still || positions.count != next.positions.count ? 1 : 0
        moved = false
        if progress == 1 { positions = next.positions }
        if layout == .globe, !still { spin = SIMD2(1.1, 0) }
        fit()
        wake()
    }

    func preview() async {
        guard let shape, previews.isEmpty else { return }
        let made = await Task.detached(priority: .userInitiated) {
            Dictionary(uniqueKeysWithValues: GraphLayout.allCases.map { ($0, shape.plan($0, center: nil)) })
        }.value
        if shape.links == self.shape?.links { previews = made }
    }

    func resize(_ next: CGSize) {
        guard next != size, next.width > 1, next.height > 1 else { return }
        let first = size == .zero
        size = next
        if !moved { fit(slow: !first && progress == 1) }
    }

    func fit(slow: Bool = true) {
        guard size.width > 1, !plan.positions.isEmpty else { return }
        let places = layout == .organic && progress == 1 ? positions : plan.positions
        var low = SIMD2(Double.infinity, Double.infinity), high = -low
        for (index, place) in places.enumerated() {
            let margin = shape?.radii[index] ?? 0
            low = simd_min(low, SIMD2(place.x, place.y) - margin)
            high = simd_max(high, SIMD2(place.x, place.y) + margin)
        }
        for island in plan.islands {
            low = simd_min(low, island.center - island.radius)
            high = simd_max(high, island.center + island.radius)
        }
        if plan.radius > 0 {
            low = SIMD2(repeating: -plan.radius)
            high = SIMD2(repeating: plan.radius)
        }
        let edge = layout == .circle ? SIMD2(120.0, 78) : SIMD2(44, 66)
        let room = simd_max(SIMD2(size.width, size.height) - edge * 2, SIMD2(80, 80))
        let span = simd_max(high - low, SIMD2(60, 60))
        let scale = min(room.x / span.x, room.y / span.y, 3)
        let spare = max(size.width - edge.x * 2 - span.x * scale, 0)
        let shift = SIMD2(min(spare / 2, 80) / scale, 0)
        let next = GraphCamera(scale: scale, center: (low + high) / 2 - shift)
        fitted = next.scale
        moved = false
        go(to: next, slow: slow)
    }

    private func go(to next: GraphCamera, slow: Bool) {
        if slow, !still {
            cameraStart = camera
            cameraEnd = next
            cameraPart = 0
            wake()
        } else {
            camera = next
            cameraEnd = nil
        }
    }

    func zoom(by factor: Double, at point: CGPoint? = nil, slow: Bool = false) {
        let base = slow ? cameraEnd ?? camera : camera
        let scale = min(max(base.scale * factor, fitted * 0.3), max(fitted * 14, 4))
        let away = point.map { SIMD2($0.x - size.width / 2, $0.y - size.height / 2) } ?? .zero
        let next = GraphCamera(scale: scale, center: base.center + away / base.scale - away / scale)
        moved = true
        go(to: next, slow: slow)
    }

    func pan(_ x: Double, _ y: Double) {
        cameraEnd = nil
        camera.center -= SIMD2(x, y) / camera.scale
        moved = true
    }

    func rotate(_ x: Double, _ y: Double) {
        spin = .zero
        turn.x += x * 0.006
        turn.y = min(max(turn.y + y * 0.006, -1.4), 1.4)
    }

    func fling(_ x: Double, _ y: Double) {
        guard !still else { return }
        spin = SIMD2(x, y) * 0.36
        wake()
    }

    func hold(_ node: Int, at point: CGPoint) {
        let place = SIMD2(point.x - size.width / 2, point.y - size.height / 2) / camera.scale + camera.center
        if held == nil {
            progress = 1
            if let shape, shape.count <= 900 {
                field = ForceField(shape: shape, positions: positions.map { SIMD2($0.x, $0.y) })
            }
            moved = true
            wake()
        }
        held = node
        heat = 0.35
        field?.move(node, to: place)
        positions[node] = Point3(place.x, place.y, 0)
    }

    func release() { held = nil }

    func tick(_ time: Double) {
        let time = min(time, 0.05)
        if progress < 1, start.count == plan.positions.count {
            progress = min(progress + time / 0.95, 1)
            let part = Self.ease(progress)
            positions = zip(start, plan.positions).map { $0 + ($1 - $0) * part }
        }
        if let cameraEnd {
            cameraPart = min(cameraPart + time / (progress < 1 ? 0.95 : 0.35), 1)
            camera = cameraStart.mix(cameraEnd, Self.ease(cameraPart))
            if cameraPart == 1 { self.cameraEnd = nil }
        }
        if simd_length(spin) > 0.001 {
            turn.x += spin.x * time
            turn.y = min(max(turn.y + spin.y * time, -1.4), 1.4)
            spin *= pow(0.2, time)
            if simd_length(spin) < 0.02 { spin = .zero }
        }
        if field != nil {
            field?.step(heat, pinned: held)
            if let field { positions = field.positions.map { Point3($0.x, $0.y, 0) } }
            if held == nil { heat *= 0.96 }
            if heat < 0.012 { field = nil }
        }
    }

    private static func ease(_ part: Double) -> Double {
        part < 0.5 ? 4 * part * part * part : 1 - pow(-2 * part + 2, 3) / 2
    }

    private func turned(_ place: Point3) -> Point3 {
        guard turn != .zero else { return place }
        let x = place.x * cos(turn.x) + place.z * sin(turn.x)
        let z = place.z * cos(turn.x) - place.x * sin(turn.x)
        return Point3(x, place.y * cos(turn.y) - z * sin(turn.y), z * cos(turn.y) + place.y * sin(turn.y))
    }

    func placed(in size: CGSize) -> [Point3] {
        let deep = layout == .globe ? max(plan.radius, 1) * 3.4 : 0
        return positions.map { place in
            var place = turned(place)
            let near = deep > 0 ? deep / (deep - place.z) : 1
            place.x = (place.x * near - camera.center.x) * camera.scale + size.width / 2
            place.y = (place.y * near - camera.center.y) * camera.scale + size.height / 2
            return place
        }
    }

    func radius(_ node: Int) -> Double {
        (shape?.radii[node] ?? 0) * pow(camera.scale, 0.75)
    }

    func node(at point: CGPoint) -> Int? {
        guard let shape else { return nil }
        var best: (node: Int, gap: Double)?
        for (index, place) in placed(in: size).enumerated() where !hidden.contains(shape.slot[index]) {
            let away = hypot(place.x - point.x, place.y - point.y)
            let reach = max(radius(index) + 4, 9)
            let gap = away - (layout == .globe ? place.z * 0.02 : 0)
            if away <= reach, gap < best?.gap ?? .infinity { best = (index, gap) }
        }
        return best?.node
    }

    private func found() -> Set<Int>? {
        let words = query.split(separator: " ")
        guard !words.isEmpty, let data else { return nil }
        return Set(data.nodes.indices.filter { index in
            words.allSatisfy { data.nodes[index].path.replacing("_", with: " ").localizedStandardContains($0) }
        })
    }

    func toggle(_ slot: Int) {
        hidden.formSymmetricDifference([slot])
        spotlight = nil
    }
}
