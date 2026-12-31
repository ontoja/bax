import SwiftUI

enum HomeThing: String, CaseIterable, Identifiable {
    case shelf, computer, sofa, lamp, mirror, door

    var id: String { rawValue }

    static func lineup(chat: Bool, room: CGFloat, pixel: CGFloat) -> [HomeThing] {
        var things: [HomeThing] = chat ? [.shelf, .computer, .sofa, .lamp, .mirror] : [.shelf, .computer, .sofa, .lamp, .door]
        for spare in [HomeThing.lamp, .shelf, .mirror, .door] where wide(things) * pixel > room {
            things.removeAll { $0 == spare }
        }
        return things
    }

    private static func wide(_ things: [HomeThing]) -> CGFloat {
        CGFloat(things.reduce(0) { $0 + $1.width } + (things.count - 1) * 7)
    }

    var width: Int {
        switch self {
        case .shelf, .computer: 26
        case .sofa: 52
        case .lamp: 30
        case .mirror: 22
        case .door: 28
        }
    }
}

struct HomePlan: Equatable {
    let things: [HomeThing]
    let width: CGFloat
    let pixel: CGFloat

    private var gap: CGFloat {
        let used = CGFloat(things.reduce(0) { $0 + $1.width }) * pixel
        return things.count < 2 ? 0 : (width - used) / CGFloat(things.count - 1)
    }

    func left(_ thing: HomeThing) -> CGFloat {
        var x: CGFloat = 0
        for item in things {
            if item == thing { return x }
            x += CGFloat(item.width) * pixel + gap
        }
        return width / 2
    }

    func stand(_ thing: HomeThing) -> CGFloat {
        let left = left(thing)
        let side = 11 * pixel
        return switch thing {
        case .sofa: left + 18 * pixel
        case .shelf, .computer: left + CGFloat(thing.width) * pixel + side - 2 * pixel
        case .lamp, .mirror, .door: left - side + 4 * pixel
        }
    }
}

struct HomeRoom: View {
    static let height: CGFloat = 72

    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var wardrobe = Wardrobe.shared
    @State private var pointed: HomeThing?
    @State private var choosing = false
    @State private var width: CGFloat = 0
    let talk: Conversation
    let pixel: CGFloat
    let gone: Bool

