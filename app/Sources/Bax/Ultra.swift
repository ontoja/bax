import SwiftUI

enum PixelArt {
    static func dot(_ context: GraphicsContext, _ x: CGFloat, _ y: CGFloat, _ color: Color, side: CGFloat = 2, fade: Double = 1) {
        guard fade > 0.02 else { return }
        let box = CGRect(x: (x / 2).rounded() * 2, y: (y / 2).rounded() * 2, width: side, height: side)
        context.fill(Path(box), with: .color(color.opacity(min(fade, 1))), style: FillStyle(antialiased: false))
    }

    static func burst(_ context: GraphicsContext, at center: CGPoint, _ color: Color, time: Double, count: Int = 12, reach: CGFloat = 26) {
        guard time > 0, time < 0.6 else { return }
        let far = 1 - pow(1 - time / 0.6, 3)
        for at in 0..<count {
            let angle = Double(at) / Double(count) * 2 * .pi + 0.3
            let length = 12 + (reach - 12) * far * (at % 2 == 0 ? 1 : 0.5)
            dot(context, center.x + cos(angle) * length, center.y + sin(angle) * length * 0.8 + time * 14, color, side: at % 3 == 0 ? 4 : 2, fade: 1.3 - time / 0.6 * 1.3)
        }
    }

    static func arc(_ from: CGPoint, _ to: CGPoint, lift: CGFloat, _ at: Double) -> CGPoint {
        CGPoint(x: from.x + (to.x - from.x) * at, y: from.y + (to.y - from.y) * at - lift * 4 * at * (1 - at))
    }

    static func packet(_ context: GraphicsContext, _ from: CGPoint, _ to: CGPoint, lift: CGFloat, _ color: Color, at: Double, tail: Int = 6, gap: Double = 0.05) {
        for step in (0...tail).reversed() {
            let spot = at - Double(step) * gap
            guard spot >= 0, spot <= 1 else { continue }
            let point = arc(from, to, lift: lift, spot)
            dot(context, point.x - 2, point.y - 2, color, side: step < 2 ? 4 : 2, fade: 1 - Double(step) / Double(tail + 1))
        }
    }
}

