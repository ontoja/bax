import AppKit
import Observation
import WebKit

nonisolated struct ArtifactVersion: Decodable, Equatable, Identifiable, Sendable {
    let number: Int
    let by: String
    let note: String
    let at: Int
    var id: Int { number }
}

nonisolated struct Artifact: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    var title: String
    let kind: String
    let session: String?
    let updated: Int
    let version: Int
    let versions: [ArtifactVersion]
    var html: String?
    var folder: String?

    var isDeck: Bool { kind == "slides" }
    var symbol: String { isDeck ? "play.rectangle" : "paintpalette" }
    var kindName: String { isDeck ? "Slides" : "Design" }
}

nonisolated struct ArtifactPage: Decodable, Sendable {
    let html: String
}

nonisolated struct ArtifactFile: Decodable, Sendable {
    let name: String
}

nonisolated struct Layer: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let parent: String
    let depth: Int
    let name: String
    let kind: String
    let children: Int
    let hidden: Bool

    var symbol: String {
        switch kind {
        case "text": "textformat"
        case "picture": "photo"
        case "icon": "star"
        case "group": "square.on.square.dashed"
        case "board": "rectangle"
        default: "square"
        }
    }
}

nonisolated struct Control: Decodable, Equatable, Identifiable, Sendable {
    struct Option: Decodable, Equatable, Sendable {
        let name: String
        let value: String
    }

    let name: String
    let variable: String
    let type: String
    let min: Double
    let max: Double
    let unit: String
    let options: [Option]
    let value: String
    var id: String { variable }
    var number: Double { Double(value.filter { $0.isNumber || $0 == "." || $0 == "-" }) ?? min }
}

nonisolated struct ElementBox: Decodable, Equatable, Sendable {
    let x: Double
    let y: Double
    let width: Double
    let height: Double
}

nonisolated struct ElementStyle: Decodable, Equatable, Sendable {
    let color: String
    let background: String
    let family: String
    let size: Double
    let weight: Double
    let line: Double
    let spacing: Double
    let align: String
    let radius: Double
    let border: Double
    let borderColor: String
    let opacity: Double
    let padX: Double
    let padY: Double
    let gap: Double
    let direction: String
    let justify: String
    let items: String
    let picture: Bool
    let italic: Bool
}

nonisolated struct CanvasState: Decodable, Equatable, Sendable {
    var picked: [String] = []
    var zoom = 1.0
    var canUndo = false
    var canRedo = false
    var editing = false
    var anchor: ElementBox?
    var name: String?
    var kind: String?
    var board: String?
    var free: Bool?
    var flexible: Bool?
    var box: ElementBox?
    var go: String?
    var style: ElementStyle?
    var tool = "select"
    var at: Int?
}

nonisolated private struct Tree: Decodable, Sendable {
    let layers: [Layer]
    let controls: [Control]
    let notes: [String: String]
    let pages: [String]
    let page: String
}

struct CanvasComment: Identifiable, Equatable {
    let id = UUID()
    let layer: String
    let name: String
    let board: String
    let html: String
    let text: String
}

@Observable
final class Canvas: NSObject, Identifiable {
    enum Mode { case edit, preview }

    private(set) var artifact: Artifact
    private(set) var layers: [Layer] = []
    private(set) var controls: [Control] = []
    private(set) var notes: [String: String] = [:]
    private(set) var places = ["Page 1"]
    private(set) var place = "Page 1"
    private(set) var state = CanvasState()
    private(set) var mode = Mode.edit
    private(set) var looking: Int?
    private(set) var ready = false
    private(set) var shown = false
    private(set) var saving = false
    var comments: [CanvasComment] = [] { didSet { pin() } }
    var commenting = false

    @ObservationIgnored private(set) var web: WKWebView?
    @ObservationIgnored weak var host: NSView?
    @ObservationIgnored private let pages: PageSource
    @ObservationIgnored private weak var store: Store?
    @ObservationIgnored private var pending: String?
    @ObservationIgnored private var saver: Task<Void, Never>?
    @ObservationIgnored private var html: String
    @ObservationIgnored private var viewers = 0
    @ObservationIgnored private var first = 0
    @ObservationIgnored private var resting: Task<Void, Never>?

    static let world = WKContentWorld.world(name: "bax")

