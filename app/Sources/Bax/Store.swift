import AppKit
import Observation
import SwiftUI

@Observable
final class Item: Identifiable {
    enum Kind: Equatable {
        case user, text, tool, files, info, error, meeting, crew, said
    }

    let id = UUID()
    let kind: Kind
    var text = ""
    var entry: Entry?
    var files: [FileChange] = []
    var undoable = false
    var finished: Date?
    var peer: Peer?
    var pictures: [String] = []
    var meeting: Meeting?
    var crew: Crew?
    var at: Int?
    var retry = false
    @ObservationIgnored var arriving = false

    init(_ kind: Kind, text: String = "") {
        self.kind = kind
        self.text = text
    }

    init(_ entry: Entry) {
        switch entry.kind {
        case "user": kind = .user
        case "said": kind = .said
        case "tool": kind = entry.members == nil ? .tool : .crew
        default: kind = .text
        }
        text = entry.text ?? ""
        at = kind == .user ? entry.at : nil
        self.entry = kind == .tool ? entry : nil
        peer = kind == .user || kind == .said ? entry.peer : nil
        if kind == .crew, let members = entry.members {
            crew = Crew(id: "", title: entry.summary ?? "", members, live: false)
        }
        pictures = kind == .user ? entry.images ?? [] : []
    }

    init(_ crew: Crew) {
        kind = .crew
        self.crew = crew
    }

    init(said text: String, by peer: Peer) {
        kind = .said
        self.text = text
        self.peer = peer
        arriving = true
    }

    init(_ meeting: Meeting) {
        kind = .meeting
        self.meeting = meeting
    }

    static func list(_ entries: [Entry]) -> [Item] {
        var items: [Item] = []
        for entry in entries {
            guard entry.kind == "tool", let peer = entry.peer else {
                items.append(Item(entry))
                continue
            }
            let meeting = meeting(with: peer, in: &items)
            meeting.say(entry.text ?? "", mine: true)
            meeting.say(entry.output ?? "", mine: false, failed: entry.ok == false)
            meeting.settle()
        }
        return items
    }

    static func meeting(with peer: Peer, in items: inout [Item]) -> Meeting {
        if let last = items.last?.meeting, last.peer.id == peer.id { return last }
        let meeting = Meeting(peer)
        items.append(Item(meeting))
        return meeting
    }
}

struct LiveCode: Equatable {
    let name: String
    let target: String
    let count: Int
    let lines: [DiffLine]
}

struct Question: Identifiable, Equatable {
    let id: Int
    let title: String
    let always: String?
    let lines: [DiffLine]
    var form: KeyForm?
}

@Observable
final class Conversation: Identifiable {
    let key = UUID()
    var id: String?
    var title = ""
    var cwd: String
    var isChat: Bool
    var items: [Item] = []
    var running = false
    var status = ""
    var started = Date.now
    var thinking = ""
    var live: LiveCode?
    var questions: [Question] = []
    var queued: [Outgoing] = []
    var changed: [FileChange] = []
    var model: String?
    var effort: String
    var mode: Mode
    var used = 0
    var guess = false
    @ObservationIgnored var sent: Outgoing?
    var draft = ""
    var pictures: [Picture] = []
    var loaded = false
    var updated = 0
    var unread = false
    var browser: Browser?
    var side: Side? { didSet { if let side { noteTab(side) } } }
    var tabs: [PaneTab] = []
    var lastTab: String?
    var guided: Browser?
    var wideSide = false
    var canvas: Canvas?
    var desk: Desk?
    var review: Review?
    var aside: Aside?
    var hint: String?
    var shells: [Shell] = []
    var shell: Shell?
    var snippets: [Snippet] = []
    var project: String?
    var worktree = false
    var making: Making?
    var haunt = false
    var launches = 0
    var research = false
    var members: [Peer] = []
    var speaker: Peer?
    var speakerWaits = false
    var textOpen = false
    let finder = Finder()
    @ObservationIgnored var compacting = false
    @ObservationIgnored var quick = false

    init(cwd: String, isChat: Bool, model: String?, effort: String, mode: Mode) {
        self.cwd = cwd
        self.isChat = isChat
        self.model = model
        self.effort = effort
        self.mode = mode
    }

    var outgoing: Outgoing {
        Outgoing(text: draft.trimmingCharacters(in: .whitespacesAndNewlines), pictures: pictures, research: research, making: making, snippets: snippets)
    }

    var isGroup: Bool { !members.isEmpty }

    func short(_ path: String) -> String { path.hasPrefix(cwd + "/") ? String(path.dropFirst(cwd.count + 1)) : path }

    func scarf(_ id: String) -> Scarf {
        members.firstIndex { $0.id == id }.map(Scarf.helper) ?? .session(id)
    }

    func takeBack() {
        draft = (queued.map(\.text) + [draft]).filter { !$0.isEmpty }.joined(separator: "\n")
        pictures = queued.flatMap(\.pictures) + pictures
        snippets = queued.flatMap(\.snippets) + snippets
        research = research || queued.contains { $0.research }
        queued = []
    }
}

enum Side: Equatable {
    case browser, canvas, shell, files, changes, aside
}

enum Route: Hashable {
    case home
    case talk(UUID)
    case artifacts
    case projects
    case tasks
    case project(String)
    case brain
    case commands
    case servers
    case archive
    case shelf
    case model(String)
    case settings
}

enum Look: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct FolderGroup: Identifiable, Equatable {
    let id: String
    let name: String
    let sessions: [Summary]
}

