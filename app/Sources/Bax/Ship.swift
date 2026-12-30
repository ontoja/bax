import AppKit
import SwiftUI

nonisolated struct GitState: Decodable, Equatable, Sendable {
    let branch: String
    let base: String
    let remote: Bool
    let github: Bool
    let changed: Int
    let ahead: Int
    let pull: String?
    let risky: [String]
}

nonisolated struct GitText: Decodable, Sendable {
    let title: String
    let body: String
    let branch: String
}

nonisolated struct Committed: Decodable, Sendable {
    let id: String
    let branch: String
}

nonisolated struct PullMade: Decodable, Sendable {
    let url: String?
    let branch: String
}

@Observable
final class Shipment: Identifiable {
    enum Kind { case commit, pull }

    let id = UUID()
    let kind: Kind
    let cwd: String
    let state: GitState
    var files: [FileChange] = []
    var chosen: Set<String> = []
    var title = ""
    var body = ""
    var branch: String
    var draft = false
    var writing = false
    var busy = false
    var problem: String?
    @ObservationIgnored var suggested = ""

    init(_ kind: Kind, cwd: String, state: GitState) {
        self.kind = kind
        self.cwd = cwd
        self.state = state
        branch = state.branch
    }

    var newBranch: String? {
        let name = branch.trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name == state.branch ? nil : name
    }

    var ready: Bool {
        !title.trimmingCharacters(in: .whitespaces).isEmpty && !busy && !writing
            && (kind == .pull ? !branch.isEmpty && branch != state.base : !chosen.isEmpty)
    }
}

extension Store {
    func gitState(of talk: Conversation) async -> GitState? {
        guard !talk.isChat, !talk.isGroup else { return nil }
        return try? await engine.call("git", ["cwd": talk.cwd])
    }

    func prepare(_ kind: Shipment.Kind, for talk: Conversation) async -> Shipment? {
        do {
            let state: GitState = try await engine.call("git", ["cwd": talk.cwd])
            let shipment = Shipment(kind, cwd: talk.cwd, state: state)
            if kind == .commit {
                shipment.files = try await engine.call("uncommitted", ["cwd": talk.cwd])
                shipment.chosen = Set(shipment.files.map(\.name)).subtracting(state.risky)
            } else if state.branch == state.base || state.branch.isEmpty {
                shipment.branch = ""
            }
            return shipment
        } catch {
            tell(error.localizedDescription)
            return nil
        }
    }

    func write(_ shipment: Shipment, model: String?) async {
        guard let model, !shipment.writing else { return }
        shipment.writing = true
        shipment.problem = nil
        do {
            let text: GitText = try await engine.call("git_draft", [
                "cwd": shipment.cwd, "model": model, "pull": shipment.kind == .pull, "files": Array(shipment.chosen),
            ])
            shipment.title = text.title
            shipment.body = text.body
            shipment.suggested = text.branch
            if shipment.kind == .pull, shipment.branch.isEmpty { shipment.branch = text.branch }
        } catch {
            shipment.problem = error.localizedDescription
        }
        shipment.writing = false
    }

    func ship(_ shipment: Shipment, for talk: Conversation) async -> Bool {
        shipment.busy = true
        shipment.problem = nil
        defer { shipment.busy = false }
        var params: [String: Any] = ["cwd": shipment.cwd, "title": shipment.title, "body": shipment.body]
        if let branch = shipment.newBranch { params["branch"] = branch }
        do {
            switch shipment.kind {
            case .commit:
                params["files"] = Array(shipment.chosen)
                let made: Committed = try await engine.call("git_commit", params)
                if Wardrobe.shared.reacts { reaction = Reaction(kind: .joy, text: "Committed!") }
                tell("Committed \(made.id) on \(made.branch)")
            case .pull:
                params["draft"] = shipment.draft
                let made: PullMade = try await engine.call("git_pull", params)
                tell("Pull request opened from \(made.branch)")
                if let url = made.url.flatMap(URL.init) { NSWorkspace.shared.open(url) }
            }
            await refreshPlace()
            await loadReview(talk)
            return true
        } catch {
            shipment.problem = error.localizedDescription
            return false
        }
    }
}

struct ShipBar: View {
    @Environment(Store.self) private var store
    @State private var state: GitState?
    @State private var shipment: Shipment?
    @State private var preparing = false
    let talk: Conversation
    let review: Review

    var body: some View {
        ZStack {
            if let state, state.changed > 0 || state.ahead > 0 || state.pull != nil {
                VStack(spacing: 0) {
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.triangle.branch").font(.system(size: 11)).foregroundStyle(Theme.muted)
                        Text(state.branch.isEmpty ? "No branch" : state.branch).lineLimit(1).truncationMode(.middle)
                        if state.ahead > 0, state.branch != state.base || state.remote {
                            Text("\(state.ahead) ahead").foregroundStyle(Theme.muted).fixedSize()
                        }
                        Spacer(minLength: 4)
                        if preparing { Spinner() }
                        if let pull = state.pull.flatMap(URL.init) {
                            Button("Open pull request") { NSWorkspace.shared.open(pull) }.buttonStyle(PillButton())
                        } else if state.github, state.ahead > 0 {
                            Button("Pull request…") { start(.pull) }.buttonStyle(PillButton(prominent: state.changed == 0))
                        }
                        if state.changed > 0 {
                            Button("Commit…") { start(.commit) }.buttonStyle(PillButton(prominent: true))
                        }
                    }
                    .disabled(preparing || talk.running)
                    .font(Theme.small)
                    .padding(.leading, 14)
                    .padding(.trailing, 8)
                    .frame(height: 46)
                }
                .background(Theme.main)
            }
        }
        .task(id: "\(talk.running) \(review.files.count) \(store.place?.dirty ?? 0) \(store.place?.branch ?? "")") {
            state = await store.gitState(of: talk)
        }
        .sheet(item: $shipment) { ShipSheet(shipment: $0, talk: talk) }
    }

    private func start(_ kind: Shipment.Kind) {
        preparing = true
        Task {
            shipment = await store.prepare(kind, for: talk)
            preparing = false
        }
    }
}

