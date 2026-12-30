import SwiftUI

struct ShelfStage: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date.now.addingTimeInterval(StageScene.intro)
    @State private var before: Int?
    @State private var party = Date.distantPast
    @State private var pointed: Int?
    @State private var pointing = Date.distantPast
    @State private var busy = true
    let family: ShelfFamily
    let size: ShelfSize
    let pick: (ShelfSize) -> Void

    var body: some View {
        let pull = Shelf.shared.pulls[size.id]
        let filled = pull?.share ?? (size.ready || size.received == 0 ? nil : Double(size.received) / Double(max(1, size.bytes)))
        let chosen = family.sizes.firstIndex { $0.id == size.id } ?? 0
        ZStack(alignment: .bottom) {
            TimelineView(.animation(minimumInterval: busy ? 1.0 / 60 : pull != nil ? 1.0 / 20 : 0.56, paused: still)) { context in
                let now = context.date
                StageScene(
                    time: still ? StageScene.length : now.timeIntervalSince(start), family: family, chosen: chosen, before: before,
                    filled: filled, flow: pull != nil && !still ? now.timeIntervalSinceReferenceDate : nil,
                    party: still ? 9 : now.timeIntervalSince(party), pointed: pointed, pointing: still ? 9 : now.timeIntervalSince(pointing)
                )
            }
            if family.sizes.count > 1 {
                HStack(spacing: 0) {
                    ForEach(Array(family.sizes.enumerated()), id: \.element.id) { at, item in
                        Button { choose(item, at: at, from: chosen) } label: {
                            VStack(spacing: 1) {
                                Spacer(minLength: 0)
                                Text(item.bytes.gigabytes).font(.system(size: 12, weight: at == chosen ? .semibold : .regular))
                                    .foregroundStyle(at == chosen ? Theme.text : item.runs ? Theme.muted : Theme.faint)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                Image(systemName: item.ready ? "checkmark" : "circle.fill")
                                    .font(.system(size: item.ready ? 9 : 5, weight: .bold))
                                    .foregroundStyle(at == chosen || item.ready ? Theme.text : .clear)
                                    .frame(height: 12)
                            }
                            .padding(.bottom, 9)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .onHover { point($0 ? at : nil, was: at) }
                        .help("\(item.label): \(item.fit.verdict.words)")
                        .accessibilityLabel("\(item.label), \(item.bytes.gigabytes), \(item.fit.verdict.words)")
                        .accessibilityAddTraits(at == chosen ? .isSelected : [])
                    }
                }
                .frame(maxWidth: StageScene.slot * CGFloat(family.sizes.count))
                .frame(height: 136)
                .padding(.horizontal, StageScene.inset)
            }
        }
        .frame(height: StageScene.height(family.sizes.count))
        .contentShape(.rect)
        .onTapGesture { choose(size, at: chosen, from: chosen) }
        .background(Theme.card, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.border) }
        .clipShape(.rect(cornerRadius: 22))
        .onChange(of: size.id) { old, _ in
            before = family.sizes.firstIndex { $0.id == old }
            start = .now
            busy = true
        }
        .onChange(of: size.ready) { _, ready in
            guard ready else { return }
            party = .now
            busy = true
        }
        .task(id: [start, party, pointing]) {
            let ends = max(start.addingTimeInterval(StageScene.length), party.addingTimeInterval(2.4), pointing.addingTimeInterval(0.4))
            try? await Task.sleep(for: .seconds(max(0, ends.timeIntervalSinceNow)))
            if !Task.isCancelled { busy = false }
        }
    }

    private func choose(_ item: ShelfSize, at: Int, from chosen: Int) {
        guard at == chosen else { return pick(item) }
        before = nil
        start = .now
        busy = true
    }

    private func point(_ at: Int?, was: Int) {
        guard at != nil || pointed == was else { return }
        pointed = at
        pointing = .now
        busy = true
    }
}

struct StageScene: View {
    static func height(_ count: Int) -> CGFloat { count > 1 ? 452 : 296 }
    static let inset: CGFloat = 20
    static let slot: CGFloat = 98
    static let intro = 0.95
    static let length = 4.0

    let time: Double
    let family: ShelfFamily
    let chosen: Int
    var before: Int?
    var filled: Double?
    var flow: Double?
    var party = 9.0
    var pointed: Int?
    var pointing = 9.0

