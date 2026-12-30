import SwiftUI

struct Plug: Identifiable, Equatable {
    enum State { case ready, checking, asleep, trouble, free, waiting }

    let id: String
    let title: String
    let state: State
    var plugged: Bool { state != .free && state != .waiting }

    var note: String {
        switch state {
        case .ready: "Connected"
        case .checking: "Checking…"
        case .asleep: "Off"
        case .trouble: "Needs a look"
        case .free: "Connect"
        case .waiting: "In your browser"
        }
    }

    var light: Color {
        switch state {
        case .ready: Theme.added
        case .trouble: Theme.waiting
        default: Theme.faint
        }
    }
}

struct ServersHero: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var drops: [String: Date] = [:]
    @State private var start = Date.now
    @State private var busy = true
    @State private var pointed: String?
    @State private var width: CGFloat = 0
    let plugs: [Plug]
    let offers: [Plug]
    let connect: (String) -> Void

    var body: some View {
        let shown = lineup
        let waiting = shown.contains { $0.state == .waiting }
        ZStack(alignment: .bottom) {
            TimelineView(.animation(minimumInterval: busy ? 1.0 / 60 : waiting ? 1.0 / 30 : 0.56, paused: still)) { context in
                PlugScene(
                    time: context.date.timeIntervalSince(start), plugs: shown,
                    ages: shown.map { still ? 9 : drops[$0.id].map { context.date.timeIntervalSince($0) } ?? -9 }, pointed: pointed
                )
            }
            HStack(spacing: 0) {
                Color.clear.frame(width: PlugScene.ghost)
                ForEach(shown) { plug in
                    Button { connect(plug.id) } label: {
                        VStack(spacing: 2) {
                            Spacer(minLength: 0)
                            Text(plug.title).font(.system(size: 13, weight: .semibold))
                            Text(plug.note).font(Theme.small).foregroundStyle(plug.state == .trouble ? Theme.waiting : Theme.muted)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 4)
                        .padding(.bottom, 18)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .allowsHitTesting(plug.state == .free)
                    .onHover { pointed = $0 ? plug.id : pointed == plug.id ? nil : pointed }
                }
            }
            .padding(.horizontal, PlugScene.inset)
        }
        .frame(height: PlugScene.height)
        .background(Theme.card, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.border) }
        .clipShape(.rect(cornerRadius: 22))
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .onChange(of: plugs.map(\.id), initial: true) { _, now in
            drops = drops.filter { now.contains($0.key) }
            for (at, id) in now.filter({ drops[$0] == nil }).enumerated() {
                drops[id] = .now.addingTimeInterval(0.4 + Double(at) * 0.17)
            }
            busy = true
        }
        .onChange(of: pointed) { busy = true }
        .task(id: Moment(drops: drops, pointed: pointed)) {
            let ends = max(drops.values.max() ?? .now, .now).addingTimeInterval(1.6)
            try? await Task.sleep(for: .seconds(ends.timeIntervalSinceNow))
            if !Task.isCancelled { busy = false }
        }
    }

    private struct Moment: Equatable {
        let drops: [String: Date]
        let pointed: String?
    }

    private var lineup: [Plug] {
        let room = max(2, Int((width - PlugScene.ghost - 2 * PlugScene.inset) / 116))
        let mine = plugs.sorted { (drops[$0.id] ?? .distantFuture) < (drops[$1.id] ?? .distantFuture) }.suffix(room)
        return Array(mine) + offers.prefix(max(0, room - mine.count))
    }
}

struct PlugScene: View {
    static let height: CGFloat = 268
    static let inset: CGFloat = 20
    static let ghost: CGFloat = 104

    let time: Double
    let plugs: [Plug]
    let ages: [Double]
    let pointed: String?

    private let side: CGFloat = 64

