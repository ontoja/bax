import SwiftUI

struct GroupDraft: Identifiable {
    let id = UUID()
    var session: String?
    var chosen: [String] = []
}

struct SaidView: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var landed = false
    let item: Item
    let peer: Peer
    let scarf: Scarf

    var body: some View {
        SaidFrame(peer: peer, scarf: scarf, mood: nil) {
            VStack(alignment: .leading, spacing: 0) {
                Snug { MarkdownView(text: item.text) }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 11)
            .background(Theme.card, in: .rect(cornerRadius: 17))
            .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(Theme.border) }
            .scaleEffect(landed || !item.arriving ? 1 : 0.8, anchor: .topLeading)
            .opacity(landed || !item.arriving ? 1 : 0)
        }
        .onAppear {
            withAnimation(still ? nil : .spring(duration: 0.4, bounce: 0.3)) { landed = true }
            item.arriving = false
        }
    }
}

struct SaidFrame<Content: View>: View {
    @Environment(Store.self) private var store
    let peer: Peer
    let scarf: Scarf
    let mood: Ghost.Mood?
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                if let mood {
                    Ghost(pixel: 1.75, mood: mood, scarf: scarf)
                } else {
                    GhostFrame(pixel: 1.75, mood: .idle, gaze: CGSize(width: 1, height: 0), tick: 1, scarf: scarf)
                }
            }
            .frame(width: CGFloat(GhostArt.width) * 1.75, height: CGFloat(GhostArt.height) * 1.75)
            .padding(.top, 2)
            VStack(alignment: .leading, spacing: 6) {
                Button { store.open(peer.id) } label: {
                    Text(peer.title).font(.system(size: 13, weight: .medium)).lineLimit(1).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .help("Open this session")
                content
            }
            Spacer(minLength: 24)
        }
    }
}

struct GroupProgress: View {
    @Environment(Store.self) private var store
    let talk: Conversation

    var body: some View {
        if talk.running, let speaker = talk.speaker {
            let partner = store.byID[speaker.id]
            let asks = partner?.questions.isEmpty == false
            let words = partner.flatMap(writing) ?? ""
            SaidFrame(peer: speaker, scarf: talk.scarf(speaker.id), mood: asks || talk.speakerWaits ? .waiting : .working) {
                HStack(spacing: 8) {
                    if words.isEmpty {
                        Text(asks ? "Waiting for your answer" : talk.speakerWaits ? "Finishing other work first" : partner?.status ?? "Thinking")
                            .font(Theme.small)
                            .foregroundStyle(asks ? Theme.waiting : Theme.muted)
                            .lineLimit(1)
                        Image(systemName: "ellipsis")
                            .font(.system(size: 15, weight: .bold))
                            .foregroundStyle(Theme.muted)
                            .symbolEffect(.variableColor.iterative, isActive: !asks)
                    } else {
                        Snug { MarkdownView(text: words) }
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, words.isEmpty ? 8 : 11)
                .background(Theme.card, in: .rect(cornerRadius: 17))
                .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(Theme.border) }
            }
            .id(speaker.id)
        } else if talk.running {
            Spinner()
        }
    }

    private func writing(_ partner: Conversation) -> String? {
        guard partner.running, partner.textOpen, let last = partner.items.last, last.kind == .text, last.text.count > 5,
              !last.text.hasPrefix("PASS")
        else { return nil }
        return last.text
    }
}

struct GroupWelcome: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var landed = false
    let members: [Peer]

    var body: some View {
        VStack(spacing: 18) {
            HStack(alignment: .bottom, spacing: 10) {
                ForEach(Array(members.enumerated()), id: \.element.id) { at, member in
                    Ghost(pixel: 2.5, scarf: .helper(at))
                        .frame(width: CGFloat(GhostArt.width) * 2.5, height: CGFloat(GhostArt.height) * 2.5)
                        .offset(y: landed ? 0 : -26)
                        .opacity(landed ? 1 : 0)
                        .animation(still ? nil : .spring(duration: 0.55, bounce: 0.45).delay(Double(at) * 0.1), value: landed)
                }
            }
            Text("Everyone is here").font(.system(size: 26, weight: .semibold, design: .rounded))
            Text("They answer one after another and see what the others said.\nWrite @ and a name to ask just one of them.")
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 90)
        .onAppear { landed = true }
    }
}

struct GroupPanel: View {
    @Environment(Store.self) private var store
    let talk: Conversation

