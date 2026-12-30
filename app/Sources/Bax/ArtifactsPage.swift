import SwiftUI

enum Making: String {
    case design, slides

    var title: String { self == .design ? "Design" : "Slides" }
    var symbol: String { self == .design ? "paintbrush.pointed" : "play.rectangle" }
    var prompt: String { self == .design ? "Describe the screen, page or prototype" : "What is the presentation about, and for whom?" }

    var context: String {
        let what = self == .design ? "a design: screens on a canvas" : "a slide deck"
        return "The user picked \(title) for this message: they want \(what), made as an artifact. Call artifact_guide with kind \"\(rawValue)\" before artifact_create. If a key fact is missing, such as who it is for or what it must contain, ask up to three short questions first. Look at the result with artifact_look before you finish."
    }
}

struct Template: Identifiable {
    let name: String
    let making: Making
    let prompt: String
    var id: String { name }

    static let all = [
        Template(name: "App screens", making: .design, prompt: "Design the main screens of an app that "),
        Template(name: "Web page", making: .design, prompt: "Design a web page for "),
        Template(name: "Three options", making: .design, prompt: "Show me three different ideas, side by side, for "),
        Template(name: "Small tool", making: .design, prompt: "Make a small working tool that "),
        Template(name: "Poster or card", making: .design, prompt: "Design a poster for "),
        Template(name: "Pitch", making: .slides, prompt: "Make a short pitch deck about "),
        Template(name: "Lesson or talk", making: .slides, prompt: "Make slides for a talk about "),
        Template(name: "Project update", making: .slides, prompt: "Make a project update deck from "),
    ]
}

