import AppKit
import SwiftUI

extension Color {
    init(light: UInt32, dark: UInt32) {
        self.init(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            return NSColor(hex: isDark ? dark : light)
        })
    }
}

extension NSColor {
    nonisolated convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat(hex >> 16 & 0xff) / 255,
            green: CGFloat(hex >> 8 & 0xff) / 255,
            blue: CGFloat(hex & 0xff) / 255,
            alpha: 1
        )
    }
}

enum Theme {
    static let main = Color(light: 0xFFFFFF, dark: 0x161B33)
    static let sidebar = Color(light: 0xE4E8F6, dark: 0x0D1124)
    static let raised = Color(light: 0xF1F3FB, dark: 0x222949)
    static let menu = Color(light: 0xFFFFFF, dark: 0x222949)
    static let selected = Color(light: 0xCED5EF, dark: 0x2F3862)
    static let hover = Color(light: 0xD9DFF3, dark: 0x232B4E)
    static let highlight = Color(light: 0xE3E7F7, dark: 0x3A4472)
    static let track = Color(light: 0xDDE2F4, dark: 0x262E52)
    static let segment = Color(light: 0xFFFFFF, dark: 0x3F4A7C)
    static let button = Color(light: 0xE4E8F7, dark: 0x2C355B)
    static let code = Color(light: 0xF0F2FA, dark: 0x1D2342)
    static let card = Color(light: 0xF7F8FE, dark: 0x1C2240)
    static let border = Color(light: 0xD6DBEF, dark: 0x2F385F)
    static let divider = Color(light: 0xE5E8F5, dark: 0x242B4C)
    static let text = Color(light: 0x141933, dark: 0xF2F3FA)
    static let muted = Color(light: 0x596185, dark: 0xA0A8C9)
    static let faint = Color(light: 0x8A91B1, dark: 0x707AA3)
    static let accent = Color(light: 0x3B4CCA, dark: 0xFFCB4D)
    static let onAccent = Color(light: 0xFFFFFF, dark: 0x141933)
    static let mine = Color(light: 0xDDE3FF, dark: 0x34407A)
    static let avatar = Color(light: 0x3B4CCA, dark: 0x5B6BE8)
    static let added = Color(light: 0x1A7F37, dark: 0x4CC26B)
    static let removed = Color(light: 0xC0353A, dark: 0xE98B8E)
    static let addedFill = Color(light: 0xDFF5E5, dark: 0x1D3626)
    static let removedFill = Color(light: 0xFBE5E6, dark: 0x43262A)
    static let ghost = Color(light: 0xFFFFFF, dark: 0xF4F4F6)
    static let ghostShade = Color(light: 0xD5D7E2, dark: 0xBFC2D2)
    static let ghostLine = Color(light: 0x2A2A30, dark: 0x0E0E10)
    static let ghostEye = Color(light: 0x1C1C22, dark: 0x1C1C22)
    static let scarf = Color(light: 0xFFC53D, dark: 0xFFC53D)
    static let scarfShade = Color(light: 0xD9961A, dark: 0xD9961A)
    static let scarves = [0x2F7FD6, 0x2A9D7C, 0x7A5BD0, 0xC94F86, 0xE0703A, 0x6B8E3A].map { Color(light: $0, dark: $0) }
    static let blush = Color(light: 0xF6C1AE, dark: 0xF2BBA8)
    static let found = Color(light: 0xFFE28C, dark: 0x6A5520)
    static let waiting = Color(light: 0xB26A00, dark: 0xD9A23B)

    private static let palette = [
        Color(light: 0x257DE0, dark: 0x338CED),
        Color(light: 0xF47230, dark: 0xE76624),
        Color(light: 0x00B894, dark: 0x00A888),
        Color(light: 0xF2A600, dark: 0xD28E05),
        Color(light: 0xEE7FAC, dark: 0xE24D8B),
        Color(light: 0x008A17, dark: 0x0AAC23),
        Color(light: 0x6A4CE2, dark: 0x9887EF),
        Color(light: 0xEC4647, dark: 0xEB6263),
    ]

    static func series(_ slot: Int) -> Color { slot < palette.count ? palette[slot] : faint }

    static let body = Font.system(size: 14)
    static let small = Font.system(size: 12.5)
    static let mono = Font.system(size: 12.5, design: .monospaced)
    static let column: CGFloat = 712
    static let header: CGFloat = 38
}

struct RowButton: ButtonStyle {
    var selected = false
    var radius: CGFloat = 8
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(.rect)
            .background(fill(configuration.isPressed), in: .rect(cornerRadius: radius))
            .onHover { hovering = $0 }
    }

    private func fill(_ pressed: Bool) -> Color {
        if selected || pressed { return Theme.selected }
        return hovering ? Theme.hover : .clear
    }
}

struct PillTabs<Item: Identifiable & Hashable>: View {
    let items: [Item]
    let chosen: Item
    let title: (Item) -> String
    let choose: (Item) -> Void
    @Namespace private var space
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items) { item in
                Button {
                    withAnimation(still ? nil : .snappy(duration: 0.22)) { choose(item) }
                } label: {
                    Text(title(item))
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(chosen == item ? Theme.text : Theme.muted)
                        .padding(.horizontal, 14)
                        .frame(height: 28)
                        .background {
                            if chosen == item {
                                Capsule().fill(Theme.segment).matchedGeometryEffect(id: "tab", in: space)
                            }
                        }
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(chosen == item ? .isSelected : [])
            }
        }
        .padding(3)
        .background(Theme.track, in: .capsule)
    }
}

struct PillButton: ButtonStyle {
    var prominent = false
    var large = false
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(large ? .system(size: 14, weight: .medium) : Theme.small.weight(.medium))
            .padding(.horizontal, large ? 20 : 12)
            .frame(height: large ? 38 : 28)
            .foregroundStyle(prominent ? Theme.main : Theme.text)
            .background(prominent ? Theme.text : Theme.button, in: .capsule)
            .opacity(configuration.isPressed ? 0.7 : enabled ? 1 : 0.4)
            .contentShape(.capsule)
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    var size: CGFloat = 14
    var active = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size))
                .frame(width: 28, height: 26)
        }
        .buttonStyle(RowButton(selected: active, radius: 7))
        .foregroundStyle(Theme.text)
        .help(help)
        .accessibilityLabel(help)
    }
}

struct Spinner: View {
    @State private var turning = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        Circle()
            .trim(from: 0.1, to: 0.75)
            .stroke(Theme.muted, style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
            .frame(width: 11, height: 11)
            .rotationEffect(.degrees(turning ? 360 : 0))
            .animation(still ? nil : .linear(duration: 0.9).repeatForever(autoreverses: false), value: turning)
            .onAppear { turning = true }
            .accessibilityLabel("Working")
    }
}
