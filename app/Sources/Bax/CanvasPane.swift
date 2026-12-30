import SwiftUI
import UniformTypeIdentifiers
import WebKit

struct CanvasPane: View {
    @AppStorage("canvasLayersOpen") private var showLayers = false
    @AppStorage("canvasStyleOpen") private var showStyle = false
    @State private var width: CGFloat = 800
    let talk: Conversation
    let canvas: Canvas

    var body: some View {
        let editing = canvas.mode == .edit
        VStack(spacing: 0) {
            CanvasBar(talk: talk, canvas: canvas, showLayers: $showLayers, showStyle: $showStyle, width: width)
            HStack(spacing: 0) {
                if editing, showLayers, width >= 620 {
                    LayerList(canvas: canvas).frame(width: 196)
                    Rectangle().fill(Theme.divider).frame(width: 1)
                }
                CanvasStage(canvas: canvas, talk: talk)
                if editing, showStyle, width >= 480 {
                    Rectangle().fill(Theme.divider).frame(width: 1)
                    StylePanel(canvas: canvas).frame(width: 226)
                }
            }
        }
        .background(Theme.main)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .onAppear { canvas.appear() }
        .onDisappear { canvas.disappear() }
    }
}

struct CanvasBar: View {
    enum Naming { case artifact, page }

    @Environment(Store.self) private var store
    @State private var naming: Naming?
    @State private var name = ""
    @State private var publishing: McpServer?
    let talk: Conversation
    let canvas: Canvas
    @Binding var showLayers: Bool
    @Binding var showStyle: Bool
    let width: CGFloat

