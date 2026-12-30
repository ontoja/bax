import SwiftUI

nonisolated enum PriceArt {
    static let glyphs: [Character: [String]] = [
        "$": ["..#..", ".####", "#.#..", ".###.", "..#.#", "####.", "..#.."],
        "0": [".###.", "#...#", "#..##", "#.#.#", "##..#", "#...#", ".###."],
        "1": ["..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."],
        "2": [".###.", "#...#", "....#", "..##.", ".#...", "#....", "#####"],
        "4": ["...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."],
        "5": ["#####", "#....", "####.", "....#", "....#", "#...#", ".###."],
        "9": [".###.", "#...#", "#...#", ".####", "....#", "....#", ".###."],
        "F": ["#####", "#....", "#....", "####.", "#....", "#....", "#...."],
        "R": ["####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"],
        "E": ["#####", "#....", "#....", "####.", "#....", "#....", "#####"],
    ]

    static let coins = [
        [".ggg.", "ghggs", "ghggs", "ghggs", ".gss."],
        [".g.", "ghs", "ghs", "ghs", ".s."],
        ["s", "s", "s", "s", "s"],
        [".g.", "ghs", "ghs", "ghs", ".s."],
    ]

    static let shackle = ["..#####..", ".##...##.", ".##...##.", ".##...##.", ".##...##."]
    static let lock = ["#########", "#########", "####.####", "####.####", "#########", "#########"]

    static func add(_ rows: [String], to shapes: inout [Character: Path], at origin: CGPoint, pixel: CGFloat) {
        for (y, row) in rows.enumerated() {
            for (x, cell) in row.enumerated() where cell != "." {
                shapes[cell, default: Path()].addRect(CGRect(x: origin.x + CGFloat(x) * pixel, y: origin.y + CGFloat(y) * pixel, width: pixel, height: pixel))
            }
        }
    }
}

struct FreeShow: View {
    static let height: CGFloat = 210
    static let reveal = 2.0

    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date.now
    @State private var over = false

    var body: some View {
        TimelineView(.animation(minimumInterval: over ? 0.28 : 1.0 / 40, paused: still)) { context in
            FreeScene(time: still ? FreeScene.length : context.date.timeIntervalSince(start))
        }
        .frame(height: Self.height)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
        .clipShape(.rect(cornerRadius: 18))
        .contentShape(.rect)
        .onTapGesture {
            guard over else { return }
            start = .now.addingTimeInterval(-FreeScene.flip)
            over = false
        }
        .task(id: start) {
            try? await Task.sleep(for: .seconds(FreeScene.length + start.timeIntervalSinceNow))
            if !Task.isCancelled { over = true }
        }
        .accessibilityHidden(true)
    }
}

struct FreeScene: View {
    static let flip = 1.9
    static let length = 5.2

    let time: Double

    private static let pixel: CGFloat = 4
    private static let gold = Color(light: 0xEFB02E, dark: 0xF0B53A)
    private static let shine = Color(light: 0xFFE08A, dark: 0xFFE39A)
    private static let bronze = Color(light: 0xB97A12, dark: 0xB97A12)

    var body: some View {
        SwiftUI.Canvas { context, size in
            let entry = 1 - pow(1 - min(time / 0.9, 1), 3)
            let left = size.width / 2 - 124 - (1 - entry) * (size.width / 2 + 170)
            let calm = max(0, 1 - time / Self.length)
            let bob = sin(time * 4) * 5 * calm
            coins(context, size: size, from: CGPoint(x: left + 170, y: 96))
            tag(context, center: CGPoint(x: left + 170, y: 102 + bob * 0.6), hand: CGPoint(x: left + 58, y: 116 + bob - hop), calm: calm)
            ghost(context, at: CGPoint(x: left, y: 76 + bob - hop))
        }
    }

    private var hop: Double {
        let since = time - Self.flip - 0.3
        return since > 0 && since < 1.35 ? abs(sin(since / 0.45 * .pi)) * 24 : 0
    }

    private func ghost(_ context: GraphicsContext, at origin: CGPoint) {
        let happy = time > Self.flip + 0.25 && time < Self.length
        let tick = Int(time / (happy ? 0.14 : 0.28))
        let watching = time > 0.8 && time <= Self.flip + 0.25
        GhostFrame.paint(context, at: origin, pixel: Self.pixel, mood: happy ? .happy : .idle,
                         gaze: watching ? CGSize(width: 1, height: 0) : .zero, tick: tick, scarf: .home)
        GhostFrame.dress(context, at: origin, pixel: Self.pixel, Wardrobe.shared.worn)
    }

