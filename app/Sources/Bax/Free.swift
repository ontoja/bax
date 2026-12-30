import SwiftUI

extension FreeGroup {
    var title: String {
        switch self {
        case .open: "No account needed"
        case .plan: "Free plans"
        case .local: "On this Mac"
        case .credit: "Free credit to start"
        case .small: "Small gateways"
        }
    }

    var note: String {
        switch self {
        case .open: "Turn one on and it works. Limits count for your internet address."
        case .plan: "Create a key once and use it every day within the limits. Many of these use what you send to train their models."
        case .local: "Free, private and without limits. The other apps in this list have to be running."
        case .credit: "These stop when the credit is used up or runs out of time."
        case .small: "Little-known companies that pass your messages on to other providers. They can read all of it, so keep private code and passwords away from them."
        }
    }
}

struct FreeSettings: View {
    @Environment(Store.self) private var store
    @State private var query = ""
    @State private var opened: Set<FreeGroup> = []
    @State private var connecting: Provider?
    @State private var asking: FreeAsk?
    @State private var showing = !UserDefaults.standard.bool(forKey: "freeSeen")
    @State private var arrived = UserDefaults.standard.bool(forKey: "freeSeen")
    @Environment(\.accessibilityReduceMotion) private var still

    private let preview = 6

    var body: some View {
        let found = store.providers.filter { matches($0) }
        VStack(alignment: .leading, spacing: 30) {
            if showing { FreeShow() }
            VStack(alignment: .leading, spacing: 14) {
                Text("Limits were checked in December 2026 and can change.")
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 9) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                    TextField("Search providers", text: $query).textFieldStyle(.plain)
                }
                .padding(.horizontal, 14)
                .frame(height: 38)
                .background(Theme.code, in: .capsule)
            }
            .modifier(Arrival(shown: arrived, order: 0))
            ForEach(FreeGroup.allCases) { group in
                let all = found.filter { $0.free?.group == group }
                if !all.isEmpty {
                    let short = query.isEmpty && !opened.contains(group) && all.count > preview + 1
                    let shown = short ? all.enumerated().filter { $0.offset < preview || $0.element.ready }.map(\.element) : all
                    SettingsGroup(title: group.title, note: group.note) {
                        if group == .local, query.isEmpty {
                            SettingsRow(title: "Model library", detail: "Download open models and run them right in Bax, with no other app") {
                                Button("Open") { store.go(.shelf) }.buttonStyle(PillButton(prominent: true))
                            }
                        }
                        ForEach(shown) { provider in
                            FreeRow(provider: provider, ask: ask) { connecting = provider }
                        }
                        if shown.count < all.count {
                            Button { withAnimation(.snappy(duration: 0.25)) { _ = opened.insert(group) } } label: {
                                Text("Show all \(all.count)")
                                    .foregroundStyle(Theme.muted)
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .modifier(Arrival(shown: arrived, order: 1 + (FreeGroup.allCases.firstIndex(of: group) ?? 0)))
                }
            }
            if found.isEmpty {
                Text("No provider matches “\(query)”").foregroundStyle(Theme.muted)
            }
        }
        .sheet(item: $connecting) { provider in
            KeyEditor(provider: provider) { connecting = nil }
        }
        .modifier(FreeNoticeSheet(ask: $asking))
        .task {
            guard !arrived else { return }
            if !still { try? await Task.sleep(for: .seconds(FreeShow.reveal)) }
            guard !Task.isCancelled else { return }
            arrived = true
            UserDefaults.standard.set(true, forKey: "freeSeen")
        }
    }

    private func ask(_ provider: Provider, _ action: @escaping () -> Void) {
        if FreeAsk.needed(for: provider) { asking = FreeAsk(provider: provider, action: action) } else { action() }
    }

    private func matches(_ provider: Provider) -> Bool {
        guard let free = provider.free else { return false }
        let text = "\(provider.name) \(free.title) \(free.limit) \(free.group.title)"
        return query.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }
}

struct Arrival: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var still
    let shown: Bool
    let order: Int