    var body: some View {
        let artifact = canvas.artifact
        HStack(spacing: 2) {
            pages
            if canvas.saving { Text("Saving").font(Theme.small).foregroundStyle(Theme.faint) }
            Spacer(minLength: 6)
            if let looking = canvas.looking {
                Text("Version \(looking)").font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1).padding(.trailing, 6)
                if looking != artifact.version {
                    Button("Restore") { Task { await canvas.restore(looking) } }.buttonStyle(PillButton()).padding(.trailing, 4)
                }
                Button("Back") { canvas.open(.edit) }.buttonStyle(PillButton(prominent: true))
            } else {
                if canvas.mode == .preview {
                    Button("Back to Editing") { canvas.open(.edit) }.buttonStyle(PillButton(prominent: true)).fixedSize().padding(.trailing, 4)
                } else {
                    IconButton(symbol: "play", help: artifact.isDeck ? "Present full screen" : "Preview") { artifact.isDeck ? present() : canvas.play(canvas.chosen) }
                    BarMenu(help: "More ways to play") {
                        Button("Preview Here") { canvas.play(canvas.chosen) }
                        Button("Full Screen") { present() }
                    }
                    if width >= 480 {
                        IconButton(symbol: "slider.horizontal.3", help: "Style, ⌘\\", active: showStyle) { showStyle.toggle() }
                            .keyboardShortcut("\\", modifiers: .command)
                    }
                    Rectangle().fill(Theme.border).frame(width: 1, height: 16).padding(.horizontal, 6)
                    IconButton(symbol: "bubble", help: "Comment, C", active: canvas.state.tool == "comment") {
                        if canvas.state.picked.isEmpty { canvas.hold(canvas.state.tool == "comment" ? "select" : "comment") } else { canvas.commenting = true }
                    }
                    BarMenu(help: "Comments") {
                        if canvas.comments.isEmpty {
                            Text("No comments yet")
                        } else {
                            ForEach(canvas.comments) { comment in
                                Button("\(comment.name): \(comment.text.prefix(50))") { canvas.pick([comment.layer]) }
                            }
                            Divider()
                            Button("Send All to bax") { store.sendComments(canvas, in: talk) }
                            Button("Clear") { canvas.comments = [] }
                        }
                    }
                }
                share
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .frame(height: 44)
        .alert(naming == .page ? "Rename page" : "Rename artifact", isPresented: Binding(get: { naming != nil }, set: { if !$0 { naming = nil } }), presenting: naming) { kind in
            TextField("Name", text: $name)
            Button("Rename") { kind == .page ? canvas.renamePage(name) : store.renameArtifact(artifact.id, to: name) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Publish “\(artifact.title)” with \(publishing.map(store.serverTitle) ?? "")?", isPresented: Binding(get: { publishing != nil }, set: { if !$0 { publishing = nil } }), presenting: publishing) { server in
            Button("Publish") { store.publish(canvas, with: server, in: talk) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Bax uploads the finished page to your account. Anyone with the link may be able to open it.")
        }
    }

    private var pages: some View {
        let artifact = canvas.artifact
        return Menu {
            if canvas.mode == .edit {
                ForEach(canvas.places, id: \.self) { page in
                    Button { canvas.turn(to: page) } label: { Label(page, systemImage: page == canvas.place ? "checkmark" : "") }
                }
                Button("New Page") { canvas.addPage() }
                Button("Rename Page…") {
                    name = canvas.place
                    naming = .page
                }
                Divider()
                Menu("View") {
                    Button("Fit Everything") { canvas.act("fit") }
                    Button(artifact.isDeck ? "Fit This Slide" : "Fit This Screen") { canvas.act("fitPicked") }
                    Button("Actual Size") { canvas.act("actual") }
                    Button("Zoom In") { canvas.act("closer") }
                    Button("Zoom Out") { canvas.act("farther") }
                    Divider()
                    Toggle("Layers", isOn: $showLayers).disabled(width < 620)
                    Toggle("Style", isOn: $showStyle).disabled(width < 480)
                }
                Button("Undo") { canvas.act("undo") }.disabled(!canvas.state.canUndo)
                Button("Redo") { canvas.act("redo") }.disabled(!canvas.state.canRedo)
                Divider()
            }
            Section(artifact.title) {
                Menu("Versions") {
                    ForEach(artifact.versions.reversed()) { version in
                        Button { canvas.open(.preview, version: version.number) } label: {
                            Label(title(version), systemImage: version.number == (canvas.looking ?? artifact.version) ? "checkmark" : "")
                            Text(Date(timeIntervalSince1970: TimeInterval(version.at)), format: .dateTime.day().month().hour().minute())
                        }
                    }
                }
                Button("Rename…") {
                    name = artifact.title
                    naming = .artifact
                }
                Button("Duplicate") { store.copyArtifact(artifact.id, into: talk) }
                Button("All Creations") { store.go(.artifacts) }
                Button("Move to Trash", role: .destructive) { store.trashArtifact(artifact.id) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(canvas.place).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .medium)).foregroundStyle(Theme.muted)
            }
            .padding(.horizontal, 8)
            .frame(height: 28)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(RowButton(radius: 7))
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Page \(canvas.place)")
    }

    private func present() { Presenter.start(canvas, at: canvas.chosen, store: store) }

    private var share: some View {
        Menu {
            Section("Publish to your account") {
                ForEach(store.hosts) { server in
                    Button("With \(store.serverTitle(server))…") { publishing = server }
                }
                Button(store.hosts.isEmpty ? "Connect Vercel, Netlify or Cloudflare…" : "Connect Another Service…") { store.go(.servers) }
            }
            Section("Export") {
                ForEach(CanvasExport.allCases.filter { $0 != .pptx || canvas.artifact.isDeck }) { kind in
                    Button(kind.title) { CanvasExport.run(kind, canvas, store: store) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "square.and.arrow.up").font(.system(size: 14))
                if width >= 420 { Text("Share") }
            }
            .padding(.horizontal, 7)
            .frame(height: 28)
            .contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(RowButton(radius: 7))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Publish or export")
        .accessibilityLabel("Publish or export")
    }

    private func title(_ version: ArtifactVersion) -> String {
        let note = version.note.isEmpty ? (version.by == "you" ? "Your edits" : "Edited by bax") : version.note
        return "\(version.number). \(note.prefix(60))"
    }
}

struct BarMenu<Content: View>: View {
    let help: String
    @ViewBuilder let content: Content

    var body: some View {
        Menu { content } label: {
            Image(systemName: "chevron.down").font(.system(size: 8.5, weight: .semibold)).foregroundStyle(Theme.muted).frame(width: 18, height: 26).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(RowButton(radius: 7))
        .menuIndicator(.hidden)
        .fixedSize()
        .help(help)
        .accessibilityLabel(help)
    }
}

struct CanvasStage: View {
    @Environment(Store.self) private var store
    @State private var bar = CGSize(width: 200, height: 34)
    let canvas: Canvas
    let talk: Conversation

    var body: some View {
        let state = canvas.state
        GeometryReader { space in
            CanvasHost(canvas: canvas, shown: canvas.shown)
                .overlay { if !canvas.ready { Spinner() } }
                .overlay(alignment: .topLeading) {
                    if canvas.mode == .edit, let box = state.anchor, !state.editing, !state.picked.isEmpty {
                        PickedBar(canvas: canvas, talk: talk)
                            .fixedSize()
                            .onGeometryChange(for: CGSize.self) { $0.size } action: { bar = $0 }
                            .offset(place(box, in: space.size))
                    }
                }
                .overlay(alignment: .bottom) {
                    if canvas.mode == .edit {
                        VStack(spacing: 8) {
                            if !canvas.comments.isEmpty { CommentTray(canvas: canvas, talk: talk) }
                            CanvasTools(canvas: canvas, talk: talk, tight: space.size.width < 430)
                        }
                        .padding(12)
                    }
                }
        }
        .background(Theme.main)
        .clipped()
        .dropDestination(for: URL.self) { urls, _ in
            let pictures = urls.filter { UTType(filenameExtension: $0.pathExtension)?.conforms(to: .image) == true }
            pictures.forEach(canvas.addPicture)
            return !pictures.isEmpty
        }
    }

    private func place(_ box: ElementBox, in space: CGSize) -> CGSize {
        let x = min(max(box.x + box.width / 2 - bar.width / 2, 8), max(space.width - bar.width - 8, 8))
        let above = box.y - bar.height - 32, below = box.y + box.height + 14
        let y = above >= 8 ? above : below + bar.height < space.height - 60 ? max(below, 8) : 10
        return CGSize(width: x, height: y)
    }
}

struct CanvasHost: NSViewRepresentable {
    let canvas: Canvas
    let shown: Bool

    func makeNSView(context: Context) -> NSView {
        let stage = NSView()
        canvas.host = stage
        return stage
    }

    func updateNSView(_ stage: NSView, context: Context) {
        guard shown, canvas.host === stage else { return }
        let web = canvas.view()
        guard web.superview !== stage else { return }
        stage.subviews.forEach { $0.removeFromSuperview() }
        web.frame = stage.bounds
        web.autoresizingMask = [.width, .height]
        stage.addSubview(web)
    }
}

struct CanvasTools: View {
    @Environment(Store.self) private var store
    @AppStorage("canvasShape") private var shape = "shape"
    let canvas: Canvas
    let talk: Conversation
    let tight: Bool

    var body: some View {
        HStack(spacing: tight ? 0 : 3) {
            tool("select", "cursorarrow", "Select, V")
            tool("hand", "hand.raised", "Move around, H or hold Space")
            Rectangle().fill(Theme.border).frame(width: 1, height: 18).padding(.horizontal, 3)
            tool("text", "", "Text, T")
            tool("frame", "number", canvas.artifact.isDeck ? "New slide, F" : "New screen, F")
            tool("sticky", "", "Sticky note, S")
            tool("pen", "pencil", "Draw, P")
            tool(shape, symbols[shape] ?? "square", "\(names[shape] ?? "Shape")")
            BarMenu(help: "More shapes") {
                ForEach(["shape", "circle", "line"], id: \.self) { kind in
                    Button(names[kind] ?? "", systemImage: symbols[kind] ?? "") {
                        shape = kind
                        canvas.hold(kind)
                    }
                }
                Divider()
                Button("Picture…", systemImage: "photo") { picture() }
            }
            Button(action: ask) {
                HStack(spacing: 6) {
                    Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 12.5))
                    if !tight { Text("Ask bax").font(.system(size: 13)) }
                }
                .padding(.horizontal, 10)
                .frame(height: 30)
                .background(Theme.button, in: .rect(cornerRadius: 8))
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Tell bax what to change")
            .accessibilityLabel("Ask bax")
        }
        .fixedSize()
        .padding(5)
        .floating(radius: 12)
    }

    private let symbols = ["shape": "square", "circle": "circle", "line": "line.diagonal"]
    private let names = ["shape": "Rectangle, R", "circle": "Circle, O", "line": "Line, L"]

    private func tool(_ name: String, _ symbol: String, _ help: String) -> some View {
        let on = canvas.state.tool == name
        return Button { canvas.hold(on ? "select" : name) } label: {
            Group {
                switch name {
                case "text": Text("T").font(.system(size: 17))
                case "sticky": StickyIcon().stroke(style: StrokeStyle(lineWidth: 1.3, lineJoin: .round)).frame(width: 14, height: 14)
                default: Image(systemName: symbol).symbolVariant(on && name == "select" ? .fill : .none).font(.system(size: 14))
                }
            }
            .frame(width: 30, height: 30)
        }
        .buttonStyle(RowButton(radius: 8))
        .foregroundStyle(on ? Theme.accent : Theme.text)
        .background(on ? Theme.accent.opacity(0.16) : .clear, in: .rect(cornerRadius: 8))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func ask() {
        if !canvas.state.picked.isEmpty {
            canvas.commenting = true
            return
        }
        talk.wideSide = false
        store.focus += 1
    }

    private func picture() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Add"
        if panel.runModal() == .OK, let url = panel.url { canvas.addPicture(url) }
    }
}

struct StickyIcon: Shape {
    func path(in rect: CGRect) -> Path {
        let fold = rect.width * 0.38, round = rect.width * 0.2
        return Path { path in
            path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
            path.addArc(tangent1End: CGPoint(x: rect.maxX, y: rect.minY), tangent2End: CGPoint(x: rect.minX, y: rect.minY), radius: round)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.minY), tangent2End: CGPoint(x: rect.minX, y: rect.maxY), radius: round)
            path.addArc(tangent1End: CGPoint(x: rect.minX, y: rect.maxY), tangent2End: CGPoint(x: rect.maxX, y: rect.maxY), radius: round)
            path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
            path.closeSubpath()
            path.move(to: CGPoint(x: rect.maxX, y: rect.maxY - fold))
            path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY - fold))
            path.addLine(to: CGPoint(x: rect.maxX - fold, y: rect.maxY))
        }
    }
}

extension View {
    func floating(radius: CGFloat) -> some View {
        background(Theme.menu, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(Theme.border) }
            .shadow(color: .black.opacity(0.14), radius: 10, y: 3)
    }
}

struct PickedBar: View {
    let canvas: Canvas
    let talk: Conversation

