import SwiftUI

enum SketchArt {
    static let colors: [Character: Color] = [
        "a": Theme.scarf, "b": Color(light: 0x3F7DE0, dark: 0x4C88E8), "g": Color(light: 0x2C9A69, dark: 0x35A873), "y": Tint.lamp,
        "k": Color(light: 0x33343C, dark: 0x33343C), "m": Color(light: 0xA9ADB8, dark: 0x9FA3AF), "w": Color(light: 0xFFFFFF, dark: 0xE9EAEE),
    ]
    static let paper = Color(light: 0xDFE5EE, dark: 0x4A4F5C)

    static let shapes: [String: [String]] = [
        "App screens": [
            "................", ".kkkk.kkkk.kkkk.", ".kwwk.kbbk.kwwk.", ".kaak.kbbk.kwwk.", ".kaak.kwwk.kggk.", ".kwwk.kwwk.kwwk.",
            ".kmmk.kmmk.kggk.", ".kwwk.kwwk.kwwk.", ".kmmk.kyyk.kggk.", ".kwwk.kwwk.kwwk.", ".kkkk.kkkk.kkkk.", "................",
        ],
        "Web page": [
            "................", ".kkkkkkkkkkkkkk.", ".kaygkkkkkkkkkk.", ".wwwwwwwwwwwwww.", ".wkkkkwwwbbbbww.", ".wwwwwwwwbbybww.",
            ".wmmmmmwwbbbbww.", ".wmmmwwwwgggbww.", ".wwwwwwwwggggww.", ".waaawwwwwwwwww.", ".wwwwwwwwwwwwww.", "................",
        ],
        "Three options": [
            "................", ".wwww.wwww.wwww.", ".wwww.wwww.wwww.", ".waaw.wbww.wggw.", ".waaw.wwbw.wggw.", ".wwww.wbww.wwww.",
            ".wmmw.wwbw.wggw.", ".wwww.wwww.wggw.", ".wmmw.wmmw.wwww.", ".wmww.wmww.wmmw.", ".wwww.wwww.wwww.", "................",
        ],
        "Small tool": [
            "................", ".wwwwwwwwwwwwww.", ".wwwwaawwwwwwww.", ".wmmmaammmmmmmw.", ".wwwwaawwwwwwww.", ".wwwwwwwwwbbwww.",
            ".wmmmmmmmmbbmmw.", ".wwwwwwwwwbbwww.", ".wwwwwwwwwwwwww.", ".wggggwwwwkkkww.", ".wwwwwwwwwwwwww.", "................",
        ],
        "Poster or card": [
            "....wwwwwwww....", "....wyyyyyyw....", "....wyyaayyw....", "....wyaaaayw....", "....wyaaaayw....", "....wyyaayyw....",
            "....wyyyyygw....", "....wyggyggw....", "....wggggbbw....", "....wwwwwwww....", "....wkkkkwww....", "....wwwwwwww....",
        ],
        "Pitch": [
            "................", ".wwwwwwwwwwwwww.", ".wkkkkwwwwwwwaw.", ".wwwwwwwwwwwaww.", ".wwwwwwwwwwawbw.", ".wwwwwwwaaawwbw.",
            ".wwwwwwawwwbwbw.", ".wwaaaawwbwbwbw.", ".wwwwbwwwbwbwbw.", ".wwbwbwbwbwbwbw.", ".wwwwwwwwwwwwww.", "................",
        ],
        "Lesson or talk": [
            "................", ".wwwwwwwwww.....", ".wkkkkwwwww.....", ".wwwwwwwwww.yy..", ".wmmmmmwwww.yy..", ".wwwwwwwwwwbbbb.",
            ".wmmmmwwwbbbbbb.", ".wwwwwwwwww.bbb.", ".waawwwwwww.bbb.", ".wwwwwwwwww.bbb.", "............k.k.", "............k.k.",
        ],
        "Project update": [
            "................", ".wwwwwwwwwwwwww.", ".wwwgwwwwwwwwww.", ".wgwgwkkkkkkkww.", ".wwgwwwwwwwwwww.", ".wwwgwwwwwwwwww.",
            ".wgwgwkkkkkwwww.", ".wwgwwwwwwwwwww.", ".waawwwwwwwwwww.", ".waawwmmmmmmwww.", ".wwwwwwwwwwwwww.", "................",
        ],
    ]