@Observable
final class Store {
    private(set) var route: Route = .home
    private(set) var back: [Route] = []
    private(set) var forward: [Route] = []
    var ready = false
    var failure: String?
    var notice: String?
    var freeAsk: FreeAsk?
    var postponed: Set<Int> = []
    var hello: Hello?
    var providers: [Provider] = []
    var sessions: [Summary] = [] { didSet { regroup() } }
    private(set) var pinned: [Summary] = []
    private(set) var groups: [FolderGroup] = []
    private(set) var chats: [Summary] = []
    private(set) var rooms: [Summary] = []
    var gathering: GroupDraft?
    private(set) var folders: [String] = []
    private(set) var talks: [UUID: Conversation] = [:]
    fileprivate(set) var byID: [String: Conversation] = [:]
    var fresh: Conversation
    var models: [ModelList] = []
    var loadingModels = false
    var place: Place?
    var skills: [Skill] = []
    var projects: [Project] = []
    var chores: [Chore] = []
    var brain: BrainInfo?
    var note: NoteText?
    let graph = GraphModel()
    let notifier = Notifier()
    var commands: [CustomCommand] = []
    var artifacts: [Artifact] = []
    @ObservationIgnored var canvases: [String: Canvas] = [:]
    var servers: [McpServer] = []
    var serverStatus: [String: McpStatus] = [:]
    var checkingServers = false
    var connectors = ConnectorList(list: [])
    var connecting: [String: String] = [:]
    var signingIn: Set<String> = []
    var searching = false
    var focus = 0
    var chatMode: Bool { didSet { UserDefaults.standard.set(chatMode, forKey: "chatMode"); regroup() } }
    var windowShown = true { didSet { if windowShown { catchUp() } } }
    @ObservationIgnored private var held: [Event] = []
    @ObservationIgnored private var holding: Task<Void, Never>?
    var showSidebar: Bool { didSet { UserDefaults.standard.set(showSidebar, forKey: "sidebar") } }
    var showPanel: Bool { didSet { UserDefaults.standard.set(showPanel, forKey: "panel") } }
    var browserWidth: Double { didSet { UserDefaults.standard.set(browserWidth, forKey: "browserWidth") } }
    var asideWidth: Double { didSet { UserDefaults.standard.set(asideWidth, forKey: "asideWidth") } }
    var deskWidth: Double { didSet { UserDefaults.standard.set(deskWidth, forKey: "deskWidth") } }
    var canvasWidth: Double { didSet { UserDefaults.standard.set(canvasWidth, forKey: "canvasWidth") } }
    var look: Look { didSet { UserDefaults.standard.set(look.rawValue, forKey: "look"); LookChange.run(applyLook) } }
    var pins: [String] { didSet { UserDefaults.standard.set(pins, forKey: "pins"); regroup() } }
    var collapsed: Set<String> { didSet { UserDefaults.standard.set(Array(collapsed), forKey: "collapsed") } }

    var settingsTab = SettingsTab.general
    private(set) var tour: Tour?
    var reaction: Reaction?
    let quick = Quick()
    let perch = MenuPerch()
    let updates = Updates()
    let voice = Voice()
    let computer = Computer()
    @ObservationIgnored var reopen: () -> Void = {}

    @ObservationIgnored let engine = Engine()
    @ObservationIgnored private var tapped: String?
    @ObservationIgnored private var orphans: [String: [Event]] = [:]
    @ObservationIgnored private var noticeTask: Task<Void, Never>?

    init() {
        let saved = UserDefaults.standard
        chatMode = saved.bool(forKey: "chatMode")
        showSidebar = saved.object(forKey: "sidebar") as? Bool ?? true
        showPanel = saved.object(forKey: "panel") as? Bool ?? true
        browserWidth = saved.object(forKey: "browserWidth") as? Double ?? 560
        canvasWidth = saved.object(forKey: "canvasWidth") as? Double ?? 820
        asideWidth = saved.object(forKey: "asideWidth") as? Double ?? 400
        deskWidth = saved.object(forKey: "deskWidth") as? Double ?? 620
        look = Look(rawValue: saved.string(forKey: "look") ?? "") ?? .system
        pins = saved.stringArray(forKey: "pins") ?? []
        collapsed = Set(saved.stringArray(forKey: "collapsed") ?? [])
        fresh = Conversation(cwd: "", isChat: saved.bool(forKey: "chatMode"), model: nil, effort: "auto", mode: .ask)
        if !saved.bool(forKey: "welcomed") { tour = Tour() }
        notifier.open = { [weak self] in self?.openFromAlert($0) }
        quick.store = self
        perch.store = self
        voice.store = self
        computer.store = self
    }

    func startTour() {
        voice.end()
        searching = false
        LookChange.run(always: true) { tour = Tour() }
    }

    func endTour(_ target: Route? = nil) {
        UserDefaults.standard.set(true, forKey: "welcomed")
        LookChange.run(always: true) {
            tour = nil
            if let target { go(target) }
        }
        focus += 1
    }

    func showModels() {
        guard tour == nil else { return }
        settingsTab = .models
        go(.settings)
    }

    func showWindow() {
        NSApp.activate()
        reopen()
    }

    private func onQuick(_ talk: Conversation) -> Bool { quick.shown && quick.talk === talk }

    var inProjects: Bool {
        switch route {
        case .projects, .project: true
        default: false
        }
    }

    var talking: Bool {
        switch route {
        case .home, .talk: true
        default: false
        }
    }

    var current: Conversation {
        if case .talk(let key) = route, let talk = talks[key] { return talk }
        return fresh
    }

    var busy: Set<String> { Set(byID.filter { $0.value.running }.keys) }

    var waiting: [Conversation] {
        talks.values.filter { !$0.questions.isEmpty }.sorted { $0.started < $1.started }
    }

    var keyAsk: KeyAsk? {
        for talk in [current, partner(of: current)].compactMap(\.self) {
            for question in talk.questions where !postponed.contains(question.id) {
                if let form = question.form { return KeyAsk(question: question, form: form, talk: talk) }
            }
        }
        return nil
    }

    func postpone(_ ask: KeyAsk) { postponed.insert(ask.id) }

    func show(_ talk: Conversation) {
        showWindow()
        go(.talk(talk.key))
    }

    func resume(_ question: Question) { postponed.remove(question.id) }

    func give(_ values: [String: String], ignore: Bool, to ask: KeyAsk) async throws {
        try await engine.run("secret", ["ask": ask.id, "values": values, "ignore": ignore])
        ask.talk.questions.removeAll { $0.id == ask.id }
        if let id = ask.talk.id { notifier.clear(id) }
    }

    var limit: Int { max(hello?.compactAt ?? 150_000, 1) }

    var userName: String {
        NSFullUserName().split(separator: " ").first.map(String.init) ?? NSUserName()
    }

