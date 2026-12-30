import AppKit
import SwiftUI

nonisolated struct ProjectFile: Decodable, Equatable, Identifiable, Sendable {
    let name: String
    let size: Int
    var id: String { name }
}

nonisolated struct Project: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    var name: String
    var folder: String?
    var instructions: String
    let updated: Int
    let files: [ProjectFile]
    let path: String
}

struct ProjectsPage: View {
    @Environment(Store.self) private var store
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            Header { Text("Projects") } trailing: {
                Button("New project") { start() }.buttonStyle(PillButton())
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    PageTitle(title: "A home for every project", about: "Conversations, files and instructions for one thing live together. A house grows with its conversations.")
                    StreetHero(houses: store.projects.map(house) + lots) { house in
                        if house.lot { start(house.id == "new" ? "" : house.name) } else { store.go(.project(house.id)) }
                    }
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                        ForEach(store.projects) { project in
                            ProjectCard(project: project, house: house(project)) { store.go(.project(project.id)) }
                                .contextMenu { Button("Move to Trash", role: .destructive) { store.trashProject(project) } }
                        }
                    }
                }
                .frame(maxWidth: 940, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .task { await store.refreshProjects() }
        .alert("New project", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Create") { store.newProject(name) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var lots: [House] {
        if !store.projects.isEmpty { return [House(id: "new", name: "New project", note: "Build a house", lot: true)] }
        return ["Website", "School", "Trip", "Side business", "Home", "Reading"].map { House(id: $0, name: $0, note: "Build a house", lot: true) }
    }

    private func start(_ idea: String = "") {
        name = idea
        naming = true
    }

    private func house(_ project: Project) -> House { store.house(project) }
}

private struct ProjectCard: View {
    @State private var hovering = false
    let project: Project
    let house: House
    let open: () -> Void

    private var files: String {
        project.files.isEmpty ? "" : project.files.count == 1 ? ", 1 file" : ", \(project.files.count) files"
    }

