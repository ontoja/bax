import AppKit
import Observation
import WebKit

nonisolated struct BrowserStep: Decodable, Sendable {
    let action: String
    var ref: Int?
    var text: String?
    var enter: Bool?
    var accept: Bool?
}

nonisolated struct BrowserAction: Decodable, Sendable {
    let kind: String
    var url: String?
    var path: String?
    var root: String?
    var size: String?
    var steps: [BrowserStep]?
    var origin: String?
    var code: String?
    var labels: Bool?
    var id: String?
    var name: String?
    var ref: Int?
    var hands: [HandStep]?
}

enum BrowserSize: String, CaseIterable, Identifiable {
    case desktop, tablet, phone

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var points: CGSize {
        switch self {
        case .desktop: CGSize(width: 1280, height: 800)
        case .tablet: CGSize(width: 820, height: 1100)
        case .phone: CGSize(width: 390, height: 844)
        }
    }

    var symbol: String {
        switch self {
        case .desktop: "laptopcomputer"
        case .tablet: "ipad"
        case .phone: "iphone"
        }
    }
}

struct BrowserTrace: Identifiable, Equatable {
    let id = UUID()
    let text: String
    var failed = false
}

@Observable
final class Browser: NSObject {
    private(set) var address = ""
    private(set) var title = ""
    private(set) var loading = false
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var working = false
    private(set) var target: CGRect?
    private(set) var trace: [BrowserTrace] = []
    private(set) var generation = 0
    private(set) var rest = Rest.awake
    private(set) var still: NSImage?
    var size: BrowserSize = .desktop

    @ObservationIgnored private(set) var web: WKWebView?
    @ObservationIgnored private var observers: [NSKeyValueObservation] = []
    @ObservationIgnored private var pending = 0
    @ObservationIgnored private var console: [String] = []
    @ObservationIgnored private var notes: [String] = []
    @ObservationIgnored private var loadError: String?
    @ObservationIgnored private var accept = false
    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var scripting = false
    @ObservationIgnored private var job: Task<[String: Any], Error>?
    @ObservationIgnored private var fade: Task<Void, Never>?
    @ObservationIgnored private var resting: Task<Void, Never>?
    @ObservationIgnored private var saved: Any?
    @ObservationIgnored private var seen = false
    @ObservationIgnored var needed: () -> Bool = { false }

    enum Rest { case awake, light, asleep }

    private static let world = WKContentWorld.world(name: "bax")

    static func clearData() async {
        await WKWebsiteDataStore.default().removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }

    func view() -> WKWebView {
        if let web { return web }
        let web = make()
        guard let url = URL(string: address), !address.isEmpty else { return web }
        if let saved, !url.isFileURL {
            web.interactionState = saved
        } else {
            load(url)
        }
        saved = nil
        return web
    }

    private func make() -> WKWebView {
        let setup = WKWebViewConfiguration()
        setup.websiteDataStore = .default()
        setup.applicationNameForUserAgent = "Version/26.0 Safari/605.1.15"
        setup.preferences.javaScriptCanOpenWindowsAutomatically = true
        setup.preferences.inactiveSchedulingPolicy = .none
        setup.mediaTypesRequiringUserActionForPlayback = .all
        setup.userContentController.addUserScript(
            WKUserScript(source: BrowserScript.page, injectionTime: .atDocumentStart, forMainFrameOnly: false, in: .page)
        )
        setup.userContentController.addUserScript(
            WKUserScript(source: BrowserScript.tools, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: Self.world)
        )
        setup.userContentController.add(Listener(self), contentWorld: .page, name: "baxPage")
        let web = WKWebView(frame: CGRect(origin: .zero, size: size.points), configuration: setup)
        web.navigationDelegate = self
        web.uiDelegate = self
        web.isInspectable = true
        web.allowsBackForwardNavigationGestures = true
        observers = [
            web.observe(\.url) { [weak self] web, _ in MainActor.assumeIsolated { self?.follow(web) } },
            web.observe(\.title) { [weak self] web, _ in MainActor.assumeIsolated { self?.follow(web) } },
            web.observe(\.isLoading) { [weak self] web, _ in MainActor.assumeIsolated { self?.follow(web) } },
            web.observe(\.canGoBack) { [weak self] web, _ in MainActor.assumeIsolated { self?.follow(web) } },
            web.observe(\.canGoForward) { [weak self] web, _ in MainActor.assumeIsolated { self?.follow(web) } },
        ]
        self.web = web
        generation += 1
        return web
    }

