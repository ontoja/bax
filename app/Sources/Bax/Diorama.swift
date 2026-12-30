import SwiftUI

struct Beat {
    let date: Date
    let time: Double
    let still: Bool

    func since(_ moment: Date) -> Double { still ? 1000 : date.timeIntervalSince(moment) }
}

struct Diorama<Wake: Equatable, Scene: View, Front: View>: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date.now
    @State private var busy = true
    let height: CGFloat
    var length = 2.6
    var lively = false
    let wake: Wake
    @ViewBuilder let scene: (Beat) -> Scene
    @ViewBuilder let front: Front

    var body: some View {
        ZStack(alignment: .topLeading) {
            TimelineView(.animation(minimumInterval: busy ? 1.0 / 60 : lively ? 1.0 / 12 : 0.56, paused: still)) { context in
                scene(Beat(date: context.date, time: still ? 1000 : context.date.timeIntervalSince(start), still: still))
            }
            front
        }
        .frame(height: height)
        .background(Theme.card, in: .rect(cornerRadius: 22))
        .clipShape(.rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.border).allowsHitTesting(false) }
        .task(id: wake) {
            busy = true
            try? await Task.sleep(for: .seconds(length))
            if !Task.isCancelled { busy = false }
        }
    }
}

struct PageTitle: View {
    let title: String
    let about: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 32, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
            Text(about).font(.system(size: 15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
        }
    }
}

enum Tint {
    private static let hues: [UInt32] = [0xC8553D, 0x3F7DE0, 0x2C9A69, 0x7D5BD0, 0xC08309, 0x188F8F, 0xC94F7C, 0x5B8F27]

    static func number(_ text: String) -> Int {
        Int(text.utf8.reduce(UInt32(2_166_136_261)) { ($0 ^ UInt32($1)) &* 16_777_619 } >> 4)
    }

    static func of(_ text: String) -> Color {
        let hue = hues[number(text) % hues.count]
        return Color(light: hue, dark: hue)
    }

    static let lamp = Color(light: 0xFFC94D, dark: 0xFFD25E)
    static let pole = Color(light: 0x5A5A63, dark: 0x8A8A93)
}

extension GraphicsContext {
    func sprite(_ rows: [String], at origin: CGPoint, pixel: CGFloat, colors: [Character: Color]) {
        var shapes: [Character: Path] = [:]
        PriceArt.add(rows, to: &shapes, at: origin, pixel: pixel)
        for (cell, path) in shapes { fill(path, with: .color(colors[cell] ?? Theme.ghostLine), style: FillStyle(antialiased: false)) }
    }

    func dashed(_ rect: CGRect, near: Bool) {
        let color = near ? Theme.muted : Theme.faint
        stroke(Path(rect), with: .color(color), style: StrokeStyle(lineWidth: 2, dash: [7, 6]))
        fill(Path(CGRect(x: rect.midX - 9, y: rect.midY - 1.5, width: 18, height: 3)), with: .color(color))
        fill(Path(CGRect(x: rect.midX - 1.5, y: rect.midY - 9, width: 3, height: 18)), with: .color(color))
    }
}
