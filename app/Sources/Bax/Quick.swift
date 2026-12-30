import AppKit
import Carbon.HIToolbox
import ServiceManagement
import SwiftUI

struct Shortcut: Equatable {
    var code: UInt32
    var modifiers: UInt32
    var label: String

    static let usual = Shortcut(code: UInt32(kVK_Space), modifiers: UInt32(optionKey | shiftKey), label: "⌥⇧Space")

    static func load() -> Shortcut {
        let saved = UserDefaults.standard
        guard let label = saved.string(forKey: "quickLabel") else { return usual }
        return Shortcut(code: UInt32(saved.integer(forKey: "quickCode")), modifiers: UInt32(saved.integer(forKey: "quickModifiers")), label: label)
    }

    func save() {
        let saved = UserDefaults.standard
        saved.set(Int(code), forKey: "quickCode")
        saved.set(Int(modifiers), forKey: "quickModifiers")
        saved.set(label, forKey: "quickLabel")
    }

    init(code: UInt32, modifiers: UInt32, label: String) {
        self.code = code
        self.modifiers = modifiers
        self.label = label
    }

    init?(_ event: NSEvent) {
        let flags = event.modifierFlags
        guard !flags.isDisjoint(with: [.command, .option, .control]) else { return nil }
        let names: [UInt16: String] = [49: "Space", 36: "Return", 48: "Tab", 51: "Delete", 123: "←", 124: "→", 125: "↓", 126: "↑"]
        guard event.keyCode != 53, let key = names[event.keyCode] ?? event.charactersIgnoringModifiers?.uppercased(), !key.isEmpty else { return nil }
        var (bits, text) = (0, "")
        for (flag, bit, sign) in [(NSEvent.ModifierFlags.control, controlKey, "⌃"), (.option, optionKey, "⌥"), (.shift, shiftKey, "⇧"), (.command, cmdKey, "⌘")] where flags.contains(flag) {
            bits |= bit
            text += sign
        }
        self.init(code: UInt32(event.keyCode), modifiers: UInt32(bits), label: text + key)
    }
}

final class HotKey {
    private var key: EventHotKeyRef?
    private static var act: () -> Void = {}
    private static var handler: EventHandlerRef?

    init?(_ shortcut: Shortcut, _ act: @escaping () -> Void) {
        Self.act = act
        if Self.handler == nil {
            var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
            InstallEventHandler(GetApplicationEventTarget(), { _, _, _ in
                MainActor.assumeIsolated { HotKey.act() }
                return noErr
            }, 1, &kind, nil, &Self.handler)
        }
        let id = EventHotKeyID(signature: OSType(0x6261_7871), id: 1)
        guard RegisterEventHotKey(shortcut.code, shortcut.modifiers, id, GetApplicationEventTarget(), 0, &key) == noErr else { return nil }
    }

    func drop() {
        if let key { UnregisterEventHotKey(key) }
        key = nil
    }
}

final class QuickPanel: NSPanel {
    var leave: () -> Void = {}

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) { leave() }

    override func resignKey() {
        super.resignKey()
        leave()
    }
}

@Observable
final class Quick {
    static let size = CGSize(width: 680, height: 620)

    var on: Bool {
        didSet {
            UserDefaults.standard.set(on, forKey: "quick")
            arm()
        }
    }
    var shortcut = Shortcut.load() {
        didSet {
            shortcut.save()
            arm()
        }
    }
    private(set) var problem: String?
    private(set) var shown = false
    var talk: Conversation?
    var draft = ""
    var focus = 0
    @ObservationIgnored weak var store: Store?
    @ObservationIgnored private(set) var panel: QuickPanel?
    @ObservationIgnored private var key: HotKey?
    @ObservationIgnored private var closed = Date.distantPast

    init() {
        on = UserDefaults.standard.bool(forKey: "quick")
    }

    func arm() {
        key?.drop()
        key = nil
        problem = nil
        guard on else { return hide() }
        key = HotKey(shortcut) { [weak self] in self?.toggle() }
        if key == nil { problem = "macOS or another app already uses \(shortcut.label). Pick a different one" }
    }

    func toggle() {
        if shown { hide() } else { show() }
    }

    func show() {
        guard let store else { return }
        if Date.now.timeIntervalSince(closed) > 600, talk?.running != true { talk = nil }
        let panel = panel ?? make(store)
        self.panel = panel
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
        if let area = screen?.visibleFrame {
            panel.setFrameOrigin(NSPoint(x: area.midX - Self.size.width / 2, y: area.maxY - area.height * 0.16 - Self.size.height))
        }
        shown = true
        focus += 1
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        guard shown else { return }
        shown = false
        closed = .now
        panel?.orderOut(nil)
    }

    func submit() {
        guard let store, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        let talk = talk ?? {
            let talk = Conversation(cwd: NSHomeDirectory(), isChat: true, model: store.hello?.model, effort: store.hello?.effort ?? "auto", mode: Mode(rawValue: store.hello?.mode ?? "") ?? .ask)
            talk.quick = true
            return talk
        }()
        self.talk = talk
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if store.post(Outgoing(text: text), to: talk) { draft = "" }
    }

