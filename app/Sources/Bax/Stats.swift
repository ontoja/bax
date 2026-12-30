import SwiftUI

nonisolated struct DayUse: Decodable, Equatable, Sendable {
    let day: String
    let input: Int
    let output: Int
    let cached: Int
    let replies: Int
    var cost = 0.0
    var tokens: Int { input + output }
}

nonisolated struct ModelUse: Decodable, Equatable, Identifiable, Sendable {
    let model: String
    let tokens: Int
    var cost: Double?
    var id: String { model }
}

nonisolated struct Bill: Decodable, Equatable, Identifiable, Sendable {
    let model: String
    let cost: Double
    var id: String { model }
}

nonisolated struct TokenStats: Decodable, Equatable, Sendable {
    var days: [DayUse] = []
    var models: [ModelUse] = []
    var spent = 0.0
    var bills: [Bill] = []
    var unknown: [String] = []
    var budget = 0.0
    var stop = false
}

struct ActivityGrid: Equatable {
    enum Span: String, CaseIterable, Identifiable {
        case daily, weekly, cumulative
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    struct Cell: Equatable {
        let date: Date
        let tokens: Int
        let replies: Int
        let level: Int
        let future: Bool
    }

    struct Month: Equatable {
        let column: Int
        let name: String
    }

    var weeks: [[Cell]] = []
    var months: [Month] = []

    static let columns = 53

    static func key(_ date: Date, _ calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    init(_ days: [DayUse], span: Span, today: Date = .now, calendar: Calendar = .current) {
        let known = Dictionary(days.map { ($0.day, $0) }) { _, last in last }
        guard let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)?.start,
              let first = calendar.date(byAdding: .weekOfYear, value: 1 - Self.columns, to: thisWeek) else { return }
        let end = Self.key(today, calendar)
        var running = days.filter { $0.day < Self.key(first, calendar) }.reduce(0) { $0 + $1.tokens }
        var raw: [[(Date, Int, Int, Bool)]] = []
        for week in 0..<Self.columns {
            var column: [(Date, Int, Int, Bool)] = []
            for day in 0..<7 {
                guard let date = calendar.date(byAdding: .day, value: week * 7 + day, to: first) else { continue }
                let key = Self.key(date, calendar)
                let use = known[key]
                let future = key > end
                running += use?.tokens ?? 0
                column.append((date, span == .cumulative ? (future ? 0 : running) : use?.tokens ?? 0, use?.replies ?? 0, future))
            }
            if span == .weekly {
                let (tokens, replies) = (column.reduce(0) { $0 + $1.1 }, column.reduce(0) { $0 + $1.2 })
                column = column.map { ($0.0, tokens, replies, $0.3) }
            }
            raw.append(column)
        }
        let used = Array(Set(raw.joined().map(\.1).filter { $0 > 0 })).sorted()
        weeks = raw.map { column in
            column.map { Cell(date: $0.0, tokens: $0.1, replies: $0.2, level: Self.level($0.1, among: used), future: $0.3) }
        }
        let name = Date.FormatStyle(locale: Locale(identifier: "en_US"), calendar: calendar, timeZone: calendar.timeZone).month(.abbreviated)
        var last = -1
        for (at, week) in weeks.enumerated() {
            guard let start = week.first?.date else { continue }
            let month = calendar.component(.month, from: start)
            if month != last, at < Self.columns - 1 {
                if let previous = months.last, at - previous.column < 3 { months.removeLast() }
                months.append(Month(column: at, name: start.formatted(name)))
            }
            last = month
        }
    }

    static func level(_ tokens: Int, among used: [Int]) -> Int {
        guard tokens > 0, let at = used.firstIndex(of: tokens) else { return 0 }
        guard used.count > 1 else { return 4 }
        return 1 + Int((Double(at) / Double(used.count - 1) * 3).rounded())
    }
}

struct StatsSettings: View {
    @Environment(Store.self) private var store
    @State private var stats: TokenStats?
    @State private var span = ActivityGrid.Span.daily