    init(_ artifact: Artifact, store: Store) {
        self.artifact = artifact
        self.store = store
        html = artifact.html ?? ""
        pages = PageSource(folder: URL(fileURLWithPath: artifact.folder ?? "/dev/null"))
        super.init()
    }

    var boards: [Layer] { layers.filter { $0.kind == "board" } }
    var id: String { artifact.id }

    func view() -> WKWebView {
        if let web { return web }
        let setup = WKWebViewConfiguration()
        setup.setURLSchemeHandler(pages, forURLScheme: PageSource.scheme)
        setup.userContentController.add(Ear(self), contentWorld: Self.world, name: "baxCanvas")
        let web = CanvasWeb(frame: CGRect(x: 0, y: 0, width: 800, height: 600), configuration: setup)
        web.navigationDelegate = self
        web.isInspectable = true
        web.setValue(false, forKey: "drawsBackground")
        web.underPageBackgroundColor = .clear
        self.web = web
        show()
        return web
    }

    func appear() {
        viewers += 1
        resting?.cancel()
        shown = true
    }

    func disappear() {
        viewers -= 1
        guard viewers <= 0 else { return }
        viewers = 0
        resting = Task {
            await flush()
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { rest() }
        }
    }

    func rest() {
        if let web, mode == .edit, ready {
            web.evaluateJavaScript("window.bax?.settle()", in: nil, in: Self.world) { [weak self] result in
                if case .success(let html as String) = result { self?.save(html) }
            }
        }
        web?.removeFromSuperview()
        web?.configuration.userContentController.removeAllScriptMessageHandlers()
        web = nil
        shown = false
        ready = false
        state = CanvasState()
    }

    var chosen: Int { max(state.at ?? 0, 0) }

    func play(_ at: Int) {
        first = at
        open(.preview)
    }

    func open(_ mode: Mode, version: Int? = nil) {
        guard mode != self.mode || version != looking else { return }
        commenting = false
        Task {
            await flush()
            self.mode = mode
            looking = version
            if version != nil { first = 0 }
            state = CanvasState(zoom: state.zoom)
            show()
        }
    }

    private func show() {
        ready = false
        guard web != nil else { return }
        switch mode {
        case .edit:
            pages.pages["edit"] = PageSource.sealed("<!DOCTYPE html><html><head></head><body></body></html>")
            web?.load(URLRequest(url: pages.address(artifact.id, "edit")))
        case .preview:
            Task {
                do {
                    pages.pages["view"] = PageSource.sealed(try await page(looking))
                    web?.load(URLRequest(url: pages.address(artifact.id, "view")))
                } catch {
                    store?.tell(error.localizedDescription)
                }
            }
        }
    }

    func page(_ version: Int? = nil) async throws -> String {
        guard let store else { return "" }
        await flush()
        var params: [String: Any] = ["id": artifact.id]
        if let version { params["version"] = version }
        let page: ArtifactPage = try await store.engine.call("artifact_page", params)
        return page.html
    }

    func source() async -> String {
        await flush()
        return html
    }

    func refresh(force: Bool = false) async {
        guard let store, let now: Artifact = try? await store.engine.call("artifact", ["id": artifact.id]) else { return }
        guard force || now.version != artifact.version || now.updated > artifact.updated else {
            artifact.title = now.title
            return
        }
        artifact = now
        html = now.html ?? html
        guard web != nil else { return }
        if mode == .edit {
            if ready { await load(keep: true) }
        } else if looking == nil {
            show()
        }
    }

    private func load(keep: Bool) async {
        _ = try? await web?.callAsyncJavaScript(
            "return bax.load(html, kind, keep)", arguments: ["html": html, "kind": artifact.kind, "keep": keep],
            in: nil, contentWorld: Self.world
        )
        ready = true
        pin()
    }

    func flush() async {
        if mode == .edit, ready, let web,
           let html = try? await web.callAsyncJavaScript("return bax.settle()", in: nil, contentWorld: Self.world) as? String {
            save(html)
        }
        await saver?.value
    }

    private func save(_ html: String) {
        pending = html
        guard saver == nil else { return }
        saving = true
        saver = Task {
            while let html = pending, let store {
                pending = nil
                do {
                    let saved: Artifact = try await store.engine.call(
                        "artifact_save", ["id": artifact.id, "html": html, "base": artifact.version]
                    )
                    self.html = html
                    merge(saved)
                    store.noteArtifact(saved)
                } catch {
                    store.tell(error.localizedDescription)
                    pending = nil
                    Task { await self.refresh(force: true) }
                }
            }
            saver = nil
            saving = false
        }
    }

