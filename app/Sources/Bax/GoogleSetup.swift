import SwiftUI

struct GoogleSetup: View {
    @Environment(Store.self) private var store
    @State private var problem: String?
    @State private var choosing = false
    let connector: Connector
    let close: () -> Void

    private var step: String? { store.connecting[connector.id] }
    private var working: Bool { store.signingIn.contains(connector.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            GoogleStage(done: step == "sign_in")
            VStack(alignment: .leading, spacing: 8) {
                Text("Let bax into Google").font(.system(size: 28, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                Text("Google wants every app that reads mail to have its own pass. It makes one for you on a single page, for free. You do this once for Gmail, Calendar and Drive, and there is nothing to type.")
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 12) {
                line("Agree to the policy and press Continue", at: 0)
                line("Press Download JSON. bax finds the file by itself", at: 1)
                line("Sign in with the same Google account", at: 2)
            }
            Text(problem ?? "The pass goes to your keychain and the downloaded file to the Trash.")
                .font(Theme.small)
                .foregroundStyle(problem == nil ? Theme.muted : Theme.removed)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Choose file") { choosing = true }.buttonStyle(PillButton())
                Spacer()
                Button("Cancel") {
                    store.cancelConnect(connector.id)
                    close()
                }
                .buttonStyle(PillButton())
                .keyboardShortcut(.cancelAction)
                Button { run(["watch": true]) } label: {
                    HStack(spacing: 7) {
                        if working { Spinner() }
                        Text(working ? step == "sign_in" ? "Waiting for your sign-in" : "Waiting for the file" : "Open Google")
                    }
                }
                .buttonStyle(PillButton(prominent: !working))
                .keyboardShortcut(.defaultAction)
                .disabled(working)
            }
        }
        .padding(24)
        .font(Theme.body)
        .frame(width: 540)
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            if let url = try? result.get() { use(url) }
        }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first else { return false }
            use(url)
            return true
        }
    }

    private func line(_ text: String, at place: Int) -> some View {
        let now = step == "sign_in" ? 2 : 0
        let done = place < now
        return HStack(spacing: 11) {
            ZStack {
                Circle().fill(done ? Theme.added : Theme.code)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Theme.main)
                } else {
                    Text("\(place + 1)").font(.system(size: 12, weight: .semibold))
                }
            }
            .frame(width: 24, height: 24)
            .accessibilityLabel(done ? "Done" : "Step \(place + 1)")
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func use(_ url: URL) {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        guard let text = try? String(contentsOf: url, encoding: .utf8), text.count < 65536 else {
            problem = "bax cannot read that file"
            return
        }
        run(["client": text.trimmingCharacters(in: .whitespacesAndNewlines)])
    }

    private func run(_ answers: [String: Any]) {
        problem = nil
        Task {
            do {
                if try await store.connect(connector.id, answers) == nil { close() }
            } catch where error.localizedDescription.contains("cancelled") {
            } catch {
                problem = error.localizedDescription
            }
        }
    }
}

struct GoogleStage: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date.now
    let done: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: still || done)) { context in
            let time = context.date.timeIntervalSince(start)
            GoogleScene(time: still || done ? 5.6 : time.truncatingRemainder(dividingBy: GoogleScene.length))
        }
        .frame(height: 190)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
        .clipShape(.rect(cornerRadius: 18))
    }
}

struct GoogleScene: View {
    static let length = 6.6
    let time: Double

    var body: some View {
        SwiftUI.Canvas { context, size in
            let page = CGRect(x: 28, y: 24, width: size.width * 0.56, height: size.height - 48)
            let tick = CGPoint(x: page.minX + 25, y: page.minY + 76)
            let go = CGRect(x: page.minX + 18, y: page.maxY - 36, width: 84, height: 22)
            let save = CGRect(x: page.midX - 62, y: page.midY + 14, width: 124, height: 24)
            window(context, page)
            box(context, tick, checked: time > 1.1)
            button(context, go, "Continue", ready: time > 1.1, pressed: time > 2.0 && time < 2.2)
            if time > 2.4 { dialog(context, page, save) }
            let feet = CGPoint(x: size.width - 92, y: size.height - 26)
            let caught = time > 4.9
            Motion.ghost(
                context, feet: CGPoint(x: feet.x, y: feet.y - (caught ? Motion.bounce(time - 4.9, height: 18, beat: 0.34) : 0)), pixel: 4.5,
                mood: caught ? .happy : .idle, gaze: caught ? .zero : CGSize(width: -1, height: 0), time: time
            )
            if time > 3.9 { file(context, from: CGPoint(x: save.midX, y: save.midY), to: CGPoint(x: feet.x - 46, y: feet.y - 24)) }
            pointer(context, stops: [
                (0, CGPoint(x: page.maxX - 40, y: page.maxY - 14)), (0.9, tick), (1.3, tick), (1.9, CGPoint(x: go.midX, y: go.midY)),
                (2.8, CGPoint(x: go.midX, y: go.midY)), (3.6, CGPoint(x: save.midX + 20, y: save.midY + 3)),
            ])
        }
        .accessibilityHidden(true)
    }

