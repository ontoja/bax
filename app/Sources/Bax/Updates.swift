import SwiftUI

struct Release: Codable, Equatable {
    let version: String
    let page: URL
    let file: URL?

    static let home = "https://github.com/ontoja/bax/releases/"

    init(version: String, page: URL, file: URL?) {
        self.version = version
        self.page = page
        self.file = file
    }

    init?(answer: Data) {
        struct Answer: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: String
            }
            let tag_name: String
            let html_url: String
            let assets: [Asset]
        }
        guard let answer = try? JSONDecoder().decode(Answer.self, from: answer), let page = Self.own(answer.html_url) else { return nil }
        let version = answer.tag_name.hasPrefix("v") ? String(answer.tag_name.dropFirst()) : answer.tag_name
        guard Self.parts(version) != nil else { return nil }
        let file = answer.assets.first { $0.name.hasSuffix(".dmg") }.flatMap { Self.own($0.browser_download_url) }
        self.init(version: version, page: page, file: file)
    }

    func newer(than other: String) -> Bool {
        guard let mine = Self.parts(version), let theirs = Self.parts(other) else { return false }
        return theirs.lexicographicallyPrecedes(mine)
    }

    private static func own(_ address: String) -> URL? {
        address.hasPrefix(home) ? URL(string: address) : nil
    }

    private static func parts(_ version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false).map { Int($0) }
        guard parts.count == 3, !parts.contains(nil) else { return nil }
        return parts.compactMap(\.self)
    }
}

@Observable
final class Updates {
    static let offersFile = true
    static let day: TimeInterval = 86_400

    var current = ""
    var on: Bool { didSet { saved.set(on, forKey: "updates"); watch() } }
    private(set) var found: Release?
    private(set) var checking = false
    private(set) var failed = false
    private(set) var checked: Date?
    private(set) var taken = false
    private var skipped: String?

    @ObservationIgnored var ask: () async throws -> Data = Updates.latest
    @ObservationIgnored private let saved: UserDefaults
    @ObservationIgnored private var next: Date
    @ObservationIgnored private var watcher: Task<Void, Never>?

    init(saved: UserDefaults = .standard) {
        self.saved = saved
        on = saved.object(forKey: "updates") as? Bool ?? true
        found = saved.data(forKey: "updateFound").flatMap { try? JSONDecoder().decode(Release.self, from: $0) }
        checked = saved.object(forKey: "updateChecked") as? Date
        next = saved.object(forKey: "updateNext") as? Date ?? .distantPast
        skipped = saved.string(forKey: "updateSkipped")
    }

    var ready: Release? {
        found.flatMap { $0.newer(than: current) ? $0 : nil }
    }

    var notice: Release? {
        guard on, let ready, ready.version != skipped else { return nil }
        return ready
    }

    var wait: TimeInterval {
        let left = next.timeIntervalSinceNow
        return left > Self.day ? 0 : max(0, left)
    }

    func watch() {
        watcher?.cancel()
        guard on else { return }
        watcher = Task { [weak self] in
            while !Task.isCancelled {
                guard let wait = self?.wait else { return }
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(600))
                } else {
                    await self?.check()
                }
            }
        }
    }

    func check() async {
        checking = true
        let release = (try? await ask()).flatMap(Release.init(answer:))
        checking = false
        failed = release == nil
        next = .now.addingTimeInterval(failed ? Self.day / 24 : Self.day)
        saved.set(next, forKey: "updateNext")
        guard let release else { return }
        if release != found { taken = false }
        found = release
        checked = .now
        saved.set(checked, forKey: "updateChecked")
        saved.set(try? JSONEncoder().encode(release), forKey: "updateFound")
    }

    func skip() {
        skipped = found?.version
        saved.set(skipped, forKey: "updateSkipped")
    }

    func take() -> URL? {
        guard let ready else { return nil }
        taken = true
        return ready.file ?? ready.page
    }

    private static func latest() async throws -> Data {
        var request = URLRequest(url: URL(string: "https://api.github.com/repos/ontoja/bax/releases/latest")!, timeoutInterval: 20)
        request.setValue("bax", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let session = URLSession(configuration: .ephemeral)
        defer { session.finishTasksAndInvalidate() }
        let (data, answer) = try await session.data(for: request)
        guard (answer as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return data
    }
}

struct UpdateButtons: View {
    @Environment(\.openURL) private var openURL
    let updates: Updates
    let release: Release

    var body: some View {
        HStack(spacing: 6) {
            if Updates.offersFile {
                Button("Download") { if let url = updates.take() { openURL(url) } }.buttonStyle(PillButton(prominent: true))
            }
            Button("What’s new") { openURL(release.page) }.buttonStyle(PillButton())
        }
    }
}

struct UpdateNotice: View {
    let updates: Updates

    var body: some View {
        VStack(spacing: 0) {
            if let release = updates.notice {
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 4) {
                        Text("Version \(release.version) is ready").fontWeight(.medium).lineLimit(1)
                        Spacer(minLength: 0)
                        IconButton(symbol: "xmark", help: "Hide until the next version", size: 10) { updates.skip() }
                    }
                    if updates.taken {
                        Text("Quit Bax before you drag the new one to Applications.")
                            .font(Theme.small)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    UpdateButtons(updates: updates, release: release)
                }
                .padding(.leading, 14)
                .padding(.trailing, 8)
                .padding(.top, 8)
                .padding(.bottom, 12)
                .background(Theme.card, in: .rect(cornerRadius: 16))
                .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border) }
                .padding(.horizontal, 8)
                .padding(.vertical, 8)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.2), value: updates.notice)
        .animation(.easeOut(duration: 0.2), value: updates.taken)
    }
}

struct UpdateSettings: View {
    @Bindable var updates: Updates

    var body: some View {
        SettingsGroup(title: "Updates", note: "Bax asks GitHub for the newest version. Your conversations and files are not part of that.") {
            SettingsRow(title: "Tell me about new versions", detail: "Checks once a day") {
                Toggle("Tell me about new versions", isOn: $updates.on).labelsHidden().toggleStyle(.switch)
            }
            SettingsRow(title: updates.ready.map { "Version \($0.version) is ready" } ?? "Newest version", detail: state) {
                if let release = updates.ready {
                    UpdateButtons(updates: updates, release: release)
                } else {
                    Button("Check now") { Task { await updates.check() } }.buttonStyle(PillButton()).disabled(updates.checking)
                }
            }
        }
    }

    private var state: String {
        if updates.ready != nil { return updates.taken ? "Quit Bax before you drag the new one to Applications" : "You have \(updates.current)" }
        if updates.checking { return "Checking…" }
        if updates.failed { return "GitHub did not answer. Check your connection and try again" }
        return updates.checked == nil ? "Not checked yet" : "You have it"
    }
}
