import AppKit
import PDFKit
import UniformTypeIdentifiers
import WebKit

nonisolated struct SheetSpot: Decodable, Sendable {
    let name: String
    let x: Double
    let y: Double
    let width: Double
    let height: Double
    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

final class CanvasSheet: NSObject, WKNavigationDelegate {
    private let web: WKWebView
    private let pages: PageSource
    private var waiting: CheckedContinuation<Void, Error>?
    private(set) var spots: [SheetSpot] = []

    private init(_ pages: PageSource) {
        self.pages = pages
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(pages, forURLScheme: PageSource.scheme)
        setup.websiteDataStore = .nonPersistent()
        setup.suppressesIncrementalRendering = true
        web = WKWebView(frame: CGRect(x: 0, y: 0, width: 1440, height: 900), configuration: setup)
        super.init()
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        web.navigationDelegate = self
    }

    static func open(_ artifact: Artifact, html: String) async throws -> CanvasSheet {
        let pages = PageSource(folder: URL(fileURLWithPath: artifact.folder ?? "/dev/null"))
        pages.pages["sheet"] = PageSource.sealed(html)
        let sheet = CanvasSheet(pages)
        try await withCheckedThrowingContinuation { (waiting: CheckedContinuation<Void, Error>) in
            sheet.waiting = waiting
            sheet.web.load(URLRequest(url: pages.address(artifact.id, "sheet")))
        }
        try await sheet.prepare(artifact.kind)
        return sheet
    }

    private func prepare(_ kind: String) async throws {
        _ = try await js("document.documentElement.dataset.baxKind = kind", ["kind": kind])
        _ = try await web.evaluateJavaScript(CanvasScript.sheet, contentWorld: Canvas.world)
        spots = try await list()
        guard let last = spots.map(\.rect).reduce(CGRect?.none, { $0?.union($1) ?? $1 }) else {
            throw EngineError(message: "The artifact has nothing to show")
        }
        web.frame.size = CGSize(width: ceil(last.maxX), height: ceil(last.maxY))
        _ = try? await js("await Promise.race([document.fonts.ready, new Promise((r) => setTimeout(r, 2500))])")
        _ = try? await js("await Promise.all([...document.images].map((i) => i.decode().catch(() => 0)))")
        try await Task.sleep(for: .milliseconds(120))
    }

    private func list() async throws -> [SheetSpot] {
        guard let text = try await js("return JSON.stringify(baxSheet.spots)") as? String else { return [] }
        return try JSONDecoder().decode([SheetSpot].self, from: Data(text.utf8))
    }

    @discardableResult
    private func js(_ code: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        try await web.callAsyncJavaScript(code, arguments: arguments, in: nil, contentWorld: Canvas.world)
    }

    func picture(_ rect: CGRect, scale: CGFloat, clear: Bool = false) async throws -> NSBitmapImageRep {
        let setup = WKSnapshotConfiguration()
        setup.rect = rect
        setup.snapshotWidth = NSNumber(value: Double(rect.width * scale))
        let image = try await web.takeSnapshot(configuration: setup)
        let width = max(Int((rect.width * scale).rounded()), 1), height = max(Int((rect.height * scale).rounded()), 1)
        guard let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { throw EngineError(message: "The picture could not be made") }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        let full = NSRect(x: 0, y: 0, width: width, height: height)
        if !clear {
            NSColor.white.setFill()
            full.fill()
        }
        image.draw(in: full)
        context.flushGraphics()
        return bitmap
    }

    func look(_ name: String?) async throws -> [String: Any] {
        var rect = spots.map(\.rect).reduce(CGRect.null) { $0.union($1) }
        if let name, !name.isEmpty {
            guard let spot = spots.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else {
                throw EngineError(message: "There is no “\(name)”. There are: \(spots.map(\.name).joined(separator: ", "))")
            }
            rect = spot.rect
        }
        rect.size.height = min(rect.height, rect.width * 3)
        let scale = min(1, 1500 / max(rect.width, rect.height))
        guard let data = try await picture(rect, scale: scale).representation(using: .jpeg, properties: [.compressionFactor: 0.85]) else {
            throw EngineError(message: "The picture could not be made")
        }
        return [
            "image": data.base64EncodedString(), "url": name.map { "“\($0)”" } ?? "all of it", "width": Int(rect.width),
            "height": Int(rect.height), "console": [String](), "notes": [String](),
        ]
    }

    func png(_ spot: SheetSpot) async throws -> Data {
        let scale = min(2, 8000 / max(spot.width, spot.height))
        guard let data = try await picture(spot.rect, scale: scale, clear: true).representation(using: .png, properties: [:]) else {
            throw EngineError(message: "The picture could not be made")
        }
        return data
    }

    func pdf() async throws -> Data {
        let file = PDFDocument()
        for spot in spots {
            let setup = WKPDFConfiguration()
            setup.rect = spot.rect
            let data = try await web.pdf(configuration: setup)
            guard let part = PDFDocument(data: data) else { continue }
            for at in 0..<part.pageCount {
                if let page = part.page(at: at) { file.insert(page, at: file.pageCount) }
            }
        }
        guard let data = file.dataRepresentation() else { throw EngineError(message: "The PDF could not be made") }
        return data
    }

    func slides() async throws -> [[String: Any]] {
        var out: [[String: Any]] = []
        for at in spots.indices {
            guard var slide = try await js("return baxSheet.parts(at)", ["at": at]) as? [String: Any],
                  var parts = slide["parts"] as? [[String: Any]] else { continue }
            for index in parts.indices {
                guard let shot = parts[index]["shot"] as? Int,
                      let text = try await js("return baxSheet.alone(shot)", ["shot": shot]) as? String,
                      let spot = try? JSONDecoder().decode(SheetSpot.self, from: Data(text.utf8)) else { continue }
                try await Task.sleep(for: .milliseconds(40))
                let rect = spot.rect.integral
                let data = try await picture(rect, scale: 2, clear: true).representation(using: .png, properties: [:])
                parts[index]["data"] = data?.base64EncodedString()
                parts[index]["width"] = rect.width
                parts[index]["height"] = rect.height
            }
            _ = try await js("return baxSheet.alone(0)")
            slide["parts"] = parts
            out.append(slide)
        }
        return out
    }

    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
        waiting?.resume()
        waiting = nil
    }

    func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        waiting?.resume(throwing: error)
        waiting = nil
    }

    func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        waiting?.resume(throwing: error)
        waiting = nil
    }

    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.scheme == PageSource.scheme ? .allow : .cancel
    }
}