    static func draw(_ context: GraphicsContext, _ name: String, at origin: CGPoint, pixel: CGFloat, part: Double = 1) -> CGPoint? {
        guard let rows = shapes[name] else { return nil }
        let all = rows.count * 16
        let done = Int(Double(all) * min(1, max(0, part)))
        var tip: CGPoint?
        var paths: [Character: Path] = [:]
        for step in 0 ..< done {
            let y = step / 16
            let x = y.isMultiple(of: 2) ? step % 16 : 15 - step % 16
            let row = Array(rows[y].utf8)
            tip = CGPoint(x: origin.x + (CGFloat(x) + 0.5) * pixel, y: origin.y + (CGFloat(y) + 0.5) * pixel)
            let cell = Character(UnicodeScalar(row[x]))
            if cell != "." { paths[cell, default: Path()].addRect(CGRect(x: origin.x + CGFloat(x) * pixel, y: origin.y + CGFloat(y) * pixel, width: pixel, height: pixel)) }
        }
        for (cell, path) in paths { context.fill(path, with: .color(colors[cell] ?? Theme.ghostLine), style: FillStyle(antialiased: false)) }
        return done < all ? tip : nil
    }
}

struct StudioPlan: Equatable {
    static let row: CGFloat = 142
    static let height: CGFloat = 326
    static let across = 4

    let width: CGFloat
    var stage: CGFloat { width >= 640 ? 236 : 0 }
    private var cell: CGFloat { max(1, (width - stage - 32) / CGFloat(Self.across)) }
    var pixel: CGFloat { cell >= 116 ? 6 : cell >= 100 ? 5 : 4 }

    func frame(_ at: Int) -> CGRect {
        let (wide, tall) = (16 * pixel + 12, 12 * pixel + 12)
        let middle = stage + 16 + cell * (CGFloat(at % Self.across) + 0.5)
        return CGRect(x: (middle - wide / 2).rounded(), y: 26 + CGFloat(at / Self.across) * Self.row + (84 - tall) / 2, width: wide, height: tall)
    }
}

struct StudioHero: View {
    @State private var opened = Date.now
    @State private var width: CGFloat = 0
    @State private var pointed: String?
    @State private var chosen = "Web page"
    @State private var since = Date.now
    let pick: (Template) -> Void

    var body: some View {
        let plan = StudioPlan(width: width)
        Diorama(height: StudioPlan.height, length: 2.2, wake: Wake(pointed: pointed, chosen: chosen, plan: plan)) { beat in
            StudioScene(time: beat.time, plan: plan, templates: Template.all, pointed: pointed, chosen: chosen, near: beat.since(since), age: beat.since(opened))
        } front: {
            VStack(spacing: 0) {
                ForEach(0 ..< 2, id: \.self) { row in
                    HStack(spacing: 0) {
                        ForEach(Template.all.dropFirst(row * StudioPlan.across).prefix(StudioPlan.across)) { template in button(template) }
                    }
                    .frame(height: StudioPlan.row)
                }
            }
            .padding(.top, 14)
            .padding(.leading, plan.stage + 16)
            .padding(.trailing, 16)
        }
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { width = $0 }
    }

    private struct Wake: Equatable {
        let pointed: String?
        let chosen: String
        let plan: StudioPlan
    }

    private func button(_ template: Template) -> some View {
        Button { pick(template) } label: {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Text(template.name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.horizontal, 3)
                    .padding(.bottom, 20)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help("New \(template.making == .slides ? "slides" : "design"): \(template.name)")
        .onHover { inside in
            if inside {
                pointed = template.name
                chosen = template.name
                since = .now
            } else if pointed == template.name {
                pointed = nil
            }
        }
    }
}

struct StudioScene: View {
    private static let wood = Color(light: 0xB98A62, dark: 0x8A6444)
    private static let metal = Color(light: 0x7C8294, dark: 0x6A7082)
    private static let brush = ["..aa", ".aaa", ".aa.", "mm..", "k...", "k..."]

