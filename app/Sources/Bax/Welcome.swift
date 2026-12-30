import SwiftUI

@Observable
final class Tour {
    enum Stop: Int, CaseIterable, Identifiable {
        case wake, light, outfit, model, door, notes, places, home

        var id: Int { rawValue }

        var propShift: Int {
            switch self {
            case .wake: 0
            case .home: 8
            default: 14
            }
        }

        var name: String {
            switch self {
            case .wake: "Hello"
            case .light: "Light"
            case .outfit: "Outfit"
            case .model: "Model"
            case .door: "Permissions"
            case .notes: "Notes"
            case .places: "Shortcuts"
            case .home: "Ready"
            }
        }
    }

    static let walk = 0.9

    private(set) var stop = Stop.wake
    private(set) var reached = Stop.wake
    private(set) var awake = false
    private(set) var inBox = true
    private(set) var cheering = false
    private(set) var cheers = 0
    private(set) var walking: CGFloat = 0
    var talking = false

    var ghostShift: Int {
        switch stop {
        case .wake: inBox ? 0 : 24
        case .home: 0
        default: -12
        }
    }

    var ghostLift: Int { inBox ? 4 : stop == .home && walking == 0 ? 8 : 0 }

    func poke() {
        if awake { cheer() } else { wake() }
    }

    func wake() {
        awake = true
        cheer()
    }

    func cheer() {
        cheering = true
        cheers += 1
    }

    func land() { inBox = false }
    func settle() { cheering = false }
    func arrive() { walking = 0 }

    func go(_ next: Stop) {
        guard next != stop else { return }
        (awake, inBox, cheering) = (true, false, false)
        walking = next.rawValue > stop.rawValue ? 1 : -1
        stop = next
        if next.rawValue > reached.rawValue { reached = next }
    }

    func step(_ by: Int) {
        if let next = Stop(rawValue: stop.rawValue + by) { go(next) }
    }
}

struct WelcomeView: View {
    @State private var height: CGFloat = 800
    @State private var room: CGFloat = 400
    let tour: Tour

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                LeaveButton()
            }
            .padding(.trailing, 14)
            .frame(height: 52)
            .background { Color.clear.contentShape(.rect).gesture(WindowDragGesture()) }
            ScrollView {
                WelcomeWords(tour: tour)
                    .frame(maxWidth: 640)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, minHeight: room)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { room = $0 }
            Room(tour: tour, pixel: height < 640 ? 3 : height < 760 ? 4 : 5)
            WelcomeBar(tour: tour)
        }
        .clipped()
        .overlay(alignment: .bottom) { EngineBanner().padding(.bottom, 84) }
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
    }
}

struct LeaveButton: View {
    @Environment(Store.self) private var store

    var body: some View {
        Button("Skip") { store.endTour() }
            .buttonStyle(.plain)
            .foregroundStyle(Theme.muted)
            .padding(10)
            .contentShape(.rect)
            .help("You can open this again in Settings, under About")
    }
}

struct WelcomeBar: View {
    @Environment(Store.self) private var store
    let tour: Tour

    var body: some View {
        HStack {
            Button("Back") { tour.step(-1) }
                .buttonStyle(PillButton(large: true))
                .opacity(tour.stop == .wake ? 0 : 1)
                .disabled(tour.stop == .wake)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                ForEach(Tour.Stop.allCases) { stop in
                    Button { tour.go(stop) } label: {
                        Rectangle()
                            .fill(stop == tour.stop ? Theme.accent : stop.rawValue <= tour.reached.rawValue ? Theme.faint : Theme.track)
                            .frame(width: 8, height: 8)
                            .padding(6)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(stop.rawValue > tour.reached.rawValue)
                    .help(stop.name)
                    .accessibilityLabel("\(stop.name), step \(stop.rawValue + 1) of \(Tour.Stop.allCases.count)")
                    .accessibilityAddTraits(stop == tour.stop ? .isSelected : [])
                }
            }
            Button(title, action: next)
                .buttonStyle(PillButton(prominent: true, large: true))
                .keyboardShortcut(.defaultAction)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.horizontal, 24)
        .frame(height: 76)
    }

