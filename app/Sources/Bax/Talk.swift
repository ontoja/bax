import SwiftUI

struct HomeView: View {
    @Environment(Store.self) private var store
    @State private var tall: CGFloat = 760
    let talk: Conversation

    var body: some View {
        let speaking = store.voice.talk === talk
        VStack(spacing: 0) {
            Header {
                Text(talk.isChat ? "New chat" : "New session").foregroundStyle(Theme.muted)
            } trailing: {}
            Spacer(minLength: 0)
            VStack(spacing: 26) {
                HomeRoom(talk: talk, pixel: tall > 640 ? 4 : 3, gone: speaking).frame(maxWidth: 880)
                VStack(alignment: .leading, spacing: 13) {
                    if speaking { VoiceBar(talk: talk) } else { Composer(talk: talk, tall: true) }
                    ComposerBar(talk: talk, editable: true)
                    WaitingList()
                }
                .frame(maxWidth: 680)
            }
            .padding(.horizontal, 24)
            Spacer(minLength: 0)
            Color.clear.frame(height: 24)
        }
        .overlay(alignment: .bottom) { EngineBanner().padding(24) }
        .onGeometryChange(for: CGFloat.self, of: \.size.height) { tall = $0 }
    }
}

struct EngineBanner: View {
    @Environment(Store.self) private var store

    var body: some View {
        if let failure = store.failure {
            HStack(spacing: 14) {
                Text(failure).font(Theme.small)
                Button("Restart") { Task { await store.connect() } }.buttonStyle(PillButton(prominent: true))
            }
            .padding(12)
            .background(Theme.menu, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border))
        } else if store.ready, store.tour == nil, store.hello?.model == nil {
            HStack(spacing: 14) {
                Text("Connect a model to get started").font(Theme.small)
                Button("Open Settings") { store.showModels() }.buttonStyle(PillButton(prominent: true))
            }
            .padding(12)
            .background(Theme.menu, in: .rect(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Theme.border))
        }
    }
}

struct WaitingList: View {
    @Environment(Store.self) private var store

    var body: some View {
        let waiting = store.waiting
        if !waiting.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(waiting) { talk in
                    Button { store.go(.talk(talk.key)) } label: {
                        HStack(spacing: 13) {
                            Image(systemName: "ellipsis.bubble").foregroundStyle(Theme.muted)
                            Text("\(Text("Waiting").foregroundStyle(Theme.waiting)) \(talk.title)")
                                .foregroundStyle(Theme.muted)
                                .lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 14)
                        .frame(height: 31)
                    }
                    .buttonStyle(RowButton())
                }
            }
            .padding(.top, 14)
        }
    }
}

struct TalkView: View {
    @Environment(Store.self) private var store
    @State private var width: CGFloat = 1000
    @State private var renaming = false
    @State private var name = ""
    let talk: Conversation

    private var roomy: Bool { width >= 740 }
    private var wide: Bool { width >= 760 }
    private var sideWidth: Double { min(max(paneWidth.wrappedValue, 340), max(width - 420, 340)) }
    private var paneWidth: Binding<Double> {
        switch talk.side {
        case .canvas: Bindable(store).canvasWidth
        case .files, .changes, .shell: Bindable(store).deskWidth
        case .aside: Bindable(store).asideWidth
        default: Bindable(store).browserWidth
        }
    }