    var body: some View {
        if let stats {
            VStack(alignment: .leading, spacing: 22) {
                StatsFacts(days: stats.days)
                MonthChart(days: stats.days)
                if stats.days.isEmpty {
                    Text("bax counts tokens from your next message on. Come back after a few replies.").font(Theme.small).foregroundStyle(Theme.muted)
                }
            }
            .padding(22)
            .background(Theme.card, in: .rect(cornerRadius: 20))
            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.border).allowsHitTesting(false) }
            .modifier(SettingsMark(title: "Last 30 days", radius: 20))
        }
        if let stats { CostSettings(stats: stats) }
        if let stats, !stats.days.isEmpty {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 18) {
                    Text("Whole year")
                        .font(.system(size: 15, weight: .semibold))
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    ForEach(ActivityGrid.Span.allCases) { item in
                        Button { span = item } label: {
                            Text(item.title)
                                .font(.system(size: 13, weight: span == item ? .medium : .regular))
                                .foregroundStyle(span == item ? Theme.text : Theme.faint)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(span == item ? .isSelected : [])
                    }
                }
                ActivityChart(grid: ActivityGrid(stats.days, span: span), span: span)
                if let first = stats.days.first {
                    Text("Counted since \(Self.day(first.day)). Text the model rereads from its cache is not included.")
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                }
            }
            if !stats.models.isEmpty {
                SettingsGroup(title: "By model") {
                    ForEach(stats.models.prefix(8)) { use in
                        ModelUseRow(use: use, most: stats.models.first?.tokens ?? 1)
                    }
                }
            }
        }
        Color.clear.frame(height: 0).task {
            await store.attempt { stats = try await store.engine.call("stats") }
        }
    }

    private static func day(_ key: String) -> String {
        (try? Date(key, strategy: .iso8601.year().month().day())).map {
            $0.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_US")))
        } ?? key
    }
}

struct MonthChart: View {
    @State private var pointed: Int?
    let days: [DayUse]

    static let count = 30
    private static let plot: CGFloat = 170
    private static let axis: CGFloat = 44
    private static let head: CGFloat = 8

