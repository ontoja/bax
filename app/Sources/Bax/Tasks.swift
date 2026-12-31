import AppKit
import ServiceManagement
import SwiftUI

enum Repeat: String, Codable, CaseIterable, Identifiable {
    case once, hourly, daily, weekdays, weekly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .once: "Once"
        case .hourly: "Every hour"
        case .daily: "Every day"
        case .weekdays: "On weekdays"
        case .weekly: "Every week"
        }
    }
}

nonisolated struct Chore: Codable, Equatable, Identifiable, Sendable {
    var id = ""
    var name = ""
    var prompt = ""
    var `repeat` = Repeat.daily
    var time = "09:00"
    var date: String?
    var day = 0
    var chat = true
    var cwd = ""
    var worktree = false
    var project: String?
    var model = ""
    var effort = "auto"
    var mode = "ask"
    var on = true
    var session: String?
    var ran: Int?
    var problem: String?
    var next: Int?

    @MainActor var when: String {
        switch `repeat` {
        case .once: "Once"
        case .hourly: "Every hour at :\(time.suffix(2))"
        case .weekly: "\(Calendar.current.weekdaySymbols[(day + 1) % 7])s at \(time)"
        default: "\(`repeat`.title) at \(time)"
        }
    }
}

struct TasksPage: View {
    @Environment(Store.self) private var store
    @State private var editing: Chore?
    @State private var opens = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(spacing: 0) {
            Header { Text("Scheduled") } trailing: {
                Button("New task") { editing = store.newChore() }.buttonStyle(PillButton())
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    PageTitle(title: "Work that starts itself", about: "Pick a time and bax begins in a new conversation. The Mac has to be on and bax open, a window is not needed.")
                    DayHero(clocks: clocks) { clock in editing = store.chores.first { $0.id == clock.id } ?? idea(clock) }
                    if !store.chores.isEmpty {
                        SettingsGroup(title: "Your tasks", note: "A missed time runs once when bax opens again.") {
                            ForEach(store.chores) { chore in ChoreRow(chore: chore, clock: clock(chore)) { editing = chore } }
                        }
                    }
                    Toggle(isOn: $opens) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Open bax when you log in")
                            Text("So tasks also run after a restart").font(Theme.small).foregroundStyle(Theme.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .onChange(of: opens) { _, on in setLogin(on) }
                }
                .frame(maxWidth: 940, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .task { await store.refreshChores() }
        .sheet(item: $editing) { chore in ChoreEditor(draft: chore) { editing = nil } }
    }

    private var clocks: [DayClock] {
        guard store.chores.isEmpty else { return store.chores.map(clock) }
        return [
            DayClock(id: "Morning review", name: "Morning review", when: "Try it at 08:30", hour: 8.5, offer: true),
            DayClock(id: "Midday mail", name: "Midday mail", when: "Try it at 12:00", hour: 12, offer: true),
            DayClock(id: "Evening summary", name: "Evening summary", when: "Try it at 18:00", hour: 18, offer: true),
        ]
    }

    private func clock(_ chore: Chore) -> DayClock {
        let parts = chore.time.split(separator: ":").compactMap { Double($0) }
        var hour = (parts.first ?? 9) + (parts.last ?? 0) / 60
        if chore.repeat == .hourly, let next = chore.next {
            hour = Double(Calendar.current.component(.hour, from: Date(timeIntervalSince1970: Double(next)))) + (parts.last ?? 0) / 60
        }
        let first = store.chores.filter(\.on).compactMap(\.next).min()
        return DayClock(
            id: chore.id, name: chore.name, when: chore.on ? chore.when : "Off", hour: hour, on: chore.on, next: chore.on && chore.next != nil && chore.next == first,
            hourly: chore.on && chore.repeat == .hourly
        )
    }

    private func idea(_ clock: DayClock) -> Chore {
        var chore = store.newChore()
        chore.name = clock.name
        chore.time = String(format: "%02d:%02d", Int(clock.hour), Int((clock.hour * 60).truncatingRemainder(dividingBy: 60)))
        chore.repeat = .weekdays
        chore.prompt = switch clock.name {
        case "Morning review": "Look at what changed since yesterday and tell me the three things to start with."
        case "Midday mail": "Sum up the new mail from this morning and say which messages need an answer."
        default: "Sum up what we did today and save the important parts in the brain."
        }
        return chore
    }

    private func setLogin(_ on: Bool) {
        let service = SMAppService.mainApp
        guard on != (service.status == .enabled) else { return }
        do {
            if on { try service.register() } else { try service.unregister() }
        } catch {
            store.tell(error.localizedDescription)
        }
        opens = service.status == .enabled
        if on, service.status == .requiresApproval { SMAppService.openSystemSettingsLoginItems() }
    }
}

private struct ChoreRow: View {
    @Environment(Store.self) private var store
    let chore: Chore
    let clock: DayClock
    let edit: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            ClockIcon(clock: clock)
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(chore.name).fontWeight(.medium)
                    Text(detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                    if let problem = chore.problem {
                        Text(problem.prefix(1).capitalized + problem.dropFirst()).font(Theme.small).foregroundStyle(Theme.removed).lineLimit(2)
                    }
                }
                .opacity(chore.on ? 1 : 0.6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if let session = chore.session, store.sessions.contains(where: { $0.id == session }) {
                Button("Last run") { store.open(session) }.buttonStyle(PillButton())
            }
            Button("Run now") { Task { await store.runChore(chore) } }.buttonStyle(PillButton())
            Toggle("Run \(chore.name)", isOn: Binding(get: { chore.on }, set: { on in Task { await store.changeChore(chore, ["on": on]) } }))
                .toggleStyle(.switch)
                .controlSize(.mini)
                .labelsHidden()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .contextMenu {
            Button("Edit…", action: edit)
            Button("Delete", role: .destructive) { Task { await store.changeChore(chore, [:]) } }
        }
    }

    private var detail: String {
        let place = chore.chat ? store.project(chore.project)?.name ?? "chat" : URL(fileURLWithPath: chore.cwd).lastPathComponent
        let next = chore.next.map {
            "next \(Date(timeIntervalSince1970: Double($0)).formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated).hour().minute()))"
        }
        return [chore.when, place, next ?? "off"].joined(separator: ", ")
    }
}

struct ChoreEditor: View {
    @Environment(Store.self) private var store
    @State var draft: Chore
    @State private var moment = Date.now
    @State private var problem: String?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(title: draft.id.isEmpty ? "New task" : "Edit task", detail: "bax starts it on its own, in a new conversation.")
                .padding(.horizontal, 24)
                .padding(.top, 22)
            Form {
                Section {
                    TextField("Name", text: $draft.name, prompt: Text("Morning review"))
                    TextField("What to do", text: $draft.prompt, prompt: Text("Check what changed in the repo since yesterday and sum it up"), axis: .vertical).lineLimit(3...8)
                }
                Section {
                    LabeledContent("Repeat") { PillPicker(title: "Repeat", items: Repeat.allCases, chosen: $draft.repeat, name: \.title) }
                    if draft.repeat == .weekly {
                        LabeledContent("Day") {
                            PillPicker(title: "Day", items: Array(0 ..< 7), chosen: $draft.day) { Calendar.current.weekdaySymbols[($0 + 1) % 7] }
                        }
                    }
                    if draft.repeat == .hourly {
                        LabeledContent("Minute") { PillPicker(title: "Minute", items: minutes, chosen: minute) { ":" + String(format: "%02d", $0) } }
                    } else {
                        DatePicker(draft.repeat == .once ? "When" : "Time", selection: $moment, displayedComponents: draft.repeat == .once ? [.date, .hourAndMinute] : .hourAndMinute)
                    }
                }
                Section {
                    LabeledContent("Where") { PillPicker(title: "Where", items: [true, false], chosen: $draft.chat) { $0 ? "Chat" : "Folder" } }
                    if !draft.chat {
                        LabeledContent("Folder") {
                            HStack {
                                Text(draft.cwd.isEmpty ? "None" : URL(fileURLWithPath: draft.cwd).lastPathComponent).foregroundStyle(Theme.muted).help(draft.cwd)
                                Button("Choose…", action: choose).buttonStyle(PillButton())
                            }
                        }
                        Toggle("Work in a separate git worktree", isOn: $draft.worktree)
                        LabeledContent("Permissions") {
                            PillPicker(title: "Permissions", items: Mode.allCases.map(\.rawValue), chosen: $draft.mode) { Mode(rawValue: $0)?.title ?? $0 }
                        }
                        Text(draft.mode == "auto" ? "Nothing asks you, also when you are away. Choose this only for tasks you trust." : "When bax needs your OK, it waits and sends a notification.")
                            .font(Theme.small)
                            .foregroundStyle(Theme.muted)
                    }
                    if !store.projects.isEmpty {
                        LabeledContent("Project") {
                            PillPicker(title: "Project", items: [nil] + store.projects.map { Optional($0.id) }, chosen: $draft.project) { id in
                                store.projects.first { $0.id == id }?.name ?? "None"
                            }
                        }
                    }
                    LabeledContent("Model") {
                        PillMenu(title: "Model", shown: ModelName.short(draft.model)) {
                            Picker("Model", selection: $draft.model) {
                                if !known.contains(draft.model) { Text(ModelName.short(draft.model)).tag(draft.model) }
                                ForEach(store.models) { list in
                                    Section(list.provider) {
                                        ForEach(list.models, id: \.self) { Text(ModelName.short("\(list.provider)/\($0)")).tag("\(list.provider)/\($0)") }
                                    }
                                }
                            }
                            .pickerStyle(.inline)
                            .labelsHidden()
                        }
                    }
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            SheetFooter(problem: problem, confirm: "Save task", close: close, action: save)
        }
        .frame(width: 560, height: 620)
        .onAppear {
            let day = draft.date ?? Self.format("yyyy-MM-dd").string(from: .now)
            moment = Self.format("yyyy-MM-dd HH:mm").date(from: "\(day) \(draft.time)") ?? .now
        }
    }

    private var known: Set<String> { Set(store.models.flatMap { list in list.models.map { "\(list.provider)/\($0)" } }) }
    private var minute: Binding<Int> {
        Binding(get: { Calendar.current.component(.minute, from: moment) }, set: { moment = Calendar.current.date(bySetting: .minute, value: $0, of: moment) ?? moment })
    }
    private var minutes: [Int] { Array(Set(stride(from: 0, to: 60, by: 5)).union([minute.wrappedValue])).sorted() }

    private static func format(_ text: String) -> DateFormatter {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = text
        return format
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        if panel.runModal() == .OK, let url = panel.url { draft.cwd = url.path }
    }

    private func save() async {
        var chore = draft
        chore.time = Self.format("HH:mm").string(from: moment)
        chore.date = chore.repeat == .once ? Self.format("yyyy-MM-dd").string(from: moment) : nil
        chore.on = true
        do {
            try await store.saveChore(chore)
            close()
        } catch {
            problem = error.localizedDescription
        }
    }
}

extension Store {
    func newChore() -> Chore {
        let folder = fresh.isChat ? "" : fresh.cwd
        return Chore(chat: fresh.isChat, cwd: folder, model: hello?.model ?? "", effort: hello?.effort ?? "auto", mode: hello?.mode ?? "ask")
    }

    func refreshChores() async {
        if let list: [Chore] = try? await engine.call("tasks") { chores = list }
    }

    func saveChore(_ chore: Chore) async throws {
        let data = try JSONEncoder().encode(chore)
        let params = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
        chores = try await engine.call("task_save", params)
        notifier.ask()
    }

    func changeChore(_ chore: Chore, _ change: [String: Any]) async {
        await attempt { chores = try await engine.call("task_change", change.merging(["id": chore.id]) { a, _ in a }) }
    }

    func runChore(_ chore: Chore) async {
        await attempt {
            let id: String = try await engine.call("task_run", ["id": chore.id])
            await refreshSessions()
            await refreshChores()
            open(id)
        }
    }

    func choreFailed(_ event: Event) {
        let text = event.error ?? ""
        notifier.send(Alert(kind: .done, session: "scheduled", title: "\(event.title ?? "A task") did not start", body: text))
        Task { await refreshChores() }
    }
}