    var body: some View {
        let alone = !wide || talk.wideSide
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                if talk.side == nil || !alone {
                    VStack(spacing: 0) {
                        header
                        Rectangle().fill(Theme.divider).frame(height: 1)
                        HStack(spacing: 0) {
                            VStack(spacing: 0) {
                                Transcript(talk: talk)
                                Dock(talk: talk)
                            }
                            .frame(maxWidth: .infinity)
                            if talk.side == nil, store.showPanel, roomy {
                                Rectangle().fill(Theme.divider).frame(width: 1)
                                DetailPanel(talk: talk)
                                    .frame(width: 300)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity)
                }
                if let tab = talk.active {
                    if !alone { PaneHandle(width: paneWidth, limit: width - 420) }
                    VStack(spacing: 0) {
                        TabStrip(talk: talk, alone: alone, wide: wide)
                        Rectangle().fill(Theme.divider).frame(height: 1)
                        TabPane(tab: tab, talk: talk)
                        if alone, !talk.questions.isEmpty { Dock(talk: talk) }
                    }
                    .frame(width: alone ? nil : sideWidth)
                    .frame(maxWidth: alone ? .infinity : nil)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .modifier(LinkOpener(folder: talk.isChat ? nil : talk.cwd, talk: talk))
        .alert("Rename session", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Rename") { if let id = talk.id { store.rename(id, to: name) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var header: some View {
        Header {
            HStack(spacing: 6) {
                Text(talk.title.isEmpty ? "New" : talk.title).lineLimit(1)
                if let id = talk.id {
                    Menu {
                        SessionActions(id: id, cwd: talk.isChat ? nil : talk.cwd) {
                            name = talk.title
                            renaming = true
                        }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 12)).frame(width: 26, height: 24).contentShape(.rect)
                    }
                    .menuStyle(.button)
                    .buttonStyle(RowButton(radius: 7))
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Session actions")
                }
            }
        } trailing: {
            if !talk.isGroup {
                if talk.side == nil {
                    if !talk.isChat {
                        IconButton(symbol: "plus.forwardslash.minus", help: "Changes") { store.toggle(.changes, in: talk) }
                        IconButton(symbol: "folder", help: "Files") { store.toggle(.files, in: talk) }
                    }
                    IconButton(symbol: "bubble.left.and.bubble.right", help: "Side chat") { store.toggleAside(talk) }
                    IconButton(symbol: "globe", help: "Browser") { store.toggleBrowser(talk) }
                    IconButton(symbol: "terminal", help: "Terminal") { store.toggleShell(talk) }
                }
            }
            if talk.side == nil {
                if roomy {
                    IconButton(symbol: "list.bullet", help: "Details", active: store.showPanel) { store.showPanel.toggle() }
                }
                if !talk.tabs.isEmpty { IconButton(symbol: "sidebar.right", help: "Show side panel") { talk.reopen() } }
            }
        }
    }
}

struct Transcript: View {
    struct Place: Equatable {
        let height: CGFloat
        let shown: CGFloat
        let offset: CGFloat
        var gap: CGFloat { height - offset - shown }
        var nearEnd: Bool { gap < 60 }
        var overshoots: Bool { height > shown && offset + shown / 2 > height }
    }

    @State private var position = ScrollPosition(edge: .bottom)
    @State private var follows = true
    @State private var dragging = false
    @State private var seeking = 0
    @State private var settling: Task<Void, Never>?
    let talk: Conversation

    var body: some View {
        ScrollViewReader { reader in
            scroll.task(id: talk.finder.spot) {
                guard let spot = talk.finder.spot else { return }
                seeking += 1
                defer { seeking -= 1 }
                follows = false
                settling?.cancel()
                position = ScrollPosition(idType: UUID.self)
                reader.scrollTo(spot.item, anchor: .center)
                for wait in [40, 120, 200, 250] {
                    try? await Task.sleep(for: .milliseconds(wait))
                    guard !Task.isCancelled else { return }
                    reader.scrollTo(PieceID(item: spot.item, piece: spot.piece), anchor: .center)
                }
            }
        }
        .environment(\.highlight, talk.finder.highlight)
        .overlay(alignment: .topTrailing) {
            ZStack {
                if talk.finder.shown {
                    FindBar(finder: talk.finder).transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .padding(12)
            .animation(.snappy(duration: 0.22), value: talk.finder.shown)
        }
        .onChange(of: talk.finder.query) { talk.finder.look(in: talk.items, fresh: true) }
        .onChange(of: talk.finder.shown) { talk.finder.look(in: talk.items, fresh: true) }
        .onChange(of: talk.items.count) { talk.finder.look(in: talk.items, fresh: false) }
        .onChange(of: talk.running) { talk.finder.look(in: talk.items, fresh: false) }
        .onAppear { talk.finder.look(in: talk.items, fresh: true) }
    }

    private var scroll: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 16) {
                if talk.isGroup, talk.loaded, talk.items.isEmpty { GroupWelcome(members: talk.members) }
                ForEach(talk.items) { item in
                    ItemView(item: item, talk: talk).environment(\.foundItem, item.id)
                }
                if talk.isGroup { GroupProgress(talk: talk) } else { Progress(talk: talk) }
            }
            .frame(maxWidth: Theme.column)
            .padding(.horizontal, 28)
            .padding(.top, talk.finder.shown ? 76 : 24)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($position)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        .defaultScrollAnchor(.top, for: .alignment)
        .onScrollPhaseChange { _, phase in dragging = phase == .interacting || phase == .tracking || phase == .decelerating }
        .onScrollGeometryChange(for: Place.self) { geometry in
            Place(height: geometry.contentSize.height, shown: geometry.visibleRect.height, offset: geometry.visibleRect.minY)
        } action: { old, new in
            guard seeking == 0 else { return }
            let grew = new.height > old.height || new.shown < old.shown
            let lifted = new.offset < old.offset - 1 && new.height == old.height && old.gap >= -1
            if new.nearEnd {
                follows = true
            } else if dragging && new.offset < old.offset || lifted {
                follows = false
            }
            guard follows, !dragging, new.overshoots || grew || new.gap > 1 else { return }
            if new.overshoots || grew {
                Task { position.scrollTo(y: max(new.height - new.shown, 0)) }
            }
            settling?.cancel()
            settling = Task {
                try? await Task.sleep(for: .milliseconds(90))
                if !Task.isCancelled, follows, !dragging { position.scrollTo(edge: .bottom) }
            }
        }
        .onChange(of: talk.items.last?.id) {
            if talk.items.last?.kind == .user {
                follows = true
                position.scrollTo(edge: .bottom)
            }
        }
        .overlay(alignment: .bottom) {
            if !follows {
                Button {
                    follows = true
                    withAnimation { position.scrollTo(edge: .bottom) }
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(width: 30, height: 30)
                        .background(Theme.menu, in: .circle)
                        .overlay(Circle().stroke(Theme.border))
                }
                .buttonStyle(.plain)
                .padding(.bottom, 10)
                .help("Jump to the end")
                .accessibilityLabel("Jump to the end")
            }
        }
    }
}

struct ItemView: View {
    @Environment(Store.self) private var store
    let item: Item
    let talk: Conversation

    var body: some View {
        switch item.kind {
        case .user:
            if let peer = item.peer {
                PeerBubble(item: item, peer: peer)
            } else {
                UserBubble(text: item.text, pictures: item.pictures, item: item, talk: talk)
            }
        case .meeting:
            if let meeting = item.meeting {
                MeetingCard(meeting: meeting, live: talk.running && talk.items.last?.id == item.id)
            }
        case .crew:
            if let crew = item.crew { CrewCard(crew: crew) }
        case .said:
            if let peer = item.peer { SaidView(item: item, peer: peer, scarf: talk.scarf(peer.id)) }
        case .text where item.text == "PASS" && previous(before: item)?.peer?.group == true:
            Text("Had nothing to add").font(Theme.small).foregroundStyle(Theme.muted)
        case .text:
            VStack(alignment: .leading, spacing: 8) {
                MarkdownView(text: item.text)
                if let finished = item.finished, next(after: item)?.kind != .files {
                    ReplyFooter(text: item.text, finished: finished)
                }
            }
        case .tool:
            if let entry = item.entry {
                VStack(alignment: .leading, spacing: 10) {
                    ToolView(entry: entry)
                    if let id = entry.artifact, talk.items.last(where: { $0.entry?.artifact == id })?.id == item.id {
                        ArtifactCard(id: id, talk: talk)
                    }
                }
            }
        case .files:
            VStack(alignment: .leading, spacing: 8) {
                FilesCard(files: item.files, undoable: item.undoable, show: { store.showChanges($0, in: talk) }) { store.undo(item, in: talk) }
                if let reply = previous(before: item), reply.kind == .text, let finished = reply.finished {
                    ReplyFooter(text: reply.text, finished: finished)
                }
            }
        case .info:
            Text(item.text).font(Theme.small).foregroundStyle(Theme.muted)
        case .error:
            VStack(alignment: .leading, spacing: 11) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: "exclamationmark.circle")
                    Text(item.text).textSelection(.enabled)
                }
                .foregroundStyle(Theme.removed)
                if item.retry, !talk.running, talk.items.last(where: { $0.kind == .error || $0.kind == .user })?.id == item.id {
                    HStack(spacing: 8) {
                        Button("Try again") { store.retry(item, in: talk) }.buttonStyle(PillButton(prominent: true))
                        Button("Open Settings") { store.showModels() }.buttonStyle(PillButton())
                    }
                    .padding(.leading, 23)
                }
            }
        }
    }

    private func next(after item: Item) -> Item? {
        guard let at = talk.items.lastIndex(where: { $0.id == item.id }), at + 1 < talk.items.count else { return nil }
        return talk.items[at + 1]
    }

    private func previous(before item: Item) -> Item? {
        guard let at = talk.items.lastIndex(where: { $0.id == item.id }), at > 0 else { return nil }
        return talk.items[at - 1]
    }
}

