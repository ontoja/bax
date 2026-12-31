import SwiftUI

struct ServersPage: View {
    @Environment(Store.self) private var store
    @State private var adding = false
    @State private var setup: Setup?
    @State private var query = ""

    struct Setup: Identifiable {
        let connector: Connector
        let needs: String
        var id: String { connector.id }
    }

    var body: some View {
        VStack(spacing: 0) {
            Header {
                Text("MCP servers")
            } trailing: {
                Button("Add your own") { adding = true }.buttonStyle(PillButton())
            }
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Plug in your apps").font(.system(size: 32, weight: .semibold)).accessibilityAddTraits(.isHeader)
                        Text("bax can use them in any chat, with any model.")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.muted)
                    }
                    if !store.connectors.list.isEmpty {
                        ServersHero(plugs: plugs, offers: offers, connect: connect)
                    }
                    if !store.servers.isEmpty {
                        SettingsGroup(title: "Connected", note: store.servers.contains(where: \.enabled) ? "New messages can use these tools." : "Turn one on to use its tools.") {
                            ForEach(store.servers) { server in
                                ServerRow(server: server, connector: connector(of: server)) { connect(server.name) }
                            }
                        }
                    }
                    search
                    if ready.isEmpty {
                        Text(query.isEmpty ? "Every service is connected" : "No service matches")
                            .foregroundStyle(Theme.muted)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 20)
                    }
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 14) {
                            RuledTitle(title: group.id)
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 280), spacing: 14)], spacing: 14) {
                                ForEach(group.items) { item in ConnectorCard(connector: item) { connect(item.id) } }
                            }
                        }
                    }
                }
                .frame(maxWidth: 940, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .font(Theme.body)
        .task {
            await store.loadConnectors()
            await store.refreshServers()
            await store.checkServers()
            await store.watchStudio()
        }
        .sheet(isPresented: $adding) {
            ServerEditor {
                adding = false
                Task { await store.checkServers() }
            }
        }
        .sheet(item: $setup) { item in
            if item.needs == "google" {
                GoogleSetup(connector: item.connector) { setup = nil }
            } else {
                TokenSetup(connector: item.connector) { setup = nil }
            }
        }
    }

    private var search: some View {
        SearchField(prompt: "Search services", text: $query)
    }

    private var plugs: [Plug] {
        store.servers.map { server in
            let status = store.serverStatus[server.name]
            let state: Plug.State = if !server.enabled { .asleep }
                else if status?.error != nil { .trouble }
                else if status?.tools != nil { .ready }
                else { .checking }
            return Plug(id: server.name, title: server.isStudio ? "Roblox Studio" : connector(of: server)?.title ?? server.name, state: state)
        }
    }

    private var offers: [Plug] {
        ["gmail", "google-calendar", "github", "notion", "google-drive", "linear", "canva", "todoist", "supabase", "dropbox"].compactMap { id in
            guard !store.servers.contains(where: { $0.name == id }), let item = store.connectors.list.first(where: { $0.id == id }) else { return nil }
            return Plug(id: id, title: item.title, state: store.signingIn.contains(id) ? .waiting : .free)
        }
    }

    private var ready: [Connector] {
        store.connectors.list.filter { item in
            !store.servers.contains { $0.name == item.id }
                && (query.isEmpty || "\(item.title) \(item.about) \(item.group)".localizedStandardContains(query))
        }
    }

    private var groups: [ServiceGroup] {
        var found: [ServiceGroup] = []
        for item in ready {
            if found.last?.id == item.group {
                found[found.count - 1].items.append(item)
            } else {
                found.append(ServiceGroup(id: item.group, items: [item]))
            }
        }
        return found
    }

    private func connector(of server: McpServer) -> Connector? {
        store.connectors.list.first { $0.id == server.name && $0.url == server.target }
    }

    private func connect(_ name: String) {
        Task {
            await store.attempt {
                do {
                    if let needs = try await store.connect(name), let item = store.connectors.list.first(where: { $0.id == name }) {
                        setup = Setup(connector: item, needs: needs)
                    }
                } catch where error.localizedDescription.contains("cancelled") {
                }
            }
        }
    }
}

struct ServiceGroup: Identifiable {
    let id: String
    var items: [Connector]
}

struct RuledTitle: View {
    let title: String

    var body: some View {
        HStack(spacing: 14) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.muted)
                .fixedSize()
                .accessibilityAddTraits(.isHeader)
            Rectangle().fill(Theme.border).frame(height: 1)
        }
    }
}

struct ConnectorCard: View {
    @Environment(Store.self) private var store
    @State private var hovering = false
    let connector: Connector
    let connect: () -> Void