enum CanvasExport: String, CaseIterable, Identifiable {
    case html, pdf, png, pptx

    var id: String { rawValue }

    var title: String {
        switch self {
        case .html: "Web Page (HTML)…"
        case .pdf: "PDF…"
        case .png: "Pictures (PNG)…"
        case .pptx: "PowerPoint…"
        }
    }

    static func run(_ kind: CanvasExport, _ canvas: Canvas, store: Store) {
        let name = canvas.artifact.title.replacing(#/[\/:]/#, with: "-")
        let many = kind == .png && canvas.boards.count > 1
        guard let target = many ? folder() : file(name, kind) else { return }
        store.tell("Exporting…")
        Task {
            await store.attempt {
                try await write(kind, canvas, store, to: target, many: many)
                store.tell("Saved \(target.lastPathComponent)")
                NSWorkspace.shared.activateFileViewerSelecting([target])
            }
        }
    }

    static func write(_ kind: CanvasExport, _ canvas: Canvas, _ store: Store, to target: URL, many: Bool) async throws {
        if kind == .html {
            try Data(try await canvas.page().utf8).write(to: target)
            return
        }
        let sheet = try await CanvasSheet.open(canvas.artifact, html: await canvas.source())
        switch kind {
        case .pdf:
            try await sheet.pdf().write(to: target)
        case .png where many:
            for (at, spot) in sheet.spots.enumerated() {
                let name = "\(canvas.artifact.title) \(at + 1) \(spot.name)".replacing(#/[\/:]/#, with: "-")
                try await sheet.png(spot).write(to: target.appending(path: "\(name).png"))
            }
        case .png:
            guard let spot = sheet.spots.first else { return }
            try await sheet.png(spot).write(to: target)
        default:
            let slides = try await sheet.slides()
            try await store.engine.run("artifact_pptx", ["title": canvas.artifact.title, "slides": slides, "path": target.path])
        }
    }

    private static func file(_ name: String, _ kind: CanvasExport) -> URL? {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(name).\(kind.rawValue)"
        panel.allowedContentTypes = [UTType(filenameExtension: kind.rawValue)].compactMap { $0 }
        panel.canCreateDirectories = true
        return panel.runModal() == .OK ? panel.url : nil
    }

    private static func folder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Export Here"
        panel.message = "Choose a folder. Each screen becomes its own picture"
        return panel.runModal() == .OK ? panel.url : nil
    }
}

final class Presenter: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    private static var current: Presenter?
    private let window: StageWindow
    private let web: WKWebView
    private let options = NSApp.presentationOptions
    private let first: Int

    static func start(_ canvas: Canvas, at first: Int, store: Store) {
        Task {
            await store.attempt {
                let page = try await canvas.page()
                current?.stop()
                current = Presenter(canvas.artifact, page: page, first: first)
            }
        }
    }

    private init(_ artifact: Artifact, page: String, first: Int) {
        self.first = first
        let pages = PageSource(folder: URL(fileURLWithPath: artifact.folder ?? "/dev/null"))
        pages.pages["show"] = PageSource.sealed(page)
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(pages, forURLScheme: PageSource.scheme)
        setup.websiteDataStore = .nonPersistent()
        let screen = (NSApp.keyWindow?.screen ?? NSScreen.main)?.frame ?? CGRect(x: 0, y: 0, width: 1280, height: 800)
        web = WKWebView(frame: CGRect(origin: .zero, size: screen.size), configuration: setup)
        window = StageWindow(contentRect: screen, styleMask: .borderless, backing: .buffered, defer: false)
        super.init()
        web.navigationDelegate = self
        window.isReleasedWhenClosed = false
        window.backgroundColor = .black
        window.level = .screenSaver
        window.contentView = web
        window.leave = { [weak self] in self?.stop() }
        window.setFrame(screen, display: true)
        NSApp.presentationOptions = [.hideDock, .hideMenuBar]
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(web)
        web.load(URLRequest(url: pages.address(artifact.id, "show")))
    }

    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
        web.evaluateJavaScript("window.baxShow?.(\(first))")
        window.makeFirstResponder(web)
    }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {}

    private func stop() {
        NSApp.presentationOptions = options
        window.orderOut(nil)
        Self.current = nil
    }
}

final class StageWindow: NSWindow {
    var leave: () -> Void = {}
    override var canBecomeKey: Bool { true }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown, event.keyCode == 53 { return leave() }
        super.sendEvent(event)
    }

    override func resignKey() {
        super.resignKey()
        leave()
    }
}
