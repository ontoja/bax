import AppKit
import SwiftUI

nonisolated struct KeyWish: Decodable, Equatable, Identifiable, Sendable {
    let name: String
    let about: String
    let link: String?
    let exists: Bool
    var id: String { name }
}

struct KeyForm: Equatable {
    enum Git: String { case none, ignored, open, tracked }

    let file: String
    let git: Git
    let keys: [KeyWish]

    var title: String {
        keys.count == 1 ? "Paste \(keys[0].name)" : "Paste \(keys.count) keys"
    }
}

struct KeyAsk: Identifiable {
    let question: Question
    let form: KeyForm
    let talk: Conversation
    var id: Int { question.id }
}

struct KeySheet: ViewModifier {
    @Environment(Store.self) private var store

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { store.keyAsk }, set: { _ in })) { ask in
            KeyWindow(ask: ask)
                .id(ask.id)
                .interactiveDismissDisabled()
        }
    }
}

struct KeyWindow: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var values: [String: String] = [:]
    @State private var ignore = true
    @State private var saving = false
    @State private var problem: String?
    @FocusState private var typing: String?
    let ask: KeyAsk

    var body: some View {
        VStack(spacing: 0) {
            BlindGhost(covered: filled)
                .frame(height: 164)
                .frame(maxWidth: .infinity)
                .background(Theme.card)
            VStack(alignment: .leading, spacing: 20) {
                SheetTitle(title: title, detail: detail)
                fields
                place
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
            if let problem {
                Text(problem)
                    .font(Theme.small)
                    .foregroundStyle(Theme.removed)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 4)
            }
            HStack(spacing: 8) {
                Button("Skip") { store.answer(ask.question, in: ask.talk, "deny") }
                    .buttonStyle(PillButton())
                    .help("bax goes on without \(one ? "this key" : "these keys")")
                Spacer()
                Button("Later") { store.postpone(ask) }
                    .buttonStyle(PillButton())
                    .keyboardShortcut(.cancelAction)
                    .help("Hides this window. bax keeps waiting in the conversation")
                Button(one ? "Save key" : "Save keys", action: save)
                    .buttonStyle(PillButton(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(!filled || saving)
            }
            .padding(16)
        }
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .frame(width: 460)
        .background(Theme.main)
        .onAppear { typing = ask.form.keys.first?.name }
    }

    @ViewBuilder private var fields: some View {
        let list = VStack(alignment: .leading, spacing: 18) {
            ForEach(ask.form.keys) { key in
                KeyField(key: key, value: value(of: key.name), typing: $typing)
            }
        }
        if ask.form.keys.count > 3 {
            ScrollView { list }.frame(height: 300)
        } else {
            list
        }
    }

    private var place: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "doc.text").frame(width: 16).accessibilityHidden(true)
                Text("Goes to \(Text(file).foregroundStyle(Theme.text))\(outside ? "" : " in \(folder)")")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            switch ask.form.git {
            case .open:
                HStack(spacing: 8) {
                    Image(systemName: "eye.slash").frame(width: 16).accessibilityHidden(true)
                    Text("Keep this file out of git")
                    Spacer(minLength: 8)
                    Toggle("Keep this file out of git", isOn: $ignore).labelsHidden().toggleStyle(.switch).controlSize(.small)
                }
                .help("Adds the file to .gitignore")
            case .tracked:
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.triangle").frame(width: 16).accessibilityHidden(true)
                    Text("Git already tracks this file, so your next commit would contain the key.")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .foregroundStyle(Theme.waiting)
            case .none, .ignored:
                EmptyView()
            }
        }
        .font(Theme.small)
        .foregroundStyle(Theme.muted)
    }

    private var one: Bool { ask.form.keys.count == 1 }
    private var filled: Bool { values.values.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }
    private var outside: Bool { ask.form.file.hasPrefix("/") }
    private var file: String { outside ? (ask.form.file as NSString).abbreviatingWithTildeInPath : ask.form.file }
    private var folder: String { (ask.talk.cwd as NSString).abbreviatingWithTildeInPath }
    private var title: String { one ? "bax needs a key" : "bax needs \(ask.form.keys.count) keys" }

    private var detail: String {
        "Paste \(one ? "it" : "them") here, not in the conversation. bax writes \(one ? "it" : "them") to the file, and the model only hears that \(one ? "it is" : "they are") there."
    }

    private func value(of name: String) -> Binding<String> {
        Binding { values[name] ?? "" } set: { next in
            withAnimation(still ? nil : .snappy(duration: 0.38)) { values[name] = next }
        }
    }

    private func save() {
        saving = true
        problem = nil
        Task {
            do {
                try await store.give(values, ignore: ignore, to: ask)
            } catch {
                problem = error.localizedDescription
            }
            saving = false
        }
    }
}

