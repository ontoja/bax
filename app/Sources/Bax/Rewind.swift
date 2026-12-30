import SwiftUI

nonisolated struct RewindPlan: Decodable, Equatable, Sendable {
    let back: [String]
    let later: [String]
}

nonisolated private struct Rewound: Decodable, Sendable {
    let changed: [FileChange]
    let back: Int
    let later: [String]
}

extension Store {
    func rewindPlan(_ item: Item, in talk: Conversation) async -> RewindPlan {
        guard let id = talk.id, let at = item.at else { return RewindPlan(back: [], later: []) }
        return (try? await engine.call("rewind_plan", ["session": id, "at": at])) ?? RewindPlan(back: [], later: [])
    }

    func rewind(_ item: Item, in talk: Conversation, files: Bool) {
        guard let id = talk.id, let at = item.at, !talk.running else { return }
        Task {
            await attempt {
                let pictures = item.pictures.compactMap { Picture(file: URL(fileURLWithPath: $0)) }
                let done: Rewound
                do {
                    done = try await engine.call("rewind", ["session": id, "at": at, "files": files])
                } catch {
                    pictures.forEach { $0.discard() }
                    throw error
                }
                if let from = talk.items.firstIndex(where: { $0.id == item.id }) { talk.items.removeSubrange(from...) }
                talk.changed = done.changed
                talk.used = 0
                talk.hint = nil
                talk.draft = item.text
                talk.pictures = pictures
                talk.updated = Int(Date.now.timeIntervalSince1970) + 1
                focus += 1
                if files, !done.later.isEmpty {
                    tell("\(done.later.joined(separator: ", ")) changed later outside this conversation, so \(done.later.count == 1 ? "it stays" : "they stay") as \(done.later.count == 1 ? "it is" : "they are")")
                }
                await refreshSessions()
                await refreshPlace()
            }
        }
    }

    func fork(_ item: Item, in talk: Conversation) {
        guard let id = talk.id, let at = item.at else { return }
        Task {
            await attempt {
                let made: String = try await engine.call("fork", ["session": id, "at": at])
                await refreshSessions()
                let pictures = item.pictures.compactMap { Picture(file: URL(fileURLWithPath: $0)) }
                open(made)
                guard let copy = byID[made] else { return }
                copy.model = talk.model
                copy.effort = talk.effort
                copy.mode = talk.mode
                copy.draft = item.text
                copy.pictures = pictures
                focus += 1
            }
        }
    }
}

struct RewindButton: View {
    @Environment(Store.self) private var store
    @State private var open = false
    let item: Item
    let talk: Conversation
    let shown: Bool

    var body: some View {
        IconButton(symbol: "arrow.uturn.backward", help: "Go back to this message", size: 12, active: open) { open = true }
            .opacity(shown || open ? 1 : 0)
            .popover(isPresented: $open, arrowEdge: .bottom) {
                RewindMenu(item: item, talk: talk) { open = false }
            }
    }
}

struct RewindMenu: View {
    @Environment(Store.self) private var store
    @State private var plan: RewindPlan?
    let item: Item
    let talk: Conversation
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            if let plan {
                if !talk.running {
                    if plan.back.isEmpty {
                        choice("arrow.uturn.backward", "Go back to here", plan.later.isEmpty ? "Everything below is removed, the message returns to the field" : "Files changed since then by something else, so they stay as they are") {
                            store.rewind(item, in: talk, files: true)
                        }
                    } else {
                        choice("arrow.uturn.backward", "Go back with files", Self.list(plan.back) + (plan.back.count == 1 ? " returns" : " return") + " to how \(plan.back.count == 1 ? "it was" : "they were")") {
                            store.rewind(item, in: talk, files: true)
                        }
                        choice("text.bubble", "Go back, keep files", "Only the conversation is cut") {
                            store.rewind(item, in: talk, files: false)
                        }
                    }
                }
                choice("arrow.triangle.branch", "Start a second version", "A new session with everything above. This one stays") {
                    store.fork(item, in: talk)
                }
            } else {
                Spinner().frame(maxWidth: .infinity, minHeight: 60)
            }
        }
        .padding(6)
        .frame(width: 330)
        .task { plan = await store.rewindPlan(item, in: talk) }
    }

    static func list(_ names: [String]) -> String {
        let short = names.map { URL(fileURLWithPath: $0).lastPathComponent }
        return short.count > 3 ? "\(short.prefix(2).joined(separator: ", ")) and \(short.count - 2) more files" : short.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
    }

    private func choice(_ symbol: String, _ title: String, _ detail: String, _ act: @escaping () -> Void) -> some View {
        Button {
            close()
            act()
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 11) {
                Image(systemName: symbol).font(.system(size: 12)).frame(width: 16)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    Text(detail).font(Theme.small).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
        }
        .buttonStyle(RowButton())
    }
}
