import SwiftUI

struct FreeAsk: Identifiable {
    let id = UUID()
    let provider: Provider
    let action: () -> Void

    static var known: Bool {
        get { UserDefaults.standard.bool(forKey: "freePrivacySeen") }
        set { UserDefaults.standard.set(newValue, forKey: "freePrivacySeen") }
    }

    static func needed(for provider: Provider) -> Bool {
        guard let free = provider.free else { return false }
        return free.group != .local && !known
    }
}

struct FreeNoticeSheet: ViewModifier {
    @Binding var ask: FreeAsk?
    @State private var agreed: FreeAsk?

    func body(content: Content) -> some View {
        content.sheet(item: $ask, onDismiss: finish) { item in
            FreeNotice(provider: item.provider) { ask = nil } agree: {
                FreeAsk.known = true
                agreed = item
                ask = nil
            }
        }
    }

    private func finish() {
        agreed?.action()
        agreed = nil
    }
}

struct FreeNotice: View {
    let provider: Provider
    let cancel: () -> Void
    let agree: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            LockShow()
                .frame(height: 132)
                .frame(maxWidth: .infinity)
                .background(Theme.card)
            VStack(alignment: .leading, spacing: 20) {
                SheetTitle(title: "Free models can read what you send", detail: about)
                VStack(alignment: .leading, spacing: 15) {
                    point("paperplane", "It leaves your Mac", "bax sends the conversation, the files it opens and the notes it finds in your brain.")
                    point("tray.full", "It may be kept", "Many free plans store messages and train their models on them. The provider’s own terms decide.")
                    point("key", "Keep secrets out", "No passwords, API keys, client data or code that has to stay private.")
                    point("laptopcomputer", "Need it private?", "Models under “On this Mac” answer without sending your messages to a provider.")
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 8) {
                Text("Shown only once").font(Theme.small).foregroundStyle(Theme.muted)
                Spacer()
                Button("Cancel", action: cancel).buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                Button("Got it, continue", action: agree).buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .frame(width: 460)
        .background(Theme.main)
    }

    private var about: String {
        let name = provider.free?.title ?? provider.about
        return switch provider.free?.group {
        case .open: "\(name) needs no account, but it still gets your messages and sees your internet address."
        case .small: "\(name) is a small gateway. It passes your messages on to other companies and can read all of them."
        default: "\(name) runs these models on its own servers, so it gets your messages."
        }
    }

    private func point(_ symbol: String, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: symbol)
                .font(.system(size: 15))
                .foregroundStyle(Theme.accent)
                .frame(width: 22, height: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.medium)
                Text(detail).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct LockShow: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date.now
    @State private var over = false

    var body: some View {
        TimelineView(.animation(minimumInterval: over ? 0.28 : 1.0 / 40, paused: still)) { context in
            LockScene(time: still ? LockScene.length : context.date.timeIntervalSince(start))
        }
        .task {
            try? await Task.sleep(for: .seconds(LockScene.length))
            over = true
        }
        .accessibilityHidden(true)
    }
}

struct LockScene: View {
    static let length = 2.6
    let time: Double

    var body: some View {
        SwiftUI.Canvas { context, size in
            let snap = 1.05
            let since = time - snap
            let shut = since >= 0
            let hop = since > 0.1 && since < 0.5 ? sin((since - 0.1) / 0.4 * .pi) * 14 : 0
            let ghost = CGPoint(x: size.width / 2 - 66, y: 46 - hop)
            let happy = shut && time < Self.length
            GhostFrame.paint(context, at: ghost, pixel: 3.5, mood: happy ? .happy : .idle, gaze: CGSize(width: 1, height: 0),
                             tick: Int(time / (happy ? 0.14 : 0.28)), scarf: .home)
            GhostFrame.dress(context, at: ghost, pixel: 3.5, Wardrobe.shared.worn)

            let cell: CGFloat = 5
            let fall = min(max((time - 0.8) / (snap - 0.8), 0), 1)
            let gap = 3 * cell * (1 - fall * fall)
            let squash = shut ? 1 + 0.16 * exp(-since * 6) * cos(since * 24) : 1
            var lock = context
            lock.translateBy(x: size.width / 2 + 38, y: 112)
            lock.scaleBy(x: 2 - squash, y: squash)
            let crisp = FillStyle(antialiased: false)
            var shapes: [Character: Path] = [:]
            PriceArt.add(PriceArt.shackle, to: &shapes, at: CGPoint(x: -4.5 * cell, y: -10 * cell - gap), pixel: cell)
            if let path = shapes["#"] { lock.fill(path, with: .color(Theme.faint), style: crisp) }
            lock.fill(Path(CGRect(x: -4.5 * cell, y: -6 * cell, width: 9 * cell, height: 6 * cell)), with: .color(Theme.scarfShade), style: crisp)
            shapes = [:]
            PriceArt.add(PriceArt.lock, to: &shapes, at: CGPoint(x: -4.5 * cell, y: -6 * cell), pixel: cell)
            if let path = shapes["#"] { lock.fill(path, with: .color(Theme.scarf), style: crisp) }
        }
    }
}