    var body: some View {
        let plan = HomePlan(things: HomeThing.lineup(chat: talk.isChat, room: width, pixel: pixel), width: width, pixel: pixel)
        let target = target(plan)
        ZStack(alignment: .bottomLeading) {
            floor
            if width > 150 * pixel, plan.stand(.sofa) - CGFloat(greeting.count) * 5.6 - 20 > plan.left(plan.things.first ?? .sofa) + CGFloat(HomeWindow.width + 1) * pixel {
                HomeWindow(pixel: pixel).offset(x: plan.left(plan.things.first ?? .sofa) + pixel, y: -39 * pixel)
            }
            ForEach(plan.things) { thing in
                Button { use(thing) } label: {
                    PropView(prop: prop(thing), pixel: pixel, moves: !still && (pointed == thing || (thing == .computer && target == .computer)))
                        .offset(y: pointed == thing && !still ? -pixel : 0)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .focusable(false)
                .allowsHitTesting(thing != .sofa)
                .accessibilityLabel(name(thing))
                .accessibilityHidden(thing == .sofa)
                .onHover { inside in
                    if inside { pointed = thing } else if pointed == thing { pointed = nil }
                }
                .popover(isPresented: Binding(get: { choosing && thing == .computer }, set: { if !$0 { choosing = false } }), arrowEdge: .top) {
                    ModelPicker(talk: talk) { choosing = false }
                }
                .offset(x: plan.left(thing))
            }
            if !gone, width > 0 {
                HomeGhost(x: plan.stand(target), sits: target == .sofa, gaze: gaze(target), typing: !talk.draft.isEmpty && pointed == nil, pixel: pixel)
                HomeWords(
                    title: pointed.map(name) ?? greeting, detail: pointed.map(about), x: plan.stand(target), room: width,
                    lift: (target == .sofa ? 40 : 32) * pixel
                )
                .opacity(talk.draft.isEmpty || pointed != nil ? 1 : 0)
            }
        }
        .frame(maxWidth: .infinity, alignment: .bottomLeading)
        .frame(height: Self.height * pixel, alignment: .bottom)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .animation(still ? nil : .easeOut(duration: 0.15), value: pointed)
        .animation(still ? nil : .easeOut(duration: 0.2), value: talk.draft.isEmpty)
    }

    private var floor: some View {
        SwiftUI.Canvas { context, size in
            var dashes = Path()
            for at in 0 ... Int(size.width / (pixel * 4)) { dashes.addRect(CGRect(x: CGFloat(at) * pixel * 4, y: 0, width: pixel * 3, height: size.height)) }
            context.fill(dashes, with: .color(Theme.border), style: FillStyle(antialiased: false))
        }
        .frame(height: pixel / 2)
        .offset(y: pixel / 2)
        .accessibilityHidden(true)
    }

    private func target(_ plan: HomePlan) -> HomeThing {
        if let pointed, pointed != .sofa { return pointed }
        return talk.draft.isEmpty || !plan.things.contains(.computer) ? .sofa : .computer
    }

    private func gaze(_ thing: HomeThing) -> CGFloat {
        switch thing {
        case .sofa: 0
        case .shelf, .computer: -1
        case .lamp, .mirror, .door: 1
        }
    }

    private func prop(_ thing: HomeThing) -> Prop {
        switch thing {
        case .shelf: .shelf(full: (store.brain?.notes.count ?? 0) > 0)
        case .computer: .computer(ready: talk.model != nil)
        case .sofa: .chair
        case .lamp: .lamp(lit: scheme == .light)
        case .mirror: .mirror(wardrobe.worn, happy: pointed == .mirror)
        case .door: .door(talk.mode)
        }
    }

    private func name(_ thing: HomeThing) -> String {
        switch thing {
        case .shelf: "Brain"
        case .computer: ModelName.short(talk.model)
        case .sofa: greeting
        case .lamp: scheme == .light ? "Lights off" : "Lights on"
        case .mirror: "Change my outfit"
        case .door: talk.mode.title
        }
    }

    private func about(_ thing: HomeThing) -> String {
        switch thing {
        case .shelf: store.brain.map { $0.notes.count == 1 ? "1 note" : "\($0.notes.count.formatted()) notes" } ?? "Your notes"
        case .computer: "Click to change the model"
        case .sofa: ""
        case .lamp: scheme == .light ? "Click for the dark look" : "Click for the light look"
        case .mirror: "Hats and headphones"
        case .door: talk.mode.about
        }
    }

    private var greeting: String {
        let hour = Calendar.current.component(.hour, from: .now)
        let name = store.userName
        return switch hour {
        case 5 ..< 12: talk.isChat ? "Morning, \(name). What do you want to know?" : "Morning, \(name). What are we building?"
        case 12 ..< 18: talk.isChat ? "I’m all ears, \(name)." : "What are we building, \(name)?"
        case 18 ..< 23: talk.isChat ? "Evening, \(name). I’m all ears." : "Evening, \(name). One more thing?"
        default: talk.isChat ? "Can’t sleep, \(name)?" : "Still up, \(name)? Let’s make it quick."
        }
    }

    private func use(_ thing: HomeThing) {
        switch thing {
        case .shelf: store.go(.brain)
        case .computer: choosing = true
        case .sofa: break
        case .lamp: store.look = scheme == .light ? .dark : .light
        case .mirror:
            store.settingsTab = .look
            store.go(.settings)
        case .door: store.setMode(talk.mode.next, for: talk)
        }
    }
}

struct HomeGhost: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var spot: CGFloat?
    @State private var up: CGFloat = 0
    @State private var lean = 0.0
    @State private var way: CGFloat = 0
    @State private var happy = false
    let x: CGFloat
    let sits: Bool
    let gaze: CGFloat
    let typing: Bool
    let pixel: CGFloat