    func applyLook() {
        switch look {
        case .system: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    func start() async {
        applyLook()
        engine.onEvent = { [weak self] in self?.handle($0) }
        engine.onClose = { [weak self] in self?.closed() }
        perch.arrange()
        quick.arm()
        await connect()
        updates.watch()
    }

    func connect() async {
        failure = nil
        do {
            try await engine.start()
            let hello: Hello = try await engine.call("hello")
            self.hello = hello
            updates.current = hello.version
            providers = hello.providers
            await refreshSessions()
            fresh = blank()
            ready = true
            if let tapped { open(tapped) }
            tapped = nil
            async let brain: Void = refreshBrain()
            async let servers: Void = refreshServers()
            async let models: Void = refreshModels()
            async let place: Void = refreshPlace()
            async let commands: Void = refreshCommands()
            async let artifacts: Void = refreshArtifacts()
            async let library: Void = refreshSkills()
            async let folders: Void = refreshProjects()
            async let tasks: Void = refreshChores()
            async let shelf: Void = refreshShelf()
            _ = await (shelf, brain, servers, models, place, commands, artifacts, library, folders, tasks)
        } catch {
            failure = error.localizedDescription
        }
    }

    func quit() async {
        voice.end()
        for canvas in canvases.values { await canvas.flush() }
        for talk in [fresh] + talks.values { talk.shells.forEach { $0.stop() } }
        engine.stop()
    }

    private func closed() {
        guard ready else { return }
        ready = false
        failure = "The bax engine stopped. Your conversations are saved."
        for talk in talks.values {
            talk.running = false
            talk.questions = []
            talk.live = nil
            computer.end(talk)
        }
        voice.end()
    }

    func tell(_ text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { notice = nil }
        }
    }

    func attempt(_ work: () async throws -> Void) async {
        do {
            try await work()
        } catch {
            tell(error.localizedDescription)
        }
    }

    func go(_ target: Route) {
        guard target != route else { return }
        back.append(route)
        forward = []
        show(target)
    }

    func goBack() {
        guard let last = back.popLast() else { return }
        forward.append(route)
        show(last)
    }

    func goForward() {
        guard let next = forward.popLast() else { return }
        back.append(route)
        show(next)
    }

    private func show(_ target: Route) {
        route = target
        if let spoken = voice.talk, current !== spoken { voice.end() }
        if case .talk(let key) = target, let talk = talks[key] {
            if tour != nil {
                UserDefaults.standard.set(true, forKey: "welcomed")
                tour = nil
            }
            talk.unread = false
            seen()
            if !talk.isGroup, talk.isChat != chatMode { chatMode = talk.isChat }
        }
        focus += 1
        Task { await refreshPlace() }
    }

    func openFromAlert(_ id: String) {
        if id == "scheduled" { return go(.tasks) }
        if ready { open(id) } else { tapped = id }
    }

    func seen() {
        guard NSApp.isActive, NSApp.keyWindow != nil else { return }
        if let id = current.id { notifier.clear(id) }
        if let id = partner(of: current)?.id { notifier.clear(id) }
    }

    private func watching(_ talk: Conversation) -> Bool {
        if onQuick(talk) || voice.talk === talk && NSApp.isActive { return true }
        guard NSApp.isActive, NSApp.keyWindow != nil else { return false }
        return current === talk || partner(of: current) === talk
    }

    private func alertDone(_ talk: Conversation, _ event: Event) {
        guard let id = talk.id, !watching(talk), !talk.compacting, event.stopped != true, talk.queued.isEmpty else { return }
        let from = talk.items.lastIndex { $0.kind == .user } ?? 0
        guard talk.items.indices.contains(from), talk.items[from].peer == nil else { return }
        let reply = talk.items[from...].last { $0.kind == .text || $0.kind == .said }.map { Notifier.plain($0.text) } ?? ""
        let body = event.error.map { "Stopped with an error: \($0)" } ?? (reply.isEmpty ? "Finished" : reply)
        notifier.send(Alert(kind: .done, session: id, title: talk.title, body: body))
    }

    private func alertApproval(_ talk: Conversation, _ question: Question) {
        guard let id = talk.id, !watching(talk) else { return }
        let detail = question.lines.first.map { ": \($0.t.trimmingCharacters(in: .whitespaces).prefix(160))" } ?? ""
        notifier.send(Alert(kind: .approval, session: id, title: "\(talk.title) needs \(question.form == nil ? "your OK" : "a key")", body: question.title + detail))
    }

    private func blank() -> Conversation {
        let saved = UserDefaults.standard.string(forKey: "folder")
        let exists = saved.map { FileManager.default.fileExists(atPath: $0) } ?? false
        let folder = exists ? saved : folders.first
        return Conversation(
            cwd: folder ?? NSHomeDirectory(),
            isChat: chatMode,
            model: hello?.model,
            effort: hello?.effort ?? "auto",
            mode: Mode(rawValue: hello?.mode ?? "") ?? .ask
        )
    }

    func newTalk() {
        let (draft, pictures) = (fresh.draft, fresh.pictures)
        fresh = blank()
        fresh.draft = draft
        fresh.pictures = pictures
        go(.home)
        focus += 1
    }

    func setChatMode(_ on: Bool) {
        guard chatMode != on else { return }
        chatMode = on
        newTalk()
    }

    func setFolder(_ path: String) {
        fresh.cwd = path
        UserDefaults.standard.set(path, forKey: "folder")
        Task { await refreshPlace() }
    }

    @discardableResult
    func chooseFolder() -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        panel.message = "Choose the folder bax should work in"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        setFolder(url.path)
        return true
    }

    func open(_ id: String, finding query: String? = nil) {
        defer { if let query { byID[id]?.finder.jump(to: query) } }
        if let talk = byID[id] {
            go(.talk(talk.key))
            let newer = sessions.first { $0.id == id }.map { $0.updated > talk.updated } ?? false
            if !talk.loaded || (newer && !talk.running) { load(talk) }
            return
        }
        guard let summary = sessions.first(where: { $0.id == id }) else { return }
        let talk = Conversation(
            cwd: summary.cwd,
            isChat: summary.chat,
            model: summary.model.isEmpty ? hello?.model : summary.model,
            effort: hello?.effort ?? "auto",
            mode: Mode(rawValue: hello?.mode ?? "") ?? .ask
        )
        talk.id = id
        talk.title = summary.title
        talk.project = summary.project
        talk.members = summary.members.map { member in
            Peer(id: member, title: sessions.first { $0.id == member }?.title ?? "")
        }
        adopt(talk, id: id)
        go(.talk(talk.key))
        load(talk)
    }

