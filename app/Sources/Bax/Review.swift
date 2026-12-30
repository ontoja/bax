import SwiftUI

struct DiffNote: Identifiable, Equatable {
    let id = UUID()
    let path: String
    let name: String
    let row: Int
    let line: Int?
    let removed: Bool
    let code: String
    let text: String

    var place: String { line.map { "\(name):\($0)" } ?? name }
}

@Observable
final class Review {
    enum Scope: String, CaseIterable, Identifiable {
        case session, all
        var id: String { rawValue }
        var title: String { self == .session ? "This session" : "Uncommitted" }
    }

    struct Spot: Equatable {
        let path: String
        let row: Int
    }

    var scope = Scope.session
    var files: [FileChange] = []
    var notes: [DiffNote] = []
    var folded: Set<String> = []
    var writing: Spot?
    var target: String?
    var loaded = false
    var problem: String?
}

struct ReviewPane: View {
    @Environment(Store.self) private var store
    @State private var position = ScrollPosition(idType: String.self)
    let talk: Conversation
    @Bindable var review: Review

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                PillTabs(items: Review.Scope.allCases, chosen: review.scope, title: \.title) { scope in
                    review.scope = scope
                    review.files = []
                    review.writing = nil
                    review.loaded = false
                    Task { await store.loadReview(talk) }
                }
                Spacer(minLength: 4)
                let added = review.files.reduce(0) { $0 + $1.added }, removed = review.files.reduce(0) { $0 + $1.removed }
                if added + removed > 0 {
                    Text("+\(added)").foregroundStyle(Theme.added).font(Theme.small)
                    Text("−\(removed)").foregroundStyle(Theme.removed).font(Theme.small)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 38)
            Rectangle().fill(Theme.divider).frame(height: 1)
            if review.files.isEmpty {
                VStack(spacing: 6) {
                    if let problem = review.problem {
                        Text(problem.prefix(1).capitalized + problem.dropFirst())
                    } else if review.loaded {
                        Text("Nothing has changed")
                        if review.scope == .session {
                            Text("Files changed by shell commands are under Uncommitted.").font(Theme.small)
                        }
                    } else {
                        Spinner()
                    }
                }
                .foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .padding(30)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
                        ForEach(review.files) { file in
                            Section {
                                if !review.folded.contains(file.path) { ReviewFile(file: file, review: review, talk: talk) }
                            } header: {
                                ReviewHeader(file: file, review: review, name: talk.short(file.name)) { store.showFile(file.path, in: talk) }
                            }
                            .id(file.path)
                        }
                    }
                    .padding(.bottom, 80)
                }
                .scrollPosition($position)
                .onChange(of: review.target, initial: true) { _, target in
                    guard let target else { return }
                    position.scrollTo(id: target, anchor: .top)
                    review.target = nil
                }
            }
        }
        .background(Theme.main)
        .safeAreaInset(edge: .bottom, spacing: 0) { ShipBar(talk: talk, review: review) }
        .overlay(alignment: .bottom) {
            if !review.notes.isEmpty { ReviewTray(review: review, talk: talk).padding(14).padding(.bottom, 46) }
        }
        .task { await store.loadReview(talk) }
        .onChange(of: talk.running) { _, running in if !running { Task { await store.loadReview(talk) } } }
        .onChange(of: talk.changed) { Task { await store.loadReview(talk) } }
    }
}

struct ReviewHeader: View {
    let file: FileChange
    let review: Review
    let name: String
    let open: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Button {
                if review.folded.remove(file.path) == nil { review.folded.insert(file.path) }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(review.folded.contains(file.path) ? 0 : 90))
                        .frame(width: 12)
                    Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.head)
                    if file.created { Text("new").foregroundStyle(Theme.muted) }
                    if file.gone { Text("deleted").foregroundStyle(Theme.muted) }
                    Spacer(minLength: 4)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Text("+\(file.added)").foregroundStyle(Theme.added)
            Text("−\(file.removed)").foregroundStyle(Theme.removed)
            if !file.gone { IconButton(symbol: "doc.text", help: "Open \(file.name)", size: 11.5, action: open) }
        }
        .font(Theme.small)
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .frame(height: 34)
        .background(Theme.card)
        .overlay(alignment: .bottom) { Rectangle().fill(Theme.divider).frame(height: 1) }
    }
}

