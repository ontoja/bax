import AppKit
import SwiftUI
import Testing
@testable import Bax

@Suite(.serialized)
struct AppTests {
    @Test func asksAndArchivesAndFindsAgain() async throws {
        let rig = try await Rig()
        let store = rig.store
        let id = try await rig.say("Where is the cart?")
        store.rename(id, to: "Koszyk i płatności")
        #expect(store.groups.flatMap(\.sessions).map(\.id) == [id])

        store.archive([id], true)
        #expect(store.groups.isEmpty)
        #expect(store.route == .home)
        try await Task.sleep(for: .milliseconds(200))
        await store.refreshSessions()
        #expect(store.sessions.first { $0.id == id }?.archived == true)

        let found = await store.search("shop.ts")
        #expect(found?.sessions.map(\.id) == [id])
        let rows = PaletteIndex(store: store, scope: .all, typed: "shop.ts", found: found).groups().flatMap(\.rows)
        let row = try #require(rows.first)
        #expect(row.id == id)
        #expect(row.archived)
        row.run()
        #expect(store.current.id == id)
        #expect(store.current.finder.shown)
        #expect(store.current.finder.query == "shop.ts")

        let peek: Glimpse = try await store.engine.call("peek", ["session": id, "query": "cart"])
        #expect(peek.hit)
        #expect(peek.turns.first?.own == true)

        let talk = store.current
        talk.draft = "And now?"
        store.send(talk)
        try await rig.wait("the second reply") { !talk.running && talk.items.count { $0.kind == .text } >= 2 }
        try await rig.wait("the session back in the sidebar") { store.groups.flatMap(\.sessions).map(\.id) == [id] }
        await rig.close()
    }

    @Test func paletteOffersWhatFits() async throws {
        let rig = try await Rig()
        let store = rig.store
        try await rig.wait("models") { !store.models.isEmpty }
        func titles(_ typed: String, _ scope: PaletteScope = .all) -> [String] {
            PaletteIndex(store: store, scope: scope, typed: typed).groups().flatMap(\.rows).map(\.title)
        }
        #expect(titles("archive").first == "Archive")
        #expect(titles("dark").first == "Dark theme")
        #expect(titles("no brakes").first == "Permissions, No brakes")
        #expect(titles("m2").first == "m2")
        #expect(titles("/") == ["/invoice"])
        #expect(titles("/inv") == ["/invoice"])
        #expect(titles("qqqzzz") == ["Ask bax “qqqzzz”"])
        #expect(titles("", .commands) == ["/invoice"])

        let ids = PaletteScope.allCases.flatMap { scope in PaletteIndex(store: store, scope: scope, typed: "e").groups().flatMap(\.rows).map { "\(scope) \($0.id)" } }
        #expect(ids.count == Set(ids).count)

        store.fresh.draft = "half a thought"
        PaletteIndex(store: store, scope: .all, typed: "write a poem").groups().flatMap(\.rows).last?.run()
        #expect(store.fresh.draft == "half a thought\nwrite a poem")
        PaletteIndex(store: store, scope: .all, typed: "no brakes").groups().first?.rows.first?.run()
        #expect(store.current.mode == .auto)
        await rig.close()
    }

    @Test func budgetWarnsOnceAndCounts() async throws {
        let rig = try await Rig()
        let store = rig.store
        store.configure(["budget": 10, "budget_stop": true])
        try await rig.wait("the limit") { store.hello?.budget == 10 && store.hello?.budgetStop == true }
        let now = Int(Date.now.timeIntervalSince1970)
        try "{\"t\":\(now),\"m\":\"openai/x\",\"i\":10,\"o\":10,\"c\":0,\"d\":8.5}\n".write(to: rig.home.appending(path: "usage.jsonl"), atomically: true, encoding: .utf8)
        store.notice = nil
        _ = try await rig.say("First")
        try await rig.wait("the warning") { store.notice?.contains("$8.50 of this month’s $10") == true }
        store.notice = nil
        _ = try await rig.say("Second")
        try await Task.sleep(for: .milliseconds(200))
        #expect(store.notice == nil)

        let stats: TokenStats = try await store.engine.call("stats")
        #expect(stats.spent == 8.5)
        #expect(stats.bills.map(\.model) == ["openai/x"])
        #expect(stats.budget == 10)
        #expect(stats.stop)
        #expect(stats.models.first { $0.model == "s/m1" }?.cost == nil)
        await rig.close()
    }

    private func askForKeys(_ rig: Rig) async throws -> Conversation {
        rig.store.newTalk()
        let talk = rig.store.fresh
        talk.cwd = rig.home.appending(path: "work").path
        talk.draft = "Connect the shop API"
        rig.store.send(talk)
        try await rig.wait("the window for the keys") { rig.store.keyAsk != nil }
        return talk
    }

