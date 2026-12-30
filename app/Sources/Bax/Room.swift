import SwiftUI

struct Pen {
    let context: GraphicsContext
    let pixel: CGFloat

    func callAsFunction(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ color: Color) {
        let box = CGRect(x: CGFloat(x) * pixel, y: CGFloat(y) * pixel, width: CGFloat(width) * pixel, height: CGFloat(height) * pixel)
        context.fill(Path(box), with: .color(color), style: FillStyle(antialiased: false))
    }

    func panel(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ color: Color, shade: Color? = nil) {
        self(x + 1, y, width - 2, height, Theme.ghostLine)
        self(x, y + 1, width, height - 2, Theme.ghostLine)
        self(x + 1, y + 1, width - 2, height - 2, color)
        guard let shade else { return }
        self(x + 1, y + height - 2, width - 2, 1, shade)
        self(x + width - 2, y + 1, 1, height - 2, shade)
    }
}

enum Prop: Equatable {
    case box(asleep: Bool)
    case boxFront
    case lamp(lit: Bool)
    case mirror(Outfit, happy: Bool)
    case computer(ready: Bool)
    case door(Mode)
    case shelf(full: Bool)
    case ladder(used: Bool)
    case chair

    private static let wood = Color(light: 0xC9925A, dark: 0xB07E4B)
    private static let woodShade = Color(light: 0xA06F3D, dark: 0x85592F)
    private static let hollow = Color(light: 0x6E4A28, dark: 0x4B3019)
    private static let card = Color(light: 0xDDB27C, dark: 0xC49A66)
    private static let cardShade = Color(light: 0xBC8D55, dark: 0x9E7544)
    private static let glow = Color(light: 0xF6C445, dark: 0xF2BE3F)
    private static let warm = Color(light: 0xFBE3A0, dark: 0xF1D07C)
    private static let metal = Color(light: 0xB9BDCA, dark: 0x8D91A0)
    private static let metalShade = Color(light: 0x8E93A3, dark: 0x6A6E7C)
    private static let glass = Color(light: 0xDCE9F2, dark: 0x3A4A57)
    private static let shine = Color(light: 0xFFFFFF, dark: 0x5C7181)
    private static let screen = Color(light: 0x24262E, dark: 0x121318)
    private static let sofa = Color(light: 0x4F86C9, dark: 0x4678B8)
    private static let sofaShade = Color(light: 0x35639C, dark: 0x30588C)
    private static let leaf = Color(light: 0x4E9A5B, dark: 0x4A9157)

    var size: (width: Int, height: Int) {
        switch self {
        case .box, .boxFront: (30, 36)
        case .lamp: (30, 32)
        case .mirror: (22, 36)
        case .computer: (26, 28)
        case .door: (28, 34)
        case .shelf: (26, 31)
        case .ladder: (14, 38)
        case .chair: (52, 26)
        }
    }

    var pace: Double? {
        switch self {
        case .box(let asleep): asleep ? 0.3 : nil
        case .lamp(let lit): lit ? 0.6 : nil
        case .mirror, .door(.ask): 0.28
        case .computer(let ready): ready ? 0.2 : 0.4
        case .boxFront, .door, .shelf, .ladder, .chair: nil
        }
    }

    func draw(_ pen: Pen, tick: Int) {
        switch self {
        case .box(let asleep):
            pen(4, 24, 22, 4, Self.hollow)
            if asleep { Self.snore(pen, tick) }
        case .boxFront: Self.front(pen)
        case .lamp(let lit): Self.lamp(pen, lit, tick)
        case .mirror(let outfit, let happy): Self.mirror(pen, outfit, happy, tick)
        case .computer(let ready): Self.computer(pen, ready, tick)
        case .door(let mode): Self.door(pen, mode, tick)
        case .shelf(let full): Self.shelf(pen, full)
        case .ladder(let used): Self.ladder(pen, used)
        case .chair: Self.chair(pen)
        }
    }

    private static func snore(_ pen: Pen, _ tick: Int) {
        for at in 0..<2 {
            let rise = (tick + at * 9) % 18
            let (x, y) = (23 + rise / 6 + (rise / 3 % 2), 13 - rise * 2 / 3)
            let ink = Theme.muted.opacity(1 - Double(rise) / 18)
            pen(x, y, 4, 1, ink)
            pen(x + 2, y + 1, 1, 1, ink)
            pen(x + 1, y + 2, 1, 1, ink)
            pen(x, y + 3, 4, 1, ink)
        }
    }

