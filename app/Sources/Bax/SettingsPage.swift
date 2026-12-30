import SwiftUI

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, look, models, free, usage, voice, notifications, computer, brain, about

    static let shelves: [[SettingsTab]] = [[.general, .look], [.models, .free, .usage], [.voice, .notifications, .computer, .brain], [.about]]

    var id: String { rawValue }

    var title: String {
        switch self {
        case .general: "General"
        case .look: "Appearance"
        case .models: "Models"
        case .free: "Free models"
        case .usage: "Usage"
        case .voice: "Voice"
        case .notifications: "Notifications"
        case .computer: "Computer and browser"
        case .brain: "Brain"
        case .about: "About"
        }
    }

    var note: String {
        switch self {
        case .general: "How sessions start and how bax opens"
        case .look: "The theme, and what the ghost wears"
        case .models: "What bax thinks with"
        case .free: "Models that cost nothing"
        case .usage: "Tokens and costs"
        case .voice: "Dictation and talking out loud"
        case .notifications: "When bax may call you"
        case .computer: "What bax may touch on this Mac"
        case .brain: "Where bax keeps its notes"
        case .about: "Version, shortcuts and your data"
        }
    }
}

enum SettingsArt {
    static func rows(_ tab: SettingsTab) -> [String] {
        switch tab {
        case .general: [
            ".oooooooooo.", "oaaaaaaawwwo", "oaaaaaaawwwo", "oaaaaaaawwwo", ".oooooooooo.", "............",
            "............", ".oooooooooo.", "owwwmmmmmmmo", "owwwmmmmmmmo", "owwwmmmmmmmo", ".oooooooooo.",
        ]
        case .look: [
            "....oooo....", "...oyyyyo...", "..oyyyyyzo..", ".oyyyyyyzzo.", ".oooooooooo.", ".....mm.a...",
            ".....mm.a...", ".....mm.....", ".....mm.....", ".....mm.....", "...mmmmmm...", "............",
        ]
        case .models: [
            "oooooooooooo", "ommmmmmmmmmo", "omkkkkkkkkmo", "omkaaaakkkmo", "omkkkkkkkkmo", "omkbbbbbbkmo",
            "omkkkkkkkkmo", "ommmmmmmmmmo", "oooooooooooo", ".....mm.....", "...mmmmmm...", "............",
        ]
        case .free: [
            "...oo..oo...", "..oaaooaao..", "...oaaaao...", "oooooooooooo", "ogggaaaagggo", "oooooooooooo",
            ".oggaaaaggo.", ".oggaaaaggo.", ".oggaaaaggo.", ".oggaaaaggo.", ".oooooooooo.", "............",
        ]
        case .usage: [
            "........ooo.", "........obo.", "........obo.", "....ooo.obo.", "....oyo.obo.", "....oyo.obo.",
            "ooo.oyo.obo.", "oao.oyo.obo.", "oao.oyo.obo.", "oao.oyo.obo.", "oooooooooooo", "............",
        ]
        case .voice: [
            "....oooo....", "...owwwwo...", "...owkkwo...", "...owwwwo...", "...owkkwo...", ".m.owwwwo.m.",
            ".m.oaaaao.m.", ".mm.oooo.mm.", "..mm....mm..", "....mmmm....", ".....mm.....", "...mmmmmm...",
        ]
        case .notifications: [
            ".....oo.....", "....oyyo....", "...oyyyyo...", "..oyyyyyzo..", "..oyyyyyzo..", "..oyyyyyzo..",
            "..oyyyyyzo..", ".oyyyyyyyzo.", "oyyyyyyyyyzo", "oooooooooooo", "....oaao....", ".....oo.....",
        ]
        case .computer: [
            ".oo.........", ".owo........", ".owwo.......", ".owwwo......", ".owwwwo.....", ".owwwwwo....",
            ".owwwwwwo...", ".owwwwwwwo..", ".owwwwooooo.", ".owoowwo....", ".oo..owwo...", "......oo....",
        ]
        case .brain: [
            ".oooooooooo.", "ouvvvvvvvvo.", "ouvwwwwwvvo.", "ouvwkkkwvvo.", "ouvwwwwwvvo.", "ouvvvvvvvvo.",
            "ouvvvvvvvvo.", "ouvvvvvvvvo.", "ouooooooooo.", "ouwwwwwwwwo.", ".oooooaaooo.", "......aa....",
        ]
        case .about: [
            "...oooooo...", "..owwwwwso..", ".owwwwwwwso.", ".owkwwwkwso.", ".owkwwwkwso.", ".owwwwwwwso.",
            ".oaaaaaaaao.", ".owwwwaawso.", ".owwwwaawso.", ".owwwwwwwso.", ".owoowwoowo.", "..o..oo..o..",
        ]
        }
    }

