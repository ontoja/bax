import SwiftUI

struct Reel<Shot: View>: View {
    let every: Double
    var paused = false
    @ViewBuilder let shot: (Date) -> Shot

    var body: some View {
        if paused || every > 0.05 {
            Film(every: paused ? nil : every, shot: shot)
        } else {
            TimelineView(.animation(minimumInterval: every)) { context in shot(context.date) }
        }
    }
}

private struct Film<Shot: View>: NSViewRepresentable {
    let every: Double?
    let shot: (Date) -> Shot

    func makeNSView(context: Context) -> FilmView { FilmView() }

    func updateNSView(_ view: FilmView, context: Context) {
        let environment = context.environment
        view.show(every: every) { date, size in
            AnyView(shot(date).frame(width: size.width, height: size.height).environment(\.self, environment))
        }
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: FilmView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }

    static func dismantleNSView(_ view: FilmView, coordinator: ()) { view.stop() }
}

final class FilmView: NSView {
    private var shot: ((Date, CGSize) -> AnyView)?
    private var every: Double?
    private var timer: Timer?
    private var image: CGImage?
    private var watcher: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    func show(every: Double?, shot: @escaping (Date, CGSize) -> AnyView) {
        self.shot = shot
        if every != self.every {
            self.every = every
            run()
        }
        develop()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        shot = nil
        if let watcher { NotificationCenter.default.removeObserver(watcher) }
        watcher = nil
    }

    override func setFrameSize(_ size: NSSize) {
        let old = frame.size
        super.setFrameSize(size)
        if size != old { develop() }
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        develop()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let watcher { NotificationCenter.default.removeObserver(watcher) }
        watcher = window.map { window in
            NotificationCenter.default.addObserver(forName: NSWindow.didChangeOcclusionStateNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.run() }
            }
        }
        run()
        develop()
    }

    override func draw(_ dirty: NSRect) {
        guard let image, let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.translateBy(x: 0, y: bounds.height)
        context.scaleBy(x: 1, y: -1)
        context.draw(image, in: bounds)
        context.restoreGState()
    }

    private func run() {
        timer?.invalidate()
        timer = nil
        guard let every, let window, window.occlusionState.contains(.visible) else { return }
        let next = (Date.now.timeIntervalSinceReferenceDate / every).rounded(.down) * every + every
        let timer = Timer(fire: Date(timeIntervalSinceReferenceDate: next), interval: every, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, !self.visibleRect.isEmpty else { return }
                self.develop()
            }
        }
        timer.tolerance = every * 0.1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func develop() {
        guard let shot, let window, bounds.width > 0, bounds.height > 0 else { return }
        let renderer = ImageRenderer(content: shot(.now, bounds.size))
        renderer.scale = window.backingScaleFactor
        image = renderer.cgImage
        layer?.contentsScale = window.backingScaleFactor
        layer?.contents = image
    }
}