    var body: some View {
        let cells = Self.cells(days)
        let top = Self.ceiling(cells.map(\.tokens).max() ?? 0)
        GeometryReader { space in
            let step = (space.size.width - Self.axis) / CGFloat(Self.count)
            SwiftUI.Canvas { context, _ in
                var context = context
                context.translateBy(x: 0, y: Self.head)
                for line in 0 ... 2 {
                    let y = (Self.plot * CGFloat(line) / 2).rounded() + 0.5
                    context.fill(Path(CGRect(x: 0, y: y, width: step * CGFloat(Self.count), height: 1)), with: .color(line == 2 ? Theme.border : Theme.divider))
                    guard top > 0 else { continue }
                    let value = top - top * line / 2
                    context.draw(
                        Text(Self.short(value)).font(.system(size: 11)).foregroundStyle(Theme.muted),
                        at: CGPoint(x: space.size.width, y: y), anchor: .trailing
                    )
                }
                for (at, cell) in cells.enumerated() {
                    let wide = min(14, step - 4)
                    if cell.tokens > 0, top > 0 {
                        let high = max(3, (Self.plot - 1) * CGFloat(cell.tokens) / CGFloat(top))
                        let box = CGRect(x: step * CGFloat(at) + (step - wide) / 2, y: Self.plot - high, width: wide, height: high)
                        let round = min(4, high)
                        context.fill(
                            Path(roundedRect: box, cornerRadii: RectangleCornerRadii(topLeading: round, topTrailing: round)),
                            with: .color(Theme.series(0).opacity(pointed == nil || pointed == at ? 1 : 0.45))
                        )
                    }
                    guard (Self.count - 1 - at) % 7 == 0 else { continue }
                    let name = at == Self.count - 1 ? "Today" : cell.date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "en_US")))
                    context.draw(Text(name).font(.system(size: 11)).foregroundStyle(Theme.muted), at: CGPoint(x: step * (CGFloat(at) + 0.5), y: Self.plot + 15))
                }
            }
            .onContinuousHover { phase in
                guard case .active(let point) = phase, point.x >= 0, Int(point.x / step) < Self.count else { return pointed = nil }
                pointed = Int(point.x / step)
            }
            .overlay(alignment: .topLeading) {
                if let pointed {
                    let x = step * (CGFloat(pointed) + 0.5)
                    let high = top > 0 ? Self.plot * CGFloat(cells[pointed].tokens) / CGFloat(top) : 0
                    ActivityTip(cell: cells[pointed], span: .daily)
                        .fixedSize()
                        .alignmentGuide(.leading) { size in -min(max(x - size.width / 2, 0), space.size.width - size.width) }
                        .alignmentGuide(.top) { size in size.height - Self.plot + high }
                        .allowsHitTesting(false)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Tokens in the last 30 days")
            .accessibilityValue(cells.filter { $0.tokens > 0 }.map { "\($0.date.formatted(.dateTime.day().month(.wide))): \($0.tokens.formatted())" }.joined(separator: ", "))
        }
        .frame(height: Self.head + Self.plot + 24)
    }

    static func cells(_ days: [DayUse], today: Date = .now, calendar: Calendar = .current) -> [ActivityGrid.Cell] {
        let known = Dictionary(days.map { ($0.day, $0) }) { _, last in last }
        return (0 ..< count).compactMap { at in
            guard let date = calendar.date(byAdding: .day, value: at + 1 - count, to: today) else { return nil }
            let use = known[ActivityGrid.key(date, calendar)]
            return ActivityGrid.Cell(date: date, tokens: use?.tokens ?? 0, replies: use?.replies ?? 0, level: 0, future: false)
        }
    }

    static func ceiling(_ most: Int) -> Int {
        guard most > 0 else { return 0 }
        let size = Int(pow(10, floor(log10(Double(most)))))
        return [1, 2, 4, 6, 8, 10].map { $0 * size }.first { $0 >= most } ?? most
    }

    private static func short(_ tokens: Int) -> String {
        tokens.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(Locale(identifier: "en_US")))
    }
}

struct ActivityChart: View {
    @State private var pointed: CGPoint?
    @State private var width: CGFloat = 640
    let grid: ActivityGrid
    let span: ActivityGrid.Span

    private static let shades = [
        Theme.track,
        Color(light: 0xC5DEFA, dark: 0x173B63), Color(light: 0x8DBEF5, dark: 0x1F5A9C),
        Color(light: 0x4F9AEC, dark: 0x2F7FD6), Color(light: 0x1F6FD0, dark: 0x74B4F7),
    ]
    private static let gap: CGFloat = 3
    private static let labels: CGFloat = 21