    private var title: String {
        switch tour.stop {
        case .wake: tour.awake ? "Move in" : "Wake it up"
        case .model where store.fresh.model == nil: "Do this later"
        case .home: "Start"
        default: "Continue"
        }
    }

    private func next() {
        switch tour.stop {
        case .wake where !tour.awake: tour.wake()
        case .home: store.endTour(.home)
        default: tour.step(1)
        }
    }
}

struct Speech: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var shown = 0
    let text: String
    let tour: Tour

    var body: some View {
        Text("\(Text(String(text.prefix(shown))))\(Text(String(text.dropFirst(shown))).foregroundStyle(.clear))")
            .font(.system(size: 38, weight: .semibold, design: .rounded))
            .tracking(-0.8)
            .multilineTextAlignment(.center)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityLabel(text)
            .accessibilityAddTraits(.isHeader)
            .task(id: text) {
                shown = still ? text.count : 0
                guard !still else { return }
                tour.talking = tour.awake
                for count in 1...max(text.count, 1) {
                    try? await Task.sleep(for: .milliseconds(24))
                    guard !Task.isCancelled else { return }
                    shown = count
                }
                tour.talking = false
            }
    }
}

struct WelcomeWords: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    let tour: Tour

    var body: some View {
        VStack(spacing: 26) {
            VStack(spacing: 12) {
                Speech(text: title, tour: tour)
                Text(detail)
                    .font(.system(size: 15))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 520)
            }
            switch tour.stop {
            case .wake: EmptyView()
            case .light: LightChoice(tour: tour)
            case .outfit: OutfitChoice(tour: tour)
            case .model: ModelChoice(tour: tour)
            case .door: DoorChoice(tour: tour)
            case .notes: NotesChoice(tour: tour)
            case .places: PlacesChoice(tour: tour)
            case .home: FirstTask(tour: tour)
            }
        }
        .id(tour.stop)
        .transition(.opacity)
        .animation(still ? nil : .easeOut(duration: 0.25), value: tour.stop)
    }

    private var title: String {
        switch tour.stop {
        case .wake: tour.awake ? "Hi \(store.userName), I’m bax." : "Someone is asleep in here."
        case .light: "Is the light all right?"
        case .outfit: "What should I wear?"
        case .model: "What should I think with?"
        case .door: "How much may I do alone?"
        case .notes: "Where do I keep my notes?"
        case .places: "Where else will you need me?"
        case .home: "I’m all moved in."
        }
    }

    private var detail: String {
        switch tour.stop {
        case .wake: tour.awake
            ? "I read and write files, run commands, make designs and remember what we decide. Let me unpack, it takes about a minute."
            : "Click the box to say hello."
        case .light: "This is how the whole app will look."
        case .outfit: "I can also change with the season."
        case .model: "Use an API key, a free provider or a model on this Mac. One is enough, and you can switch in the middle of a conversation."
        case .door: "This is for new sessions. ⇧Tab changes it at any time."
        case .notes: "I write down decisions and fixes, so you explain things once. They are plain Markdown files on this Mac."
        case .places: "All of this can wait. You will find it in Settings."
        case .home: "What do we do first?"
        }
    }
}

struct LightChoice: View {
    @Environment(Store.self) private var store
    let tour: Tour

    var body: some View {
        HStack(spacing: 14) {
            ForEach(Look.allCases) { look in
                LookCard(look: look, selected: store.look == look) {
                    store.look = look
                    tour.cheer()
                }
            }
        }
        .frame(maxWidth: 560)
    }
}