    func watch(_ shown: Bool) {
        guard shown != seen || resting == nil && !shown else { return }
        seen = shown
        resting?.cancel()
        if shown { wake() } else { settleDown() }
    }

    func sleep() {
        guard !working, web != nil else { return }
        doze()
    }

    static func detach(_ web: WKWebView) {
        guard web.superview != nil else { return }
        let zoom = web.pageZoom
        web.removeFromSuperview()
        web.frame.size = CGSize(width: web.frame.width / zoom, height: web.frame.height / zoom)
        web.pageZoom = 1
    }

    private func settleDown() {
        guard !seen else { return }
        resting?.cancel()
        resting = Task {
            try? await Task.sleep(for: .seconds(1.5))
            while !Task.isCancelled, let web, await web.requestMediaPlaybackState() == .playing {
                try? await Task.sleep(for: .seconds(15))
            }
            guard !Task.isCancelled, !working, let web else { return }
            let typed = (try? await tools("return JSON.stringify(bax.typed())")) as? Bool ?? false
            let picture = try? await web.takeSnapshot(configuration: nil)
            guard !Task.isCancelled, !working else { return }
            if let picture { still = picture }
            rest = .light
            Self.detach(web)
            pace()
            guard !typed else { return }
            let patience = UserDefaults.standard.double(forKey: "browserSleep")
            repeat {
                try? await Task.sleep(for: .seconds(patience > 0 ? patience : 300))
            } while !Task.isCancelled && needed()
            guard !Task.isCancelled, !working else { return }
            doze()
        }
    }

    private func doze() {
        saved = web?.interactionState
        rest = .asleep
        discard()
    }

    private func wake() {
        guard rest != .awake else { return }
        rest = .awake
        pace()
        generation += 1
        resting = Task {
            let limit = ContinuousClock.now + .seconds(12)
            repeat {
                try? await Task.sleep(for: .milliseconds(150))
            } while !Task.isCancelled && ContinuousClock.now < limit && web?.isLoading != false
            if !Task.isCancelled { still = nil }
        }
    }

    private func pace() {
        web?.configuration.preferences.inactiveSchedulingPolicy = working || rest == .awake ? .none : .suspend
    }

    private func discard() {
        observers = []
        web?.stopLoading()
        web?.removeFromSuperview()
        web?.configuration.userContentController.removeAllUserScripts()
        web?.configuration.userContentController.removeAllScriptMessageHandlers()
        web = nil
        loading = false
        pending = 0
        generation += 1
    }

    private func follow(_ web: WKWebView) {
        let url = web.url?.absoluteString ?? ""
        if !url.isEmpty, url != "about:blank" { address = url }
        title = web.title ?? ""
        loading = web.isLoading
        canGoBack = web.canGoBack
        canGoForward = web.canGoForward
    }

    private func load(_ url: URL) {
        loadError = nil
        pending = 0
        saved = nil
        let web = web ?? make()
        if url.isFileURL {
            web.loadFileURL(url, allowingReadAccessTo: root ?? url)
        } else {
            web.load(URLRequest(url: url))
        }
    }

    func visit(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let local = text.hasPrefix("localhost") || text.hasPrefix("127.0.0.1")
        let full = text.contains("://") ? text : text.contains(" ") || !(text.contains(".") || local)
            ? "https://duckduckgo.com/?q=\(text.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? "")"
            : "\(local ? "http" : "https")://\(text)"
        guard let url = URL(string: full), ["http", "https"].contains(url.scheme) else { return }
        load(url)
    }

    func back() { web?.goBack() }
    func forward() { web?.goForward() }
    func reload() {
        guard let web else {
            _ = view()
            return
        }
        if loading { web.stopLoading() } else { web.reload() }
    }

    func stop() {
        job?.cancel()
        web?.stopLoading()
        if scripting { discard() }
    }

