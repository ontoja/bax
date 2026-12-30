import SwiftUI

enum ShelfArt {
    static let shapes: [String: [String]] = [
        "spark": ["....#....", "....#....", "...###...", "..#####..", "#########", "..#####..", "...###...", "....#....", "....#...."],
        "gem": [".#######.", "##.###.##", "#########", ".##.#.##.", "..#####..", "...###...", "....#...."],
        "eye": ["..#####..", ".##...##.", "##..#..##", "#..###..#", "##..#..##", ".##...##.", "..#####.."],
        "code": ["..#...#.#..", ".#....#..#.", "#....#....#", ".#..#....#.", "..#.#...#.."],
        "whale": ["........#.#", ".####....#.", "######..##.", "##.#######.", "##########.", ".########..", "..#####...."],
        "llama": [".#.#.....", ".####....", "##.##....", ".####....", "..##.....", "..######.", "..######.", "..#....#.", "..#....#."],
        "wind": ["....##...", "......#..", "#######..", ".........", "########.", "........#", "......##."],
        "bolt": ["....###", "...###.", "..###..", ".######", "...###.", "..###..", "..##...", ".#....."],
        "phi": ["....#....", "..#####..", ".#..#..#.", "#...#...#", "#...#...#", ".#..#..#.", "..#####..", "....#...."],
        "rock": ["....#....", "...###...", "...###.#.", "..######.", ".########", "#########"],
        "drop": ["...#...", "...#...", "..###..", "..###..", ".#####.", "##.####", "##.####", ".#####.", "..###.."],
        "bird": ["#.........#", "###.....###", ".####.####.", "..#######..", "....###....", "....###....", ".....#....."],
        "moon": ["..####...", ".##......", "##.......", "##.......", "##.......", "###.....#", ".#######.", "..#####.."],
        "pen": [".......##", "......###", ".....###.", "....###..", "...###...", "..###....", ".##......", "#........"],
        "sprout": [".##...##.", "####.####", ".###.###.", "..##.##..", "....#....", "....#....", "....#...."],
        "tree": ["..#####..", ".#######.", "#########", "#########", ".#######.", "...###...", "....#....", "...###..."],
        "talk": [".#######.", "#########", "##.#.#.##", "#########", ".#######.", "..##.....", "..#......"],
        "smile": ["..#####..", ".#######.", "##.###.##", "##.###.##", "#########", "##.....##", ".##...##.", "..#####.."],
        "cross": ["...###...", "...###...", "...###...", "#########", "#########", "#########", "...###...", "...###...", "...###..."],
        "ring": ["..#####..", ".##...##.", "##.....##", "##.....##", "##.....##", ".##...##.", "..#####.."],
        "book": ["###...###", "####.####", "#########", "#########", "#########", "####.####"],
        "waves": ["....#....", "..#.#....", "..#.#.#..", "#.#.#.#.#", "#.#.#.#.#", "..#.#.#..", "..#.#....", "....#...."],
        "zig": ["########", "########", ".....##.", "....##..", "...##...", "..##....", "########", "########"],
        "glow": ["...#.....", "...#.....", ".#####...", "...#...#.", "...#..###", ".......#."],
    ]

    private static let named: [(String, String)] = [
        ("coder", "code"), ("devstral", "code"), ("vl", "eye"), ("medgemma", "cross"), ("qwen", "spark"), ("gemma", "gem"), ("gpt", "ring"),
        ("deepseek", "whale"), ("glm", "zig"), ("muse", "glow"), ("llama", "llama"), ("stral", "wind"), ("nemotron", "bolt"), ("phi", "phi"),
        ("granite", "rock"), ("lfm", "drop"), ("bielik", "bird"), ("falcon", "bird"), ("ornith", "bird"), ("apertus", "book"), ("minimax", "waves"),
        ("kimi", "moon"), ("inkling", "pen"), ("seed", "sprout"), ("olmo", "tree"), ("ernie", "talk"), ("smol", "smile"),
    ]

    private static let colors: [String: UInt32] = [
        "Alibaba": 0x6B55D9, "Google": 0x2F7FD6, "OpenAI": 0x2A8F72, "DeepSeek": 0x4560D6, "Z.ai": 0x4F5B73, "Meta": 0x2487B8,
        "Mistral AI": 0xD9693F, "NVIDIA": 0x5B8F27, "Microsoft": 0xB9568F, "IBM": 0x4A6BB0, "Liquid AI": 0x258F96, "SpeakLeash": 0xC4434A,
        "Swiss AI": 0xB84B3E, "MiniMax": 0xC94F7C, "Moonshot AI": 0x55597A, "Thinking Machines": 0x86694C, "Ornith": 0x9A7B1E,
        "ByteDance": 0x3D8B7D, "Baidu": 0x5367C4, "Ai2": 0xA5557F, "TII": 0x8F6A34, "Hugging Face": 0xB98512,
    ]

    static func glyph(_ family: ShelfFamily) -> [String] {
        shapes[named.first { family.name.contains($0.0) }?.1 ?? "spark"] ?? []
    }

    static func color(_ family: ShelfFamily) -> Color {
        let hex = colors[family.maker] ?? 0x6B6B70
        return Color(light: hex, dark: hex)
    }

    static func height(_ bytes: Int64, from low: CGFloat, to high: CGFloat) -> CGFloat {
        let gigabytes = max(0.25, Double(bytes) / 1e9)
        return low + (high - low) * min(1, log2(gigabytes / 0.25) / log2(1600))
    }
}

struct Weight {
    var color: Color
    var glyph: [String] = []
    var label: String?
    var unit: CGFloat = 3
    var handle: CGFloat = 1
    var filled: Double?
    var alpha = 1.0
    var font: CGFloat = 13