struct ReplyFooter: View {
    let text: String
    let finished: Date

    var body: some View {
        HStack(spacing: 2) {
            CopyButton(text: text)
            Text(finished, format: .dateTime.hour().minute())
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
        }
        .padding(.leading, -7)
    }
}

struct UserBubble: View {
    @State private var expanded = false
    @State private var hovering = false
    let text: String
    var pictures: [String] = []
    var item: Item?
    var talk: Conversation?
    @Environment(\.highlight) private var highlight

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !pictures.isEmpty { SentPictures(paths: pictures) }
            HStack(spacing: 6) {
                Spacer(minLength: 24)
                if let item, let talk, item.at != nil, !talk.isGroup {
                    HStack(spacing: 0) {
                        CopyButton(text: text).opacity(hovering ? 1 : 0)
                        RewindButton(item: item, talk: talk, shown: hovering)
                    }
                    .foregroundStyle(Theme.muted)
                }
                if !text.isEmpty { bubble }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }

    private var bubble: some View {
        let long = text.count > 1200 || text.split(separator: "\n", omittingEmptySubsequences: false).count > 14
        let whole = expanded || long && highlight?.ranges(in: text).isEmpty == false
        return VStack(alignment: .leading, spacing: 8) {
            Painted(text: text)
                .lineSpacing(3)
                .lineLimit(long && !whole ? 12 : nil)
                .textSelection(.enabled)
            if long, whole == expanded {
                Button(expanded ? "Show less" : "Show all") { expanded.toggle() }
                    .buttonStyle(.plain)
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 10)
        .background(Theme.mine, in: .rect(cornerRadius: 16))
        .id(PieceID(item: item?.id, piece: 0))
        .layoutPriority(1)
    }
}

struct Progress: View {
    let talk: Conversation