struct KeyField: View {
    static var board = NSPasteboard.general
    let key: KeyWish
    @Binding var value: String
    var typing: FocusState<String?>.Binding

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(key.name).font(.system(size: 13, weight: .medium, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            if !key.about.isEmpty {
                Text(key.about).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                SecureField(key.name, text: $value, prompt: Text(key.exists ? "Already set. Leave empty to keep it" : "Paste it here"))
                    .textFieldStyle(.plain)
                    .labelsHidden()
                    .focused(typing, equals: key.name)
                if value.isEmpty {
                    Button("Paste") {
                        value = Self.board.string(forType: .string) ?? ""
                        typing.wrappedValue = key.name
                    }
                    .buttonStyle(PillButton())
                    .accessibilityLabel("Paste \(key.name)")
                } else {
                    IconButton(symbol: "xmark.circle.fill", help: "Clear", size: 13) {
                        value = ""
                        typing.wrappedValue = key.name
                    }
                    .foregroundStyle(Theme.muted)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .frame(height: 40)
            .background(Theme.code, in: .rect(cornerRadius: 13))
            .overlay { RoundedRectangle(cornerRadius: 13).strokeBorder(Theme.border) }
            if let link = key.link, let url = URL(string: link), let host = url.host() {
                Link(destination: url) {
                    HStack(spacing: 5) {
                        Text("Get it at \(host)")
                        Image(systemName: "arrow.up.right").font(.system(size: 9.5, weight: .semibold))
                    }
                    .font(Theme.small)
                    .foregroundStyle(Theme.accent)
                }
                .help(link)
            }
        }
    }
}

struct BlindGhost: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let covered: Bool

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.28, paused: still)) { context in
            let tick = still ? 1 : Int(context.date.timeIntervalSinceReferenceDate / 0.28)
            BlindScene(cover: covered ? 1 : 0, tick: tick)
                .animation(still ? nil : .snappy(duration: 0.38, extraBounce: 0.12), value: covered)
        }
        .accessibilityHidden(true)
    }
}

struct BlindScene: View, Animatable {
    var cover: Double
    let tick: Int

    var animatableData: Double {
        get { cover }
        set { cover = newValue }
    }

    var body: some View {
        SwiftUI.Canvas { context, size in
            let pixel: CGFloat = 5
            let origin = CGPoint(x: (size.width - CGFloat(GhostArt.width) * pixel) / 2, y: size.height - CGFloat(GhostArt.height) * pixel - 10)
            GhostFrame.paint(context, at: origin, pixel: pixel, mood: .idle, gaze: CGSize(width: 0, height: 1), tick: tick, scarf: .home)
            GhostFrame.dress(context, at: origin, pixel: pixel, Wardrobe.shared.worn)
            guard cover > 0.01 else { return }
            let top = CGFloat(GhostArt.eyeTop) - 1 + (1 - cover) * 6
            func fill(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color) {
                let box = CGRect(x: origin.x + x * pixel, y: origin.y + (top + y) * pixel, width: width * pixel, height: height * pixel)
                context.fill(Path(box), with: .color(color), style: FillStyle(antialiased: false))
            }
            fill(1, 0, 13, 4, Theme.scarf)
            fill(1, 4, 13, 1, Theme.scarfShade)
            fill(12, 0, 2, 5, Theme.scarfShade)
            fill(14, 1, 2, 2, Theme.scarf)
            fill(16, 0, 1, 2, Theme.scarfShade)
            fill(15, 3, 2, 2, Theme.scarfShade)
        }
    }
}

struct KeyWaits: View {
    @Environment(Store.self) private var store
    let question: Question
    let form: KeyForm
    let talk: Conversation
    var place: String?

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "key").font(.system(size: 14)).foregroundStyle(Theme.waiting).frame(width: 20).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(form.title).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                Text(place.map { "In \($0)" } ?? "Goes straight to \(form.file). The model never sees it")
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Button("Skip") { store.answer(question, in: talk, "deny") }.buttonStyle(PillButton())
            Button("Paste") { store.resume(question) }.buttonStyle(PillButton(prominent: true))
        }
        .padding(14)
        .background(Theme.main, in: .rect(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(Theme.border))
    }
}