    var body: some View {
        let state = canvas.state
        if canvas.commenting {
            CommentField(canvas: canvas, talk: talk)
        } else {
            HStack(spacing: 1) {
                Button { canvas.commenting = true } label: {
                    Label("Comment", systemImage: "text.bubble").font(Theme.small.weight(.medium)).padding(.horizontal, 9).frame(height: 26)
                }
                .buttonStyle(RowButton(radius: 7))
                .help("Tell bax what to change here, C")
                if state.picked.count == 1, state.kind == "text" {
                    IconButton(symbol: "character.cursor.ibeam", help: "Edit text, Return", size: 12.5) { canvas.act("write") }
                }
                if state.picked.count > 1 || state.free == true {
                    AlignMenu(canvas: canvas)
                }
                IconButton(symbol: "plus.square.on.square", help: "Duplicate, ⌘D", size: 12.5) { canvas.act("duplicate") }
                IconButton(symbol: "trash", help: "Delete, ⌫", size: 12.5) { canvas.act("remove") }
            }
            .padding(4)
            .floating(radius: 12)
        }
    }
}

struct AlignMenu: View {
    let canvas: Canvas

    var body: some View {
        Menu {
            Button("Left", systemImage: "align.horizontal.left") { canvas.act("left") }
            Button("Center", systemImage: "align.horizontal.center") { canvas.act("center") }
            Button("Right", systemImage: "align.horizontal.right") { canvas.act("right") }
            Divider()
            Button("Top", systemImage: "align.vertical.top") { canvas.act("top") }
            Button("Middle", systemImage: "align.vertical.center") { canvas.act("middle") }
            Button("Bottom", systemImage: "align.vertical.bottom") { canvas.act("bottom") }
            if canvas.state.picked.count > 2 {
                Divider()
                Button("Space Out Horizontally", systemImage: "distribute.horizontal.center") { canvas.act("spreadX") }
                Button("Space Out Vertically", systemImage: "distribute.vertical.center") { canvas.act("spreadY") }
            }
        } label: {
            Image(systemName: "align.horizontal.left").font(.system(size: 12.5)).frame(width: 28, height: 26).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(RowButton(radius: 7))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Align")
        .accessibilityLabel("Align")
    }
}

struct CommentField: View {
    @Environment(Store.self) private var store
    @State private var text = ""
    @FocusState private var typing: Bool
    let canvas: Canvas
    let talk: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("What should change here?", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .focused($typing)
                .onSubmit { finish(send: true) }
                .onExitCommand { canvas.commenting = false }
            HStack(spacing: 6) {
                Text(about).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                Spacer(minLength: 8)
                Button("Add") { finish(send: false) }.buttonStyle(PillButton()).help("Keep it and comment on more elements")
                Button("Send") { finish(send: true) }.buttonStyle(PillButton(prominent: true))
            }
            .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty)
        }
        .padding(12)
        .frame(width: 310)
        .floating(radius: 14)
        .onAppear { typing = true }
    }

