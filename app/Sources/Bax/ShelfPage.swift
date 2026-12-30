import SwiftUI

enum ShelfFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case fits = "Runs here"
    case code = "Code"
    case images = "Sees images"
    case ready = "Downloaded"
    var id: String { rawValue }

    func keeps(_ family: ShelfFamily) -> Bool {
        switch self {
        case .all: true
        case .fits: family.best != nil
        case .code: family.tags.contains("code")
        case .images: family.tags.contains("vision")
        case .ready: family.sizes.contains { $0.ready || $0.received > 0 }
        }
    }
}

struct ShelfPage: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @State private var filter = ShelfFilter.all

    var body: some View {
        let shelf = Shelf.shared
        let found = shelf.families.filter { filter.keeps($0) && matches($0) }
        let mine = found.filter { family in family.sizes.contains { $0.ready || $0.received > 0 || shelf.pulls[$0.id] != nil } }
        let rest = found.filter { family in !mine.contains { $0.id == family.id } }
        VStack(spacing: 0) {
            Header { Text("Model library") } trailing: {}
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Models that live on your Mac").font(.system(size: 32, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                        Text(intro(shelf)).font(.system(size: 15)).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                    }
                    if !picks.isEmpty { ShelfHero(families: picks) }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 12) {
                            search.frame(minWidth: 170)
                            tabs
                        }
                        VStack(alignment: .leading, spacing: 12) {
                            search
                            tabs
                        }
                    }
                    cards("On your Mac", mine)
                    cards("Runs on this Mac", rest.filter { $0.best != nil })
                    cards("For bigger Macs", rest.filter { $0.best == nil })
                    if found.isEmpty, !shelf.families.isEmpty {
                        VStack(spacing: 12) {
                            Ghost(pixel: 3)
                            Text(filter == .ready && query.isEmpty ? "Nothing downloaded yet" : "No model matches").foregroundStyle(Theme.muted)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 30)
                    }
                }
                .frame(maxWidth: 940, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .task { await store.refreshShelf() }
    }

    private var picks: [ShelfFamily] {
        var makers: Set<String> = []
        let good = Shelf.shared.families.filter { family in
            guard let verdict = family.best?.fit.verdict, verdict == .fast || verdict == .good else { return false }
            return makers.insert(family.maker).inserted
        }
        return Array(good.prefix(6))
    }

    @ViewBuilder private func cards(_ title: String, _ families: [ShelfFamily]) -> some View {
        if !families.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                Text(title).font(.system(size: 21, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 268), spacing: 14, alignment: .top)], spacing: 14) {
                    ForEach(families) { ShelfCard(family: $0) }
                }
            }
        }
    }

    private var tabs: some View {
        PillTabs(items: ShelfFilter.allCases, chosen: filter, title: \.rawValue) { filter = $0 }.fixedSize()
    }

    private var search: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
            TextField("Search models", text: $query).textFieldStyle(.plain)
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Theme.code, in: .capsule)
    }

    private func intro(_ shelf: Shelf) -> String {
        guard let mac = shelf.mac else { return "" }
        guard mac.supported else { return "These models need a Mac with Apple silicon." }
        return "Free, private and without limits. Everything here is judged for this Mac: \(mac.title)."
    }

    private func matches(_ family: ShelfFamily) -> Bool {
        let text = "\(family.title) \(family.maker) \(family.about) \(family.tags.joined(separator: " "))"
        return query.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}

struct ShelfCard: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var hovering = false
    let family: ShelfFamily

    var body: some View {
        let pull = family.sizes.lazy.compactMap { Shelf.shared.pulls[$0.id] }.first
        Button { store.go(.model(family.name)) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .bottom, spacing: 14) {
                    FamilyWeight(family: family, filled: pull?.share)
                        .opacity(family.best == nil ? 0.5 : 1)
                        .rotationEffect(.degrees(hovering && !still ? -7 : 0), anchor: .bottomTrailing)
                        .offset(y: hovering && !still ? -7 : 0)
                        .animation(still ? nil : .bouncy(duration: 0.42, extraBounce: 0.22), value: hovering)
                    Spacer(minLength: 0)
                    Skyline(family: family, raised: hovering)
                }
                VStack(alignment: .leading, spacing: 3) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(family.title).font(.system(size: 16, weight: .semibold)).lineLimit(1)
                        Text(family.maker).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
                    }
                    Text(family.about)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.muted)
                        .lineLimit(2, reservesSpace: true)
                        .multilineTextAlignment(.leading)
                }
                Text(state(pull)).font(.system(size: 13, weight: .medium)).foregroundStyle(family.best == nil ? Theme.muted : Theme.text)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(hovering ? Theme.raised : Theme.card, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
            .contentShape(.rect(cornerRadius: 18))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }

    private func state(_ pull: Pull?) -> String {
        if let pull { return "Downloading, \(Int(pull.share * 100))%" }
        if let ready = family.sizes.last(where: \.ready) { return "\(ready.label) downloaded" }
        if let begun = family.sizes.last(where: { $0.received > 0 }) { return "\(begun.label) paused" }
        guard let best = family.best else {
            guard let least = family.sizes.map(\.fit.need).min(), let memory = ShelfMac.needed(for: least) else { return "Too big for any Mac" }
            return "Needs a Mac with \(memory) GB"
        }
        return "\(best.label) \(best.fit.verdict.short)"
    }
}

struct Skyline: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let family: ShelfFamily
    let raised: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(family.sizes.enumerated()), id: \.element.id) { at, size in
                VStack(spacing: 4) {
                    UnevenRoundedRectangle(topLeadingRadius: 3, topTrailingRadius: 3)
                        .fill(size.runs ? ShelfArt.color(family) : Theme.track)
                        .frame(width: 13, height: ShelfArt.height(size.bytes, from: 7, to: 46))
                        .scaleEffect(y: raised && !still ? 1.22 : 1, anchor: .bottom)
                        .animation(still ? nil : .bouncy(duration: 0.4, extraBounce: 0.25).delay(Double(at) * 0.035), value: raised)
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Sizes: " + family.sizes.map { "\($0.label) \($0.fit.verdict.short)" }.joined(separator: ", "))
    }
}
