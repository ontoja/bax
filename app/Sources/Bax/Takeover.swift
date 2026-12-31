import AppKit
import ApplicationServices
import SwiftUI

final class GlowView: NSView {
    private let ring = CALayer()
    private let edge = CAShapeLayer()
    private let pointer = CALayer()
    private let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    private(set) var spot: CGPoint?

    static let tip = CGPoint(x: 4, y: 4)

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.masksToBounds = true
        ring.shadowOpacity = 1
        ring.shadowRadius = 26
        ring.shadowOffset = .zero
        edge.fillColor = nil
        edge.lineWidth = 5
        pointer.anchorPoint = .zero
        pointer.opacity = 0
        [ring, edge, pointer].forEach { layer?.addSublayer($0) }
        paint()
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let path = CGMutablePath()
        path.addRect(bounds.insetBy(dx: -60, dy: -60))
        let inner = CGMutablePath()
        inner.addRoundedRect(in: bounds.insetBy(dx: 1, dy: 1), cornerWidth: 12, cornerHeight: 12)
        ring.frame = bounds
        ring.shadowPath = path.subtracting(inner)
        edge.frame = bounds
        edge.path = CGPath(roundedRect: bounds, cornerWidth: 12, cornerHeight: 12, transform: nil)
        CATransaction.commit()
        breathe()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        breathe()
    }

    private func paint() {
        let accent = NSColor(Theme.accent).cgColor
        ring.shadowColor = accent
        edge.strokeColor = accent
        let renderer = ImageRenderer(content: PointerArt())
        renderer.scale = 2
        pointer.contents = renderer.cgImage
        pointer.contentsScale = 2
        pointer.bounds = CGRect(origin: .zero, size: PointerArt.size)
        pointer.contentsGravity = .resizeAspect
    }

    private func breathe() {
        guard window != nil, !still, ring.animation(forKey: "breathe") == nil else { return }
        let change = CABasicAnimation(keyPath: "opacity")
        change.fromValue = 1
        change.toValue = 0.45
        change.duration = 1.7
        change.autoreverses = true
        change.repeatCount = .infinity
        change.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        ring.add(change, forKey: "breathe")
    }

    func put(_ point: CGPoint) {
        spot = point
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pointer.position = CGPoint(x: point.x - Self.tip.x, y: point.y - Self.tip.y)
        pointer.opacity = 1
        CATransaction.commit()
    }

    func move(to point: CGPoint) async {
        let from = spot ?? CGPoint(x: bounds.midX, y: bounds.maxY - 90)
        let far = hypot(point.x - from.x, point.y - from.y)
        put(point)
        guard !still, far > 2 else { return }
        let time = min(0.22 + far / 1900, 0.75)
        let start = CGPoint(x: from.x - Self.tip.x, y: from.y - Self.tip.y)
        let end = pointer.position
        let bend = min(far * 0.12, 60)
        let side = CGPoint(x: -(end.y - start.y) / far * bend, y: (end.x - start.x) / far * bend)
        let path = CGMutablePath()
        path.move(to: start)
        path.addQuadCurve(to: end, control: CGPoint(x: (start.x + end.x) / 2 + side.x, y: (start.y + end.y) / 2 + side.y))
        let glide = CAKeyframeAnimation(keyPath: "position")
        glide.path = path
        glide.duration = time
        glide.timingFunction = CAMediaTimingFunction(controlPoints: 0.4, 0, 0.15, 1)
        pointer.add(glide, forKey: "glide")
        try? await Task.sleep(for: .seconds(time))
    }

    func ripple() {
        guard let spot, !still else { return }
        for (at, size) in [22.0, 40.0].enumerated() {
            let ring = CAShapeLayer()
            ring.frame = CGRect(x: spot.x - size, y: spot.y - size, width: size * 2, height: size * 2)
            ring.path = CGPath(ellipseIn: CGRect(x: 2, y: 2, width: size * 2 - 4, height: size * 2 - 4), transform: nil)
            ring.fillColor = at == 0 ? NSColor(Theme.accent).withAlphaComponent(0.3).cgColor : nil
            ring.strokeColor = NSColor(Theme.accent).cgColor
            ring.lineWidth = 2
            ring.opacity = 0
            layer?.insertSublayer(ring, below: pointer)
            let grow = CABasicAnimation(keyPath: "transform.scale")
            grow.fromValue = 0.2
            grow.toValue = 1
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = 1
            fade.toValue = 0
            let both = CAAnimationGroup()
            both.animations = [grow, fade]
            both.duration = 0.45 + Double(at) * 0.1
            both.timingFunction = CAMediaTimingFunction(name: .easeOut)
            CATransaction.begin()
            CATransaction.setCompletionBlock { ring.removeFromSuperlayer() }
            ring.add(both, forKey: "ripple")
            CATransaction.commit()
        }
    }
}

struct PointerArt: View {
    static let size = CGSize(width: 50, height: 52)