struct Swarm: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var changed = Date.distantPast
    @State private var settled = true
    let on: Bool
    let source: CGPoint
    let above: CGFloat

    static let count = 5
    static let pixel: CGFloat = 2
    static let row: CGFloat = 46

    var body: some View {
        Color.clear
            .frame(height: Self.row)
            .overlay(alignment: .bottom) {
                TimelineView(.animation(minimumInterval: settled ? 1 / 15 : 1 / 60, paused: still || !on && settled)) { context in
                    let time = still ? .infinity : context.date.timeIntervalSince(changed)
                    SwiftUI.Canvas { canvas, size in
                        Self.draw(canvas, size: size, on: on, source: CGPoint(x: source.x, y: source.y), time: time)
                    }
                }
                .frame(height: Self.row + above)
                .allowsHitTesting(false)
            }
            .onChange(of: on) {
                changed = .now
                settled = false
            }
            .task(id: changed) {
                try? await Task.sleep(for: .seconds(2))
                if !Task.isCancelled { settled = true }
            }
            .accessibilityHidden(true)
    }

    static func draw(_ canvas: GraphicsContext, size: CGSize, on: Bool, source: CGPoint, time: Double) {
        let wide = CGFloat(GhostArt.width) * pixel
        let tall = CGFloat(GhostArt.height) * pixel
        let floor = size.height
        let moving = time.isFinite
        let tick = moving ? Int(time.truncatingRemainder(dividingBy: 100_000) / 0.14) : 1

        func middle(_ at: Int) -> CGFloat { ((size.width * (CGFloat(at) + 0.5) / CGFloat(count)) / 2).rounded() * 2 }
        func launch(_ at: Int) -> Double { 0.34 + Double(abs(middle(at) - source.x) / size.width) * 0.42 }
        func landing(_ at: Int) -> Double { launch(at) + 0.36 }

        if on, moving, time < 0.34 {
            let near = time / 0.34
            for at in 0..<18 {
                let angle = Double(at) * 2.4
                let length = (54 + Double(at % 4) * 9) * (1 - near * near) + 24
                PixelArt.dot(canvas, source.x + cos(angle) * length, source.y + sin(angle) * length * 0.85, at % 3 == 0 ? Theme.scarves[at % count] : Theme.accent, side: at % 2 == 0 ? 4 : 2, fade: 0.25 + near)
            }
        }
        if on, moving, time > 0.34, time < 0.86 {
            let grown = (time - 0.34) / 0.52
            let reach = 30 + 62 * (1 - pow(1 - grown, 2))
            for at in 0..<40 {
                let angle = Double(at) / 40 * 2 * .pi
                PixelArt.dot(canvas, source.x + cos(angle) * reach, source.y + sin(angle) * reach * 0.8, Theme.accent, side: at % 2 == 0 ? 4 : 2, fade: (1 - grown) * 0.9)
            }
        }

        let beat = 0.62
        let round = moving ? Swift.max(time - 1.5, 0).truncatingRemainder(dividingBy: 100_000) : 0
        let turn = Int(round / beat)
        let step = round / beat - Double(turn)
        let passes = on && moving && time > 1.5 ? [(turn * 3 % (count - 1), turn % 2 == 0), ((turn * 3 + 2) % (count - 1), turn % 3 == 0)] : []

        for at in 0..<count {
            let since = on ? time - landing(at) : time - Double(count - 1 - at) * 0.07
            let awake = on ? since >= 0 : since < 0
            var lift: CGFloat = 0
            if on, since > 0, since < 0.44 { lift = 16 * sin(since / 0.44 * .pi) }
            if on, since > 0.44, since < 0.64 { lift = 5 * sin((since - 0.44) / 0.2 * .pi) }
            for (gap, right) in passes where (right ? gap : gap + 1) == at && step < 0.3 { lift = 4 * sin(step / 0.3 * .pi) }
            for (gap, right) in passes where (right ? gap + 1 : gap) == at && step > 0.78 { lift = 2 }
            let spot = CGPoint(x: middle(at) - wide / 2, y: floor - tall - (lift / 2).rounded() * 2)
            let mood: Ghost.Mood = !awake ? .asleep : on && moving && since < 0.9 ? .happy : .working
            GhostFrame.paint(canvas, at: spot, pixel: pixel, mood: mood, tick: tick + at * 5, scarf: .helper(at))
            let center = CGPoint(x: middle(at), y: floor - tall * 0.55)
            if on, moving {
                if since < 0 {
                    PixelArt.packet(canvas, CGPoint(x: source.x + (middle(at) < source.x ? -22 : 22), y: source.y - 8), CGPoint(x: middle(at), y: floor - tall * 0.8), lift: 26, Theme.scarves[at], at: (time - launch(at)) / 0.36, tail: 11, gap: 0.045)
                }
                PixelArt.burst(canvas, at: center, Theme.scarves[at], time: since, count: 16, reach: 34)
            } else if moving {
                for drop in 0..<5 where since > 0 && since < 0.4 {
                    PixelArt.dot(canvas, middle(at) - 12 + CGFloat(drop) * 6, floor - 18 + since * 40, Theme.scarves[at], fade: 1 - since / 0.4)
                }
            }
        }
        for (gap, right) in passes {
            let (from, to) = right ? (gap, gap + 1) : (gap + 1, gap)
            let edge = wide / 2 - 2
            let hand = floor - tall * 0.42
            PixelArt.packet(
                canvas,
                CGPoint(x: middle(from) + (right ? edge : -edge), y: hand), CGPoint(x: middle(to) + (right ? -edge : edge), y: hand),
                lift: 9, Theme.scarves[from], at: (step - 0.2) / 0.6, tail: 4, gap: 0.1
            )
        }
    }
}

struct TeamBadge: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let launch: Int

    var body: some View {
        HStack(spacing: -4) {
            ForEach(0..<3, id: \.self) { at in
                GhostFrame(pixel: 1, mood: .idle, gaze: .zero, tick: 1, scarf: .helper(at))
                    .frame(width: CGFloat(GhostArt.width), height: CGFloat(GhostArt.height))
                    .keyframeAnimator(initialValue: CGFloat.zero, trigger: still ? 0 : launch) { ghost, lift in
                        ghost.offset(y: lift)
                    } keyframes: { _ in
                        LinearKeyframe(0, duration: 0.01 + Double(at) * 0.11)
                        CubicKeyframe(-9, duration: 0.15)
                        SpringKeyframe(0, duration: 0.4, spring: .bouncy)
                    }
            }
        }
        .accessibilityHidden(true)
    }
}

