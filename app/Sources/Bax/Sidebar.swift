import SwiftUI

struct Rail: View {
    static let width: CGFloat = 80

    @Environment(Store.self) private var store
    @State private var happy = false

    var body: some View {
        VStack(spacing: 3) {
            Color.clear.frame(height: Theme.header + 2).contentShape(.rect).gesture(WindowDragGesture())
            Button {
                store.newTalk()
                greet()
            } label: {
                Ghost(pixel: 2, mood: mood)
                    .frame(width: 60, height: 52)
                    .background(store.route == .home ? Theme.main : .clear, in: .rect(cornerRadius: 16))
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("New session, ⌘N")
            .accessibilityLabel("New session")
            .padding(.bottom, 8)
            RailButton(symbol: "bubble.left.and.bubble.right", title: "Group", help: "New group chat") { store.gathering = GroupDraft() }
            RailButton(symbol: "square.stack", title: "Projects", selected: store.inProjects) { store.go(.projects) }
            RailButton(symbol: "books.vertical", title: "Brain", selected: store.route == .brain) { store.go(.brain) }
            RailButton(symbol: "powerplug", title: "Plugs", help: "Apps and MCP servers", selected: store.route == .servers) { store.go(.servers) }
            RailButton(symbol: "paintbrush.pointed", title: "Creations", selected: store.route == .artifacts) { store.go(.artifacts) }
            RailButton(symbol: "shippingbox", title: "Models", help: "Model Library", selected: inShelf) { store.go(.shelf) }
            MoreButton()
            Spacer(minLength: 8)
            UsageButton()
            RailButton(symbol: "gearshape", title: "Settings", selected: store.route == .settings) { store.go(.settings) }
        }
        .padding(.bottom, 10)
        .frame(width: Self.width)
        .frame(maxHeight: .infinity)
    }

    private var inShelf: Bool {
        if case .model = store.route { return true }
        return store.route == .shelf
    }

    private var mood: Ghost.Mood {
        if happy { return .happy }
        return store.byID.values.contains(where: \.running) ? .working : .idle
    }

    private func greet() {
        happy = true
        Task {
            try? await Task.sleep(for: .seconds(0.9))
            happy = false
        }
    }
}

struct RailButton: View {
    let symbol: String
    let title: String
    var help = ""
    var selected = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { RailLabel(symbol: symbol, title: title, selected: selected) }
            .buttonStyle(.plain)
            .help(help.isEmpty ? title : help)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct RailLabel: View {
    let symbol: String
    let title: String
    var selected = false
    @State private var hovering = false

    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 46, height: 28)
                .background(selected ? Theme.accent : hovering ? Theme.hover : .clear, in: .capsule)
                .foregroundStyle(selected ? Theme.onAccent : Theme.text)
            Text(title).font(.system(size: 10.5, weight: selected ? .semibold : .medium, design: .rounded)).foregroundStyle(selected ? Theme.text : Theme.muted)
        }
        .frame(width: 66, height: 50)
        .contentShape(.rect)
        .onHover { hovering = $0 }
    }
}

struct MoreButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        let pages: [(Route, String, String)] = [
            (.tasks, "Scheduled", "clock"), (.commands, "Skills and Commands", "command"), (.archive, "Archive", "archivebox"),
        ]
        Menu {
            ForEach(pages, id: \.0) { page in
                Button(page.1, systemImage: page.2) { store.go(page.0) }
            }
            Button("Usage", systemImage: "square.grid.3x3.fill") {
                store.settingsTab = .usage
                store.go(.settings)
            }
            Divider()
            Picker("Appearance", selection: Bindable(store).look) {
                ForEach(Look.allCases) { Text($0.title).tag($0) }
            }
            Button("Show bax Folder in Finder") {
                if let home = store.hello?.home {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: home)])
                }
            }
        } label: {
            RailLabel(symbol: "ellipsis", title: "More", selected: pages.contains { $0.0 == store.route })
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
    }
}

struct SessionPanel: View {
    @Environment(Store.self) private var store

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Text("Sessions").font(.system(size: 17, weight: .bold, design: .rounded)).accessibilityAddTraits(.isHeader)
                Spacer()
                WindowButtons()
            }
            .padding(.leading, 13)
            .padding(.trailing, 4)
            .frame(height: Theme.header + 8)
            .background {
                Color.clear.contentShape(.rect).gesture(WindowDragGesture())
            }
            VStack(spacing: 8) {
                Button { store.searching = true } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium))
                        Text("Search")
                        Spacer(minLength: 0)
                        Text("⌘K").font(Theme.small)
                    }
                    .foregroundStyle(Theme.muted)
                    .padding(.horizontal, 12)
                    .frame(height: 32)
                    .background(Theme.main, in: .capsule)
                    .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                ModeSwitch()
            }
            .padding(.horizontal, 8)
            .padding(.top, 4)
            ScrollView {
                VStack(alignment: .leading, spacing: 2) { SessionLists() }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 16)
            }
            .scrollIndicators(.never)
        }
    }
}

struct ModeSwitch: View {
    @Environment(Store.self) private var store
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            segment("Code", !store.chatMode) { store.setChatMode(false) }
            segment("Chat", store.chatMode) { store.setChatMode(true) }
        }
        .padding(3)
        .background(Theme.track, in: .capsule)
    }

    private func segment(_ title: String, _ on: Bool, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.snappy(duration: 0.22)) { action() }
        } label: {
            Text(title)
                .font(.system(size: 12.5, weight: .semibold, design: .rounded))
                .frame(maxWidth: .infinity)
                .frame(height: 26)
                .background { if on { Capsule().fill(Theme.segment).matchedGeometryEffect(id: "on", in: space) } }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(on ? Theme.text : Theme.muted)
        .accessibilityAddTraits(on ? .isSelected : [])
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