    private func window(_ context: GraphicsContext, _ page: CGRect) {
        let shape = Path(roundedRect: page, cornerRadius: 12)
        context.fill(shape, with: .color(Theme.main))
        context.stroke(shape, with: .color(Theme.border), lineWidth: 1.5)
        for at in 0 ..< 3 {
            context.fill(Path(ellipseIn: CGRect(x: page.minX + 13 + CGFloat(at) * 12, y: page.minY + 11, width: 7, height: 7)), with: .color(Theme.track))
        }
        for (at, share) in [0.5, 0.78].enumerated() {
            let line = CGRect(x: page.minX + 18, y: page.minY + 34 + CGFloat(at) * 13, width: (page.width - 36) * share, height: 6)
            context.fill(Path(roundedRect: line, cornerRadius: 3), with: .color(Theme.track))
        }
    }

    private func box(_ context: GraphicsContext, _ middle: CGPoint, checked: Bool) {
        let rect = CGRect(x: middle.x - 7, y: middle.y - 7, width: 14, height: 14)
        let shape = Path(roundedRect: rect, cornerRadius: 3.5)
        if checked {
            context.fill(shape, with: .color(Theme.accent))
            var mark = Path()
            mark.move(to: CGPoint(x: rect.minX + 3.5, y: rect.midY))
            mark.addLine(to: CGPoint(x: rect.minX + 6.2, y: rect.maxY - 4))
            mark.addLine(to: CGPoint(x: rect.maxX - 3.2, y: rect.minY + 4))
            context.stroke(mark, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        } else {
            context.stroke(shape, with: .color(Theme.faint), lineWidth: 1.5)
        }
        context.draw(Text("I agree").font(.system(size: 12)).foregroundStyle(Theme.text), at: CGPoint(x: rect.maxX + 8, y: middle.y), anchor: .leading)
    }

    private func button(_ context: GraphicsContext, _ rect: CGRect, _ title: String, ready: Bool, pressed: Bool) {
        let rect = pressed ? rect.insetBy(dx: 2, dy: 1) : rect
        context.fill(Path(roundedRect: rect, cornerRadius: rect.height / 2), with: .color(ready ? Theme.text : Theme.button))
        let text = Text(title).font(.system(size: 11.5, weight: .medium)).foregroundStyle(ready ? Theme.main : Theme.faint)
        context.draw(text, at: CGPoint(x: rect.midX, y: rect.midY))
    }

    private func dialog(_ context: GraphicsContext, _ page: CGRect, _ save: CGRect) {
        let part = Motion.smooth((time - 2.4) / 0.25)
        var context = context
        context.opacity = part
        context.fill(Path(roundedRect: page, cornerRadius: 12), with: .color(Theme.text.opacity(0.16)))
        let card = CGRect(x: page.midX - 92, y: page.midY - 36 + 8 * (1 - part), width: 184, height: 86)
        context.fill(Path(roundedRect: card, cornerRadius: 12), with: .color(Theme.menu))
        context.stroke(Path(roundedRect: card, cornerRadius: 12), with: .color(Theme.border))
        context.draw(Text("Client created").font(.system(size: 12.5, weight: .semibold)).foregroundStyle(Theme.text), at: CGPoint(x: card.midX, y: card.minY + 22))
        button(context, save, "Download JSON", ready: true, pressed: time > 3.7 && time < 3.9)
    }

    private func file(_ context: GraphicsContext, from: CGPoint, to: CGPoint) {
        let part = Motion.smooth((time - 3.9) / 1)
        let middle = CGPoint(x: from.x + (to.x - from.x) * part, y: from.y + (to.y - from.y) * part - 46 * Motion.hop(part))
        let rect = CGRect(x: middle.x - 15, y: middle.y - 18, width: 30, height: 36)
        Weight(color: Theme.accent, label: "{ }", unit: 2, handle: 0, font: 12).draw(context, rect)
    }

    private func pointer(_ context: GraphicsContext, stops: [(Double, CGPoint)]) {
        var spot = stops[0].1
        for at in 1 ..< stops.count where time > stops[at - 1].0 {
            let (from, to) = (stops[at - 1], stops[at])
            let part = Motion.smooth((time - from.0) / (to.0 - from.0))
            spot = CGPoint(x: from.1.x + (to.1.x - from.1.x) * part, y: from.1.y + (to.1.y - from.1.y) * part)
        }
        var path = Path()
        for (at, point) in [(0.0, 0.0), (0.0, 15.0), (4.0, 11.6), (6.8, 17.4), (9.4, 16.2), (6.7, 10.6), (11.6, 10.4)].enumerated() {
            let place = CGPoint(x: spot.x + point.0, y: spot.y + point.1)
            if at == 0 { path.move(to: place) } else { path.addLine(to: place) }
        }
        path.closeSubpath()
        context.fill(path, with: .color(Theme.ghostLine))
        context.stroke(path, with: .color(.white), lineWidth: 1.2)
    }
}