    func perform(_ action: BrowserAction) async throws -> [String: Any] {
        job?.cancel()
        let job = Task { try await run(action) }
        self.job = job
        working = action.kind != "where"
        if working, !seen {
            resting?.cancel()
            rest = .light
            still = nil
        }
        pace()
        defer {
            if self.job == job {
                working = false
                accept = false
                self.job = nil
                settleDown()
            }
        }
        return try await job.value
    }

    private func run(_ action: BrowserAction) async throws -> [String: Any] {
        if let wanted = action.size.flatMap(BrowserSize.init), wanted != size {
            size = wanted
            generation += 1
            if web?.superview == nil { web?.frame.size = wanted.points }
            try await Task.sleep(for: .milliseconds(250))
        }
        switch action.kind {
        case "open":
            return try await open(action)
        case "where":
            guard !address.isEmpty else { throw EngineError(message: "No page is open. Use browser_open first") }
            return ["url": address, "origin": origin]
        case "read":
            try await needPage()
            await settle(0)
            note("Read the page")
            return try await read()
        case "act":
            return try await act(action)
        case "look":
            return try await look(action)
        case "script":
            return try await script(action)
        default:
            throw EngineError(message: "The browser cannot do \(action.kind)")
        }
    }

    private var origin: String {
        guard let url = URL(string: address) else { return "" }
        return "\(url.scheme ?? "")://\(url.host() ?? "")\(url.port.map { ":\($0)" } ?? "")"
    }

    private func needPage() async throws {
        guard !address.isEmpty else { throw EngineError(message: "No page is open. Use browser_open first") }
        if web == nil {
            _ = view()
            await settle(150)
        }
    }

    private func open(_ action: BrowserAction) async throws -> [String: Any] {
        let url: URL
        if let path = action.path {
            url = URL(fileURLWithPath: path)
            root = URL(fileURLWithPath: action.root ?? path)
        } else if let text = action.url, let web = URL(string: text) {
            url = web
        } else {
            throw EngineError(message: "That is not an address")
        }
        console = []
        notes = []
        note("Open \(url.isFileURL ? url.lastPathComponent : url.host() ?? url.absoluteString)")
        load(url)
        await settle(150)
        if let loadError {
            markFailed()
            throw EngineError(message: "\(url.absoluteString) did not open: \(loadError)")
        }
        return try await read()
    }

    private func act(_ action: BrowserAction) async throws -> [String: Any] {
        try await needPage()
        let steps = action.steps ?? []
        var failed: String?
        for (index, step) in steps.enumerated() {
            try Task.checkCancellation()
            if origin != action.origin {
                failed = index == 0
                    ? "The user moved the browser to \(address), so nothing was done."
                    : "Step \(index) led to another site, \(address). Steps from \(index + 1) on were not run."
                break
            }
            do {
                accept = step.accept == true
                try await perform(step)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                markFailed()
                let done = index == 0 ? "Nothing before it." : "Steps 1 to \(index) worked."
                failed = "Step \(index + 1) (\(step.action)) failed: \(error.localizedDescription). \(done)"
                break
            }
        }
        accept = false
        var page = try await read()
        if let failed { page["failed"] = failed }
        return page
    }

    private func perform(_ step: BrowserStep) async throws {
        let web = view()
        loadError = nil
        switch step.action {
        case "back":
            guard web.canGoBack else { throw EngineError(message: "there is no earlier page") }
            note("Go back")
            web.goBack()
        case "forward":
            guard web.canGoForward else { throw EngineError(message: "there is no later page") }
            note("Go forward")
            web.goForward()
        case "reload":
            note("Reload")
            web.reload()
        case "wait":
            let text = step.text ?? ""
            note("Wait for \(text)")
            if let seconds = Double(text.trimmingCharacters(in: .letters.union(.whitespaces))), text.count < 6 {
                try await Task.sleep(for: .seconds(min(max(seconds, 0), 15)))
            } else {
                let end = ContinuousClock.now + .seconds(15)
                while (try? await tools("return JSON.stringify(bax.has(text))", ["text": text])) as? Bool != true {
                    guard ContinuousClock.now < end else { throw EngineError(message: "“\(text)” did not appear in 15 seconds") }
                    try await Task.sleep(for: .milliseconds(200))
                }
            }
            return
        default:
            var name = ""
            if let ref = step.ref {
                let place = try await tools("return JSON.stringify(bax.place(ref))", ["ref": ref]) as? [String: Any]
                name = place?["name"] as? String ?? ""
                point(at: place?["box"])
            }
            note(Self.words(step, name))
            var given: [String: Any] = ["action": step.action, "enter": step.enter == true]
            if let ref = step.ref { given["ref"] = ref }
            if let text = step.text { given["text"] = text }
            do {
                _ = try await tools("return JSON.stringify(bax.step(step))", ["step": given])
            } catch where web.isLoading && (error as? EngineError)?.message == Self.gone {
            }
        }
        await settle(120)
        if let loadError { throw EngineError(message: loadError) }
    }