    let time: Double
    let plan: StudioPlan
    let templates: [Template]
    let pointed: String?
    let chosen: String
    let near: Double
    let age: Double

    var body: some View {
        SwiftUI.Canvas { context, size in
            guard plan.width > 200 else { return }
            for (at, template) in templates.enumerated() { hang(context, template, at) }
            if plan.stage > 0 { stage(context, size) }
        }
        .accessibilityHidden(true)
    }

    private func hang(_ context: GraphicsContext, _ template: Template, _ at: Int) {
        let after = age - 0.1 - Double(at) * 0.07
        guard after > 0 else { return }
        let box = plan.frame(at)
        let nail = CGPoint(x: box.midX, y: box.minY - 12)
        let swing = pointed == template.name ? 7 * exp(-near * 2.6) * sin(near * 11) : after < 1.4 ? 9 * exp(-after * 3.4) * cos(after * 10) : 0
        var context = context
        context.opacity = min(1, after / 0.12)
        context.translateBy(x: nail.x, y: nail.y)
        context.rotate(by: .degrees(swing))
        context.translateBy(x: -nail.x, y: -nail.y)
        var string = Path()
        string.move(to: CGPoint(x: box.minX + 14, y: box.minY))
        string.addLine(to: nail)
        string.addLine(to: CGPoint(x: box.maxX - 14, y: box.minY))
        context.stroke(string, with: .color(Theme.muted), lineWidth: 1.5)
        context.fill(Path(CGRect(x: nail.x - 2, y: nail.y - 2, width: 4, height: 4)), with: .color(Theme.muted))
        Weight(color: template.making == .slides ? Self.metal : Self.wood, unit: 3, handle: 0).draw(context, box)
        let inside = box.insetBy(dx: 6, dy: 6)
        context.fill(Path(inside), with: .color(SketchArt.paper))
        _ = SketchArt.draw(context, template.name, at: inside.origin, pixel: plan.pixel)
        if pointed == template.name { context.stroke(Path(box.insetBy(dx: -4, dy: -4)), with: .color(Theme.accent), lineWidth: 2) }
    }

    private func stage(_ context: GraphicsContext, _ size: CGSize) {
        let floor = size.height - 40
        context.fill(Path(CGRect(x: 20, y: floor, width: plan.stage - 32, height: 3)), with: .color(Theme.faint))
        let board = CGRect(x: 100, y: floor - 134, width: 108, height: 84)
        for (from, to) in [(board.minX + 24, board.minX + 6), (board.maxX - 24, board.maxX - 6), (board.midX, board.midX)] {
            var leg = Path()
            leg.move(to: CGPoint(x: from, y: board.minY - 14))
            leg.addLine(to: CGPoint(x: to, y: floor))
            context.stroke(leg, with: .color(Theme.ghostLine), lineWidth: 8)
            context.stroke(leg, with: .color(Self.wood), lineWidth: 5)
        }
        Weight(color: Self.wood, unit: 3, handle: 0).draw(context, CGRect(x: board.minX - 6, y: board.maxY, width: board.width + 12, height: 12))
        context.fill(Path(board), with: .color(Theme.ghostLine))
        let paper = board.insetBy(dx: 3, dy: 3)
        context.fill(Path(paper), with: .color(SketchArt.paper))
        let part = (min(near, age - 0.4) - 0.1) / 1.25
        let tip = SketchArt.draw(context, chosen, at: CGPoint(x: board.minX + 6, y: board.minY + 6), pixel: 6, part: part)
        let rest = CGPoint(x: board.minX - 18, y: floor - 44)
        let hand = tip ?? rest
        let painting = tip != nil
        let hop = !painting && part > 1 && part < 1.5 ? Motion.bounce((part - 1) * 1.25, height: 16, beat: 0.34) : 0
        Motion.ghost(
            context, feet: CGPoint(x: 58, y: floor - hop), pixel: 4, mood: part >= 1 && part < 1.9 ? .happy : .idle, gaze: CGSize(width: 1, height: painting ? -1 : 0), time: time
        )
        context.sprite(Self.brush, at: CGPoint(x: hand.x - (painting ? 2 : 0), y: hand.y - (painting ? 4 : hop)), pixel: 4, colors: SketchArt.colors)
    }
}
