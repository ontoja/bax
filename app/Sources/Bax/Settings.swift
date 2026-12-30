import AppKit
import SwiftUI

struct SettingsGroup<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
            RowCard { content }.modifier(SettingsMark(title: title, radius: 16))
            if let note {
                Text(note).font(Theme.small).foregroundStyle(Theme.muted)
            }
        }
    }
}

struct RowCard<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { rows in
                ForEach(rows) { row in
                    if row.id != rows.first?.id {
                        Rectangle().fill(Theme.border).frame(height: 1).padding(.leading, 16)
                    }
                    row
                }
            }
        }
        .background(Theme.card, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border) }
    }
}

struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder let control: Control

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
            control
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .frame(minHeight: 52)
        .modifier(SettingsMark(title: title))
    }
}

struct GeneralSettings: View {
    @Environment(Store.self) private var store

    var body: some View {
        SettingsGroup(title: "New sessions start with", note: "Switch any time with ⇧Tab.") {
            ForEach(Mode.allCases) { mode in
                ModeRow(mode: mode, selected: store.hello?.mode == mode.rawValue) {
                    store.fresh.mode = mode
                    store.configure(["mode": mode.rawValue])
                }
            }
        }
        SettingsGroup(title: "Conversations") {
            SettingsRow(title: "Compact long conversations", detail: "Older messages are replaced with a summary") {
                Picker("Compact long conversations", selection: Binding(
                    get: { store.hello?.compactAt ?? 150_000 }, set: { store.configure(["compact_at": $0]) }
                )) {
                    ForEach(limits, id: \.self) { Text($0 == 0 ? "Never" : "At \($0.formatted()) tokens").tag($0) }
                }
                .labelsHidden()
                .fixedSize()
            }
            SettingsRow(title: "Suggest the next message", detail: "After a reply, press Tab to use it. Takes a little of your limits") {
                Toggle("Suggest the next message", isOn: Binding(get: { store.hello?.suggest ?? true }, set: { store.configure(["suggest": $0]) }))
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
        QuickSettings(quick: store.quick)
    }

    private var limits: [Int] {
        let usual = [0, 80_000, 150_000, 300_000, 600_000]
        let now = store.hello?.compactAt ?? 150_000
        return usual.contains(now) ? usual : (usual + [now]).sorted()
    }
}

struct SpeechSettings: View {
    @State private var language = Dictation.language

    var body: some View {
        SettingsGroup(title: "Dictation", note: "Speech is recognized on this Mac.") {
            SettingsRow(title: "Dictation language", detail: "What you speak when you press the microphone") {
                Picker("Dictation language", selection: $language) {
                    Text("Polski").tag("pl-PL")
                    Text("English").tag("en-US")
                }
                .labelsHidden()
                .fixedSize()
                .onChange(of: language) { _, value in Dictation.language = value }
            }
        }
        VoiceSettings()
    }
}

struct BrowserSettings: View {
    @Environment(Store.self) private var store
    @State private var clearing = false

    var body: some View {
        SettingsGroup(title: "Browser") {
            SettingsRow(title: "Browsing data", detail: "Sign-ins and cookies from the browser in bax, kept on this Mac") {
                Button("Clear") { clearing = true }
                    .buttonStyle(PillButton())
                    .confirmationDialog("Clear all browsing data?", isPresented: $clearing) {
                        Button("Clear", role: .destructive) {
                            Task {
                                await Browser.clearData()
                                store.tell("Browsing data cleared")
                            }
                        }
                    } message: {
                        Text("You will be signed out of every site in the browser in bax.")
                    }
            }
        }
    }
}

struct NotificationSettings: View {
    @Bindable var notifier: Notifier

    var body: some View {
        SettingsGroup(title: "Tell me", note: "Only when you are not looking at the session. Click one to open it.") {
            if notifier.blocked {
                SettingsRow(title: "Notifications are off for Bax", detail: "Allow them in System Settings to see them") {
                    Button("Open System Settings") { notifier.openSystemSettings() }.buttonStyle(PillButton())
                }
            }
            SettingsRow(title: "When bax finishes") {
                Toggle("When bax finishes", isOn: $notifier.onDone).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: "When bax needs your OK") {
                Toggle("When bax needs your OK", isOn: $notifier.onApproval).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: "Sound") {
                Toggle("Sound", isOn: $notifier.sound).labelsHidden().toggleStyle(.switch)
            }
        }
        .task { await notifier.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await notifier.refresh() }
        }
    }
}

struct LookCard: View {
    let look: Look
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 9) {
                ZStack {
                    LookPreview().environment(\.colorScheme, look == .dark ? .dark : .light)
                    if look == .system {
                        LookPreview()
                            .environment(\.colorScheme, .dark)
                            .mask { HStack(spacing: 0) { Color.clear; Color.black } }
                    }
                }
                .frame(height: 96)
                .clipShape(.rect(cornerRadius: 14))
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Theme.border) }
                .padding(3)
                .overlay {
                    RoundedRectangle(cornerRadius: 17).strokeBorder(selected ? Theme.accent : .clear, lineWidth: 2)
                }
                Text(look.title)
                    .font(.system(size: 13, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? Theme.text : Theme.muted)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(look.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct LookPreview: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let line = dark ? Color(white: 0.38) : Color(white: 0.78)
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach([26, 34, 22], id: \.self) { Capsule().fill(line).frame(width: $0, height: 4) }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(width: 54, alignment: .leading)
            .background(dark ? Color(white: 0.15) : Color(white: 0.955))
            VStack(alignment: .trailing, spacing: 8) {
                Capsule().fill(line).frame(width: 38, height: 10)
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(line).frame(height: 4)
                    Capsule().fill(line).frame(height: 4).padding(.trailing, 22)
                }
                Spacer(minLength: 0)
                RoundedRectangle(cornerRadius: 6)
                    .fill(dark ? Color(white: 0.19) : Color(white: 0.955))
                    .frame(height: 20)
                    .overlay(alignment: .trailing) {
                        Circle().fill(Theme.accent).frame(width: 10, height: 10).padding(.trailing, 6)
                    }
            }
            .padding(10)
            .frame(maxWidth: .infinity)
            .background(dark ? Color(white: 0.094) : .white)
        }
    }
}

