import SwiftUI

struct Sidebar: View {
    static let width: CGFloat = 256

    @Environment(Store.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Spacer()
                WindowButtons()
                ModeSwitch()
            }
            .padding(.leading, 78)
            .padding(.trailing, 4)
            .frame(height: Theme.header + 6)
            .background {
                Color.clear.contentShape(.rect).gesture(WindowDragGesture())
            }
            PageStrip().padding(.horizontal, 8).padding(.top, 2)
            NewRow().padding(.horizontal, 8).padding(.top, 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) { SessionLists() }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
            UpdateNotice(updates: store.updates)
            Footer()
        }
    }
}

struct PageStrip: View {
    @Environment(Store.self) private var store

    var body: some View {
        Grid(horizontalSpacing: 2, verticalSpacing: 2) {
            GridRow {
                StripButton(symbol: "square.stack", title: "Projects", selected: store.inProjects) { store.go(.projects) }
                StripButton(symbol: "books.vertical", title: "Brain", selected: store.route == .brain) { store.go(.brain) }
                StripButton(symbol: "powerplug", title: "MCP", selected: store.route == .servers) { store.go(.servers) }
            }
            GridRow {
                StripButton(symbol: "paintbrush.pointed", title: "Creations", selected: store.route == .artifacts) { store.go(.artifacts) }
                StripButton(symbol: "shippingbox", title: "Model library", selected: inShelf) { store.go(.shelf) }
                MoreButton()
            }
        }
    }

    private var inShelf: Bool {
        if case .model = store.route { return true }
        return store.route == .shelf
    }
}

struct StripButton: View {
    let symbol: String
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) { StripTile(symbol: symbol, title: title, selected: selected) }
            .buttonStyle(RowButton(selected: selected, radius: 10))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct StripTile: View {
    let symbol: String
    let title: String
    let selected: Bool

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 14.5))
                .foregroundStyle(selected ? Theme.accent : Theme.muted)
                .frame(height: 18)
            Text(title)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(selected ? Theme.text : Theme.muted)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .contentShape(.rect)
    }
}

struct NewRow: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            Button { store.newTalk() } label: {
                HStack(spacing: 9) {
                    Image(systemName: "plus").font(.system(size: 14)).frame(width: 18)
                    Text(store.chatMode ? "New chat" : "New session")
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 9)
                .frame(height: 32)
            }
            .buttonStyle(RowButton(selected: store.route == .home))
            .help("⌘N")
            IconButton(symbol: "person.2", help: "New group chat") { store.gathering = GroupDraft() }.padding(.leading, 4)
            IconButton(symbol: "magnifyingglass", help: "Search, ⌘K") { store.searching = true }
        }
    }
}

struct MoreButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        let pages: [(Route, String, String)] = [
            (.tasks, "Scheduled", "clock"), (.commands, "Skills", "command"), (.archive, "Archive", "archivebox"),
        ]
        let open = pages.first { $0.0 == store.route }
        Menu {
            ForEach(pages, id: \.0) { page in
                Button(page.1, systemImage: page.2) { store.go(page.0) }
            }
            Button("Usage", systemImage: "square.grid.3x3.fill") {
                store.settingsTab = .usage
                store.go(.settings)
            }
        } label: {
            StripTile(symbol: open?.2 ?? "ellipsis", title: open?.1 ?? "More", selected: open != nil)
        }
        .menuStyle(.button)
        .buttonStyle(RowButton(selected: open != nil, radius: 10))
        .menuIndicator(.hidden)
        .accessibilityLabel(open.map { "More, \($0.1)" } ?? "More")
    }
}

struct ModeSwitch: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            segment("bubble.left.and.bubble.right", "Chat", store.chatMode) { store.setChatMode(true) }
            segment("chevron.left.forwardslash.chevron.right", "Code", !store.chatMode) { store.setChatMode(false) }
        }
        .background(Theme.track, in: .rect(cornerRadius: 8))
    }

    private func segment(_ symbol: String, _ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12.5))
                .frame(width: 34, height: 27)
                .background(on ? Theme.segment : .clear, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? Theme.text : Theme.muted)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct Footer: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 2) {
            Menu {
                Picker("Appearance", selection: Bindable(store).look) {
                    ForEach(Look.allCases) { Text($0.title).tag($0) }
                }
                Button("Show bax Folder in Finder") {
                    if let home = store.hello?.home {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: home)])
                    }
                }
            } label: {
                HStack(spacing: 9) {
                    Ghost(pixel: 1.25, mood: store.byID.values.contains(where: \.running) ? .working : .idle)
                    Text(ModelName.short(store.hello?.model)).foregroundStyle(Theme.muted).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            UsageButton()
            IconButton(symbol: "gearshape", help: "Settings", active: store.route == .settings) { store.go(.settings) }
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .frame(height: 46)
    }
}

struct SessionLists: View {
    @Environment(Store.self) private var store

    var body: some View {
        if !store.pinned.isEmpty {
            SessionSection(id: "pinned", title: "Pinned", sessions: store.pinned)
        }
        if !store.rooms.isEmpty {
            SessionSection(id: "rooms", title: "Group chats", sessions: store.rooms)
        }
        if store.chatMode {
            if !store.chats.isEmpty {
                SessionSection(id: "chats", title: "Chats", sessions: store.chats)
            }
        } else {
            ForEach(store.groups) { group in
                SessionSection(id: group.id, title: group.name, sessions: group.sessions)
            }
        }
    }
}

struct SessionSection: View {
    @Environment(Store.self) private var store
    let id: String
    let title: String
    let sessions: [Summary]

