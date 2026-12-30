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
        await rig.close()
    }
}
