import SwiftUI

enum BrainView: String, CaseIterable {
    case notes, graph
}

struct BrainSwitch: View {
    @Binding var view: BrainView

    var body: some View {
        HStack(spacing: 2) {
            ForEach(BrainView.allCases, id: \.self) { item in
                Button { view = item } label: {
                    Text(item.rawValue.capitalized)
                        .font(Theme.small.weight(.medium))
                        .foregroundStyle(view == item ? Theme.text : Theme.muted)
                        .padding(.horizontal, 11)
                        .frame(height: 21)
                        .background(view == item ? Theme.segment : .clear, in: .capsule)
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(view == item ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Theme.track, in: .capsule)
    }
}

struct BrainPage: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @AppStorage("brainView") private var view = BrainView.notes

    var body: some View {
        VStack(spacing: 0) {
            Header {
                Text("Brain")
            } trailing: {
                HStack(spacing: 6) {
                    BrainSwitch(view: $view)
                    BrainMenu()
                }
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            if view == .graph {
                GraphPage()
            } else {
                notes
            }
        }
        .task { await store.refreshBrain() }
        .modifier(LinkOpener(folder: store.brain?.root))
    }

    private var notes: some View {
        GeometryReader { space in
            if space.size.width >= 700 { wideNotes } else { narrowNotes }
        }
    }

    @ViewBuilder private var narrowNotes: some View {
        if store.note != nil {
            NoteReader(shelf: true)
        } else {
            VStack(spacing: 0) {
                SearchField(prompt: "Search notes", text: $query)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                if let brain = store.brain, query.isEmpty {
                    BrainShelf(notes: brain.notes, lit: nil, lists: true)
                } else {
                    ScrollView { NoteRows(notes: filtered).padding(.horizontal, 18).padding(.bottom, 16) }
                }
            }
        }
    }

    private var wideNotes: some View {
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                SearchField(prompt: "Search notes", text: $query, small: true).padding(12)
                ScrollView { NoteRows(notes: filtered).padding(.horizontal, 8) }
                if let brain = store.brain {
                    Text(footer(brain))
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                }
            }
            .frame(width: 290)
            Rectangle().fill(Theme.divider).frame(width: 1)
            if store.note == nil, let brain = store.brain {
                BrainShelf(notes: brain.notes, lit: query.isEmpty ? nil : Set(filtered.map(\.path)))
            } else {
                NoteReader(shelf: true)
            }
        }
    }

    private var filtered: [Note] {
        let notes = store.brain?.notes ?? []
        let words = query.split(separator: " ")
        guard !words.isEmpty else { return notes }
        return notes.filter { note in words.allSatisfy { note.path.localizedCaseInsensitiveContains($0) } }
    }

    private func footer(_ brain: BrainInfo) -> String {
        let place = brain.own ? "Built-in brain" : brain.shown
        return brain.excluded.isEmpty ? place : "\(place)\nPrivate, never opened: \(brain.excluded.joined(separator: ", "))"
    }
}

struct BrainMenu: View {
    @Environment(Store.self) private var store

    var body: some View {
        Menu {
            Button("Connect a Folder of Notes…") { Task { await store.pickBrain() } }
            if store.brain?.own == false {
                Button("Use the Built-in Brain") { Task { await store.connectBrain(nil) } }
            }
            if let root = store.brain?.root {
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: root)]) }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 12)).frame(width: 28, height: 26).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(RowButton(radius: 7))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Brain actions")
    }
}

struct NoteRows: View {
    @Environment(Store.self) private var store
    let notes: [Note]

    var body: some View {
        LazyVStack(spacing: 1) {
            ForEach(notes) { note in
                Button { store.openNote(note.path) } label: {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(note.name).lineLimit(1)
                        Text(note.folder.isEmpty ? "Loose notes" : note.folder)
                            .font(.system(size: 11.5))
                            .foregroundStyle(Theme.muted)
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
                .buttonStyle(RowButton(selected: store.note?.path == note.path))
            }
        }
    }
}

struct NoteReader: View {
    @Environment(Store.self) private var store
    var shelf = false