    private func load(_ talk: Conversation) {
        guard let id = talk.id else { return }
        Task {
            await attempt {
                let history: History = try await engine.call("open", ["session": id])
                guard !talk.running else { return }
                talk.items = Item.list(history.items)
                talk.title = history.title
                talk.members = history.members
                talk.updated = history.updated
                talk.used = history.used ?? 0
                talk.guess = history.guess ?? false
                talk.changed = history.changed ?? []
                talk.loaded = true
            }
        }
    }

    private func adopt(_ talk: Conversation, id: String) {
        talk.id = id
        talks[talk.key] = talk
        byID[id] = talk
        orphans.removeValue(forKey: id)?.forEach(handle)
    }

    func send(_ talk: Conversation) {
        var message = talk.outgoing
        guard !message.isEmpty else { return }
        guard talk.isGroup || talk.model != nil else {
            showModels()
            tell("Connect a model first")
            return
        }
        talk.draft = ""
        if message.text == "/compact" { return compact(talk) }
        if message.text == "/new" { return newTalk() }
        if !talk.isGroup, let question = message.text.wholeMatch(of: #//btw(?:\s+([\s\S]*))?/#) {
            return ask(question.1.map(String.init) ?? "", aside: talk)
        }
        if !talk.isGroup, let question = message.text.wholeMatch(of: #//research(?:\s+([\s\S]*))?/#) {
            guard setResearch(true, for: talk) else { return }
            message.text = question.1.map(String.init) ?? ""
            message.research = true
            if message.isEmpty { return }
        }
        if !talk.isGroup, let start = message.text.wholeMatch(of: #//(design|slides)(?:\s+([\s\S]*))?/#) {
            message.making = Making(rawValue: String(start.1))
            message.text = start.2.map(String.init) ?? ""
            if message.isEmpty {
                talk.making = message.making
                return
            }
        }
        talk.pictures = []
        talk.snippets = []
        talk.research = false
        talk.making = nil
        _ = post(message, to: talk)
    }

    func post(_ message: Outgoing, to talk: Conversation) -> Bool {
        guard talk.isGroup || talk.model != nil else {
            if talk.quick { showWindow() }
            showModels()
            tell("Connect a model first")
            return false
        }
        if talk.running {
            talk.queued.append(message)
        } else {
            deliver(message, to: talk)
        }
        return true
    }

    @discardableResult
    func setResearch(_ on: Bool, for talk: Conversation) -> Bool {
        if on, hello?.web == false {
            tell("Deep research needs an API key for Anthropic, OpenAI or Gemini")
            return false
        }
        talk.research = on
        focus += 1
        return true
    }

    func gather(_ ids: [String], session: String?) async {
        await attempt {
            var params: [String: Any] = ["members": ids]
            if let session { params["session"] = session }
            let made: Gathered = try await engine.call("group", params)
            await refreshSessions()
            gathering = nil
            if let talk = byID[made.session] {
                talk.members = made.members
                talk.title = sessions.first { $0.id == made.session }?.title ?? talk.title
            }
            open(made.session)
        }
    }

    func join(_ id: String, _ other: String) {
        guard id != other, let target = sessions.first(where: { $0.id == other }) else { return }
        guard sessions.first(where: { $0.id == id })?.members.isEmpty == true else { return }
        if target.members.isEmpty {
            gathering = GroupDraft(chosen: [other, id])
        } else if !target.members.contains(id) {
            gathering = GroupDraft(session: other, chosen: target.members + [id])
        }
    }

    func add(_ files: [URL], to talk: Conversation) {
        guard !files.isEmpty else { return }
        let paths = attach(files, to: talk).map(\.path).joined(separator: " ")
        if !paths.isEmpty {
            let gap = talk.draft.isEmpty || talk.draft.hasSuffix(" ") ? "" : " "
            talk.draft += "\(gap)\(paths) "
        }
        focus += 1
    }

    func attach(_ files: [URL], to talk: Conversation) -> [URL] {
        files.filter { file in
            guard let picture = Picture(file: file) else { return true }
            attach(picture, to: talk)
            return false
        }
    }

    func attach(_ data: Data, to talk: Conversation) {
        guard let picture = Picture(data: data) else { return tell("This picture cannot be read") }
        attach(picture, to: talk)
    }

    private func attach(_ picture: Picture, to talk: Conversation) {
        guard talk.pictures.count < Picture.limit else {
            picture.discard()
            return tell("A message can have up to \(Picture.limit) pictures")
        }
        talk.pictures.append(picture)
    }

    private func deliver(_ message: Outgoing, to talk: Conversation) {
        let item = Item(.user, text: message.text)
        item.pictures = message.pictures.map(\.path)
        talk.items.append(item)
        talk.sent = message
        begin(talk)
        if talk.title.isEmpty { talk.title = String(message.label.prefix(70)) }
        notifier.ask()
        talk.loaded = true
        if talks[talk.key] == nil {
            talks[talk.key] = talk
            if !talk.quick {
                fresh = blank()
                if route == .home || inProjects { go(.talk(talk.key)) }
            }
        }
        if talk.haunt, !talk.isChat, !message.research {
            Task {
                try? await Task.sleep(for: .milliseconds(200))
                talk.launches += 1
            }
        }
        var params: [String: Any] = [
            "text": message.text, "images": message.pictures.map(\.params), "cwd": talk.cwd, "chat": talk.isChat,
            "model": talk.model ?? "", "effort": talk.effort, "mode": talk.mode.rawValue,
            "way": message.research ? "research" : talk.haunt && !talk.isChat ? "haunt" : "",
        ]
        if let id = talk.id { params["session"] = id } else if let project = talk.project { params["project"] = project }
        if talk.id == nil, !talk.isChat, talk.worktree, place?.branch != nil { params["worktree"] = true }
        let canvas = talk.side == .canvas ? talk.canvas : nil
        var notes = [message.making?.context ?? "", message.context] + message.snippets.map(\.note)
        Task {
            do {
                if let canvas {
                    if message.context.isEmpty { notes.append(await canvas.pickedNote) }
                    await canvas.flush()
                    params["artifact"] = canvas.id
                }
                params["context"] = notes.filter { !$0.isEmpty }.joined(separator: "\n\n")
                let started: Started = try await engine.call("send", params)
                if let kept = started.images, kept.count == message.pictures.count {
                    item.pictures = kept
                    message.pictures.forEach { $0.discard() }
                }
                if talk.id == nil {
                    if talk.cwd != started.cwd, !talk.isChat { talk.cwd = started.cwd }
                    adopt(talk, id: started.session)
                    await refreshSessions()
                    if current === talk { await refreshPlace() }
                }
            } catch {
                talk.running = false
                let item = Item(.error, text: error.localizedDescription)
                item.retry = true
                talk.items.append(item)
            }
        }
    }