struct ModeRow: View {
    let mode: Mode
    let selected: Bool
    let choose: () -> Void

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 13) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 14))
                    .foregroundStyle(selected ? Theme.accent : Theme.muted)
                    .frame(width: 20)
                VStack(alignment: .leading, spacing: 3) {
                    Text(mode.title)
                    Text(mode.about).font(Theme.small).foregroundStyle(Theme.muted)
                }
                Spacer(minLength: 0)
                Image(systemName: "checkmark")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Theme.accent)
                    .opacity(selected ? 1 : 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 54)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct HelperMenu: View {
    @Environment(Store.self) private var store

    var body: some View {
        let chosen = store.hello?.helper ?? "auto"
        Menu {
            choice("auto", chosen)
            choice("same", chosen)
            Divider()
            ForEach(store.models.filter { !$0.models.isEmpty }) { list in
                Menu(list.provider) {
                    ForEach(list.models.prefix(60), id: \.self) { choice("\(list.provider)/\($0)", chosen) }
                }
            }
        } label: {
            HStack(spacing: 6) {
                Text(title(chosen)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
            }
        }
        .menuStyle(.button)
        .buttonStyle(PillButton())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Model for helpers that explore")
    }

    private func choice(_ name: String, _ chosen: String) -> some View {
        Button { store.configure(["helper": name]) } label: {
            if name == chosen { Label(title(name), systemImage: "checkmark") } else { Text(title(name)) }
            if name == "auto" { Text("Sonnet for Claude, otherwise the same model") }
        }
    }

    private func title(_ name: String) -> String {
        switch name {
        case "auto": "Automatic"
        case "same": "Same as the conversation"
        default: ModelName.short(name)
        }
    }
}

struct ModelSettings: View {
    @Environment(Store.self) private var store
    @State private var connecting: Provider?
    @State private var adding = false

    private var free: Int { store.providers.count { $0.extra && $0.ready } }

    var body: some View {
        DefaultModel()
        SettingsShelf(title: "API keys", note: "Keys are stored in the macOS keychain and shared with bax in the terminal.") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 2), spacing: 12) {
                ForEach(store.providers.filter { !$0.custom && !$0.extra }) { provider in
                    KeyCard(provider: provider) { connecting = provider }
                }
            }
        }
        SettingsGroup(title: "More models") {
            SettingsRow(title: "Free models", detail: free == 0 ? "Providers that cost nothing, some of them without an account" : "\(free) added") {
                Button("Show") { store.settingsTab = .free }.buttonStyle(PillButton())
            }
            SettingsRow(title: "Helpers that explore", detail: "In Deep research and Haunt they read files and the web. The rest uses the model of the conversation.") {
                HelperMenu()
            }
        }
        SettingsGroup(title: "Your servers", note: "Any server with an OpenAI-style API works, such as Ollama or LM Studio.") {
            ForEach(store.providers.filter(\.custom)) { OwnServerRow(provider: $0) }
            SettingsRow(title: "Add a server") {
                Button("Add") { adding = true }.buttonStyle(PillButton())
            }
        }
        .sheet(item: $connecting) { provider in
            KeyEditor(provider: provider) { connecting = nil }
        }
        .sheet(isPresented: $adding) {
            CustomProviderEditor { adding = false }
        }
    }
}

