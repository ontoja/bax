import AppKit
import Foundation
import Network
import SwiftUI
import Testing
@testable import Bax

final class Rig {
    let home: URL
    let store: Store
    let model: FakeModel

    static let binary = URL(fileURLWithPath: #filePath).appending(path: "../../../../target/debug/bax").standardizedFileURL.path

    init() async throws {
        try #require(FileManager.default.isExecutableFile(atPath: Self.binary), "Run cargo build first")
        home = FileManager.default.temporaryDirectory.appending(path: "bax-test-\(UUID().uuidString)").resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: home.appending(path: "work"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: home.appending(path: "commands"), withIntermediateDirectories: true)
        try "---\ndescription: Draft an invoice\n---\nWrite an invoice for $1".write(to: home.appending(path: "commands/invoice.md"), atomically: true, encoding: .utf8)
        model = try await FakeModel()
        try """
        model = "s/m1"
        mode = "ask"
        onboarded = true
        suggest = false

        [providers.s]
        url = "http://127.0.0.1:\(model.port)/v1"

        [mcp.roblox-studio]
        disabled = true
        """.write(to: home.appending(path: "config.toml"), atomically: true, encoding: .utf8)
        NSApplication.shared.setActivationPolicy(.prohibited)
        setenv("BAX_ENGINE", Self.binary, 1)
        for key in ["pins", "collapsed", "folder", "chatMode", "look"] { UserDefaults.standard.removeObject(forKey: key) }
        UserDefaults.standard.set(true, forKey: "welcomed")
        store = Store()
        let path = home.path
        store.engine.environment = { ["BAX_HOME": path, "HOME": path, "PATH": "/usr/bin:/bin"] }
        store.engine.onEvent = { [weak store] in store?.receive($0) }
        await store.connect()
        try #require(store.ready, "\(store.failure ?? "")")
    }

    func close() async {
        await store.quit()
        model.stop()
        if home.lastPathComponent.hasPrefix("bax-test-") { try? FileManager.default.removeItem(at: home) }
    }

    func wait(_ what: String, _ seconds: Double = 10, _ done: () -> Bool) async throws {
        let end = Date.now.addingTimeInterval(seconds)
        while !done() {
            try #require(Date.now < end, "Timed out: \(what)")
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    func say(_ text: String) async throws -> String {
        store.newTalk()
        store.fresh.cwd = home.appending(path: "work").path
        store.fresh.draft = text
        let talk = store.fresh
        store.send(talk)
        try await wait("a reply to \(text)") { talk.id != nil && !talk.running && talk.items.contains { $0.kind == .text } }
        let id = try #require(talk.id)
        try await wait("the session in the list") { self.store.sessions.contains { $0.id == id } }
        return id
    }

    func click(_ x: CGFloat, fromTop y: CGFloat, in window: NSWindow) {
        let place = NSPoint(x: x, y: window.frame.height - y)
        for kind in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = NSEvent.mouseEvent(
                with: kind, location: place, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: kind == .leftMouseDown ? 1 : 0
            )
            if let event { window.sendEvent(event) }
        }
    }

    func confirm(in window: NSWindow) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36
        )
        if let event, !window.performKeyEquivalent(with: event) { window.sendEvent(event) }
    }

    func paint(_ view: some View, dark: Bool, size: CGSize = CGSize(width: 1100, height: 760)) async throws -> Int {
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let host = NSHostingView(rootView: view.environment(store).environment(\.colorScheme, dark ? .dark : .light))
        window.contentView = host
        try await Task.sleep(for: .milliseconds(250))
        host.layoutSubtreeIfNeeded()
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        window.contentView = nil
        window.close()
        let bytes = try #require(picture.bitmapData)
        var colors: Set<UInt32> = []
        for y in stride(from: 0, to: picture.pixelsHigh, by: 3) {
            for x in stride(from: 0, to: picture.pixelsWide, by: 3) {
                let at = bytes + y * picture.bytesPerRow + x * picture.bitsPerPixel / 8
                colors.insert(UInt32(at[0]) << 16 | UInt32(at[1]) << 8 | UInt32(at[2]))
            }
        }
        return colors.count
    }
}