    var body: some View {
        if talk.running {
            VStack(alignment: .leading, spacing: 12) {
                if let live = talk.live {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Image(systemName: ToolLabel.symbol(live.name)).font(.system(size: 12)).frame(width: 16)
                            Text("\(ToolLabel.doing(live.name)) \(Text(live.target).foregroundStyle(Theme.text))").lineLimit(1)
                            Text("^[\(live.count) line](inflect: true)").foregroundStyle(Theme.faint)
                        }
                        .foregroundStyle(Theme.muted)
                        .font(.system(size: 13))
                        if !live.lines.isEmpty {
                            DiffLines(lines: live.lines)
                                .background(Theme.code, in: .rect(cornerRadius: 10))
                        }
                    }
                } else if !talk.thinking.isEmpty {
                    Text(talk.thinking.suffix(600))
                        .font(Theme.small)
                        .foregroundStyle(Theme.faint)
                        .lineLimit(4)
                        .truncationMode(.head)
                }
                HStack(spacing: 9) {
                    Ghost(pixel: 1, mood: talk.questions.isEmpty ? .working : .waiting)
                    Text(talk.questions.isEmpty ? talk.status : "Waiting for your answer").lineLimit(1)
                    TimelineView(.periodic(from: talk.started, by: 1)) { context in
                        Text(Elapsed.time(from: talk.started, to: context.date)).monospacedDigit().foregroundStyle(Theme.faint)
                    }
                }
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
            }
        }
    }}

