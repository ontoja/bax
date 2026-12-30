import SwiftUI

struct House: Identifiable, Equatable {
    let id: String
    let name: String
    let note: String
    var chats = 0
    var working = false
    var lot = false

    var floors: Int { chats < 3 ? 1 : chats < 9 ? 2 : 3 }
}

enum HouseArt {
    static let width = 21

    static func height(_ floors: Int) -> Int { 8 + 7 * floors }

    static func rows(floors: Int, lit: Int, open: Bool) -> [String] {
        var grid = [[Character]](repeating: [Character](repeating: ".", count: width), count: height(floors))
        for y in 0 ..< 5 { for x in 15 ... 17 { grid[y][x] = y == 0 || x != 16 ? "#" : "c" } }
        var before = 0
        for y in 0 ..< 7 {
            let half = min(10, 1 + y * 3 / 2)
            for x in -half ... half { grid[y][10 + x] = abs(x) >= before || y == 6 ? "#" : x > half - 4 ? "R" : "r" }
            before = half
        }
        var lamps = lit
        for floor in (0 ..< floors).reversed() {
            let top = 7 + floor * 7
            let ground = floor == floors - 1
            for y in top ..< top + 7 { for x in 2 ... 18 { grid[y][x] = x == 2 || x == 18 ? "#" : x == 17 || (y == top && floor > 0) ? "W" : "w" } }
            for left in ground ? [4, 14] : [9, 4, 14] {
                for y in top + 2 ... top + 4 { for x in left ... left + 2 { grid[y][x] = lamps > 0 ? "y" : "n" } }
                lamps -= 1
            }
            guard ground else { continue }
            for y in top + 1 ... top + 6 { for x in 8 ... 12 { grid[y][x] = y == top + 1 || x == 8 || x == 12 ? "#" : open ? "y" : "d" } }
            if !open { grid[top + 4][11] = "y" }
        }
        for x in 2 ... 18 { grid[height(floors) - 1][x] = "#" }
        return grid.map { String($0) }
    }

    static func draw(_ context: GraphicsContext, _ house: House, foot: CGPoint, pixel: CGFloat, open: Bool = false) {
        let color = Tint.of(house.id)
        let wall = color.mix(with: .white, by: 0.7)
        context.sprite(
            rows(floors: house.floors, lit: house.chats, open: open),
            at: CGPoint(x: (foot.x - CGFloat(width) * pixel / 2).rounded(), y: foot.y - CGFloat(height(house.floors)) * pixel), pixel: pixel,
            colors: [
                "r": color, "R": color.mix(with: .black, by: 0.24), "c": color.mix(with: .black, by: 0.4), "w": wall, "W": wall.mix(with: .black, by: 0.16),
                "d": color.mix(with: .black, by: 0.4), "n": Color(light: 0x4A5470, dark: 0x3A4259), "y": Tint.lamp,
            ]
        )
    }

    static let tree = [
        "...#####...", "..#ggggg#..", ".#ggggggG#.", "#ggggggGGG#", "#gggggggGG#", "#ggggggGGG#", ".#ggggGGG#.", "..##GGG##..", "....#t#....",
        "....#t#....", "....#t#....", "....#t#....",
    ]
    static let leaf = Color(light: 0x7DAA5C, dark: 0x5A8447)
}

struct HouseIcon: View {
    let house: House
    var pixel: CGFloat = 2
    var open = false

    var body: some View {
        SwiftUI.Canvas { context, size in
            HouseArt.draw(context, house, foot: CGPoint(x: size.width / 2, y: size.height), pixel: pixel, open: open)
        }
        .frame(width: CGFloat(HouseArt.width) * pixel, height: CGFloat(HouseArt.height(house.floors)) * pixel)
        .accessibilityHidden(true)
    }
}

struct StreetPlan: Equatable {
    static let inset: CGFloat = 16
    let width: CGFloat
    let count: Int

    static func room(_ width: CGFloat) -> Int { max(2, Int((width - 2 * inset) / 170)) }
    var column: CGFloat { min(214, (width - 2 * Self.inset) / CGFloat(max(1, count))) }
    var left: CGFloat { (width - column * CGFloat(count)) / 2 }
    func house(_ at: Int) -> CGFloat { left + column * (CGFloat(at) + 0.5) + 30 }
    func ghost(_ at: Int) -> CGFloat { house(at) - 86 }
}

struct StreetHero: View {
    @State private var opened = Date.now
    @State private var width: CGFloat = 0
    @State private var pointed: Int?
    @State private var walk = Walk()
    let houses: [House]
    let enter: (House) -> Void

    struct Walk: Equatable {
        var from: CGFloat = -50
        var onto = 0
        var left = Date.now.addingTimeInterval(0.35)
    }

