import SwiftUI

final class AppDelegate: NSObject, NSApplicationDelegate {
    var onQuit: () async -> Void = {}

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        Task {
            await onQuit()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct BaxApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var store = Store()

    var body: some Scene {
        Window("Bax", id: "main") {
            RootView()
                .environment(store)
                .frame(minWidth: 760, minHeight: 520)
                .task {
                    delegate.onQuit = { await store.quit() }
                    await store.start()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(width: 1280, height: 800)
        .defaultLaunchBehavior(.presented)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Session") { store.newTalk() }
                    .keyboardShortcut("n")
                    .disabled(store.tour != nil)
                Button("Search…") { store.searching.toggle() }
                    .keyboardShortcut("k")
                    .disabled(store.tour != nil)
            }
            CommandGroup(replacing: .textEditing) {
                Button("Find…") { find() }
                    .keyboardShortcut("f")
                    .disabled(store.tour != nil || !store.talking || store.current.items.isEmpty)
                Button("Find Next") { store.current.finder.step(1) }
                    .keyboardShortcut("g")
                    .disabled(!store.talking || !store.current.finder.shown)
                Button("Find Previous") { store.current.finder.step(-1) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
                    .disabled(!store.talking || !store.current.finder.shown)
            }
            CommandGroup(replacing: .help) {
                Button("Show the Introduction") { store.startTour() }
                    .disabled(store.tour != nil)
            }
            CommandGroup(replacing: .appSettings) {
                Button("Settings…") { store.go(.settings) }
                    .keyboardShortcut(",")
                    .disabled(store.tour != nil)
            }
            CommandGroup(replacing: .sidebar) {
                Button(store.showSidebar ? "Hide Sidebar" : "Show Sidebar") { store.showSidebar.toggle() }
                    .keyboardShortcut("s", modifiers: [.command, .control])
                Button(store.showPanel ? "Hide Details" : "Show Details") { store.showPanel.toggle() }
                    .keyboardShortcut("p", modifiers: [.command, .option])
                Divider()
                Button(store.current.side == .shell ? "Hide Terminal" : "Show Terminal") { store.toggleShell(store.current) }
                    .keyboardShortcut("`", modifiers: .control)
                    .disabled(!store.talking || store.current.isGroup)
                Button("Files") { store.toggle(.files, in: store.current) }
                    .keyboardShortcut("f", modifiers: [.command, .shift])
                    .disabled(!store.talking || store.current.isChat || store.current.isGroup)
                Button("Changes") { store.toggle(.changes, in: store.current) }
                    .keyboardShortcut("d", modifiers: [.command, .shift])
                    .disabled(!store.talking || store.current.isChat || store.current.isGroup)
                Button("Side Chat") { store.toggleAside(store.current) }
                    .keyboardShortcut(";")
                    .disabled(!store.talking || store.current.isGroup)
                Divider()
                Button("Back") { store.goBack() }
                    .keyboardShortcut("[")
                    .disabled(store.back.isEmpty)
                Button("Forward") { store.goForward() }
                    .keyboardShortcut("]")
                    .disabled(store.forward.isEmpty)
            }
        }
    }

    private func find() {
        if let editor = NSApp.keyWindow?.firstResponder as? NSTextView, editor.usesFindBar {
            let item = NSMenuItem()
            item.tag = NSTextFinder.Action.showFindInterface.rawValue
            editor.performTextFinderAction(item)
        } else {
            store.current.finder.open()
        }
    }
}

struct RootView: View {
    @Environment(Store.self) private var store
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        HStack(spacing: 0) {
            if let tour = store.tour {
                WelcomeView(tour: tour).id(ObjectIdentifier(tour))
            } else {
                Rail()
                if store.showSidebar {
                    SessionPanel()
                        .frame(width: 232)
                        .padding(.trailing, 8)
                        .transition(.move(edge: .leading).combined(with: .opacity))
                }
                Page()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.main)
                    .clipShape(.rect(cornerRadius: 18))
                    .padding([.top, .bottom, .trailing], 8)
            }
        }
        .animation(.easeOut(duration: 0.18), value: store.showSidebar)
        .background(store.tour == nil ? Theme.sidebar : Theme.main)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .tint(Theme.accent)
        .overlay(alignment: .top) { NoticeView() }
        .overlay {
            ZStack {
                if store.searching { Palette().transition(.opacity) }
            }
            .animation(.easeOut(duration: 0.14), value: store.searching)
        }
        .ignoresSafeArea()
        .sheet(item: Bindable(store).gathering) { GroupSheet(draft: $0) }
        .modifier(FreeNoticeSheet(ask: Bindable(store).freeAsk))
        .background(WindowSetup { store.windowShown = $0 })
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in store.seen() }
        .onAppear {
            store.reopen = { openWindow(id: "main") }
            store.notifier.open = { id in
                NSApp.activate()
                openWindow(id: "main")
                store.openFromAlert(id)
            }
        }
    }
}

