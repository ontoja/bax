import AppKit
import SwiftUI

enum FieldKey {
    case submit, up, down, tab, cycle, escape
}

struct ComposerField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let focus: Int
    let minHeight: CGFloat
    let onKey: (FieldKey) -> Bool
    let onFiles: ([URL]) -> [URL]
    let onPicture: (Data) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let view = FieldTextView(usingTextLayoutManager: false)
        view.delegate = context.coordinator
        view.isRichText = false
        view.allowsUndo = true
        view.drawsBackground = false
        view.font = .systemFont(ofSize: 14)
        view.textColor = NSColor(Theme.text)
        view.insertionPointColor = NSColor(Theme.text)
        view.textContainerInset = NSSize(width: 0, height: 2)
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = true
        view.autoresizingMask = .width
        view.isAutomaticQuoteSubstitutionEnabled = false
        view.isAutomaticDashSubstitutionEnabled = false
        view.isAutomaticTextReplacementEnabled = false
        view.isContinuousSpellCheckingEnabled = false
        view.unregisterDraggedTypes()
        view.setAccessibilityLabel("Message")
        let scroll = NSScrollView()
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = view
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        context.coordinator.parent = self
        guard let view = scroll.documentView as? FieldTextView else { return }
        view.placeholder = placeholder
        view.onKey = onKey
        view.onFiles = onFiles
        view.onPicture = onPicture
        if view.string != text {
            view.string = text
            view.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
            view.scrollRangeToVisible(view.selectedRange())
        }
        view.needsDisplay = true
        if context.coordinator.focus != focus {
            context.coordinator.focus = focus
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView scroll: NSScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 20, width.isFinite else { return nil }
        let box = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        let shown = text.isEmpty ? " " : text + (text.hasSuffix("\n") ? " " : "")
        let size = (shown as NSString).boundingRect(
            with: box.size,
            options: [.usesLineFragmentOrigin, .usesFontLeading],
            attributes: [.font: NSFont.systemFont(ofSize: 14)]
        )
        return CGSize(width: width, height: min(max(ceil(size.height) + 5, minHeight), 240))
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: ComposerField
        var focus = -1

        init(_ parent: ComposerField) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            parent.text = view.string
        }
    }
}

final class FieldTextView: NSTextView {
    var placeholder = ""
    var onKey: (FieldKey) -> Bool = { _ in false }
    var onFiles: ([URL]) -> [URL] = { $0 }
    var onPicture: (Data) -> Void = { _ in }
    static var board = NSPasteboard.general

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self, let window = self.window, !(window.firstResponder is NSTextView) else { return }
            window.makeFirstResponder(self)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard string.isEmpty else { return }
        let style: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 14), .foregroundColor: NSColor(Theme.faint),
        ]
        let line = NSRect(x: 0, y: textContainerInset.height, width: bounds.width, height: 20)
        (placeholder as NSString).draw(with: line, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: style)
    }

    override func paste(_ sender: Any?) {
        if let files = pastedFiles {
            let rest = onFiles(files)
            if !rest.isEmpty {
                insertText(rest.map(\.path).joined(separator: " ") + " ", replacementRange: selectedRange())
            }
        } else if let picture = pastedPicture {
            onPicture(picture)
        } else {
            pasteAsPlainText(sender)
        }
    }

    override func validateUserInterfaceItem(_ item: any NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(paste(_:)), pastedFiles != nil || hasPicture { return true }
        return super.validateUserInterfaceItem(item)
    }

    private var pastedFiles: [URL]? {
        let files = Self.board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return files.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var hasPicture: Bool {
        Self.board.availableType(from: [.string]) == nil && Self.board.availableType(from: [.png, .tiff]) != nil
    }

    private var pastedPicture: Data? {
        guard hasPicture else { return nil }
        return Self.board.data(forType: .png) ?? Self.board.data(forType: .tiff)
    }

    override func keyDown(with event: NSEvent) {
        if hasMarkedText() { return super.keyDown(with: event) }
        let shift = event.modifierFlags.contains(.shift)
        let option = event.modifierFlags.contains(.option)
        let key: FieldKey? = switch event.keyCode {
        case 36, 76: shift || option ? nil : .submit
        case 126: .up
        case 125: .down
        case 48: shift ? .cycle : .tab
        case 53: .escape
        default: nil
        }
        if let key, onKey(key) { return }
        if event.keyCode == 36, shift || option {
            insertNewlineIgnoringFieldEditor(nil)
            return
        }
        super.keyDown(with: event)
    }
}

