import SwiftUI

struct TrickCard: Identifiable, Equatable {
    let id: String
    let name: String
    let note: String
    var on = true
    var slot = false
}

enum CardArt {
    private static let words: [(String, String)] = [
        ("review", "eye"), ("check", "eye"), ("audit", "eye"), ("test", "cross"), ("fix", "cross"), ("code", "code"), ("swift", "bird"), ("api", "code"),
        ("write", "pen"), ("note", "pen"), ("draft", "pen"), ("text", "pen"), ("design", "gem"), ("style", "gem"), ("ui", "gem"), ("release", "bolt"),
        ("ship", "bolt"), ("deploy", "bolt"), ("doc", "book"), ("read", "book"), ("learn", "book"), ("research", "book"), ("chat", "talk"), ("greet", "talk"),
        ("mail", "talk"), ("reply", "talk"), ("video", "waves"), ("audio", "waves"), ("night", "moon"), ("plan", "tree"), ("clean", "drop"), ("tidy", "drop"),
    ]
    private static let spare = ["spark", "smile", "glow", "sprout", "llama", "whale", "ring", "rock"]
    private static let lattice = (0 ..< 11).map { y in String((0 ..< 7).map { x in (x + y) % 2 == 0 ? (x + y) % 4 == 0 ? "o" : "p" : "." }) }

    static func glyph(_ name: String) -> [String] {
        let low = name.lowercased()
        return ShelfArt.shapes[words.first { low.contains($0.0) }?.1 ?? spare[Tint.number(name) % spare.count]] ?? []
    }

    static func draw(_ context: GraphicsContext, _ name: String, in rect: CGRect, unit: CGFloat, turn: Double) {
        let wide = rect.width * abs(cos(turn * .pi))
        guard wide > 2 * unit else { return context.fill(Path(CGRect(x: rect.midX - unit, y: rect.minY, width: 2 * unit, height: rect.height)), with: .color(Theme.ghostLine)) }
        let box = CGRect(x: rect.midX - wide / 2, y: rect.minY, width: wide, height: rect.height)
        let color = Tint.of(name)
        if turn < 0.5 {
            Weight(color: Color(light: 0x4A4A56, dark: 0x3C3C46), unit: unit, handle: 0).draw(context, box)
            var layer = context
            let dot = rect.width / 11
            layer.translateBy(x: box.midX, y: 0)
            layer.scaleBy(x: wide / rect.width, y: 1)
            let origin = CGPoint(x: -3.5 * dot, y: rect.midY - 5.5 * dot)
            layer.sprite(lattice, at: origin, pixel: dot, colors: ["o": Theme.scarf, "p": Color(light: 0x6B6B78, dark: 0x5A5A66)])
        } else {
            Weight(color: color, glyph: glyph(name), unit: unit, handle: 0).draw(context, box)
            for spot in [CGPoint(x: box.minX + 3 * unit, y: box.minY + 3 * unit), CGPoint(x: box.maxX - 5.5 * unit, y: box.maxY - 5.5 * unit)] where wide > rect.width * 0.7 {
                context.fill(Path(CGRect(x: spot.x, y: spot.y, width: 2 * unit, height: 2 * unit)), with: .color(.white.opacity(0.75)))
            }
        }
    }
}

struct CardIcon: View, Animatable {
    let name: String
    var turn: Double

    var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    var body: some View {
        SwiftUI.Canvas { context, size in CardArt.draw(context, name, in: CGRect(origin: .zero, size: size), unit: 2, turn: turn) }
            .frame(width: 38, height: 52)
            .accessibilityHidden(true)
    }
}

struct CardsHero: View {
    @State private var opened = Date.now
    @State private var width: CGFloat = 0
    @State private var pointed: String?
    @State private var since = Date.distantPast
    @State private var turns: [String: Date] = [:]
    let cards: [TrickCard]
    let open: (TrickCard) -> Void