    private static func front(_ pen: Pen) {
        pen.panel(3, 25, 24, 11, card, shade: cardShade)
        pen.panel(0, 23, 7, 4, card)
        pen.panel(23, 23, 7, 4, card)
        pen(13, 26, 4, 4, cardShade)
        pen(6, 31, 6, 2, Theme.scarf)
        pen(6, 31, 2, 2, Theme.scarfShade)
    }

    private static func lamp(_ pen: Pen, _ lit: Bool, _ tick: Int) {
        if lit {
            for row in 0..<6 {
                let reach = 5 + row * 2
                for at in 0...(reach / 2) {
                    let (x, y) = (-reach + at * 4 + row % 2 * 2, 10 + row * 3)
                    guard x <= reach, abs(x) > 1 else { continue }
                    pen(14 + x, y, 1, 1, glow.opacity((row + at + tick) % 3 == 0 ? 0.35 : 0.75))
                }
            }
        }
        pen(14, 8, 2, 21, metalShade)
        pen(14, 8, 1, 21, metal)
        for (row, width) in [6, 8, 8, 10, 10, 12, 12].enumerated() {
            pen(15 - width / 2 - 1, row + 1, width + 2, 1, Theme.ghostLine)
            pen(15 - width / 2, row + 1, width, 1, lit ? glow : metalShade)
            pen(15 - width / 2, row + 1, 2, 1, lit ? warm : metal)
        }
        pen(12, 0, 6, 1, Theme.ghostLine)
        pen(8, 8, 14, 1, Theme.ghostLine)
        pen(19, 9, 1, lit ? 5 : 3, metalShade)
        pen(19, lit ? 14 : 12, 1, 1, Theme.scarf)
        pen.panel(10, 29, 10, 3, metal, shade: metalShade)
    }

    private static func mirror(_ pen: Pen, _ outfit: Outfit, _ happy: Bool, _ tick: Int) {
        pen.panel(0, 0, 22, 34, wood, shade: woodShade)
        pen(2, 2, 18, 30, Theme.ghostLine)
        pen(3, 3, 16, 28, glass)
        pen(3, 34, 3, 2, woodShade)
        pen(16, 34, 3, 2, woodShade)
        for at in 0..<4 { pen(5 + at, 8 - at, 1, 2, shine) }
        for at in 0..<2 { pen(8 + at, 8 - at, 1, 2, shine) }
        let origin = CGPoint(x: 3 * pen.pixel, y: 12 * pen.pixel)
        GhostFrame.paint(pen.context, at: origin, pixel: pen.pixel, mood: happy ? .happy : .idle, gaze: CGSize(width: -1, height: 0), tick: tick, scarf: .home)
        GhostFrame.dress(pen.context, at: origin, pixel: pen.pixel, outfit)
    }

    private static func computer(_ pen: Pen, _ ready: Bool, _ tick: Int) {
        pen(3, 21, 2, 7, woodShade)
        pen(21, 21, 2, 7, woodShade)
        pen.panel(0, 18, 26, 4, wood, shade: woodShade)
        pen(11, 14, 4, 4, metalShade)
        pen(8, 17, 10, 1, metalShade)
        pen.panel(3, 0, 20, 15, metal, shade: metalShade)
        pen(5, 2, 16, 10, screen)
        guard ready else {
            if tick / 2 % 2 == 0 { pen(7, 4, 2, 1, Theme.faint) }
            return
        }
        let widths = [9, 5, 11, 7]
        let typed = tick % 34
        for (row, width) in widths.enumerated() {
            let shown = min(max(typed - widths.prefix(row).reduce(0, +) * 2 / 3, 0) * 3 / 2, width)
            guard shown > 0 else { continue }
            pen(7, 3 + row * 2, shown, 1, row % 2 == 0 ? Theme.scarf : Color(light: 0x7FB6F0, dark: 0x7FB6F0))
        }
    }