    private var size: ShelfSize { family.sizes[chosen] }
    private var heavy: Bool { family.sizes.count > 1 && size.id == family.largest?.id }
    private var verdict: Verdict { size.fit.verdict }
    private var ratio: Double { ratio(chosen) }
    private var crushes: Bool { ratio > 1.5 }
    private var lift: Double { heavy ? 1.15 : 0.5 }
    private var land: Double { lift + (heavy ? 0.42 : 0.26) }
    private var fall: Double { heavy ? 0.22 : 0.26 }
    private var after: Double { time - land }
    private var color: Color { ShelfArt.color(family) }
    private let red = Color(light: 0xC0353A, dark: 0xD0555A)
    private let amber = Color(light: 0xB97A1C, dark: 0xD9A23B)

    private func ratio(_ at: Int) -> Double {
        let fit = family.sizes[at].fit
        return Double(fit.need) / Double(max(1, fit.room))
    }

    var body: some View {
        SwiftUI.Canvas { context, canvas in draw(context, canvas) }.accessibilityHidden(true)
    }

    private func draw(_ whole: GraphicsContext, _ canvas: CGSize) {
        var context = whole
        if heavy {
            let early = time > 0.1 && time < land - fall ? 2.2 * min(1, time) : 0
            let late = after > 0 ? 18 * exp(-after * 3.8) : 0
            context.translateBy(x: sin(time * 83) * (early * 0.4 + late), y: cos(time * 71) * (early * 0.4 + late))
        }
        let stage = Stage(canvas: canvas, count: family.sizes.count)
        let squash = squash
        let rim = stage.floor - Stage.tall * squash
        if family.sizes.count > 1 { shelf(context, stage) }
        box(context, stage, rim: rim)
        for at in family.sizes.indices where at != chosen || time < 0 { waiting(context, stage, at) }
        if time >= 0 {
            if family.sizes.count > 1 { slot(context, stage) }
            if let before, before != chosen, time < 0.5 { returning(context, stage, before) }
            block(context, stage, rim: rim)
        }
        parcels(context, stage, rim: rim)
        dust(context, x: stage.center, y: crushes ? rim : stage.floor, width: goal(stage).width)
        ghost(context, stage)
        confetti(context, stage)
        context.draw(
            Text("\(size.fit.room.gigabytes) of memory for models").font(.system(size: 12.5, weight: .medium)).foregroundStyle(Theme.muted),
            at: CGPoint(x: stage.center, y: stage.floor + 19)
        )
        if heavy, after > 0, after < 0.18 {
            whole.fill(Path(CGRect(origin: .zero, size: canvas)), with: .color((verdict == .no ? red : color).opacity(0.34 * (1 - after / 0.18))))
        }
    }

    private var squash: Double {
        if after > 0 { return crushes ? 1 - 0.46 * Motion.spring(after) : 1 }
        guard let before, ratio(before) > 1.5, time < 0.6 else { return 1 }
        return 0.54 + 0.46 * Motion.spring(max(0, time))
    }

    private func goal(_ stage: Stage) -> CGSize {
        crushes
            ? CGSize(width: min(stage.wide * 1.5, stage.canvas.width * 0.6), height: min(118, 80 + 14 * log2(ratio)))
            : CGSize(width: stage.wide - 18, height: max(14, Stage.tall * ratio))
    }

    private func shelf(_ context: GraphicsContext, _ stage: Stage) {
        let board = CGRect(x: stage.left - 6, y: stage.plank, width: stage.slot * CGFloat(family.sizes.count) + 12, height: 8)
        context.fill(Path(roundedRect: board, cornerRadius: 3), with: .color(Theme.muted))
    }

    private func home(_ stage: Stage, _ at: Int) -> CGRect {
        let item = family.sizes[at]
        let tall = (ShelfArt.height(item.bytes, from: 32, to: 86)).rounded()
        let wide = min(stage.slot - 8, max(44, tall * 0.92))
        return CGRect(x: stage.left + stage.slot * (CGFloat(at) + 0.5) - wide / 2, y: stage.plank - tall, width: wide, height: tall)
    }

    private func weight(_ at: Int, _ stage: Stage) -> Weight {
        let item = family.sizes[at]
        let short = item.label.split(separator: " ").last.map(String.init) ?? item.label
        return Weight(color: item.runs ? color : color.mix(with: Theme.card, by: 0.45), label: short, unit: 3, font: stage.slot < 60 ? 10.5 : short.count > 5 ? 11 : 13)
    }