    private static func words(_ step: BrowserStep, _ name: String) -> String {
        let name = name.isEmpty ? step.ref.map { "[\($0)]" } ?? "" : name
        switch step.action {
        case "click": return "Click \(name)"
        case "type": return "Type in \(name)"
        case "select": return "Choose \(step.text ?? "") in \(name)"
        case "press": return "Press \(step.text ?? "Enter")"
        case "hover": return "Point at \(name)"
        case "scroll": return "Scroll \(step.text ?? "down")"
        default: return step.action.capitalized
        }
    }

    private func look(_ action: BrowserAction) async throws -> [String: Any] {
        try await needPage()
        await settle(0)
        note("Take a screenshot")
        let web = view()
        let zoom = web.pageZoom
        var area = CGRect(origin: .zero, size: CGSize(width: web.bounds.width / zoom, height: web.bounds.height / zoom))
        let whole = area
        if let ref = action.ref {
            let place = try await tools("return JSON.stringify(bax.place(ref))", ["ref": ref]) as? [String: Any]
            guard let box = Self.rect(place?["box"])?.insetBy(dx: -8, dy: -8).intersection(whole), box.width > 4, box.height > 4 else {
                throw EngineError(message: "[\(ref)] has no visible size")
            }
            area = box
        }
        let marks = action.labels == true ? try await tools("return JSON.stringify(bax.marks())") as? [[String: Any]] ?? [] : []
        let scale = action.ref == nil ? 1 : min(max(600 / area.width, 1), 2)
        let shot = WKSnapshotConfiguration()
        shot.rect = CGRect(x: area.minX * zoom, y: area.minY * zoom, width: area.width * zoom, height: area.height * zoom)
        shot.snapshotWidth = NSNumber(value: Double(area.width * scale))
        let picture = try await web.takeSnapshot(configuration: shot)
        guard let data = Self.jpeg(picture, area: area, scale: scale, marks: marks) else {
            throw EngineError(message: "The screenshot failed")
        }
        return [
            "image": data.base64EncodedString(), "url": address,
            "width": Int(area.width), "height": Int(area.height), "console": takeConsole(), "notes": takeNotes(),
        ]
    }

    private static func rect(_ value: Any?) -> CGRect? {
        guard let box = value as? [String: Any], let x = box["x"] as? Double, let y = box["y"] as? Double,
              let width = box["width"] as? Double, let height = box["height"] as? Double else { return nil }
        return CGRect(x: x, y: y, width: width, height: height)
    }