    private func merge(_ new: Artifact) {
        var next = new
        next.folder = artifact.folder
        artifact = next
    }

    func rename(_ title: String) {
        artifact.title = title
    }

    func restore(_ version: Int) async {
        guard let store else { return }
        await store.attempt {
            await flush()
            let saved: Artifact = try await store.engine.call("artifact_restore", ["id": artifact.id, "version": version])
            store.noteArtifact(saved)
            open(.edit)
            await refresh(force: true)
        }
    }

    func act(_ name: String) { run("bax.act(name)", ["name": name]) }

    func hold(_ tool: String) {
        run("bax.tool(name)", ["name": tool])
        if let web { web.window?.makeFirstResponder(web) }
    }

    func turn(to page: String) { run("bax.page(name)", ["name": page]) }

    func addPage() { run("bax.addPage()") }

    func renamePage(_ name: String) { run("bax.renamePage(name)", ["name": name]) }

    func pick(_ ids: [String], show: Bool = false) { run("bax.pick(ids, show)", ["ids": ids, "show": show]) }

    func set(_ name: String, _ value: String?) { run("bax.set(name, value)", ["name": name, "value": value ?? NSNull()]) }

    func setBox(_ name: String, _ value: Double) { run("bax.box(name, value)", ["name": name, "value": value]) }

    func setControl(_ control: Control, _ value: String) {
        run("bax.control(name, value)", ["name": control.variable, "value": value])
    }

    func setAttribute(_ name: String, _ value: String) { run("bax.attribute(name, value)", ["name": name, "value": value]) }

    func renameLayer(_ id: String, _ name: String) { run("bax.rename(id, name)", ["id": id, "name": name]) }

    func setNotes(_ id: String, _ text: String) { run("bax.notes(id, text)", ["id": id, "text": text]) }

    func shift(_ id: String, before other: String?) { run("bax.shift(id, before)", ["id": id, "before": other ?? ""]) }

    func addPicture(_ file: URL) {
        guard let store else { return }
        let size = NSImage(contentsOf: file)?.size ?? CGSize(width: 320, height: 200)
        Task {
            await store.attempt {
                let kept: ArtifactFile = try await store.engine.call("artifact_file", ["id": artifact.id, "path": file.path])
                run("bax.picture(name, width, height)", ["name": kept.name, "width": size.width, "height": size.height])
            }
        }
    }

    var pickedNote: String {
        get async {
            guard mode == .edit, ready, let web else { return "" }
            var parts: [String] = []
            for id in state.picked.prefix(4) {
                let about = try? await web.callAsyncJavaScript("return bax.about(id)", arguments: ["id": id], in: nil, contentWorld: Self.world) as? [String: Any]
                if let html = about?["html"] as? String { parts.append("in \"\(about?["board"] as? String ?? "")\":\n\(html)") }
            }
            return parts.isEmpty ? "" : "The user has this selected in the open artifact, \"this\" or \"it\" may mean it, \(parts.joined(separator: "\n\n"))"
        }
    }

    func comment(_ text: String) async {
        for id in state.picked {
            let about = try? await web?.callAsyncJavaScript(
                "return bax.about(id)", arguments: ["id": id], in: nil, contentWorld: Self.world
            ) as? [String: Any]
            comments.append(CanvasComment(
                layer: id, name: about?["name"] as? String ?? "", board: about?["board"] as? String ?? "",
                html: about?["html"] as? String ?? "", text: text
            ))
        }
        commenting = false
    }

    private func pin() {
        let list = comments.enumerated().map { ["id": $1.layer, "number": $0 + 1] as [String: Any] }
        run("bax.pins(list)", ["list": list])
    }

    private func run(_ code: String, _ arguments: [String: Any] = [:]) {
        guard mode == .edit, ready, let web else { return }
        web.callAsyncJavaScript(code, arguments: arguments, in: nil, in: Self.world)
    }

