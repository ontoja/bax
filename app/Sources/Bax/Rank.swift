import SwiftUI

nonisolated enum Rank {
    struct Match: Equatable, Sendable {
        var score: Double
        var marks: [Int]
    }

    static func fold(_ text: String) -> [Character] {
        text.map { letter in
            if letter.isASCII { return Character(letter.lowercased()) }
            let plain = String(letter).folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
            return plain == "ł" ? "l" : plain.first ?? letter
        }
    }

    static func words(_ query: String) -> [String] { query.split(whereSeparator: \.isWhitespace).map(String.init) }

    static func match(_ query: String, _ text: String) -> Match? {
        let letters = fold(text)
        var out = Match(score: 0, marks: [])
        let words = words(query).map(fold)
        for word in words {
            guard let best = best(word, in: letters) else { return nil }
            out.score += best.score
            out.marks += best.marks
        }
        if !words.isEmpty { out.score = out.score / Double(words.count) - Double(min(letters.count, 80) / 12) }
        out.marks = Array(Set(out.marks)).sorted()
        return out
    }

    private static func starts(_ at: Int, _ letters: [Character]) -> Bool {
        at == 0 || !(letters[at - 1].isLetter || letters[at - 1].isNumber)
    }

    private static func best(_ word: [Character], in letters: [Character]) -> Match? {
        let found = places(of: word, in: letters)
        if !found.isEmpty {
            let at = found.first { starts($0, letters) } ?? found[0]
            let score: Double = at == 0 ? 100 : starts(at, letters) ? 85 : 55
            let ends = at + word.count == letters.count || !letters[at + word.count].isLetter
            return Match(score: score + (ends ? 6 : 0), marks: Array(at ..< at + word.count))
        }
        guard word.count > 1, let marks = initials(word[...], from: 0, letters, after: nil) else { return nil }
        return Match(score: 40, marks: marks)
    }

    private static func initials(_ word: ArraySlice<Character>, from: Int, _ letters: [Character], after: Int?) -> [Int]? {
        guard let first = word.first else { return [] }
        for at in from ..< max(from, letters.count) where letters[at] == first && (starts(at, letters) || at - 1 == after) {
            if let rest = initials(word.dropFirst(), from: at + 1, letters, after: at) { return [at] + rest }
        }
        return nil
    }

    static func places(of word: [Character], in letters: [Character]) -> [Int] {
        guard !word.isEmpty, letters.count >= word.count else { return [] }
        var out: [Int] = []
        var at = 0
        while at <= letters.count - word.count {
            if letters[at] == word[0], letters[at ..< at + word.count].elementsEqual(word) {
                out.append(at)
                at += word.count
            } else {
                at += 1
            }
        }
        return out
    }
}

nonisolated struct Highlight: Equatable, Sendable {
    struct Spot: Hashable, Sendable {
        let item: UUID
        let piece: Int
        let nth: Int
    }

    var query: String
    var loose = false
    var spot: Spot?

    func ranges(in text: String) -> [Range<Int>] {
        let letters = Rank.fold(text)
        guard loose else {
            let phrase = Rank.fold(query)
            return Rank.places(of: phrase, in: letters).map { $0 ..< $0 + phrase.count }
        }
        var out: [Range<Int>] = []
        for word in Rank.words(query).map(Rank.fold) {
            let found = Rank.places(of: word, in: letters)
            if found.isEmpty { return [] }
            out += found.map { $0 ..< $0 + word.count }
        }
        return out.sorted { $0.lowerBound < $1.lowerBound }
    }

    @MainActor func paint(_ text: AttributedString, item: UUID?, piece: Int) -> AttributedString {
        guard !query.isEmpty else { return text }
        var out = text
        let current = spot.flatMap { $0.item == item && $0.piece == piece ? $0.nth : nil }
        for (at, range) in ranges(in: String(text.characters)).enumerated() {
            let from = out.index(out.startIndex, offsetByCharacters: range.lowerBound)
            let place = from ..< out.index(from, offsetByCharacters: range.count)
            out[place].backgroundColor = at == current ? Theme.accent : Theme.found
            if at == current { out[place].foregroundColor = .white }
        }
        return out
    }
}

extension EnvironmentValues {
    @Entry var highlight: Highlight?
    @Entry var foundItem: UUID?
}

nonisolated struct PieceID: Hashable, Sendable {
    let item: UUID?
    let piece: Int
}

struct Painted: View {
    @Environment(\.highlight) private var highlight
    @Environment(\.foundItem) private var item
    let text: String
    var piece = 0

    var body: some View {
        if let highlight { Text(highlight.paint(AttributedString(text), item: item, piece: piece)) } else { Text(text) }
    }
}

struct MarkedText: View {
    let text: String
    let marks: [Int]

    var body: some View {
        if marks.isEmpty { Text(text) } else { Text(painted) }
    }

    private var painted: AttributedString {
        var out = AttributedString(text)
        out.foregroundColor = Theme.muted
        for at in marks where at < out.characters.count {
            let from = out.index(out.startIndex, offsetByCharacters: at)
            out[from ..< out.index(from, offsetByCharacters: 1)].foregroundColor = Theme.text
            out[from ..< out.index(from, offsetByCharacters: 1)].font = .system(size: 14, weight: .semibold)
        }
        return out
    }
}
