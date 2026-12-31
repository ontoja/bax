import SwiftUI

struct DetailPanel: View {
    @Environment(Store.self) private var store
    let talk: Conversation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if talk.isGroup {
                    GroupPanel(talk: talk)
                    PanelDivider()
                } else {
                    PanelTitle(talk.isChat ? "Chat" : "Environment")
                }
                if !talk.isChat {
                    PanelRow(symbol: "folder", title: URL(fileURLWithPath: talk.cwd).lastPathComponent, detail: parent) {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: talk.cwd)])
                    }
                    if let place = store.place, let branch = place.branch {
                        PanelRow(symbol: "arrow.triangle.branch", title: branch, trailing: place.dirty == 0 ? "clean" : "\(place.dirty) changed")
                    }
                    InstructionsRow(talk: talk)
                }
                if let project = store.project(talk.project) {
                    PanelRow(symbol: "square.stack", title: project.name, trailing: "project") { store.go(.project(project.id)) }
                }
                PanelRow(symbol: "brain", title: "Brain", trailing: store.brain.map { $0.notes.count == 1 ? "1 note" : "\($0.notes.count.formatted()) notes" } ?? "") {
                    store.go(.brain)
                }
                if !talk.isGroup { PanelRow(symbol: "gauge.with.dots.needle.33percent", title: "Context", trailing: context) }
                PanelDivider()
                Button { store.go(.servers) } label: {
                    HStack(spacing: 8) {
                        Text("MCP servers")
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        Spacer()
                        Text(serverCount).foregroundStyle(Theme.muted)
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .frame(height: 31)
                if !talk.isChat {
                    PanelDivider()
                    HStack {
                        Text("Changes")
                        Spacer()
                        if !talk.changed.isEmpty {
                            Button("View diff") { store.showChanges(in: talk) }
                                .buttonStyle(PillButton())
                        }
                    }
                    .frame(height: 31)
                    if talk.changed.isEmpty {
                        Text("Files bax edits show up here.").font(Theme.small).foregroundStyle(Theme.muted)
                    }
                    ForEach(talk.changed) { file in
                        HStack(spacing: 7) {
                            Text(URL(fileURLWithPath: file.name).lastPathComponent).lineLimit(1)
                            Spacer(minLength: 4)
                            Text("+\(file.added)").foregroundStyle(Theme.added)
                            Text("−\(file.removed)").foregroundStyle(Theme.removed)
                        }
                        .font(.system(size: 13))
                        .frame(height: 27)
                        .help(file.path)
                    }
                }
            }
            .padding(.horizontal, 15)
            .padding(.vertical, 9)
        }
        .scrollIndicators(.never)
    }

    private var parent: String {
        let path = URL(fileURLWithPath: talk.cwd).deletingLastPathComponent().path
        let home = NSHomeDirectory()
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }

    private var context: String {
        let part = min(Double(talk.used) / Double(store.limit), 1)
        let share = part < 0.01 ? "under 1%" : part.formatted(.percent.precision(.fractionLength(0)))
        return talk.used == 0 ? "empty" : talk.guess ? "about \(share)".replacing("about under", with: "under") : share
    }

    private var serverCount: String {
        let on = store.servers.count(where: \.enabled)
        return on == 0 ? "none" : "\(on) on"
    }
}

struct InstructionsRow: View {
    @Environment(Store.self) private var store
    let talk: Conversation

    var body: some View {
        let files = store.place?.instructions ?? []
        let own = talk.cwd + "/BAX.md"
        HStack(spacing: 10) {
            Image(systemName: "note.text").font(.system(size: 13)).frame(width: 18)
            Text("Instructions")
            Spacer()
            Menu {
                ForEach(files, id: \.self) { path in
                    Button(path.replacing(NSHomeDirectory(), with: "~")) { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                }
                if !files.isEmpty { Divider() }
                if !files.contains(own) {
                    Button("Add BAX.md to This Folder") { create(own) }
                }
                Button("Import from CLAUDE.md and AGENTS.md") {
                    Task {
                        store.tell(await store.migrate().joined(separator: "\n"))
                        await store.refreshPlace()
                    }
                }
            } label: {
                Text(files.isEmpty ? "Add" : "^[\(files.count) file](inflect: true)").foregroundStyle(Theme.muted)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .frame(height: 31)
    }

    private func create(_ path: String) {
        let made = FileManager.default.createFile(atPath: path, contents: Data("# Instructions for bax\n\n".utf8))
        if made {
            NSWorkspace.shared.open(URL(fileURLWithPath: path))
        } else {
            store.tell("Could not create \(path)")
        }
        Task { await store.refreshPlace() }
    }
}

struct PanelTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).frame(height: 31)
    }
}

struct PanelDivider: View {
    var body: some View {
        Rectangle().fill(Theme.divider).frame(height: 1).padding(.vertical, 8)
    }
}

struct PanelRow: View {
    let symbol: String
    let title: String
    var detail = ""
    var trailing = ""
    var action: (() -> Void)?

    var body: some View {
        Button { action?() } label: {
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 18)
                Text("\(title)\(detail.isEmpty ? Text("") : Text("  \(detail)").foregroundStyle(Theme.muted))")
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 6)
                Text(trailing).foregroundStyle(Theme.muted)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .allowsHitTesting(action != nil)
        .frame(height: 31)
    }
}