nonisolated final class Heard: @unchecked Sendable {
    private let lock = NSLock()
    private var requests: [String] = []

    var all: [String] { lock.withLock { requests } }

    func add(_ request: String) { lock.withLock { requests.append(request) } }
}

nonisolated final class FakeModel: @unchecked Sendable {
    private let listener: NWListener
    let port: UInt16
    let heard = Heard()

    init() async throws {
        let options = NWParameters.tcp
        options.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        let listener = try NWListener(using: options)
        self.listener = listener
        listener.newConnectionHandler = { [heard] connection in
            connection.start(queue: .global())
            Self.serve(connection, Data(), heard)
        }
        port = await withCheckedContinuation { ready in
            listener.stateUpdateHandler = { state in
                if case .ready = state {
                    listener.stateUpdateHandler = nil
                    ready.resume(returning: listener.port?.rawValue ?? 0)
                }
            }
            listener.start(queue: .global())
        }
    }

    func stop() { listener.cancel() }

    private static func reply(to request: Data) -> String {
        let messages = (try? JSONSerialization.jsonObject(with: request) as? [String: Any])?["messages"] as? [[String: Any]] ?? []
        let asks = messages.contains { ($0["content"] as? String)?.contains("Connect the shop API") == true }
        let calls = [
            ("secret_ask", #"{"keys":[{"name":"SHOP_KEY","about":"The secret key of the shop","link":"https://example.com/keys"},{"name":"SHOP_ID","about":"The number of the shop"}]}"#),
            ("read", #"{"path":".env"}"#),
        ]
        let done = messages.count { $0["role"] as? String == "tool" }
        guard asks, done < calls.count else {
            return #"{"choices":[{"index":0,"delta":{"content":"The **cart** lives in `shop.ts`."}}]}"#
        }
        let call: [String: Any] = ["index": 0, "id": "c\(done)", "type": "function", "function": ["name": calls[done].0, "arguments": calls[done].1]]
        let data = try? JSONSerialization.data(withJSONObject: ["choices": [["index": 0, "delta": ["tool_calls": [call]]]]])
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    private static func serve(_ connection: NWConnection, _ before: Data, _ heard: Heard) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 1 << 20) { data, _, over, error in
            let all = before + (data ?? Data())
            guard error == nil, !over || data != nil else { return connection.cancel() }
            guard let split = all.range(of: Data("\r\n\r\n".utf8)) else { return serve(connection, all, heard) }
            let head = String(decoding: all[..<split.lowerBound], as: UTF8.self)
            let length = head.lowercased().components(separatedBy: "content-length: ").dropFirst().first.flatMap { Int($0.prefix { $0.isNumber }) } ?? 0
            guard all.count - split.upperBound >= length else { return serve(connection, all, heard) }
            let body: String
            var kind = "text/event-stream"
            if head.hasPrefix("GET") {
                kind = "application/json"
                body = #"{"data":[{"id":"m1"},{"id":"m2"}]}"#
            } else {
                let request = Data(all[split.upperBound...])
                let text = String(decoding: request, as: UTF8.self)
                let fails = text.contains("Break once") && !heard.all.contains { $0.contains("Break once") }
                heard.add(text)
                if fails {
                    let answer = "HTTP/1.1 401 Unauthorized\r\nContent-Type: application/json\r\nContent-Length: 2\r\nConnection: close\r\n\r\n{}"
                    connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
                    return
                }
                let first = reply(to: request)
                body = """
                data: \(first)

                data: {"choices":[{"index":0,"delta":{},"finish_reason":"\(first.contains("tool_calls") ? "tool_calls" : "stop")"}],"usage":{"prompt_tokens":100,"completion_tokens":10}}

                data: [DONE]


                """
            }
            let answer = "HTTP/1.1 200 OK\r\nContent-Type: \(kind)\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n\(body)"
            connection.send(content: Data(answer.utf8), completion: .contentProcessed { _ in connection.cancel() })
        }
    }
}