struct ShipSheet: View {
    @Environment(Store.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Bindable var shipment: Shipment
    let talk: Conversation

    var body: some View {
        let commit = shipment.kind == .commit
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline) {
                Text(commit ? "Commit" : "Pull request").font(.system(size: 20, weight: .semibold, design: .rounded))
                Spacer()
                Button {
                    Task { await store.write(shipment, model: talk.model) }
                } label: {
                    HStack(spacing: 6) {
                        if shipment.writing { Spinner() } else { Image(systemName: "sparkles").font(.system(size: 11)) }
                        Text(shipment.writing ? "Writing…" : "Write it again")
                    }
                }
                .buttonStyle(PillButton())
                .disabled(shipment.writing || shipment.busy || talk.model == nil || commit && shipment.chosen.isEmpty)
            }
            VStack(spacing: 0) {
                TextField("Title", text: $shipment.title)
                    .textFieldStyle(.plain)
                    .fontWeight(.medium)
                    .padding(.horizontal, 14)
                    .frame(height: 40)
                Rectangle().fill(Theme.border).frame(height: 1)
                TextField(commit ? "Description, can stay empty" : "What it changes and what to check", text: $shipment.body, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(commit ? 4...8 : 7...14)
                    .padding(14)
            }
            .background(Theme.raised, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border) }
            .opacity(shipment.writing ? 0.5 : 1)
            if commit { files }
            HStack(spacing: 10) {
                Image(systemName: "arrow.triangle.branch").foregroundStyle(Theme.muted)
                TextField("Branch", text: $shipment.branch)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 11)
                    .frame(height: 30)
                    .background(Theme.raised, in: .rect(cornerRadius: 9))
                    .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(Theme.border) }
                if commit, shipment.newBranch == nil, !shipment.suggested.isEmpty {
                    Button("New branch") { shipment.branch = shipment.suggested }.buttonStyle(PillButton())
                }
                if !commit { Toggle("Draft", isOn: $shipment.draft).toggleStyle(.checkbox) }
            }
            .font(Theme.small)
            if let problem = shipment.problem {
                Text(problem).font(Theme.small).foregroundStyle(Theme.removed).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 8) {
                Text(note).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 12)
                Button("Cancel") { dismiss() }.buttonStyle(PillButton()).keyboardShortcut(.cancelAction)
                Button {
                    Task { if await store.ship(shipment, for: talk) { dismiss() } }
                } label: {
                    HStack(spacing: 6) {
                        if shipment.busy { Spinner() }
                        Text(commit ? "Commit" : "Open pull request")
                    }
                }
                .buttonStyle(PillButton(prominent: true))
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!shipment.ready)
            }
        }
        .font(Theme.body)
        .padding(22)
        .frame(width: 560)
        .background(Theme.main)
        .task { if shipment.title.isEmpty { await store.write(shipment, model: talk.model) } }
    }

    private var note: String {
        if shipment.kind == .pull {
            return "Sends \(shipment.branch.isEmpty ? "the branch" : shipment.branch) to GitHub and asks to merge it into \(shipment.state.base)"
        }
        return shipment.newBranch.map { "Starts the branch \($0)" } ?? "Stays on this Mac until you push it"
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("^[\(shipment.chosen.count) file](inflect: true) of \(shipment.files.count)").foregroundStyle(Theme.muted)
                Spacer()
                Button(shipment.chosen.count == shipment.files.count ? "None" : "All") {
                    shipment.chosen = shipment.chosen.count == shipment.files.count ? [] : Set(shipment.files.map(\.name))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.muted)
            }
            .padding(.bottom, 6)
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(shipment.files) { file in
                        let on = shipment.chosen.contains(file.name)
                        Button {
                            if on { shipment.chosen.remove(file.name) } else { shipment.chosen.insert(file.name) }
                        } label: {
                            HStack(spacing: 9) {
                                Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Theme.accent : Theme.muted)
                                Text(file.name).lineLimit(1).truncationMode(.head)
                                if shipment.state.risky.contains(file.name) {
                                    Text("may hold secrets").foregroundStyle(Theme.waiting)
                                }
                                Spacer(minLength: 6)
                                Text("+\(file.added)").foregroundStyle(Theme.added)
                                Text("−\(file.removed)").foregroundStyle(Theme.removed)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 27)
                        }
                        .buttonStyle(RowButton())
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .frame(height: min(CGFloat(shipment.files.count) * 27, 150))
        }
        .font(Theme.small)
    }
}
