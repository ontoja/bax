import SwiftUI

struct ShelfHero: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date.now
    @State private var leap = Date.distantPast
    @State private var from = 0
    @State private var onto = 0
    @State private var busy = true
    @State private var width: CGFloat = 0
    let families: [ShelfFamily]

    var body: some View {
        let shown = Array(families.prefix(max(2, Int(width / 128))))
        ZStack(alignment: .bottom) {
            TimelineView(.animation(minimumInterval: busy ? 1.0 / 60 : 0.56, paused: still)) { context in
                HeroScene(
                    time: still ? HeroScene.length : context.date.timeIntervalSince(start),
                    leap: still ? 9 : context.date.timeIntervalSince(leap), from: from, onto: onto, families: shown
                )
            }
            HStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { at, family in
                    Button { store.go(.model(family.name)) } label: {
                        VStack(spacing: 2) {
                            Spacer(minLength: 0)
                            Text(family.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                            Text(family.best.map { "\($0.label) \($0.fit.verdict.short)" } ?? "").font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                        }
                        .padding(.horizontal, 6)
                        .padding(.bottom, 20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .onHover { if $0 { jump(to: at) } }
                }
            }
            .padding(.horizontal, HeroScene.inset)
        }
        .frame(height: HeroScene.height)
        .background(Theme.card, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.border) }
        .clipShape(.rect(cornerRadius: 22))
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .task(id: max(start, leap)) {
            let ends = max(start.addingTimeInterval(HeroScene.length), leap.addingTimeInterval(1))
            try? await Task.sleep(for: .seconds(max(0, ends.timeIntervalSinceNow)))
            if !Task.isCancelled { busy = false }
        }
    }

    private func jump(to place: Int) {
        guard place != onto, Date.now.timeIntervalSince(start) > HeroScene.length - 0.5, Date.now.timeIntervalSince(leap) > 0.3 else { return }
        from = onto
        onto = place
        leap = .now
        busy = true
    }
}

struct HeroScene: View {
    static let height: CGFloat = 326
    static let inset: CGFloat = 20
    static let length = 2.9

    let time: Double
    let leap: Double
    let from: Int
    let onto: Int
    let families: [ShelfFamily]

    private var arrive: Double { 0.35 + Double(families.count) * 0.17 + 0.35 }

    var body: some View {
        SwiftUI.Canvas { context, size in
            guard !families.isEmpty else { return }
            let plank = size.height - 78
            let column = (size.width - 2 * Self.inset) / CGFloat(families.count)
            var sag: CGFloat = 0
            for at in families.indices {
                let after = time - land(at)
                if after > 0 { sag += 5 * exp(-after * 7) * cos(after * 30) }
            }
            if time > arrive { sag += 4 * exp(-(time - arrive) * 7) * cos((time - arrive) * 30) }
            for (at, family) in families.enumerated() {
                let box = block(at, column: column, plank: plank + sag)
                let after = time - land(at)
                guard after > -0.3 else { continue }
                var rect = box
                if after < 0 {
                    rect.origin.y = -box.height - 20 + (box.minY + box.height + 20) * pow((after + 0.3) / 0.3, 2)
                } else {
                    rect.origin.y -= Motion.bounce(after, height: 24, beat: 0.28)
                }
                let pressed = press(at)
                rect = CGRect(x: rect.minX - pressed / 2, y: rect.minY + pressed, width: rect.width + pressed, height: rect.height - pressed)
                Weight(color: ShelfArt.color(family), glyph: ShelfArt.glyph(family), unit: 4).draw(context, rect)
                dust(context, x: box.midX, y: plank, width: box.width, after: after, color: ShelfArt.color(family))
            }
            let board = CGRect(x: Self.inset, y: plank + sag, width: size.width - 2 * Self.inset, height: 10)
            context.fill(Path(roundedRect: board, cornerRadius: 3), with: .color(Theme.muted))
            for x in [board.minX + 26, board.maxX - 36] {
                context.fill(Path(CGRect(x: x, y: board.maxY, width: 10, height: 9)), with: .color(Theme.faint))
            }
            ghost(context, column: column, plank: plank + sag)
        }
        .accessibilityHidden(true)
    }

    private func land(_ at: Int) -> Double { 0.35 + Double(at) * 0.17 }

    private func block(_ at: Int, column: CGFloat, plank: CGFloat) -> CGRect {
        let family = families[at]
        let tall = (ShelfArt.height(family.best?.bytes ?? 0, from: 64, to: 128) / 4).rounded() * 4
        let wide = min(column - 22, max(76, tall * 0.96))
        return CGRect(x: Self.inset + column * (CGFloat(at) + 0.5) - wide / 2, y: plank - tall, width: wide, height: tall)
    }

    private func press(_ at: Int) -> CGFloat {
        let first = at == 0 && time > arrive ? 9 * exp(-(time - arrive) * 8) * cos((time - arrive) * 24) : 0
        let next = at == onto && leap > 0.46 ? 11 * exp(-(leap - 0.46) * 8) * cos((leap - 0.46) * 24) : 0
        let push = at == from && from != onto && leap < 0.12 ? 7 * sin(leap / 0.12 * .pi) : 0
        return first + next + push
    }

    private func ghost(_ context: GraphicsContext, column: CGFloat, plank: CGFloat) {
        guard time > arrive - 0.45 else { return }
        func top(_ at: Int) -> CGPoint {
            let place = min(at, families.count - 1)
            let box = block(place, column: column, plank: plank)
            return CGPoint(x: box.midX, y: box.minY - 14 + press(place))
        }
        var feet = top(onto)
        var mood = Ghost.Mood.idle
        var gaze = CGSize.zero
        if time < arrive {
            let part = (time - arrive + 0.45) / 0.45
            feet = CGPoint(x: feet.x - 120 * (1 - part), y: feet.y - 20 + 20 * part - 28 * Motion.hop(part))
            gaze = CGSize(width: 1, height: 1)
        } else if leap < 0.46 {
            let start = top(from)
            let part = Motion.smooth(leap / 0.46)
            let far = abs(feet.x - start.x)
            feet = CGPoint(x: start.x + (feet.x - start.x) * part, y: start.y + (feet.y - start.y) * part - min(46, 28 + far * 0.05) * Motion.hop(part))
            gaze = CGSize(width: onto > from ? 1 : -1, height: 0)
        } else if min(leap - 0.46, time - arrive) < 1.1 {
            mood = .happy
        }
        Motion.ghost(context, feet: feet, pixel: 3.5, mood: mood, gaze: gaze, time: time)
    }

    private func dust(_ context: GraphicsContext, x: CGFloat, y: CGFloat, width: CGFloat, after: Double, color: Color) {
        guard after > 0, after < 0.6 else { return }
        for at in 0 ..< 10 {
            let side: CGFloat = at % 2 == 0 ? 1 : -1
            let seed = Double(at * 37 % 11) / 11
            let spot = CGPoint(x: x + side * (width / 2 + 70 * after * (0.4 + seed)), y: y - 5 - (90 * (0.4 + seed) * after - 220 * after * after))
            guard spot.y < y else { continue }
            context.fill(Path(CGRect(x: spot.x, y: spot.y, width: 4, height: 4)), with: .color((at % 3 == 0 ? color : Theme.faint).opacity(1 - after / 0.6)))
        }
    }
}