    var body: some View {
        if let note = store.note {
            let title = URL(fileURLWithPath: note.path).deletingPathExtension().lastPathComponent
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .firstTextBaseline) {
                        Text(title.replacing("_", with: " ")).font(.system(size: 26, weight: .semibold))
                        Spacer()
                        if shelf { Button("Back to shelf") { store.note = nil }.buttonStyle(PillButton()) }
                        Button("Edit") { NSWorkspace.shared.open(URL(fileURLWithPath: note.file)) }
                            .buttonStyle(PillButton())
                    }
                    MarkdownView(text: Self.body(note.text))
                }
                .frame(maxWidth: Theme.column, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
            .id(note.path)
        } else {
            VStack(spacing: 14) {
                Ghost(pixel: 4)
                Text("Pick a note to read it").foregroundStyle(Theme.muted)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private static func body(_ text: String) -> String {
        guard text.hasPrefix("---\n"), let end = text.range(of: "\n---", range: text.index(text.startIndex, offsetBy: 3)..<text.endIndex) else {
            return text
        }
        return String(text[end.upperBound...])
    }
}

struct CommandsPage: View {
    struct Draft: Identifiable {
        let id = UUID()
        var name = ""
        var about = ""
        var body = ""
        var path: String?
    }

    @Environment(Store.self) private var store
    @Binding var editing: Draft?

    private static let ideas = [
        Draft(name: "review", about: "Find bugs in the current changes", body: "Read the current changes. List real bugs first, each with its file and line. $ARGUMENTS"),
        Draft(name: "explain", about: "Explain something in plain words", body: "Explain $ARGUMENTS in plain words, then show one short example."),
        Draft(name: "tests", about: "Write and run tests", body: "Write tests for $ARGUMENTS. Cover the edge cases, run them and fix what fails."),
        Draft(name: "shorter", about: "Shorten a text", body: "Make this shorter without losing a fact: $ARGUMENTS"),
        Draft(name: "yesterday", about: "What changed since yesterday", body: "Look at what changed in this folder since yesterday and sum it up in three short points."),
        Draft(name: "names", about: "Suggest names", body: "Suggest ten names for $ARGUMENTS. Give each one a short reason."),
        Draft(name: "rubber-duck", about: "Think a problem through", body: "I am stuck on $ARGUMENTS. Ask me one question at a time until we find the cause."),
    ]

    private var keys: [Keycap] {
        let known = Set(store.commands.map(\.name))
        return store.commands.map { Keycap(id: $0.id, name: $0.name, text: Self.line($0.body)) }
            + Self.ideas.filter { !known.contains($0.name) }.map { Keycap(id: $0.name, name: $0.name, text: $0.body, slot: true) }
    }

    fileprivate static func line(_ body: String) -> String {
        let flat = body.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return flat.count > 220 ? flat.prefix(220) + "…" : flat
    }

    private func edit(_ command: CustomCommand) -> Draft { Draft(name: command.name, about: command.about, body: command.body, path: command.path) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PageTitle(title: "One word, a whole prompt", about: "Save a prompt once and run it by typing / in the message box.")
                KeysHero(keys: keys) { key in
                    if let command = store.commands.first(where: { $0.id == key.id }) { editing = edit(command) } else { editing = Self.ideas.first { $0.name == key.name } }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                    ForEach(store.commands) { command in CommandRow(command: command) { editing = edit(command) } }
                }
            }
            .frame(maxWidth: 940, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .task { await store.refreshCommands() }
        .sheet(item: $editing) { draft in
            CommandEditor(draft: draft) { editing = nil }
        }
    }
}

struct CommandRow: View {
    @Environment(Store.self) private var store
    @State private var hovering = false
    let command: CustomCommand
    let edit: () -> Void

    var body: some View {
        Button(action: edit) {
            HStack(spacing: 14) {
                KeycapIcon(name: command.name, pressed: hovering)
                VStack(alignment: .leading, spacing: 3) {
                    Text("/\(command.name)").font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(command.about.isEmpty ? CommandsPage.line(command.body) : command.about).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(2)
                    if command.path.contains("/.bax/commands/") && !command.path.hasPrefix(store.hello?.home ?? "/") {
                        Text("Only in this folder").font(Theme.small).foregroundStyle(Theme.muted)
                    }
                }
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(16)
            .frame(maxHeight: .infinity)
            .background(hovering ? Theme.raised : Theme.card, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Edit…", action: edit)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: command.path)]) }
            Button("Move to Trash", role: .destructive) { Task { await store.trashFile(command.path) } }
        }
    }
}

struct CommandEditor: View {
    @Environment(Store.self) private var store
    @State var draft: CommandsPage.Draft
    @State private var problem: String?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(title: draft.path == nil ? "New command" : "Edit command", detail: "A prompt you start with a slash.")
                .padding(.horizontal, 24)
                .padding(.top, 22)
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("review"))
                        .disabled(draft.path != nil)
                    TextField("Description", text: $draft.about, prompt: Text("What it does, in a few words"))
                }
                Section("Prompt") {
                    TextEditor(text: $draft.body)
                        .font(Theme.mono)
                        .frame(height: 200)
                        .scrollContentBackground(.hidden)
                    Text("$ARGUMENTS is replaced with what you type after the command. $1 to $9 are single words.")
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            SheetFooter(problem: problem, confirm: "Save command", close: close) {
                do {
                    try await store.saveCommand(name: draft.name, about: draft.about, body: draft.body, path: draft.path)
                    close()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
        .frame(width: 540, height: 540)
    }
}

struct SheetFooter: View {
    @State private var working = false
    let problem: String?
    let confirm: String
    let close: () -> Void
    let action: () async -> Void

    var body: some View {
        HStack(spacing: 8) {
            if let problem { Text(problem).font(Theme.small).foregroundStyle(Theme.removed).lineLimit(2) }
            Spacer()
            Button("Cancel", action: close).buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
            Button(confirm) {
                working = true
                Task {
                    await action()
                    working = false
                }
            }
            .buttonStyle(PillButton(prominent: true))
            .keyboardShortcut(.defaultAction)
            .disabled(working)
        }
        .padding(16)
    }
}
