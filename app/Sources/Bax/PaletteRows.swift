import SwiftUI

struct PaletteRow: Identifiable {
    enum Preview: Equatable {
        case session(String)
        case note(String)
        case command(CustomCommand)
        case about(String)
    }

    let id: String
    let symbol: String
    let title: String
    var detail = ""
    var verb = "Open"
    var preview: Preview
    var waiting = false
    var archived = false
    var on = false
    var score = 0.0
    var marks: [Int] = []
    let run: () -> Void
}

struct PaletteGroup: Identifiable {
    let id: String
    var rows: [PaletteRow]
}

enum PaletteScope: String, CaseIterable, Identifiable {
    case all = "All", sessions = "Sessions", notes = "Notes", commands = "Commands", actions = "Actions"
    var id: String { rawValue }
}

struct PaletteIndex {
    let store: Store
    let scope: PaletteScope
    let query: String
    var found: Found?
    var levels: [Effort] = []

    init(store: Store, scope: PaletteScope, typed: String, found: Found? = nil, levels: [Effort] = []) {
        let slash = typed.hasPrefix("/")
        self.store = store
        self.scope = slash ? .commands : scope
        query = String(slash ? typed.dropFirst() : typed[...]).trimmingCharacters(in: .whitespaces)
        self.found = found
        self.levels = levels
    }

    private var all: Bool { scope == .all }

    func groups() -> [PaletteGroup] {
        var out: [PaletteGroup] = []
        func add(_ name: String, _ rows: [PaletteRow], most: Int = 40) {
            if !rows.isEmpty { out.append(PaletteGroup(id: name, rows: Array(rows.prefix(most)))) }
        }
        if all || scope == .sessions {
            let waiting = Set(store.waiting.compactMap(\.id))
            add("Needs attention", ranked(store.waiting.map(attention)))
            let list = sessions(except: waiting)
            add(query.isEmpty ? "Recent" : "Sessions", list, most: all ? 6 : 60)
        }
        if scope == .notes || all && !query.isEmpty { add(query.isEmpty ? "Recent notes" : "Notes", notes(), most: all ? 5 : 30) }
        if scope == .commands || all && !query.isEmpty { add("Commands", ranked(commands()), most: all ? 5 : 60) }
        if all || scope == .actions {
            if query.isEmpty, all {
                add("Start", Array(start().prefix(3)))
            } else {
                let here = ranked(current())
                add(store.talking && store.current.id != nil ? "This session" : "Next message", here, most: all ? 6 : 60)
                add("Go to", ranked(start() + pages()), most: all ? 5 : 40)
                add("Appearance", ranked(looks()))
            }
        }
        if !query.isEmpty {
            let order = out.enumerated().sorted { a, b in
                let (left, right) = (a.element.rows[0].score, b.element.rows[0].score)
                return left == right ? a.offset < b.offset : left > right
            }
            out = order.map(\.element)
            if all { out.append(PaletteGroup(id: "Ask", rows: [ask()])) }
        }
        return out
    }

    private func ranked(_ rows: [PaletteRow]) -> [PaletteRow] {
        guard !query.isEmpty else { return rows }
        let hits: [PaletteRow] = rows.compactMap { row in
            var row = row
            if let match = Rank.match(query, row.title) {
                (row.score, row.marks) = (match.score, match.marks)
            } else if Rank.match(query, "\(row.title) \(row.detail)") != nil {
                row.score = 25
            } else {
                return nil
            }
            return row
        }
        return sorted(hits)
    }

    private func sorted(_ rows: [PaletteRow]) -> [PaletteRow] {
        rows.enumerated().sorted { $0.element.score == $1.element.score ? $0.offset < $1.offset : $0.element.score > $1.element.score }.map(\.element)
    }

    static func symbol(_ chat: Bool) -> String { chat ? "bubble.left" : "chevron.left.forwardslash.chevron.right" }