    fileprivate func hear(_ body: [String: Any]) {
        switch body["kind"] as? String {
        case "state":
            if let next: CanvasState = decode(body["state"]), next != state {
                if next.picked != state.picked { commenting = false }
                state = next
            }
        case "tree":
            guard let tree: Tree = decode(body) else { return }
            if tree.layers != layers { layers = tree.layers }
            if tree.controls != controls { controls = tree.controls }
            if tree.notes != notes { notes = tree.notes }
            if tree.pages != places { places = tree.pages }
            if tree.page != place { place = tree.page }
        case "change":
            if let html = body["html"] as? String { save(html) }
        case "comment":
            commenting = !state.picked.isEmpty
        case "play":
            if let at = body["at"] as? Int { play(max(at, 0)) }
        default:
            break
        }
    }

    private func decode<T: Decodable>(_ value: Any?) -> T? {
        guard let value, let data = try? JSONSerialization.data(withJSONObject: value) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}

final class CanvasWeb: WKWebView {
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) {
        menu.removeAllItems()
    }
}

private final class Ear: NSObject, WKScriptMessageHandler {
    weak var canvas: Canvas?

    init(_ canvas: Canvas) { self.canvas = canvas }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        canvas?.hear(body)
    }
}

extension Canvas: WKNavigationDelegate {
    func webView(
        _ web: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences
    ) async -> (WKNavigationActionPolicy, WKWebpagePreferences) {
        preferences.allowsContentJavaScript = mode == .preview
        guard let url = action.request.url else { return (.cancel, preferences) }
        if url.scheme == PageSource.scheme || url.scheme == "about" { return (.allow, preferences) }
        if action.navigationType == .linkActivated, ["http", "https", "mailto"].contains(url.scheme ?? "") {
            NSWorkspace.shared.open(url)
        }
        return (.cancel, preferences)
    }

    func webView(_ web: WKWebView, didFinish navigation: WKNavigation!) {
        guard web === self.web else { return }
        guard mode == .edit else {
            ready = true
            if first > 0 { web.evaluateJavaScript("window.baxShow?.(\(first))") }
            return
        }
        Task {
            _ = try? await web.evaluateJavaScript(CanvasScript.editor, contentWorld: Self.world)
            await load(keep: false)
        }
    }

    func webViewWebContentProcessDidTerminate(_ web: WKWebView) {
        show()
    }
}

final class PageSource: NSObject, WKURLSchemeHandler {
    static let scheme = "bax-art"
    let folder: URL
    var pages: [String: String] = [:]

    init(folder: URL) { self.folder = folder }

    func address(_ id: String, _ page: String) -> URL {
        URL(string: "\(Self.scheme)://\(id)/\(page)")!
    }

    static func sealed(_ html: String) -> String {
        let rules = [
            "default-src 'none'", "style-src 'unsafe-inline' https://fonts.googleapis.com", "font-src data: https://fonts.gstatic.com \(scheme):",
            "img-src data: blob: \(scheme):", "media-src data: blob: \(scheme):", "script-src 'unsafe-inline'", "form-action 'none'",
        ].joined(separator: "; ")
        let tag = "<meta http-equiv=\"Content-Security-Policy\" content=\"\(rules)\">"
        guard let head = html.range(of: #"<head[^>]*>"#, options: [.regularExpression, .caseInsensitive]) else { return tag + html }
        return html.replacingCharacters(in: head.upperBound..<head.upperBound, with: tag)
    }

    func webView(_ web: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let name = url.lastPathComponent
        let file = folder.appending(path: "assets").appending(path: name)
        let page = url.pathComponents.count == 2 ? pages[name] : nil
        guard let data = page.map({ Data($0.utf8) }) ?? (url.path.hasPrefix("/assets/") ? try? Data(contentsOf: file) : nil) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let type = page == nil ? Self.type(name) : "text/html; charset=utf-8"
        let headers = ["Content-Type": type, "Content-Length": "\(data.count)", "Cache-Control": "no-store"]
        guard let answer = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers) else { return }
        task.didReceive(answer)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ web: WKWebView, stop task: any WKURLSchemeTask) {}

    private static func type(_ name: String) -> String {
        switch name.split(separator: ".").last {
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "svg": "image/svg+xml"
        case "avif": "image/avif"
        case "woff2": "font/woff2"
        case "woff": "font/woff"
        case "otf": "font/otf"
        default: "font/ttf"
        }
    }
}
