import AppKit
import SwiftUI

struct CodeEditor: NSViewRepresentable {
    let file: OpenFile

    func makeCoordinator() -> Coordinator { Coordinator(file) }

    func makeNSView(context: Context) -> CodeFrame {
        let frame = CodeFrame(wraps: ["md", "txt", "markdown", ""].contains(file.url.pathExtension.lowercased()))
        frame.text.delegate = context.coordinator
        context.coordinator.frame = frame
        return frame
    }

    func updateNSView(_ frame: CodeFrame, context: Context) {
        if frame.text.string != file.text { context.coordinator.fill(file.text) }
        if let line = file.line {
            DispatchQueue.main.async {
                frame.reveal(line)
                file.line = nil
            }
        }
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        let file: OpenFile
        weak var frame: CodeFrame?
        private let paint: Highlighter
        private var pending: Task<Void, Never>?

        init(_ file: OpenFile) {
            self.file = file
            paint = Highlighter(file.url.pathExtension.lowercased())
        }

        func fill(_ text: String) {
            guard let frame, let storage = frame.text.textStorage else { return }
            storage.setAttributedString(NSAttributedString(string: text, attributes: Highlighter.plain))
            paint.color(storage)
            frame.gutter.needsDisplay = true
        }

        func textDidChange(_ notification: Notification) {
            guard let frame else { return }
            file.text = frame.text.string
            frame.gutter.needsDisplay = true
            pending?.cancel()
            pending = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(180))
                guard !Task.isCancelled, let self, let storage = self.frame?.text.textStorage else { return }
                paint.color(storage)
            }
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard let frame else { return }
            let picked = frame.text.selectedRange()
            Task { if self.file.picked != picked { self.file.picked = picked } }
        }
    }
}

final class CodeFrame: NSView {
    let text = NSTextView(usingTextLayoutManager: false)
    let scroll = NSScrollView()
    let gutter = Gutter()

    init(wraps: Bool) {
        super.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400))
        text.isRichText = false
        text.allowsUndo = true
        text.usesFindBar = true
        text.isIncrementalSearchingEnabled = true
        text.drawsBackground = false
        text.font = Highlighter.font
        text.typingAttributes = Highlighter.plain
        text.insertionPointColor = NSColor(Theme.accent)
        text.textContainerInset = NSSize(width: 6, height: 6)
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.isContinuousSpellCheckingEnabled = false
        text.isVerticallyResizable = true
        text.autoresizingMask = .width
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.textContainer?.widthTracksTextView = wraps
        if !wraps {
            text.isHorizontallyResizable = true
            text.textContainer?.size = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        }
        text.setAccessibilityLabel("File text")
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = !wraps
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.documentView = text
        scroll.contentView.postsBoundsChangedNotifications = true
        gutter.text = text
        addSubview(scroll)
        addSubview(gutter)
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        text.postsFrameChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(moved), name: NSView.frameDidChangeNotification, object: text)
    }

    required init?(coder: NSCoder) { nil }

    @objc private func moved() { gutter.needsDisplay = true }

    override func layout() {
        super.layout()
        let width: CGFloat = 46
        gutter.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        scroll.frame = NSRect(x: width, y: 0, width: max(bounds.width - width, 0), height: bounds.height)
        gutter.needsDisplay = true
    }

    func reveal(_ line: Int) {
        let whole = text.string as NSString
        var at = 0
        for _ in 1..<max(line, 1) where at < whole.length { at = NSMaxRange(whole.lineRange(for: NSRange(location: at, length: 0))) }
        let range = whole.lineRange(for: NSRange(location: min(at, whole.length), length: 0))
        guard let layout = text.layoutManager, let container = text.textContainer else { return }
        layout.ensureLayout(for: container)
        let box = layout.boundingRect(forGlyphRange: layout.glyphRange(forCharacterRange: range, actualCharacterRange: nil), in: container)
        text.scroll(NSPoint(x: 0, y: max(box.minY - scroll.contentView.bounds.height / 3, 0)))
        text.setSelectedRange(NSRange(location: range.location, length: 0))
        text.showFindIndicator(for: range)
    }
}

final class Gutter: NSView {
    weak var text: NSTextView?
    override var isFlipped: Bool { true }

    override func draw(_ dirtyRect: NSRect) {
        guard let text, let layout = text.layoutManager, let container = text.textContainer else { return }
        let whole = text.string as NSString
        let shown = text.visibleRect
        let top = text.textContainerInset.height - shown.minY
        let style: [NSAttributedString.Key: Any] = [.font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .regular), .foregroundColor: NSColor(Theme.faint)]
        let put = { (number: Int, y: CGFloat) in
            let label = "\(number)" as NSString
            label.draw(at: NSPoint(x: 36 - label.size(withAttributes: style).width, y: y + 1.5), withAttributes: style)
        }
        let glyphs = layout.glyphRange(forBoundingRect: shown, in: container)
        let first = layout.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        var number = whole.substring(to: whole.lineRange(for: NSRange(location: first.location, length: 0)).location).count { $0 == "\n" } + 1
        var at = whole.lineRange(for: NSRange(location: first.location, length: 0)).location
        while at < whole.length, at <= NSMaxRange(first) {
            let line = whole.lineRange(for: NSRange(location: at, length: 0))
            let box = layout.lineFragmentRect(forGlyphAt: layout.glyphIndexForCharacter(at: at), effectiveRange: nil)
            put(number, box.minY + top)
            number += 1
            at = NSMaxRange(line)
        }
        if at == whole.length, whole.length == 0 || whole.hasSuffix("\n") { put(number, layout.extraLineFragmentRect.minY + top) }
    }
}