struct LaunchRing: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var started: Date?
    let launch: Int
    let radius: CGFloat

    static let length = 1.85
    private static let margin: CGFloat = 8

    var body: some View {
        ZStack {
            if let started {
                TimelineView(.animation) { context in
                    SwiftUI.Canvas { canvas, size in
                        Self.draw(canvas, in: CGRect(origin: .zero, size: size).insetBy(dx: Self.margin, dy: Self.margin), radius: radius, time: context.date.timeIntervalSince(started))
                    }
                }
                .padding(-Self.margin)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: launch) { if !still { started = .now } }
        .task(id: started) {
            guard started != nil else { return }
            try? await Task.sleep(for: .seconds(Self.length))
            if !Task.isCancelled { started = nil }
        }
    }

    static func draw(_ canvas: GraphicsContext, in box: CGRect, radius: CGFloat, time: Double) {
        let total = 2 * (box.width + box.height)
        for comet in 0..<6 {
            let raw = (time - Double(comet % 3) * 0.12) / 1.05
            guard raw > 0 else { continue }
            let head = 0.5 * ease(min(raw, 1))
            let color = Theme.scarves[comet % Theme.scarves.count]
            let fade = raw > 1 ? max(1 - (raw - 1) * 6, 0) : 1
            for step in (0..<34).reversed() {
                let back = head - Double(step) * 5 / total
                guard back >= 0 else { continue }
                let along = 0.36 * box.width / total + (comet < 3 ? back : -back)
                let point = edge(box, radius: radius, at: along)
                let spread = step > 6 ? CGFloat((step * 7 + comet * 5) % 5) - 2 : 0
                PixelArt.dot(canvas, point.x - 1 + spread, point.y - 1 + spread, color, side: step < 5 ? 4 : 2, fade: fade * (1 - Double(step) / 34))
            }
        }
        let top = edge(box, radius: radius, at: 0.36 * box.width / total + 0.5)
        for comet in 0..<3 {
            PixelArt.burst(canvas, at: top, Theme.scarves[comet], time: time - 1.02 - Double(comet) * 0.1, count: 10, reach: 22 + CGFloat(comet) * 9)
        }
    }

    private static func ease(_ at: Double) -> Double { at < 0.5 ? 2 * at * at : 1 - 2 * (1 - at) * (1 - at) }

    static func edge(_ box: CGRect, radius: CGFloat, at part: Double) -> CGPoint {
        let total = 2 * (box.width + box.height)
        var left = (part - part.rounded(.down)) * total
        var point: CGPoint
        if left < box.width {
            point = CGPoint(x: box.maxX - left, y: box.maxY)
        } else if left < box.width + box.height {
            left -= box.width
            point = CGPoint(x: box.minX, y: box.maxY - left)
        } else if left < 2 * box.width + box.height {
            left -= box.width + box.height
            point = CGPoint(x: box.minX + left, y: box.minY)
        } else {
            left -= 2 * box.width + box.height
            point = CGPoint(x: box.maxX, y: box.minY + left)
        }
        let core = box.insetBy(dx: radius, dy: radius)
        let near = CGPoint(x: min(max(point.x, core.minX), core.maxX), y: min(max(point.y, core.minY), core.maxY))
        let away = CGSize(width: point.x - near.x, height: point.y - near.y)
        guard away.width != 0, away.height != 0 else { return point }
        let scale = radius / hypot(away.width, away.height)
        point = CGPoint(x: near.x + away.width * scale, y: near.y + away.height * scale)
        return point
    }
}

struct Handover: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let at: Int

    var body: some View {
        if !still {
            TimelineView(.animation(minimumInterval: 1 / 15)) { context in
                let time = context.date.timeIntervalSinceReferenceDate / 1.3 + Double(at) * 0.37
                let turn = Int(time)
                let step = (time - Double(turn)) * 1.8
                SwiftUI.Canvas { canvas, size in
                    let top = CGPoint(x: size.width - 4, y: 6)
                    let bottom = CGPoint(x: size.width - 4, y: size.height - 6)
                    let down = turn % 2 == 0
                    for tail in (0..<5).reversed() {
                        let spot = step - Double(tail) * 0.09
                        guard spot >= 0, spot <= 1 else { continue }
                        let y = down ? top.y + (bottom.y - top.y) * spot : bottom.y - (bottom.y - top.y) * spot
                        PixelArt.dot(canvas, top.x - 7 * 4 * spot * (1 - spot), y, Theme.scarves[(down ? at - 1 : at) % Theme.scarves.count], side: tail < 2 ? 4 : 2, fade: 1 - Double(tail) / 5)
                    }
                }
            }
            .accessibilityHidden(true)
        }
    }
}

struct Burst: View {
    @State private var started: Date?
    let color: Color
    let fires: Bool

    var body: some View {
        ZStack {
            if let started {
                TimelineView(.animation) { context in
                    SwiftUI.Canvas { canvas, size in
                        PixelArt.burst(canvas, at: CGPoint(x: size.width / 2, y: size.height / 2), color, time: context.date.timeIntervalSince(started), count: 14, reach: 26)
                    }
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onChange(of: fires) { if fires { started = .now } }
        .task(id: started) {
            guard started != nil else { return }
            try? await Task.sleep(for: .seconds(0.7))
            if !Task.isCancelled { started = nil }
        }
    }
}