    func openInBax() {
        guard let store, let talk else { return }
        hide()
        store.showWindow()
        talk.quick = false
        store.go(.talk(talk.key))
        self.talk = nil
    }

    private func make(_ store: Store) -> QuickPanel {
        let panel = QuickPanel(
            contentRect: CGRect(origin: .zero, size: Self.size),
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false
        )
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.animationBehavior = .utilityWindow
        panel.contentView = NSHostingView(rootView: QuickView(quick: self).environment(store))
        panel.leave = { [weak self] in self?.hide() }
        return panel
    }
}

struct QuickView: View {
    @Environment(Store.self) private var store
    @FocusState private var typing: Bool
    @Bindable var quick: Quick

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Ghost(pixel: 2.5, mood: mood)
                    .padding(.trailing, 34)
            }
            .padding(.top, 26)
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    TextField(quick.talk == nil ? "Ask bax anything" : "Ask more", text: $quick.draft, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.system(size: 18))
                        .lineLimit(1...5)
                        .focused($typing)
                        .onSubmit { quick.submit() }
                    if let talk = quick.talk, talk.running {
                        IconButton(symbol: "stop.fill", help: "Stop", size: 12) { store.stop(talk) }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 17)
                if let talk = quick.talk {
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    QuickAnswer(talk: talk)
                    Rectangle().fill(Theme.divider).frame(height: 1)
                    HStack(spacing: 8) {
                        Text(ModelName.short(talk.model)).foregroundStyle(Theme.muted)
                        Spacer()
                        Button("New question") {
                            quick.talk = nil
                            typing = true
                        }
                        .buttonStyle(PillButton())
                        Button("Open in Bax") { quick.openInBax() }.buttonStyle(PillButton())
                    }
                    .font(Theme.small)
                    .padding(.leading, 20)
                    .padding(.trailing, 10)
                    .padding(.vertical, 8)
                }
            }
            .background { RoundedRectangle(cornerRadius: 22).fill(Theme.main).shadow(color: .black.opacity(0.22), radius: 22, y: 9) }
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.border) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 26)
        .padding(.bottom, 34)
        .frame(width: Quick.size.width, height: Quick.size.height)
        .foregroundStyle(Theme.text)
        .font(Theme.body)
        .tint(Theme.accent)
        .onChange(of: quick.focus, initial: true) { typing = true }
        .onExitCommand { quick.hide() }
    }

    private var mood: Ghost.Mood {
        guard let talk = quick.talk else { return quick.draft.isEmpty ? .idle : .typing }
        if !talk.questions.isEmpty { return .waiting }
        if talk.running { return .working }
        return quick.draft.isEmpty ? .happy : .typing
    }
}

struct QuickAnswer: View {
    @Environment(Store.self) private var store
    @State private var height: CGFloat = 0
    let talk: Conversation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ForEach(talk.items) { ItemView(item: $0, talk: talk) }
                Progress(talk: talk)
                if let question = talk.questions.first { QuestionCard(question: question, talk: talk).id(question.id) }
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .defaultScrollAnchor(.bottom)
        .frame(height: min(max(height, 60), 400))
        .modifier(LinkOpener(folder: nil, talk: nil))
    }
}

struct QuickSettings: View {
    @Bindable var quick: Quick
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var problem: String?

    var body: some View {
        SettingsGroup(title: "Quick window", note: quick.problem ?? problem ?? "Works while Bax runs, also with its window closed.") {
            SettingsRow(title: "Ask from any app", detail: "A shortcut opens a small field over whatever you are doing") {
                Toggle("Ask from any app", isOn: $quick.on).labelsHidden().toggleStyle(.switch)
            }
            if quick.on {
                SettingsRow(title: "Shortcut", detail: "Click it, then press the new keys") { ShortcutField(quick: quick) }
            }
            SettingsRow(title: "Open Bax when you log in") {
                Toggle("Open Bax when you log in", isOn: Binding(get: { login }, set: change)).labelsHidden().toggleStyle(.switch)
            }
        }
    }

    private func change(_ on: Bool) {
        problem = nil
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            problem = "macOS did not change this: \(error.localizedDescription)"
        }
        login = SMAppService.mainApp.status == .enabled
    }
}

struct ShortcutField: View {
    @State private var watcher: Any?
    let quick: Quick

    var body: some View {
        Button(watcher == nil ? quick.shortcut.label : "Press keys…") {
            if watcher == nil { listen() } else { stop() }
        }
        .buttonStyle(PillButton(prominent: watcher != nil))
        .accessibilityLabel("Shortcut, \(quick.shortcut.label)")
        .onDisappear(perform: stop)
    }

    private func listen() {
        watcher = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if let shortcut = Shortcut(event) { quick.shortcut = shortcut }
            if event.keyCode == 53 || Shortcut(event) != nil { stop() }
            return nil
        }
    }

    private func stop() {
        if let watcher { NSEvent.removeMonitor(watcher) }
        watcher = nil
    }
}