struct ToolView: View {
    @State private var open: Bool?
    @Environment(\.highlight) private var highlight
    @Environment(\.foundItem) private var item
    let entry: Entry

    var body: some View {
        let name = entry.name ?? ""
        let isEdit = name == "edit" || name == "write"
        let lines = entry.lines ?? []
        let output = entry.output ?? ""
        let failed = entry.ok == false
        let declined = failed && output.contains("the user declined")
        let label = declined ? "Declined" : failed && name != "bash" ? "\(name.replacing("_", with: " ").capitalized) failed" : ToolLabel.done(name)
        let hasBody = !lines.isEmpty || !output.isEmpty
        let shown = open ?? (isEdit && !failed)
        VStack(alignment: .leading, spacing: 8) {
            Button { if hasBody { open = !shown } } label: {
                HStack(spacing: 8) {
                    Image(systemName: failed ? "xmark" : ToolLabel.symbol(name))
                        .font(.system(size: 12))
                        .frame(width: 16)
                    Text("\(label) \(target)")
                        .lineLimit(1)
                        .truncationMode(.middle)
                    ToolNote(note: entry.note ?? "")
                    if hasBody {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .rotationEffect(.degrees(shown ? 90 : 0))
                    }
                    Spacer(minLength: 0)
                }
                .font(.system(size: 13))
                .foregroundStyle(failed ? Theme.removed : Theme.muted)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if shown && hasBody {
                if lines.isEmpty {
                    OutputBox(text: output)
                } else {
                    DiffBox(lines: lines, more: entry.more ?? 0)
                }
            }
            if let path = entry.image { ShotView(path: path) }
        }
        .padding(.leading, CGFloat(entry.depth ?? 0) * 20)
        .id(PieceID(item: item, piece: 0))
    }

    private var target: Text {
        var text = AttributedString(entry.summary ?? "")
        text.foregroundColor = Theme.text
        return Text(highlight?.paint(text, item: item, piece: 0) ?? text)
    }
}

struct ShotView: View {
    @State private var picture: NSImage?
    let path: String

    var body: some View {
        ZStack {
            if let picture {
                Button { NSWorkspace.shared.open(URL(fileURLWithPath: path)) } label: {
                    Image(nsImage: picture)
                        .resizable()
                        .scaledToFit()
                        .clipShape(.rect(cornerRadius: 12))
                        .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border) }
                }
                .buttonStyle(.plain)
                .frame(maxWidth: min(picture.size.width, 420), maxHeight: 300, alignment: .leading)
                .help("Open the picture")
                .accessibilityLabel("Picture")
            }
        }
        .task(id: path) {
            let data = await Task.detached { [path] in try? Data(contentsOf: URL(fileURLWithPath: path)) }.value
            picture = data.flatMap { NSImage(data: $0) }
        }
    }
}

struct ToolNote: View {
    let note: String

    var body: some View {
        let parts = note.split(separator: " ")
        if parts.count == 2, parts[0].hasPrefix("+"), parts[1].hasPrefix("-") {
            HStack(spacing: 6) {
                Text(parts[0]).foregroundStyle(Theme.added)
                Text("−\(parts[1].dropFirst())").foregroundStyle(Theme.removed)
            }
            .monospacedDigit()
        } else if !note.isEmpty {
            Text(note).foregroundStyle(Theme.faint).lineLimit(1)
        }
    }
}

struct OutputBox: View {
    let text: String

    var body: some View {
        ScrollView {
            Text(text)
                .font(.system(size: 12, design: .monospaced))
                .lineSpacing(2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
        }
        .frame(maxHeight: 260)
        .fixedSize(horizontal: false, vertical: true)
        .background(Theme.code, in: .rect(cornerRadius: 11))
    }
}

struct DiffBox: View {
    @State private var all = false
    let lines: [DiffLine]
    var more = 0
    var limit = 16

