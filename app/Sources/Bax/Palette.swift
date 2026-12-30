import SwiftUI

struct Palette: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var query = ""
    @State private var scope = PaletteScope.all
    @State private var picked: String?
    @State private var found: Found?
    @State private var levels: [Effort] = []
    @State private var landed = false
    @FocusState private var focused: Bool

    var body: some View {
        let index = PaletteIndex(store: store, scope: scope, typed: query, found: found, levels: levels)
        let groups = index.groups()
        let rows = groups.flatMap(\.rows)
        let at = rows.firstIndex { $0.id == picked } ?? 0
        let row = rows.indices.contains(at) ? rows[at] : nil
        GeometryReader { space in
            let wide = space.size.width >= 800
            let size = CGSize(width: min(space.size.width - 48, wide ? 880 : 600), height: min(space.size.height - 130, 560))
            ZStack(alignment: .top) {
                Color.black.opacity(0.32).onTapGesture(perform: close)
                VStack(spacing: 0) {
                    PaletteGhost(typing: !query.isEmpty, lost: rows.count <= 1 && !query.isEmpty, part: Double(at) / Double(max(rows.count - 1, 1)))
                        .offset(x: -size.width / 2 + 62, y: landed || still ? 5 : 44)
                    VStack(spacing: 0) {
                        field(rows, at)
                        HStack(spacing: 0) {
                            PillTabs(items: PaletteScope.allCases, chosen: index.scope, title: \.rawValue) { scope = $0 }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 18)
                        .padding(.bottom, 14)
                        Rectangle().fill(Theme.border).frame(height: 1)
                        HStack(spacing: 0) {
                            PaletteList(groups: groups, picked: row?.id ?? "", pick: { picked = $0 }, choose: choose)
                                .frame(width: wide ? 430 : nil)
                            if wide {
                                Rectangle().fill(Theme.border).frame(width: 1)
                                PalettePreview(row: row, query: index.query).frame(maxWidth: .infinity, maxHeight: .infinity)
                            }
                        }
                        .frame(maxHeight: .infinity)
                        Rectangle().fill(Theme.border).frame(height: 1)
                        HStack(spacing: 18) {
                            KeyHint(text: "Move", keys: ["↑", "↓"])
                            KeyHint(text: "Change type", keys: ["Tab"])
                            if wide { KeyHint(text: "Commands", keys: ["/"]) }
                            Spacer()
                            if let row { KeyHint(text: row.verb, keys: ["↩"]) }
                        }
                        .padding(.horizontal, 22)
                        .frame(height: 42)
                    }
                    .frame(width: size.width, height: size.height)
                    .background(Theme.menu, in: .rect(cornerRadius: 24))
                    .clipShape(.rect(cornerRadius: 24))
                    .overlay { RoundedRectangle(cornerRadius: 24).strokeBorder(Theme.border).allowsHitTesting(false) }
                    .shadow(color: .black.opacity(0.28), radius: 40, y: 16)
                }
                .scaleEffect(landed || still ? 1 : 0.95, anchor: .top)
                .offset(y: landed || still ? 0 : -18)
                .padding(.top, max((space.size.height - size.height) / 2 - 62, 16))
            }
        }
        .onAppear {
            focused = true
            withAnimation(.spring(duration: 0.38, bounce: 0.32)) { landed = true }
        }
        .onDisappear {
            Task {
                try? await Task.sleep(for: .milliseconds(80))
                if !store.current.finder.shown { store.focus += 1 }
            }
        }
        .onChange(of: scope) { picked = nil }
        .task { levels = await store.levels(for: store.current.model) }
        .task(id: query) {
            picked = nil
            let text = index.query
            guard !text.isEmpty else {
                found = nil
                return
            }
            if store.models.isEmpty, !store.loadingModels { Task { await store.refreshModels() } }
            guard text.count > 1, index.scope != .commands else { return }
            try? await Task.sleep(for: .milliseconds(140))
            guard !Task.isCancelled else { return }
            let result = await store.search(text)
            if !Task.isCancelled { found = result }
        }
    }

    private func field(_ rows: [PaletteRow], _ at: Int) -> some View {
        HStack(spacing: 12) {
            TextField("Search sessions, notes, commands and actions", text: $query)
                .textFieldStyle(.plain)
                .font(.system(size: 19))
                .focused($focused)
                .onSubmit { if rows.indices.contains(at) { choose(rows[at]) } }
                .onKeyPress(.upArrow) { move(rows, at - 1) }
                .onKeyPress(.downArrow) { move(rows, at + 1) }
                .onKeyPress(.leftArrow) { query.isEmpty ? change(-1) : .ignored }
                .onKeyPress(.rightArrow) { query.isEmpty ? change(1) : .ignored }
                .onKeyPress(keys: [.tab]) { change($0.modifiers.contains(.shift) ? -1 : 1) }
                .onKeyPress(.escape) {
                    if query.isEmpty { close() } else { query = "" }
                    return .handled
                }
            IconButton(symbol: "xmark", help: "Close", action: close)
        }
        .padding(.leading, 24)
        .padding(.trailing, 14)
        .frame(height: 62)
    }

    private func close() { store.searching = false }

    private func choose(_ row: PaletteRow) {
        close()
        row.run()
    }

    private func move(_ rows: [PaletteRow], _ to: Int) -> KeyPress.Result {
        if !rows.isEmpty { withAnimation(still ? nil : .snappy(duration: 0.16)) { picked = rows[(to + rows.count) % rows.count].id } }
        return .handled
    }

    private func change(_ step: Int) -> KeyPress.Result {
        let all = PaletteScope.allCases
        let at = (all.firstIndex(of: scope) ?? 0) + step
        withAnimation(still ? nil : .snappy(duration: 0.22)) { scope = all[(at + all.count) % all.count] }
        return .handled
    }
}