struct Suggestion: Identifiable {
    var mark = "/"
    let name: String
    let about: String
    var id: String { name }
}

struct Composer: View {
    @Environment(Store.self) private var store
    @State private var dictation = Dictation()
    @State private var picked = 0
    @State private var closedMenu = false
    @State private var targeted = false
    @Bindable var talk: Conversation
    var tall = false

    private var mention: Substring? {
        guard talk.isGroup, let at = talk.draft.lastIndex(of: "@") else { return nil }
        if at > talk.draft.startIndex, talk.draft[talk.draft.index(before: at)].isLetter { return nil }
        let rest = talk.draft[talk.draft.index(after: at)...]
        return rest.count > 28 || rest.contains("\n") ? nil : rest
    }

    private var suggestions: [Suggestion] {
        if !closedMenu, let mention {
            return talk.members.filter { mention.isEmpty || $0.title.localizedCaseInsensitiveContains(mention) }.map { member in
                Suggestion(mark: "@", name: member.title, about: GroupSheet.place(store.sessions.first { $0.id == member.id }))
            }
        }
        guard !closedMenu, talk.draft.hasPrefix("/"), !talk.draft.contains(where: \.isWhitespace) else { return [] }
        let query = talk.draft.dropFirst().lowercased()
        var all = [Suggestion(name: "new", about: "Start a new session")]
        if talk.isGroup { return all.filter { query.isEmpty || $0.name.contains(query) } }
        if talk.id != nil { all.append(Suggestion(name: "compact", about: "Shorten the conversation to free up context")) }
        all.append(Suggestion(name: "btw", about: "Ask something on the side without adding it to the conversation"))
        all.append(Suggestion(name: "research", about: "Search the web widely and get a report with sources"))
        all.append(Suggestion(name: "design", about: "Make a screen, page or prototype you can edit by hand"))
        all.append(Suggestion(name: "slides", about: "Make a presentation"))
        all += store.commands.map { Suggestion(name: $0.name, about: $0.about) }
        all += store.skills.filter { skill in skill.on && !all.contains { $0.name == skill.name } }.map { Suggestion(name: $0.name, about: $0.about) }
        return all.filter { query.isEmpty || $0.name.lowercased().contains(query) }
    }