    var body: some View {
        let folded = lines.count > limit + 4 && !all
        VStack(alignment: .leading, spacing: 0) {
            DiffLines(lines: folded ? Array(lines.prefix(limit)) : lines)
            if folded || more > 0 {
                Button(folded ? "Show all \(lines.count + more) lines" : "\(more) more lines are not shown") { all = true }
                    .buttonStyle(.plain)
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .disabled(!folded)
            }
        }
        .background(Theme.code, in: .rect(cornerRadius: 10))
    }
}

struct DiffLines: View {
    let lines: [DiffLine]

    var body: some View {
        let numbered = lines.contains { $0.n != nil }
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                DiffRow(line: line, numbered: numbered)
            }
        }
        .padding(.vertical, 8)
    }
}

struct DiffRow: View {
    let line: DiffLine
    let numbered: Bool

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 0) {
            if numbered {
                Text(line.n.map(String.init) ?? "")
                    .foregroundStyle(Theme.faint)
                    .frame(width: 42, alignment: .trailing)
            }
            Text(line.k == "add" ? "+" : line.k == "del" ? "−" : line.k == "gap" ? "⋯" : "")
                .foregroundStyle(line.k == "add" ? Theme.added : line.k == "del" ? Theme.removed : Theme.faint)
                .frame(width: 24)
            Text(line.t.isEmpty ? " " : line.t)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .font(.system(size: 12, design: .monospaced))
        .padding(.vertical, 1.5)
        .padding(.trailing, 10)
        .background(line.k == "add" ? Theme.addedFill : line.k == "del" ? Theme.removedFill : .clear, in: Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct FilesCard: View {
    @Environment(Store.self) private var store
    @State private var all = false
    let files: [FileChange]
    let undoable: Bool
    let show: (String?) -> Void
    let undo: () -> Void

    var body: some View {
        let added = files.reduce(0) { $0 + $1.added }
        let removed = files.reduce(0) { $0 + $1.removed }
        let largest = max(files.map { $0.added + $0.removed }.max() ?? 1, 1)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Text("Changed ^[\(files.count) file](inflect: true)")
                Text("+\(added)").foregroundStyle(Theme.added)
                Text("−\(removed)").foregroundStyle(Theme.removed)
                Spacer()
                if undoable {
                    Button("Undo", action: undo)
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.muted)
                        .help("Put these files back the way they were")
                }
                Button("Review") { show(nil) }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.muted)
                    .help("Look at the changes and comment on them")
            }
            .padding(.horizontal, 17)
            .frame(height: 37)
            Rectangle().fill(Theme.divider).frame(height: 1)
            VStack(alignment: .leading, spacing: 0) {
                ForEach(all ? files : Array(files.prefix(3))) { file in
                    FileRow(file: file, largest: largest) { show(file.path) }
                }
                if files.count > 3 && !all {
                    Button("Show \(files.count - 3) more") { all = true }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.muted)
                        .padding(.leading, 40)
                        .frame(height: 27)
                }
            }
            .padding(.vertical, 5)
        }
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.divider))
    }
}

struct FileRow: View {
    let file: FileChange
    let largest: Int
    let show: () -> Void

    var body: some View {
        Button(action: show) { row }.buttonStyle(RowButton(radius: 0))
    }

    private var row: some View {
        HStack(spacing: 9) {
            Image(systemName: "chevron.left.forwardslash.chevron.right")
                .font(.system(size: 10))
                .foregroundStyle(Theme.muted)
                .frame(width: 14)
            Text(URL(fileURLWithPath: file.name).lastPathComponent).lineLimit(1)
            if file.created { Text("A").foregroundStyle(Theme.added) }
            if file.gone { Text("D").foregroundStyle(Theme.removed) }
            Spacer()
            HStack(spacing: 2) {
                Capsule().fill(Theme.added).frame(width: width(file.added), height: 4)
                Capsule().fill(Theme.removed).frame(width: width(file.removed), height: 4)
            }
        }
        .padding(.horizontal, 17)
        .frame(height: 27)
        .help("\(file.path)\n+\(file.added) −\(file.removed)")
    }