    var body: some View {
        SwiftUI.Canvas { context, size in
            guard !plugs.isEmpty else { return }
            let top = size.height - 106
            let column = (size.width - 2 * Self.inset - Self.ghost) / CGFloat(plugs.count)
            func middle(_ at: Int) -> CGFloat { (Self.inset + Self.ghost + column * (CGFloat(at) + 0.5)).rounded() }
            let latest = ages.filter { $0 >= 0 }.min()
            let shake = latest.map { 3 * exp(-$0 * 8) * cos($0 * 34) } ?? 0
            for (at, plug) in plugs.enumerated() { cable(context, plug, ages[at], x: middle(at), top: top + shake) }
            strip(context, CGRect(x: Self.inset, y: top + shake, width: size.width - 2 * Self.inset, height: 38))
            for (at, plug) in plugs.enumerated() {
                socket(context, plug, ages[at], x: middle(at), top: top + shake)
                block(context, plug, ages[at], x: middle(at), top: top + shake)
                sparks(context, plug, ages[at], x: middle(at), top: top)
            }
            ghost(context, top: top + shake, latest: latest, middle: middle)
        }
        .accessibilityHidden(true)
    }

    private func place(_ plug: Plug, _ age: Double, x: CGFloat, top: CGFloat) -> CGRect {
        var bottom = top
        if plug.plugged {
            if age < 0 {
                bottom = age < -0.3 ? -40 : -40 + (top + 40) * pow((age + 0.3) / 0.3, 2)
            } else {
                bottom -= Motion.bounce(age, height: 12, beat: 0.2)
            }
        } else {
            let sway = plug.state == .waiting ? 5 * sin(time * 5) : 0
            bottom -= (pointed == plug.id ? 13 : 22) + sway
        }
        return CGRect(x: x - side / 2, y: bottom - side, width: side, height: side)
    }

    private func cable(_ context: GraphicsContext, _ plug: Plug, _ age: Double, x: CGFloat, top: CGFloat) {
        guard plug.plugged, age > -0.3 else { return }
        let rect = place(plug, age, x: x, top: top)
        let swing = age > 0 ? 10 * exp(-age * 3) * sin(age * 11) : 0
        var path = Path()
        path.move(to: CGPoint(x: x, y: rect.minY))
        path.addCurve(
            to: CGPoint(x: x + 26, y: -12), control1: CGPoint(x: x + swing, y: rect.minY - 46), control2: CGPoint(x: x + 30 - swing, y: 46)
        )
        let color = tint(plug)
        context.stroke(path, with: .color(Theme.ghostLine), style: StrokeStyle(lineWidth: 9))
        context.stroke(path, with: .color(color.mix(with: .black, by: 0.18)), style: StrokeStyle(lineWidth: 4))
        context.fill(Path(CGRect(x: x - 9, y: rect.minY - 9, width: 18, height: 12)), with: .color(Theme.ghostLine))
        context.fill(Path(CGRect(x: x - 6, y: rect.minY - 6, width: 12, height: 9)), with: .color(color.mix(with: .black, by: 0.26)))
    }

    private func strip(_ context: GraphicsContext, _ rect: CGRect) {
        Weight(color: Color(light: 0xC9C9CF, dark: 0x56565C), unit: 3, handle: 0).draw(context, rect)
    }

    private func socket(_ context: GraphicsContext, _ plug: Plug, _ age: Double, x: CGFloat, top: CGFloat) {
        let lit = plug.plugged && age > 0
        if !lit {
            for side: CGFloat in [-14, 8] {
                context.fill(Path(CGRect(x: x + side, y: top + 7, width: 6, height: 11)), with: .color(Theme.ghostLine))
            }
        }
        let lamp = CGRect(x: x - 5, y: top + 23, width: 10, height: 6)
        context.fill(Path(lamp.insetBy(dx: -2, dy: -2)), with: .color(Theme.ghostLine))
        context.fill(Path(lamp), with: .color(lit ? plug.light : Theme.faint.opacity(0.5)))
    }

    private func block(_ context: GraphicsContext, _ plug: Plug, _ age: Double, x: CGFloat, top: CGFloat) {
        guard !plug.plugged || age > -0.3 else { return }
        let rect = place(plug, age, x: x, top: top)
        var context = context
        if plug.state == .waiting { context.opacity = 0.85 } else if plug.state == .free { context.opacity = pointed == plug.id ? 0.95 : 0.45 }
        if !plug.plugged || age < 0 { PlugArt.prongs(context, under: rect, unit: 3) }
        PlugArt.draw(context, id: plug.id, title: plug.title, color: tint(plug), in: rect, unit: 3)
    }

    private func tint(_ plug: Plug) -> Color {
        let color = ServiceIcon.color(plug.id)
        return plug.state == .asleep ? color.mix(with: Theme.faint, by: 0.8) : color
    }

