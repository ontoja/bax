import SwiftUI

enum Outfit: String, CaseIterable, Identifiable {
    case none, season, beanie, santa, party, crown, wizard, cap, phones, grad

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: "Nothing"
        case .season: "By season"
        case .beanie: "Beanie"
        case .santa: "Santa hat"
        case .party: "Party hat"
        case .crown: "Crown"
        case .wizard: "Wizard hat"
        case .cap: "Cap"
        case .phones: "Headphones"
        case .grad: "Graduate"
        }
    }

    static func now(_ date: Date = .now, _ calendar: Calendar = .current) -> Outfit {
        let day = calendar.component(.month, from: date) * 100 + calendar.component(.day, from: date)
        return switch day {
        case 1231, 101: .party
        case 1206...1230: .santa
        case 1201...1205, 102...229: .beanie
        case 1025...1031: .wizard
        case 601...831: .cap
        default: .none
        }
    }

    var art: (top: Int, rows: [String]) {
        switch self {
        case .none, .season: (0, [])
        case .beanie: (-5, [
            "......owwo......",
            "....ooowwooo....",
            "...oaaaaaaabo...",
            "..oaaaaaaaabbo..",
            "..oaaaaaaaabbo..",
            ".owwwwwwwwwwwwo.",
            ".owwwwwwwwwwwwo.",
            ".oooooooooooooo.",
        ])
        case .santa: (-6, [
            "......oooo......",
            "....oocccdoo....",
            "...occcccccdoo..",
            "..occcccccooddo.",
            "..occccccco.owwo",
            "..occccccddoowwo",
            ".owwwwwwwwwwwoo.",
            ".owwwwwwwwwwwwo.",
            ".oooooooooooooo.",
        ])
        case .party: (-8, [
            ".......yy.......",
            "......yyyy......",
            ".......oo.......",
            "......opgo......",
            "......oppo......",
            ".....oggppo.....",
            ".....oppggo.....",
            "....ogpppppo....",
            "....oppggppo....",
            "...oooooooooo...",
        ])
        case .crown: (-4, [
            "..oo...oo...oo..",
            "..oyo.oyyo.oyo..",
            "..oyyoyyyyoyyo..",
            "..oyyyyyyyyyyo..",
            "..oycyyayycyzo..",
            "..ozzzzzzzzzzo..",
            "..oooooooooooo..",
        ])
        case .wizard: (-8, [
            "........ooo.....",
            ".......ovvuo....",
            "......ovvuoo....",
            "......ovvuo.....",
            ".....ovyvvuo....",
            ".....ovvvvuo....",
            "....ovvvyvvuo...",
            "....oyyyyyyyo...",
            ".oooovvvvvvuoooo",
            "ovvvvvvvvvvvvuuo",
            ".oooooooooooooo.",
        ])
        case .cap: (-3, [
            ".....oooooo.....",
            "...ooaaaaaboo...",
            "..oaaaaaaaaabo..",
            "..oaaaaaaaaabbo.",
            "ooobbbbbbbbbbbo.",
            "obbbbbbbooooooo.",
            ".oooooooo.......",
        ])
        case .phones: (-2, [
            "....oooooooo....",
            "..ookkkkkkkkoo..",
            ".okkoooooooookko",
            ".oko........oko.",
            ".oo..........oo.",
            "occ..........cco",
            "occ..........cco",
            "occ..........cco",
            "occ..........cco",
            ".oo..........oo.",
        ])
        case .grad: (-4, [
            ".......oo.......",
            "....ookkkkoo....",
            ".ookkkkkkkkkkoo.",
            "okkkkkkkkkkkkkko",
            ".ookkkkkkkkkkyo.",
            "...okkkkkkkko.y.",
            "...okkkkkkkko.y.",
            "...oooooooooo...",
        ])
        }
    }

    static let headroom = 9

    static func color(_ cell: Character) -> Color? {
        switch cell {
        case "o": Theme.ghostLine
        case "w": Color(light: 0xFFFFFF, dark: 0xF4F4F6)
        case "a": Color(light: 0x3E7BC4, dark: 0x4A88D2)
        case "b": Color(light: 0x2B5A94, dark: 0x33679F)
        case "c": Color(light: 0xD23B3B, dark: 0xD94646)
        case "d": Color(light: 0xA22A2C, dark: 0xA83234)
        case "y": Color(light: 0xF0B62B, dark: 0xF2BE3F)
        case "z": Color(light: 0xC78F15, dark: 0xC99420)
        case "p": Color(light: 0xE4679A, dark: 0xE4679A)
        case "g": Color(light: 0x58B8A4, dark: 0x58B8A4)
        case "v": Color(light: 0x6B52C8, dark: 0x7A62D6)
        case "u": Color(light: 0x4C389A, dark: 0x5743A6)
        case "k": Color(light: 0x3D3F49, dark: 0x4A4C57)
        default: nil
        }
    }
}

