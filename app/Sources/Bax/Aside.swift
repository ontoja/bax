import SwiftUI

@Observable
final class Aside {
    @Observable
    final class Turn: Identifiable {
        let id = UUID()
        let question: String
        var answer = ""
        var problem: String?

        init(_ question: String) { self.question = question }
    }

    let id = UUID().uuidString
    var turns: [Turn] = []
    var draft = ""
    var running = false
    var focus = 0
}

struct AsidePane: View {
    @Environment(Store.self) private var store
    @State private var position = ScrollPosition(edge: .bottom)
    let talk: Conversation
    @Bindable var aside: Aside

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if aside.turns.isEmpty {
                        Text("Ask anything about this conversation. bax sees it, but the question and the answer stay here and change nothing.")
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(aside.turns) { turn in AsideTurn(turn: turn, live: aside.running && turn.id == aside.turns.last?.id, talk: talk) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(16)
            }
            .overlay(alignment: .topTrailing) {
                if !aside.turns.isEmpty { Button("Clear") { store.clearAside(talk) }.buttonStyle(PillButton()).padding(10) }
            }
            .scrollPosition($position)
            .defaultScrollAnchor(.bottom, for: .sizeChanges)
            .onChange(of: aside.turns.count) { position.scrollTo(edge: .bottom) }
            HStack(alignment: .bottom, spacing: 8) {
                ComposerField(
                    text: $aside.draft, placeholder: "Ask on the side", focus: aside.focus, minHeight: 21,
                    onKey: key, onFiles: { $0 }, onPicture: { _ in }
                )
                .padding(.bottom, 4)
                SendButton(running: aside.running, empty: aside.draft.isEmpty) {
                    if aside.running { store.stopAside(talk) } else { store.ask(aside.draft, aside: talk) }
                }
            }
            .padding(.leading, 15)
            .padding([.trailing, .vertical], 8)
            .background(Theme.raised, in: .rect(cornerRadius: 17))
            .overlay(RoundedRectangle(cornerRadius: 17).stroke(Theme.border.opacity(0.8)))
            .padding(12)
        }
    }

    private func key(_ key: FieldKey) -> Bool {
        switch key {
        case .submit:
            if !aside.running { store.ask(aside.draft, aside: talk) }
            return true
        case .escape:
            if aside.running {
                store.stopAside(talk)
            } else {
                talk.side = nil
                store.focus += 1
            }
            return true
        default:
            return false
        }
    }
}

private struct AsideTurn: View {
    @Environment(Store.self) private var store
    let turn: Aside.Turn
    let live: Bool
    let talk: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(turn.question)
                .textSelection(.enabled)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(Theme.raised, in: .rect(cornerRadius: 14))
                .frame(maxWidth: .infinity, alignment: .trailing)
            if !turn.answer.isEmpty { MarkdownView(text: turn.answer) }
            if let problem = turn.problem {
                Text(problem).foregroundStyle(Theme.muted)
            } else if live, turn.answer.isEmpty {
                Spinner()
            }
            if !live, !turn.answer.isEmpty {
                Button("Add to the conversation") {
                    store.attach(Snippet(symbol: "bubble.left.and.bubble.right", title: "side chat", text: "Q: \(turn.question)\nA: \(turn.answer)"), to: talk)
                }
                .buttonStyle(PillButton())
                .help("Attach this answer to your next message")
            }
        }
    }
}

extension Store {
    func openAside(_ talk: Conversation) {
        let aside = talk.aside ?? Aside()
        talk.aside = aside
        talk.side = .aside
        aside.focus += 1
    }

    func toggleAside(_ talk: Conversation) {
        if talk.side == .aside { talk.side = nil } else { openAside(talk) }
    }

    func aside(_ id: String) -> Aside? {
        fresh.aside?.id == id ? fresh.aside : talks.values.first { $0.aside?.id == id }?.aside
    }

    func clearAside(_ talk: Conversation) {
        stopAside(talk)
        talk.aside = Aside()
        talk.aside?.focus += 1
    }

    func stopAside(_ talk: Conversation) {
        guard let aside = talk.aside, aside.running else { return }
        Task { try? await engine.run("aside_stop", ["id": aside.id]) }
    }

    func ask(_ text: String, aside talk: Conversation) {
        openAside(talk)
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let aside = talk.aside, !aside.running, !text.isEmpty else { return }
        guard let model = talk.model else { return tell("Connect a model first") }
        aside.draft = ""
        var params: [String: Any] = [
            "id": aside.id, "text": text, "model": model, "effort": talk.effort,
            "earlier": aside.turns.map { ["question": $0.question, "answer": $0.answer] },
        ]
        if let id = talk.id { params["session"] = id }
        let turn = Aside.Turn(text)
        aside.turns.append(turn)
        aside.running = true
        Task {
            do {
                turn.answer = try await engine.call("aside", params)
                if turn.answer.isEmpty { turn.problem = "No answer came back" }
            } catch {
                turn.problem = error.localizedDescription == "stopped" ? "Stopped" : error.localizedDescription
            }
            aside.running = false
        }
    }

    func suggest(_ talk: Conversation) {
        guard hello?.suggest == true, windowShown, current === talk, talking, !talk.isGroup, !talk.running,
              let id = talk.id, let model = talk.model else { return }
        let count = talk.items.count
        Task {
            guard let hint: String = try? await engine.call("suggest", ["session": id, "model": model]) else { return }
            if !talk.running, talk.items.count == count { talk.hint = hint }
        }
    }
}