    private func tag(_ base: GraphicsContext, center: CGPoint, hand: CGPoint, calm: Double) {
        let cell: CGFloat = 5
        let size = CGSize(width: cell * 31, height: cell * 13)
        let turn = min(max((time - Self.flip) / 0.4, 0), 1)
        let free = turn >= 0.5
        let since = time - Self.flip - 0.4
        let pop = since > 0 ? 1 + 0.22 * exp(-since * 5) * cos(since * 18) : 1
        let step = countdown
        let shake = step.fresh < 0.12 && !free ? 4.0 : 0
        let swing = sin(time * 6) * 9 * calm * exp(-max(0, time - 0.5) * 1.4)

        let width = max(0.03, abs(cos(turn * .pi))) * pop
        let hole = CGPoint(x: center.x - (size.width / 2 - 12) * width, y: center.y)
        var string = Path()
        string.move(to: hand)
        string.addQuadCurve(to: hole, control: CGPoint(x: (hand.x + hole.x) / 2, y: max(hand.y, hole.y) + 14 * width))
        base.stroke(string, with: .color(Theme.muted), lineWidth: 2)

        var context = base
        context.translateBy(x: center.x + (step.at % 2 == 0 ? shake : -shake), y: center.y)
        context.rotate(by: .degrees(swing + shake / 2))
        context.scaleBy(x: width, y: pop)
        let corner = CGPoint(x: -size.width / 2, y: -size.height / 2)
        var plate = Path()
        plate.addRect(CGRect(x: corner.x + cell, y: corner.y, width: size.width - cell * 2, height: size.height))
        plate.addRect(CGRect(x: corner.x, y: corner.y + cell, width: cell, height: size.height - cell * 2))
        plate.addRect(CGRect(x: -corner.x - cell, y: corner.y + cell, width: cell, height: size.height - cell * 2))
        let crisp = FillStyle(antialiased: false)
        context.fill(plate, with: .color(free ? Theme.scarf : Theme.button), style: crisp)
        context.fill(Path(CGRect(x: corner.x + cell * 2, y: -cell / 2, width: cell, height: cell)), with: .color(Theme.card), style: crisp)

        let text = free ? "FREE" : step.text
        let wide = CGFloat(text.count * 6 - 1) * cell
        var shapes: [Character: Path] = [:]
        for (at, letter) in text.enumerated() {
            PriceArt.add(PriceArt.glyphs[letter] ?? [], to: &shapes, at: CGPoint(x: cell * 1.5 - wide / 2 + CGFloat(at * 6) * cell, y: -cell * 3.5), pixel: cell)
        }
        if let ink = shapes["#"] { context.fill(ink, with: .color(free ? .white : Theme.text), style: crisp) }
    }

    private var countdown: (text: String, at: Int, fresh: Double) {
        let prices = ["$20", "$15", "$9", "$4", "$0"]
        let passed = max(0, (time - 0.9) / 0.2)
        let at = min(Int(passed), prices.count - 1)
        let fresh = at == 0 || passed >= Double(prices.count) ? 1 : (passed - Double(at)) * 0.2
        return (prices[at], at, fresh)
    }

    private func coins(_ context: GraphicsContext, size: CGSize, from source: CGPoint) {
        let pixel: CGFloat = 3
        let floor = size.height - pixel * 5 - 10
        let pull = 900.0
        var shapes: [Character: Path] = [:]
        for index in 0..<44 {
            let age = time - Self.flip - 0.2 - Double(index) * 0.014
            guard age > 0 else { continue }
            let (a, b, c) = (Self.noise(index, 1), Self.noise(index, 2), Self.noise(index, 3))
            let speed = CGSize(width: (a * 2 - 1) * 270, height: -(250 + b * 190))
            let drop = Double(floor - source.y)
            let land = (-speed.height + (speed.height * speed.height + 2 * pull * drop).squareRoot()) / pull
            let lift = (speed.height + pull * land) * 0.34
            let rest = land + 2 * lift / pull
            let clock = min(age, rest)
            let y = clock < land
                ? source.y + speed.height * clock + pull * clock * clock / 2
                : floor - lift * (clock - land) + pull * (clock - land) * (clock - land) / 2
            let reach = min(clock, land) + max(0, clock - land) * 0.45
            let (near, far) = (CGFloat(12), size.width - 27)
            let flown = source.x + speed.width * reach
            let x = min(max(flown > far ? 2 * far - flown : flown < near ? 2 * near - flown : flown, near), far)
            let art = PriceArt.coins[age < rest ? Int(age * 16 + c * 4) % 4 : 0]
            let inset = CGFloat(5 - art[0].count) / 2 * pixel
            PriceArt.add(art, to: &shapes, at: CGPoint(x: x + inset, y: min(y, floor)), pixel: pixel)
        }
        for (cell, color) in [("g", Self.gold), ("h", Self.shine), ("s", Self.bronze)] as [(Character, Color)] {
            if let path = shapes[cell] { context.fill(path, with: .color(color), style: FillStyle(antialiased: false)) }
        }
    }

    private static func noise(_ index: Int, _ salt: Int) -> Double {
        let value = sin(Double(index * 127 + salt * 311)) * 43758.5453
        return value - value.rounded(.down)
    }
}