    func retry(_ error: Item, in talk: Conversation) {
        guard !talk.running, let failed = talk.items.lastIndex(where: { $0.id == error.id }),
              let asked = talk.items[..<failed].lastIndex(where: { $0.kind == .user }) else { return }
        let item = talk.items[asked]
        guard item.peer == nil, talk.items[(asked + 1) ..< failed].allSatisfy({ $0.kind == .error }) else {
            talk.items.removeAll { $0.id == error.id }
            return deliver(Outgoing(text: "Continue"), to: talk)
        }
        var message = talk.sent ?? Outgoing(text: item.text)
        message.text = item.text
        Task {
            await attempt {
                message.pictures = item.pictures.compactMap { Picture(file: URL(fileURLWithPath: $0)) }
                do {
                    if let id = talk.id, let at = item.at { try await engine.run("rewind", ["session": id, "at": at, "files": false]) }
                } catch {
                    message.pictures.forEach { $0.discard() }
                    throw error
                }
                guard !talk.running, let from = talk.items.firstIndex(where: { $0.id == item.id }) else { return }
                talk.items.removeSubrange(from...)
                deliver(message, to: talk)
            }
        }
    }

    private func begin(_ talk: Conversation) {
        talk.running = true
        talk.hint = nil
        talk.status = "Thinking"
        talk.started = .now
        talk.thinking = ""
        talk.textOpen = false
        talk.speaker = nil
        for item in talk.items where item.undoable { item.undoable = false }
    }

    func compact(_ talk: Conversation) {
        guard let id = talk.id, let model = talk.model, !talk.running else { return }
        begin(talk)
        talk.compacting = true
        talk.status = "Compacting"
        Task {
            do {
                try await engine.run("compact", ["session": id, "model": model])
            } catch {
                talk.running = false
                talk.compacting = false
                tell(error.localizedDescription)
            }
        }
    }

    func stop(_ talk: Conversation) {
        guard let id = talk.id, talk.running else { return }
        if !talk.queued.isEmpty { talk.takeBack() }
        Task { try? await engine.run("stop", ["session": id]) }
    }

    func answer(_ question: Question, in talk: Conversation, _ decision: String, note: String = "") {
        talk.questions.removeAll { $0.id == question.id }
        if let id = talk.id { notifier.clear(id) }
        Task {
            await attempt {
                if question.form != nil {
                    return try await engine.run("secret", ["ask": question.id, "skip": true, "note": note])
                }
                try await engine.run("approve", ["approval": question.id, "decision": decision, "note": note])
            }
        }
    }

    func setMode(_ mode: Mode, for talk: Conversation) {
        talk.mode = mode
        if let id = talk.id {
            Task { try? await engine.run("mode", ["session": id, "mode": mode.rawValue]) }
        }
    }

    func setModel(_ model: String, for talk: Conversation) {
        if let provider = providers.first(where: { model.hasPrefix("\($0.name)/") }), provider.extra, FreeAsk.needed(for: provider) {
            freeAsk = FreeAsk(provider: provider) { [weak self] in self?.setModel(model, for: talk) }
            return
        }
        talk.model = model
        if talk !== fresh { fresh.model = model }
        configure(["model": model])
    }

    func levels(for model: String?) async -> [Effort] {
        guard let model, let names: [String] = try? await engine.call("efforts", ["model": model]) else { return [] }
        return names.compactMap(Effort.init)
    }

    func setEffort(_ effort: String, for talk: Conversation) {
        talk.effort = effort
        if talk !== fresh { fresh.effort = effort }
        configure(["effort": effort])
    }

    func configure(_ values: [String: Any]) {
        Task {
            await attempt {
                let hello: Hello = try await engine.call("configure", values)
                self.hello = hello
                providers = hello.providers
            }
        }
    }

    func undo(_ item: Item, in talk: Conversation) {
        guard let id = talk.id else { return }
        Task {
            await attempt {
                talk.changed = try await engine.call("undo", ["session": id])
                item.undoable = false
                talk.items.append(Item(.info, text: "Undid the last changes"))
                await refreshPlace()
            }
        }
    }

    func changes(of talk: Conversation) async -> [FileChange] {
        guard let id = talk.id else { return [] }
        return (try? await engine.call("changes", ["session": id])) ?? []
    }

    func rename(_ id: String, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        byID[id]?.title = title
        if let at = sessions.firstIndex(where: { $0.id == id }) { sessions[at].title = title }
        Task { await attempt { try await engine.run("rename", ["session": id, "title": title]) } }
    }

    func togglePin(_ id: String) {
        if pins.contains(id) { pins.removeAll { $0 == id } } else { pins.append(id) }
    }

    func archive(_ ids: [String], _ on: Bool) {
        guard !ids.isEmpty else { return }
        for at in sessions.indices where ids.contains(sessions[at].id) { sessions[at].archived = on }
        if on {
            pins.removeAll { ids.contains($0) }
            if case .talk(let key) = route, let id = talks[key]?.id, ids.contains(id) { newTalk() }
        }
        let many = "\(ids.count) sessions"
        tell(on ? "\(ids.count == 1 ? "Archived" : "Archived \(many)"). Open More, then Archive, to bring \(ids.count == 1 ? "it" : "them") back." : "\(ids.count == 1 ? "Restored" : "Restored \(many)")")
        Task {
            await attempt { try await engine.run("archive", ["sessions": ids, "on": on]) }
            await refreshSessions()
        }
    }