    private static func jpeg(_ picture: NSImage, area: CGRect, scale: CGFloat, marks: [[String: Any]]) -> Data? {
        let width = Int(area.width * scale), height = Int(area.height * scale)
        guard width > 0, height > 0, let bitmap = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ), let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        NSColor.white.setFill()
        let full = NSRect(x: 0, y: 0, width: width, height: height)
        full.fill()
        picture.draw(in: full)
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11, weight: .bold), .foregroundColor: NSColor.white]
        for mark in marks {
            guard let id = mark["id"] as? Int, let box = rect(mark) else { continue }
            let x = (box.minX - area.minX) * scale, y = CGFloat(height) - (box.minY - area.minY) * scale
            NSColor.systemRed.setStroke()
            NSBezierPath(rect: NSRect(x: x, y: y - box.height * scale, width: box.width * scale, height: box.height * scale)).stroke()
            let text = "\(id)" as NSString
            let size = text.size(withAttributes: style)
            let tag = NSRect(x: max(x, 0), y: min(y, CGFloat(height)) - size.height, width: size.width + 5, height: size.height)
            NSColor.systemRed.setFill()
            tag.fill()
            text.draw(at: NSPoint(x: tag.minX + 2.5, y: tag.minY), withAttributes: style)
        }
        context.flushGraphics()
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }

    private func script(_ action: BrowserAction) async throws -> [String: Any] {
        try await needPage()
        guard origin == action.origin else {
            throw EngineError(message: "The user moved the browser to \(address), so nothing was run")
        }
        note("Run JavaScript")
        scripting = true
        defer { scripting = false }
        let body = """
        const value = await (async () => { \(action.code ?? "")
        })()
        if (value === undefined) return 'undefined'
        if (typeof value === 'string') return value
        try { return JSON.stringify(value, null, 1) ?? String(value) } catch { return String(value) }
        """
        let value = try await call(body, [:], in: .page)
        await settle(50)
        return ["value": value, "console": takeConsole(), "notes": takeNotes()]
    }

    private func read() async throws -> [String: Any] {
        for attempt in 0..<4 {
            do {
                guard var page = try await tools("return JSON.stringify(bax.read())") as? [String: Any] else { break }
                page["console"] = takeConsole()
                page["notes"] = takeNotes() + (page["notes"] as? [String] ?? [])
                return page
            } catch where attempt < 3 && !(error is CancellationError) {
                await settle(300)
            }
        }
        throw EngineError(message: "The page could not be read")
    }

    private func takeConsole() -> [String] {
        defer { console = [] }
        var seen: Set<String> = []
        let unique = console.filter { seen.insert($0).inserted }
        return unique.count > 8 ? Array(unique.prefix(8)) + ["(\(unique.count - 8) more)"] : unique
    }

    private func takeNotes() -> [String] {
        defer { notes = [] }
        return notes
    }

    private static let gone = "The page changed before the step ended"

    private func tools(_ body: String, _ arguments: [String: Any] = [:]) async throws -> Any? {
        let text = try await call(body, arguments, in: Self.world)
        return try JSONSerialization.jsonObject(with: Data(text.utf8), options: .fragmentsAllowed)
    }

    private func call(_ body: String, _ arguments: [String: Any], in world: WKContentWorld) async throws -> String {
        try Task.checkCancellation()
        let web = view()
        let answer: Result<String, Error> = await withCheckedContinuation { continuation in
            web.callAsyncJavaScript(body, arguments: arguments, in: nil, in: world) { result in
                switch result {
                case .success(let value): continuation.resume(returning: .success(value as? String ?? "null"))
                case .failure(let error): continuation.resume(returning: .failure(error))
                }
            }
        }
        try Task.checkCancellation()
        switch answer {
        case .success(let text): return text
        case .failure(let error):
            let details = (error as NSError).userInfo["WKJavaScriptExceptionMessage"] as? String
            let message = details.map { $0.hasPrefix("Error: ") ? String($0.dropFirst(7)) : $0 }
            throw EngineError(message: message ?? Self.gone)
        }
    }

    private func settle(_ first: Int) async {
        let clock = ContinuousClock()
        try? await Task.sleep(for: .milliseconds(first))
        let limit = clock.now + .seconds(20)
        while web?.isLoading == true, clock.now < limit, !Task.isCancelled {
            if loadError != nil { return }
            try? await Task.sleep(for: .milliseconds(60))
        }
        let calm = clock.now + .seconds(4)
        while clock.now < calm, !Task.isCancelled {
            let quiet = (try? await tools("return JSON.stringify(bax.quiet())")) as? Double ?? 0
            if web?.isLoading != true, pending <= 0, quiet > 250 { return }
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    private func point(at value: Any?) {
        guard let box = Self.rect(value), let web else { return }
        let zoom = web.pageZoom
        target = CGRect(x: box.minX * zoom, y: box.minY * zoom, width: box.width * zoom, height: box.height * zoom)
        fade?.cancel()
        fade = Task {
            try? await Task.sleep(for: .milliseconds(1100))
            if !Task.isCancelled { target = nil }
        }
    }

    private func note(_ text: String) {
        trace.append(BrowserTrace(text: text))
        if trace.count > 40 { trace.removeFirst(trace.count - 40) }
    }

    private func markFailed() {
        if !trace.isEmpty { trace[trace.count - 1].failed = true }
    }

    fileprivate func hear(_ kind: String, _ text: String) {
        switch kind {
        case "begin": pending += 1
        case "end": pending = max(pending - 1, 0)
        case "error": if console.count < 200 { console.append(text) }
        case "warn": if console.count < 200 { console.append("warning: \(text)") }
        default: break
        }
    }
}

private final class Listener: NSObject, WKScriptMessageHandler {
    weak var browser: Browser?

    init(_ browser: Browser) { self.browser = browser }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let kind = body["kind"] as? String else { return }
        browser?.hear(kind, String((body["text"] as? String ?? "").prefix(500)))
    }
}