    var body: some View {
        let shown = lineup
        let plan = StreetPlan(width: width, count: shown.count)
        Diorama(height: StreetScene.height, length: 2.4, lively: shown.contains(where: \.working), wake: Wake(walk: walk, pointed: pointed, houses: shown)) { beat in
            StreetScene(
                time: beat.time, houses: shown, plan: plan, pointed: pointed, walk: beat.since(walk.left), from: walk.from, onto: walk.onto,
                age: beat.since(opened)
            )
        } front: {
            HStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { at, house in
                    Button { enter(house) } label: {
                        VStack(spacing: 2) {
                            Spacer(minLength: 0)
                            Text(house.name).font(.system(size: 14, weight: .semibold))
                            Text(house.note).font(Theme.small).foregroundStyle(Theme.muted)
                        }
                        .lineLimit(1)
                        .padding(.leading, 60)
                        .padding(.bottom, 16)
                        .frame(width: plan.column)
                        .frame(maxHeight: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .onHover { if $0 { point(at, plan) } else if pointed == at { pointed = nil } }
                }
            }
            .padding(.leading, max(0, plan.left))
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    private struct Wake: Equatable {
        let walk: Walk
        let pointed: Int?
        let houses: [House]
    }

    private var lineup: [House] {
        let room = StreetPlan.room(width)
        let mine = houses.filter { !$0.lot }.prefix(room - 1)
        return Array(mine) + houses.filter(\.lot).prefix(mine.isEmpty ? room : 1)
    }

    private func point(_ at: Int, _ plan: StreetPlan) {
        pointed = at
        guard at != walk.onto else { return }
        let now = StreetScene.place(plan, from: walk.from, onto: walk.onto, after: Date.now.timeIntervalSince(walk.left)).x
        walk = Walk(from: now, onto: at, left: .now)
    }
}

struct StreetScene: View {
    static let height: CGFloat = 268

    let time: Double
    let houses: [House]
    let plan: StreetPlan
    let pointed: Int?
    let walk: Double
    let from: CGFloat
    let onto: Int
    let age: Double

    static func place(_ plan: StreetPlan, from: CGFloat, onto: Int, after: Double) -> (x: CGFloat, part: Double) {
        let end = plan.ghost(min(onto, max(0, plan.count - 1)))
        let part = min(1, max(0, after / min(1.1, 0.3 + abs(end - from) / 460)))
        return (from + (end - from) * Motion.smooth(part), part)
    }

    var body: some View {
        SwiftUI.Canvas { context, size in
            let ground = size.height - 74
            if plan.left > 84 {
                for (at, x) in [plan.left / 2 - 6, size.width - plan.left / 2 + 6].enumerated() { tree(context, x: x, ground: ground, delay: 0.1 + Double(at) * 0.5) }
            }
            for (at, house) in houses.enumerated() { draw(context, house, at, ground: ground) }
            let strip = CGRect(x: -8, y: ground, width: size.width + 16, height: 14)
            Weight(color: HouseArt.leaf, unit: 4, handle: 0).draw(context, strip)
            for at in 0 ..< Int(size.width / 37) {
                let x = CGFloat(at * 37 + at * 53 % 29)
                context.fill(Path(CGRect(x: x, y: ground - 4, width: 4, height: 4)), with: .color(HouseArt.leaf))
            }
            guard !houses.isEmpty else { return }
            let (x, part) = Self.place(plan, from: from, onto: onto, after: walk)
            let moving = walk > 0 && part < 1
            let steps = moving ? abs(sin(walk * 13)) * 7 : 0
            let end = plan.ghost(min(onto, houses.count - 1))
            let arrived = part >= 1 && walk < 2.1
            Motion.ghost(
                context, feet: CGPoint(x: x, y: ground - steps), pixel: 3.5, mood: arrived ? .happy : .idle,
                gaze: CGSize(width: moving ? (end > from ? 1 : -1) : pointed == nil ? 0 : 1, height: 0), time: time
            )
        }
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ house: House, _ at: Int, ground: CGFloat) {
        let grown = Motion.spring(age - 0.15 - Double(at) * 0.14)
        guard grown > 0 else { return }
        let pixel: CGFloat = 5
        let x = plan.house(at)
        var context = context
        context.clip(to: Path(CGRect(x: 0, y: -60, width: plan.width, height: ground + 60)))
        if house.lot {
            context.opacity = min(1, grown)
            return context.dashed(CGRect(x: x - 42, y: ground - 74, width: 84, height: 76), near: pointed == at)
        }
        let tall = CGFloat(HouseArt.height(house.floors)) * pixel
        HouseArt.draw(context, house, foot: CGPoint(x: x, y: ground + tall * abs(1 - grown)), pixel: pixel, open: pointed == at)
        guard house.working else { return }
        for puff in 0 ..< 4 {
            let part = (time * 0.45 + Double(puff) / 4).truncatingRemainder(dividingBy: 1)
            let side = 6 + 8 * part
            let spot = CGRect(x: x + 27 + 16 * part + 4 * sin(part * 9), y: ground - tall - 8 - 44 * part, width: side, height: side)
            context.fill(Path(spot), with: .color(Theme.faint.opacity(0.8 * (1 - part))))
        }
    }

    private func tree(_ context: GraphicsContext, x: CGFloat, ground: CGFloat, delay: Double) {
        let grown = Motion.spring(age - delay)
        guard grown > 0 else { return }
        var context = context
        context.clip(to: Path(CGRect(x: 0, y: -60, width: plan.width, height: ground + 60)))
        let tall = CGFloat(HouseArt.tree.count) * 5
        context.sprite(
            HouseArt.tree, at: CGPoint(x: (x - 27).rounded(), y: ground - tall * (1 - abs(1 - grown))), pixel: 5,
            colors: ["g": HouseArt.leaf, "G": HouseArt.leaf.mix(with: .black, by: 0.2), "t": Color(light: 0x8A6242, dark: 0x6E4E36)]
        )
    }
}
