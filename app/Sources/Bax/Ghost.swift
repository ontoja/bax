import AppKit
import SwiftUI

nonisolated enum GhostArt {
    static let width = 16
    static let height = 19
    static let leftEye = 4
    static let rightEye = 10
    static let eyeTop = 5

    static let body = [
        ".....oooooo.....",
        "...oo######oo...",
        "..o########sso..",
        ".o##########sso.",
        ".o###########so.",
        ".o###########so.",
        ".o###########so.",
        ".o###########so.",
        ".o#pp#####pp#so.",
        ".o###########so.",
        "orrrrrrrrrrrrddo",
        "oddrrrrrrrrrdddo",
        ".o#######rrd#so.",
        ".o#######rrd#so.",
        ".o#######ddd#so.",
        ".o###########so.",
    ]

    static let tails = [
        [".o##########sso.", ".o##oo###oo#sso.", "..oo..ooo..ooo.."],
        [".o##########sso.", ".oo###oo###oosso", "..oooo..ooo..oo."],
    ]

    static func rows(tail: Int) -> [String] {
        body + tails[tail % tails.count]
    }
}

enum Scarf: Equatable {
    case home
    case session(String)
    case helper(Int)

    var color: Color {
        switch self {
        case .home: Theme.scarf
        case .helper(let at): Theme.scarves[at % Theme.scarves.count]
        case .session(let id): Theme.scarves[id.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) & 0xffff } % Theme.scarves.count]
        }
    }

    var shade: Color { self == .home ? Theme.scarfShade : color.mix(with: .black, by: 0.24) }
}

struct Ghost: View {
    enum Mood: Equatable {
        case idle, typing, working, waiting, happy, asleep, sad, listening, speaking
    }

    var pixel: CGFloat = 2.5
    var mood = Mood.idle
    var gaze = CGSize.zero
    var scarf = Scarf.home
    var outfit: Outfit?

    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        let pace = mood == .working ? 0.14 : 0.28
        let room = CGFloat(Outfit.headroom) * pixel
        let worn = outfit ?? (scarf == .home && pixel >= 1.5 ? Wardrobe.shared.worn : .none)
        Reel(every: pace, paused: still || mood == .asleep) { date in
            let tick = still ? 1 : Int(date.timeIntervalSinceReferenceDate / pace)
            GhostFrame(pixel: pixel, mood: mood, gaze: gaze, tick: tick, scarf: scarf, outfit: worn).padding(.top, room)
        }
        .padding(.top, -room)
        .frame(width: CGFloat(GhostArt.width) * pixel, height: CGFloat(GhostArt.height) * pixel)
        .accessibilityHidden(true)
    }
}

struct GhostFrame: View {
    let pixel: CGFloat
    let mood: Ghost.Mood
    let gaze: CGSize
    let tick: Int
    var scarf = Scarf.home
    var outfit: Outfit?

    var body: some View {
        let room = CGFloat(Outfit.headroom) * pixel
        let worn = outfit ?? (scarf == .home && pixel >= 1.5 ? Wardrobe.shared.worn : .none)
        SwiftUI.Canvas { context, _ in
            let origin = CGPoint(x: 0, y: room)
            Self.paint(context, at: origin, pixel: pixel, mood: mood, gaze: gaze, tick: tick, scarf: scarf)
            Self.dress(context, at: origin, pixel: pixel, worn, asleep: mood == .asleep)
        }
        .padding(.top, -room)
    }

    static func dress(_ context: GraphicsContext, at origin: CGPoint, pixel: CGFloat, _ outfit: Outfit, asleep: Bool = false) {
        let art = outfit.art
        for (cell, path) in shapes(art.rows, at: CGPoint(x: origin.x, y: origin.y + CGFloat(art.top) * pixel), pixel: pixel) {
            guard let color = Outfit.color(cell) else { continue }
            context.fill(path, with: .color(asleep ? color.opacity(0.4) : color), style: FillStyle(antialiased: false))
        }
    }

    private static func shapes<Row: StringProtocol>(_ rows: [Row], at origin: CGPoint, pixel: CGFloat) -> [Character: Path] {
        var shapes: [Character: Path] = [:]
        for (y, row) in rows.enumerated() {
            for (x, cell) in row.enumerated() where cell != "." && cell != " " {
                shapes[cell, default: Path()].addRect(CGRect(x: origin.x + CGFloat(x) * pixel, y: origin.y + CGFloat(y) * pixel, width: pixel, height: pixel))
            }
        }
        return shapes
    }

