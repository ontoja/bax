import AppKit
import Observation
import UserNotifications

struct Alert: Equatable {
    enum Kind: String {
        case done, approval
    }

    let kind: Kind
    let session: String
    let title: String
    let body: String
}

@Observable
final class Notifier: NSObject {
    var onDone: Bool { didSet { UserDefaults.standard.set(onDone, forKey: "notifyDone") } }
    var onApproval: Bool { didSet { UserDefaults.standard.set(onApproval, forKey: "notifyApproval") } }
    var sound: Bool { didSet { UserDefaults.standard.set(sound, forKey: "notifySound") } }
    private(set) var blocked = false

    @ObservationIgnored var open: (String) -> Void = { _ in }
    @ObservationIgnored private(set) var sent: [String: Alert] = [:]
    @ObservationIgnored private var asked = false

    private static var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : .current()
    }

    override init() {
        let saved = UserDefaults.standard
        onDone = saved.object(forKey: "notifyDone") as? Bool ?? true
        onApproval = saved.object(forKey: "notifyApproval") as? Bool ?? true
        sound = saved.object(forKey: "notifySound") as? Bool ?? true
        super.init()
        Self.center?.delegate = self
    }

    func refresh() async {
        guard let status = await Self.center?.notificationSettings().authorizationStatus else { return }
        blocked = status == .denied
    }

    func ask() {
        guard !asked, onDone || onApproval else { return }
        asked = true
        Task {
            _ = try? await Self.center?.requestAuthorization(options: [.alert, .sound])
            await refresh()
        }
    }

    func send(_ alert: Alert) {
        guard alert.kind == .done ? onDone : onApproval else { return }
        sent[alert.session] = alert
        let content = UNMutableNotificationContent()
        content.title = alert.title
        content.body = alert.body
        content.threadIdentifier = alert.session
        content.userInfo = ["session": alert.session]
        if sound { content.sound = .default }
        Self.center?.add(UNNotificationRequest(identifier: alert.session, content: content, trigger: nil)) { _ in }
    }

    func clear(_ session: String) {
        guard sent.removeValue(forKey: session) != nil else { return }
        Self.center?.removeDeliveredNotifications(withIdentifiers: [session])
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)") else { return }
        NSWorkspace.shared.open(url)
    }

    static func plain(_ markdown: String) -> String {
        var lines: [String] = []
        var code = false
        for line in markdown.split(separator: "\n").map({ $0.trimmingCharacters(in: .whitespaces) }) {
            if line.hasPrefix("```") {
                code.toggle()
            } else if !code, !line.isEmpty, !line.hasPrefix("|") {
                let text = line.replacing(#/^(#{1,6}|[-*+>]|\d+\.)\s+/#, with: "")
                let shown = (try? AttributedString(markdown: text)).map { String($0.characters) } ?? text
                if !shown.isEmpty { lines.append(shown) }
            }
            if lines.count == 4 { break }
        }
        let text = lines.joined(separator: " ")
        return text.count > 220 ? text.prefix(219) + "…" : text
    }
}

extension Notifier: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse
    ) async {
        guard let session = response.notification.request.content.userInfo["session"] as? String else { return }
        await MainActor.run { open(session) }
    }
}