struct PaletteGhost: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let typing: Bool
    let lost: Bool
    let part: Double

    var body: some View {
        Ghost(pixel: 3, mood: lost ? .sad : typing ? .typing : .idle, gaze: CGSize(width: 1, height: typing || part > 0 ? 1 : 0))
            .animation(still ? nil : .snappy, value: lost)
    }
}

struct PaletteList: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @Namespace private var space
    @State private var mouse = NSEvent.mouseLocation
    let groups: [PaletteGroup]
    let picked: String
    let pick: (String) -> Void
    let choose: (PaletteRow) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if groups.isEmpty { Text("Nothing here yet").foregroundStyle(Theme.muted).padding(14) }
                    ForEach(groups) { group in
                        Text(group.id)
                            .font(Theme.small)
                            .foregroundStyle(Theme.muted)
                            .padding(.leading, 12)
                            .padding(.top, 14)
                            .padding(.bottom, 5)
                            .accessibilityAddTraits(.isHeader)
                        ForEach(group.rows) { row in
                            Button { choose(row) } label: {
                                PaletteLine(row: row, selected: row.id == picked)
                                    .background {
                                        if row.id == picked {
                                            RoundedRectangle(cornerRadius: 11).fill(Theme.highlight).matchedGeometryEffect(id: "picked", in: space)
                                        }
                                    }
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(row.id == picked ? .isSelected : [])
                            .onHover { inside in
                                guard inside, NSEvent.mouseLocation != mouse else { return }
                                mouse = NSEvent.mouseLocation
                                withAnimation(still ? nil : .snappy(duration: 0.14)) { pick(row.id) }
                            }
                            .id(row.id)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 10)
                .padding(.bottom, 12)
            }
            .onChange(of: picked) { _, id in
                proxy.scrollTo(id, anchor: groups.first?.rows.first?.id == id ? .bottom : nil)
            }
        }
        .frame(maxHeight: .infinity)
    }
}

struct PaletteLine: View {
    let row: PaletteRow
    let selected: Bool

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: row.symbol)
                .font(.system(size: 13))
                .foregroundStyle(selected ? Theme.accent : Theme.muted)
                .frame(width: 20)
                .overlay(alignment: .topTrailing) {
                    if row.waiting { Circle().fill(Theme.waiting).frame(width: 6, height: 6).offset(x: 2, y: -3) }
                }
            MarkedText(text: row.title, marks: row.marks).font(.system(size: 14)).lineLimit(1).layoutPriority(1)
            if !row.detail.isEmpty { Text(row.detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1) }
            Spacer(minLength: 0)
            if row.archived { Image(systemName: "archivebox").font(.system(size: 11)).foregroundStyle(Theme.faint).help("In the archive") }
            if row.on { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)).foregroundStyle(Theme.accent) }
        }
        .padding(.horizontal, 12)
        .frame(height: 38)
    }
}