    private func sparks(_ context: GraphicsContext, _ plug: Plug, _ age: Double, x: CGFloat, top: CGFloat) {
        guard plug.plugged, age > 0, age < 0.55 else { return }
        for at in 0 ..< 12 {
            let way: CGFloat = at % 2 == 0 ? 1 : -1
            let seed = Double(at * 37 % 13) / 13
            let spot = CGPoint(x: x + way * (side / 2 + 95 * age * (0.4 + seed)), y: top - 4 - (130 * (0.3 + seed) * age - 260 * age * age))
            guard spot.y < top else { continue }
            let color = at % 3 == 0 ? Color(light: 0xE0A21B, dark: 0xFFD25E) : at % 3 == 1 ? tint(plug) : Theme.faint
            context.fill(Path(CGRect(x: spot.x, y: spot.y, width: 4, height: 4)), with: .color(color.opacity(1 - age / 0.55)))
        }
    }

    private func ghost(_ context: GraphicsContext, top: CGFloat, latest: Double?, middle: (Int) -> CGFloat) {
        var feet = CGPoint(x: Self.inset + Self.ghost / 2, y: top)
        var mood = Ghost.Mood.idle
        var gaze = CGSize.zero
        if let latest, latest < 1.4 {
            mood = .happy
            feet.y -= Motion.bounce(latest, height: 26, beat: 0.36)
        } else if ages.contains(where: { $0 > -0.6 && $0 < 0 }) {
            gaze = CGSize(width: 1, height: -1)
        } else if pointed != nil {
            gaze = CGSize(width: 1, height: 0)
        }
        Motion.ghost(context, feet: feet, pixel: 4, mood: mood, gaze: gaze, time: time)
    }
}

enum PlugArt {
    static func draw(_ context: GraphicsContext, id: String, title: String, color: Color, in rect: CGRect, unit: CGFloat) {
        let image = ServiceIcon.image(id)
        let label = image == nil ? String(title.prefix(1)).uppercased() : nil
        Weight(color: color, label: label, unit: unit, handle: 0, font: rect.width * 0.42).draw(context, rect)
        guard let image else { return }
        var glyph = context.resolve(Image(nsImage: image).renderingMode(.template))
        glyph.shading = .color(.white)
        let room = rect.width * 0.46
        let scale = min(room / max(1, glyph.size.width), room / max(1, glyph.size.height))
        let size = CGSize(width: glyph.size.width * scale, height: glyph.size.height * scale)
        context.draw(glyph, in: CGRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2, width: size.width, height: size.height))
    }

    static func prongs(_ context: GraphicsContext, under rect: CGRect, unit: CGFloat) {
        for side: CGFloat in [-1, 1] {
            let x = rect.midX + side * rect.width * 0.17 - unit
            context.fill(Path(CGRect(x: x, y: rect.maxY, width: 2 * unit, height: 3 * unit)), with: .color(Color(light: 0x8A8A92, dark: 0xA5A5AD)))
        }
    }
}

struct PlugIcon: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let id: String
    let title: String
    var near = false
    var waiting = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: !waiting || still)) { context in
            let sway = waiting && !still ? 2.5 * sin(context.date.timeIntervalSinceReferenceDate * 6) : 0
            VStack(spacing: 0) {
                SwiftUI.Canvas { context, size in
                    let rect = CGRect(x: 0, y: 0, width: 40, height: 40)
                    PlugArt.prongs(context, under: rect, unit: 2)
                    PlugArt.draw(context, id: id, title: title, color: ServiceIcon.color(id), in: rect, unit: 2)
                }
                .frame(width: 40, height: 46)
                .offset(y: (near || waiting ? 4 : 0) + sway)
                .animation(still ? nil : .bouncy(duration: 0.35, extraBounce: 0.25), value: near)
                SwiftUI.Canvas { context, _ in
                    Weight(color: Color(light: 0xC9C9CF, dark: 0x56565C), unit: 2, handle: 0).draw(context, CGRect(x: 0, y: 0, width: 40, height: 10))
                }
                .frame(width: 40, height: 10)
                .padding(.top, 4)
            }
        }
        .accessibilityHidden(true)
    }
}
