import SwiftUI

nonisolated enum Block: Equatable, Sendable {
    case heading(Int, String)
    case paragraph(String)
    case code(String, String)
    case list([ListLine])
    case quote(String)
    case table([[String]])
    case rule
}

nonisolated struct ListLine: Equatable, Sendable {
    let level: Int
    let marker: String
    var text: String
}

nonisolated enum MarkdownParser {
    static func parse(_ source: String) -> [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        let lines = source.components(separatedBy: "\n")
        var at = 0

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: "\n"))) }
            paragraph = []
        }

        while at < lines.count {
            let line = lines[at]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let fence = String(trimmed.prefix(3))
                let language = trimmed.dropFirst(3).trimmingCharacters(in: CharacterSet(charactersIn: "` "))
                var body: [String] = []
                at += 1
                while at < lines.count, !lines[at].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    body.append(lines[at])
                    at += 1
                }
                at += 1
                blocks.append(.code(language, body.joined(separator: "\n")))
                continue
            }
            if trimmed.isEmpty {
                flush()
                at += 1
                continue
            }
            if let heading = heading(trimmed) {
                flush()
                blocks.append(heading)
                at += 1
                continue
            }
            if paragraph.isEmpty, trimmed.count >= 3, Set(trimmed).count == 1, "-*_".contains(trimmed.first ?? " ") {
                blocks.append(.rule)
                at += 1
                continue
            }
            if trimmed.hasPrefix(">") {
                flush()
                var body: [String] = []
                while at < lines.count {
                    let next = lines[at].trimmingCharacters(in: .whitespaces)
                    guard next.hasPrefix(">") else { break }
                    body.append(next.dropFirst().trimmingCharacters(in: .whitespaces))
                    at += 1
                }
                blocks.append(.quote(body.joined(separator: "\n")))
                continue
            }
            if trimmed.contains("|"), at + 1 < lines.count, isDivider(lines[at + 1]) {
                flush()
                var rows = [cells(trimmed)]
                at += 2
                while at < lines.count, lines[at].contains("|") {
                    rows.append(cells(lines[at]))
                    at += 1
                }
                let width = rows[0].count
                blocks.append(.table(rows.map { Array(($0 + Array(repeating: "", count: width)).prefix(width)) }))
                continue
            }
            if listLine(line) != nil {
                flush()
                var items: [ListLine] = []
                while at < lines.count {
                    if let item = listLine(lines[at]) {
                        items.append(item)
                    } else {
                        let next = lines[at].trimmingCharacters(in: .whitespaces)
                        if next.isEmpty {
                            guard at + 1 < lines.count, listLine(lines[at + 1]) != nil else { break }
                        } else if lines[at].hasPrefix(" ") || lines[at].hasPrefix("\t"), !next.hasPrefix("```") {
                            items[items.count - 1].text += "\n" + next
                        } else {
                            break
                        }
                    }
                    at += 1
                }
                blocks.append(.list(items))
                continue
            }
            paragraph.append(trimmed)
            at += 1
        }
        flush()
        return blocks
    }

    private static func heading(_ line: String) -> Block? {
        let level = line.prefix { $0 == "#" }.count
        guard (1...6).contains(level), line.dropFirst(level).hasPrefix(" ") else { return nil }
        return .heading(level, line.dropFirst(level).trimmingCharacters(in: .whitespaces))
    }

    private static func isDivider(_ line: String) -> Bool {
        let line = line.trimmingCharacters(in: .whitespaces)
        return line.contains("-") && line.contains("|") && line.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ line: String) -> [String] {
        var line = line.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|") { line.removeLast() }
        return line.replacing("\\|", with: "\u{1}").components(separatedBy: "|")
            .map { $0.replacing("\u{1}", with: "|").trimmingCharacters(in: .whitespaces) }
    }

    private static func listLine(_ line: String) -> ListLine? {
        let spaces = line.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let rest = line.drop { $0 == " " || $0 == "\t" }
        let level = min(spaces / 2, 4)
        if let first = rest.first, "-*+".contains(first), rest.dropFirst().hasPrefix(" ") {
            var text = rest.dropFirst(2).trimmingCharacters(in: .whitespaces)
            var marker = "•"
            if text.hasPrefix("[ ] ") { marker = "○"; text = String(text.dropFirst(4)) }
            if text.lowercased().hasPrefix("[x] ") { marker = "✓"; text = String(text.dropFirst(4)) }
            return ListLine(level: level, marker: marker, text: text)
        }
        let digits = rest.prefix(while: \.isNumber)
        let after = rest.dropFirst(digits.count)
        if (1...4).contains(digits.count), after.hasPrefix(". ") || after.hasPrefix(") ") {
            return ListLine(level: level, marker: "\(digits).", text: after.dropFirst(2).trimmingCharacters(in: .whitespaces))
        }
        return nil
    }
}

struct MarkdownView: View {
    let text: String