struct ReviewFile: View {
    let file: FileChange
    let review: Review
    let talk: Conversation

    var body: some View {
        let lines = file.lines ?? []
        let numbered = lines.contains { $0.n != nil }
        if lines.isEmpty {
            Text(file.gone ? "The file was empty" : "This file is not text or is too large to show").font(Theme.small).foregroundStyle(Theme.muted).padding(14)
        }
        ForEach(lines.indices, id: \.self) { at in
            ReviewRow(line: lines[at], numbered: numbered, noted: review.notes.contains { $0.path == file.path && $0.row == at }) {
                review.writing = .init(path: file.path, row: at)
            }
            if review.writing == .init(path: file.path, row: at) {
                NoteField(file: file, row: at, line: lines[at], review: review, talk: talk)
            }
            ForEach(review.notes.filter { $0.path == file.path && $0.row == at }) { note in
                NoteView(note: note) { review.notes.removeAll { $0.id == note.id } }
            }
        }
        if let more = file.more, more > 0 {
            Text("\(more) more lines are not shown").font(Theme.small).foregroundStyle(Theme.muted).padding(12)
        }
    }
}

struct ReviewRow: View {
    @State private var hovering = false
    let line: DiffLine
    let numbered: Bool
    let noted: Bool
    let comment: () -> Void

    var body: some View {
        DiffRow(line: line, numbered: numbered)
            .overlay(alignment: .topLeading) {
                if line.k != "gap", hovering {
                    Button(action: comment) {
                        Image(systemName: "plus")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(Theme.onAccent)
                            .frame(width: 17, height: 17)
                            .background(Theme.accent, in: .rect(cornerRadius: 5))
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                    .help("Comment on this line")
                    .accessibilityLabel("Comment on line \(line.n ?? 0)")
                }
            }
            .overlay(alignment: .leading) { if noted { Rectangle().fill(Theme.accent).frame(width: 2) } }
            .onHover { hovering = $0 }
    }
}

struct NoteField: View {
    @Environment(Store.self) private var store
    @State private var text = ""
    @FocusState private var typing: Bool
    let file: FileChange
    let row: Int
    let line: DiffLine
    let review: Review
    let talk: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("What should change here?", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .focused($typing)
                .onSubmit { add() }
                .onExitCommand { review.writing = nil }
            HStack(spacing: 6) {
                Spacer()
                Button("Cancel") { review.writing = nil }.buttonStyle(PillButton())
                Button("Add") { add() }.buttonStyle(PillButton()).help("Keep it and comment on more lines")
                Button("Send") {
                    add()
                    store.sendReview(talk)
                }
                .buttonStyle(PillButton(prominent: true))
                .keyboardShortcut(.return)
            }
        }
        .font(Theme.small)
        .padding(12)
        .background(Theme.menu, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border) }
        .frame(maxWidth: 460)
        .padding(.leading, 42)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .onAppear { typing = true }
    }

    private func add() {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        review.notes.append(DiffNote(path: file.path, name: talk.short(file.name), row: row, line: line.n, removed: line.k == "del", code: line.t, text: text))
        review.writing = nil
    }
}

struct NoteView: View {
    let note: DiffNote
    let remove: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(note.text).textSelection(.enabled)
            Spacer(minLength: 6)
            Button(action: remove) { Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted) }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove comment")
        }
        .font(Theme.small)
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(Theme.menu, in: .rect(cornerRadius: 14))
        .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border) }
        .frame(maxWidth: 460)
        .padding(.leading, 42)
        .padding(.trailing, 12)
        .padding(.vertical, 5)
    }
}

struct ReviewTray: View {
    @Environment(Store.self) private var store
    let review: Review
    let talk: Conversation

    var body: some View {
        HStack(spacing: 8) {
            Text("^[\(review.notes.count) comment](inflect: true)").font(Theme.small).foregroundStyle(Theme.muted)
            Button("Clear") { review.notes = [] }.buttonStyle(PillButton())
            Button("Send to bax") { store.sendReview(talk) }.buttonStyle(PillButton(prominent: true))
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.vertical, 8)
        .floating(radius: 22)
    }
}