struct OutfitChoice: View {
    @State private var wardrobe = Wardrobe.shared
    let tour: Tour

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 6) {
                ForEach(Outfit.allCases) { outfit in
                    let chosen = wardrobe.picked == outfit
                    Button {
                        wardrobe.picked = outfit
                        tour.cheer()
                    } label: {
                        GhostFrame(pixel: 2, mood: .idle, gaze: .zero, tick: 1, outfit: outfit == .season ? .now() : outfit)
                            .frame(width: 32, height: 38)
                            .padding(.top, 20)
                            .padding(.bottom, 8)
                            .frame(maxWidth: .infinity)
                            .background(chosen ? Theme.card : .clear, in: .rect(cornerRadius: 14))
                            .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(chosen ? Theme.accent : .clear, lineWidth: 2) }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .help(outfit.title)
                    .accessibilityLabel(outfit.title)
                    .accessibilityAddTraits(chosen ? .isSelected : [])
                }
            }
            Text(wardrobe.picked.title).font(.system(size: 14, weight: .medium))
        }
    }
}

struct ModelChoice: View {
    @Environment(Store.self) private var store
    @State private var connecting: Provider?
    @State private var adding = false
    @State private var browsing = false
    let tour: Tour

    var body: some View {
        RowCard {
            ForEach(store.providers.filter { $0.ready || $0.custom }) { provider in
                MindRow(provider: provider, selected: chosen == provider.name) { choose(provider.name) }
            }
            SettingsRow(title: "Free models", detail: "Providers that cost nothing, some of them without an account") {
                Button("Browse") { browsing = true }.buttonStyle(PillButton())
            }
            SettingsRow(title: "An API key", detail: "Anthropic, OpenAI, Gemini, OpenRouter and others, or your own server") {
                Menu("Add") {
                    ForEach(store.providers.filter { !$0.ready && !$0.custom && !$0.extra }) { provider in
                        Button(provider.about) { connecting = provider }
                    }
                    Divider()
                    Button("Your Own Server…") { adding = true }
                }
                .menuStyle(.button)
                .buttonStyle(PillButton())
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .sheet(isPresented: $browsing) { FreeSheet { browsing = false } }
        .sheet(item: $connecting) { provider in
            KeyEditor(provider: provider) {
                connecting = nil
                if store.providers.first(where: { $0.name == provider.name })?.ready == true { choose(provider.name) }
            }
        }
        .sheet(isPresented: $adding) { CustomProviderEditor { adding = false } }
        .task(id: store.providers) {
            if store.fresh.model == nil, let first = store.providers.first(where: \.ready) { choose(first.name) }
        }
    }

    private var chosen: String? { store.fresh.model?.split(separator: "/").first.map(String.init) }

    private func choose(_ name: String) {
        guard chosen != name, let provider = store.providers.first(where: { $0.name == name }), provider.ready || provider.custom else { return }
        let listed = store.models.first { $0.provider == name }?.models.first
        guard let model = listed else {
            return store.tell("bax could not load the models of \(provider.custom ? provider.name : provider.about) yet. Try again in a moment.")
        }
        store.setModel("\(name)/\(model)", for: store.fresh)
        tour.cheer()
    }
}

struct MindRow: View {
    @Environment(Store.self) private var store
    @State private var picking = false
    let provider: Provider
    let selected: Bool
    let choose: () -> Void

    private var usable: Bool { provider.ready || provider.custom }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: choose) {
                HStack(spacing: 13) {
                    ChoiceMark(selected: selected).opacity(usable ? 1 : 0.4)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(provider.custom ? provider.name : provider.about).foregroundStyle(usable ? Theme.text : Theme.muted)
                        Text(detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(2)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(!usable)
            .accessibilityAddTraits(selected ? .isSelected : [])
            if selected {
                Button { picking = true } label: {
                    HStack(spacing: 6) {
                        Text(ModelName.short(store.fresh.model)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
                    }
                }
                .buttonStyle(PillButton())
                .accessibilityLabel("Model, \(ModelName.short(store.fresh.model))")
                .popover(isPresented: $picking, arrowEdge: .bottom) { ModelPicker(talk: store.fresh) { picking = false } }
            }
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 54)
    }

    private var detail: String {
        if provider.custom { return provider.url ?? "Your server" }
        return "Your API key is saved"
    }
}

struct ChoiceMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 17))
            .foregroundStyle(selected ? Theme.accent : Theme.faint)
            .frame(width: 20)
    }
}

