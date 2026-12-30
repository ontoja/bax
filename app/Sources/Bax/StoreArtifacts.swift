import AppKit

extension Store {
    private static let hostNames = ["vercel", "netlify", "cloudflare", "higgsfield", "webflow", "github", "surge", "render", "wordpress"]

    var hosts: [McpServer] {
        servers.filter { server in
            server.enabled && Self.hostNames.contains { server.name.localizedCaseInsensitiveContains($0) || server.target.localizedCaseInsensitiveContains($0) }
        }
    }

    func serverTitle(_ server: McpServer) -> String {
        connectors.list.first { $0.id == server.name }?.title ?? server.name.capitalized
    }

    func refreshArtifacts() async {
        if let list: [Artifact] = try? await engine.call("artifacts") { artifacts = list }
        await loadConnectors()
    }

    func noteArtifact(_ artifact: Artifact) {
        var plain = artifact
        plain.html = nil
        plain.folder = nil
        artifacts.removeAll { $0.id == plain.id }
        artifacts.insert(plain, at: 0)
    }

    func canvas(_ id: String) async throws -> Canvas {
        if let known = canvases[id] {
            await known.refresh()
            return known
        }
        let artifact: Artifact = try await engine.call("artifact", ["id": id])
        if let known = canvases[id] { return known }
        let canvas = Canvas(artifact, store: self)
        canvases[id] = canvas
        noteArtifact(artifact)
        return canvas
    }

    func show(_ id: String, in talk: Conversation) async {
        await attempt {
            let canvas = try await canvas(id)
            talk.canvas = canvas
            talk.side = .canvas
        }
    }

    func made(_ id: String, in talk: Conversation) {
        Task {
            await refreshArtifacts()
            guard let canvas = try? await canvas(id) else { return }
            let first = talk.canvas?.id != id
            talk.canvas = canvas
            if first { talk.side = .canvas }
            if canvas.mode == .preview, canvas.looking != nil { canvas.open(.edit) }
        }
    }

    func openArtifact(_ id: String) {
        guard let artifact = artifacts.first(where: { $0.id == id }) else { return }
        if let session = artifact.session, sessions.contains(where: { $0.id == session }) {
            open(session)
        } else {
            newTalk()
        }
        let talk = current
        Task { await show(id, in: talk) }
    }

    func newArtifact(_ making: Making) {
        Task {
            await attempt {
                let artifact: Artifact = try await engine.call("artifact_new", ["title": "Untitled \(making.title.lowercased())", "kind": making.rawValue])
                noteArtifact(artifact)
                openArtifact(artifact.id)
            }
        }
    }

    func begin(_ template: Template) {
        newTalk()
        fresh.making = template.making
        fresh.draft = template.prompt
        focus += 1
    }

    func renameArtifact(_ id: String, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return }
        Task {
            await attempt {
                let artifact: Artifact = try await engine.call("artifact_rename", ["id": id, "title": title])
                canvases[id]?.rename(artifact.title)
                noteArtifact(artifact)
            }
        }
    }

    func copyArtifact(_ id: String, into talk: Conversation?) {
        Task {
            await attempt {
                await canvases[id]?.flush()
                let artifact: Artifact = try await engine.call("artifact_copy", ["id": id])
                noteArtifact(artifact)
                if let talk { await show(artifact.id, in: talk) }
            }
        }
    }

    func trashArtifact(_ id: String) {
        Task {
            await attempt {
                await canvases[id]?.flush()
                let artifact: Artifact = try await engine.call("artifact", ["id": id])
                guard let folder = artifact.folder else { return }
                try FileManager.default.trashItem(at: URL(fileURLWithPath: folder), resultingItemURL: nil)
                for talk in Array(talks.values) + [fresh] where talk.canvas?.id == id {
                    if let canvas = talk.canvas { talk.remove(.canvas(canvas)) }
                    if talk.canvas?.id == id { talk.canvas = nil }
                }
                PaneWindow.close("canvas-\(id)")
                for talk in Array(talks.values) + [fresh] {
                    talk.tabs.removeAll { $0.id == "canvas-\(id)" }
                }
                canvases[id]?.rest()
                canvases[id] = nil
                artifacts.removeAll { $0.id == id }
                tell("Moved to the Trash")
            }
        }
    }

    func sendComments(_ canvas: Canvas, in talk: Conversation) {
        let comments = canvas.comments
        guard !comments.isEmpty else { return }
        let text = comments.count == 1
            ? "\(comments[0].text)\n\n↳ \(comments[0].name)"
            : comments.enumerated().map { "\($0 + 1). \($1.text)  ↳ \($1.name)" }.joined(separator: "\n")
        let context = comments.enumerated().map { index, comment in
            "Comment \(index + 1) is about this element in \"\(comment.board)\" of the open artifact:\n\(comment.html)"
        }.joined(separator: "\n\n")
        guard post(Outgoing(text: text, context: String(context.prefix(7600))), to: talk) else { return }
        canvas.comments = []
    }

    func publish(_ canvas: Canvas, with server: McpServer, in talk: Conversation) {
        let title = canvas.artifact.title
        let context = "The user pressed Publish and confirmed it. Artifact id: \(canvas.artifact.id). Get the finished single-file page with artifact_read and standalone true, then upload exactly that as index.html with the tools of the MCP server \"\(server.name)\". Reuse the site this artifact was published to before, if this conversation shows one, otherwise make a new one. Do not change other projects on the account. If the server cannot host a page, say so and stop. End with the link."
        _ = post(Outgoing(text: "Publish “\(title)” with \(serverTitle(server)) and give me the link.", context: context), to: talk)
    }
}