    private static let rows = [
        "ww..........",
        "waw.........",
        "waaw........",
        "waaaw.......",
        "waaaaw......",
        "waaaaaw.....",
        "waaaaaaw....",
        "waaaaaaaw...",
        "waaaaaaaaw..",
        "waaaaawwwww.",
        "waawaaw.....",
        "waw.waaw....",
        "ww..waaw....",
        ".....ww.....",
    ]

    var body: some View {
        ZStack(alignment: .topLeading) {
            SwiftUI.Canvas { context, _ in
                for (y, row) in Self.rows.enumerated() {
                    for (x, cell) in row.enumerated() where cell != "." {
                        let box = CGRect(x: 4 + CGFloat(x) * 2, y: 4 + CGFloat(y) * 2, width: 2, height: 2)
                        context.fill(Path(box), with: .color(cell == "w" ? .white : Theme.accent), style: FillStyle(antialiased: false))
                    }
                }
            }
            .shadow(color: .black.opacity(0.35), radius: 2, y: 1)
            GhostFrame(pixel: 1, mood: .working, gaze: .zero, tick: 1, outfit: Outfit.none)
                .frame(width: 16, height: 19)
                .offset(x: 27, y: 27)
        }
        .frame(width: Self.size.width, height: Self.size.height, alignment: .topLeading)
    }
}

final class TakeoverPanel: NSPanel {
    init(_ frame: NSRect, above: Int) {
        super.init(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(rawValue: NSWindow.Level.screenSaver.rawValue + above)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        animationBehavior = .none
    }

    override var canBecomeKey: Bool { false }
}

final class TakeoverOverlay {
    private let glow: TakeoverPanel
    private let bar: TakeoverPanel
    private let view: GlowView
    private var screen: NSScreen

    init(_ computer: Computer) {
        screen = NSScreen.main ?? NSScreen.screens[0]
        glow = TakeoverPanel(screen.frame, above: 0)
        glow.ignoresMouseEvents = true
        view = GlowView(frame: CGRect(origin: .zero, size: screen.frame.size))
        glow.contentView = view
        bar = TakeoverPanel(.zero, above: 1)
        let host = NSHostingController(rootView: TakeoverBar(computer: computer))
        host.sizingOptions = []
        bar.contentViewController = host
        arrange()
        for panel in [glow, bar] {
            panel.alphaValue = 0
            panel.orderFrontRegardless()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.3
            glow.animator().alphaValue = 1
            bar.animator().alphaValue = 1
        }
    }

    private func arrange() {
        glow.setFrame(screen.frame, display: true)
        let size = TakeoverBar.room
        bar.setFrame(NSRect(x: screen.frame.midX - size.width / 2, y: screen.visibleFrame.minY + 4, width: size.width, height: size.height), display: true)
    }

    private static var top: CGFloat { NSScreen.screens.first?.frame.maxY ?? 0 }

    private static func screen(at point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(CGPoint(x: point.x, y: top - point.y)) }
    }

    func place(near frame: CGRect) {
        guard !frame.isEmpty, let found = Self.screen(at: CGPoint(x: frame.midX, y: frame.midY)), found != screen else { return }
        screen = found
        arrange()
    }

    private func inside(_ point: CGPoint) -> CGPoint {
        CGPoint(x: point.x - screen.frame.minX, y: point.y - (Self.top - screen.frame.maxY))
    }

    func move(to point: CGPoint) async {
        if let found = Self.screen(at: point), found != screen {
            screen = found
            arrange()
        }
        await view.move(to: inside(point))
    }

    func ripple() { view.ripple() }

    func close() {
        let panels = [glow, bar]
        bar.ignoresMouseEvents = true
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.25
            panels.forEach { $0.animator().alphaValue = 0 }
        } completionHandler: {
            MainActor.assumeIsolated { panels.forEach { $0.close() } }
        }
    }
}

struct TakeoverBar: View {
    static let room = CGSize(width: 640, height: 260)
    let computer: Computer