    static func paint(_ context: GraphicsContext, at origin: CGPoint, pixel: CGFloat, mood: Ghost.Mood, gaze: CGSize = .zero, tick: Int, scarf: Scarf) {
        func fill(_ x: Int, _ y: Int, _ color: Color, width: Int = 1, height: Int = 1) {
            let box = CGRect(
                x: origin.x + CGFloat(x) * pixel, y: origin.y + CGFloat(y) * pixel,
                width: CGFloat(width) * pixel, height: CGFloat(height) * pixel
            )
            context.fill(Path(box), with: .color(color), style: FillStyle(antialiased: false))
        }
        let asleep = mood == .asleep
        let (cloth, fold) = (scarf.color, scarf.shade)
        for (cell, path) in shapes(GhostArt.rows(tail: asleep ? 0 : tick / 2), at: origin, pixel: pixel) {
            let color: Color? = switch cell {
            case "o": asleep ? Theme.faint.opacity(0.55) : Theme.ghostLine
            case "r": asleep ? Theme.button : cloth
            case "d": asleep ? Theme.button : fold
            case _ where asleep: Theme.track
            case "#": Theme.ghost
            case "s": Theme.ghostShade
            case "p": Theme.blush
            default: nil
            }
            if let color { context.fill(path, with: .color(color), style: FillStyle(antialiased: false)) }
        }
        let look = direction(mood, gaze: gaze, tick: tick)
        if mood == .sad {
            fill(6, 8, Theme.ghostEye, width: 2)
            fill(5, 9, Theme.ghostEye)
            fill(8, 9, Theme.ghostEye)
        } else if let mouth = mouth(mood, tick: tick) {
            fill(7 - mouth.width / 2, 9, Theme.ghostEye, width: mouth.width, height: 1)
            if mouth.height == 2 { fill(7 - mouth.width / 2, 8, Theme.ghostEye, width: mouth.width) }
        }
        for eye in [GhostArt.leftEye, GhostArt.rightEye - 1] {
            let x = eye + look.x
            let y = GhostArt.eyeTop + look.y
            if asleep {
                fill(x, y + 2, Theme.faint, width: 3)
            } else if mood == .happy {
                fill(x, y + 1, Theme.ghostEye)
                fill(x + 1, y, Theme.ghostEye)
                fill(x + 2, y + 1, Theme.ghostEye)
            } else if mood == .sad {
                fill(x, y + 1, Theme.ghostEye, width: 2, height: 2)
                fill(eye == GhostArt.leftEye ? x + 1 : x, y, Theme.ghostEye)
            } else if tick % 17 == 0 {
                fill(x, y + 1, Theme.ghostEye, width: 2)
            } else {
                fill(x, y, Theme.ghostEye, width: 2, height: 3)
                fill(x + (look.x < 0 ? 0 : 1), y, Theme.ghost)
            }
        }
    }

    private static func mouth(_ mood: Ghost.Mood, tick: Int) -> (width: Int, height: Int)? {
        switch mood {
        case .speaking: [(2, 1), (2, 2), (4, 2), (2, 2), (4, 1)][tick % 5]
        default: nil
        }
    }

    private static func direction(_ mood: Ghost.Mood, gaze: CGSize, tick: Int) -> (x: Int, y: Int) {
        switch mood {
        case .idle: (Int(gaze.width), Int(gaze.height))
        case .typing: (-1, 1)
        case .working: ([-1, 0, 1, 0][tick / 3 % 4], 0)
        case .waiting: (0, tick / 6 % 2 == 0 ? -1 : 0)
        case .happy, .asleep, .speaking: (0, 0)
        case .sad: (0, 1)
        case .listening: ([0, 1][tick / 9 % 2], -1)
        }
    }
}

struct GhostPerch: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var happy = false
    @State private var typing = false
    @State private var hop = false
    var pixel: CGFloat = 2.5
    let pointer: CGPoint?
    let draft: String

    @State private var center = CGPoint.zero

    var body: some View {
        Button(action: greet) {
            Ghost(pixel: pixel, mood: happy ? .happy : typing ? .typing : .idle, gaze: gaze)
                .offset(y: hop ? -pixel * 6 : 0)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .focusable(false)
        .accessibilityHidden(true)
        .onGeometryChange(for: CGPoint.self) { proxy in
            let box = proxy.frame(in: .global)
            return CGPoint(x: box.midX, y: box.midY)
        } action: { center = $0 }
        .task(id: draft) {
            typing = !draft.isEmpty
            try? await Task.sleep(for: .seconds(1.6))
            if !Task.isCancelled { typing = false }
        }
    }

    private var gaze: CGSize {
        guard let pointer else { return .zero }
        func step(_ distance: CGFloat) -> CGFloat { distance < -45 ? -1 : distance > 45 ? 1 : 0 }
        return CGSize(width: step(pointer.x - center.x), height: step(pointer.y - center.y))
    }

    private func greet() {
        guard !happy else { return }
        happy = true
        Task {
            if !still {
                withAnimation(.easeOut(duration: 0.16)) { hop = true }
                try? await Task.sleep(for: .milliseconds(160))
                withAnimation(.bouncy(duration: 0.4, extraBounce: 0.2)) { hop = false }
            }
            try? await Task.sleep(for: .seconds(1))
            happy = false
        }
    }
}
