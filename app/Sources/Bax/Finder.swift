import SwiftUI

extension Block {
    nonisolated var pieces: [String] {
        switch self {
        case .heading(_, let text), .paragraph(let text), .code(_, let text), .quote(let text): [text]
        case .list(let lines): lines.map(\.text)
        case .table(let rows): rows.flatMap(\.self)
        case .rule: []
        }
    }
}

@Observable
final class Finder {
    private(set) var shown = false
    private(set) var spots: [Highlight.Spot] = []
    private(set) var at = 0
    private(set) var loose = false
    private(set) var focus = 0
    var query = ""
    @ObservationIgnored private var fromTop = false
    @ObservationIgnored private var texts: [UUID: (source: String, pieces: [String])] = [:]

    var spot: Highlight.Spot? { spots.indices.contains(at) ? spots[at] : nil }
    var highlight: Highlight? { shown && !query.isEmpty ? Highlight(query: query, loose: loose, spot: spot) : nil }

    func open() {
        shown = true
        focus += 1
    }

    func jump(to query: String) {
        self.query = query
        spots = []
        fromTop = true
        open()
    }

    func close() {
        shown = false
        spots = []
        texts = [:]
    }

    func step(_ by: Int) {
        guard !spots.isEmpty else { return }
        at = (at + by + spots.count) % spots.count
    }

    func look(in items: [Item], fresh: Bool) {
        guard shown else { return }
        let before = spot
        let trimmed = query.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else {
            spots = []
            return
        }
        spots = find(Highlight(query: query), in: items)
        loose = spots.isEmpty && Rank.words(trimmed).count > 1
        if loose { spots = find(Highlight(query: trimmed, loose: true), in: items) }
        if !fresh, let before, let same = spots.firstIndex(of: before) {
            at = same
        } else {
            at = fromTop ? 0 : max(spots.count - 1, 0)
        }
        if !items.isEmpty { fromTop = false }
    }

    private func find(_ highlight: Highlight, in items: [Item]) -> [Highlight.Spot] {
        items.flatMap { item in
            pieces(of: item).enumerated().flatMap { piece, text in
                let count = highlight.ranges(in: text).count
                return (0 ..< (highlight.loose ? min(count, 1) : count)).map { Highlight.Spot(item: item.id, piece: piece, nth: $0) }
            }
        }
    }

    private func pieces(of item: Item) -> [String] {
        let source = item.kind == .tool ? item.entry?.summary ?? "" : item.text
        if let known = texts[item.id], known.source == source { return known.pieces }
        let made: [String] = switch item.kind {
        case .user where item.peer == nil: [source]
        case .tool: [source]
        case .text where source == "PASS": []
        case .text, .said:
            MarkdownParser.parse(source).flatMap { block in
                if case .code = block { block.pieces } else { block.pieces.map { String(InlineText.styled($0).characters) } }
            }
        default: []
        }
        texts[item.id] = (source, made)
        return made
    }
}

struct FindBar: View {
    @FocusState private var focused: Bool
    let finder: Finder

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted).padding(.trailing, 6)
            TextField("Find in this conversation", text: Bindable(finder).query)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .focused($focused)
                .frame(width: 190)
                .onKeyPress(keys: [.return, .upArrow, .downArrow]) { press in
                    finder.step(press.key == .downArrow || press.key == .return && press.modifiers.contains(.shift) ? 1 : -1)
                    return .handled
                }
                .onKeyPress(.escape) { finder.close(); return .handled }
            Text(count)
                .font(Theme.small)
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
                .frame(minWidth: 62, alignment: .trailing)
                .padding(.trailing, 4)
                .contentTransition(.numericText())
                .animation(.snappy(duration: 0.18), value: finder.at)
            IconButton(symbol: "chevron.up", help: "Earlier match (↩)", size: 11.5) { finder.step(-1) }
            IconButton(symbol: "chevron.down", help: "Later match (⇧↩)", size: 11.5) { finder.step(1) }
            IconButton(symbol: "xmark", help: "Close (Esc)", size: 11.5) { finder.close() }
        }
        .padding(.leading, 14)
        .padding(.trailing, 7)
        .frame(height: 40)
        .background(Theme.menu, in: .capsule)
        .overlay { Capsule().strokeBorder(Theme.border) }
        .shadow(color: .black.opacity(0.16), radius: 12, y: 4)
        .task(id: finder.focus) { focused = true }
    }

    private var count: String {
        if finder.query.trimmingCharacters(in: .whitespaces).isEmpty { return "" }
        return finder.spots.isEmpty ? "No matches" : "\(finder.at + 1) of \(finder.spots.count)"
    }
}