    var body: some View {
        Button(action: open) {
            HStack(alignment: .bottom, spacing: 16) {
                HouseIcon(house: house, open: hovering).frame(height: 58, alignment: .bottom)
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.system(size: 17, weight: .semibold, design: .rounded)).lineLimit(1)
                    Text(project.instructions.isEmpty ? "No instructions yet" : project.instructions).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(1)
                    Text(house.note + files).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(16)
            .background(hovering ? Theme.raised : Theme.card, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct ProjectPage: View {
    @Environment(Store.self) private var store
    @State private var instructions = ""
    @State private var name = ""
    @State private var targeted = false
    let project: Project

    var body: some View {
        VStack(spacing: 0) {
            Header {
                HStack(spacing: 6) {
                    Button("Projects") { store.go(.projects) }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint)
                    Text(project.name).lineLimit(1)
                }
            } trailing: {
                Menu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: project.path)]) }
                    Button("Move to Trash", role: .destructive) { store.trashProject(project) }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12)).frame(width: 26, height: 24).contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(RowButton(radius: 7))
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("Project actions")
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 28) {
                    HStack(alignment: .bottom, spacing: 16) {
                        HouseIcon(house: store.house(project), open: true)
                        TextField("Name", text: $name)
                            .textFieldStyle(.plain)
                            .font(.system(size: 32, weight: .semibold, design: .rounded))
                            .onSubmit(save)
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Composer(talk: store.fresh, tall: true)
                        ComposerBar(talk: store.fresh, editable: true)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .top, spacing: 32) {
                            conversations.frame(minWidth: 300, maxWidth: .infinity)
                            sources.frame(width: 300)
                        }
                        VStack(alignment: .leading, spacing: 28) {
                            sources
                            conversations
                        }
                    }
                }
                .frame(maxWidth: 860, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            name = project.name
            instructions = project.instructions
            store.enter(project)
        }
        .onDisappear(perform: save)
        .task(id: instructions) {
            try? await Task.sleep(for: .seconds(0.8))
            if !Task.isCancelled { save() }
        }
    }

    private var conversations: some View {
        let list = store.sessions.filter { $0.project == project.id }
        return VStack(alignment: .leading, spacing: 6) {
            Text("Conversations").font(.system(size: 17, weight: .semibold, design: .rounded)).padding(.bottom, 4)
            if list.isEmpty {
                Text("Start one above, or move one here from the list on the left with right click.").font(Theme.small).foregroundStyle(Theme.muted)
            }
            ForEach(list) { SessionRow(session: $0).padding(.horizontal, -9) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sources: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Instructions").font(.system(size: 17, weight: .semibold, design: .rounded))
                TextField("What should bax always know or do here?", text: $instructions, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(4...16)
                    .padding(12)
                    .background(Theme.raised, in: .rect(cornerRadius: 14))
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Files").font(.system(size: 17, weight: .semibold, design: .rounded))
                    Spacer()
                    Button("Add") { store.chooseProjectFiles(project) }.buttonStyle(PillButton())
                }
                if project.files.isEmpty {
                    Text("Drop text files, PDFs or pictures here. bax reads them when they matter.").font(Theme.small).foregroundStyle(Theme.muted)
                }
                ForEach(project.files) { file in
                    HStack(spacing: 8) {
                        Text(file.name).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 4)
                        Text(file.size.formatted(.byteCount(style: .file))).foregroundStyle(Theme.muted)
                        Button { store.trashProjectFile(file, of: project) } label: {
                            Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 18, height: 18).contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(file.name)")
                    }
                    .font(Theme.small)
                    .frame(height: 24)
                }
            }
            .padding(targeted ? 10 : 0)
            .background(targeted ? Theme.accent.opacity(0.1) : .clear, in: .rect(cornerRadius: 14))
            .contentShape(.rect)
            .dropDestination(for: URL.self) { urls, _ in
                store.addFiles(urls.filter(\.isFileURL), to: project)
                return true
            } isTargeted: { targeted = $0 }
            VStack(alignment: .leading, spacing: 8) {
                Text("Folder").font(.system(size: 17, weight: .semibold, design: .rounded))
                HStack(spacing: 8) {
                    Text(project.folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "No folder, new conversations are chats").foregroundStyle(Theme.muted).lineLimit(2)
                    Spacer(minLength: 4)
                    if project.folder != nil { Button("Remove") { store.setProjectFolder(nil, of: project) }.buttonStyle(PillButton()) }
                    Button("Choose") { store.chooseProjectFolder(project) }.buttonStyle(PillButton())
                }
                .font(Theme.small)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func save() {
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let now = store.projects.first(where: { $0.id == project.id }) else { return }
        guard !title.isEmpty, title != now.name || instructions != now.instructions else { return }
        store.saveProject(now, name: title, instructions: instructions, folder: now.folder)
    }
}

extension Store {
    func project(_ id: String?) -> Project? { projects.first { $0.id == id } }

    func house(_ project: Project) -> House {
        let chats = sessions.filter { $0.project == project.id }
        return House(
            id: project.id, name: project.name, note: chats.count == 1 ? "1 conversation" : "\(chats.count) conversations", chats: chats.count,
            working: chats.contains { byID[$0.id]?.running == true }
        )
    }

    func refreshProjects() async {
        if let list: [Project] = try? await engine.call("projects") { projects = list }
    }

    private func keep(_ project: Project) {
        if let at = projects.firstIndex(where: { $0.id == project.id }) { projects[at] = project } else { projects.insert(project, at: 0) }
    }

    func newProject(_ name: String) {
        Task {
            await attempt {
                let made: Project = try await engine.call("project_save", ["name": name])
                keep(made)
                go(.project(made.id))
            }
        }
    }

    func saveProject(_ project: Project, name: String, instructions: String, folder: String?) {
        Task {
            await attempt {
                let saved: Project = try await engine.call("project_save", ["id": project.id, "name": name, "instructions": instructions, "folder": folder ?? ""])
                keep(saved)
                if case .project(saved.id) = route, saved.folder != project.folder { enter(saved) }
            }
        }
    }

    func setProjectFolder(_ folder: String?, of project: Project) {
        saveProject(project, name: project.name, instructions: project.instructions, folder: folder)
    }

    func chooseProjectFolder(_ project: Project) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url { setProjectFolder(url.path, of: project) }
    }

    func chooseProjectFiles(_ project: Project) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.prompt = "Add"
        if panel.runModal() == .OK { addFiles(panel.urls, to: project) }
    }

    func addFiles(_ files: [URL], to project: Project) {
        guard !files.isEmpty else { return }
        Task { await attempt { keep(try await engine.call("project_add", ["id": project.id, "paths": files.map(\.path)])) } }
    }

    func trashProjectFile(_ file: ProjectFile, of project: Project) {
        Task {
            await attempt {
                let path: String = try await engine.call("project_file", ["id": project.id, "name": file.name])
                try FileManager.default.trashItem(at: URL(fileURLWithPath: path), resultingItemURL: nil)
                await refreshProjects()
            }
        }
    }

    func trashProject(_ project: Project) {
        Task {
            await attempt {
                try FileManager.default.trashItem(at: URL(fileURLWithPath: project.path), resultingItemURL: nil)
                projects.removeAll { $0.id == project.id }
                if fresh.project == project.id { fresh.project = nil }
                if case .project(project.id) = route { go(.projects) }
                tell("Moved to the Trash. Its conversations stay.")
            }
        }
    }

    func enter(_ project: Project) {
        fresh.project = project.id
        fresh.isChat = project.folder == nil
        if let folder = project.folder { fresh.cwd = folder }
        Task { await refreshPlace() }
    }

    func move(_ session: String, to project: Project?) {
        Task {
            await attempt {
                try await engine.run("session_project", ["session": session, "project": project?.id ?? NSNull()])
                byID[session]?.project = project?.id
                if let at = sessions.firstIndex(where: { $0.id == session }) { sessions[at].project = project?.id }
                tell(project.map { "Moved to \($0.name)" } ?? "Taken out of the project")
            }
        }
    }
}