    private func width(_ count: Int) -> CGFloat {
        count == 0 ? 0 : max(CGFloat(count) / CGFloat(largest) * 60, 4)
    }
}

struct Dock: View {
    @Environment(Store.self) private var store
    let talk: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            EngineBanner().frame(maxWidth: .infinity)
            if let question = talk.questions.first {
                QuestionCard(question: question, talk: talk).id(question.id)
            } else if let partner = store.partner(of: talk), let question = partner.questions.first {
                QuestionCard(question: question, talk: partner, place: partner.title).id(question.id)
            }
            if !talk.queued.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "clock").font(.system(size: 11))
                    Text("Next: \(talk.queued.map(\.label).joined(separator: ", "))").lineLimit(1)
                    Spacer(minLength: 0)
                    Button("Edit") {
                        talk.takeBack()
                        store.focus += 1
                    }
                    .buttonStyle(.plain)
                }
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 15)
            }
            if store.voice.talk === talk {
                VoiceBar(talk: talk)
            } else {
                Composer(talk: talk)
                    .overlay(alignment: .topTrailing) {
                        ZStack {
                            if let reaction = store.reaction, talk.questions.isEmpty {
                                Peek(reaction: reaction) { store.reaction = nil }.id(reaction.id)
                            }
                        }
                        .alignmentGuide(.top) { $0[.bottom] }
                    }
            }
            ComposerBar(talk: talk)
        }
        .frame(maxWidth: 747)
        .padding(.horizontal, 20)
        .padding(.bottom, 13)
    }
}

struct QuestionCard: View {
    @Environment(Store.self) private var store
    @State private var note = ""
    @State private var narrow = false
    @FocusState private var typing: Bool
    let question: Question
    let talk: Conversation
    var place: String?

    var body: some View {
        if let form = question.form {
            KeyWaits(question: question, form: form, talk: talk, place: place)
        } else {
            card
        }
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(Theme.waiting).frame(width: 7, height: 7)
                VStack(alignment: .leading, spacing: 2) {
                    Text(question.title).fontWeight(.medium).lineLimit(3)
                    if let place {
                        Text("In \(place)").font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if talk.questions.count > 1 {
                    Text("\(talk.questions.count - 1) more").font(Theme.small).foregroundStyle(Theme.muted)
                }
            }
            if !question.lines.isEmpty {
                ScrollView {
                    DiffLines(lines: question.lines)
                }
                .frame(maxHeight: 280)
                .fixedSize(horizontal: false, vertical: true)
                .background(Theme.code, in: .rect(cornerRadius: 10))
            }
            let row = narrow
                ? AnyLayout(VStackLayout(alignment: .trailing, spacing: 9))
                : AnyLayout(HStackLayout(spacing: 8))
            row {
                TextField("Or say what to do instead", text: $note)
                    .textFieldStyle(.plain)
                    .focused($typing)
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(Theme.code, in: .capsule)
                    .onSubmit { store.answer(question, in: talk, "deny", note: note) }
                HStack(spacing: 8) {
                    Button("Deny") { store.answer(question, in: talk, "deny", note: note) }
                        .buttonStyle(PillButton())
                    if let always = question.always, note.isEmpty {
                        Button("Always allow") { store.answer(question, in: talk, "always") }
                            .buttonStyle(PillButton())
                            .help("Allow \(always) until bax closes")
                    }
                    if note.isEmpty {
                        Button("Allow once") { store.answer(question, in: talk, "once") }
                            .buttonStyle(PillButton(prominent: true))
                            .keyboardShortcut(.return, modifiers: .command)
                            .help("⌘Return")
                    }
                }
                .fixedSize()
            }
        }
        .onGeometryChange(for: Bool.self) { $0.size.width < 470 } action: { narrow = $0 }
        .padding(14)
        .background(Theme.main, in: .rect(cornerRadius: 17))
        .overlay(RoundedRectangle(cornerRadius: 17).stroke(Theme.border))
    }
}