    var body: some View {
        let closed = store.collapsed.contains(id)
        VStack(alignment: .leading, spacing: 2) {
            Button {
                if closed { store.collapsed.remove(id) } else { store.collapsed.insert(id) }
            } label: {
                HStack(spacing: 6) {
                    Text(title).lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(closed ? -90 : 0))
                    Spacer(minLength: 0)
                }
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.leading, 9)
            .frame(height: 26)
            .help(id.hasPrefix("/") ? id : title)
            if !closed {
                ForEach(sessions) { session in
                    SessionRow(session: session)
                }
            }
        }
        .padding(.top, 20)
        .animation(.easeOut(duration: 0.15), value: closed)
    }
}

struct SessionRow: View {
    @Environment(Store.self) private var store
    @State private var renaming = false
    @State private var name = ""
    @State private var hovering = false
    @State private var targeted = false
    let session: Summary

    var body: some View {
        let talk = store.byID[session.id]
        let selected = talk.map { store.route == .talk($0.key) } ?? false
        Button {
            store.open(session.id)
        } label: {
            HStack(spacing: 6) {
                if !session.members.isEmpty {
                    GhostRow(scarves: session.members.prefix(3).indices.map(Scarf.helper), pixel: 0.75).padding(.trailing, 2)
                }
                if session.root != nil {
                    Image(systemName: "arrow.triangle.branch").font(.system(size: 10)).foregroundStyle(Theme.muted).help("Works in its own git worktree")
                }
                Text(session.title.isEmpty ? "Untitled" : session.title)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                if hovering || selected {
                    Menu {
                        SessionActions(id: session.id, cwd: session.chat ? nil : session.cwd) { startRename() }
                    } label: {
                        Image(systemName: "ellipsis").font(.system(size: 12)).frame(width: 20, height: 20)
                    }
                    .menuStyle(.button)
                    .buttonStyle(.plain)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("Session actions")
                }
                SessionBadge(talk: talk)
            }
            .padding(.horizontal, 9)
            .frame(height: 31)
        }
        .buttonStyle(RowButton(selected: selected))
        .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(targeted ? Theme.accent : .clear, lineWidth: 1.5) }
        .onHover { hovering = $0 }
        .draggable(session.id)
        .dropDestination(for: String.self) { ids, _ in
            guard let id = ids.first else { return false }
            store.join(id, session.id)
            return true
        } isTargeted: { targeted = $0 }
        .contextMenu {
            SessionActions(id: session.id, cwd: session.chat ? nil : session.cwd) { startRename() }
        }
        .alert("Rename session", isPresented: $renaming) {
            TextField("Name", text: $name)
            Button("Rename") { store.rename(session.id, to: name) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func startRename() {
        name = session.title
        renaming = true
    }
}

struct SessionBadge: View {
    let talk: Conversation?

    var body: some View {
        if let talk {
            if !talk.questions.isEmpty {
                Circle().fill(Theme.waiting).frame(width: 7, height: 7).accessibilityLabel("Waiting for you")
            } else if talk.running {
                Spinner()
            } else if talk.unread {
                Circle().fill(Theme.accent).frame(width: 7, height: 7).accessibilityLabel("Finished")
            }
        }
    }
}

struct SessionActions: View {
    @Environment(Store.self) private var store
    let id: String
    let cwd: String?
    let rename: () -> Void

    var body: some View {
        Button(store.pins.contains(id) ? "Unpin" : "Pin") { store.togglePin(id) }
        Button("Rename…", action: rename)
        let members = store.sessions.first { $0.id == id }?.members ?? []
        if members.isEmpty {
            Button("Add to Group Chat…") { store.gathering = GroupDraft(chosen: [id]) }
        } else {
            Button("Edit Members…") { store.gathering = GroupDraft(session: id, chosen: members) }
        }
        if members.isEmpty {
            let own = store.sessions.first { $0.id == id }?.project
            Menu("Move to Project") {
                ForEach(store.projects) { project in
                    Button { store.move(id, to: project) } label: { if own == project.id { Label(project.name, systemImage: "checkmark") } else { Text(project.name) } }
                }
                if !store.projects.isEmpty { Divider() }
                if store.project(own) != nil { Button("Take Out of the Project") { store.move(id, to: nil) } }
                Button("Open Projects…") { store.go(.projects) }
            }
        }
        if members.isEmpty, let talk = store.byID[id], talk.loaded {
            Button("Compact") { store.compact(talk) }.disabled(talk.running)
        }
        if let cwd {
            Button("Show Folder in Finder") {
                NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: cwd)])
            }
        }
        if members.isEmpty { Button("Copy Terminal Command") {
            let quoted = "'\((cwd ?? NSHomeDirectory()).replacing("'", with: "'\\''"))'"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString("cd \(quoted) && bax -r \(id)", forType: .string)
            store.tell("Copied. Paste it in a terminal to continue there.")
        } }
        Divider()
        let away = store.sessions.first { $0.id == id }?.archived == true
        Button(away ? "Restore from Archive" : "Archive") { store.archive([id], !away) }
        Button("Move to Trash", role: .destructive) { store.trash(id) }
    }
}

struct ContextRing: View {
    let used: Int
    let limit: Int

    var body: some View {
        let part = min(Double(used) / Double(limit), 1)
        Circle()
            .stroke(Theme.border, lineWidth: 2)
            .overlay {
                Circle()
                    .trim(from: 0, to: part)
                    .stroke(Theme.text, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 13, height: 13)
            .accessibilityLabel("Context \(part.formatted(.percent.precision(.fractionLength(0))))")
    }
}