    var body: some View {
        Button(action: greet) {
            Ghost(pixel: pixel, mood: happy ? .happy : typing && way == 0 ? .typing : .idle, gaze: CGSize(width: way == 0 ? gaze : way, height: 0))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityHidden(true)
        .rotationEffect(.degrees(lean), anchor: .bottom)
        .offset(x: (spot ?? x) - CGFloat(GhostArt.width) * pixel / 2, y: -up * pixel)
        .task(id: Goal(x: x, sits: sits)) { await walk() }
    }

    private struct Goal: Equatable {
        let x: CGFloat
        let sits: Bool
    }

    private func walk() async {
        let rest: CGFloat = sits ? 8 : 0
        guard let from = spot, !still, abs(from - x) > 1 else {
            (spot, up, lean, way) = (x, rest, 0, 0)
            return
        }
        try? await Task.sleep(for: .milliseconds(90))
        guard !Task.isCancelled else { return }
        let steps = max(2, Int((abs(x - from) / (15 * pixel)).rounded()))
        let beat = 0.13
        way = x > from ? 1 : -1
        withAnimation(.easeInOut(duration: beat * Double(steps))) { spot = x }
        withAnimation(.easeOut(duration: 0.15)) { lean = Double(way) * 5 }
        for step in 0 ..< steps {
            let last = step == steps - 1
            withAnimation(.easeOut(duration: beat * 0.5)) { up = max(up, last ? rest : 0) + 2 }
            try? await Task.sleep(for: .seconds(beat * 0.5))
            guard !Task.isCancelled else { return }
            withAnimation(.easeIn(duration: beat * 0.5)) { up = last ? rest : 0 }
            try? await Task.sleep(for: .seconds(beat * 0.5))
            guard !Task.isCancelled else { return }
        }
        way = 0
        withAnimation(.spring(duration: 0.3, bounce: 0.4)) { lean = 0 }
    }

    private func greet() {
        guard !happy else { return }
        happy = true
        Task {
            let rest = up
            if !still {
                withAnimation(.easeOut(duration: 0.16)) { up = rest + 6 }
                try? await Task.sleep(for: .milliseconds(160))
                withAnimation(.bouncy(duration: 0.4, extraBounce: 0.2)) { up = sits ? 8 : 0 }
            }
            try? await Task.sleep(for: .seconds(1))
            happy = false
        }
    }
}

struct HomeWords: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var size = CGSize.zero
    let title: String
    let detail: String?
    let x: CGFloat
    let room: CGFloat
    let lift: CGFloat

    var body: some View {
        let left = min(max(x - size.width / 2, 0), max(0, room - size.width))
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: detail == nil ? 23 : 18, weight: .semibold)).tracking(-0.3).accessibilityAddTraits(.isHeader)
            if let detail { Text(detail).font(Theme.small).foregroundStyle(Theme.muted) }
        }
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, 17)
        .padding(.vertical, detail == nil ? 11 : 9)
        .background {
            Bubble(tail: min(max(x - left, 24), max(24, size.width - 24)))
                .fill(Theme.menu)
                .overlay { Bubble(tail: min(max(x - left, 24), max(24, size.width - 24))).stroke(Theme.border) }
        }
        .onGeometryChange(for: CGSize.self, of: \.size) { size = $0 }
        .offset(x: left, y: -lift)
        .animation(still ? nil : .snappy(duration: 0.3), value: left)
        .allowsHitTesting(false)
    }
}

struct Bubble: Shape {
    var tail: CGFloat
    var animatableData: CGFloat {
        get { tail }
        set { tail = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var point = Path()
        point.move(to: CGPoint(x: rect.minX + tail - 9, y: rect.maxY - 1))
        point.addLine(to: CGPoint(x: rect.minX + tail, y: rect.maxY + 9))
        point.addLine(to: CGPoint(x: rect.minX + tail + 9, y: rect.maxY - 1))
        point.closeSubpath()
        return Path(roundedRect: rect, cornerRadius: 18, style: .continuous).union(point)
    }
}

enum Fireworks {
    struct Spark: Equatable {
        let x: Int
        let y: Int
        let color: UInt32
        let glow: Double
    }

    private static let places = [(7, 6), (21, 7), (12, 8), (25, 5)]
    private static let colors: [UInt32] = [0xF2BE3F, 0xE4679A, 0x58B8A4, 0xA08BE8, 0x7FB6F0]
    private static let bursts: [[(Int, Int)]] = [
        [(0, 0), (1, 0), (-1, 0), (0, 1), (0, -1)],
        [(2, 0), (-2, 0), (0, 2), (0, -2), (1, 1), (-1, 1), (1, -1), (-1, -1)],
        [(3, 0), (-3, 0), (0, 3), (0, -3), (2, 2), (-2, 2), (2, -2), (-2, -2)],
    ]

    static func on(month: Int, day: Int) -> Bool {
        (month == 12 && day == 31) || (month == 1 && day == 1)
    }

    static func sparks(_ tick: Int) -> [Spark] {
        places.enumerated().flatMap { at, place -> [Spark] in
            let step = (tick + at * 2) % 8
            let color = colors[((tick + at * 2) / 8 + at) % colors.count]
            if step == 0 { return [Spark(x: place.0, y: place.1 + 6, color: 0xFBE3A0, glow: 0.9), Spark(x: place.0, y: place.1 + 7, color: 0xFBE3A0, glow: 0.5)] }
            guard step <= bursts.count else { return [] }
            return bursts[step - 1].map { Spark(x: place.0 + $0.0, y: place.1 + $0.1, color: color, glow: step == 3 ? 0.6 : 1) }
        }
    }
}

struct HomeWindow: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let pixel: CGFloat

    static let width = 32
    static let height = 27