    private func attention(_ talk: Conversation) -> PaletteRow {
        PaletteRow(
            id: "wait-\(talk.key)", symbol: Self.symbol(talk.isChat), title: talk.title, detail: talk.questions.first?.title ?? "", verb: "Answer",
            preview: talk.id.map { .session($0) } ?? .about("bax is waiting for your answer here."), waiting: true
        ) { store.go(.talk(talk.key)) }
    }

    private func sessions(except busy: Set<String>) -> [PaletteRow] {
        let snippets = Dictionary((found?.sessions ?? []).map { ($0.id, $0.snippet) }) { first, _ in first }
        let rows: [PaletteRow] = store.sessions.compactMap { session in
            guard !busy.contains(session.id), !(query.isEmpty && session.archived) else { return nil }
            let match = Rank.match(query, session.title)
            let snippet = snippets[session.id] ?? ""
            guard match != nil || !snippet.isEmpty else { return nil }
            let room = !session.members.isEmpty
            let inside = match == nil
            return PaletteRow(
                id: session.id, symbol: room ? "bubble.left.and.bubble.right" : Self.symbol(session.chat), title: session.title,
                detail: inside ? snippet : room ? "Group chat" : GroupSheet.place(session), preview: .session(session.id),
                archived: session.archived, score: (match?.score ?? 30) - (session.archived ? 15 : 0), marks: match?.marks ?? []
            ) { store.open(session.id, finding: inside ? query : nil) }
        }
        return query.isEmpty ? rows : sorted(rows)
    }

    private func notes() -> [PaletteRow] {
        guard query.count > 1 else {
            return ranked((store.brain?.notes ?? []).map { note in
                PaletteRow(id: "note-\(note.path)", symbol: "note.text", title: note.title.replacing("_", with: " "), detail: note.folder, preview: .note(note.path)) {
                    store.openNote(note.path)
                }
            })
        }
        return sorted((found?.notes ?? []).map { note in
            let name = URL(fileURLWithPath: note.path).deletingPathExtension().lastPathComponent.replacing("_", with: " ")
            let match = Rank.match(query, name)
            return PaletteRow(
                id: "note-\(note.path)", symbol: "note.text", title: name, detail: note.snippet, preview: .note(note.path),
                score: match?.score ?? 28, marks: match?.marks ?? []
            ) { store.openNote(note.path) }
        })
    }

    private func commands() -> [PaletteRow] {
        store.commands.map { command in
            PaletteRow(
                id: "cmd-\(command.path)", symbol: "command", title: "/\(command.name)", detail: command.about, verb: "Use", preview: .command(command)
            ) { write("/\(command.name) ") }
        }
    }

    private func write(_ text: String) {
        if !store.talking { store.newTalk() }
        let talk = store.current
        talk.draft = talk.draft.isEmpty ? text : text.hasPrefix("/") ? text + talk.draft : "\(talk.draft)\n\(text)"
    }

    private func action(_ id: String, _ symbol: String, _ title: String, _ about: String, verb: String = "Open", on: Bool = false, run: @escaping () -> Void) -> PaletteRow {
        PaletteRow(id: id, symbol: symbol, title: title, verb: verb, preview: .about(about), on: on, run: run)
    }

    private func ask() -> PaletteRow {
        action("ask", "arrow.up.circle", "Ask bax “\(query)”", "Opens a new session with this text in the message field. Nothing is sent until you press Return there.", verb: "Write") {
            store.newTalk()
            write(query)
        }
    }

    private func start() -> [PaletteRow] {
        [
            action("new", "plus.bubble", store.chatMode ? "New chat" : "New session", "Starts from an empty page. What you already typed there stays.") { store.newTalk() },
            action("group", "bubble.left.and.bubble.right", "New group chat", "Puts several sessions in one room, where they can answer you and each other.") { store.gathering = GroupDraft() },
            action("folder", "folder", "Open a folder", "Picks the folder bax works in and starts a new session there.") {
                store.setChatMode(false)
                store.newTalk()
                store.chooseFolder()
            },
        ]
    }