    var body: some View {
        let blocks = MarkdownParser.parse(text)
        VStack(alignment: .leading, spacing: 11) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { at, block in
                BlockView(block: block, first: blocks[..<at].reduce(0) { $0 + $1.pieces.count })
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct BlockView: View {
    let block: Block
    var first = 0

    var body: some View {
        switch block {
        case .heading(let level, let text):
            InlineText(text, piece: first)
                .font(.system(size: level == 1 ? 19 : level == 2 ? 16.5 : 14.5, weight: .semibold))
                .padding(.top, level < 3 ? 9 : 5)
                .accessibilityAddTraits(.isHeader)
        case .paragraph(let text):
            InlineText(text, piece: first).lineSpacing(4)
        case .code(let language, let text):
            CodeBlock(language: language, text: text, piece: first)
        case .list(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { at, item in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(item.marker)
                            .monospacedDigit()
                            .foregroundStyle(item.marker == "•" ? Theme.text : Theme.muted)
                            .frame(minWidth: 16, alignment: .trailing)
                        InlineText(item.text, piece: first + at).lineSpacing(4)
                    }
                    .padding(.leading, CGFloat(item.level) * 20)
                }
            }
        case .quote(let text):
            InlineText(text, piece: first)
                .lineSpacing(4)
                .foregroundStyle(Theme.muted)
                .padding(.leading, 14)
                .overlay(alignment: .leading) {
                    Capsule().fill(Theme.border).frame(width: 3)
                }
        case .table(let rows):
            TableBlock(rows: rows, first: first)
        case .rule:
            Rectangle().fill(Theme.divider).frame(height: 1).padding(.vertical, 4)
        }
    }
}

struct TableBlock: View {
    let rows: [[String]]
    var first = 0

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 22, verticalSpacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                GridRow {
                    ForEach(Array(row.enumerated()), id: \.offset) { at, cell in
                        InlineText(cell, piece: first + index * row.count + at)
                            .fontWeight(index == 0 ? .semibold : .regular)
                            .padding(.vertical, 7)
                    }
                }
                if index < rows.count - 1 {
                    Rectangle().fill(Theme.divider).frame(height: 1).gridCellUnsizedAxes(.horizontal)
                }
            }
        }
    }
}

struct InlineText: View {
    @Environment(\.highlight) private var highlight
    @Environment(\.foundItem) private var item
    let text: String
    let piece: Int

    init(_ text: String, piece: Int = 0) {
        self.text = text
        self.piece = piece
    }

    var body: some View {
        let styled = Self.styled(text)
        Text(highlight?.paint(styled, item: item, piece: piece) ?? styled)
            .id(PieceID(item: item, piece: piece))
            .textSelection(.enabled)
            .fixedSize(horizontal: false, vertical: true)
    }

    static func styled(_ source: String) -> AttributedString {
        let linked = source.replacing(#/\[\[([^\]\|#]+)(?:\#[^\]\|]*)?(?:\|([^\]]+))?\]\]/#) { match in
            let name = String(match.1)
            let target = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            return "[\(match.2.map(String.init) ?? name)](bax-note:\(target))"
        }
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard var out = try? AttributedString(markdown: linked, options: options) else { return AttributedString(source) }
        for run in out.runs {
            if run.inlinePresentationIntent?.contains(.code) == true {
                out[run.range].font = Theme.mono
                out[run.range].backgroundColor = Theme.code
            }
            if run.link != nil {
                out[run.range].underlineStyle = .single
                out[run.range].foregroundColor = Theme.text
            }
        }
        return out
    }
}

struct CodeBlock: View {
    let language: String
    let text: String
    var piece = 0
    @Environment(\.foundItem) private var item

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(language.isEmpty ? "text" : language).foregroundStyle(Theme.muted)
                Spacer()
                CopyButton(text: text)
            }
            .font(.system(size: 12))
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .frame(height: 32)
            ScrollView(.horizontal) {
                Painted(text: text, piece: piece)
                    .font(Theme.mono)
                    .lineSpacing(3)
                    .textSelection(.enabled)
                    .fixedSize()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 13)
            }
            .scrollIndicators(.never)
        }
        .background(Theme.code, in: .rect(cornerRadius: 12))
        .id(PieceID(item: item, piece: piece))
    }
}

struct CopyButton: View {
    @State private var copied = false
    let text: String

    var body: some View {
        IconButton(symbol: copied ? "checkmark" : "square.on.square", help: "Copy", size: 11.5) {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            copied = true
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                copied = false
            }
        }
        .foregroundStyle(Theme.muted)
    }
}

struct LinkOpener: ViewModifier {
    @Environment(Store.self) private var store
    let folder: String?
    var talk: Conversation?

    func body(content: Content) -> some View {
        content.environment(\.openURL, OpenURLAction { url in
            switch url.scheme?.lowercased() {
            case "http", "https", "mailto":
                return .systemAction
            case "bax-note":
                let name = url.absoluteString.dropFirst("bax-note:".count)
                store.openNote(name.removingPercentEncoding ?? String(name))
            case nil, "file":
                reveal(url.path.isEmpty ? url.relativePath : url.path)
            default:
                store.tell("Bax does not open \(url.scheme ?? "") links")
            }
            return .handled
        })
    }

    private func reveal(_ path: String) {
        let clean = path.replacing(#/:\d+(:\d+)?$/#, with: "")
        let line = path.firstMatch(of: #/:(\d+)(:\d+)?$/#).flatMap { Int($0.1) }
        let base = URL(fileURLWithPath: folder ?? NSHomeDirectory())
        let file = clean.hasPrefix("/") ? URL(fileURLWithPath: clean) : base.appending(path: clean)
        if FileManager.default.fileExists(atPath: file.path) {
            var isFolder: ObjCBool = false
            FileManager.default.fileExists(atPath: file.path, isDirectory: &isFolder)
            if let talk, folder != nil, !isFolder.boolValue {
                store.showFile(file.path, line: line, in: talk)
            } else {
                NSWorkspace.shared.activateFileViewerSelecting([file])
            }
        } else {
            store.tell("\(clean) does not exist")
        }
    }
}