    var body: some View {
        let waiting = store.signingIn.contains(connector.id)
        HStack(spacing: 12) {
            PlugIcon(id: connector.id, title: connector.title, near: hovering, waiting: waiting)
            VStack(alignment: .leading, spacing: 3) {
                Text(connector.title).font(.system(size: 14, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.85)
                Text(waiting ? "Finish in your browser" : connector.about)
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.muted)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if waiting {
                IconButton(symbol: "xmark", help: "Cancel", size: 11) { store.cancelConnect(connector.id) }
            } else {
                Button("Connect", action: connect)
                    .buttonStyle(PillButton(prominent: hovering))
                    .accessibilityLabel("Connect \(connector.title)")
            }
        }
        .padding(16)
        .frame(maxHeight: .infinity)
        .background(hovering ? Theme.raised : Theme.card, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
        .contentShape(.rect(cornerRadius: 18))
        .onHover { hovering = $0 }
        .contextMenu {
            if connector.url.contains(".googleapis.com") {
                Button("Remove Google setup") { store.forgetGoogle() }
            }
        }
    }
}

struct ServerRow: View {
    @Environment(Store.self) private var store
    @State private var removing = false
    let server: McpServer
    let connector: Connector?
    let signIn: () -> Void

    var body: some View {
        let status = store.serverStatus[server.name]
        let auto = server.auto == true
        let title = server.isStudio ? "Roblox Studio" : connector?.title ?? server.name
        HStack(spacing: 12) {
            ServiceIcon(id: server.isStudio ? "roblox-studio" : connector?.id ?? "", title: title)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                detail(status)
            }
            Spacer(minLength: 8)
            if store.signingIn.contains(server.name) {
                Spinner()
                IconButton(symbol: "xmark", help: "Cancel", size: 11) { store.cancelConnect(server.name) }
            } else if server.enabled, status?.signIn == true {
                Button("Sign in", action: signIn).buttonStyle(PillButton(prominent: true))
            }
            Toggle("Use \(title)", isOn: Binding(get: { server.enabled }, set: { on in
                change("mcp_toggle", ["name": server.name, "enabled": on])
            }))
            .labelsHidden()
            .toggleStyle(.switch)
            .controlSize(.small)
            if !auto {
                IconButton(symbol: "trash", help: "Remove \(title)", size: 12) { removing = true }
                    .confirmationDialog("Remove \(title)?", isPresented: $removing) {
                        Button("Remove", role: .destructive) { change("mcp_remove", ["name": server.name]) }
                    } message: {
                        Text(server.auth == nil ? "bax stops using this server." : "bax signs out and stops using this service.")
                    }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    @ViewBuilder private func detail(_ status: McpStatus?) -> some View {
        Group {
            if store.signingIn.contains(server.name) {
                Text("Finish in your browser").foregroundStyle(Theme.muted)
            } else if !server.enabled {
                Text("Off").foregroundStyle(Theme.muted)
            } else if let error = status?.error {
                Text(error).foregroundStyle(status?.signIn == true ? Theme.muted : Theme.removed).lineLimit(2).help(error)
            } else if let open = status?.open {
                Text(open.isEmpty ? "Ready. Open a place in Roblox Studio" : "Connected to \(open.formatted(.list(type: .and)))").foregroundStyle(Theme.muted).lineLimit(1)
            } else if let tools = status?.tools {
                Text("^[\(tools) tool](inflect: true)").foregroundStyle(Theme.muted)
            } else if store.checkingServers {
                Text("Checking…").foregroundStyle(Theme.muted)
            } else {
                Text(server.target).foregroundStyle(Theme.muted).lineLimit(1)
            }
        }
        .font(Theme.small)
    }

    private func change(_ method: String, _ params: [String: Any]) {
        Task {
            await store.attempt { try await store.changeServer(method, params) }
            await store.checkServers()
        }
    }
}

struct TokenSetup: View {
    @Environment(Store.self) private var store
    @Environment(\.openURL) private var openURL
    @State private var token = ""
    @State private var problem: String?
    let connector: Connector
    let close: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                Text("Connect \(connector.title)")
                    .font(.system(size: 24, weight: .semibold))
                    .accessibilityAddTraits(.isHeader)
                Text("Sign in with gh auth login in the terminal and connect again, or paste an access token. bax keeps it in the macOS keychain.")
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {
                    SecureField("Access token", text: $token).textFieldStyle(.roundedBorder)
                    Button("Create token") {
                        if let url = URL(string: "https://github.com/settings/personal-access-tokens/new") { openURL(url) }
                    }
                    .buttonStyle(PillButton())
                }
            }
            .padding(24)
            SheetFooter(problem: problem, confirm: "Connect", close: close) {
                do {
                    _ = try await store.connect(connector.id, ["token": token])
                    close()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
        .font(Theme.body)
        .frame(width: 480)
    }
}

struct ServerEditor: View {
    @Environment(Store.self) private var store
    @State private var name = ""
    @State private var target = ""
    @State private var problem: String?
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            SheetTitle(title: "Add your own server", detail: "Any MCP server works, on this Mac or on the web.")
                .padding(.horizontal, 24)
                .padding(.top, 22)
            Form {
                Section {
                    TextField("Name", text: $name, prompt: Text("playwright"))
                    TextField("Command or address", text: $target, prompt: Text("npx @playwright/mcp or https://…"))
                } footer: {
                    Text("A command runs on this Mac with your permissions, so add only servers you trust. Headers and variables can be set in ~/.bax/config.toml.")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)
            SheetFooter(problem: problem, confirm: "Add server", close: close) {
                do {
                    try await store.changeServer("mcp_add", ["name": name, "target": target])
                    close()
                } catch {
                    problem = error.localizedDescription
                }
            }
        }
        .frame(width: 500, height: 330)
    }
}