    private func waiting(_ context: GraphicsContext, _ stage: Stage, _ at: Int) {
        if at == before, time < 0.5 { return }
        var rect = home(stage, at)
        if time < 0 {
            let since = time + StageScene.intro - 0.1 - Double(at) * 0.06
            if since < 0 { return }
            if since < 0.24 { rect.origin.y -= 190 * (1 - pow(since / 0.24, 2)) } else { rect.origin.y -= Motion.bounce(since - 0.24, height: 14, beat: 0.2) }
        }
        if at == pointed {
            rect.origin.y -= 8 * Motion.spring(pointing)
        }
        if after > 0, heavy { rect.origin.y -= 26 * Motion.hop((after - Double(abs(at - chosen)) * 0.03) / 0.36) }
        weight(at, stage).draw(context, rect)
    }

    private func slot(_ context: GraphicsContext, _ stage: Stage) {
        let rect = home(stage, chosen).insetBy(dx: 1.5, dy: 1.5)
        context.stroke(
            Path(roundedRect: rect, cornerRadius: 4), with: .color(Theme.faint.opacity(min(1, time / 0.3))),
            style: StrokeStyle(lineWidth: 1.5, dash: [4, 4])
        )
    }

    private func flight(_ part: Double, _ stage: Stage, from rect: CGRect, to end: CGSize) -> CGRect {
        let eased = Motion.smooth(part)
        let start = CGPoint(x: rect.midX, y: rect.maxY)
        let apex = CGPoint(x: stage.center, y: 46)
        let bend = CGPoint(x: start.x, y: 10)
        let (a, b, c) = ((1 - eased) * (1 - eased), 2 * eased * (1 - eased), eased * eased)
        let foot = CGPoint(x: a * start.x + b * bend.x + c * apex.x, y: a * start.y + b * bend.y + c * apex.y)
        let wide = rect.width + (end.width - rect.width) * eased
        let tall = rect.height + (end.height - rect.height) * eased
        return CGRect(x: foot.x - wide / 2, y: foot.y - tall, width: wide, height: tall)
    }

    private func returning(_ context: GraphicsContext, _ stage: Stage, _ at: Int) {
        let share = ratio(at)
        let was = share > 1.5
            ? CGSize(width: min(stage.wide * 1.5, stage.canvas.width * 0.6), height: min(118, 80 + 14 * log2(share)))
            : CGSize(width: stage.wide - 18, height: max(14, Stage.tall * share))
        let rest = share > 1.5 ? stage.floor - Stage.tall * 0.54 : stage.floor - 4
        let part = Motion.smooth(time / 0.5)
        let end = home(stage, at)
        let wide = was.width + (end.width - was.width) * part
        let tall = was.height + (end.height - was.height) * part
        let x = stage.center + (end.midX - stage.center) * part
        let y = rest + (end.maxY - rest) * part - 150 * Motion.hop(part)
        var spun = context
        spun.translateBy(x: x, y: y - tall / 2)
        spun.rotate(by: .degrees((end.midX < stage.center ? -360 : 360) * part))
        spun.translateBy(x: -x, y: -(y - tall / 2))
        weight(at, stage).draw(spun, CGRect(x: x - wide / 2, y: y - tall, width: wide, height: tall))
    }