struct ArtifactsPage: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @State private var renaming: Artifact?
    @State private var name = ""

    var body: some View {
        VStack(spacing: 0) {
            Header {
                Text("Creations")
            } trailing: {
                Menu("New") {
                    Button("Blank Design", systemImage: Making.design.symbol) { store.newArtifact(.design) }
                    Button("Blank Slides", systemImage: Making.slides.symbol) { store.newArtifact(.slides) }
                }
                .menuStyle(.button)
                .buttonStyle(PillButton())
                .menuIndicator(.hidden)
                .fixedSize()
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    PageTitle(title: "Make something to look at", about: "Pick a frame and say what you need. bax draws it on a canvas next to the conversation, where you can both change it.")
                    StudioHero { store.begin($0) }
                    if store.artifacts.isEmpty {
                        Text("Designs and slides you make with bax are kept here.").foregroundStyle(Theme.muted)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("Yours").font(.system(size: 22, weight: .semibold, design: .rounded))
                                Spacer()
                                TextField("Filter", text: $query)
                                    .textFieldStyle(.plain)
                                    .padding(.horizontal, 12)
                                    .frame(width: 180, height: 28)
                                    .background(Theme.code, in: .capsule)
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 220), spacing: 18, alignment: .top)], alignment: .leading, spacing: 22) {
                                ForEach(shown) { artifact in
                                    ArtifactTile(artifact: artifact)
                                        .contextMenu {
                                            Button("Rename…") {
                                                name = artifact.title
                                                renaming = artifact
                                            }
                                            Button("Duplicate") { store.copyArtifact(artifact.id, into: nil) }
                                            Button("Move to Trash", role: .destructive) { store.trashArtifact(artifact.id) }
                                        }
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: 940, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .task { await store.refreshArtifacts() }
        .alert("Rename artifact", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { artifact in
            TextField("Name", text: $name)
            Button("Rename") { store.renameArtifact(artifact.id, to: name) }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var shown: [Artifact] {
        query.isEmpty ? store.artifacts : store.artifacts.filter { $0.title.localizedCaseInsensitiveContains(query) }
    }
}

struct ArtifactTile: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false
    let artifact: Artifact

    var body: some View {
        Button { store.openArtifact(artifact.id) } label: {
            VStack(alignment: .leading, spacing: 9) {
                ArtifactPicture(artifact: artifact)
                    .frame(height: 150)
                    .frame(maxWidth: .infinity)
                    .background(Theme.code, in: .rect(cornerRadius: 14))
                    .clipShape(.rect(cornerRadius: 14))
                    .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(hovering ? Theme.accent : Theme.border) }
                    .offset(y: hovering ? -4 : 0)
                    .animation(still ? nil : .bouncy(duration: 0.3), value: hovering)
                HStack(spacing: 7) {
                    Image(systemName: artifact.symbol).font(.system(size: 11)).foregroundStyle(Theme.muted)
                    Text(artifact.title).lineLimit(1)
                    Spacer(minLength: 4)
                    Text(Date(timeIntervalSince1970: TimeInterval(artifact.updated)), format: .relative(presentation: .named))
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

struct ArtifactPicture: View {
    @Environment(Store.self) private var store
    @State private var picture: NSImage?
    let artifact: Artifact

    var body: some View {
        ZStack {
            if let picture {
                Image(nsImage: picture).resizable().scaledToFit().padding(10)
            } else {
                Image(systemName: artifact.symbol).font(.system(size: 22)).foregroundStyle(Theme.faint)
            }
        }
        .task(id: "\(artifact.id)-\(artifact.updated)") {
            picture = await Thumbnail.of(artifact, store: store) ?? picture
        }
    }
}

enum Thumbnail {
    private static let kept = NSCache<NSString, NSImage>()
    private static var line: Task<NSImage?, Never>?

    static func of(_ artifact: Artifact, store: Store) async -> NSImage? {
        let key = "\(artifact.id)-\(artifact.version)-\(artifact.updated)"
        if let known = kept.object(forKey: key as NSString) { return known }
        let folder = URL.cachesDirectory.appending(path: "io.github.ontoja.bax.thumbnails")
        let file = folder.appending(path: "\(key).jpg")
        if let image = NSImage(contentsOf: file) {
            kept.setObject(image, forKey: key as NSString)
            return image
        }
        let before = line
        let job = Task<NSImage?, Never> {
            _ = await before?.value
            guard !Task.isCancelled,
                  let full: Artifact = try? await store.engine.call("artifact", ["id": artifact.id]),
                  let sheet = try? await CanvasSheet.open(full, html: full.html ?? ""), let first = sheet.spots.first else { return nil }
            var rect = first.rect
            rect.size.height = min(rect.height, rect.width * 1.6)
            let scale = min(1, 640 / max(rect.width, rect.height))
            guard let data = try? await sheet.picture(rect, scale: scale).representation(using: .jpeg, properties: [.compressionFactor: 0.8]) else { return nil }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for old in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] where old.lastPathComponent.hasPrefix("\(artifact.id)-") {
                try? FileManager.default.removeItem(at: old)
            }
            try? data.write(to: file)
            return NSImage(data: data)
        }
        line = job
        let image = await job.value
        if let image { kept.setObject(image, forKey: key as NSString) }
        return image
    }
}

struct ArtifactCard: View {
    @Environment(Store.self) private var store
    let id: String
    let talk: Conversation

    var body: some View {
        if let artifact = store.artifacts.first(where: { $0.id == id }) {
            let open = talk.side == .canvas && talk.canvas?.id == id
            Button { Task { await store.show(id, in: talk) } } label: {
                HStack(spacing: 13) {
                    ArtifactPicture(artifact: artifact)
                        .frame(width: 92, height: 62)
                        .background(Theme.code)
                        .clipShape(.rect(cornerRadius: 9))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(artifact.title).fontWeight(.medium).lineLimit(1)
                        Text("\(artifact.kindName), version \(artifact.version)").font(Theme.small).foregroundStyle(Theme.muted)
                    }
                    Spacer(minLength: 0)
                    Text(open ? "Open" : "Show").font(Theme.small.weight(.medium)).foregroundStyle(open ? Theme.faint : Theme.text)
                }
                .padding(10)
                .padding(.trailing, 6)
                .contentShape(.rect)
            }
            .buttonStyle(RowButton(radius: 16))
            .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border) }
            .frame(maxWidth: 440)
        }
    }
}

struct MakingChip: View {
    let making: Making
    let remove: () -> Void

    var body: some View {
        ChipButton(symbol: making.symbol, title: making.title, help: "Turn \(making.title.lowercased()) off", action: remove)
    }
}

struct ChipButton: View {
    let symbol: String
    let title: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 11))
                Text(title).lineLimit(1)
                Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
            }
            .font(Theme.small.weight(.medium))
            .foregroundStyle(Theme.accent)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(Theme.accent.opacity(0.13), in: .capsule)
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
    }
}