struct DoorChoice: View {
    @Environment(Store.self) private var store
    let tour: Tour

    var body: some View {
        RowCard {
            ForEach(Mode.allCases) { mode in
                ModeRow(mode: mode, selected: store.hello?.mode == mode.rawValue) {
                    store.fresh.mode = mode
                    store.configure(["mode": mode.rawValue])
                    tour.cheer()
                }
            }
        }
    }
}

struct NotesChoice: View {
    @Environment(Store.self) private var store
    let tour: Tour

    var body: some View {
        let own = store.brain?.own != false
        RowCard {
            NotesRow(title: "A new notebook", detail: "Made for bax, in ~/.bax/brain", selected: own) {
                guard !own else { return }
                Task {
                    await store.connectBrain(nil)
                    tour.cheer()
                }
            }
            NotesRow(
                title: own ? "Notes you already have" : "Your notes",
                detail: own ? "An Obsidian vault or any folder of Markdown files" : store.brain?.shown ?? "", selected: !own
            ) {
                Task {
                    if await store.pickBrain() { tour.cheer() }
                }
            }
        }
    }
}

struct NotesRow: View {
    let title: String
    let detail: String
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 13) {
                ChoiceMark(selected: selected)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                    Text(detail).font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 58)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct PlacesChoice: View {
    @Environment(Store.self) private var store
    @State private var language = Dictation.language
    let tour: Tour

    var body: some View {
        RowCard {
            SettingsRow(title: "In the menu bar", detail: "I sleep up there and wake when something runs. Click me to see your sessions") {
                Toggle("In the menu bar", isOn: cheered(Bindable(store.perch).on)).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: "Over any app, with \(store.quick.shortcut.label)", detail: store.quick.problem ?? "Opens a small field for a quick question") {
                Toggle("Over any app", isOn: cheered(Bindable(store.quick).on)).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: "When you talk to me", detail: "The language you dictate in") {
                Picker("Language", selection: $language) {
                    Text("Polski").tag("pl-PL")
                    Text("English").tag("en-US")
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: language) { _, value in Dictation.language = value }
            }
        }
    }

    private func cheered(_ value: Binding<Bool>) -> Binding<Bool> {
        Binding {
            value.wrappedValue
        } set: { on in
            value.wrappedValue = on
            if on { tour.cheer() }
        }
    }
}

struct FirstTask: View {
    @Environment(Store.self) private var store
    let tour: Tour

    var body: some View {
        HStack(spacing: 12) {
            StartCard(symbol: "folder", title: "Explore a project", detail: "Pick a folder and I will explain what is in it") {
                guard store.chooseFolder() else { return }
                store.setChatMode(false)
                store.endTour(.home)
                store.fresh.draft = "What does this project do, and how is it built?"
            }
            StartCard(symbol: Making.design.symbol, title: "Design something", detail: "A screen, a page or a poster you can edit by hand") {
                store.setChatMode(true)
                store.endTour(.home)
                store.fresh.making = .design
            }
            StartCard(symbol: "bubble.left", title: "Just talk", detail: "Ask me anything, no folder needed") {
                store.setChatMode(true)
                store.endTour(.home)
            }
        }
    }
}

struct StartCard: View {
    @State private var hovering = false
    let symbol: String
    let title: String
    let detail: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                Image(systemName: symbol).font(.system(size: 17)).foregroundStyle(Theme.accent).frame(height: 22)
                Text(title).font(.system(size: 14, weight: .semibold)).padding(.top, 6)
                Text(detail)
                    .font(Theme.small)
                    .foregroundStyle(Theme.muted)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 132)
            .background(hovering ? Theme.hover : Theme.card, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}
