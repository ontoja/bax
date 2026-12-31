import AppKit
import SwiftUI

nonisolated struct Skill: Decodable, Equatable, Identifiable, Sendable {
    let name: String
    let about: String
    let body: String
    let path: String
    let on: Bool
    let global: Bool
    var id: String { path }
}

enum LibraryTab: String, CaseIterable, Identifiable {
    case skills, commands
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

struct LibraryPage: View {
    @Environment(Store.self) private var store
    @State private var tab = LibraryTab.skills
    @State private var command: CommandsPage.Draft?
    @State private var skill: SkillDraft?

    var body: some View {
        VStack(spacing: 0) {
            Header {
                PillTabs(items: LibraryTab.allCases, chosen: tab, title: \.title) { tab = $0 }
            } trailing: {
                if tab == .commands {
                    Button("New command") { command = .init() }.buttonStyle(PillButton())
                } else {
                    Button("Import…") { store.chooseSkill() }.buttonStyle(PillButton())
                    Button("New skill") { skill = .init() }.buttonStyle(PillButton())
                }
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            if tab == .commands { CommandsPage(editing: $command) } else { SkillsPage(editing: $skill) }
        }
    }
}

struct SkillDraft: Identifiable {
    let id = UUID()
    var name = ""
    var about = ""
    var body = ""
    var path: String?
}

struct SkillsPage: View {
    @Environment(Store.self) private var store
    @Binding var editing: SkillDraft?

    private static let ideas = [
        SkillDraft(name: "release-notes", about: "Writing release notes or a changelog"),
        SkillDraft(name: "code-review", about: "Reviewing a change before it is merged"),
        SkillDraft(name: "design-rules", about: "Building or changing a screen"),
        SkillDraft(name: "reply-to-mail", about: "Answering an email in my voice"),
        SkillDraft(name: "plan-a-week", about: "Planning tasks for the coming week"),
        SkillDraft(name: "tidy-notes", about: "Sorting and shortening notes"),
    ]

    private var cards: [TrickCard] {
        let mine = store.skills.map { TrickCard(id: $0.id, name: $0.name, note: $0.on ? "On" : "Off", on: $0.on) }
        let known = Set(store.skills.map(\.name))
        return mine + Self.ideas.filter { !known.contains($0.name) }.map { TrickCard(id: $0.name, name: $0.name, note: "Write it", slot: true) }
    }

    private func edit(_ skill: Skill) -> SkillDraft { SkillDraft(name: skill.name, about: skill.about, body: skill.body, path: skill.path) }

    private var claude: String? {
        let path = NSHomeDirectory() + "/.claude/skills"
        guard let names = try? FileManager.default.contentsOfDirectory(atPath: path) else { return nil }
        let known = Set(store.skills.map(\.name))
        let new = names.contains { !known.contains($0.lowercased()) && FileManager.default.fileExists(atPath: "\(path)/\($0)/SKILL.md") }
        return new ? path : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                PageTitle(title: "Teach bax a trick", about: "A skill tells bax how to do one kind of work. It plays the right card by itself, or you call it with /name.")
                CardsHero(cards: cards) { card in
                    if let skill = store.skills.first(where: { $0.id == card.id }) { editing = edit(skill) } else { editing = Self.ideas.first { $0.name == card.name } ?? SkillDraft() }
                }
                if let claude {
                    HStack(spacing: 12) {
                        Text("You have skills in ~/.claude/skills that bax does not know yet.")
                        Spacer(minLength: 8)
                        Button("Copy them here") { Task { await store.importSkills(claude) } }.buttonStyle(PillButton(prominent: true))
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 10)
                    .padding(.vertical, 10)
                    .background(Theme.card, in: .rect(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.divider) }
                }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14, alignment: .top)], alignment: .leading, spacing: 14) {
                    ForEach(store.skills) { skill in SkillRow(skill: skill) { editing = edit(skill) } }
                }
            }
            .frame(maxWidth: 940, alignment: .leading)
            .padding(28)
            .frame(maxWidth: .infinity)
        }
        .task { await store.refreshSkills() }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: \.hasDirectoryPath) else { return false }
            Task { await store.importSkills(url.path) }
            return true
        }
        .sheet(item: $editing) { draft in SkillEditor(draft: draft) { editing = nil } }
    }
}

