import Foundation

nonisolated struct DiffLine: Decodable, Equatable, Sendable {
    let k: String
    let n: Int?
    let t: String
}

nonisolated struct Entry: Decodable, Equatable, Sendable {
    let kind: String
    var text: String?
    var name: String?
    var summary: String?
    var ok: Bool?
    var note: String?
    var lines: [DiffLine]?
    var more: Int?
    var output: String?
    var depth: Int?
    var image: String?
    var images: [String]?
    var peer: Peer?
    var members: [HelperEntry]?
    var artifact: String?
    var at: Int?
}

nonisolated struct HelperEntry: Decodable, Equatable, Sendable {
    let name: String
    let job: String
    var model: String?
    var ok: Bool?
    var text: String?
}

nonisolated struct Peer: Decodable, Equatable, Identifiable, Sendable {
    var id: String
    let title: String
    var group: Bool?
}

nonisolated struct FileChange: Decodable, Equatable, Identifiable, Sendable {
    let path: String
    let name: String
    let added: Int
    let removed: Int
    let created: Bool
    let gone: Bool
    var lines: [DiffLine]?
    var more: Int?
    var id: String { path }
}

nonisolated struct Event: Decodable, Sendable {
    let event: String
    let session: String
    var text: String?
    var name: String?
    var summary: String?
    var target: String?
    var count: Int?
    var lines: [DiffLine]?
    var item: Entry?
    var files: [FileChange]?
    var approval: Int?
    var title: String?
    var always: String?
    var mode: String?
    var input: Int?
    var stopped: Bool?
    var error: String?
    var to: String?
    var ask: Int?
    var action: BrowserAction?
    var peer: Peer?
    var state: String?
    var cwd: String?
    var chat: Bool?
    var model: String?
    var items: [Entry]?
    var images: [String]?
    var crew: String?
    var at: Int?
    var ok: Bool?
    var members: [HelperEntry]?
    var received: Int64?
    var total: Int64?
    var rate: Double?
    var spent: Double?
    var budget: Double?
    var stop: Bool?
    var file: String?
    var git: String?
    var keys: [KeyWish]?
}

nonisolated struct Provider: Decodable, Equatable, Identifiable, Sendable {
    let name: String
    let about: String
    let signup: String?
    let url: String?
    let custom: Bool
    let ready: Bool
    let saved: Bool
    let extra: Bool
    let free: FreeOffer?
    var id: String { name }
}

nonisolated enum FreeGroup: String, Decodable, CaseIterable, Identifiable, Sendable {
    case open, plan, local, credit, small
    var id: String { rawValue }
}

nonisolated struct FreeOffer: Decodable, Equatable, Sendable {
    let group: FreeGroup
    let limit: String
    let need: String?
    let title: String
    let keyless: Bool
    let chat: Bool
    let account: Bool
}

nonisolated struct KnownApp: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let name: String
}

nonisolated struct Hello: Decodable, Sendable {
    let version: String
    let home: String
    let model: String?
    let effort: String
    let helper: String
    let web: Bool
    let mode: String
    let compactAt: Int
    let suggest: Bool
    let budget: Double
    let budgetStop: Bool
    let computer: String
    let computerApps: [KnownApp]
    let providers: [Provider]
}

nonisolated struct Summary: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    var title: String
    let cwd: String
    let folder: String
    let updated: Int
    let chat: Bool
    let model: String
    let members: [String]
    var archived: Bool
    var project: String?
    var root: String?
    var base: String { root ?? cwd }
}

nonisolated struct Gathered: Decodable, Sendable {
    let session: String
    let members: [Peer]
}

nonisolated struct History: Decodable, Sendable {
    let id: String
    let title: String
    let cwd: String
    let model: String
    let chat: Bool
    let updated: Int
    let items: [Entry]
    let members: [Peer]
    let used: Int?
    let guess: Bool?
    let changed: [FileChange]?
}

nonisolated struct Started: Decodable, Sendable {
    let session: String
    let cwd: String
    var images: [String]?
}

nonisolated struct ModelList: Decodable, Equatable, Identifiable, Sendable {
    let provider: String
    let models: [String]
    let error: String?
    var id: String { provider }
}

nonisolated struct Place: Decodable, Equatable, Sendable {
    let cwd: String
    let folder: String
    let exists: Bool
    let branch: String?
    let dirty: Int
    let instructions: [String]
}