    var body: some View {
        HStack {
            Text("In this group")
            Spacer()
            Button("Edit") { store.gathering = GroupDraft(session: talk.id, chosen: talk.members.map(\.id)) }
                .buttonStyle(PillButton())
                .disabled(talk.running)
        }
        .frame(height: 31)
        ForEach(talk.members) { member in
            let summary = store.sessions.first { $0.id == member.id }
            Button { store.open(member.id) } label: {
                HStack(spacing: 10) {
                    GhostRow(scarves: [talk.scarf(member.id)], pixel: 1.25)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(member.title).lineLimit(1)
                        Text(GroupSheet.place(summary)).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .frame(height: 44)
            .help("Open this session")
        }
        Text("Each of them also remembers this conversation in its own session.")
            .font(Theme.small)
            .foregroundStyle(Theme.muted)
            .padding(.top, 8)
    }
}

struct GroupSheet: View {
    private static let most = 6

    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var chosen: [String]
    @State private var query = ""
    @State private var saving = false
    @FocusState private var focused: Bool
    let draft: GroupDraft

    init(draft: GroupDraft) {
        self.draft = draft
        _chosen = State(initialValue: draft.chosen)
    }

    private var list: [Summary] {
        let words = query.split(separator: " ")
        let all = store.sessions.filter { session in
            session.members.isEmpty && words.allSatisfy { "\(session.title) \(session.folder)".localizedCaseInsensitiveContains($0) }
        }
        return all.filter { draft.chosen.contains($0.id) } + all.filter { !draft.chosen.contains($0.id) }.prefix(80)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .bottom) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(draft.session == nil ? "New group chat" : "Who is in the group").font(.system(size: 24, weight: .semibold, design: .rounded))
                    Text("Pick 2 to \(Self.most) chats").foregroundStyle(Theme.muted)
                }
                Spacer()
                HStack(spacing: 4) {
                    ForEach(chosen, id: \.self) { id in
                        GhostFrame(pixel: 2, mood: .happy, gaze: .zero, tick: 1, scarf: .helper(chosen.firstIndex(of: id) ?? 0))
                            .frame(width: 32, height: 38)
                            .transition(still ? .opacity : .scale(scale: 0.2, anchor: .bottom).combined(with: .opacity))
                    }
                }
                .frame(height: 38)
            }
            .padding(20)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                TextField("Search chats", text: $query).textFieldStyle(.plain).focused($focused)
            }
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background(Theme.code, in: .capsule)
            .padding(.horizontal, 20)
            .padding(.bottom, 10)
            ScrollView {
                LazyVStack(spacing: 1) {
                    ForEach(list) { session in
                        let on = chosen.contains(session.id)
                        Button { toggle(session.id) } label: {
                            HStack(spacing: 12) {
                                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                                    .font(.system(size: 16))
                                    .foregroundStyle(on ? Theme.accent : Theme.faint)
                                Text(session.title.isEmpty ? "Untitled" : session.title).lineLimit(1)
                                Spacer(minLength: 12)
                                Text(Self.place(session)).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 36)
                        }
                        .buttonStyle(RowButton(radius: 10))
                        .opacity(!on && chosen.count >= Self.most ? 0.4 : 1)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                    if list.isEmpty {
                        Text(query.isEmpty ? "Start a few chats first, then join them here" : "No chat matches")
                            .foregroundStyle(Theme.muted)
                            .padding(.top, 40)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { store.gathering = nil }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                Button(draft.session == nil ? "Start group chat" : "Save", action: save)
                    .buttonStyle(PillButton(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .disabled(chosen.count < 2 || saving)
            }
            .padding(14)
        }
        .font(Theme.body)
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .background(Theme.main)
        .frame(width: 500, height: 540)
        .onAppear { focused = true }
    }

    static func place(_ session: Summary?) -> String {
        guard let session else { return "" }
        return session.chat ? "Chat" : URL(fileURLWithPath: session.cwd).lastPathComponent
    }

    private func toggle(_ id: String) {
        withAnimation(still ? nil : .spring(duration: 0.35, bounce: 0.4)) {
            if let at = chosen.firstIndex(of: id) { chosen.remove(at: at) } else if chosen.count < Self.most { chosen.append(id) }
        }
    }

    private func save() {
        saving = true
        Task {
            await store.gather(chosen, session: draft.session)
            saving = false
        }
    }
}