    private func pages() -> [PaletteRow] {
        let pages: [(Route, String, String, String)] = [
            (.projects, "square.stack", "Projects", "Sessions that share instructions and files."),
            (.brain, "brain", "Brain", "Your notes, and the map of how they connect."),
            (.servers, "powerplug", "MCP servers", "Apps and services bax can use, such as Gmail or Roblox Studio."),
            (.tasks, "clock", "Scheduled", "Things bax does on its own at a set time."),
            (.artifacts, "paintbrush.pointed", "Creations", "Designs and slides made with bax."),
            (.commands, "command", "Skills and commands", "Your own shortcuts and instructions."),
            (.shelf, "shippingbox", "Model library", "Open models that run on this Mac."),
            (.archive, "archivebox", "Archive", "Sessions you put away. They stay searchable."),
        ]
        let tabs = SettingsTab.allCases.map { tab in
            action("set-\(tab.rawValue)", "gearshape", tab == .general ? "Settings" : "Settings, \(tab.title)", tab.note) {
                store.settingsTab = tab
                store.go(.settings)
            }
        }
        return pages.map { page in action("page-\(page.2)", page.1, page.2, page.3) { store.go(page.0) } } + tabs
    }

    private func looks() -> [PaletteRow] {
        Look.allCases.map { look in
            let about = look == .system ? "Follows the setting of your Mac." : "Keeps Bax \(look.rawValue) at any time of the day."
            return action("look-\(look.rawValue)", "circle.lefthalf.filled", "\(look.title) theme", about, verb: "Switch", on: store.look == look) { store.look = look }
        }
    }

    private func current() -> [PaletteRow] {
        let talk = store.current
        var rows: [PaletteRow] = []
        if store.talking, let id = talk.id {
            rows.append(action("find", "text.magnifyingglass", "Find in this conversation", "Marks every place where a word appears. The shortcut is ⌘F.", verb: "Find") { talk.finder.open() })
            let away = store.sessions.first { $0.id == id }?.archived == true
            rows.append(action("archive", "archivebox", away ? "Restore from the archive" : "Archive this session", away ? "Puts it back in the sidebar." : "Takes it out of the sidebar. You can restore it at any time.", verb: away ? "Restore" : "Archive") {
                store.archive([id], !away)
            })
            rows.append(action("pin", "pin", store.pins.contains(id) ? "Unpin this session" : "Pin this session", "Pinned sessions stay at the top of the sidebar.", verb: "Do it") { store.togglePin(id) })
            if !talk.isGroup, !talk.running {
                rows.append(action("compact", "arrow.down.right.and.arrow.up.left", "Compact this conversation", "Writes a summary and goes on from it, so long conversations cost less. The full version stays.", verb: "Compact") { store.compact(talk) })
            }
        }
        guard !talk.isGroup else { return rows }
        rows += Mode.allCases.map { mode in
            action("mode-\(mode.rawValue)", mode.symbol, "Permissions, \(mode.title)", mode.about + ".", verb: "Switch", on: talk.mode == mode) { store.setMode(mode, for: talk) }
        }
        rows += (levels.isEmpty ? [] : [.auto] + levels).map { level in
            action("effort-\(level.rawValue)", "gauge.with.dots.needle.50percent", "Effort, \(level.title)", level.about + ".", verb: "Switch", on: talk.effort == level.rawValue) {
                store.setEffort(level.rawValue, for: talk)
            }
        }
        if !query.isEmpty || scope == .actions {
            rows += store.models.flatMap { list in
                list.models.map { name in
                    let full = "\(list.provider)/\(name)"
                    let source = store.providers.first { $0.name == list.provider }?.about ?? list.provider
                    return PaletteRow(
                        id: "model-\(full)", symbol: "cpu", title: ModelName.short(full), detail: source, verb: "Switch",
                        preview: .about("Answers from the next message on. Comes from \(source)."), on: talk.model == full
                    ) { store.setModel(full, for: talk) }
                }
            }
        }
        return rows
    }
}