nonisolated struct Note: Decodable, Equatable, Identifiable, Sendable {
    let path: String
    let title: String
    let folder: String
    let updated: Int
    var id: String { path }
}

nonisolated struct BrainInfo: Decodable, Equatable, Sendable {
    let root: String
    let shown: String
    let own: Bool
    let excluded: [String]
    let notes: [Note]
}

nonisolated struct NoteText: Decodable, Equatable, Sendable {
    let path: String
    let file: String
    let text: String
}

nonisolated struct CustomCommand: Decodable, Equatable, Identifiable, Sendable {
    let name: String
    let about: String
    let body: String
    let path: String
    var id: String { path }
}

nonisolated struct McpServer: Decodable, Equatable, Identifiable, Sendable {
    let name: String
    let target: String
    let enabled: Bool
    let auth: String?
    let auto: Bool?
    var id: String { name }
    var isStudio: Bool { auto == true || name == "roblox-studio" }
}

nonisolated struct Connector: Decodable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let about: String
    let url: String
    let group: String
}

nonisolated struct ConnectorList: Decodable, Equatable, Sendable {
    let list: [Connector]
}

nonisolated struct ConnectResult: Decodable, Sendable {
    let needs: String?
}

nonisolated struct McpStatus: Decodable, Equatable, Sendable {
    let name: String
    let tools: Int?
    let error: String?
    let signIn: Bool?
    let open: [String]?
}

nonisolated struct Found: Decodable, Sendable {
    struct Session: Decodable, Sendable {
        let id: String
        let snippet: String
    }
    struct Note: Decodable, Sendable {
        let path: String
        let heading: String
        let snippet: String
    }
    let sessions: [Session]
    let notes: [Note]
}

nonisolated struct Moved: Decodable, Sendable {
    struct Tree: Decodable, Sendable {
        let root: String
        let path: String
        let branch: String
    }

    let path: String
    let pictures: [String]
    var worktree: Tree?
    var free: Bool?
}

enum Mode: String, CaseIterable, Identifiable {
    case ask, edits, plan, auto

    var id: String { rawValue }

    var title: String {
        switch self {
        case .ask: "Knock first"
        case .edits: "Take the pen"
        case .plan: "Just looking"
        case .auto: "No brakes"
        }
    }

    var about: String {
        switch self {
        case .ask: "Asks before every change and command"
        case .edits: "Edits files freely, asks before commands"
        case .plan: "Reads and plans, changes nothing"
        case .auto: "Never asks, does everything on its own"
        }
    }

    var symbol: String {
        switch self {
        case .ask: "hand.raised"
        case .edits: "pencil"
        case .plan: "eye"
        case .auto: "bolt"
        }
    }

    var next: Mode {
        let all = Mode.allCases
        return all[((all.firstIndex(of: self) ?? 0) + 1) % all.count]
    }
}

enum Effort: String, CaseIterable, Identifiable {
    case auto, low, medium, high, xhigh, max

    var id: String { rawValue }
    var title: String { self == .xhigh ? "Extra high" : rawValue.capitalized }

    var about: String {
        switch self {
        case .auto: "The model decides"
        case .low: "Quick answers and small changes"
        case .medium: "Everyday work with a clear goal"
        case .high: "Tricky work where details matter"
        case .xhigh: "Deeper thinking, uses more tokens"
        case .max: "The hardest problems, slowest"
        }
    }

    func fitted(to levels: [Effort]) -> Effort {
        guard self != .auto, let own = Effort.allCases.firstIndex(of: self) else { return .auto }
        return levels.last { (Effort.allCases.firstIndex(of: $0) ?? 0) <= own } ?? levels.first ?? .auto
    }
}

enum ModelName {
    static func matches(_ full: String, _ query: String) -> Bool {
        let text = "\(full) \(short(full))"
        return query.split(separator: " ").allSatisfy { text.localizedCaseInsensitiveContains($0) }
    }

