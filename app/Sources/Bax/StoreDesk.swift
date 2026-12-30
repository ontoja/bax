import AppKit

extension Store {
    func attach(_ snippet: Snippet, to talk: Conversation) {
        let text = String(snippet.text.suffix(5000))
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        talk.snippets.append(Snippet(symbol: snippet.symbol, title: snippet.title, text: text))
        if talk.wideSide { talk.wideSide = false }
        focus += 1
    }

    func toggle(_ side: Side, in talk: Conversation) {
        if talk.side == side {
            talk.side = nil
            return
        }
        switch side {
        case .files: if talk.desk?.root != talk.cwd { talk.desk = Desk(root: talk.cwd) }
        case .changes: if talk.review == nil { talk.review = Review() }
        default: break
        }
        talk.side = side
    }

    func toggleShell(_ talk: Conversation) {
        if talk.side == .shell {
            talk.side = nil
        } else if let tab = talk.shell.map(PaneTab.shell), talk.tabs.contains(where: { $0.id == tab.id }) {
            talk.choose(tab)
        } else {
            addShell(talk)
        }
    }

    func addShell(_ talk: Conversation) {
        let taken = Set(talk.shells.map(\.number))
        let number = (1...).first { !taken.contains($0) } ?? 1
        let shell = Shell(folder: talk.isChat ? NSHomeDirectory() : talk.cwd, number: number)
        shell.closed = { [weak talk, weak shell] in
            if let talk, let shell { talk.close(.shell(shell)) }
        }
        talk.shells.append(shell)
        talk.choose(.shell(shell))
    }

    func showFile(_ path: String, line: Int? = nil, in talk: Conversation) {
        if talk.side != .files { toggle(.files, in: talk) }
        talk.desk?.show(path, line: line)
    }

    func showChanges(_ path: String? = nil, in talk: Conversation) {
        if talk.side != .changes { toggle(.changes, in: talk) }
        guard let review = talk.review else { return }
        if review.scope != .session {
            review.scope = .session
            Task { await loadReview(talk) }
        }
        review.target = path
    }

    func save(_ file: OpenFile, over: Bool = false) {
        do {
            try file.save(over: over)
            Task { await refreshPlace() }
        } catch {
            tell("\(file.name) could not be saved: \(error.localizedDescription)")
        }
    }

    func loadReview(_ talk: Conversation) async {
        guard let review = talk.review else { return }
        let scope = review.scope
        do {
            let files: [FileChange] = scope == .session ? await changes(of: talk) : try await engine.call("uncommitted", ["cwd": talk.cwd])
            guard review.scope == scope else { return }
            if files != review.files { review.files = files }
            review.problem = nil
        } catch {
            guard review.scope == scope else { return }
            review.files = []
            review.problem = error.localizedDescription
        }
        review.loaded = true
        review.notes = review.notes.compactMap { note in
            guard let lines = review.files.first(where: { $0.path == note.path })?.lines else { return note }
            let same = { (at: Int) in lines.indices.contains(at) && lines[at].t == note.code }
            guard !same(note.row), let row = lines.indices.filter(same).min(by: { abs($0 - note.row) < abs($1 - note.row) }) else { return note }
            return DiffNote(path: note.path, name: note.name, row: row, line: lines[row].n, removed: note.removed, code: note.code, text: note.text)
        }
    }

    func sendReview(_ talk: Conversation) {
        guard let review = talk.review, !review.notes.isEmpty else { return }
        let notes = review.notes
        let text = notes.count == 1
            ? "\(notes[0].text)\n\n↳ \(notes[0].place)"
            : notes.enumerated().map { "\($0 + 1). \($1.text)  ↳ \($1.place)" }.joined(separator: "\n")
        let context = notes.enumerated().map { at, note in
            "Comment \(at + 1) is about \(note.removed ? "the removed line" : "the line") \(note.line.map(String.init) ?? "") of \(note.path) in the diff the user is looking at:\n\(note.code.prefix(400))"
        }.joined(separator: "\n\n")
        guard post(Outgoing(text: text, context: String(context.prefix(7600))), to: talk) else { return }
        review.notes = []
        talk.wideSide = false
    }
}