    var body: some View {
        let empty = talk.outgoing.isEmpty
        VStack(alignment: .leading, spacing: 0) {
            if !talk.pictures.isEmpty {
                PictureStrip(pictures: talk.pictures) { picture in
                    talk.pictures.removeAll { $0.id == picture.id }
                    picture.discard()
                    store.focus += 1
                }
                .padding(.top, 12)
                .padding(.trailing, 7)
            }
            chips
            if tall {
                VStack(alignment: .leading, spacing: 6) {
                    field
                    HStack(spacing: 4) {
                        AddMenu(talk: talk)
                        Spacer()
                        controls(empty: empty)
                    }
                }
                .padding(.top, 13)
            } else {
                HStack(alignment: .bottom, spacing: 8) {
                    AddMenu(talk: talk).padding(.bottom, 1)
                    field.padding(.bottom, 4)
                    controls(empty: empty)
                }
                .padding(.top, 8)
            }
        }
        .padding(.leading, 15)
        .padding(.trailing, 8)
        .padding(.bottom, 8)
        .background(Theme.raised, in: .rect(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(targeted ? Theme.accent : Theme.border.opacity(0.8)))
        .overlay { LaunchRing(launch: talk.launches, radius: 16) }
        .overlay(alignment: .topLeading) {
            ZStack {
                let list = suggestions
                if !list.isEmpty {
                    SuggestionList(list: list, picked: min(picked, list.count - 1), choose: choose)
                }
            }
            .alignmentGuide(.top) { $0[.bottom] + 8 }
        }
        .dropDestination(for: URL.self) { urls, _ in
            attach(urls)
            return true
        } isTargeted: { targeted = $0 }
        .onChange(of: talk.draft) { _, draft in
            picked = 0
            if !draft.hasPrefix("/"), mention?.isEmpty != false { closedMenu = false }
        }
        .onChange(of: dictation.problem) { _, problem in
            if let problem { store.tell(problem) }
        }
        .onDisappear { dictation.cancel() }
    }

    @ViewBuilder private var chips: some View {
        let picked = talk.side == .canvas && talk.canvas?.mode == .edit ? talk.canvas?.state : nil
        let about = picked?.kind == "board" ? nil : picked?.name
        let project = talk.id == nil && store.talking ? store.project(talk.project) : nil
        if talk.research || talk.making != nil || about != nil || !talk.snippets.isEmpty || project != nil {
            HStack(spacing: 6) {
                if let project {
                    ChipButton(symbol: "square.stack", title: project.name, help: "The conversation starts in this project. Click to take it out") { talk.project = nil }
                }
                ForEach(talk.snippets) { snippet in
                    ChipButton(symbol: snippet.symbol, title: snippet.title, help: String(snippet.text.prefix(400))) {
                        talk.snippets.removeAll { $0.id == snippet.id }
                    }
                }
                if talk.research { ResearchChip { store.setResearch(false, for: talk) } }
                if let making = talk.making { MakingChip(making: making) { talk.making = nil } }
                if let about, let count = picked?.picked.count {
                    ChipButton(symbol: "cursorarrow.rays", title: count > 1 ? "\(count) elements" : String(about.prefix(32)), help: "The message is about this element. Click to let go of it") {
                        talk.canvas?.pick([])
                    }
                }
            }
            .padding(.top, 10)
        }
    }

    private var field: some View {
        ComposerField(
            text: $talk.draft,
            placeholder: dictation.listening ? Dictation.prompt
                : talk.running ? "Add a follow-up, it is sent when \(talk.isGroup ? "everyone" : "bax") finishes"
                : talk.research ? "What should bax look into?"
                : talk.making != nil ? talk.making?.prompt ?? ""
                : talk.isGroup ? "Message everyone, or @ one of them"
                : hint != nil ? hint ?? ""
                : tall ? "Describe a task or ask a question" : "Reply to bax",
            focus: store.focus,
            minHeight: tall ? 44 : 21,
            onKey: key,
            onFiles: { store.attach($0, to: talk) },
            onPicture: { store.attach($0, to: talk) }
        )
    }

    private var hint: String? {
        talk.draft.isEmpty && !talk.running && talk.snippets.isEmpty && talk.pictures.isEmpty ? talk.hint : nil
    }

    private func accept(_ hint: String) {
        talk.draft = hint
        talk.hint = nil
        store.focus += 1
    }

    private func controls(empty: Bool) -> some View {
        HStack(spacing: 4) {
            if let hint {
                Button { accept(hint) } label: { Text("Tab").font(Theme.small).foregroundStyle(Theme.muted).padding(.horizontal, 7).frame(height: 26) }
                    .buttonStyle(RowButton(radius: 7))
                    .help("Use the suggested message")
            }
            IconButton(symbol: dictation.listening ? "mic.fill" : "mic", help: dictation.listening ? "Stop dictation" : "Dictate", size: 15) {
                toggleDictation()
            }
            .foregroundStyle(dictation.listening ? Theme.accent : Theme.text)
            if !talk.isGroup, !talk.quick, empty, !dictation.listening {
                IconButton(symbol: "waveform", help: "Talk with bax", size: 15) { store.voice.toggle(talk) }
            }
            SendButton(running: talk.running, empty: empty) {
                if talk.running && empty { store.stop(talk) } else { submit() }
            }
        }
    }

    private func attach(_ urls: [URL]) {
        store.add(urls.filter(\.isFileURL), to: talk)
    }

    private func submit() {
        dictation.cancel()
        store.send(talk)
    }

    private func toggleDictation() {
        if dictation.listening { return dictation.stop() }
        let base = talk.draft.isEmpty || talk.draft.hasSuffix(" ") ? talk.draft : talk.draft + " "
        Task { await dictation.start { talk.draft = base + $0 } }
    }

    private func choose(_ name: String) {
        if let mention {
            talk.draft = talk.draft[..<mention.startIndex] + name + " "
            closedMenu = true
        } else if name == "research" {
            talk.draft = ""
            store.setResearch(true, for: talk)
        } else if let making = Making(rawValue: name) {
            talk.draft = ""
            talk.making = making
        } else if name == "new" || name == "compact" {
            talk.draft = "/\(name)"
            submit()
        } else {
            talk.draft = "/\(name) "
        }
        store.focus += 1
    }

    private func key(_ key: FieldKey) -> Bool {
        let list = suggestions
        let at = min(picked, max(list.count - 1, 0))
        switch key {
        case .cycle:
            store.setMode(talk.mode.next, for: talk)
            return true
        case .up where !list.isEmpty:
            picked = max(at - 1, 0)
            return true
        case .down where !list.isEmpty:
            picked = min(at + 1, list.count - 1)
            return true
        case .tab, .submit:
            if !list.isEmpty {
                choose(list[at].name)
                return true
            }
            if key == .submit { submit() } else if let hint { accept(hint) }
            return true
        case .escape:
            if !list.isEmpty {
                closedMenu = true
            } else if dictation.listening {
                dictation.stop()
            } else if talk.running {
                store.stop(talk)
            }
            return true
        default:
            return false
        }
    }
}

struct ResearchChip: View {
    let remove: () -> Void

