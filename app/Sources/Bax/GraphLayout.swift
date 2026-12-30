import Foundation
import simd

typealias Point3 = SIMD3<Double>

nonisolated struct GraphData: Decodable, Equatable, Sendable {
    struct Node: Decodable, Equatable, Sendable {
        let path: String
        let title: String
        let created: Double
    }

    let nodes: [Node]
    let links: [[Int]]
}

nonisolated enum GraphLayout: String, CaseIterable, Identifiable, Sendable {
    case organic, islands, circle, orbit, spiral, globe

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var about: String {
        switch self {
        case .organic: "Linked notes pull together"
        case .islands: "One island for each folder"
        case .circle: "Folders on a ring, links across"
        case .orbit: "Notes by distance from the picked one"
        case .spiral: "Newest notes in the middle"
        case .globe: "Drag to turn it"
        }
    }

    var linkOpacity: Double {
        switch self {
        case .organic: 0.17
        case .orbit: 0.13
        case .islands, .circle: 0.1
        case .spiral, .globe: 0.08
        }
    }
}

nonisolated struct GraphGroup: Equatable, Sendable {
    let name: String
    let area: String
    var slot = 0
    let members: [Int]
}

nonisolated struct GraphKey: Equatable, Identifiable, Sendable {
    let slot: Int
    let name: String
    let count: Int
    var id: Int { slot }
}

nonisolated struct GraphPlan: Equatable, Sendable {
    struct Island: Equatable, Sendable {
        let center: SIMD2<Double>
        let radius: Double
        let slot: Int
        let name: String
    }

    struct Arc: Equatable, Sendable {
        let start: Double
        let end: Double
        let slot: Int
        let name: String
    }

    var positions: [Point3]
    var islands: [Island] = []
    var rings: [Double] = []
    var arcs: [Arc] = []
    var radius = 0.0
}