@Observable
final class Wardrobe {
    static let shared = Wardrobe()

    var picked: Outfit { didSet { UserDefaults.standard.set(picked.rawValue, forKey: "outfit") } }
    var reacts: Bool { didSet { UserDefaults.standard.set(reacts, forKey: "reactions") } }
    var worn: Outfit { picked == .season ? .now() : picked }

    private init() {
        picked = Outfit(rawValue: UserDefaults.standard.string(forKey: "outfit") ?? "") ?? .season
        reacts = UserDefaults.standard.object(forKey: "reactions") as? Bool ?? true
    }
}

struct Reaction: Equatable {
    enum Kind: Equatable { case joy, oops }

    let id = UUID()
    let kind: Kind
    let text: String

    static func from(_ entry: Entry) -> Reaction? {
        guard entry.name == "bash", let command = entry.summary, isTest(command) else { return nil }
        let failed = entry.ok == false || entry.note?.isEmpty == false
        return failed ? Reaction(kind: .oops, text: "A test failed") : Reaction(kind: .joy, text: "Tests pass!")
    }

    static func isTest(_ command: String) -> Bool {
        command.contains(#/(^|[\s;&|(])((cargo|swift|go|flutter|dart|make|deno|mix|dotnet|gradle|\./gradlew|mvn)\s+(\S+\s+)*?test\b|(npm|pnpm|yarn|bun)\s+(run\s+)?test\b|(npx\s+)?(pytest|vitest|jest|rspec|phpunit)\b|xcodebuild\s.*\btest\b)/#)
    }
}

struct Peek: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var up = false
    @State private var hop = false
    @State private var fires = false
    let reaction: Reaction
    let done: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            Text(reaction.text)
                .font(Theme.small.weight(.medium))
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background(Theme.menu, in: .capsule)
                .overlay { Capsule().strokeBorder(Theme.border) }
                .opacity(up ? 1 : 0)
                .padding(.top, 4)
            Ghost(pixel: 2, mood: mood)
                .overlay {
                    ZStack {
                        Burst(color: Color(light: 0xF0B62B, dark: 0xF2BE3F), fires: fires)
                        Burst(color: Theme.series(0), fires: fires).rotationEffect(.degrees(22))
                    }
                    .frame(width: 90, height: 90)
                }
                .offset(y: hop ? -10 : 0)
        }
        .offset(y: up ? 0 : 44)
        .padding(.top, 34)
        .padding(.horizontal, 28)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(reaction.text)
        .task(id: reaction.id) {
            withAnimation(still ? nil : .spring(duration: 0.42, bounce: 0.3)) { up = true }
            try? await Task.sleep(for: .milliseconds(420))
            if reaction.kind == .joy, !still {
                fires = true
                for _ in 0..<2 {
                    withAnimation(.easeOut(duration: 0.15)) { hop = true }
                    try? await Task.sleep(for: .milliseconds(150))
                    withAnimation(.bouncy(duration: 0.32)) { hop = false }
                    try? await Task.sleep(for: .milliseconds(320))
                }
            }
            try? await Task.sleep(for: .seconds(2.2))
            guard !Task.isCancelled else { return }
            withAnimation(still ? nil : .easeIn(duration: 0.25)) { up = false }
            try? await Task.sleep(for: .milliseconds(260))
            if !Task.isCancelled { done() }
        }
    }

    private var mood: Ghost.Mood {
        switch reaction.kind {
        case .joy: .happy
        case .oops: .sad
        }
    }
}