struct SkillRow: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false
    let skill: Skill
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            Button(action: edit) {
                HStack(spacing: 14) {
                    CardIcon(name: skill.name, turn: skill.on ? 1 : 0)
                        .offset(y: hovering ? -3 : 0)
                        .animation(still ? nil : .easeInOut(duration: 0.4), value: skill.on)
                        .animation(still ? nil : .bouncy(duration: 0.3), value: hovering)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(skill.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        Text(skill.about).font(.system(size: 13)).foregroundStyle(Theme.muted).lineLimit(2)
                        if !skill.global { Text("Only in this folder").font(Theme.small).foregroundStyle(Theme.muted) }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Toggle("Use \(skill.name)", isOn: Binding(get: { skill.on }, set: { on in Task { await store.toggleSkill(skill, on: on) } }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .padding(16)
        .frame(maxHeight: .infinity)
        .background(hovering ? Theme.raised : Theme.card, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
        .onHover { hovering = $0 }
        .contextMenu {
            Button("Edit…", action: edit)
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: skill.path)]) }
            Button("Move to Trash", role: .destructive) { Task { await store.trashSkill(skill) } }
        }
    }
}

struct SkillEditor: View {
    @Environment(Store.self) private var store
    @State var draft: SkillDraft
    @State private var problem: String?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(title: draft.path == nil ? "New skill" : "Edit skill", detail: "bax reads it on its own when the work fits.")
                .padding(.horizontal, 24)
                .padding(.top, 22)
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("release-notes")).disabled(draft.path != nil)
                    TextField("When to use it", text: $draft.about, prompt: Text("Writing release notes or a changelog"), axis: .vertical).lineLimit(1...4)
                }
                Section("What bax should do") {
                    TextEditor(text: $draft.body).font(Theme.mono).frame(height: 240).scrollContentBackground(.hidden)
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            SheetFooter(problem: problem, confirm: "Save skill", close: close) {
                do {
                    try await store.saveSkill(draft)
                    close()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
        .frame(width: 580, height: 590)
    }
}

extension Store {
    private var skillFolder: String { current.isChat ? "" : current.cwd }

    func refreshSkills() async {
        if let list: [Skill] = try? await engine.call("skills", ["cwd": skillFolder]) { skills = list }
    }

    func saveSkill(_ draft: SkillDraft) async throws {
        var params: [String: Any] = ["name": draft.name, "about": draft.about, "body": draft.body, "cwd": skillFolder]
        if let path = draft.path { params["path"] = path }
        skills = try await engine.call("skill_save", params)
    }

    func toggleSkill(_ skill: Skill, on: Bool) async {
        await attempt { skills = try await engine.call("skill_toggle", ["name": skill.name, "on": on, "cwd": skillFolder]) }
    }

    func importSkills(_ path: String) async {
        let before = skills.count
        await attempt {
            skills = try await engine.call("skill_import", ["path": path, "cwd": skillFolder])
            let added = skills.count - before
            tell(added == 1 ? "Added 1 skill" : "Added \(added) skills")
        }
    }

    func chooseSkill() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Import"
        panel.message = "Choose a folder with a SKILL.md file, or a folder with several skills"
        if panel.runModal() == .OK, let url = panel.url { Task { await importSkills(url.path) } }
    }

    func trashSkill(_ skill: Skill) async {
        await attempt {
            try FileManager.default.trashItem(at: URL(fileURLWithPath: skill.path), resultingItemURL: nil)
            await refreshSkills()
        }
    }
}