    static let colors: [Character: Color] = [
        "o": Theme.ghostLine, "a": Theme.scarf, "w": Color(light: 0xFFFFFF, dark: 0xF4F4F6), "s": Theme.ghostShade,
        "m": Color(light: 0xB9BDCA, dark: 0x8D91A0), "k": Color(light: 0x24262E, dark: 0x121318), "y": Color(light: 0xF6C445, dark: 0xF2BE3F),
        "z": Color(light: 0xCF9A1C, dark: 0xC99420), "b": Color(light: 0x4F86C9, dark: 0x5C96DC), "g": Color(light: 0x5BAF84, dark: 0x4FA276),
        "v": Color(light: 0x7D5BD0, dark: 0x8A6ADB), "u": Color(light: 0x563A9F, dark: 0x6247AE),
    ]

    static let key = [
        ".oooo..........", "occccoooooooooo", "oc..cccccccccco", "oc..cccccccccco", "occccooooccocco", ".oooo....oo.oo.",
    ]
}

struct SettingsIcon: View {
    let tab: SettingsTab
    let pixel: CGFloat

    var body: some View {
        SwiftUI.Canvas { context, _ in context.sprite(SettingsArt.rows(tab), at: .zero, pixel: pixel, colors: SettingsArt.colors) }
            .frame(width: 12 * pixel, height: 12 * pixel)
            .accessibilityHidden(true)
    }
}

struct SettingsPage: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @State private var spot: SettingsSpot?
    @State private var wide = true

    var body: some View {
        VStack(spacing: 0) {
            Header {} trailing: {}
            if wide {
                HStack(alignment: .top, spacing: 0) {
                    SettingsList(query: $query, open: open).frame(width: 232)
                    pages
                }
            } else {
                VStack(spacing: 14) {
                    SettingsSearch(query: $query) { open(SettingsFind.matches(query).first) }
                    if query.isEmpty {
                        ScrollView(.horizontal) {
                            PillTabs(items: SettingsTab.allCases, chosen: store.settingsTab, title: \.title) { store.settingsTab = $0 }.fixedSize()
                        }
                        .scrollIndicators(.never)
                        .defaultScrollAnchor(anchor)
                        .clipShape(.capsule)
                    } else {
                        SettingsFound(query: query, open: open)
                    }
                }
                .padding(.horizontal, 24)
                .padding(.top, 8)
                pages
            }
        }
        .font(Theme.body)
        .onGeometryChange(for: Bool.self) { $0.size.width >= 740 } action: { wide = $0 }
        .task(id: spot) {
            guard spot != nil else { return }
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { spot = nil }
        }
    }

    private var pages: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    if store.settingsTab != .about { SettingsHead(tab: store.settingsTab) }
                    switch store.settingsTab {
                    case .general: GeneralSettings()
                    case .look: LookSettings()
                    case .models: ModelSettings()
                    case .free: FreeSettings()
                    case .usage: StatsSettings()
                    case .voice: SpeechSettings()
                    case .notifications: NotificationSettings(notifier: store.notifier)
                    case .computer:
                        ComputerSettings()
                        BrowserSettings()
                    case .brain: BrainSettings()
                    case .about: AboutSettings()
                    }
                }
                .frame(maxWidth: store.settingsTab == .usage ? 720 : 620, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 22)
                .padding(.bottom, 56)
                .frame(maxWidth: .infinity)
            }
            .id(store.settingsTab)
            .environment(\.settingsSpot, spot?.title)
            .task(id: spot) {
                guard let spot else { return }
                try? await Task.sleep(for: .milliseconds(120))
                reader.scrollTo(SettingsMark.id(spot.title), anchor: .center)
            }
        }
    }

    private var anchor: UnitPoint {
        let at = SettingsTab.allCases.firstIndex(of: store.settingsTab) ?? 0
        return UnitPoint(x: Double(at) / Double(SettingsTab.allCases.count - 1), y: 0.5)
    }

    private func open(_ found: SettingsSpot?) {
        guard let found else { return }
        store.settingsTab = found.tab
        query = ""
        spot = found
    }
}