    var body: some View {
        Button(action: remove) {
            HStack(spacing: 6) {
                Image(systemName: "binoculars").font(.system(size: 11))
                Text("Deep research")
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
            }
            .font(Theme.small.weight(.medium))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Theme.accent.opacity(0.13), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .padding(.leading, -4)
        .help("Turn deep research off")
        .accessibilityLabel("Deep research is on, turn it off")
    }
}

struct SendButton: View {
    let running: Bool
    let empty: Bool
    let action: () -> Void

    var body: some View {
        let stops = running && empty
        Button(action: action) {
            Image(systemName: stops ? "stop.fill" : "arrow.up")
                .font(.system(size: stops ? 11 : 14, weight: .semibold))
                .foregroundStyle(stops ? Theme.main : Theme.onAccent)
                .frame(width: 28, height: 28)
                .background(stops ? Theme.text : Theme.accent, in: .rect(cornerRadius: 9))
                .opacity(empty && !running ? 0.45 : 1)
        }
        .buttonStyle(.plain)
        .disabled(empty && !running)
        .help(stops ? "Stop" : running ? "Send when bax finishes" : "Send")
        .accessibilityLabel(stops ? "Stop" : "Send")
    }
}

struct AddMenu: View {
    @Environment(Store.self) private var store
    let talk: Conversation