    private var about: String {
        let state = canvas.state
        return state.picked.count > 1 ? "\(state.picked.count) elements" : state.name ?? ""
    }

    private func finish(send: Bool) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        Task {
            await canvas.comment(text)
            if send { store.sendComments(canvas, in: talk) }
        }
    }
}

struct CommentTray: View {
    @Environment(Store.self) private var store
    let canvas: Canvas
    let talk: Conversation

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(canvas.comments.enumerated()), id: \.element.id) { index, comment in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("\(index + 1)").foregroundStyle(Theme.accent).fontWeight(.semibold).monospacedDigit()
                    Text("\(Text(comment.name).foregroundStyle(Theme.muted))  \(comment.text)").lineLimit(2)
                    Spacer(minLength: 4)
                    Button { canvas.comments.removeAll { $0.id == comment.id } } label: {
                        Image(systemName: "xmark").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remove comment")
                }
            }
            HStack {
                Spacer()
                Button("Clear") { canvas.comments = [] }.buttonStyle(PillButton())
                Button("Send ^[\(canvas.comments.count) comment](inflect: true)") { store.sendComments(canvas, in: talk) }
                    .buttonStyle(PillButton(prominent: true))
            }
        }
        .font(Theme.small)
        .padding(12)
        .frame(maxWidth: 380)
        .floating(radius: 14)
    }
}