struct SettingsHead: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var landed = false
    let tab: SettingsTab

    var body: some View {
        HStack(spacing: 18) {
            SettingsIcon(tab: tab, pixel: 4).offset(y: landed || still ? 0 : -14)
            VStack(alignment: .leading, spacing: 3) {
                Text(tab.title).font(.system(size: 28, weight: .semibold, design: .rounded)).tracking(-0.4).accessibilityAddTraits(.isHeader)
                Text(tab.note).foregroundStyle(Theme.muted)
            }
        }
        .onAppear { withAnimation(.bouncy(duration: 0.45, extraBounce: 0.25)) { landed = true } }
    }
}

struct SettingsList: View {
    @Environment(Store.self) private var store
    @Binding var query: String
    let open: (SettingsSpot?) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Settings")
                .font(.system(size: 28, weight: .semibold, design: .rounded))
                .tracking(-0.4)
                .padding(.leading, 8)
                .accessibilityAddTraits(.isHeader)
            SettingsSearch(query: $query) { open(SettingsFind.matches(query).first) }
            ScrollView {
                if query.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(SettingsTab.shelves, id: \.self) { shelf in
                            VStack(spacing: 2) {
                                ForEach(shelf) { row($0) }
                            }
                        }
                    }
                } else {
                    SettingsFound(query: query, open: open)
                }
            }
            .scrollIndicators(.never)
        }
        .padding(.leading, 18)
        .padding(.top, 26)
    }

    private func row(_ tab: SettingsTab) -> some View {
        Button { store.settingsTab = tab } label: {
            HStack(spacing: 11) {
                SettingsIcon(tab: tab, pixel: 1.5)
                Text(tab.title).lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 36)
        }
        .buttonStyle(RowButton(selected: store.settingsTab == tab, radius: 11))
        .accessibilityAddTraits(store.settingsTab == tab ? .isSelected : [])
    }
}

struct SettingsSearch: View {
    @Binding var query: String
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            TextField("Search settings", text: $query)
                .textFieldStyle(.plain)
                .onSubmit(submit)
                .onExitCommand { query = "" }
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .background(Theme.code, in: .capsule)
    }
}

struct SettingsFound: View {
    let query: String
    let open: (SettingsSpot?) -> Void

    var body: some View {
        let found = SettingsFind.matches(query)
        VStack(alignment: .leading, spacing: 2) {
            if found.isEmpty {
                Text("No setting matches “\(query)”").foregroundStyle(Theme.muted).padding(.horizontal, 10).padding(.top, 6)
            }
            ForEach(found.prefix(9)) { spot in
                Button { open(spot) } label: {
                    HStack(spacing: 11) {
                        SettingsIcon(tab: spot.tab, pixel: 1.5)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(spot.title).lineLimit(1)
                            Text(spot.tab.title).font(.system(size: 11.5)).foregroundStyle(Theme.muted)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 44)
                }
                .buttonStyle(RowButton(radius: 11))
            }
        }
    }
}

struct SettingsSpot: Identifiable, Equatable {
    let title: String
    let tab: SettingsTab
    var words = ""
    var id: String { "\(tab.rawValue) \(title)" }
}