    func trash(_ id: String) {
        Task {
            await attempt {
                let moved: Moved = try await engine.call("forget", ["session": id])
                try FileManager.default.trashItem(at: URL(fileURLWithPath: moved.path), resultingItemURL: nil)
                for picture in moved.pictures {
                    try? FileManager.default.trashItem(at: URL(fileURLWithPath: picture), resultingItemURL: nil)
                }
                byID[id]?.browsers.forEach { $0.stop() }
                byID[id]?.shells.forEach { shell in
                    shell.stop()
                    PaneWindow.close("shell-\(shell.id)")
                }
                if let talk = byID.removeValue(forKey: id) {
                    let target = Route.talk(talk.key)
                    back.removeAll { $0 == target }
                    forward.removeAll { $0 == target }
                    if route == target { show(.home) }
                    talks[talk.key] = nil
                }
                pins.removeAll { $0 == id }
                var note = "Moved to the Trash"
                if let tree = moved.worktree {
                    if moved.free == true {
                        try FileManager.default.trashItem(at: URL(fileURLWithPath: tree.path), resultingItemURL: nil)
                        let merged: Bool = try await engine.call("worktree_end", ["root": tree.root, "branch": tree.branch])
                        if !merged { note = "Moved to the Trash. Its commits stay on the branch \(tree.branch)" }
                    } else {
                        note = "Moved to the Trash. Its worktree has unsaved work or is in use, so it stays in \((tree.path as NSString).abbreviatingWithTildeInPath)"
                    }
                }
                await refreshSessions()
                tell(note)
            }
        }
    }

    func refreshSessions() async {
        if let list: [Summary] = try? await engine.call("sessions") { sessions = list }
    }

    func refreshPlace() async {
        let talk = current
        guard !talk.isChat, !talk.cwd.isEmpty else {
            place = nil
            return
        }
        let found: Place? = try? await engine.call("place", ["cwd": talk.cwd])
        if current === talk { place = found }
        if let list: [CustomCommand] = try? await engine.call("commands", ["cwd": talk.cwd]) { commands = list }
        await refreshSkills()
    }

    func refreshBrain() async {
        do {
            brain = try await engine.call("brain")
        } catch {
            brain = nil
            tell(error.localizedDescription)
        }
    }

    func refreshGraph() async {
        do {
            graph.show(try await engine.call("brain_graph"))
        } catch is CancellationError {
        } catch {
            graph.fail(error.localizedDescription)
        }
    }

    func connectBrain(_ path: String?) async {
        await attempt {
            if let path {
                brain = try await engine.call("brain_connect", ["path": path])
            } else {
                brain = try await engine.call("brain_local")
            }
            note = nil
        }
    }

