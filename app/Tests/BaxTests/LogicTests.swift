import Foundation
import Testing
@testable import Bax

struct RankTests {
    @Test func startsBeatMiddles() throws {
        let start = try #require(Rank.match("ship", "Ship the app"))
        let word = try #require(Rank.match("ship", "Then ship the app"))
        let middle = try #require(Rank.match("ship", "Friendship bracelet"))
        #expect(start.score > word.score)
        #expect(word.score > middle.score)
        #expect(start.marks == [0, 1, 2, 3])
    }

    @Test func ignoresAccentsAndCase() {
        #expect(Rank.match("PLATNOSCI", "Koszyk i płatności") != nil)
        #expect(Rank.match("zolw", "Żółw") != nil)
        #expect(Rank.fold("Łódź").count == 4)
    }

    @Test func everyWordHasToMatch() {
        #expect(Rank.match("cart shop", "Shop with a cart") != nil)
        #expect(Rank.match("cart boat", "Shop with a cart") == nil)
        #expect(Rank.match("", "anything")?.marks == [])
    }

    @Test func initialsWork() {
        #expect(Rank.match("ngc", "New group chat")?.marks == [0, 4, 10])
        #expect(Rank.match("xyz", "New group chat") == nil)
    }
}

struct FinderTests {
    private func talk(_ texts: [(Item.Kind, String)]) -> [Item] { texts.map { Item($0.0, text: $0.1) } }

    @Test func countsEveryPlaceAndStepsAround() {
        let items = talk([(.user, "pay and pay"), (.text, "# Pay\n\nWe **pay** later\n\n- pay\n- other\n\n```sh\npay\n```\n\n| a | pay |\n|---|---|\n| b | c |")])
        let finder = Finder()
        finder.query = "pay"
        finder.open()
        finder.look(in: items, fresh: true)
        #expect(finder.spots.count == 7)
        #expect(finder.at == 6)
        finder.step(1)
        #expect(finder.at == 0)
        finder.step(-1)
        #expect(finder.at == 6)
    }

    @Test func jumpStartsAtTheTopOnceTheTextIsThere() {
        let finder = Finder()
        finder.jump(to: "one")
        finder.look(in: [], fresh: true)
        finder.look(in: talk([(.user, "one"), (.text, "one")]), fresh: false)
        #expect(finder.at == 0)
        #expect(finder.spots.count == 2)
    }

    @Test func scatteredWordsAreFoundInOneBlock() {
        let finder = Finder()
        finder.query = "wallet send"
        finder.open()
        finder.look(in: talk([(.text, "Send it from the wallet.\n\nThe wallet is empty.")]), fresh: true)
        #expect(finder.loose)
        #expect(finder.spots.count == 1)
    }

    @Test func keepsItsPlaceWhenAReplyArrives() {
        var items = talk([(.user, "word"), (.text, "word")])
        let finder = Finder()
        finder.query = "word"
        finder.open()
        finder.look(in: items, fresh: true)
        finder.step(1)
        items += talk([(.text, "word")])
        finder.look(in: items, fresh: false)
        #expect(finder.at == 0)
        #expect(finder.spots.count == 3)
        finder.close()
        #expect(finder.highlight == nil)
    }

    @Test func highlightKeepsTheText() {
        let text = AttributedString("Żółw idzie, żółw wraca")
        let painted = Highlight(query: "zolw").paint(text, item: nil, piece: 0)
        #expect(String(painted.characters) == String(text.characters))
        #expect(painted.runs.filter { $0.backgroundColor != nil }.count == 2)
    }

    @Test func piecesFollowTheOrderOnScreen() {
        let blocks = MarkdownParser.parse("Hello\n\n- a\n- b\n\n| x | y |\n|---|---|\n| 1 | 2 |")
        #expect(blocks.flatMap(\.pieces) == ["Hello", "a", "b", "x", "y", "1", "2"])
    }
}

struct MoneyTests {
    @Test func writesDollars() {
        #expect(Money.text(0) == "$0.00")
        #expect(Money.text(0.004) == "under $0.01")
        #expect(Money.text(1234.5) == "$1,234.50")
        #expect(Money.limit(10) == "$10")
        #expect(Money.limit(7.5) == "$7.50")
    }

    @Test(arguments: [("$12", 12.0), ("7,50", 7.5), (" 100 ", 100)]) func readsAmounts(_ typed: String, _ value: Double) {
        #expect(Money.parse(typed) == value)
    }

    @Test(arguments: ["", "abc", "0", "-5", "nan", "inf", "1000000"]) func refusesNonsense(_ typed: String) {
        #expect(Money.parse(typed) == nil)
    }

    @Test func warnsInTwoSteps() {
        #expect(Money.warning(spent: 8, budget: 10, stop: false).contains("$8.00 of this month’s $10"))
        #expect(Money.warning(spent: 10, budget: 10, stop: true).contains("paused"))
        #expect(!Money.warning(spent: 10, budget: 10, stop: false).contains("paused"))
    }
}

struct PageTests {
    @Test func oldSessionsLeaveOutPinnedBusyAndArchived() {
        let now = Date(timeIntervalSince1970: 100 * 86400)
        func session(_ id: String, day: Int, archived: Bool = false) -> Summary {
            Summary(id: id, title: id, cwd: "/", folder: "/", updated: day * 86400, chat: false, model: "s/m", members: [], archived: archived)
        }
        let list = [session("old", day: 10), session("new", day: 90), session("pinned", day: 10), session("busy", day: 10), session("away", day: 10, archived: true)]
        #expect(ArchivePage.old(list, pins: ["pinned"], busy: ["busy"], now: now) == ["old"])
    }

    @Test func activityGridPutsTodayLast() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let today = try Date("2026-12-30T12:00:00Z", strategy: .iso8601)
        let grid = ActivityGrid([DayUse(day: "2026-12-30", input: 5, output: 5, cached: 0, replies: 1)], span: .daily, today: today, calendar: calendar)
        #expect(grid.weeks.count == ActivityGrid.columns)
        #expect(grid.weeks.last?.contains { $0.tokens == 10 && !$0.future } == true)
        #expect(grid.weeks.dropLast().joined().allSatisfy { $0.tokens == 0 })
    }

    @Test func settingsSearchKnowsTheNewRows() {
        #expect(SettingsFind.matches("budget").first?.title == "Monthly limit")
        #expect(SettingsFind.matches("cost").first?.tab == .usage)
    }

    @Test func notePreviewSkipsTheHeaderAndStartsNearTheWord() {
        let body = (1 ... 40).map { "line \($0)" }.joined(separator: "\n")
        let text = "---\ntags: [a]\n---\n" + body
        #expect(PalettePreview.excerpt(text, "").hasPrefix("line 1\n"))
        #expect(PalettePreview.excerpt(text, "LINE 30").hasPrefix("line 29\nline 30"))
    }
}

struct FireworksTests {
    @Test func burnOnlyAroundNewYear() {
        #expect(Fireworks.on(month: 12, day: 31))
        #expect(Fireworks.on(month: 1, day: 1))
        #expect(!Fireworks.on(month: 12, day: 30))
        #expect(!Fireworks.on(month: 1, day: 2))
    }

    @Test func stayInsideTheWindow() {
        let sparks = (0 ..< 200).flatMap(Fireworks.sparks)
        #expect(!sparks.isEmpty)
        #expect(sparks.allSatisfy { (3 ..< 29).contains($0.x) && (2 ..< 22).contains($0.y) })
    }
}