nonisolated struct GraphShape: Sendable {
    static let slots = 8

    let count: Int
    let links: [SIMD2<Int>]
    let neighbors: [[Int]]
    let radii: [Double]
    let groups: [GraphGroup]
    let keys: [GraphKey]
    let slot: [Int]
    let created: [Double]

    init(_ data: GraphData) {
        count = data.nodes.count
        let size = count
        links = data.links.compactMap { pair in
            guard pair.count == 2, pair[0] < size, pair[1] < size, pair[0] >= 0, pair[1] >= 0 else { return nil }
            return SIMD2(pair[0], pair[1])
        }
        var around = [[Int]](repeating: [], count: count)
        for link in links {
            around[link.x].append(link.y)
            around[link.y].append(link.x)
        }
        neighbors = around
        radii = around.map { min(3.4 + 1.25 * Double($0.count).squareRoot(), 17) }
        created = data.nodes.map(\.created)
        var made = Self.group(data.nodes.map { $0.path.split(separator: "/").dropLast().map(String.init) }, around)
        keys = Self.color(&made)
        groups = made
        var slots = [Int](repeating: Self.slots, count: count)
        for group in made { for member in group.members { slots[member] = group.slot } }
        slot = slots
    }

    private static func group(_ folders: [[String]], _ around: [[Int]]) -> [GraphGroup] {
        var found = Dictionary(grouping: folders.indices) { Array(folders[$0].prefix(1)) }
        var settled: Set<[String]> = []
        while let (key, members) = found
            .filter({ !settled.contains($0.key) && $0.value.count * 6 > folders.count && $0.value.count > 5 })
            .max(by: { ($0.value.count, $1.key.joined()) < ($1.value.count, $0.key.joined()) }) {
            settled.insert(key)
            let parts = Dictionary(grouping: members) { Array(folders[$0].prefix(key.count + 1)) }
            guard parts.count > 1 || parts.keys.first != key else { continue }
            found[key] = nil
            found.merge(parts) { $0 + $1 }
        }
        let sorted = found.sorted { ($1.value.count, $0.key.joined(separator: "/")) < ($0.value.count, $1.key.joined(separator: "/")) }
        return sorted.map { item in
            GraphGroup(
                name: name(item.key.last),
                area: name(item.key.first),
                members: item.value.sorted { (around[$1].count, $0) < (around[$0].count, $1) }
            )
        }
    }

    private static func color(_ groups: inout [GraphGroup]) -> [GraphKey] {
        let areas = groups.count > slots ? 2 : 0
        let own = slots - areas
        var rest: [String: Int] = [:]
        for group in groups.dropFirst(own) { rest[group.area, default: 0] += group.members.count }
        let shared = rest.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.prefix(areas).map(\.key)
        for index in groups.indices {
            groups[index].slot = index < own ? index : shared.firstIndex(of: groups[index].area).map { own + $0 } ?? slots
        }
        var keys = groups.prefix(own).map { GraphKey(slot: $0.slot, name: $0.name, count: $0.members.count) }
        for (index, area) in shared.enumerated() {
            keys.append(GraphKey(slot: own + index, name: "Other in \(area)", count: rest[area] ?? 0))
        }
        let left = groups.filter { $0.slot == slots }.reduce(0) { $0 + $1.members.count }
        if left > 0 { keys.append(GraphKey(slot: slots, name: "Everything else", count: left)) }
        return keys
    }

    static func name(_ folder: String?) -> String {
        guard let folder else { return "Top level" }
        let clean = folder.replacing(#/^\d+[_\-. ]+/#, with: "").replacing("_", with: " ")
        return clean.isEmpty ? folder : clean
    }

    func plan(_ layout: GraphLayout, center: Int?) -> GraphPlan {
        guard count > 0 else { return GraphPlan(positions: []) }
        return switch layout {
        case .organic: organic()
        case .islands: islands()
        case .circle: circle()
        case .orbit: orbit(center)
        case .spiral: spiral()
        case .globe: globe()
        }
    }

    private static let golden = Double.pi * (3 - 5.0.squareRoot())

    private func organic() -> GraphPlan {
        var start = [SIMD2<Double>](repeating: .zero, count: count)
        for (index, node) in groups.flatMap(\.members).enumerated() {
            let angle = Double(index) / Double(count) * 2 * .pi
            let reach = 90 + 12 * Double(index % 17)
            start[node] = SIMD2(cos(angle), sin(angle)) * reach
        }
        var field = ForceField(shape: self, positions: start)
        let steps = min(max(70_000_000 / (count * count), 60), 420)
        let decay = pow(0.001, 1 / Double(steps))
        var heat = 1.0
        for _ in 0..<steps {
            if Task.isCancelled { break }
            field.step(heat, pinned: nil)
            heat *= decay
        }
        return GraphPlan(positions: field.positions.map { Point3($0.x, $0.y, 0) })
    }

    private func islands() -> GraphPlan {
        var plan = GraphPlan(positions: .init(repeating: .zero, count: count))
        let gap = 11.0
        for group in groups {
            guard let hub = group.members.first else { continue }
            let core = pow((radii[hub] + 2) / gap, 2)
            let radius = gap * (Double(group.members.count) + core).squareRoot() + 13
            var spot = SIMD2<Double>.zero
            search: for reach in stride(from: 0.0, to: 100_000, by: 9) {
                for turn in 0..<48 {
                    let angle = Double(turn) / 48 * 2 * .pi + reach * 0.01
                    let trial = SIMD2(cos(angle) * 1.25, sin(angle)) * reach
                    if plan.islands.allSatisfy({ simd_distance($0.center, trial) >= $0.radius + radius + 24 }) {
                        spot = trial
                        break search
                    }
                }
            }
            for (index, node) in group.members.enumerated() where index > 0 {
                let angle = Double(index) * Self.golden
                let reach = gap * (Double(index) + core).squareRoot()
                plan.positions[node] = Point3(cos(angle) * reach, sin(angle) * reach, 0)
            }
            for node in group.members { plan.positions[node] += Point3(spot.x, spot.y, 0) }
            plan.islands.append(.init(center: spot, radius: radius, slot: group.slot, name: group.name))
        }
        return plan
    }

    private func circle() -> GraphPlan {
        var plan = GraphPlan(positions: .init(repeating: .zero, count: count))
        let space = 1.6
        let places = Double(count) + space * Double(groups.count)
        let radius = max(places * 12 / (2 * .pi), 80)
        var place = 0.0
        let angle = { (place: Double) in place / places * 2 * .pi - .pi / 2 }
        for group in groups {
            let start = place
            for node in group.members {
                plan.positions[node] = Point3(cos(angle(place)) * radius, sin(angle(place)) * radius, 0)
                place += 1
            }
            plan.arcs.append(.init(start: angle(start - 0.4), end: angle(place - 0.6), slot: group.slot, name: group.name))
            place += space
        }
        plan.radius = radius
        return plan
    }

    private func orbit(_ center: Int?) -> GraphPlan {
        var plan = GraphPlan(positions: .init(repeating: .zero, count: count))
        let middle = center ?? neighbors.indices.max { neighbors[$0].count < neighbors[$1].count } ?? 0
        var angles = [Double](repeating: 0, count: count)
        var seen = Set([middle])
        var level = [middle]
        var reach = 0.0
        while seen.count < count {
            var next: [Int] = []
            for node in level {
                for other in neighbors[node].sorted(by: { (slot[$0], $0) < (slot[$1], $1) }) where seen.insert(other).inserted {
                    next.append(other)
                }
            }
            if next.isEmpty {
                next = (0..<count).filter { !seen.contains($0) }
                seen.formUnion(next)
            }
            reach = max(reach + 78, Double(next.count) * 13 / (2 * .pi))
            let turn = level.count == 1 ? -Double.pi / 2 : angles[level[0]]
            for (index, node) in next.enumerated() {
                angles[node] = turn + Double(index) / Double(next.count) * 2 * .pi
                plan.positions[node] = Point3(cos(angles[node]) * reach, sin(angles[node]) * reach, 0)
            }
            plan.rings.append(reach)
            level = next
        }
        return plan
    }

    private func spiral() -> GraphPlan {
        var plan = GraphPlan(positions: .init(repeating: .zero, count: count))
        let order = (0..<count).sorted { (created[$1], $0) < (created[$0], $1) }
        for (index, node) in order.enumerated() {
            let reach = 14 * (Double(index) + 0.4).squareRoot()
            let angle = Double(index) * Self.golden
            plan.positions[node] = Point3(cos(angle) * reach, sin(angle) * reach, 0)
        }
        return plan
    }

    private func globe() -> GraphPlan {
        var plan = GraphPlan(positions: .init(repeating: .zero, count: count))
        let radius = max(12 * Double(count).squareRoot(), 60)
        for (index, node) in groups.flatMap(\.members).enumerated() {
            let height = 1 - 2 * (Double(index) + 0.5) / Double(count)
            let wide = (1 - height * height).squareRoot()
            let angle = Double(index) * Self.golden
            plan.positions[node] = Point3(cos(angle) * wide, height, sin(angle) * wide) * radius
        }
        plan.radius = radius
        return plan
    }
}

nonisolated struct ForceField: Sendable {
    private(set) var positions: [SIMD2<Double>]
    private var speeds: [SIMD2<Double>]
    private let links: [SIMD2<Int>]
    private let pull: [Double]
    private let share: [Double]
    private let radii: [Double]

    init(shape: GraphShape, positions: [SIMD2<Double>]) {
        self.positions = positions
        speeds = .init(repeating: .zero, count: positions.count)
        links = shape.links
        radii = shape.radii
        let degree = shape.neighbors.map { Double(max($0.count, 1)) }
        pull = shape.links.map { 1 / min(degree[$0.x], degree[$0.y]) }
        share = shape.links.map { degree[$0.x] / (degree[$0.x] + degree[$0.y]) }
    }

    mutating func move(_ node: Int, to place: SIMD2<Double>) {
        positions[node] = place
        speeds[node] = .zero
    }

    mutating func step(_ heat: Double, pinned: Int?) {
        for (index, link) in links.enumerated() {
            let way = positions[link.y] + speeds[link.y] - positions[link.x] - speeds[link.x]
            let length = max(simd_length(way), 0.01)
            let want = 30 + radii[link.x] + radii[link.y]
            let force = way * ((length - want) / length * heat * pull[index])
            speeds[link.y] -= force * share[index]
            speeds[link.x] += force * (1 - share[index])
        }
        let count = positions.count
        positions.withUnsafeBufferPointer { places in
            radii.withUnsafeBufferPointer { sizes in
                speeds.withUnsafeMutableBufferPointer { speeds in
                    for a in 0..<count {
                        let from = places[a]
                        let size = sizes[a]
                        var total = SIMD2<Double>.zero
                        for b in (a + 1)..<max(count, a + 1) {
                            var way = places[b] - from
                            if way.x == 0 && way.y == 0 { way = SIMD2(0.1, Double(b % 7) * 0.1) }
                            let square = way.x * way.x + way.y * way.y
                            if square > 640_000 { continue }
                            var push = 62 * heat / max(square, 40)
                            let near = size + sizes[b] + 4
                            if square < near * near {
                                let length = square.squareRoot()
                                push += (near - length) / length * 0.3
                            }
                            total -= way * push
                            speeds[b] += way * push
                        }
                        speeds[a] += total
                    }
                }
            }
        }
        for node in 0..<count {
            speeds[node] -= positions[node] * (0.055 * heat)
            speeds[node] *= 0.6
            if node == pinned {
                speeds[node] = .zero
            } else {
                positions[node] += speeds[node]
            }
        }
    }
}