    var body: some View {
        VStack {
            Spacer(minLength: 0)
            if let talk = computer.talk {
                card(talk)
                    .padding(12)
                    .background { RoundedRectangle(cornerRadius: 22).fill(Theme.main).shadow(color: .black.opacity(0.28), radius: 18, y: 6) }
                    .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.accent.opacity(0.7), lineWidth: 1.5) }
                    .frame(maxWidth: 560)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.bottom, 26)
        .frame(width: Self.room.width, height: Self.room.height)
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
    }

    @ViewBuilder private func card(_ talk: Conversation) -> some View {
        let question = talk.questions.first
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 14) {
                Ghost(pixel: 2, mood: question != nil ? .waiting : .working)
                    .padding(.top, 12)
                VStack(alignment: .leading, spacing: 2) {
                    Text(question?.title ?? "bax is using \(computer.app)").fontWeight(.medium).lineLimit(1)
                    Text(question != nil ? "Needs your OK" : computer.stopping ? "Stopping…" : computer.step)
                        .font(Theme.small)
                        .foregroundStyle(question != nil ? Theme.waiting : Theme.muted)
                        .lineLimit(1)
                        .contentTransition(.opacity)
                        .animation(.easeOut(duration: 0.15), value: computer.step)
                }
                Spacer(minLength: 16)
                if question == nil {
                    Text("Esc").font(Theme.small).foregroundStyle(Theme.muted)
                        .padding(.horizontal, 7)
                        .frame(height: 22)
                        .overlay { RoundedRectangle(cornerRadius: 6).strokeBorder(Theme.border) }
                }
                Button { computer.stop() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "stop.fill").font(.system(size: 9))
                        Text("Stop")
                    }
                }
                .buttonStyle(PillButton(prominent: question == nil))
                .disabled(computer.stopping)
            }
            if let question {
                if !question.lines.isEmpty {
                    Text(question.lines.prefix(5).map(\.t).joined(separator: "\n"))
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if question.form != nil {
                    HStack(spacing: 8) {
                        Spacer()
                        Button("Skip") { computer.store?.answer(question, in: talk, "deny") }.buttonStyle(PillButton())
                        Button("Open Bax") { computer.store?.show(talk) }.buttonStyle(PillButton(prominent: true))
                    }
                } else {
                    HStack(spacing: 8) {
                        Spacer()
                        Button("Deny") { computer.store?.answer(question, in: talk, "deny") }.buttonStyle(PillButton())
                        if question.always != nil {
                            Button("Always allow") { computer.store?.answer(question, in: talk, "always") }.buttonStyle(PillButton())
                        }
                        Button("Allow once") { computer.store?.answer(question, in: talk, "once") }.buttonStyle(PillButton(prominent: true))
                    }
                }
            }
        }
        .padding(.horizontal, 6)
    }
}

struct ComputerSettings: View {
    enum Asks: String, CaseIterable, Identifiable {
        case chat, app, always, never
        var id: String { rawValue }

        var title: String {
            switch self {
            case .chat: "Ask once per conversation"
            case .app: "Ask once per app"
            case .always: "Don’t ask"
            case .never: "Never use my computer"
            }
        }

        var detail: String {
            switch self {
            case .chat: "One OK covers every app until the conversation ends"
            case .app: "Always allow remembers an app for good"
            case .always: "bax opens and uses apps on its own"
            case .never: "bax does not get these tools at all"
            }
        }
    }

    @Environment(Store.self) private var store
    @State private var hands = AXIsProcessTrusted()
    @State private var eyes = CGPreflightScreenCaptureAccess()

    var body: some View {
        SettingsGroup(
            title: "When bax wants to use an app",
            note: "While bax works, the screen glows and a bar shows each step. Esc or Stop ends it. Terminal and System Settings ask every time, and password apps stay closed to bax."
        ) {
            ForEach(Asks.allCases) { ask in
                let on = store.hello?.computer == ask.rawValue
                Button { store.configure(["computer": ask.rawValue]) } label: {
                    SettingsRow(title: ask.title, detail: ask.detail) {
                        Image(systemName: on ? "checkmark.circle.fill" : "circle")
                            .font(.system(size: 17))
                            .foregroundStyle(on ? Theme.accent : Theme.faint)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        if store.hello?.computer != Asks.never.rawValue {
            SettingsGroup(title: "macOS permissions", note: hands && eyes ? nil : "If Bax is already on the list in System Settings, turn it off and on again.") {
                SettingsRow(title: "Accessibility", detail: "To click, type and read what is in a window") {
                    allowed(hands) {
                        AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
                        openPane("Privacy_Accessibility")
                    }
                }
                SettingsRow(title: "Screen Recording", detail: "To see the app it uses. Other apps are never in the picture") {
                    allowed(eyes) {
                        CGRequestScreenCaptureAccess()
                        openPane("Privacy_ScreenCapture")
                    }
                }
            }
            if let apps = store.hello?.computerApps, !apps.isEmpty {
                SettingsGroup(title: "Apps bax may use without asking") {
                    ForEach(apps) { app in
                        SettingsRow(title: app.name.isEmpty ? app.id : app.name) {
                            Button("Remove") { store.configure(["computer_forget": app.id]) }.buttonStyle(PillButton())
                        }
                    }
                }
            }
        }
        Color.clear.frame(height: 0)
            .padding(.top, -30)
            .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                hands = AXIsProcessTrusted()
                eyes = CGPreflightScreenCaptureAccess()
            }
    }

    @ViewBuilder private func allowed(_ on: Bool, _ ask: @escaping () -> Void) -> some View {
        if on {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold))
                Text("Allowed")
            }
            .foregroundStyle(Theme.added)
        } else {
            Button("Allow…", action: ask).buttonStyle(PillButton(prominent: true))
        }
    }

    private func openPane(_ name: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(name)") { NSWorkspace.shared.open(url) }
    }
}
