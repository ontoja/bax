import SwiftUI

enum PaneTab: Identifiable {
    case canvas(Canvas)
    case browser(Browser)
    case shell(Shell)
    case files
    case changes
    case aside

    var id: String {
        switch self {
        case .canvas(let canvas): "canvas-\(canvas.id)"
        case .browser(let browser): "browser-\(UInt(bitPattern: ObjectIdentifier(browser)))"
        case .shell(let shell): "shell-\(shell.id)"
        case .files: "files"
        case .changes: "changes"
        case .aside: "aside"
        }
    }

    var side: Side {
        switch self {
        case .canvas: .canvas
        case .browser: .browser
        case .shell: .shell
        case .files: .files
        case .changes: .changes
        case .aside: .aside
        }
    }

    var title: String {
        switch self {
        case .canvas(let canvas): canvas.artifact.title
        case .browser(let browser): browser.label
        case .shell(let shell): shell.name
        case .files: "Files"
        case .changes: "Changes"
        case .aside: "Side chat"
        }
    }

    var symbol: String {
        switch self {
        case .canvas(let canvas): canvas.artifact.symbol
        case .browser: "globe"
        case .shell: "terminal"
        case .files: "folder"
        case .changes: "plus.forwardslash.minus"
        case .aside: "bubble.left.and.bubble.right"
        }
    }
}

extension Browser {
    var label: String {
        guard let url = URL(string: address), !address.isEmpty else { return "New tab" }
        guard let host = url.host() else { return url.lastPathComponent }
        if ["localhost", "127.0.0.1"].contains(host), let port = url.port { return String(port) }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

extension Conversation {
    var active: PaneTab? { side.flatMap(tab) }

    var browsers: [Browser] {
        var all = tabs.compactMap { if case .browser(let browser) = $0 { browser } else { nil } }
        if let browser, !all.contains(where: { $0 === browser }) { all.append(browser) }
        return all
    }

    func tab(_ side: Side) -> PaneTab? {
        switch side {
        case .canvas: canvas.map(PaneTab.canvas)
        case .browser: browser.map(PaneTab.browser)
        case .shell: shell.map(PaneTab.shell)
        case .files: .files
        case .changes: .changes
        case .aside: .aside
        }
    }

    func noteTab(_ side: Side) {
        guard let tab = tab(side) else { return }
        lastTab = tab.id
        guard !tabs.contains(where: { $0.id == tab.id }) else { return }
        PaneWindow.close(tab.id)
        tabs.append(tab)
    }

    func choose(_ tab: PaneTab) {
        switch tab {
        case .canvas(let canvas): self.canvas = canvas
        case .browser(let browser): self.browser = browser
        case .shell(let shell):
            shell.eager = true
            self.shell = shell
        default: break
        }
        side = tab.side
    }

    func reopen() {
        if let tab = tabs.first(where: { $0.id == lastTab }) ?? tabs.last { choose(tab) }
    }

    func remove(_ tab: PaneTab) {
        guard let at = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        let shown = active?.id == tab.id
        tabs.remove(at: at)
        guard shown else { return }
        if tabs.isEmpty { side = nil } else { choose(tabs[min(at, tabs.count - 1)]) }
    }

    func close(_ tab: PaneTab) {
        remove(tab)
        switch tab {
        case .browser(let gone):
            gone.stop()
            if guided === gone { guided = nil }
            if browser === gone { browser = browsers.first { $0 !== gone } }
        case .shell(let gone):
            gone.stop()
            shells.removeAll { $0 === gone }
            if shell === gone { shell = shells.last }
            PaneWindow.close(tab.id)
        default: break
        }
    }
}

struct TabPane: View {
    let tab: PaneTab
    let talk: Conversation

    var body: some View {
        switch tab {
        case .browser(let browser): BrowserPane(browser: browser).id(tab.id)
        case .canvas(let canvas): CanvasPane(talk: talk, canvas: canvas).id(tab.id)
        case .shell(let shell): ShellPane(talk: talk, shell: shell).id(tab.id)
        case .files: if let desk = talk.desk { FilesPane(talk: talk, desk: desk) }
        case .changes: if let review = talk.review { ReviewPane(talk: talk, review: review) }
        case .aside: if let aside = talk.aside { AsidePane(talk: talk, aside: aside) }
        }
    }
}

struct TabStrip: View {
    @Environment(Store.self) private var store
    let talk: Conversation
    let alone: Bool
    let wide: Bool

    var body: some View {
        let active = talk.active?.id
        HStack(spacing: 4) {
            if alone, !store.showSidebar { WindowButtons().padding(.leading, 72) }
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(talk.tabs) { tab in
                            TabLabel(title: tab.title, symbol: tab.symbol, chosen: tab.id == active) { talk.choose(tab) } close: { talk.close(tab) }
                        }
                    }
                }
                .scrollIndicators(.never)
                .onChange(of: active, initial: true) { _, id in
                    guard let id else { return }
                    Task {
                        try? await Task.sleep(for: .milliseconds(60))
                        reader.scrollTo(id)
                    }
                }
            }
            .layoutPriority(1)
            if talk.tabs.count > 1 {
                Menu {
                    ForEach(talk.tabs) { tab in
                        Button { talk.choose(tab) } label: { Label(tab.title, systemImage: tab.id == active ? "checkmark" : tab.symbol) }
                    }
                } label: {
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .medium)).frame(width: 26, height: 26).contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(RowButton(radius: 7))
                .menuIndicator(.hidden)
                .fixedSize()
                .help("All tabs")
                .accessibilityLabel("All tabs")
            }
            NewTabMenu(talk: talk)
            Spacer(minLength: 4)
            if let tab = talk.active {
                IconButton(symbol: "pip", help: "Open in its own window", size: 13) { PaneWindow.open(tab, of: talk, store: store) }
            }
            if wide {
                IconButton(symbol: alone ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                           help: alone ? "Show the conversation" : "Hide the conversation", size: 12) { talk.wideSide.toggle() }
            }
            IconButton(symbol: "sidebar.right", help: "Hide side panel") { talk.side = nil }
        }
        .padding(.horizontal, 8)
        .frame(height: Theme.header)
        .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
    }
}