    static func short(_ full: String?) -> String {
        guard let full, let slash = full.firstIndex(of: "/") else { return "Choose a model" }
        let provider = full[..<slash]
        let name = String(full[full.index(after: slash)...])
        if provider == "local", let title = Shelf.shared.names[name] { return title }
        if name.hasPrefix("claude-") {
            let parts = name.dropFirst(7).split(separator: "-")
            let words = parts.filter { Int($0) == nil }.map { $0.capitalized }
            let version = parts.filter { Int($0) != nil && $0.count < 4 }.joined(separator: ".")
            return (words + [version]).joined(separator: " ")
        }
        let last = name.split(separator: "/").last.map(String.init) ?? name
        if last == "free" { return name }
        guard last.hasPrefix("gpt-") || last.hasPrefix("gemini-") else { return last }
        return last.split(separator: "-").map { $0 == "gpt" ? "GPT" : $0.prefix(1).uppercased() + $0.dropFirst() }
            .joined(separator: " ")
    }
}

enum ToolLabel {
    static func done(_ name: String) -> String {
        switch name {
        case "read": "Read"
        case "glob": "Listed"
        case "grep": "Searched"
        case "edit": "Edited"
        case "write": "Wrote"
        case "bash": "Ran"
        case "brain_search": "Searched notes for"
        case "brain_read": "Read note"
        case "brain_write": "Saved note"
        case "delegate": "Asked"
        case "web_search": "Searched the web for"
        case "web_read": "Read"
        case "crew": "Ran helpers for"
        case "sessions_list": "Looked through sessions"
        case "sessions_read": "Read session"
        case "sessions_ask": "Wrote to a session"
        case "browser_open": "Opened"
        case "browser_read": "Read"
        case "browser_act": "Did"
        case "browser_look": "Took a screenshot"
        case "browser_script": "Ran in the page"
        case "skill": "Used the skill"
        case "computer_open": "Opened"
        case "computer_look": "Looked at"
        case "computer_act": "Did"
        case "project_read": "Read from the project"
        case "secret_ask": "Asked for"
        case "artifact_guide": "Read the guide for"
        case "artifact_create": "Made"
        case "artifact_edit": "Edited"
        case "artifact_read": "Read"
        case "artifact_look": "Looked at"
        case "artifact_list": "Looked through artifacts"
        default: "Used \(name.replacing("mcp__", with: "").replacing("__", with: " "))"
        }
    }

    static func doing(_ name: String) -> String {
        switch name {
        case "read": "Reading"
        case "glob": "Listing"
        case "grep": "Searching"
        case "edit": "Editing"
        case "write": "Writing"
        case "bash": "Running"
        case "brain_search": "Searching notes for"
        case "brain_read": "Reading note"
        case "brain_write": "Saving note"
        case "delegate": "Asking"
        case "web_search": "Searching the web for"
        case "web_read": "Reading"
        case "crew": "Working on"
        case "sessions_list": "Looking through sessions"
        case "sessions_read": "Reading a session"
        case "sessions_ask": "Writing to a session"
        case "browser_open": "Opening"
        case "browser_read": "Reading"
        case "browser_act": "Browsing:"
        case "browser_look": "Taking a screenshot"
        case "browser_script": "Running in the page"
        case "computer_open": "Opening"
        case "computer_look": "Looking at"
        case "computer_act": "On your Mac:"
        case "secret_ask": "Waiting for"
        case "artifact_guide": "Reading the guide for"
        case "artifact_create": "Making"
        case "artifact_edit": "Editing"
        case "artifact_read": "Reading"
        case "artifact_look": "Looking at"
        case "artifact_list": "Looking through artifacts"
        default: "Using \(name.replacing("mcp__", with: "").replacing("__", with: " "))"
        }
    }

    static func symbol(_ name: String) -> String {
        switch name {
        case "browser_look": "camera"
        case "computer_open", "computer_look", "computer_act": "macwindow.and.cursorarrow"
        case "artifact_look": "eye"
        case "artifact_guide", "artifact_create", "artifact_edit", "artifact_read", "artifact_list": "paintbrush.pointed"
        case "web_search", "web_read": "globe"
        case "crew": "person.3"
        case "browser_open", "browser_read", "browser_act", "browser_script": "globe"
        case "read": "doc.text"
        case "glob": "folder"
        case "grep": "magnifyingglass"
        case "edit": "pencil"
        case "write": "doc.badge.plus"
        case "bash": "terminal"
        case "secret_ask": "key"
        case "brain_search", "brain_read", "brain_write": "brain"
        case "delegate": "arrow.triangle.branch"
        case "sessions_list", "sessions_read", "sessions_ask": "bubble.left.and.bubble.right"
        default: "powerplug"
        }
    }
}