extension Browser: WKNavigationDelegate {
    func webView(_ web: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        if action.shouldPerformDownload {
            refuse("a link wanted to download \(url.lastPathComponent), bax does not download files from pages")
            return .cancel
        }
        switch url.scheme?.lowercased() {
        case "http", "https", "about", "blob", "data": return .allow
        case "file":
            let folder = root?.resolvingSymlinksInPath().path ?? ""
            let path = url.resolvingSymlinksInPath().path
            if !folder.isEmpty, path == folder || path.hasPrefix(folder.hasSuffix("/") ? folder : folder + "/") { return .allow }
            refuse("the page tried to open a file outside its folder")
            return .cancel
        default:
            refuse("the page tried to open another app with \(url.scheme ?? "") and was stopped")
            return .cancel
        }
    }

    func webView(_ web: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            notes.append("the server answered with status \(http.statusCode)")
        }
        if response.canShowMIMEType { return .allow }
        if response.isForMainFrame {
            refuse("\(response.response.suggestedFilename ?? "the file") is a download, bax does not download files from pages")
        }
        return .cancel
    }

    func webView(_ web: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        pending = 0
    }

    func webView(_ web: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webView(_ web: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        fail(error)
    }

    func webViewWebContentProcessDidTerminate(_ web: WKWebView) {
        if rest != .awake, !working {
            doze()
            return
        }
        notes.append("the page crashed and was loaded again")
        web.reload()
    }

    private func fail(_ error: Error) {
        let error = error as NSError
        if error.code == NSURLErrorCancelled || error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        loadError = error.localizedDescription
    }

    private func refuse(_ text: String) {
        notes.append(text)
    }
}

extension Browser: WKUIDelegate {
    func webView(
        _ web: WKWebView, createWebViewWith setup: WKWebViewConfiguration, for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if action.request.url != nil { web.load(action.request) }
        return nil
    }

    func webView(_ web: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        if working {
            notes.append("the page showed a message: “\(message)”")
        } else {
            _ = await dialog(message, frame, cancel: false)
        }
    }

    func webView(_ web: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        guard working else { return await dialog(message, frame, cancel: true) }
        notes.append("the page asked “\(message)” and got \(accept ? "OK" : "Cancel, repeat the step with accept to answer OK")")
        return accept
    }

    func webView(
        _ web: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
        initiatedByFrame frame: WKFrameInfo
    ) async -> String? {
        notes.append("the page asked for text, “\(prompt)”, and got \(accept ? "its suggested answer" : "Cancel")")
        return working && accept ? defaultText : nil
    }

    func webView(_ web: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        guard !working else {
            notes.append("the page wants a file, only the user can choose one in the browser panel")
            return nil
        }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return panel.runModal() == .OK ? panel.urls : nil
    }

    func webView(
        _ web: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo, type: WKMediaCaptureType
    ) async -> WKPermissionDecision {
        .deny
    }

    private func dialog(_ message: String, _ frame: WKFrameInfo, cancel: Bool) async -> Bool {
        let alert = NSAlert()
        alert.messageText = "\(frame.securityOrigin.host.isEmpty ? "The page" : frame.securityOrigin.host) says"
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        if cancel { alert.addButton(withTitle: "Cancel") }
        return alert.runModal() == .alertFirstButtonReturn
    }
}
