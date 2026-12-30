import SwiftUI

nonisolated enum Verdict: String, Decodable, Sendable {
    case fast, good, slow, tight, no

    var words: String {
        switch self {
        case .fast: "Runs fast"
        case .good: "Runs well"
        case .slow: "Runs slowly"
        case .tight: "Tight, but it runs"
        case .no: "Won’t run on this Mac"
        }
    }

    var short: String {
        switch self {
        case .fast: "runs fast"
        case .good: "runs well"
        case .slow: "runs slowly"
        case .tight: "is a tight fit"
        case .no: "won’t run here"
        }
    }
}

nonisolated struct Fit: Decodable, Equatable, Sendable {
    let verdict: Verdict
    let speed: Double
    let measured: Bool
    let need: Int64
    let room: Int64
    let context: Int
}

nonisolated struct ShelfSize: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let label: String
    let bytes: Int64
    let quant: String
    let context: Int
    let license: String
    let page: String
    let ready: Bool
    let received: Int64
    let fit: Fit

    var runs: Bool { fit.verdict != .no }
}

nonisolated struct ShelfFamily: Decodable, Equatable, Identifiable, Sendable {
    let name: String
    let title: String
    let maker: String
    let about: String
    let tags: [String]
    var sizes: [ShelfSize]
    var id: String { name }

    var best: ShelfSize? {
        let running = sizes.filter(\.runs)
        return running.last { $0.fit.verdict == .good || $0.fit.verdict == .fast } ?? running.last
    }

    var largest: ShelfSize? { sizes.max { $0.fit.need < $1.fit.need } }
    var ready: Bool { sizes.contains(where: \.ready) }
}

nonisolated struct ShelfMac: Decodable, Equatable, Sendable {
    let chip: String
    let memory: Int64
    let room: Int64
    let supported: Bool

    var title: String { "\(chip), \(memory >> 30) GB" }

    static func needed(for bytes: Int64) -> Int? {
        [16, 24, 32, 48, 64, 96, 128, 192, 256, 512].first { gigabytes in
            let memory = Int64(gigabytes) << 30
            return (gigabytes <= 36 ? memory / 3 * 2 : memory / 4 * 3) >= bytes
        }
    }
}

nonisolated struct ShelfList: Decodable, Sendable {
    let mac: ShelfMac
    let free: Int64
    let families: [ShelfFamily]
}

struct Pull: Equatable {
    var received: Int64
    var total: Int64
    var rate = 0.0
    var pausing = false

    var share: Double { total > 0 ? min(1, Double(received) / Double(total)) : 0 }

    var left: String? {
        guard rate > 0, received < total else { return nil }
        let minutes = Double(total - received) / rate / 60
        if minutes < 1 { return "less than a minute left" }
        if minutes < 90 { return "\(Int(minutes.rounded(.up))) min left" }
        return "\(Int((minutes / 60).rounded())) hours left"
    }
}

@Observable
final class Shelf {
    static let shared = Shelf()

    var mac: ShelfMac?
    var families: [ShelfFamily] = [] {
        didSet {
            let pairs = families.flatMap { family in family.sizes.map { ($0.id, "\(family.title) \($0.label)") } }
            let fresh = Dictionary(pairs) { first, _ in first }
            if fresh != names { names = fresh }
        }
    }
    var pulls: [String: Pull] = [:]
    private(set) var names: [String: String] = [:]

    func family(_ name: String) -> ShelfFamily? { families.first { $0.name == name } }

    func replace(_ size: ShelfSize) {
        for (at, family) in families.enumerated() {
            if let place = family.sizes.firstIndex(where: { $0.id == size.id }) { families[at].sizes[place] = size }
        }
    }
}

extension Int64 {
    var gigabytes: String {
        let value = Double(self) / 1e9
        return value < 100 ? String(format: "%.1f GB", value) : "\(Int(value.rounded())) GB"
    }
}

extension Store {
    func refreshShelf() async {
        guard let list: ShelfList = try? await engine.call("library") else { return }
        Shelf.shared.mac = list.mac
        if Shelf.shared.families != list.families { Shelf.shared.families = list.families }
    }

    func pull(_ size: ShelfSize) {
        let shelf = Shelf.shared
        guard shelf.pulls[size.id] == nil else { return }
        shelf.pulls[size.id] = Pull(received: size.received, total: size.bytes)
        Task {
            do {
                let done: ShelfSize = try await engine.call("library_pull", ["id": size.id])
                shelf.replace(done)
                if done.ready {
                    await refreshProviders()
                    tell("\(shelf.names[size.id] ?? size.id) is ready. You can pick it in any chat.")
                }
            } catch {
                await refreshShelf()
                tell(error.localizedDescription)
            }
            shelf.pulls[size.id] = nil
        }
    }

    func pausePull(_ size: ShelfSize) async {
        Shelf.shared.pulls[size.id]?.pausing = true
        await attempt { try await engine.run("library_pause", ["id": size.id]) }
    }

    func pulling(_ event: Event) {
        guard let id = event.name, var pull = Shelf.shared.pulls[id], let received = event.received, let total = event.total else { return }
        pull.received = received
        pull.total = total
        pull.rate = event.rate ?? 0
        Shelf.shared.pulls[id] = pull
    }

    func removeModel(_ size: ShelfSize) async {
        await attempt {
            let left: ShelfSize = try await engine.call("library_remove", ["id": size.id])
            Shelf.shared.replace(left)
            await refreshProviders()
            if fresh.model == "local/\(size.id)" { fresh.model = hello?.model }
        }
    }

    func useModel(_ size: ShelfSize) {
        setModel("local/\(size.id)", for: fresh)
        go(.home)
    }
}