    func body(content: Content) -> some View {
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : 46)
            .allowsHitTesting(shown)
            .animation(still ? nil : .bouncy(duration: 0.6, extraBounce: 0.08).delay(Double(order) * 0.13), value: shown)
    }
}

struct FreeRow: View {
    @Environment(Store.self) private var store
    @State private var removing = false
    @State private var working = false
    let provider: Provider
    let ask: (Provider, @escaping () -> Void) -> Void
    let connect: () -> Void

    var body: some View {
        SettingsRow(title: provider.free?.title ?? provider.name, detail: detail) {
            HStack(spacing: 8) {
                if provider.ready { FreeModels(provider: provider, ask: ask) }
                if provider.free?.keyless == true, !provider.saved {
                    if provider.free?.group == .local, !provider.ready, let page = provider.signup.flatMap(URL.init) {
                        Link("Get it", destination: page).buttonStyle(PillButton())
                    }
                    Toggle(provider.free?.title ?? provider.name, isOn: Binding(get: { provider.ready }, set: turn))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(working)
                } else if provider.saved {
                    Button("Remove") { removing = true }
                        .buttonStyle(PillButton())
                        .confirmationDialog("Remove the \(provider.about) key?", isPresented: $removing) {
                            Button("Remove", role: .destructive) { change("logout", "provider") }
                        } message: {
                            Text("The key is deleted from the macOS keychain, also for bax in the terminal.")
                        }
                } else if !provider.ready {
                    Button("Set up") { ask(provider, connect) }.buttonStyle(PillButton())
                }
            }
            .fixedSize()
        }
    }

    private var detail: String? {
        guard let free = provider.free else { return nil }
        let need: String? = switch free.need {
        case "phone": "Needs a phone number"
        case "card": "Needs a card"
        default: nil
        }
        return [free.limit, need].compactMap(\.self).joined(separator: ". ")
    }

    private func turn(_ on: Bool) {
        if on { ask(provider) { change("free_on", "name") } } else { change(provider.custom ? "provider_remove" : "free_off", "name") }
    }

    private func change(_ method: String, _ field: String) {
        working = true
        Task {
            await store.attempt { try await store.changeProvider(method, [field: provider.name]) }
            working = false
        }
    }
}

struct FreeModels: View {
    @Environment(Store.self) private var store
    let provider: Provider
    let ask: (Provider, @escaping () -> Void) -> Void

    var body: some View {
        let list = store.models.first { $0.provider == provider.name }
        Menu(current ? "In use" : "Use") {
            if let list, !list.models.isEmpty {
                Section("Model for new sessions") {
                    ForEach(list.models.prefix(40), id: \.self) { model in
                        let full = "\(provider.name)/\(model)"
                        Toggle(ModelName.short(full), isOn: Binding(get: { store.fresh.model == full }, set: { _ in ask(provider) { use(full) } }))
                    }
                }
            } else {
                Text(list?.error ?? (store.loadingModels ? "Loading models…" : "No models found"))
            }
        }
        .menuStyle(.button)
        .buttonStyle(PillButton())
        .menuIndicator(.hidden)
    }

    private var current: Bool { store.fresh.model?.hasPrefix("\(provider.name)/") == true }

    private func use(_ model: String) {
        store.setModel(model, for: store.fresh)
        store.tell("New sessions use \(ModelName.short(model)).")
    }
}

struct FreeSheet: View {
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Free models").font(.system(size: 26, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                    FreeSettings()
                }
                .padding(24)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done", action: close).buttonStyle(PillButton(prominent: true)).keyboardShortcut(.defaultAction)
            }
            .padding(16)
        }
        .font(Theme.body)
        .frame(width: 600, height: 540)
        .background(Theme.main)
    }
}