    func draw(_ context: GraphicsContext, _ body: CGRect) {
        var context = context
        context.opacity = alpha
        let (dark, light) = (color.mix(with: .black, by: 0.26), color.mix(with: .white, by: 0.22))
        let line = Theme.ghostLine
        if handle > 0.05 {
            let wide = max(5 * unit, (body.width * 0.44 / unit).rounded() * unit)
            let tall = 4 * unit * handle
            let left = body.midX - wide / 2
            var arch = Path()
            arch.addRect(CGRect(x: left + unit, y: body.minY - tall, width: wide - 2 * unit, height: 2 * unit))
            arch.addRect(CGRect(x: left, y: body.minY - tall + unit, width: 2 * unit, height: tall))
            arch.addRect(CGRect(x: left + wide - 2 * unit, y: body.minY - tall + unit, width: 2 * unit, height: tall))
            context.fill(arch, with: .color(Color(light: 0x2A2A30, dark: 0x74747C)))
        }
        context.fill(notched(body), with: .color(line))
        let inside = body.insetBy(dx: unit, dy: unit)
        guard inside.width > 0, inside.height > 0 else { return }
        let face = notched(inside)
        context.fill(face, with: .color(filled == nil ? color : color.mix(with: Theme.card, by: 0.7)))
        context.drawLayer { layer in
            layer.clip(to: face)
            if let filled {
                let level = inside.height * filled
                layer.fill(Path(CGRect(x: inside.minX, y: inside.maxY - level, width: inside.width, height: level)), with: .color(color))
            } else {
                layer.fill(Path(CGRect(x: inside.minX, y: inside.minY, width: inside.width, height: unit)), with: .color(light))
                layer.fill(Path(CGRect(x: inside.maxX - unit * 1.5, y: inside.minY, width: unit * 1.5, height: inside.height)), with: .color(dark))
                layer.fill(Path(CGRect(x: inside.minX, y: inside.maxY - unit * 1.5, width: inside.width, height: unit * 1.5)), with: .color(dark))
            }
        }
        if !glyph.isEmpty {
            let columns = CGFloat(glyph.map(\.count).max() ?? 1)
            let rows = CGFloat(glyph.count)
            let room = label == nil ? inside : CGRect(x: inside.minX, y: inside.minY, width: inside.width, height: inside.height * 0.62)
            let dot = max(1, (min(room.width * 0.66 / columns, room.height * 0.66 / rows) * 2).rounded(.down) / 2)
            var path: [Character: Path] = [:]
            let spot = CGPoint(x: (room.midX - columns * dot / 2).rounded(), y: (room.midY - rows * dot / 2).rounded())
            PriceArt.add(glyph, to: &path, at: spot, pixel: dot)
            for shape in path.values { context.fill(shape, with: .color(.white), style: FillStyle(antialiased: false)) }
        }
        if let label {
            let text = Text(label).font(.system(size: font, weight: .bold)).foregroundStyle(.white)
            context.draw(text, at: CGPoint(x: inside.midX, y: glyph.isEmpty ? inside.midY : inside.minY + inside.height * 0.76))
        }
    }

    private func notched(_ rect: CGRect) -> Path {
        var path = Path()
        guard rect.width > 2 * unit, rect.height > 2 * unit else { return Path(rect) }
        path.move(to: CGPoint(x: rect.minX + unit, y: rect.minY))
        for point in [
            (rect.maxX - unit, rect.minY), (rect.maxX - unit, rect.minY + unit), (rect.maxX, rect.minY + unit), (rect.maxX, rect.maxY - unit),
            (rect.maxX - unit, rect.maxY - unit), (rect.maxX - unit, rect.maxY), (rect.minX + unit, rect.maxY), (rect.minX + unit, rect.maxY - unit),
            (rect.minX, rect.maxY - unit), (rect.minX, rect.minY + unit), (rect.minX + unit, rect.minY + unit),
        ] {
            path.addLine(to: CGPoint(x: point.0, y: point.1))
        }
        path.closeSubpath()
        return path
    }
}

struct FamilyWeight: View {
    let family: ShelfFamily
    var side: CGFloat = 54
    var filled: Double?

    var body: some View {
        SwiftUI.Canvas { context, size in
            let unit = side / 18
            Weight(color: ShelfArt.color(family), glyph: ShelfArt.glyph(family), unit: unit, filled: filled)
                .draw(context, CGRect(x: 0, y: size.height - side, width: side, height: side))
        }
        .frame(width: side, height: side * 1.24)
        .accessibilityHidden(true)
    }
}

enum Motion {
    static func smooth(_ value: Double) -> Double {
        let part = min(1, max(0, value))
        return part * part * (3 - 2 * part)
    }

    static func spring(_ time: Double) -> Double { time <= 0 ? 0 : 1 - exp(-time * 9) * cos(time * 20) }

    static func hop(_ part: Double) -> Double { part <= 0 || part >= 1 ? 0 : 4 * part * (1 - part) }

    static func bounce(_ time: Double, height: Double, beat: Double) -> Double {
        height * hop(time / beat) + height * 0.3 * hop((time - beat) / (beat * 0.6))
    }

    static func ghost(_ context: GraphicsContext, feet: CGPoint, pixel: CGFloat, mood: Ghost.Mood, gaze: CGSize, time: Double) {
        let origin = CGPoint(
            x: (feet.x - CGFloat(GhostArt.width) * pixel / 2).rounded(), y: (feet.y - CGFloat(GhostArt.height) * pixel).rounded()
        )
        GhostFrame.paint(context, at: origin, pixel: pixel, mood: mood, gaze: gaze, tick: Int(max(0, time) / 0.28), scarf: .home)
        GhostFrame.dress(context, at: origin, pixel: pixel, Wardrobe.shared.worn)
    }
}