struct Highlighter {
    static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)
    static let plain: [NSAttributedString.Key: Any] = {
        let style = NSMutableParagraphStyle()
        style.lineSpacing = 3
        return [.font: font, .foregroundColor: NSColor(Theme.text), .paragraphStyle: style]
    }()

    private static let words = NSColor(Color(light: 0x8A3FA0, dark: 0xCF9BE8))
    private static let strings = NSColor(Color(light: 0x2F7D3B, dark: 0x9CCB8A))
    private static let numbers = NSColor(Color(light: 0xA85A00, dark: 0xE0A868))
    private static let names = NSColor(Color(light: 0x1F62B5, dark: 0x86B7F2))
    private static let notes = NSColor(Theme.faint)

    private var rules: [(NSRegularExpression, NSColor)] = []
    private var blocks: NSRegularExpression?

    init(_ kind: String) {
        func add(_ pattern: String, _ color: NSColor, _ options: NSRegularExpression.Options = [.anchorsMatchLines]) {
            if let rule = try? NSRegularExpression(pattern: pattern, options: options) { rules.append((rule, color)) }
        }
        switch kind {
        case "md", "markdown":
            add("^#{1,6} .*$", Self.names)
            add("`[^`\\n]+`", Self.strings)
            add("^\\s*([-*+]|\\d+\\.) ", Self.words)
            add("\\[[^\\]\\n]*\\]\\([^)\\n]*\\)", Self.names)
        case "txt", "log", "csv", "": break
        case "html", "xml", "svg", "plist", "vue", "svelte":
            add("</?[A-Za-z][\\w:-]*|/?>", Self.words)
            add("\\b[\\w:-]+(?==[\"'])", Self.names)
            add("\"[^\"\\n]*\"", Self.strings)
            blocks = try? NSRegularExpression(pattern: "<!--[\\s\\S]*?-->")
        default:
            let hash = ["py", "rb", "sh", "zsh", "bash", "yml", "yaml", "toml", "ini", "conf", "env", "dockerfile", "makefile", "r", "pl"].contains(kind)
            add("\\b(as|async|await|break|case|catch|class|const|continue|crate|def|default|defer|del|do|elif|else|enum|export|extends|extension|extern|false|final|finally|fn|for|from|func|function|guard|if|impl|implements|import|in|init|interface|is|let|local|loop|match|mod|move|mut|new|nil|None|null|of|override|package|private|protocol|pub|public|raise|ref|return|self|Self|static|struct|super|switch|then|this|throw|throws|trait|true|try|True|False|type|typealias|typeof|undefined|unsafe|use|var|void|where|while|with|yield)\\b", Self.words)
            add("\\b[A-Z][A-Za-z0-9_]*\\b", Self.names)
            add("\\b\\d[\\d_]*(\\.\\d+)?\\b|#[0-9A-Fa-f]{3,8}\\b|\\b0x[0-9A-Fa-f]+\\b", Self.numbers)
            if kind == "json" { add("\"[^\"\\n]*\"(?=\\s*:)", Self.names) }
            let quotes = kind == "rs" || kind == "swift" ? "\"(?:\\\\.|[^\"\\\\\\n])*\"" : "\"(?:\\\\.|[^\"\\\\\\n])*\"|'(?:\\\\.|[^'\\\\\\n])*'|`(?:\\\\.|[^`\\\\])*`"
            let comments = hash ? "(?:^|(?<=\\s))#.*$" : kind == "css" ? "/\\*[\\s\\S]*?\\*/" : kind == "sql" || kind == "lua" ? "--.*$" : "/\\*[\\s\\S]*?\\*/|//.*$"
            blocks = try? NSRegularExpression(pattern: "(\(comments))|(\(quotes))", options: [.anchorsMatchLines])
        }
    }

    func color(_ storage: NSTextStorage) {
        let whole = NSRange(location: 0, length: storage.length)
        guard whole.length < 300_000 else { return }
        let text = storage.string
        storage.beginEditing()
        storage.addAttributes(Self.plain, range: whole)
        for (rule, color) in rules {
            rule.enumerateMatches(in: text, range: whole) { hit, _, _ in
                if let hit { storage.addAttribute(.foregroundColor, value: color, range: hit.range) }
            }
        }
        blocks?.enumerateMatches(in: text, range: whole) { hit, _, _ in
            guard let hit else { return }
            let quoted = hit.numberOfRanges > 2 && hit.range(at: 2).location != NSNotFound
            storage.addAttribute(.foregroundColor, value: quoted ? Self.strings : Self.notes, range: hit.range)
        }
        storage.endEditing()
    }
}