struct WindowSetup: NSViewRepresentable {
    let shown: (Bool) -> Void

    func makeNSView(context: Context) -> SetupView { SetupView(shown) }

    func updateNSView(_ view: SetupView, context: Context) {}

    final class SetupView: NSView {
        private var watchers: [NSObjectProtocol] = []
        private let shown: (Bool) -> Void

        init(_ shown: @escaping (Bool) -> Void) {
            self.shown = shown
            super.init(frame: .zero)
        }

        required init?(coder: NSCoder) { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watchers.forEach(NotificationCenter.default.removeObserver)
            watchers = []
            guard let window else { return }
            watchers.append(NotificationCenter.default.addObserver(
                forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.report() }
            })
            for name in [NSWindow.didResizeNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                         NSWindow.didExitFullScreenNotification] {
                watchers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.place() }
                })
            }
            DispatchQueue.main.async { [weak self] in
                self?.place()
                self?.report()
            }
        }

        private func report() {
            guard let window else { return }
            shown(window.occlusionState.contains(.visible))
        }

        private func place() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            for (index, kind) in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].enumerated() {
                guard let button = window.standardWindowButton(kind), let bar = button.superview else { continue }
                let middle = Theme.header / 2
                let y = bar.isFlipped ? middle - button.frame.height / 2 : bar.bounds.height - middle - button.frame.height / 2
                button.setFrameOrigin(NSPoint(x: 13 + CGFloat(index) * 20, y: y))
            }
        }
    }
}

struct NoticeView: View {
    @Environment(Store.self) private var store

    var body: some View {
        if let notice = store.notice {
            Text(notice)
                .font(Theme.small)
                .lineLimit(4)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Theme.menu, in: .rect(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(Theme.border))
                .frame(maxWidth: 480)
                .padding(.top, 46)
                .onTapGesture { store.notice = nil }
                .transition(.opacity)
        }
    }
}

struct Page: View {
    @Environment(Store.self) private var store

    var body: some View {
        switch store.route {
        case .home where store.fresh.side != nil:
            TalkView(talk: store.fresh)
                .id(store.fresh.key)
        case .home:
            HomeView(talk: store.fresh)
        case .talk:
            TalkView(talk: store.current)
                .id(store.current.key)
        case .tasks:
            TasksPage()
        case .projects:
            ProjectsPage()
        case .project(let id):
            if let project = store.project(id) { ProjectPage(project: project).id(id) } else { ProjectsPage() }
        case .artifacts:
            ArtifactsPage()
        case .brain:
            BrainPage()
        case .commands:
            LibraryPage()
        case .servers:
            ServersPage()
        case .archive:
            ArchivePage()
        case .shelf:
            ShelfPage()
        case .model(let name):
            if let family = Shelf.shared.family(name) { ModelPage(family: family).id(name) } else { ShelfPage() }
        case .settings:
            SettingsPage()
        }
    }
}

struct Header<Leading: View, Trailing: View>: View {
    @Environment(Store.self) private var store
    @ViewBuilder let leading: Leading
    @ViewBuilder let trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            if !store.showSidebar {
                WindowButtons().padding(.leading, 6)
            }
            leading
                .padding(.leading, store.showSidebar ? 17 : 6)
            Spacer(minLength: 12)
            trailing
        }
        .padding(.trailing, 8)
        .frame(height: Theme.header)
        .background {
            Color.clear.contentShape(.rect).gesture(WindowDragGesture())
        }
    }
}

struct WindowButtons: View {
    @Environment(Store.self) private var store

    var body: some View {
        HStack(spacing: 0) {
            IconButton(symbol: "sidebar.left", help: store.showSidebar ? "Hide sidebar" : "Show sidebar") {
                store.showSidebar.toggle()
            }
            IconButton(symbol: "chevron.left", help: "Back") { store.goBack() }
                .disabled(store.back.isEmpty)
                .opacity(store.back.isEmpty ? 0.35 : 1)
            IconButton(symbol: "chevron.right", help: "Forward") { store.goForward() }
                .disabled(store.forward.isEmpty)
                .opacity(store.forward.isEmpty ? 0.35 : 1)
        }
    }
}