    private static func door(_ pen: Pen, _ mode: Mode, _ tick: Int) {
        pen.panel(4, 0, 18, 35, woodShade)
        pen(6, 2, 14, 32, mode == .ask || mode == .plan ? hollow : warm)
        switch mode {
        case .ask, .plan:
            pen(7, 3, 12, 31, wood)
            pen(9, 19, 8, 12, woodShade)
            pen(10, 20, 6, 10, wood)
            pen(9, 5, 8, 10, mode == .plan ? Theme.ghostLine : woodShade)
            pen(10, 6, 6, 8, mode == .plan ? glass : wood)
            if mode == .plan { pen(11, 7, 1, 3, shine) }
            pen(8, 16, 1, 2, glow)
            if mode == .ask, tick % 6 < 2 {
                pen(2, 13, 2, 1, Theme.scarf)
                pen(1, 16, 2, 1, Theme.scarf)
                pen(2, 19, 2, 1, Theme.scarf)
            }
        case .edits:
            pen(12, 2, 8, 32, Theme.ghostLine)
            pen(13, 3, 7, 31, wood)
            pen(15, 6, 3, 9, woodShade)
            pen(15, 19, 3, 11, woodShade)
            pen(14, 16, 1, 2, glow)
        case .auto:
            pen.panel(19, 1, 6, 34, wood, shade: woodShade)
            pen(21, 16, 1, 2, glow)
            pen(8, 30, 8, 1, glow.opacity(0.6))
            pen(9, 26, 5, 1, glow.opacity(0.4))
        }
    }

    private static func shelf(_ pen: Pen, _ full: Bool) {
        pen.panel(0, 0, 26, 30, wood, shade: woodShade)
        pen(2, 30, 3, 1, woodShade)
        pen(21, 30, 3, 1, woodShade)
        let books = [[2, 3, 2, 2, 4, 2, 3], [3, 2, 2, 4, 2, 3, 2], [2, 2, 3, 2, 3, 2, 4]]
        for (row, widths) in books.enumerated() {
            let bottom = 9 + row * 9
            pen(2, bottom - 7, 22, 7, hollow)
            var x = 3
            for (at, width) in widths.enumerated() where full || row == 1 && at < 2 {
                let height = 4 + (at * 5 + row * 3) % 3
                pen(x, bottom - height, width, height, row == 1 && at == 0 ? Theme.scarf : Theme.scarves[(at * 2 + row) % Theme.scarves.count])
                pen(x, bottom - height + 1, width, 1, .white.opacity(0.55))
                x += width + (at % 3 == 2 ? 1 : 0)
            }
        }
    }

    private static func ladder(_ pen: Pen, _ used: Bool) {
        for rung in 0..<6 { pen(2, 3 + rung * 6, 10, 2, used ? glow : woodShade) }
        for x in [0, 11] {
            pen(x, 0, 3, 38, Theme.ghostLine)
            pen(x + 1, 0, 1, 37, wood)
        }
    }

    private static func chair(_ pen: Pen) {
        pen(3, 24, 2, 2, Theme.ghostLine)
        pen(31, 24, 2, 2, Theme.ghostLine)
        pen.panel(4, 0, 28, 22, sofa, shade: sofaShade)
        pen.panel(6, 16, 24, 8, sofa, shade: sofaShade)
        pen.panel(0, 11, 8, 14, sofa, shade: sofaShade)
        pen.panel(28, 11, 8, 14, sofa, shade: sofaShade)
        for (x, y, height) in [(43, 6, 11), (46, 3, 14), (49, 8, 9)] { pen(x, y, 1, height, leaf) }
        for (x, y) in [(41, 7), (44, 4), (47, 2), (49, 9), (44, 10), (47, 7)] { pen(x, y, 3, 2, leaf) }
        pen.panel(41, 17, 11, 9, Theme.scarf, shade: Theme.scarfShade)
    }
}

struct PropView: View {
    let prop: Prop
    let pixel: CGFloat
    let moves: Bool

    var body: some View {
        let pace = moves ? prop.pace : nil
        TimelineView(.animation(minimumInterval: pace ?? 1, paused: pace == nil)) { context in
            let tick = pace.map { Int(context.date.timeIntervalSinceReferenceDate / $0) % 100_000 } ?? 20
            SwiftUI.Canvas { canvas, _ in prop.draw(Pen(context: canvas, pixel: pixel), tick: tick) }
        }
        .frame(width: CGFloat(prop.size.width) * pixel, height: CGFloat(prop.size.height) * pixel)
    }
}