    var body: some View {
        let shown = lineup
        Diorama(height: CardsScene.height, length: 1.3 + Double(shown.count) * 0.14, wake: Wake(pointed: pointed, cards: shown)) { beat in
            CardsScene(
                time: beat.time, cards: shown, pointed: pointed, near: beat.since(since), age: beat.since(opened),
                turns: shown.map { card in turns[card.id].map(beat.since) ?? 1000 }
            )
        } front: {
            HStack(spacing: 0) {
                Color.clear.frame(width: CardsScene.ghost)
                ForEach(shown) { card in
                    Button { open(card) } label: {
                        VStack(spacing: 2) {
                            Spacer(minLength: 0)
                            Text(card.name).font(.system(size: 13, weight: .semibold))
                            Text(card.note).font(Theme.small).foregroundStyle(Theme.muted)
                        }
                        .lineLimit(1)
                        .padding(.horizontal, 5)
                        .padding(.bottom, 16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside {
                            pointed = card.id
                            since = .now
                        } else if pointed == card.id {
                            pointed = nil
                        }
                    }
                }
            }
            .padding(.horizontal, CardsScene.inset)
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
        .onChange(of: cards) { old, new in
            for card in new where old.contains(where: { $0.id == card.id && $0.on != card.on }) { turns[card.id] = .now }
        }
    }

    private struct Wake: Equatable {
        let pointed: String?
        let cards: [TrickCard]
    }

    private var lineup: [TrickCard] {
        let room = max(2, Int((width - CardsScene.ghost - 2 * CardsScene.inset) / 116))
        let mine = cards.filter { !$0.slot }.prefix(room)
        return Array(mine) + cards.filter(\.slot).prefix(max(0, room - mine.count))
    }
}

struct CardsScene: View {
    static let height: CGFloat = 276
    static let inset: CGFloat = 20
    static let ghost: CGFloat = 96

    let time: Double
    let cards: [TrickCard]
    let pointed: String?
    let near: Double
    let age: Double
    let turns: [Double]

    var body: some View {
        SwiftUI.Canvas { context, size in
            guard !cards.isEmpty else { return }
            let table = size.height - 80
            let column = (size.width - 2 * Self.inset - Self.ghost) / CGFloat(cards.count)
            let feet = CGPoint(x: Self.inset + Self.ghost / 2 - 6, y: table)
            let wood = CGRect(x: Self.inset - 6, y: table, width: size.width - 2 * Self.inset + 12, height: 18)
            Weight(color: Color(light: 0xB98A62, dark: 0x70503A), unit: 3, handle: 0).draw(context, wood)
            for (at, card) in cards.enumerated() {
                let box = CGRect(x: (Self.inset + Self.ghost + column * (CGFloat(at) + 0.5) - 42).rounded(), y: table - 114, width: 84, height: 114)
                draw(context, card, at, box, hand: CGPoint(x: feet.x + 34, y: table - 40))
            }
            let last = land(cards.count - 1)
            let dealing = age > 0.3 && age < last
            let happy = age > last && age < last + 1.1 || turns.contains { $0 < 1 }
            let hop = age > last ? Motion.bounce(age - last, height: 20, beat: 0.34) : dealing ? abs(sin(age * 22)) * 3 : 0
            Motion.ghost(
                context, feet: CGPoint(x: feet.x, y: feet.y - hop), pixel: 4, mood: happy ? .happy : .idle,
                gaze: CGSize(width: dealing || pointed != nil ? 1 : 0, height: 0), time: time
            )
        }
        .accessibilityHidden(true)
    }

    private func land(_ at: Int) -> Double { 0.75 + Double(at) * 0.14 }

    private func draw(_ context: GraphicsContext, _ card: TrickCard, _ at: Int, _ box: CGRect, hand: CGPoint) {
        let after = age - land(at)
        var context = context
        if card.slot {
            guard after > -0.4 else { return }
            context.opacity = min(1, (after + 0.4) / 0.4)
            return context.dashed(box.insetBy(dx: 5, dy: 6).offsetBy(dx: 0, dy: 4), near: pointed == card.id)
        }
        guard after > -0.42 else { return }
        if after < 0 {
            let part = Motion.smooth((after + 0.42) / 0.42)
            let middle = CGPoint(x: hand.x + (box.midX - hand.x) * part, y: hand.y + (box.midY - hand.y) * part - 70 * Motion.hop(part))
            context.translateBy(x: middle.x, y: middle.y)
            context.rotate(by: .degrees(-200 * (1 - part)))
            context.scaleBy(x: 0.5 + 0.5 * part, y: 0.5 + 0.5 * part)
            return CardArt.draw(context, card.name, in: CGRect(x: -box.width / 2, y: -box.height / 2, width: box.width, height: box.height), unit: 3, turn: 0)
        }
        let flip = Motion.smooth((turns[at] < 900 ? turns[at] : after - 0.06) / 0.42)
        let turn = turns[at] < 900 && !card.on ? 1 - flip : card.on ? flip : 0
        let lift = (pointed == card.id ? 14 * Motion.spring(near) : 0) + (turns[at] < 0.42 ? 16 * Motion.hop(turns[at] / 0.42) : 0) + Motion.bounce(after, height: 9, beat: 0.18)
        CardArt.draw(context, card.name, in: box.offsetBy(dx: 0, dy: -lift), unit: 3, turn: turn)
    }
}
