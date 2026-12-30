import AppKit
import SwiftUI

@Observable
final class MenuPerch: NSObject, NSPopoverDelegate {
    var on: Bool {
        didSet {
            UserDefaults.standard.set(on, forKey: "menuBar")
            arrange()
        }
    }
    @ObservationIgnored weak var store: Store?
    @ObservationIgnored private(set) var item: NSStatusItem?
    @ObservationIgnored private var popover: NSPopover?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var tick = 0
    @ObservationIgnored private(set) var mood = Ghost.Mood.asleep
    @ObservationIgnored private var frames: [String: NSImage] = [:]

    override init() {
        on = UserDefaults.standard.bool(forKey: "menuBar")
        super.init()
    }

    func arrange() {
        guard on else {
            timer?.invalidate()
            timer = nil
            if let item { NSStatusBar.system.removeStatusItem(item) }
            item = nil
            return
        }
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: 26)
        item.button?.target = self
        item.button?.action = #selector(click)
        item.button?.setAccessibilityLabel("Bax")
        self.item = item
        watch()
    }

    private func watch() {
        guard on, let store else { return }
        withObservationTracking {
            mood = Self.mood(store)
            _ = Wardrobe.shared.worn
        } onChange: { [weak self] in
            Task { @MainActor in self?.watch() }
        }
        frames = [:]
        draw()
        let moves = mood == .working || mood == .waiting
        if moves, timer == nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            timer = Timer.scheduledTimer(withTimeInterval: 0.28, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.tick += 1
                    self?.draw()
                }
            }
            timer?.tolerance = 0.1
        } else if !moves {
            timer?.invalidate()
            timer = nil
        }
    }

    static func mood(_ store: Store) -> Ghost.Mood {
        let talks = store.talks.values
        if talks.contains(where: { !$0.questions.isEmpty }) { return .waiting }
        return talks.contains { $0.running } ? .working : .asleep
    }

    static func picture(_ mood: Ghost.Mood, tick: Int) -> NSImage? {
        let lift: CGFloat = mood == .waiting && tick % 4 < 2 ? -1.5 : 0
        let view = GhostFrame(pixel: 1, mood: mood, gaze: .zero, tick: tick, outfit: Outfit.none)
            .frame(width: 16, height: 19)
            .offset(y: lift)
            .frame(width: 18, height: 22)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        return renderer.nsImage
    }

    private func draw() {
        let key = "\(mood) \(tick % 24)"
        if frames[key] == nil { frames[key] = Self.picture(mood, tick: tick % 24) }
        item?.button?.image = frames[key]
    }

    @objc private func click() {
        guard let store, let button = item?.button else { return }
        if let popover, popover.isShown { return popover.close() }
        let popover = NSPopover()
        popover.behavior = .transient
        popover.contentViewController = NSHostingController(rootView: PerchList { [weak popover] in popover?.close() }.environment(store))
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
        self.popover = popover
    }
}

struct PerchList: View {
    @Environment(Store.self) private var store
    let close: () -> Void

    var body: some View {
        let talks = store.talks.values.filter { $0.running || !$0.questions.isEmpty }.sorted { $0.started < $1.started }
        let recent = store.sessions.filter { summary in !talks.contains { $0.id == summary.id } }.prefix(talks.isEmpty ? 4 : 2)
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 10) {
                Ghost(pixel: 1.5, mood: MenuPerch.mood(store))
                Text(talks.isEmpty ? "Nothing is running" : "^[\(talks.count) session](inflect: true) running").fontWeight(.medium)
            }
            .padding(.horizontal, 10)
            .padding(.top, 14)
            .padding(.bottom, 8)
            ForEach(talks) { talk in
                row(talk.title, talk.questions.isEmpty ? talk.status : "Needs your OK", talk.questions.isEmpty ? Theme.muted : Theme.waiting) {
                    store.showWindow()
                    store.go(.talk(talk.key))
                }
            }
            ForEach(recent) { summary in
                row(summary.title, summary.chat ? "Chat" : URL(fileURLWithPath: summary.base).lastPathComponent, Theme.muted) {
                    store.showWindow()
                    store.open(summary.id)
                }
            }
            Rectangle().fill(Theme.divider).frame(height: 1).padding(.vertical, 5)
            HStack(spacing: 6) {
                Button("New session") {
                    close()
                    store.showWindow()
                    store.newTalk()
                }
                if store.quick.on {
                    Button("Quick question") {
                        close()
                        store.quick.show()
                    }
                }
                Spacer()
                Button("Open Bax") {
                    close()
                    store.showWindow()
                }
            }
            .buttonStyle(PillButton())
            .padding(4)
        }
        .padding(6)
        .frame(width: 340)
        .font(Theme.body)
        .foregroundStyle(Theme.text)
    }

    private func row(_ title: String, _ detail: String, _ color: Color, _ act: @escaping () -> Void) -> some View {
        Button {
            close()
            act()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(title.isEmpty ? "New" : title).lineLimit(1)
                Text(detail).font(Theme.small).foregroundStyle(color).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
        }
        .buttonStyle(RowButton())
    }
}