    private func block(_ whole: GraphicsContext, _ stage: Stage, rim: CGFloat) {
        var context = whole
        let end = goal(stage)
        let wait = heavy ? 0.35 : 0.04
        let part = (time - wait) / (lift - wait)
        var rect = flight(part, stage, from: home(stage, chosen), to: end)
        if heavy, time < wait { rect.origin.x += sin(time * 90) * 2.4 }
        let rest = crushes ? rim : stage.floor - 4
        if time > land - fall, after <= 0 {
            let drop = pow((time - land + fall) / fall, 2)
            rect.origin.y = 46 + (rest - 46) * drop - end.height
        } else if after > 0 {
            rect.origin.y = rest - end.height - Motion.bounce(after, height: heavy ? 8 : 22, beat: heavy ? 0.2 : 0.28)
            let flat = 7 * exp(-after * 9) * cos(after * 26)
            rect = CGRect(x: rect.minX, y: rect.minY + flat, width: rect.width, height: rect.height - flat)
        }
        if crushes, after > 0 {
            context.translateBy(x: stage.center, y: rect.maxY)
            context.rotate(by: .degrees(-5 * Motion.spring(after)))
            context.translateBy(x: -stage.center, y: -rect.maxY)
        }
        let flown = Motion.smooth(part)
        let landed = after > 0
        var weight = weight(chosen, stage)
        weight.color = color
        weight.unit = 3 + (landed ? 1 : flown)
        weight.handle = crushes ? 1 : 1 - flown
        weight.filled = landed ? filled : nil
        weight.font = 13 + 5 * flown
        if flown > 0.55 { weight.label = rect.height > 30 ? size.fit.need.gigabytes : nil }
        weight.draw(context, rect)
        if flown > 0.55, rect.height <= 30 {
            context.draw(
                Text(size.fit.need.gigabytes).font(.system(size: 17, weight: .bold)).foregroundStyle(Theme.text),
                at: CGPoint(x: stage.center, y: rect.minY - 14)
            )
        }
        let limit = stage.floor - Stage.tall
        if !crushes, ratio > 1, after > 0.25 {
            let shown = min(1, (after - 0.25) / 0.25)
            let over = CGRect(x: rect.minX + 4, y: rect.minY + 4, width: rect.width - 8, height: max(1, (limit - rect.minY - 4) * shown))
            context.drawLayer { layer in
                layer.clip(to: Path(over))
                layer.fill(Path(over), with: .color(red))
                var stripes = Path()
                for step in stride(from: over.minX - over.height, to: over.maxX, by: 14) {
                    stripes.move(to: CGPoint(x: step, y: over.maxY))
                    stripes.addLine(to: CGPoint(x: step + over.height, y: over.minY))
                }
                layer.stroke(stripes, with: .color(.white.opacity(0.4)), lineWidth: 5)
            }
            var line = Path()
            line.move(to: CGPoint(x: stage.center - (stage.wide / 2 + 22) * shown, y: limit))
            line.addLine(to: CGPoint(x: stage.center + (stage.wide / 2 + 22) * shown, y: limit))
            context.stroke(line, with: .color(Theme.text), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
        }
    }

    private func box(_ context: GraphicsContext, _ stage: Stage, rim: CGFloat) {
        let (left, right) = (stage.center - stage.wide / 2, stage.center + stage.wide / 2)
        let middle = (rim + stage.floor) / 2
        let bulge = crushes && after > 0 ? 26 * Motion.spring(after) : 0
        let shade = CGRect(x: left - 8, y: stage.floor + 4, width: stage.wide + 16, height: 5)
        context.fill(Path(roundedRect: shade, cornerRadius: 2.5), with: .color(Theme.ghostLine.opacity(0.12)))
        var frame = Path()
        frame.move(to: CGPoint(x: left, y: rim))
        frame.addQuadCurve(to: CGPoint(x: left, y: stage.floor), control: CGPoint(x: left - bulge, y: middle))
        frame.addLine(to: CGPoint(x: right, y: stage.floor))
        frame.addQuadCurve(to: CGPoint(x: right, y: rim), control: CGPoint(x: right + bulge, y: middle))
        let tone = verdict == .no ? red : verdict == .tight ? amber : Theme.muted
        let paint = Theme.muted.mix(with: tone, by: min(1, max(0, after / 0.2)))
        context.stroke(frame, with: .color(paint), style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
    }

    private func parcels(_ context: GraphicsContext, _ stage: Stage, rim: CGFloat) {
        guard let flow, let filled, after > 0.6 else { return }
        let end = goal(stage)
        let floor = stage.floor - 4 - end.height * filled
        for at in 0 ..< 9 {
            let turn = flow * 0.9 + Double(at) / 9
            let part = turn - turn.rounded(.down)
            let lane = Double((Int(turn) * 31 + at * 47) % 17) / 16 - 0.5
            let y = -10 + (floor + 10) * part * part
            let side: CGFloat = at % 3 == 0 ? 11 : 8
            context.fill(
                Path(CGRect(x: stage.center + lane * (end.width - 24) - side / 2, y: y - side, width: side, height: side)),
                with: .color(at % 4 == 0 ? color.mix(with: .white, by: 0.35) : color), style: FillStyle(antialiased: false)
            )
        }
    }

    private func dust(_ context: GraphicsContext, x: CGFloat, y: CGFloat, width: CGFloat) {
        guard after > 0, after < 1.1 else { return }
        for at in 0 ..< (heavy ? 44 : 16) {
            let side: CGFloat = at % 2 == 0 ? 1 : -1
            let seed = Double(at * 37 % 23) / 23
            let height = (heavy ? 260 : 110) * (0.35 + Double(at * 53 % 19) / 19) * after - 380 * after * after
            guard height > -6 else { continue }
            let pixel: CGFloat = heavy ? 7 : 4
            context.fill(
                Path(CGRect(x: x + side * (width / 2 + (heavy ? 190 : 80) * (0.3 + seed) * after), y: y - height - pixel, width: pixel, height: pixel)),
                with: .color((at % 3 == 0 ? color : Theme.faint).opacity(1 - after / 1.1)), style: FillStyle(antialiased: false)
            )
        }
    }

    private func confetti(_ context: GraphicsContext, _ stage: Stage) {
        guard party >= 0, party < 2.2 else { return }
        let colors = [color, Theme.scarf, Color(light: 0x2A9D7C, dark: 0x2A9D7C), Color(light: 0xC9940F, dark: 0xD9A23B), Color(light: 0x2F7FD6, dark: 0x2F7FD6)]
        for at in 0 ..< 70 {
            let angle = -Double.pi / 2 + (Double(at * 41 % 70) / 70 - 0.5) * 2.1
            let speed = 230 + Double(at * 29 % 31) / 31 * 260
            let drag = (1 - exp(-party * 1.9)) / 1.9
            let x = stage.center + cos(angle) * speed * drag + sin(party * 6 + Double(at)) * 5
            let y = stage.floor - 70 + sin(angle) * speed * drag + 95 * party * party
            let turn = abs(cos(party * 9 + Double(at)))
            context.fill(
                Path(CGRect(x: x, y: y, width: 7, height: max(2, 7 * turn))),
                with: .color(colors[at % colors.count].opacity(min(1, (2.2 - party) / 0.6))), style: FillStyle(antialiased: false)
            )
        }
    }

    private func ghost(_ context: GraphicsContext, _ stage: Stage) {
        let reach = max(stage.wide, crushes && after > 0 ? goal(stage).width : 0) / 2
        let near = stage.center - max(stage.wide / 2, reach) - (stage.canvas.width < 560 ? 45 : 66)
        let far = stage.center - stage.wide / 2 - (stage.canvas.width < 560 ? 45 : 66)
        var feet = CGPoint(x: far + (near - far) * min(1, max(0, after * 5)), y: stage.floor + 4)
        var mood = Ghost.Mood.idle
        var gaze = CGSize(width: 0, height: 1)
        if time > 0.05, after < 0.1 { gaze = CGSize(width: 1, height: time < lift * 0.4 ? 1 : -1) } else if after >= 0.1 { gaze = CGSize(width: 1, height: 0) }
        if party >= 0, party < 2.2 {
            mood = .happy
            feet.y -= 34 * Motion.hop((party / 0.44).truncatingRemainder(dividingBy: 1))
        } else if after > 0 {
            if heavy, after < 0.66 {
                feet.y -= 74 * Motion.hop(after / 0.66)
            } else if verdict != .no, after > (heavy ? 0.9 : 0.4), after < (heavy ? 1.92 : 1.42) {
                feet.y -= 20 * Motion.hop(((after - (heavy ? 0.9 : 0.4)) / 0.34).truncatingRemainder(dividingBy: 1))
            }
            if after > 0.4 { mood = verdict == .no ? .sad : after < 2.2 ? .happy : .idle }
        }
        Motion.ghost(context, feet: feet, pixel: 4, mood: mood, gaze: gaze, time: time)
    }
}

struct Stage {
    static let tall: CGFloat = 130
    let canvas: CGSize
    let slot: CGFloat
    let left: CGFloat
    let floor: CGFloat = 250
    let center: CGFloat
    let wide: CGFloat
    let plank: CGFloat

    init(canvas: CGSize, count: Int) {
        self.canvas = canvas
        plank = count > 1 ? canvas.height - 48 : canvas.height + 130
        slot = min(StageScene.slot, (canvas.width - 2 * StageScene.inset) / CGFloat(count))
        left = (canvas.width - slot * CGFloat(count)) / 2
        wide = min(238, canvas.width * 0.44)
        center = canvas.width * (canvas.width < 560 ? 0.6 : 0.54)
    }
}