    var body: some View {
        Menu {
            Button("Add Files or Pictures…", systemImage: "paperclip") { pick() }
            if !talk.isGroup {
                Button("Deep Research", systemImage: talk.research ? "checkmark" : "binoculars") {
                    store.setResearch(!talk.research, for: talk)
                }
                ForEach([Making.design, .slides], id: \.self) { making in
                    Button(making.title, systemImage: talk.making == making ? "checkmark" : making.symbol) {
                        talk.making = talk.making == making ? nil : making
                        store.focus += 1
                    }
                }
            }
            if !talk.isGroup { Menu("Commands", systemImage: "command") {
                ForEach(store.commands) { command in
                    Button("/\(command.name)") { insert("/\(command.name) ") }
                }
                if !store.commands.isEmpty { Divider() }
                Button("Manage Commands…") { store.go(.commands) }
            } }
            if talk.id == nil && !talk.isChat {
                Button("Choose Folder…", systemImage: "folder") { store.chooseFolder() }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 15)).frame(width: 26, height: 26).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(RowButton(radius: 7))
        .menuIndicator(.hidden)
        .fixedSize()
        .padding(.leading, -6)
        .help("Add files, pictures or commands")
    }

    private func insert(_ text: String) {
        talk.draft = text + talk.draft
        store.focus += 1
    }

    private func pick() {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.prompt = "Add"
        guard panel.runModal() == .OK else { return }
        store.add(panel.urls, to: talk)
    }
}

struct SuggestionList: View {
    let list: [Suggestion]
    let picked: Int
    let choose: (String) -> Void

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 1) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { index, item in
                        Button { choose(item.name) } label: {
                            HStack(spacing: 10) {
                                Text("\(item.mark)\(item.name)").fontWeight(.medium).lineLimit(1).layoutPriority(1)
                                Text(item.about).foregroundStyle(Theme.muted).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 30)
                        }
                        .buttonStyle(RowButton(selected: index == picked))
                        .id(item.id)
                    }
                }
                .padding(6)
            }
            .frame(height: min(CGFloat(list.count) * 31 + 12, 240))
            .onChange(of: picked) { _, at in
                if list.indices.contains(at) { proxy.scrollTo(list[at].id) }
            }
        }
        .frame(width: 440)
        .background(Theme.menu, in: .rect(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).stroke(Theme.border))
        .shadow(color: .black.opacity(0.18), radius: 14, y: 4)
    }
}

struct ComposerBar: View {
    @Environment(Store.self) private var store
    @State private var choosing = false
    @State private var tight = false
    let talk: Conversation
    var editable = false