struct SettingsShelf<Content: View>: View {
    let title: String
    var note: String?
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
            content.modifier(SettingsMark(title: title, radius: 16))
            if let note { Text(note).font(Theme.small).foregroundStyle(Theme.muted) }
        }
    }
}

struct DefaultModel: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var choosing = false
    @State private var near = false

    var body: some View {
        let model = store.fresh.model
        HStack(spacing: 22) {
            PropView(prop: .computer(ready: model != nil), pixel: 3.5, moves: near && !still)
            VStack(alignment: .leading, spacing: 4) {
                Text("New sessions use").foregroundStyle(Theme.muted)
                Text(ModelName.short(model)).font(.system(size: 26, weight: .semibold, design: .rounded)).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
            }
            Spacer(minLength: 0)
            Button(model == nil ? "Choose" : "Change") { choosing = true }
                .buttonStyle(PillButton(prominent: true))
                .popover(isPresented: $choosing, arrowEdge: .bottom) {
                    ModelPicker(talk: store.fresh) { choosing = false }
                }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 18)
        .background(Theme.card, in: .rect(cornerRadius: 20))
        .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(Theme.border) }
        .onHover { near = $0 }
        .modifier(SettingsMark(title: "Model for new sessions", radius: 20))
    }
}

struct KeyCard: View {
    @State private var removing = false
    let provider: Provider
    let connect: () -> Void

    var body: some View {
        HStack(spacing: 14) {
            SwiftUI.Canvas { context, _ in
                let color = provider.ready ? Tint.of(provider.name) : Theme.track
                context.sprite(SettingsArt.key, at: .zero, pixel: 2, colors: ["c": color, "o": provider.ready ? Theme.ghostLine : Theme.faint])
            }
            .frame(width: 30, height: 12)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(provider.about).lineLimit(1)
                Text(provider.ready ? "Connected" : "No key yet").font(Theme.small).foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            if provider.saved {
                Button("Remove") { removing = true }.buttonStyle(PillButton()).modifier(ProviderRemoval(provider: provider, asking: $removing))
            } else if !provider.ready {
                Button("Add key", action: connect).buttonStyle(PillButton())
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 12)
        .frame(height: 62)
        .background(Theme.card, in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border) }
        .help(provider.url ?? "")
    }
}

struct OwnServerRow: View {
    @State private var removing = false
    let provider: Provider

    var body: some View {
        SettingsRow(title: provider.name, detail: provider.url) {
            Button("Remove") { removing = true }.buttonStyle(PillButton()).modifier(ProviderRemoval(provider: provider, asking: $removing))
        }
    }
}

struct ProviderRemoval: ViewModifier {
    @Environment(Store.self) private var store
    let provider: Provider
    @Binding var asking: Bool

    func body(content: Content) -> some View {
        content.confirmationDialog(provider.custom ? "Remove \(provider.name)?" : "Remove the \(provider.about) key?", isPresented: $asking) {
            Button("Remove", role: .destructive, action: remove)
        } message: {
            Text(provider.custom ? "You can add it again later." : "The key is deleted from the macOS keychain, also for bax in the terminal.")
        }
    }

    private func remove() {
        let method = provider.custom ? "provider_remove" : "logout"
        let params = [provider.custom ? "name" : "provider": provider.name]
        Task { await store.attempt { try await store.changeProvider(method, params) } }
    }
}

struct BrainSettings: View {
    @Environment(Store.self) private var store

    var body: some View {
        content.task(id: store.brain) {
            await store.refreshGraph()
            await store.graph.preview()
        }
    }

    @ViewBuilder private var content: some View {
        SettingsGroup(title: "Notes", note: "bax searches these notes and saves decisions and fixes here.") {
            SettingsRow(title: store.brain?.own == false ? "Connected folder" : "Built-in brain", detail: store.brain?.shown) {
                BrainMenu()
            }
            SettingsRow(title: "Saved notes", detail: store.brain.map { $0.notes.count == 1 ? "1 note" : "\($0.notes.count.formatted()) notes" }) {
                Button("Open notes") { store.go(.brain) }.buttonStyle(PillButton())
            }
        }
        if store.graph.data?.nodes.isEmpty == false {
            VStack(alignment: .leading, spacing: 12) {
                Text("Graph layout")
                    .font(.system(size: 15, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 14), count: 3), spacing: 16) {
                    ForEach(GraphLayout.allCases) { GraphLayoutCard(graph: store.graph, layout: $0) }
                }
                .modifier(SettingsMark(title: "Graph layout", radius: 16))
            }
        }
        if let excluded = store.brain?.excluded, !excluded.isEmpty {
            SettingsGroup(title: "Private folders", note: "bax never opens, lists or searches these folders.") {
                ForEach(excluded, id: \.self) { folder in
                    HStack(spacing: 12) {
                        Image(systemName: "lock").foregroundStyle(Theme.muted).frame(width: 20)
                        Text(folder)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 46)
                }
            }
        }
    }
}