    @discardableResult
    func pickBrain() async -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Connect"
        panel.message = "Choose an Obsidian vault or any folder of Markdown notes"
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        await connectBrain(url.path)
        return brain?.own == false
    }

    func openNote(_ name: String) {
        go(.brain)
        Task { await attempt { note = try await engine.call("brain_read", ["path": name]) } }
    }

    func refreshServers() async {
        if let list: [McpServer] = try? await engine.call("mcp") { servers = list }
    }

    func loadConnectors() async {
        if connectors.list.isEmpty, let list: ConnectorList = try? await engine.call("connectors") { connectors = list }
    }

    func checkServers() async {
        guard servers.contains(where: \.enabled) else { return }
        checkingServers = true
        let found: [McpStatus]? = try? await engine.call("mcp_check", ["cwd": current.isChat ? "" : current.cwd])
        if let found { serverStatus = Dictionary(found.map { ($0.name, $0) }) { _, last in last } }
        checkingServers = false
    }

    func watchStudio() async {
        var was = false
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(4))
            let runs = !NSRunningApplication.runningApplications(withBundleIdentifier: "com.Roblox.RobloxStudio").isEmpty
            if runs || was, !Task.isCancelled, servers.contains(where: { $0.auto == true && $0.enabled }) { await checkServers() }
            was = runs
        }
    }

    func changeServer(_ method: String, _ params: [String: Any]) async throws {
        servers = try await engine.call(method, params)
    }

    func connect(_ name: String, _ answers: [String: Any] = [:]) async throws -> String? {
        signingIn.insert(name)
        defer {
            signingIn.remove(name)
            connecting[name] = nil
        }
        let result: ConnectResult = try await engine.call("mcp_connect", answers.merging(["name": name]) { $1 })
        guard result.needs == nil else { return result.needs }
        await refreshServers()
        NSApp.activate()
        Task { await checkServers() }
        return nil
    }

    func cancelConnect(_ name: String) {
        Task { let _: Nothing? = try? await engine.call("mcp_cancel", ["name": name]) }
    }

    func forgetGoogle() {
        Task {
            await attempt {
                let _: Nothing? = try await engine.call("google_forget")
                tell("Google setup removed. The next Google service asks for it again")
            }
        }
    }

    func refreshModels() async {
        loadingModels = true
        if let list: [ModelList] = try? await engine.call("models") { models = list }
        loadingModels = false
    }

    func refreshProviders() async {
        if let hello: Hello = try? await engine.call("hello") {
            self.hello = hello
            providers = hello.providers
            if fresh.model == nil { fresh.model = hello.model }
        }
        await refreshModels()
    }

    func changeProvider(_ method: String, _ params: [String: Any]) async throws {
        providers = try await engine.call(method, params)
        let hello: Hello = try await engine.call("hello")
        self.hello = hello
        if fresh.model == nil { fresh.model = hello.model }
        await refreshModels()
    }

    func saveCommand(name: String, about: String, body: String, path: String?) async throws {
        var params: [String: Any] = ["name": name, "about": about, "body": body]
        if let path { params["path"] = path }
        try await engine.run("command_save", params)
        await refreshPlace()
        await refreshCommands()
    }

    func refreshCommands() async {
        let cwd = current.isChat ? "" : current.cwd
        if let list: [CustomCommand] = try? await engine.call("commands", ["cwd": cwd]) { commands = list }
    }

    func trashFile(_ path: String) async {
        await attempt {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
            await refreshCommands()
        }
    }

    func migrate() async -> [String] {
        do {
            return try await engine.call("migrate", ["cwd": current.isChat ? "" : current.cwd])
        } catch {
            return [error.localizedDescription]
        }
    }

    func search(_ query: String) async -> Found? {
        try? await engine.call("search", ["query": query])
    }

    private func regroup() {
        pinned = pins.compactMap { id in sessions.first { $0.id == id && !$0.archived && ($0.chat == chatMode || !$0.members.isEmpty) } }
        let rest = sessions.filter { !pins.contains($0.id) && !$0.archived }
        chats = rest.filter { $0.chat && $0.members.isEmpty }
        rooms = rest.filter { !$0.members.isEmpty }
        var order: [String] = []
        var found: [String: [Summary]] = [:]
        for session in rest where !session.chat {
            if found[session.base] == nil { order.append(session.base) }
            found[session.base, default: []].append(session)
        }
        groups = order.map { FolderGroup(id: $0, name: URL(fileURLWithPath: $0).lastPathComponent, sessions: found[$0] ?? []) }
        var seen: Set<String> = []
        folders = sessions.filter { !$0.chat }.map(\.base).filter { seen.insert($0).inserted }
    }

    func partner(of talk: Conversation) -> Conversation? {
        if talk.running, let speaker = talk.speaker { return byID[speaker.id] }
        guard talk.running, let meeting = talk.items.last?.meeting, meeting.phase == .talking else { return nil }
        return byID[meeting.peer.id]
    }

    private func asked(_ event: Event) {
        let talk = byID[event.session] ?? {
            let summary = sessions.first { $0.id == event.session }
            let talk = Conversation(
                cwd: event.cwd ?? "", isChat: event.chat ?? false,
                model: summary?.model ?? event.model, effort: hello?.effort ?? "auto",
                mode: Mode(rawValue: event.mode ?? "") ?? .ask
            )
            talk.title = event.title ?? ""
            adopt(talk, id: event.session)
            return talk
        }()
        if !talk.loaded, let entries = event.items {
            talk.items = Item.list(entries)
            talk.loaded = true
        }
        let item = Item(.user, text: event.text ?? "")
        item.peer = event.peer
        item.pictures = event.images ?? []
        item.arriving = true
        talk.items.append(item)
        begin(talk)
        if event.peer == nil {
            talk.loaded = true
            Task {
                await refreshSessions()
                await refreshChores()
                talk.project = sessions.first { $0.id == event.session }?.project
            }
        }
    }

    func receive(_ event: Event) { handle(event) }

    private func handle(_ event: Event) {
        guard !windowShown, voice.talk == nil, ["text", "thinking", "live"].contains(event.event) else {
            catchUp()
            return apply(event)
        }
        if let last = held.last, last.event == event.event, last.session == event.session {
            var joined = event
            if event.event != "live" { joined.text = (last.text ?? "") + (event.text ?? "") }
            held[held.count - 1] = joined
        } else {
            held.append(event)
        }
        guard holding == nil else { return }
        holding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.catchUp() }
        }
    }

    private func catchUp() {
        holding?.cancel()
        holding = nil
        let events = held
        held = []
        events.forEach(apply)
    }

    private func apply(_ event: Event) {
        if event.event == "asked" { return asked(event) }
        if event.event == "budget" { return tell(Money.warning(spent: event.spent ?? 0, budget: event.budget ?? 0, stop: event.stop == true)) }
        if event.event == "pull" { return pulling(event) }
        if event.event == "connecting" {
            if let name = event.name, signingIn.contains(name) { connecting[name] = event.text }
            return
        }
        if event.event == "task_failed" { return choreFailed(event) }
        if event.event == "aside" {
            aside(event.session)?.turns.last?.answer += event.text ?? ""
            return
        }
        guard let talk = byID[event.session] else {
            orphans[event.session, default: []].append(event)
            return
        }
        switch event.event {
        case "text":
            if talk.textOpen, let last = talk.items.last, last.kind == .text {
                last.text += event.text ?? ""
            } else {
                talk.items.append(Item(.text, text: event.text ?? ""))
                talk.textOpen = true
            }
            talk.status = "Writing"
            talk.live = nil
        case "thinking":
            talk.thinking += event.text ?? ""
            talk.status = "Thinking"
        case "live":
            let live = LiveCode(
                name: event.name ?? "", target: event.target ?? "",
                count: event.count ?? 0, lines: event.lines ?? []
            )
            talk.live = live
            talk.status = "\(ToolLabel.doing(live.name)) \(live.target)"
        case "step":
            talk.textOpen = false
            talk.thinking = ""
        case "tool_start":
            talk.live = nil
            talk.textOpen = false
            talk.status = "\(ToolLabel.doing(event.name ?? "")) \(event.summary ?? "")"
        case "tool":
            if let entry = event.item {
                if entry.name == "crew", let crew = talk.items.last(where: { $0.kind == .crew })?.crew, crew.ended == nil || entry.ok == true {
                    crew.close()
                } else if entry.name == "sessions_ask", let meeting = talk.items.last?.meeting, meeting.phase != .over {
                    meeting.say(entry.output ?? "", mine: false, failed: entry.ok == false)
                    meeting.phase = .over
                } else {
                    talk.items.append(Item(entry))
                }
                if let id = entry.artifact { made(id, in: talk) }
                if Wardrobe.shared.reacts, current === talk, let reaction = Reaction.from(entry) { self.reaction = reaction }
            }
            talk.status = "Thinking"
        case "crew":
            let crew = Crew(id: event.crew ?? "", title: event.title ?? "", event.members ?? [], live: true)
            talk.items.append(Item(crew))
            talk.status = "Helpers are working"
        case "crew_step":
            guard let helper = helper(event, in: talk) else { return }
            helper.step = "\(ToolLabel.doing(event.name ?? "")) \(event.summary ?? "")"
        case "crew_end":
            guard let at = event.at, let crew = crew(event.crew, in: talk) else { return }
            crew.end(at, ok: event.ok == true, event.text ?? "")
        case "said":
            guard let peer = event.peer else { return }
            talk.speaker = nil
            switch event.state {
            case "said": talk.items.append(Item(said: event.text ?? "", by: peer))
            case "silent": talk.items.append(Item(.info, text: "\(peer.title) has nothing to add"))
            default: talk.items.append(Item(.error, text: "\(peer.title): \(event.text ?? "")"))
            }
        case "peer" where talk.isGroup:
            guard let peer = event.peer else { return }
            talk.speaker = talk.members.first { $0.id == peer.id } ?? peer
            talk.speakerWaits = event.state == "waiting"
        case "peer":
            guard let peer = event.peer else { return }
            let meeting = Item.meeting(with: peer, in: &talk.items)
            if event.state == "waiting" {
                meeting.phase = .waiting
                talk.status = "Waiting for \(peer.title)"
            } else {
                meeting.say(event.text ?? "", mine: true)
                meeting.phase = .talking
                talk.status = "Talking to \(peer.title)"
            }
        case "approval":
            let question = Question(
                id: event.approval ?? 0, title: event.title ?? "",
                always: event.always, lines: event.lines ?? []
            )
            talk.questions.append(question)
            alertApproval(talk, question)
        case "secret":
            let form = KeyForm(file: event.file ?? ".env", git: KeyForm.Git(rawValue: event.git ?? "") ?? .none, keys: event.keys ?? [])
            let question = Question(id: event.ask ?? 0, title: form.title, always: nil, lines: [], form: form)
            talk.questions.append(question)
            alertApproval(talk, question)
        case "browser":
            browse(talk, event)
        case "mode":
            talk.mode = Mode(rawValue: event.mode ?? "") ?? talk.mode
        case "turn":
            talk.items.last { $0.kind == .user }?.at = event.at
        case "usage":
            talk.used = event.input ?? 0
            talk.guess = false
        case "info":
            talk.items.append(Item(.info, text: event.text ?? ""))
        case "changed":
            talk.changed = event.files ?? []
        case "moved":
            guard let to = event.to else { return }
            byID[event.session] = nil
            byID[to] = talk
            talk.id = to
            talk.used = 0
            let last = talk.compacting ? nil : talk.items.last { $0.kind == .user }?.id
            for item in talk.items where item.id != last { item.at = nil }
            if let at = pins.firstIndex(of: event.session) { pins[at] = to }
            for meeting in talks.values.flatMap(\.items).compactMap(\.meeting) where meeting.peer.id == event.session {
                meeting.peer = Peer(id: to, title: meeting.peer.title)
            }
            for room in talks.values where room.isGroup {
                for at in room.members.indices where room.members[at].id == event.session { room.members[at].id = to }
                for item in room.items where item.peer?.id == event.session { item.peer?.id = to }
            }
            talk.items.append(Item(.info, text: "Compacted the conversation. The full version stays in the sidebar."))
        case "done":
            finish(talk, event)
        default:
            break
        }
    }

    private func crew(_ id: String?, in talk: Conversation) -> Crew? {
        talk.items.last { $0.crew?.id == id }?.crew
    }

    private func helper(_ event: Event, in talk: Conversation) -> Crew.Helper? {
        guard let at = event.at, let crew = crew(event.crew, in: talk), crew.helpers.indices.contains(at) else { return nil }
        return crew.helpers[at]
    }

    func openBrowser(_ talk: Conversation) -> Browser {
        talk.browser ?? newBrowser(talk)
    }

    func addBrowser(_ talk: Conversation) {
        _ = newBrowser(talk)
        talk.side = .browser
    }

    private func newBrowser(_ talk: Conversation) -> Browser {
        let browser = Browser()
        talk.browser = browser
        browser.needed = { [weak talk] in talk?.running == true }
        let idle = talks.values
            .filter { $0 !== talk && $0 !== current && !$0.running && $0.browsers.contains { $0.web != nil } }
            .sorted { $0.updated < $1.updated }
        idle.dropLast(3).forEach { $0.browsers.forEach { $0.sleep() } }
        return browser
    }

    func toggleBrowser(_ talk: Conversation) {
        _ = openBrowser(talk)
        talk.side = talk.side == .browser ? nil : .browser
    }

    private func browse(_ talk: Conversation, _ event: Event) {
        guard let ask = event.ask, let action = event.action else { return }
        if action.kind == "stop" {
            computer.cancel(talk)
            (talk.guided ?? talk.browser)?.stop()
            return
        }
        if action.kind == "artifact" { return look(at: action, ask: ask) }
        if action.kind.hasPrefix("computer_") {
            Task {
                var answer: [String: Any] = ["ask": ask]
                do {
                    answer["result"] = try await computer.run(action, for: talk)
                } catch {
                    answer["error"] = error is CancellationError ? "interrupted by the user" : error.localizedDescription
                }
                try? await engine.run("browser", answer)
            }
            return
        }
        if talk.browser == nil { talk.side = .browser }
        let browser = talk.guided ?? openBrowser(talk)
        talk.guided = browser
        Task {
            var answer: [String: Any] = ["ask": ask]
            do {
                answer["result"] = try await browser.perform(action)
            } catch {
                answer["error"] = error is CancellationError ? "interrupted by the user" : error.localizedDescription
            }
            try? await engine.run("browser", answer)
        }
    }

    private func look(at action: BrowserAction, ask: Int) {
        Task {
            var answer: [String: Any] = ["ask": ask]
            do {
                let artifact: Artifact = try await engine.call("artifact", ["id": action.id ?? ""])
                answer["result"] = try await CanvasSheet.open(artifact, html: artifact.html ?? "").look(action.name)
            } catch {
                answer["error"] = error.localizedDescription
            }
            try? await engine.run("browser", answer)
        }
    }

    private func finish(_ talk: Conversation, _ event: Event) {
        talk.running = false
        computer.end(talk)
        talk.guided = nil
        talk.live = nil
        talk.thinking = ""
        talk.questions = []
        talk.speaker = nil
        for item in talk.items where item.crew?.working == true { item.crew?.close() }
        talk.textOpen = false
        talk.updated = Int(Date.now.timeIntervalSince1970) + 1
        if let last = talk.items.last(where: { $0.kind == .text }) { last.finished = .now }
        if let error = event.error {
            let item = Item(.error, text: error)
            item.retry = !talk.compacting && !talk.isGroup
            talk.items.append(item)
        } else if event.stopped == true {
            talk.items.append(Item(.info, text: "Stopped"))
        }
        if let files = event.files, !files.isEmpty {
            let item = Item(.files)
            item.files = files
            item.undoable = true
            talk.items.append(item)
        }
        let inGroup = talk.items.last { $0.kind == .user }?.peer?.group == true
        if current !== talk, !inGroup, !onQuick(talk) { talk.unread = true }
        alertDone(talk, event)
        let wasCompacting = talk.compacting
        talk.compacting = false
        if !talk.queued.isEmpty {
            deliver(talk.queued.removeFirst(), to: talk)
        } else if !wasCompacting, event.error == nil, event.stopped != true {
            suggest(talk)
        }
        Task {
            await refreshSessions()
            if current === talk { await refreshPlace() }
            if brain != nil { await refreshBrain() }
        }
    }
}