    @Test func aPastedKeyReachesTheFileAndNeverTheModel() async throws {
        let rig = try await Rig()
        let store = rig.store
        let file = rig.home.appending(path: "work/.env")
        try "PORT=3000\n".write(to: file, atomically: true, encoding: .utf8)
        let talk = try await askForKeys(rig)
        let ask = try #require(store.keyAsk)
        #expect(ask.form.file == ".env")
        #expect(ask.form.keys.map(\.name) == ["SHOP_KEY", "SHOP_ID"])
        #expect(ask.form.keys.first?.link == "https://example.com/keys")
        #expect(MenuPerch.mood(store) == .waiting)

        store.postpone(ask)
        #expect(store.keyAsk == nil)
        #expect(!talk.questions.isEmpty)
        store.resume(ask.question)
        #expect(store.keyAsk?.id == ask.id)

        await #expect(throws: (any Error).self) { try await store.give(["SHOP_KEY": "  "], ignore: true, to: ask) }
        #expect(store.keyAsk?.id == ask.id)
        try await store.give(["SHOP_KEY": " shop_live_4f9a8b7c6d5e \n"], ignore: true, to: ask)
        #expect(store.keyAsk == nil)
        try await rig.wait("the end of the turn") { !talk.running && talk.items.contains { $0.kind == .text } }
        #expect(try String(contentsOf: file, encoding: .utf8) == "PORT=3000\nSHOP_KEY=shop_live_4f9a8b7c6d5e\n")

        let sent = rig.model.heard.all.joined()
        #expect(sent.contains("SHOP_KEY hidden by bax"))
        #expect(sent.contains("PORT=3000"))
        #expect(sent.contains("Left empty by the user: SHOP_ID"))
        #expect(!sent.contains("shop_live_4f9a8b7c6d5e"))
        await rig.store.quit()
        let files = try #require(FileManager.default.enumerator(at: rig.home, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
        let holders = files.filter { (try? Data(contentsOf: $0))?.range(of: Data("shop_live_4f9a8b7c6d5e".utf8)) != nil }
        #expect(holders.map(\.lastPathComponent) == [".env"])
        await rig.close()
    }

    @Test func theWindowOpensOverTheAppAndTakesAPastedKey() async throws {
        let rig = try await Rig()
        let board = NSPasteboard.withUniqueName()
        KeyField.board = board
        let window = NSWindow(contentRect: NSRect(x: -9000, y: -9000, width: 1000, height: 760), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RootView().environment(rig.store))
        window.orderBack(nil)
        let talk = try await askForKeys(rig)
        try await rig.wait("the sheet") { window.attachedSheet != nil }
        let sheet = try #require(window.attachedSheet)

        board.clearContents()
        board.setString("-----BEGIN KEY-----\nfirst-line-of-the-key\n-----END KEY-----\n", forType: .string)
        try await Task.sleep(for: .milliseconds(600))
        rig.click(400, fromTop: 338, in: sheet)
        try await Task.sleep(for: .milliseconds(500))
        rig.confirm(in: sheet)
        try await rig.wait("the sheet to close") { window.attachedSheet == nil }
        try await rig.wait("the end of the turn") { !talk.running && talk.items.contains { $0.kind == .text } }
        let saved = try String(contentsOf: rig.home.appending(path: "work/.env"), encoding: .utf8)
        #expect(saved == "SHOP_KEY=\"-----BEGIN KEY-----\\nfirst-line-of-the-key\\n-----END KEY-----\"\n")
        #expect(!rig.model.heard.all.joined().contains("first-line-of-the-key"))
        KeyField.board = .general
        board.releaseGlobally()
        window.contentView = nil
        window.close()
        await rig.close()
    }

    @Test func aSkippedKeyLetsTheModelGoOn() async throws {
        let rig = try await Rig()
        let talk = try await askForKeys(rig)
        rig.store.answer(try #require(rig.store.keyAsk).question, in: talk, "deny")
        try await rig.wait("the end of the turn") { !talk.running && talk.items.contains { $0.kind == .text } }
        #expect(rig.model.heard.all.joined().contains("the user declined to give SHOP_KEY, SHOP_ID"))
        #expect(!FileManager.default.fileExists(atPath: rig.home.appending(path: "work/.env").path))
        await rig.close()
    }

    @Test func aFailedMessageCanBeSentAgain() async throws {
        let rig = try await Rig()
        let store = rig.store
        store.fresh.cwd = rig.home.appending(path: "work").path
        store.fresh.draft = "Break once"
        let talk = store.fresh
        store.send(talk)
        try await rig.wait("the error") { !talk.running && talk.items.contains { $0.kind == .error } }
        let error = try #require(talk.items.last)
        #expect(error.retry)
        store.retry(error, in: talk)
        try await rig.wait("a reply") { !talk.running && talk.items.contains { $0.kind == .text } }
        #expect(talk.items.count { $0.kind == .user } == 1)
        #expect(!talk.items.contains { $0.kind == .error })
        let last = try #require(rig.model.heard.all.last)
        #expect(last.components(separatedBy: "Break once").count == 2)
        await rig.close()
    }

    @Test func anOldConversationKnowsItsFilesAndSize() async throws {
        let rig = try await Rig()
        let store = rig.store
        let work = rig.home.appending(path: "work").path
        func write(_ name: String, _ value: Any) throws {
            let file = rig.home.appending(path: name)
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: value).write(to: file)
        }
        let messages = [["role": "user", "text": "Fix the total"], ["role": "assistant", "text": "Done."]]
        try write("sessions/old.json", ["id": "old", "cwd": work, "model": "s/m1", "title": "Old one", "updated": 1_700_000_000, "used": 4200, "messages": messages])
        try write("checkpoints/old.jsonl", ["at": 0, "files": [["path": "\(work)/shop.ts", "name": "shop.ts", "old": "a\nb\n", "new": "a\nc\nd\n"]]])
        await store.refreshSessions()
        store.open("old")
        let talk = store.current
        try await rig.wait("the conversation") { talk.loaded }
        #expect(talk.used == 4200)
        #expect(!talk.guess)
        #expect(talk.changed.map(\.name) == ["shop.ts"])
        #expect(talk.changed.first?.added == 2)
        #expect(talk.changed.first?.removed == 1)
        await rig.close()
    }