struct AboutSettings: View {
    @Environment(Store.self) private var store

    private let shortcuts = [
        ("New session", "⌘N"), ("Search", "⌘K"), ("Switch permission mode", "⇧Tab"),
        ("New line in a message", "⇧Return"), ("Stop bax", "Esc"),
        ("Show or hide the sidebar", "⌃⌘S"), ("Show or hide the panel", "⌥⌘P"),
    ]

    var body: some View {
        HStack(spacing: 20) {
            GhostPerch(pixel: 4, pointer: nil, draft: "").padding(.top, 14)
            VStack(alignment: .leading, spacing: 4) {
                Text("bax").font(.system(size: 28, weight: .semibold, design: .rounded)).tracking(-0.4)
                Text("Version \(store.hello?.version ?? "")").foregroundStyle(Theme.muted)
            }
            Spacer(minLength: 0)
            Button("Show the introduction") { store.startTour() }.buttonStyle(PillButton())
        }
        SettingsGroup(title: "Shortcuts") {
            ForEach(shortcuts, id: \.0) { name, keys in
                HStack {
                    Text(name)
                    Spacer()
                    Text(keys).foregroundStyle(Theme.muted)
                }
                .padding(.horizontal, 16)
                .frame(height: 42)
            }
        }
        SettingsGroup(title: "Data", note: "Conversations and settings are shared with bax in the terminal.") {
            SettingsRow(title: "Data folder", detail: (store.hello?.home ?? "").replacing(NSHomeDirectory(), with: "~")) {
                Button("Show in Finder") {
                    if let home = store.hello?.home {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: home)])
                    }
                }
                .buttonStyle(PillButton())
            }
        }
    }
}

struct SheetField<Field: View>: View {
    let title: String
    @ViewBuilder let field: Field

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title).font(Theme.small).foregroundStyle(Theme.muted)
            field
                .textFieldStyle(.plain)
                .labelsHidden()
                .padding(.horizontal, 13)
                .frame(height: 38)
                .background(Theme.code, in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.border) }
        }
    }
}

struct SheetTitle: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.system(size: 22, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

struct KeyEditor: View {
    @Environment(Store.self) private var store
    @State private var key = ""
    @State private var account = ""
    @State private var problem: String?
    let provider: Provider
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                SheetTitle(title: "Connect \(provider.about)", detail: advice)
                if provider.free?.account == true {
                    SheetField(title: "Account ID") {
                        TextField("Account ID", text: $account, prompt: Text("Shown on your account page"))
                    }
                }
                SheetField(title: "API key") {
                    SecureField("API key", text: $key, prompt: Text("Paste your key"))
                }
                if let signup = provider.signup, let url = URL(string: signup) {
                    Link(destination: url) {
                        HStack(spacing: 5) {
                            Text("Get a key at \(url.host() ?? signup)")
                            Image(systemName: "arrow.up.right").font(.system(size: 9.5, weight: .semibold))
                        }
                        .font(Theme.small)
                        .foregroundStyle(Theme.accent)
                    }
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            SheetFooter(problem: problem, confirm: "Save key", close: close) {
                do {
                    var params = ["provider": provider.name, "key": key]
                    if provider.free?.account == true { params["account"] = account }
                    try await store.changeProvider("login", params)
                    close()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
        .font(Theme.body)
        .frame(width: 440)
        .background(Theme.main)
    }

    private var advice: String {
        let safe = "The key is saved in the macOS keychain, never in a file."
        guard let free = provider.free else { return safe }
        let step = switch free.need {
        case "phone": "Sign up with a phone number and create a key. "
        case "card": "Sign up, add a card and create a key. "
        default: "Sign up and create a key. "
        }
        return step + safe
    }
}

struct CustomProviderEditor: View {
    @Environment(Store.self) private var store
    @State private var name = ""
    @State private var url = ""
    @State private var problem: String?
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                SheetTitle(title: "Add a server", detail: "Its models show up in the model list.")
                SheetField(title: "Name") { TextField("Name", text: $name, prompt: Text("ollama")) }
                SheetField(title: "Address") {
                    TextField("Address", text: $url, prompt: Text("http://localhost:11434/v1"))
                }
            }
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
            SheetFooter(problem: problem, confirm: "Add server", close: close) {
                do {
                    try await store.changeProvider("provider_add", ["name": name, "url": url])
                    close()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
        .font(Theme.body)
        .frame(width: 440)
        .background(Theme.main)
    }
}
