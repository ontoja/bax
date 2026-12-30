import SwiftUI

struct DayClock: Identifiable, Equatable {
    let id: String
    let name: String
    let when: String
    let hour: Double
    var on = true
    var next = false
    var hourly = false
    var offer = false
}

enum ClockArt {
    private static let face = [
        "....#####....", "..##ccccc##..", ".#cc.....cc#.", ".#c.......c#.", "#c.........c#", "#c.........c#", "#c.........c#", "#c.........c#",
        "#c.........c#", ".#c.......c#.", ".#cc.....cc#.", "..##ccccc##..", "....#####....",
    ].map { row in
        guard let first = row.firstIndex(of: "c"), let last = row.lastIndex(of: "c") else { return row }
        return String(row[..<first]) + row[first ... last].replacingOccurrences(of: ".", with: "f") + String(row[row.index(after: last)...])
    }

    static func draw(_ context: GraphicsContext, _ clock: DayClock, at middle: CGPoint, pixel: CGFloat) {
        let color = clock.on ? Tint.of(clock.id) : Theme.faint
        let side = 13 * pixel
        context.sprite(
            face, at: CGPoint(x: middle.x - side / 2, y: middle.y - side / 2), pixel: pixel,
            colors: ["c": color, "f": clock.on ? Color(light: 0xFFFFFF, dark: 0xF4F4F6) : Color(light: 0xE6E6E9, dark: 0xA8A8B0)]
        )
        let minute = (clock.hour - clock.hour.rounded(.down)) * 2 * .pi
        let hour = clock.hour / 12 * 2 * .pi
        for (angle, long, wide) in [(hour, 2.3, 1.1), (minute, 3.6, 0.8)] {
            var hand = Path()
            hand.move(to: middle)
            hand.addLine(to: CGPoint(x: middle.x + sin(angle) * long * pixel, y: middle.y - cos(angle) * long * pixel))
            context.stroke(hand, with: .color(Theme.ghostEye), style: StrokeStyle(lineWidth: wide * pixel, lineCap: .square))
        }
    }
}

struct ClockIcon: View {
    let clock: DayClock

    var body: some View {
        SwiftUI.Canvas { context, size in
            ClockArt.draw(context, clock, at: CGPoint(x: size.width / 2, y: size.height / 2), pixel: size.width / 13)
        }
        .frame(width: 39, height: 39)
        .accessibilityHidden(true)
    }
}

struct DayPlan: Equatable {
    static let inset: CGFloat = 34
    let width: CGFloat

    func x(_ hour: Double) -> CGFloat { Self.inset + (width - 2 * Self.inset) * hour / 24 }

    func set(_ clocks: [DayClock]) -> [(clock: DayClock, spot: CGPoint)] {
        var last = [CGFloat](repeating: -1000, count: 3)
        return clocks.sorted { $0.hour < $1.hour }.compactMap { clock in
            let x = x(clock.hour)
            guard let level = last.firstIndex(where: { x - $0 > 46 }) else { return nil }
            last[level] = x
            return (clock, CGPoint(x: x, y: DayScene.ground - 102 - 43 * CGFloat(level)))
        }
    }
}

struct DayHero: View {
    @State private var opened = Date.now
    @State private var width: CGFloat = 0
    @State private var pointed: String?
    let clocks: [DayClock]
    let open: (DayClock) -> Void