struct LookSettings: View {
    @Environment(Store.self) private var store
    @State private var wardrobe = Wardrobe.shared
    @State private var tried: Outfit?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Theme").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 14) {
                ForEach(Look.allCases) { look in
                    LookCard(look: look, selected: store.look == look) { store.look = look }
                }
            }
            .modifier(SettingsMark(title: "Theme", radius: 20))
        }
        VStack(alignment: .leading, spacing: 10) {
            Text("Outfit").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            FittingRoom(outfit: real(tried ?? wardrobe.picked), picked: wardrobe.picked)
                .modifier(SettingsMark(title: "Outfit", radius: 20))
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 5), spacing: 10) {
                ForEach(Outfit.allCases) { outfit in
                    OutfitCard(outfit: outfit, selected: wardrobe.picked == outfit) { wardrobe.picked = outfit }
                        .onHover { inside in
                            if inside { tried = outfit } else if tried == outfit { tried = nil }
                        }
                }
            }
            Text("By season changes the outfit on its own through the year.").font(Theme.small).foregroundStyle(Theme.muted)
        }
        SettingsGroup(title: "Company") {
            SettingsRow(title: "Reactions", detail: "The ghost peeks out when tests pass or fail, and when a commit is made") {
                Toggle("Reactions", isOn: $wardrobe.reacts).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: "Ghost in the menu bar", detail: "Asleep when nothing runs, awake while bax works. Click it to see your sessions") {
                Toggle("Ghost in the menu bar", isOn: Bindable(store.perch).on).labelsHidden().toggleStyle(.switch)
            }
        }
    }

    private func real(_ outfit: Outfit) -> Outfit { outfit == .season ? .now() : outfit }
}

struct FittingRoom: View {
    @Environment(Store.self) private var store
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var up = false
    @State private var glad = false
    @State private var fires = false
    let outfit: Outfit
    let picked: Outfit

    private let pixel: CGFloat = 5

    var body: some View {
        HStack(alignment: .bottom, spacing: 24) {
            Button { store.look = scheme == .light ? .dark : .light } label: {
                PropView(prop: .lamp(lit: scheme == .light), pixel: pixel, moves: false).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(scheme == .light ? "Lights off" : "Lights on")
            .accessibilityLabel(scheme == .light ? "Lights off" : "Lights on")
            Ghost(pixel: pixel, mood: glad ? .happy : .idle, gaze: CGSize(width: 1, height: 0), outfit: outfit)
                .overlay {
                    ZStack {
                        Burst(color: Prop.spark, fires: fires)
                        Burst(color: Theme.series(0), fires: fires).rotationEffect(.degrees(22))
                    }
                    .frame(width: 120, height: 120)
                    .scaleEffect(2)
                }
                .offset(y: up ? -pixel * 4 : 0)
            PropView(prop: .mirror(outfit, happy: glad), pixel: pixel, moves: !still).accessibilityHidden(true)
        }
        .padding(.trailing, 26)
        .frame(maxWidth: .infinity)
        .frame(height: 236, alignment: .bottom)
        .padding(.bottom, 16)
        .background(alignment: .bottom) { Rectangle().fill(Theme.track).frame(height: 18) }
        .background(Theme.card)
        .clipShape(.rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.border).allowsHitTesting(false) }
        .onChange(of: outfit) { hop() }
        .onChange(of: picked) { celebrate() }
    }

    private func celebrate() {
        (glad, fires) = (true, true)
        Task {
            try? await Task.sleep(for: .seconds(1.1))
            (glad, fires) = (false, false)
        }
    }

    private func hop() {
        guard !still else { return }
        withAnimation(.easeOut(duration: 0.12)) { up = true }
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.bouncy(duration: 0.35, extraBounce: 0.2)) { up = false }
        }
    }
}

struct OutfitCard: View {
    let outfit: Outfit
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 8) {
                GhostFrame(pixel: 2.5, mood: selected ? .happy : .idle, gaze: .zero, tick: 1, outfit: outfit == .season ? .now() : outfit)
                    .frame(width: 40, height: 47.5)
                    .padding(.top, 24)
                Text(outfit.title)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.muted)
            }
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(Theme.card, in: .rect(cornerRadius: 14))
            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(selected ? Theme.accent : Theme.border, lineWidth: selected ? 2 : 1) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(outfit.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