    var body: some View {
        Reel(every: 0.56, paused: still) { date in
            SwiftUI.Canvas { canvas, _ in
                Self.draw(Pen(context: canvas, pixel: pixel), date: date, tick: still ? 3 : Int(date.timeIntervalSinceReferenceDate / 0.56) % 100_000)
            }
        }
        .frame(width: CGFloat(Self.width) * pixel, height: CGFloat(Self.height) * pixel)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    static func draw(_ pen: Pen, date: Date, tick: Int) {
        let parts = Calendar.current.dateComponents([.month, .day, .hour, .minute], from: date)
        let hour = Double(parts.hour ?? 12) + Double(parts.minute ?? 0) / 60
        let snow = [12, 1, 2].contains(parts.month ?? 6)
        let light = snow ? 7.5 ..< 15.5 : 6.0 ..< 19.5
        let day = light.contains(hour)
        let edge = !day && (light.lowerBound - 1.5 ..< light.upperBound + 1.5).contains(hour)
        let sky: UInt32 = day ? 0xBCDDF0 : edge ? 0xE7A98B : 0x2B3158
        let hill: UInt32 = snow ? (day ? 0xF2F5F8 : edge ? 0xE6D5D2 : 0x8D97BC) : day ? 0x7DAA5C : edge ? 0x5F7F4C : 0x2F4A3C
        func flat(_ hex: UInt32) -> Color { Color(light: hex, dark: hex) }

        pen.panel(1, 0, 30, 24, frame, shade: frameShade)
        pen(3, 2, 26, 20, flat(sky))
        if !day, !edge {
            for at in 0 ..< 13 where (tick + at * 3) % 9 != 0 { pen(4 + at * 71 % 24, 3 + at * 37 % 11, 1, 1, .white.opacity(0.75)) }
        }
        let span = day ? (hour - light.lowerBound) / (light.upperBound - light.lowerBound) : ((hour + 24 - light.upperBound).truncatingRemainder(dividingBy: 24)) / (24 - light.upperBound + light.lowerBound)
        let (x, y) = (5 + Int(span * 18), 10 - Int(sin(span * .pi) * 6))
        if day {
            pen(x + 1, y, 3, 5, Tint.lamp)
            pen(x, y + 1, 5, 3, Tint.lamp)
        } else {
            let moon = flat(0xF1EFD9)
            pen(x + 1, y, 2, 1, moon)
            pen(x, y + 1, 2, 3, moon)
            pen(x + 1, y + 3, 4, 1, moon)
            pen(x + 1, y + 4, 3, 1, moon)
        }
        if !day, Fireworks.on(month: parts.month ?? 6, day: parts.day ?? 1) {
            for spark in Fireworks.sparks(tick) { pen(spark.x, spark.y, 1, 1, flat(spark.color).opacity(spark.glow)) }
        }
        if day {
            let drift = tick / 6 % 34
            for (from, top) in [(0, 5), (19, 8)] {
                let left = 3 + (from + drift) % 34 - 6
                for (dx, dy, wide) in [(1, 0, 3), (0, 1, 6)] {
                    let (start, end) = (max(3, left + dx), min(29, left + dx + wide))
                    if end > start { pen(start, top + dy, end - start, 1, .white.opacity(0.85)) }
                }
            }
        }
        for column in 0 ..< 26 {
            let rise = 4 + Int((sin(Double(column) * 0.28 + 0.6) * 1.6).rounded())
            pen(3 + column, 22 - rise, 1, rise, flat(hill))
        }
        for (left, color) in [(8, 0xC8553D), (18, 0x3F7DE0)] as [(Int, UInt32)] {
            let shade = flat(color).mix(with: .black, by: day ? 0 : 0.35)
            pen(left + 1, 14, 3, 1, snow ? flat(0xF2F5F8) : shade)
            pen(left, 15, 5, 1, shade)
            pen(left, 16, 5, 3, flat(day ? 0xF3E6D8 : 0x8C86A0))
            pen(left + 2, 17, 1, 1, day ? flat(0x4A5470) : Tint.lamp)
        }
        if snow {
            for at in 0 ..< 16 {
                let fall = (at * 7 + tick * (1 + at % 2)) % 20
                pen(3 + (at * 17 + (tick / 3 + at) % 2) % 26, 2 + fall, 1, 1, .white)
            }
        }
        pen(15, 2, 2, 20, frame)
        pen(3, 11, 26, 1, frame)
        pen.panel(0, 23, 32, 3, frame, shade: frameShade)
    }

    private static let frame = Color(light: 0xF7F3EC, dark: 0xCFC8BC)
    private static let frameShade = Color(light: 0xD6CDBF, dark: 0xA59D90)
}