    var body: some View {
        let plan = DayPlan(width: width)
        let placed = plan.set(clocks)
        let told = placed.first { $0.clock.id == pointed } ?? placed.first { $0.clock.next } ?? placed.first { $0.clock.offer }
        Diorama(height: DayScene.height, length: 2.8, wake: Wake(pointed: pointed, clocks: clocks)) { beat in
            DayScene(time: beat.time, age: beat.since(opened), now: beat.date, plan: plan, placed: placed, pointed: pointed)
        } front: {
            ZStack(alignment: .topLeading) {
                ForEach(placed, id: \.clock.id) { place in
                    Button { open(place.clock) } label: { Color.clear.frame(width: 44, height: 44).contentShape(.circle) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(place.clock.name), \(place.clock.when)")
                        .onHover { pointed = $0 ? place.clock.id : pointed == place.clock.id ? nil : pointed }
                        .position(place.spot)
                }
                if let told {
                    let half: CGFloat = 105
                    VStack(spacing: 1) {
                        Text(told.clock.name).font(.system(size: 13, weight: .semibold))
                        Text(told.clock.when).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                    }
                    .lineLimit(1)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Theme.menu, in: .rect(cornerRadius: 12))
                    .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border) }
                    .frame(width: 2 * half)
                    .position(x: min(max(told.spot.x, half + 6), max(half + 6, width - half - 6)), y: told.spot.y - 48)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    private struct Wake: Equatable {
        let pointed: String?
        let clocks: [DayClock]
    }
}

struct DayScene: View {
    static let height: CGFloat = 304
    static let ground: CGFloat = 256

    let time: Double
    let age: Double
    let now: Date
    let plan: DayPlan
    let placed: [(clock: DayClock, spot: CGPoint)]
    let pointed: String?

    private static let sky: [(from: Double, color: Color)] = [
        (-2, Color(light: 0x3B426E, dark: 0x171A2C)), (5.5, Color(light: 0xF6D3B0, dark: 0x6B4A45)), (7.5, Color(light: 0xCDE7F5, dark: 0x35566B)),
        (17, Color(light: 0xEFB79A, dark: 0x6A4148)), (19.5, Color(light: 0x3B426E, dark: 0x171A2C)),
    ]

    private var hour: Double {
        let parts = Calendar.current.dateComponents([.hour, .minute], from: now)
        return Double(parts.hour ?? 0) + Double(parts.minute ?? 0) / 60
    }

    var body: some View {
        SwiftUI.Canvas { context, size in
            paint(context, size)
            let here = plan.x(hour)
            let part = Motion.smooth((age - 0.2) / 1.2)
            let x = -50 + (here + 50) * part
            light(context, x: x)
            for (at, place) in placed.enumerated() { post(context, place.clock, place.spot, age: age - 0.5 - Double(at) * 0.12) }
            Weight(color: HouseArt.leaf, unit: 4, handle: 0).draw(context, CGRect(x: -8, y: Self.ground, width: size.width + 16, height: 14))
            for tick in 0 ... 24 {
                let main = tick % 6 == 0
                context.fill(Path(CGRect(x: plan.x(Double(tick)) - 1, y: Self.ground + 14, width: 2, height: main ? 7 : 4)), with: .color(Theme.faint))
                guard main, abs(plan.x(Double(tick)) - here) > 44 else { continue }
                context.draw(Text(String(format: "%02d:00", tick % 24)).font(.system(size: 11.5)).foregroundStyle(Theme.muted), at: CGPoint(x: plan.x(Double(tick)), y: Self.ground + 31))
            }
            context.draw(
                Text(now, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute()).font(.system(size: 12, weight: .bold)).foregroundStyle(Theme.accent),
                at: CGPoint(x: here, y: Self.ground + 31)
            )
            let moving = part > 0 && part < 1
            let night = hour >= 23 || hour < 6
            Motion.ghost(
                context, feet: CGPoint(x: x, y: Self.ground - (moving ? abs(sin(age * 13)) * 7 : 0)), pixel: 3,
                mood: moving ? .idle : age < 2.6 ? .happy : night ? .asleep : .idle, gaze: CGSize(width: moving ? 1 : 0, height: 0), time: time
            )
        }
        .accessibilityHidden(true)
    }

    private func paint(_ context: GraphicsContext, _ size: CGSize) {
        let cell: CGFloat = 8
        for (at, band) in Self.sky.enumerated() {
            let left = at == 0 ? 0 : (plan.x(band.from) / cell).rounded() * cell
            context.fill(Path(CGRect(x: left, y: 0, width: size.width - left, height: Self.ground)), with: .color(band.color))
            guard at > 0 else { continue }
            var (ahead, behind) = (Path(), Path())
            for row in 0 ..< Int(Self.ground / cell) {
                for step in 0 ..< 3 where (row + step * 3) % (2 << step) == 0 {
                    let y = CGFloat(row) * cell
                    ahead.addRect(CGRect(x: left - cell * CGFloat(step + 1), y: y, width: cell, height: cell))
                    behind.addRect(CGRect(x: left + cell * CGFloat(step), y: y + cell, width: cell, height: cell))
                }
            }
            context.fill(ahead, with: .color(band.color))
            context.fill(behind, with: .color(Self.sky[at - 1].color))
        }
        for at in 0 ..< 46 {
            let seed = at * 7919 % 997
            let spot = CGPoint(x: size.width * CGFloat(seed) / 997, y: 10 + CGFloat(at * 61 % 150))
            guard spot.x < plan.x(4.8) || spot.x > plan.x(20.2) else { continue }
            let dim = (Int(time / 0.56) + at * 3) % 9 == 0
            context.fill(Path(CGRect(x: spot.x, y: spot.y, width: 3, height: 3)), with: .color(.white.opacity(dim ? 0.25 : 0.75)))
        }
        let cloud = ["...####....", ".########..", "###########"]
        for (from, y, speed) in [(8.4, 38.0, 1.1), (12.3, 74.0, 0.7), (14.6, 26.0, 0.9)] {
            let drift = time > 900 ? 0 : (time * speed).truncatingRemainder(dividingBy: 60)
            context.sprite(cloud, at: CGPoint(x: (plan.x(from) + drift).rounded(), y: y), pixel: 5, colors: ["#": .white.opacity(0.42)])
        }
    }

    private func light(_ context: GraphicsContext, x: CGFloat) {
        let day = hour >= 6 && hour < 19
        let high = day ? 104 - 72 * sin((hour - 6) / 13 * .pi) : 44
        let rows = day
            ? ["..#####..", ".#######.", "#########", "#########", "#########", "#########", "#########", ".#######.", "..#####.."]
            : ["..###....", ".####....", "####.....", "####.....", "####.....", "#####...#", "#########", ".#######.", "..#####.."]
        context.sprite(rows, at: CGPoint(x: (x - 20).rounded(), y: high.rounded()), pixel: 4.5, colors: ["#": day ? Tint.lamp : Color(light: 0xF1EFD9, dark: 0xE6E3CC)])
    }

    private func post(_ context: GraphicsContext, _ clock: DayClock, _ spot: CGPoint, age: Double) {
        let grown = Motion.spring(age)
        guard grown > 0 else { return }
        var context = context
        if clock.offer { context.opacity = pointed == clock.id ? 0.95 : 0.6 }
        let middle = CGPoint(x: spot.x, y: spot.y + (Self.ground + 30 - spot.y) * (1 - grown) - (pointed == clock.id ? 4 : 0))
        context.fill(Path(CGRect(x: spot.x - 4, y: middle.y, width: 8, height: max(0, Self.ground - middle.y))), with: .color(Theme.ghostLine))
        context.fill(Path(CGRect(x: spot.x - 2, y: middle.y, width: 4, height: max(0, Self.ground - middle.y))), with: .color(Tint.pole))
        if clock.hourly {
            for hour in 0 ..< 24 {
                let x = plan.x(Double(hour) + clock.hour - clock.hour.rounded(.down))
                context.fill(Path(CGRect(x: x - 2, y: Self.ground - 6, width: 4, height: 6)), with: .color(Tint.of(clock.id)))
            }
        }
        if clock.next { context.fill(Path(ellipseIn: CGRect(x: middle.x - 25, y: middle.y - 25, width: 50, height: 50)), with: .color(Tint.lamp.opacity(0.55))) }
        ClockArt.draw(context, clock, at: middle, pixel: 3)
    }
}