struct Room: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var width: CGFloat = 1000
    @State private var wardrobe = Wardrobe.shared
    let tour: Tour
    let pixel: CGFloat

    var body: some View {
        let gap = max(width * 0.46, 330)
        ZStack(alignment: .bottom) {
            HStack(spacing: 0) {
                ForEach(0..<Int(width / (pixel * 4)) + 1, id: \.self) { _ in
                    Rectangle().fill(Theme.border).frame(width: pixel * 3, height: pixel / 2)
                    Color.clear.frame(width: pixel, height: pixel / 2)
                }
            }
            .frame(width: width, alignment: .leading)
            .clipped()
            .offset(y: pixel / 2)
            ForEach(Tour.Stop.allCases) { stop in
                PropView(prop: prop(at: stop), pixel: pixel, moves: !still && stop == tour.stop)
                    .offset(x: CGFloat(stop.rawValue - tour.stop.rawValue) * gap + CGFloat(stop.propShift) * pixel)
                    .opacity(stop == tour.stop ? 1 : 0.35)
            }
            if !tour.inBox { boxFront(gap) }
            RoomGhost(tour: tour, pixel: pixel)
            if tour.inBox { boxFront(gap) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: pixel * 40, alignment: .bottom)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .animation(still ? nil : .easeInOut(duration: Tour.walk), value: tour.stop)
        .accessibilityHidden(true)
    }

    private func boxFront(_ gap: CGFloat) -> some View {
        PropView(prop: .boxFront, pixel: pixel, moves: false)
            .offset(x: CGFloat(-tour.stop.rawValue) * gap)
            .opacity(tour.stop == .wake ? 1 : 0.35)
            .allowsHitTesting(false)
    }

    private func prop(at stop: Tour.Stop) -> Prop {
        switch stop {
        case .wake: .box(asleep: !tour.awake)
        case .light: .lamp(lit: scheme == .light)
        case .outfit: .mirror(wardrobe.worn, happy: tour.cheering)
        case .model: .computer(ready: store.fresh.model != nil)
        case .door: .door(Mode(rawValue: store.hello?.mode ?? "") ?? .ask)
        case .notes: .shelf(full: store.brain?.own == false)
        case .places: .ladder(used: store.perch.on || store.quick.on)
        case .home: .chair
        }
    }
}

struct RoomGhost: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var up: CGFloat = 0
    @State private var lean = 0.0
    @State private var fires = false
    let tour: Tour
    let pixel: CGFloat

    var body: some View {
        Button { tour.poke() } label: {
            Ghost(pixel: pixel, mood: mood, gaze: gaze)
                .overlay {
                    ZStack {
                        Burst(color: Prop.spark, fires: fires)
                        Burst(color: Theme.series(0), fires: fires).rotationEffect(.degrees(22))
                    }
                    .frame(width: 120, height: 120)
                    .scaleEffect(pixel * 0.42)
                }
                .padding(around)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(-around)
        .focusable(false)
        .rotationEffect(.degrees(lean), anchor: .bottom)
        .offset(x: CGFloat(tour.ghostShift) * pixel, y: -(up + CGFloat(tour.ghostLift)) * pixel)
        .animation(still ? nil : .easeInOut(duration: tour.stop == .wake ? 0.45 : Tour.walk), value: tour.ghostShift)
        .task(id: tour.stop) { await walk() }
        .task(id: tour.cheers) { await cheer() }
    }

    private var around: CGFloat { tour.inBox ? 7 * pixel : 0 }

    private var mood: Ghost.Mood {
        if !tour.awake { return .asleep }
        if tour.cheering { return .happy }
        if tour.talking { return .speaking }
        return tour.stop == .home ? .happy : .idle
    }

    private var gaze: CGSize {
        CGSize(width: tour.walking == 0 ? (tour.stop == .wake || tour.stop == .home ? 0 : 1) : tour.walking, height: tour.stop == .places && tour.walking == 0 ? -1 : 0)
    }

    private func walk() async {
        guard tour.walking != 0 else { return }
        if !still {
            withAnimation(.easeOut(duration: 0.2)) { lean = Double(tour.walking) * 5 }
            for step in 0..<6 {
                withAnimation(.easeInOut(duration: Tour.walk / 6)) { up = step % 2 == 0 ? 1.5 : 0 }
                try? await Task.sleep(for: .seconds(Tour.walk / 6))
                if Task.isCancelled { break }
            }
            withAnimation(.spring(duration: 0.3, bounce: 0.4)) { (up, lean) = (0, 0) }
        }
        if !Task.isCancelled { tour.arrive() }
    }

    private func cheer() async {
        guard tour.cheers > 0 else { return }
        fires = false
        if !still {
            withAnimation(.easeOut(duration: 0.18)) { up = tour.inBox ? 16 : 6 }
            try? await Task.sleep(for: .milliseconds(180))
            fires = true
            tour.land()
            withAnimation(.bouncy(duration: 0.45, extraBounce: 0.15)) { up = 0 }
        } else {
            tour.land()
        }
        try? await Task.sleep(for: .seconds(0.9))
        if !Task.isCancelled { tour.settle() }
    }
}

extension Prop {
    static let spark = glow
}
