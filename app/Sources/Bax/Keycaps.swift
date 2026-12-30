import SwiftUI

struct Keycap: Identifiable, Equatable {
    let id: String
    let name: String
    let text: String
    var slot = false
}

struct KeycapIcon: View {
    let name: String
    var pressed = false

    var body: some View {
        SwiftUI.Canvas { context, size in
            KeysScene.cap(context, CGRect(x: 0, y: 0, width: size.width, height: size.height), color: Tint.of(name), down: pressed ? 4 : 0, unit: 2, base: 6)
            let slash = ["...#", "...#", "..#.", "..#.", ".#..", ".#.."]
            context.sprite(slash, at: CGPoint(x: size.width / 2 - 7, y: 8 + (pressed ? 4 : 0)), pixel: 3, colors: ["#": .white])
        }
        .frame(width: 44, height: 42)
        .accessibilityHidden(true)
    }
}

struct KeysHero: View {
    @State private var opened = Date.now
    @State private var width: CGFloat = 0
    @State private var chosen = 0
    @State private var before = 0
    @State private var since = Date.now
    let keys: [Keycap]
    let pick: (Keycap) -> Void

    var body: some View {
        let shown = Array(keys.prefix(max(2, Int((width - 40) / 124))))
        let at = min(chosen, max(0, shown.count - 1))
        Diorama(height: KeysScene.height, length: 2.4, wake: Wake(at: at, keys: shown)) { beat in
            let near = min(beat.since(since), beat.since(opened) - 0.3)
            ZStack(alignment: .top) {
                if shown.indices.contains(at) { KeysPaper(key: shown[at], near: near - 0.45, time: beat.time) }
                KeysScene(time: beat.time, keys: shown, at: at, before: min(before, max(0, shown.count - 1)), near: near)
            }
        } front: {
            HStack(spacing: 0) {
                ForEach(Array(shown.enumerated()), id: \.element.id) { index, key in
                    Button { pick(key) } label: {
                        Color.clear.contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(key.slot ? "Write /\(key.name)" : "Edit /\(key.name)")
                    .help(key.slot ? "Write /\(key.name)" : "Edit /\(key.name)")
                    .onHover { inside in
                        guard inside, index != at else { return }
                        before = at
                        chosen = index
                        since = .now
                    }
                }
            }
            .padding(.horizontal, KeysScene.inset)
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    private struct Wake: Equatable {
        let at: Int
        let keys: [Keycap]
    }
}

struct KeysPaper: View {
    let key: Keycap
    let near: Double
    let time: Double

    var body: some View {
        let name = Array("/\(key.name)")
        let text = Array(key.text)
        let first = min(name.count, max(0, Int(near * 34)))
        let start = Double(name.count) / 34 + 0.12
        let speed = max(110, Double(text.count) / 1.1)
        let second = min(text.count, max(0, Int((near - start) * speed)))
        let caret = second < text.count || Int(time / 0.56).isMultiple(of: 2)
        VStack(alignment: .leading, spacing: 9) {
            Text(String(name.prefix(first)))
                .font(.system(size: 20, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color(light: 0xF08A5F, dark: 0xF08A5F))
                .frame(height: 24)
            Text("\(String(text.prefix(second)))\(Text("▌").foregroundStyle(.white.opacity(caret && first == name.count ? 0.7 : 0)))")
                .font(.system(size: 13.5, design: .monospaced))
                .foregroundStyle(Color(light: 0xE6E6EA, dark: 0xE6E6EA))
                .lineSpacing(3)
                .lineLimit(3)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 124, alignment: .top)
        .background(Color(light: 0x24262E, dark: 0x111216), in: .rect(cornerRadius: 16))
        .padding(.horizontal, KeysScene.inset)
        .padding(.top, 20)
        .accessibilityHidden(true)
    }
}

struct KeysScene: View {
    static let height: CGFloat = 330
    static let inset: CGFloat = 20
    static let cap: CGFloat = 46
    static let under: CGFloat = 34
    static let travel: CGFloat = 8

    let time: Double
    let keys: [Keycap]
    let at: Int
    let before: Int
    let near: Double

    var body: some View {
        SwiftUI.Canvas { context, size in
            guard !keys.isEmpty else { return }
            let column = (size.width - 2 * Self.inset) / CGFloat(keys.count)
            let top = size.height - Self.under - Self.cap
            let jump = near / 0.42
            let landed = jump >= 1
            for (index, key) in keys.enumerated() {
                let box = CGRect(x: (Self.inset + column * CGFloat(index) + 5).rounded(), y: top, width: (column - 10).rounded(), height: Self.cap + 12)
                let down = down(index)
                if key.slot {
                    let rect = CGRect(x: box.minX + 2, y: box.minY + down, width: box.width - 4, height: Self.cap)
                    context.stroke(Path(rect), with: .color(index == at ? Theme.muted : Theme.faint), style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
                } else {
                    Self.cap(context, box, color: Tint.of(key.name), down: down, unit: 3, base: 12)
                }
            }
            for (index, key) in keys.enumerated() {
                let down = down(index)
                let room = CGRect(x: Self.inset + column * CGFloat(index) + 16, y: top + down, width: column - 32, height: Self.cap)
                let label = context.resolve(Text("/\(key.name)").font(.system(size: 13, weight: .semibold)).foregroundStyle(key.slot ? Theme.muted : .white))
                let size = label.measure(in: CGSize(width: room.width, height: 18))
                context.draw(label, in: CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height))
            }
            func middle(_ index: Int) -> CGFloat { Self.inset + column * (CGFloat(index) + 0.5) }
            let part = Motion.smooth(jump)
            let x = middle(before) + (middle(at) - middle(before)) * part
            let hop = before == at ? Motion.hop(jump) * 26 : Motion.hop(jump) * 40
            let y = top + (landed ? Self.travel : Self.travel * (1 - min(1, jump * 3))) - hop
            Motion.ghost(
                context, feet: CGPoint(x: x, y: y), pixel: 4, mood: landed && near < 1.7 ? .happy : .idle,
                gaze: CGSize(width: landed ? 0 : at < before ? -1 : at > before ? 1 : 0, height: landed ? -1 : 0), time: time
            )
        }
        .accessibilityHidden(true)
    }

    private func down(_ index: Int) -> CGFloat {
        let jump = near / 0.42
        if jump >= 1 { return index == at ? Self.travel : 0 }
        return index == before ? Self.travel * (1 - Motion.smooth(jump * 3)) : 0
    }

    static func cap(_ context: GraphicsContext, _ box: CGRect, color: Color, down: CGFloat, unit: CGFloat, base: CGFloat) {
        Weight(color: color.mix(with: .black, by: 0.42), unit: unit, handle: 0).draw(context, CGRect(x: box.minX, y: box.minY + base, width: box.width, height: box.height - base))
        Weight(color: color, unit: unit, handle: 0).draw(context, CGRect(x: box.minX, y: box.minY + down, width: box.width, height: box.height - base))
    }
}