enum SettingsFind {
    static let all = [
        SettingsSpot(title: "New sessions start with", tab: .general, words: "permission mode knock pen brakes ask approve auto"),
        SettingsSpot(title: "Compact long conversations", tab: .general, words: "context tokens summary memory"),
        SettingsSpot(title: "Suggest the next message", tab: .general, words: "suggestions tab"),
        SettingsSpot(title: "Ask from any app", tab: .general, words: "quick window shortcut hotkey keyboard"),
        SettingsSpot(title: "Open Bax when you log in", tab: .general, words: "start login launch startup"),
        SettingsSpot(title: "Theme", tab: .look, words: "appearance dark light system color"),
        SettingsSpot(title: "Outfit", tab: .look, words: "ghost hat costume santa beanie crown"),
        SettingsSpot(title: "Reactions", tab: .look, words: "ghost tests commit"),
        SettingsSpot(title: "Ghost in the menu bar", tab: .look, words: "icon top status"),
        SettingsSpot(title: "Model for new sessions", tab: .models, words: "default opus sonnet gpt gemini claude"),
        SettingsSpot(title: "API keys", tab: .models, words: "anthropic openai gemini openrouter groq deepseek xai mistral key token"),
        SettingsSpot(title: "Helpers that explore", tab: .models, words: "deep research haunt agents"),
        SettingsSpot(title: "Your servers", tab: .models, words: "ollama lm studio local custom address"),
        SettingsSpot(title: "Model library", tab: .free, words: "download open local offline"),
        SettingsSpot(title: "Last 30 days", tab: .usage, words: "tokens activity statistics chart"),
        SettingsSpot(title: "API keys this month", tab: .usage, words: "cost money dollars price spent bill"),
        SettingsSpot(title: "Monthly limit", tab: .usage, words: "budget money dollars warning stop"),
        SettingsSpot(title: "By model", tab: .usage, words: "tokens statistics"),
        SettingsSpot(title: "Dictation language", tab: .voice, words: "speech microphone polish english polski"),
        SettingsSpot(title: "Who reads the answers", tab: .voice, words: "voice speak read aloud openai macos"),
        SettingsSpot(title: "When bax finishes", tab: .notifications, words: "done alert banner"),
        SettingsSpot(title: "When bax needs your OK", tab: .notifications, words: "approval permission alert"),
        SettingsSpot(title: "Sound", tab: .notifications, words: "mute audio"),
        SettingsSpot(title: "When bax wants to use an app", tab: .computer, words: "computer use control click screen"),
        SettingsSpot(title: "macOS permissions", tab: .computer, words: "accessibility screen recording"),
        SettingsSpot(title: "Browsing data", tab: .computer, words: "browser cookies clear history sign"),
        SettingsSpot(title: "Notes", tab: .brain, words: "second brain obsidian folder vault"),
        SettingsSpot(title: "Graph layout", tab: .brain, words: "second brain map"),
        SettingsSpot(title: "Private folders", tab: .brain, words: "excluded hidden secret"),
        SettingsSpot(title: "Shortcuts", tab: .about, words: "keyboard keys"),
        SettingsSpot(title: "Data folder", tab: .about, words: "files storage finder location"),
    ]

    static func matches(_ query: String) -> [SettingsSpot] {
        guard !Rank.words(query).isEmpty else { return [] }
        let found: [(SettingsSpot, Double)] = all.compactMap { spot in
            if let title = Rank.match(query, spot.title) { return (spot, title.score + 100) }
            return Rank.match(query, "\(spot.words) \(spot.tab.title) \(spot.title)").map { (spot, max(0, $0.score)) }
        }
        return found.enumerated().sorted { $0.element.1 == $1.element.1 ? $0.offset < $1.offset : $0.element.1 > $1.element.1 }.map(\.element.0)
    }
}

extension EnvironmentValues {
    @Entry var settingsSpot: String?
}

struct SettingsMark: ViewModifier {
    @Environment(\.settingsSpot) private var spot
    let title: String
    var radius: CGFloat = 12

    static func id(_ title: String) -> String { "setting \(title)" }

    func body(content: Content) -> some View {
        content
            .id(Self.id(title))
            .overlay {
                RoundedRectangle(cornerRadius: radius)
                    .strokeBorder(Theme.accent, lineWidth: 2)
                    .opacity(spot == title ? 1 : 0)
                    .padding(radius == 12 ? 4 : 0)
                    .animation(.easeInOut(duration: 0.3), value: spot)
                    .allowsHitTesting(false)
            }
    }
}