    @Test(arguments: [false, true]) func everyPageDraws(dark: Bool) async throws {
        let rig = try await Rig()
        let store = rig.store
        let id = try await rig.say("Where is the cart?")
        let routes: [Route] = [.home, .projects, .tasks, .artifacts, .brain, .commands, .servers, .archive, .shelf]
        for route in routes {
            store.go(route)
            #expect(store.route == route)
            #expect(try await rig.paint(Page(), dark: dark) > 25, "\(route) looks empty")
        }
        store.go(.settings)
        for tab in SettingsTab.allCases {
            store.settingsTab = tab
            #expect(try await rig.paint(Page(), dark: dark) > 25, "\(tab) looks empty")
        }
        store.open(id, finding: "cart")
        #expect(try await rig.paint(RootView(), dark: dark) > 25)
        #expect(store.current.finder.spots.count == 2)
        store.searching = true
        #expect(try await rig.paint(RootView(), dark: dark) > 25)
        store.searching = false
        _ = try await askForKeys(rig)
        let ask = try #require(store.keyAsk)
        #expect(try await rig.paint(KeyWindow(ask: ask), dark: dark, size: CGSize(width: 460, height: 620)) > 25)
        await rig.close()
    }

    @Test(arguments: [false, true]) func slowPicturesLookLikeFastOnes(dark: Bool) async throws {
        func ghost(_ every: Double) -> some View {
            Reel(every: every) { _ in GhostFrame(pixel: 4, mood: .idle, gaze: .zero, tick: 3, outfit: Outfit.none) }.frame(width: 80, height: 80)
        }
        let host = NSHostingView(rootView: HStack(spacing: 0) { ghost(0.01); ghost(1) }.background(Theme.main).environment(\.colorScheme, dark ? .dark : .light))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 160, height: 80), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        window.contentView = host
        try await Task.sleep(for: .milliseconds(250))
        let picture = try #require(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: picture)
        window.contentView = nil
        window.close()
        let half = picture.pixelsWide / 2
        var different = 0
        var colors: Set<NSColor> = []
        for y in 0 ..< picture.pixelsHigh {
            for x in 0 ..< half {
                let fast = try #require(picture.colorAt(x: x, y: y))
                let slow = try #require(picture.colorAt(x: x + half, y: y))
                colors.insert(slow)
                let gap = abs(fast.redComponent - slow.redComponent) + abs(fast.greenComponent - slow.greenComponent) + abs(fast.blueComponent - slow.blueComponent)
                if gap > 0.03 { different += 1 }
            }
        }
        #expect(different == 0)
        #expect(colors.count > 4)
    }

    @Test func hiddenWindowWritesInLargerPieces() async throws {
        let rig = try await Rig()
        let store = rig.store
        let id = try await rig.say("Where is the cart?")
        let talk = try #require(store.byID[id])
        func hear(_ event: String, _ text: String) throws {
            let line = try JSONSerialization.data(withJSONObject: ["event": event, "session": id, "text": text])
            store.receive(try JSONDecoder().decode(Event.self, from: line))
        }
        try hear("text", "One")
        let before = talk.items.count
        store.windowShown = false
        try hear("text", " two")
        try hear("text", " three")
        #expect(talk.items.last?.text == "One")
        store.windowShown = true
        #expect(talk.items.last?.text == "One two three")
        store.windowShown = false
        try hear("text", " four")
        try hear("info", "Note")
        #expect(talk.items.suffix(2).map(\.text) == ["One two three four", "Note"])
        try hear("text", "Later")
        try await rig.wait("the text while hidden", 4) { talk.items.last?.text == "Later" }
        #expect(talk.items.count == before + 2)
        store.windowShown = true
        await rig.close()
    }
}