    var body: some View {
        HStack(spacing: tight ? 8 : 14) {
            if !talk.isChat || talk.isGroup {
                if talk.isGroup {
                    EmptyView()
                } else if editable {
                    Menu {
                        ForEach(store.folders.prefix(8), id: \.self) { path in
                            Button(URL(fileURLWithPath: path).lastPathComponent) { store.setFolder(path) }
                        }
                        if !store.folders.isEmpty { Divider() }
                        Button("Choose Folder…") { store.chooseFolder() }
                    } label: {
                        BarLabel(symbol: "folder", text: URL(fileURLWithPath: talk.cwd).lastPathComponent, opens: true)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help(talk.cwd)
                } else if !tight {
                    BarLabel(symbol: "folder", text: URL(fileURLWithPath: talk.cwd).lastPathComponent)
                        .layoutPriority(2)
                        .help(talk.cwd)
                }
                Menu {
                    ForEach(Mode.allCases) { mode in
                        Button { store.setMode(mode, for: talk) } label: {
                            Label(mode.title, systemImage: talk.mode == mode ? "checkmark" : mode.symbol)
                            Text(mode.about)
                        }
                    }
                } label: {
                    BarLabel(symbol: talk.mode.symbol, text: talk.mode.title, opens: true)
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help("Permission mode, ⇧Tab switches it")
            }
            if editable, !talk.isChat, !talk.isGroup, store.place?.branch != nil {
                Button { talk.worktree.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: tight ? "square.on.square" : talk.worktree ? "checkmark.square.fill" : "square").font(.system(size: 12))
                        if !tight { Text("Worktree") }
                    }
                    .foregroundStyle(talk.worktree ? Theme.accent : Theme.text)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .help("Work in a separate copy of the repository on its own branch, starting from the last commit. Your files stay as they are")
                .accessibilityLabel("Worktree")
                .accessibilityValue(talk.worktree ? "on" : "off")
            }
            HStack(spacing: 0) {
                if !talk.isChat, let branch = store.place?.branch {
                    ViewThatFits(in: .horizontal) {
                        BarLabel(symbol: "arrow.triangle.branch", text: branch).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .help(branch)
                }
                Spacer(minLength: 0)
            }
            if talk.isGroup {
                if !tight { Text("Everyone answers in turn").foregroundStyle(Theme.muted).lineLimit(1) }
            } else { HStack(spacing: 0) {
                Button { choosing.toggle() } label: {
                    HStack(spacing: 6) {
                        Text(ModelName.short(talk.model)).lineLimit(1).layoutPriority(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .layoutPriority(1)
                .help(talk.model ?? "Choose a model")
                .popover(isPresented: $choosing, arrowEdge: .top) {
                    ModelPicker(talk: talk) { choosing = false }
                }
                EffortMenu(talk: talk, tight: tight)
            }
            .layoutPriority(1) }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 14)
        .onGeometryChange(for: Bool.self) { $0.size.width < 470 } action: { tight = $0 }
    }
}

struct BarLabel: View {
    let symbol: String?
    let text: String
    var opens = false

    var body: some View {
        HStack(spacing: 6) {
            if let symbol { Image(systemName: symbol).font(.system(size: 12)) }
            Text(text).lineLimit(1)
            if opens {
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
            }
        }
        .contentShape(.rect)
    }
}

struct ModelPicker: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @FocusState private var focused: Bool
    let talk: Conversation
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
                TextField("Search or type provider/model", text: $query)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .onSubmit(pickFirst)
            }
            .padding(.horizontal, 14)
            .frame(height: 40)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(store.models) { list in
                        ProviderModels(list: list, query: query, chosen: talk.model, pick: pick)
                    }
                    if store.models.isEmpty {
                        Text(store.loadingModels ? "Loading models…" : "No provider is connected yet")
                            .foregroundStyle(Theme.muted)
                            .padding(8)
                    }
                    Group {
                        Button("Get a model for this Mac…") {
                            close()
                            store.go(.shelf)
                        }
                        Button("Connect a provider…") {
                            close()
                            store.showModels()
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                }
                .padding(6)
            }
            .frame(height: 280)
        }
        .font(.system(size: 13))
        .frame(width: 340)
        .onAppear { focused = true }
    }

    private func pick(_ model: String) {
        store.setModel(model, for: talk)
        close()
    }

    private func pickFirst() {
        let used = talk.model?.split(separator: "/").first.map(String.init)
        let first = store.models.sorted { $0.provider == used && $1.provider != used }
            .lazy.flatMap { list in list.models.map { "\(list.provider)/\($0)" } }
            .first { ModelName.matches($0, query) }
        if let first { pick(first) } else if query.contains("/") { pick(query.trimmingCharacters(in: .whitespaces)) }
    }
}

struct ProviderModels: View {
    let list: ModelList
    let query: String
    let chosen: String?
    var titled = true
    let pick: (String) -> Void

    var body: some View {
        let names = list.models.filter { name in
            let full = "\(list.provider)/\(name)"
            return ModelName.matches(full, query)
        }
        if !names.isEmpty || (query.isEmpty && list.error != nil) {
            if titled {
                Text(list.provider == "local" ? "On this Mac" : list.provider)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 8)
                    .padding(.top, 8)
                    .padding(.bottom, 2)
            }
            if let error = list.error {
                Text(error).font(.system(size: 11.5)).foregroundStyle(Theme.removed).padding(.horizontal, 8)
            }
            ForEach(names.prefix(60), id: \.self) { name in
                let full = "\(list.provider)/\(name)"
                Button { pick(full) } label: {
                    HStack {
                        Text(ModelName.short(full)).lineLimit(1)
                        Spacer(minLength: 8)
                        if full == chosen { Image(systemName: "checkmark").font(.system(size: 11, weight: .semibold)) }
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 27)
                }
                .buttonStyle(RowButton(radius: 7))
                .help(full)
            }
        }
    }
}