struct TabLabel: View {
    @State private var hovering = false
    let title: String
    let symbol: String
    let chosen: Bool
    let choose: () -> Void
    let close: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 7) {
                Image(systemName: symbol).font(.system(size: 13)).frame(width: 16)
                Text(title).font(.system(size: 13)).lineLimit(1)
            }
            .foregroundStyle(chosen ? Theme.text : Theme.muted)
            .padding(.leading, 9)
            .padding(.trailing, 27)
            .frame(maxWidth: 146, alignment: .leading)
            .frame(height: 28)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .overlay(alignment: .trailing) {
            if chosen || hovering {
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10.5, weight: .medium)).frame(width: 20, height: 20).contentShape(.rect)
                }
                .buttonStyle(RowButton(radius: 6))
                .padding(.trailing, 5)
                .accessibilityLabel("Close \(title)")
            }
        }
        .background(chosen ? Theme.selected : hovering ? Theme.hover : .clear, in: .rect(cornerRadius: 8))
        .overlay { if chosen { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.border) } }
        .fixedSize()
        .onHover { hovering = $0 }
        .help(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

struct NewTabMenu: View {
    @Environment(Store.self) private var store
    let talk: Conversation

    var body: some View {
        let open = Set(talk.tabs.map(\.id))
        Menu {
            Button("Browser", systemImage: "globe") { store.addBrowser(talk) }
            Button("Terminal", systemImage: "terminal") { store.addShell(talk) }
            if !talk.isChat {
                Button("Files", systemImage: "folder") { if talk.side != .files { store.toggle(.files, in: talk) } }
                Button("Changes", systemImage: "plus.forwardslash.minus") { if talk.side != .changes { store.toggle(.changes, in: talk) } }
            }
            Button("Side Chat", systemImage: "bubble.left.and.bubble.right") { store.openAside(talk) }
            let artifacts = store.artifacts.filter { !open.contains("canvas-\($0.id)") }.prefix(8)
            if !artifacts.isEmpty {
                Section("Creations") {
                    ForEach(artifacts) { artifact in
                        Button(artifact.title, systemImage: artifact.symbol) { Task { await store.show(artifact.id, in: talk) } }
                    }
                }
            }
        } label: {
            Image(systemName: "plus").font(.system(size: 14)).frame(width: 28, height: 26).contentShape(.rect)
        }
        .menuStyle(.button)
        .buttonStyle(RowButton(radius: 7))
        .menuIndicator(.hidden)
        .fixedSize()
        .help("New tab")
        .accessibilityLabel("New tab")
        .task { if store.artifacts.isEmpty { await store.refreshArtifacts() } }
    }
}

final class PaneWindow: NSObject, NSWindowDelegate {
    private static var open: [String: PaneWindow] = [:]
    private let window: NSWindow
    private let tab: PaneTab
    private weak var talk: Conversation?

    static func open(_ tab: PaneTab, of talk: Conversation, store: Store) {
        talk.remove(tab)
        Task {
            try? await Task.sleep(for: .milliseconds(80))
            open[tab.id] = PaneWindow(tab, of: talk, store: store)
        }
    }

    static func close(_ id: String) {
        guard let shown = open.removeValue(forKey: id) else { return }
        shown.window.delegate = nil
        shown.window.close()
    }

    private init(_ tab: PaneTab, of talk: Conversation, store: Store) {
        self.tab = tab
        self.talk = talk
        window = NSWindow(
            contentRect: CGRect(x: 0, y: 0, width: 980, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false
        )
        super.init()
        window.title = tab.title
        window.titlebarAppearsTransparent = true
        window.backgroundColor = NSColor(Theme.main)
        window.isReleasedWhenClosed = false
        window.delegate = self
        let page = TabPane(tab: tab, talk: talk)
            .foregroundStyle(Theme.text)
            .font(Theme.body)
            .tint(Theme.accent)
            .background(Theme.main)
            .environment(store)
        let shell = NSHostingView(rootView: page)
        shell.sizingOptions = []
        window.contentView = shell
        window.center()
        window.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        window.contentView = nil
        Self.open[tab.id] = nil
        guard let talk, !talk.tabs.contains(where: { $0.id == tab.id }) else { return }
        talk.tabs.append(tab)
    }
}