    var body: some View {
        GeometryReader { space in
            let step = (space.size.width + Self.gap) / CGFloat(ActivityGrid.columns)
            let side = step - Self.gap
            SwiftUI.Canvas { context, _ in
                for (column, week) in grid.weeks.enumerated() {
                    for (row, cell) in week.enumerated() where !cell.future {
                        let box = CGRect(x: CGFloat(column) * step, y: CGFloat(row) * step, width: side, height: side)
                        context.fill(Path(roundedRect: box, cornerRadius: side * 0.3), with: .color(Self.shades[cell.level]))
                    }
                }
                for month in grid.months {
                    context.draw(
                        Text(month.name).font(.system(size: 11)).foregroundStyle(Theme.muted),
                        at: CGPoint(x: CGFloat(month.column) * step, y: step * 7 + 6), anchor: .topLeading
                    )
                }
            }
            .onContinuousHover { phase in
                if case .active(let point) = phase { pointed = point } else { pointed = nil }
            }
            .overlay(alignment: .topLeading) {
                if let pointed, let cell = cell(at: pointed, step: step) {
                    let x = (pointed.x / step).rounded(.down) * step + side / 2
                    ActivityTip(cell: cell, span: span)
                        .fixedSize()
                        .alignmentGuide(.leading) { size in -min(max(x - size.width / 2, 0), space.size.width - size.width) }
                        .alignmentGuide(.top) { size in size.height + 6 - (pointed.y / step).rounded(.down) * step }
                        .allowsHitTesting(false)
                }
            }
            .accessibilityElement()
            .accessibilityLabel("Token activity of the last year")
            .accessibilityValue("\(grid.weeks.joined().filter { $0.level > 0 }.count) active days")
        }
        .frame(height: (width + Self.gap) / CGFloat(ActivityGrid.columns) * 7 + Self.labels)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func cell(at point: CGPoint, step: CGFloat) -> ActivityGrid.Cell? {
        let (column, row) = (Int(point.x / step), Int(point.y / step))
        guard point.x >= 0, point.y >= 0, grid.weeks.indices.contains(column), grid.weeks[column].indices.contains(row) else { return nil }
        let cell = grid.weeks[column][row]
        return cell.future ? nil : cell
    }
}

struct ActivityTip: View {
    let cell: ActivityGrid.Cell
    let span: ActivityGrid.Span

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(cell.tokens.formatted()) tokens").fontWeight(.medium)
            Text(place).foregroundStyle(Theme.muted)
        }
        .font(Theme.small)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Theme.menu, in: .rect(cornerRadius: 11))
        .overlay { RoundedRectangle(cornerRadius: 11).strokeBorder(Theme.border) }
        .shadow(color: .black.opacity(0.14), radius: 8, y: 3)
    }

    private var place: String {
        let day = cell.date.formatted(.dateTime.day().month(.wide).year().locale(Locale(identifier: "en_US")))
        return switch span {
        case .daily: "\(day), \(cell.replies) replies"
        case .weekly: "In the week of \(day)"
        case .cumulative: "In total by \(day)"
        }
    }
}

struct StatsFacts: View {
    let days: [DayUse]

    var body: some View {
        let best = days.max { $0.tokens < $1.tokens }
        HStack(alignment: .top, spacing: 0) {
            fact("Today", days.first { $0.day == ActivityGrid.key(.now, .current) }?.tokens ?? 0)
            fact("Last 7 days", Self.total(days, last: 7))
            fact("Last 30 days", Self.total(days, last: 30))
            fact("Busiest day", best?.tokens ?? 0)
        }
    }

    static func total(_ days: [DayUse], last count: Int, today: Date = .now) -> Int {
        let from = Calendar.current.date(byAdding: .day, value: 1 - count, to: today) ?? today
        let key = ActivityGrid.key(from, .current)
        return days.filter { $0.day >= key }.reduce(0) { $0 + $1.tokens }
    }

    private func fact(_ name: String, _ tokens: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tokens.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(Locale(identifier: "en_US"))))
                .font(.system(size: 26, weight: .semibold, design: .rounded))
                .help("\(tokens.formatted()) tokens")
            Text(name).font(Theme.small).foregroundStyle(Theme.muted)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct ModelUseRow: View {
    let use: ModelUse
    let most: Int

    var body: some View {
        HStack(spacing: 14) {
            Text(ModelName.short(use.model)).lineLimit(1).frame(width: 190, alignment: .leading).help(use.model)
            GeometryReader { space in
                Capsule().fill(Theme.series(0)).frame(width: max(space.size.width * CGFloat(use.tokens) / CGFloat(max(most, 1)), 4))
            }
            .frame(height: 6)
            Text(use.tokens.formatted()).monospacedDigit().foregroundStyle(Theme.muted).frame(minWidth: 80, alignment: .trailing)
        }
        .font(Theme.small)
        .padding(.horizontal, 16)
        .frame(height: 42)
        .accessibilityElement(children: .combine)
    }
}