nonisolated struct Glimpse: Decodable, Equatable, Sendable {
    struct Turn: Decodable, Equatable, Sendable {
        let own: Bool
        let text: String
        let cut: Bool
    }

    let count: Int
    let hit: Bool
    let turns: [Turn]
}

struct PalettePreview: View {
    @Environment(Store.self) private var store
    @State private var peek: Glimpse?
    @State private var note: NoteText?
    @State private var shown: String?
    let row: PaletteRow?
    let query: String

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let row {
                    head(row)
                    switch row.preview {
                    case .session where shown == row.id: if let peek { turns(peek) }
                    case .note where shown == row.id: if let note { MarkdownView(text: Self.excerpt(note.text, query)) }
                    case .session, .note: EmptyView()
                    case .command(let command):
                        if !command.about.isEmpty { Text(command.about).foregroundStyle(Theme.muted) }
                        MarkdownView(text: String(command.body.prefix(1500)))
                    case .about(let text): Text(text).lineSpacing(4).foregroundStyle(Theme.muted)
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
            .environment(\.highlight, query.isEmpty ? nil : Highlight(query: query, loose: Rank.words(query).count > 1))
        }
        .scrollIndicators(.never)
        .id(row?.id)
        .task(id: "\(row?.id ?? "") \(query)") {
            guard let row else { return }
            try? await Task.sleep(for: .milliseconds(70))
            guard !Task.isCancelled else { return }
            switch row.preview {
            case .session(let id):
                let found: Glimpse? = try? await store.engine.call("peek", ["session": id, "query": query])
                if !Task.isCancelled { (peek, shown) = (found, row.id) }
            case .note(let path):
                let found: NoteText? = try? await store.engine.call("brain_read", ["path": path])
                if !Task.isCancelled { (note, shown) = (found, row.id) }
            default: break
            }
        }
    }

    private func head(_ row: PaletteRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(row.title).font(.system(size: 22, weight: .semibold, design: .rounded)).lineLimit(3)
            if case .session(let id) = row.preview, let session = store.sessions.first(where: { $0.id == id }) {
                let when = Date(timeIntervalSince1970: TimeInterval(session.updated))
                Group {
                    Text(when, format: .relative(presentation: .named).locale(Locale(identifier: "en_US")))
                    Text(session.members.isEmpty ? "\(GroupSheet.place(session)) with \(ModelName.short(session.model))" : "Group chat")
                    if session.archived { Text("In the archive") }
                }
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            }
        }
    }

    @ViewBuilder private func turns(_ peek: Glimpse) -> some View {
        if peek.turns.isEmpty { Text("Nothing was said here yet.").foregroundStyle(Theme.muted) }
        ForEach(Array(peek.turns.enumerated()), id: \.offset) { _, turn in
            if turn.own {
                Painted(text: turn.text)
                    .lineLimit(8)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(Theme.highlight, in: .rect(cornerRadius: 16))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else {
                MarkdownView(text: turn.text)
            }
        }
    }

    static func excerpt(_ text: String, _ query: String) -> String {
        var lines = text.components(separatedBy: "\n")
        if lines.first == "---", let end = lines.dropFirst().firstIndex(of: "---") { lines.removeFirst(end + 1) }
        let words = Rank.words(query).map(Rank.fold)
        if !words.isEmpty, let at = lines.firstIndex(where: { line in
            let letters = Rank.fold(line)
            return words.allSatisfy { !Rank.places(of: $0, in: letters).isEmpty }
        }), at > 12 {
            lines.removeFirst(at - 1)
        }
        return String(lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines).prefix(1500))
    }
}

struct KeyHint: View {
    let text: String
    let keys: [String]

    var body: some View {
        HStack(spacing: 7) {
            Text(text).foregroundStyle(Theme.muted)
            HStack(spacing: 2) {
                ForEach(keys, id: \.self) { key in
                    Text(key)
                        .font(.system(size: 11))
                        .padding(.horizontal, 4)
                        .frame(minWidth: 18, minHeight: 17)
                        .overlay(RoundedRectangle(cornerRadius: 4.5).stroke(Theme.faint.opacity(0.6)))
                }
            }
        }
        .font(Theme.small)
    }
}
