import AppKit
import ApplicationServices
import ScreenCaptureKit

nonisolated struct HandStep: Decodable, Sendable {
    let action: String
    var ref: Int?
    var x: Double?
    var y: Double?
    var toX: Double?
    var toY: Double?
    var text: String?
    var replace: Bool?
    var about: String?

    var label: String {
        if let about, !about.isEmpty { return about }
        return switch action {
        case "click", "double_click", "right_click": "Clicking"
        case "type": "Typing"
        case "press": "Pressing \(text ?? "a key")"
        case "scroll": "Scrolling"
        case "drag": "Dragging"
        case "wait": "Waiting"
        default: "Pointing"
        }
    }
}

nonisolated struct ComputerProblem: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

nonisolated enum Off {
    static let apps: Set<String> = [
        "io.github.ontoja.bax", "com.apple.Passwords", "com.apple.keychainaccess", "com.apple.SecurityAgent", "com.apple.loginwindow",
        "com.apple.LocalAuthentication.UIAgent", "com.bitwarden.desktop", "com.lastpass.LastPass", "com.dashlane.Dashlane", "org.keepassxc.keepassxc",
    ]

    static func limits(_ id: String, own: String?) -> Bool {
        id == own || apps.contains(id) || id.hasPrefix("com.1password.") || id.hasPrefix("com.agilebits.")
    }
}

nonisolated struct WindowText: @unchecked Sendable {
    var title = ""
    var frame = CGRect.zero
    var lines: [String] = []
    var refs: [Int: AXUIElement] = [:]
}

nonisolated struct Snapshot: Sendable {
    let data: Data
    let width: Int
    let height: Int
    let origin: CGPoint
    let factor: Double

    func point(_ x: Double, _ y: Double) -> CGPoint {
        CGPoint(x: origin.x + x / factor, y: origin.y + y / factor)
    }
}

nonisolated enum Reader {
    private struct Node {
        let element: AXUIElement
        var role = ""
        var subrole = ""
        var name = ""
        var value = ""
        var frame: CGRect?
        var children: [AXUIElement] = []
        var enabled = true
        var focused = false
        var selected = false
    }

    private static let names = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXPlaceholderValueAttribute, kAXValueAttribute,
        kAXPositionAttribute, kAXSizeAttribute, kAXEnabledAttribute, kAXFocusedAttribute, kAXSelectedAttribute, kAXChildrenAttribute, kAXHelpAttribute,
    ]
    private static let roles = [
        "AXButton": "button", "AXLink": "link", "AXTextField": "field", "AXTextArea": "text area", "AXCheckBox": "checkbox",
        "AXRadioButton": "option", "AXPopUpButton": "menu button", "AXMenuButton": "menu button", "AXComboBox": "combo box", "AXSlider": "slider",
        "AXMenuItem": "menu item", "AXMenuBarItem": "menu", "AXRow": "row", "AXCell": "cell", "AXDisclosureTriangle": "disclosure",
        "AXIncrementor": "stepper", "AXColorWell": "color", "AXTab": "tab", "AXSearchField": "search field", "AXSwitch": "switch",
    ]
    private static let grouped: Set<String> = ["AXRow", "AXCell", "AXLink", "AXButton", "AXMenuItem"]
    private static let most = (nodes: 3000, refs: 250, lines: 420, seconds: 3.0)

    static func attribute(_ element: AXUIElement, _ name: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(element, name as CFString, &value) == .success ? value : nil
    }

    static func element(_ from: AXUIElement, _ name: String) -> AXUIElement? {
        guard let value = attribute(from, name), CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    static func elements(_ from: AXUIElement, _ name: String) -> [AXUIElement] {
        attribute(from, name) as? [AXUIElement] ?? []
    }

    static func frame(_ element: AXUIElement) -> CGRect? {
        box(attribute(element, kAXPositionAttribute), attribute(element, kAXSizeAttribute))
    }

    private static func box(_ position: CFTypeRef?, _ size: CFTypeRef?) -> CGRect? {
        guard let position, let size, CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var (point, extent) = (CGPoint.zero, CGSize.zero)
        guard AXValueGetValue(unsafeDowncast(position, to: AXValue.self), .cgPoint, &point),
              AXValueGetValue(unsafeDowncast(size, to: AXValue.self), .cgSize, &extent) else { return nil }
        return CGRect(origin: point, size: extent)
    }

    private static func node(_ element: AXUIElement) -> Node {
        var found = Node(element: element)
        var raw: CFArray?
        guard AXUIElementCopyMultipleAttributeValues(element, names as CFArray, AXCopyMultipleAttributeOptions(rawValue: 0), &raw) == .success,
              let values = raw as? [AnyObject], values.count == names.count else { return found }
        func text(_ at: Int) -> String { (values[at] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
        found.role = text(0)
        found.subrole = text(1)
        found.name = [text(2), text(3), text(4), text(12)].first { !$0.isEmpty } ?? ""
        if let number = values[5] as? NSNumber { found.value = number.stringValue } else { found.value = text(5) }
        found.frame = box(values[6], values[7])
        found.enabled = values[8] as? Bool ?? true
        found.focused = values[9] as? Bool ?? false
        found.selected = values[10] as? Bool ?? false
        found.children = values[11] as? [AXUIElement] ?? []
        if ["AXTable", "AXOutline"].contains(found.role) {
            let rows = elements(element, "AXVisibleRows")
            if !rows.isEmpty { found.children = rows }
        }
        return found
    }

    static func window(_ app: AXUIElement) -> AXUIElement? {
        element(app, kAXFocusedWindowAttribute) ?? element(app, kAXMainWindowAttribute) ?? elements(app, kAXWindowsAttribute).first
    }

    static func read(_ pid: pid_t) -> WindowText {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1.5)
        AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        var scene = WindowText()
        var seen = 0
        let ends = Date.now.addingTimeInterval(most.seconds)
        var full: Bool { seen >= most.nodes || scene.lines.count >= most.lines || Date.now > ends }

        func gather(_ children: [AXUIElement], _ depth: Int) -> String {
            var words: [String] = []
            for child in children.prefix(12) where words.count < 4 && !full {
                seen += 1
                let node = node(child)
                let own = node.role == "AXStaticText" ? (node.value.isEmpty ? node.name : node.value) : node.name
                if !own.isEmpty { words.append(own) } else if depth > 0 {
                    let inner = gather(node.children, depth - 1)
                    if !inner.isEmpty { words.append(inner) }
                }
            }
            return words.joined(separator: ", ")
        }

        func short(_ text: String, _ most: Int) -> String {
            let line = text.replacing(#/\s+/#, with: " ")
            return line.count > most ? line.prefix(most) + "…" : line
        }

        func note(_ node: Node, _ kind: String, _ name: String) {
            guard scene.refs.count < Self.most.refs else { return }
            let secret = node.subrole == "AXSecureTextField"
            let ref = scene.refs.count + 1
            scene.refs[ref] = node.element
            var line = "[\(ref) \(secret ? "password field" : kind)"
            if !name.isEmpty { line += " \"\(short(name, 120))\"" }
            if !secret, !node.value.isEmpty, node.value != name { line += " = \"\(short(node.value, kind == "text area" ? 1500 : 200))\"" }
            if !node.enabled { line += " disabled" }
            if node.focused { line += " focused" }
            if node.selected { line += " selected" }
            scene.lines.append(line + "]")
        }

        func walk(_ element: AXUIElement, _ depth: Int, within: CGRect?) {
            guard !full, depth < 60 else { return }
            seen += 1
            let node = node(element)
            if let frame = node.frame, let within, frame.width > 0, frame.height > 0, !frame.intersects(within) { return }
            let kind = roles[node.role] ?? (node.subrole == "AXSearchField" ? "search field" : nil)
            if node.role == "AXStaticText" {
                let text = node.value.isEmpty ? node.name : node.value
                if !text.isEmpty { scene.lines.append(short(text, 400)) }
                return
            }
            if node.role == "AXScrollBar" || node.role == "AXMenuBar" { return }
            guard let kind else {
                if node.role == "AXHeading", !node.name.isEmpty { scene.lines.append("# \(short(node.name, 200))") }
                if node.role == "AXImage", !node.name.isEmpty { note(node, "image", node.name) }
                node.children.forEach { walk($0, depth + 1, within: within) }
                return
            }
            let gathers = grouped.contains(node.role) && node.name.isEmpty
            let name = gathers ? gather(node.children, 3) : node.name
            if node.role != "AXMenuItem" || !name.isEmpty { note(node, kind, name) }
            if !gathers || ["AXRow", "AXCell"].contains(node.role) {
                for child in node.children {
                    let inner = Self.node(child)
                    if gathers, inner.role == "AXStaticText" || inner.role == "AXCell" && inner.children.allSatisfy({ Self.node($0).role == "AXStaticText" }) { continue }
                    walk(child, depth + 1, within: node.role == "AXMenuBarItem" || node.role == "AXMenuItem" ? nil : within)
                }
            }
        }

        if let window = window(app) {
            scene.title = attribute(window, kAXTitleAttribute) as? String ?? ""
            scene.frame = frame(window) ?? .zero
            for child in elements(app, kAXChildrenAttribute) where attribute(child, kAXRoleAttribute) as? String == "AXMenu" {
                scene.lines.append("Open menu:")
                walk(child, 0, within: nil)
            }
            walk(window, 0, within: scene.frame.isEmpty ? nil : scene.frame)
        }
        if let bar = element(app, kAXMenuBarAttribute) {
            scene.lines.append("Menu bar:")
            for item in elements(bar, kAXChildrenAttribute).dropFirst() where !full {
                let node = node(item)
                note(node, "menu", node.name)
                if node.selected { node.children.forEach { walk($0, 1, within: nil) } }
            }
        }
        if full || scene.refs.count >= most.refs { scene.lines.append("(The window has more than this list shows. Scroll, or use the picture.)") }
        return scene
    }

    static func secret(_ pid: pid_t) -> Bool {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, 1)
        guard let focused = element(app, kAXFocusedUIElementAttribute) else { return false }
        return isSecret(focused)
    }

    static func isSecret(_ element: AXUIElement) -> Bool {
        attribute(element, kAXSubroleAttribute) as? String == "AXSecureTextField"
    }

    static func press(_ element: AXUIElement) -> Bool {
        var raw: CFArray?
        guard AXUIElementCopyActionNames(element, &raw) == .success, (raw as? [String])?.contains(kAXPressAction) == true else { return false }
        let role = attribute(element, kAXRoleAttribute) as? String ?? ""
        guard !["AXTextField", "AXTextArea", "AXComboBox", "AXRow", "AXCell"].contains(role) else { return false }
        let result = AXUIElementPerformAction(element, kAXPressAction as CFString)
        return result == .success || result == .cannotComplete
    }

    static func focus(_ element: AXUIElement) -> Bool {
        AXUIElementSetAttributeValue(element, kAXFocusedAttribute as CFString, kCFBooleanTrue) == .success
            && attribute(element, kAXFocusedAttribute) as? Bool == true
    }
}

nonisolated enum Camera {
    static func take(_ pid: pid_t, near frame: CGRect) async throws -> Snapshot? {
        guard CGPreflightScreenCaptureAccess() else { return nil }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let app = content.applications.first(where: { $0.processID == pid }) else { return nil }
        let shown = content.windows.filter { $0.owningApplication?.processID == pid && $0.frame.width > 20 && $0.frame.height > 20 }.map(\.frame)
        let target = frame.isEmpty ? shown.first ?? .zero : frame
        func shared(_ display: SCDisplay) -> CGFloat {
            let part = display.frame.intersection(target)
            return part.isNull ? 0 : part.width * part.height
        }
        guard let display = content.displays.max(by: { shared($0) < shared($1) }) else { return nil }
        let area = shown.reduce(target) { $0.union($1) }.intersection(display.frame).integral
        guard !area.isNull, area.width > 1, area.height > 1 else { return nil }
        let factor = min(1400 / area.width, 1100 / area.height, 2)
        let setup = SCStreamConfiguration()
        setup.sourceRect = area.offsetBy(dx: -display.frame.minX, dy: -display.frame.minY)
        setup.width = Int((area.width * factor).rounded())
        setup.height = Int((area.height * factor).rounded())
        setup.showsCursor = false
        let filter = SCContentFilter(display: display, including: [app], exceptingWindows: [])
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: setup)
        guard let data = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.72]) else { return nil }
        return Snapshot(data: data, width: image.width, height: image.height, origin: area.origin, factor: factor)
    }
}

nonisolated enum Hands {
    enum Click { case left, right, double }

    private static func source() -> CGEventSource? { CGEventSource(stateID: .privateState) }

    private static func mouse(_ kind: CGEventType, _ point: CGPoint, _ button: CGMouseButton = .left, clicks: Int64 = 1) {
        let event = CGEvent(mouseEventSource: source(), mouseType: kind, mouseCursorPosition: point, mouseButton: button)
        event?.setIntegerValueField(.mouseEventClickState, value: clicks)
        event?.flags = []
        event?.post(tap: .cghidEventTap)
    }

    private static func returning(_ work: () async throws -> Void) async throws {
        let before = CGEvent(source: nil)?.location
        defer {
            if let before { CGWarpMouseCursorPosition(before) }
            CGAssociateMouseAndMouseCursorPosition(1)
        }
        try await work()
        try await Task.sleep(for: .milliseconds(70))
    }

    static func click(_ point: CGPoint, _ kind: Click) async throws {
        try await returning {
            mouse(.mouseMoved, point)
            try await Task.sleep(for: .milliseconds(30))
            let right = kind == .right
            for count in 1...(kind == .double ? 2 : 1) {
                mouse(right ? .rightMouseDown : .leftMouseDown, point, right ? .right : .left, clicks: Int64(count))
                mouse(right ? .rightMouseUp : .leftMouseUp, point, right ? .right : .left, clicks: Int64(count))
            }
        }
    }

    static func hover(_ point: CGPoint) { mouse(.mouseMoved, point) }

    static func drag(_ from: CGPoint, _ to: CGPoint) async throws {
        try await returning {
            mouse(.mouseMoved, from)
            mouse(.leftMouseDown, from)
            defer { mouse(.leftMouseUp, to) }
            for part in 1...14 {
                try await Task.sleep(for: .milliseconds(22))
                let at = Double(part) / 14
                mouse(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * at, y: from.y + (to.y - from.y) * at))
            }
            try await Task.sleep(for: .milliseconds(80))
        }
    }

    static func scroll(_ point: CGPoint, _ way: String) async throws {
        let (x, y): (Int32, Int32) = switch way {
        case "up": (0, 90)
        case "left": (90, 0)
        case "right": (-90, 0)
        default: (0, -90)
        }
        try await returning {
            mouse(.mouseMoved, point)
            for _ in 0..<5 {
                let event = CGEvent(scrollWheelEvent2Source: source(), units: .pixel, wheelCount: 2, wheel1: y, wheel2: x, wheel3: 0)
                event?.location = point
                event?.post(tap: .cghidEventTap)
                try await Task.sleep(for: .milliseconds(25))
            }
        }
    }

    static func pieces(_ text: String, most: Int = 18) -> [String] {
        var (out, piece) = ([String](), "")
        for letter in text {
            if letter.isNewline || letter == "\t" {
                if !piece.isEmpty { out.append(piece) }
                out.append(letter == "\t" ? "\t" : "\n")
                piece = ""
            } else {
                if piece.utf16.count + letter.utf16.count > most, !piece.isEmpty {
                    out.append(piece)
                    piece = ""
                }
                piece.append(letter)
            }
        }
        return piece.isEmpty ? out : out + [piece]
    }

    static func type(_ text: String, to pid: pid_t) async throws {
        for piece in pieces(text) {
            try Task.checkCancellation()
            if piece == "\n" || piece == "\t" {
                key(piece == "\n" ? 36 : 48, [], to: pid)
            } else {
                let units = Array(piece.utf16)
                for down in [true, false] {
                    let event = CGEvent(keyboardEventSource: source(), virtualKey: 0, keyDown: down)
                    event?.flags = []
                    event?.keyboardSetUnicodeString(stringLength: units.count, unicodeString: units)
                    event?.postToPid(pid)
                }
            }
            try await Task.sleep(for: .milliseconds(16))
        }
    }

    static func key(_ code: CGKeyCode, _ flags: CGEventFlags, to pid: pid_t) {
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source(), virtualKey: code, keyDown: down)
            event?.flags = flags
            event?.postToPid(pid)
        }
    }

    static func combination(_ text: String) -> (code: CGKeyCode, flags: CGEventFlags)? {
        let parts = text.lowercased().replacing("++", with: "+plus").split(separator: "+").map { $0.trimmingCharacters(in: .whitespaces) }
        guard let last = parts.last, let code = codes[last] else { return nil }
        var flags: CGEventFlags = last == "plus" ? .maskShift : []
        for part in parts.dropLast() {
            switch part {
            case "cmd", "command", "meta", "⌘": flags.insert(.maskCommand)
            case "shift", "⇧": flags.insert(.maskShift)
            case "alt", "option", "opt", "⌥": flags.insert(.maskAlternate)
            case "ctrl", "control", "⌃": flags.insert(.maskControl)
            default: return nil
            }
        }
        return (code, flags)
    }

    private static let codes: [String: CGKeyCode] = [
        "a": 0, "s": 1, "d": 2, "f": 3, "h": 4, "g": 5, "z": 6, "x": 7, "c": 8, "v": 9, "b": 11, "q": 12, "w": 13, "e": 14, "r": 15, "y": 16, "t": 17,
        "1": 18, "2": 19, "3": 20, "4": 21, "6": 22, "5": 23, "=": 24, "plus": 24, "9": 25, "7": 26, "-": 27, "minus": 27, "8": 28, "0": 29, "]": 30,
        "o": 31, "u": 32, "[": 33, "i": 34, "p": 35, "return": 36, "enter": 36, "l": 37, "j": 38, "'": 39, "k": 40, ";": 41, "\\": 42, ",": 43, "/": 44,
        "n": 45, "m": 46, ".": 47, "tab": 48, "space": 49, "`": 50, "delete": 51, "backspace": 51, "escape": 53, "esc": 53, "forwarddelete": 117,
        "home": 115, "end": 119, "pageup": 116, "pagedown": 121, "left": 123, "right": 124, "down": 125, "up": 126,
        "f1": 122, "f2": 120, "f3": 99, "f4": 118, "f5": 96, "f6": 97, "f7": 98, "f8": 100, "f9": 101, "f10": 109, "f11": 103, "f12": 111,
    ]

    static func covered(_ point: CGPoint, by windows: [[String: Any]], pid: pid_t, own: pid_t) -> String? {
        for window in windows {
            guard let owner = window[kCGWindowOwnerPID as String] as? pid_t, owner != own,
                  let layer = window[kCGWindowLayer as String] as? Int,
                  window[kCGWindowAlpha as String] as? Double ?? 1 > 0.05,
                  let bounds = window[kCGWindowBounds as String] as? NSDictionary,
                  let box = CGRect(dictionaryRepresentation: bounds), box.contains(point) else { continue }
            if owner == pid { return nil }
            if (0..<20).contains(layer) { return window[kCGWindowOwnerName as String] as? String ?? "Another app" }
        }
        return nil
    }
}

nonisolated final class EscapeWatch: @unchecked Sendable {
    private var port: CFMachPort?
    private var loop: CFRunLoop?
    private let act: @Sendable () -> Void

    init(_ act: @escaping @Sendable () -> Void) {
        self.act = act
        let ready = DispatchSemaphore(value: 0)
        let thread = Thread { [self] in
            let me = Unmanaged.passUnretained(self).toOpaque()
            port = CGEvent.tapCreate(
                tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                eventsOfInterest: CGEventMask(1 << CGEventType.keyDown.rawValue),
                callback: { _, kind, event, me in
                    let watch = me.map { Unmanaged<EscapeWatch>.fromOpaque($0).takeUnretainedValue() }
                    if kind == .tapDisabledByTimeout || kind == .tapDisabledByUserInput {
                        if let port = watch?.port { CGEvent.tapEnable(tap: port, enable: true) }
                        return Unmanaged.passUnretained(event)
                    }
                    let held = event.flags.intersection([.maskCommand, .maskShift, .maskAlternate, .maskControl])
                    guard event.getIntegerValueField(.keyboardEventKeycode) == 53, held.isEmpty else { return Unmanaged.passUnretained(event) }
                    watch?.act()
                    return nil
                }, userInfo: me
            )
            loop = CFRunLoopGetCurrent()
            if let port { CFRunLoopAddSource(loop, CFMachPortCreateRunLoopSource(nil, port, 0), .commonModes) }
            ready.signal()
            if port != nil { CFRunLoopRun() }
        }
        thread.start()
        ready.wait()
    }

    var works: Bool { port != nil }

    func end() {
        if let port {
            CGEvent.tapEnable(tap: port, enable: false)
            CFMachPortInvalidate(port)
        }
        if let loop { CFRunLoopStop(loop) }
    }
}

@Observable
final class Computer {
    private(set) var talk: Conversation?
    private(set) var app = ""
    private(set) var step = ""
    private(set) var stopping = false
    @ObservationIgnored weak var store: Store?
    @ObservationIgnored private var target: NSRunningApplication?
    @ObservationIgnored private var scene = WindowText()
    @ObservationIgnored private var snapshot: Snapshot?
    @ObservationIgnored private var work: Task<[String: Any], Error>?
    @ObservationIgnored private var overlay: TakeoverOverlay?
    @ObservationIgnored private var watch: EscapeWatch?
    @ObservationIgnored private var rest: Task<Void, Never>?

    func run(_ action: BrowserAction, for talk: Conversation) async throws -> [String: Any] {
        if let other = self.talk, other !== talk { throw ComputerProblem("\"\(other.title)\" is using the computer now, try again when it finishes") }
        if action.kind == "computer_find" { return try find(action.name) }
        guard AXIsProcessTrusted() else {
            store?.tell("To use your apps, bax needs Accessibility. Turn it on in Settings, Computer")
            throw ComputerProblem("Bax has no permission to use apps yet. Ask the user to open Settings, Computer in Bax and allow Accessibility and Screen Recording")
        }
        let id = action.id ?? ""
        guard !Off.limits(id, own: Bundle.main.bundleIdentifier) else { throw ComputerProblem("\(action.name ?? id) is off limits") }
        rest?.cancel()
        self.talk = talk
        app = action.name ?? ""
        stopping = false
        let work = Task { try await perform(action, id) }
        self.work = work
        defer { settle() }
        return try await work.value
    }

    func cancel(_ talk: Conversation) {
        guard self.talk === talk else { return }
        work?.cancel()
    }

    func end(_ talk: Conversation) {
        guard self.talk === talk else { return }
        work?.cancel()
        rest?.cancel()
        self.talk = nil
        step = ""
        snapshot = nil
        scene = WindowText()
        overlay?.close()
        overlay = nil
        watch?.end()
        watch = nil
    }

    func stop() {
        guard let talk else { return }
        stopping = true
        work?.cancel()
        store?.stop(talk)
    }

    private func settle() {
        step = "Looking at \(app)"
        guard let talk else { return }
        rest = Task { [weak self] in
            repeat {
                try? await Task.sleep(for: .seconds(25))
                if Task.isCancelled { return }
            } while !talk.questions.isEmpty
            self?.end(talk)
        }
    }

    private func find(_ name: String?) throws -> [String: Any] {
        let own = Bundle.main.bundleIdentifier
        guard let name = name?.trimmingCharacters(in: .whitespaces), !name.isEmpty else {
            let front = NSWorkspace.shared.frontmostApplication
            let found = front?.processIdentifier == getpid() ? target.flatMap { $0.isTerminated ? nil : $0 } : front
            guard let found, let id = found.bundleIdentifier else { throw ComputerProblem("No app is in front, use computer_open first") }
            return ["id": id, "name": found.localizedName ?? id]
        }
        guard let url = Self.locate(name), let id = Bundle(url: url)?.bundleIdentifier else {
            throw ComputerProblem("There is no app called \(name) on this Mac")
        }
        guard !Off.limits(id, own: own) else { throw ComputerProblem("\(name) is off limits") }
        return ["id": id, "name": FileManager.default.displayName(atPath: url.path).replacing(".app", with: "")]
    }

    static func locate(_ name: String) -> URL? {
        let wanted = name.lowercased().replacing(".app", with: "")
        let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        if let app = running.first(where: { $0.localizedName?.lowercased() == wanted }), let url = app.bundleURL { return url }
        if name.contains("."), let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: name) { return url }
        let files = FileManager.default
        let folders = ["/Applications", "/System/Applications", "/System/Applications/Utilities", "/Applications/Utilities", "\(NSHomeDirectory())/Applications", "/System/Library/CoreServices"]
        let apps = folders.flatMap { folder in
            ((try? files.contentsOfDirectory(atPath: folder)) ?? []).filter { $0.hasSuffix(".app") }.map { URL(fileURLWithPath: "\(folder)/\($0)") }
        }
        func names(_ url: URL) -> [String] {
            [url.deletingPathExtension().lastPathComponent, files.displayName(atPath: url.path)].map { $0.lowercased().replacing(".app", with: "") }
        }
        func local(_ url: URL) -> [String] {
            guard let table = NSDictionary(contentsOf: url.appending(path: "Contents/Resources/InfoPlist.loctable")) else { return [] }
            return Locale.preferredLanguages.compactMap { table[String($0.prefix(2))] as? [String: Any] }
                .flatMap { [$0["CFBundleDisplayName"], $0["CFBundleName"]] }.compactMap { ($0 as? String)?.lowercased() }
        }
        return apps.first { names($0).contains(wanted) } ?? apps.first { local($0).contains(wanted) } ?? apps.first { names($0).contains { $0.hasPrefix(wanted) || $0.split(separator: " ").contains { $0 == wanted } } }
    }

    private func perform(_ action: BrowserAction, _ id: String) async throws -> [String: Any] {
        if overlay == nil {
            overlay = TakeoverOverlay(self)
            watch = EscapeWatch { [weak self] in Task { @MainActor in self?.stop() } }
        }
        step = action.kind == "computer_open" ? "Opening \(app)" : "Looking at \(app)"
        let target = try await bring(id)
        self.target = target
        overlay?.place(near: scene.frame)
        guard action.kind == "computer_act" else {
            if action.kind == "computer_open" { try await appear(target) }
            return try await look(target)
        }
        var failed: String?
        let hands = action.hands ?? []
        for (at, hand) in hands.enumerated() {
            step = hand.label
            do {
                try Task.checkCancellation()
                try inFront(target)
                try await act(hand, target)
                try await Task.sleep(for: .milliseconds(140))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                failed = "Step \(at + 1) of \(hands.count) (\(hand.action)) did not work: \(error.localizedDescription). The steps after it were not run."
                break
            }
        }
        step = "Looking at \(app)"
        try await Task.sleep(for: .milliseconds(450))
        var answer = try await look(target)
        if let failed { answer["failed"] = failed }
        return answer
    }

    private func bring(_ id: String) async throws -> NSRunningApplication {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: id).first
        if let running, running.isActive { return running }
        guard let url = running?.bundleURL ?? NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { throw ComputerProblem("The app is gone") }
        let setup = NSWorkspace.OpenConfiguration()
        setup.activates = true
        if NSApp.isActive, let running { NSApp.yieldActivation(to: running) }
        let app = try await NSWorkspace.shared.openApplication(at: url, configuration: setup)
        for _ in 0..<50 {
            if NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier { return app }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw ComputerProblem("\(app.localizedName ?? id) did not come to the front")
    }

    private func appear(_ target: NSRunningApplication) async throws {
        let pid = target.processIdentifier
        for _ in 0..<30 {
            let found = await Task.detached { Reader.window(AXUIElementCreateApplication(pid)) != nil }.value
            if found { break }
            try await Task.sleep(for: .milliseconds(150))
        }
        try await Task.sleep(for: .milliseconds(350))
    }

    private func inFront(_ target: NSRunningApplication) throws {
        guard let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != target.processIdentifier else { return }
        throw ComputerProblem("\(front.localizedName ?? "Another app") came to the front")
    }

    private func look(_ target: NSRunningApplication) async throws -> [String: Any] {
        let pid = target.processIdentifier
        let scene = await Task.detached { Reader.read(pid) }.value
        try Task.checkCancellation()
        self.scene = scene
        overlay?.place(near: scene.frame)
        let picture = try? await Camera.take(pid, near: scene.frame)
        snapshot = picture
        var answer: [String: Any] = [
            "app": app, "title": scene.title, "width": picture?.width ?? 0, "height": picture?.height ?? 0,
            "lines": scene.lines + (picture == nil ? ["(No picture. Screen Recording is not allowed for Bax or the app has no window, so use refs only.)"] : []),
        ]
        if let picture { answer["image"] = picture.data.base64EncodedString() }
        return answer
    }

    private func place(_ hand: HandStep) throws -> (point: CGPoint, element: AXUIElement?)? {
        if let ref = hand.ref {
            guard let element = scene.refs[ref] else { throw ComputerProblem("there is no element [\(ref)] now, look again") }
            guard let frame = Reader.frame(element), frame.width > 0, frame.height > 0 else { throw ComputerProblem("the element [\(ref)] is gone, look again") }
            return (CGPoint(x: frame.midX, y: frame.midY), element)
        }
        guard let x = hand.x, let y = hand.y else { return nil }
        return (try spot(x, y), nil)
    }

    private func spot(_ x: Double, _ y: Double) throws -> CGPoint {
        guard let snapshot else { throw ComputerProblem("there is no picture to point at, use a ref") }
        guard (0...Double(snapshot.width)).contains(x), (0...Double(snapshot.height)).contains(y) else {
            throw ComputerProblem("\(Int(x)), \(Int(y)) is outside the picture")
        }
        return snapshot.point(x, y)
    }

    private func clear(_ point: CGPoint, _ target: NSRunningApplication) throws {
        let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        if let other = Hands.covered(point, by: windows, pid: target.processIdentifier, own: getpid()) { throw ComputerProblem("a window of \(other) covers this place") }
    }

    private func act(_ hand: HandStep, _ target: NSRunningApplication) async throws {
        let pid = target.processIdentifier
        let place = try place(hand)
        if let place { await overlay?.move(to: place.point) }
        try Task.checkCancellation()
        try inFront(target)
        switch hand.action {
        case "click", "double_click", "right_click":
            guard let place else { throw ComputerProblem("give a ref, or x and y") }
            overlay?.ripple()
            if hand.action == "click", let element = place.element {
                let held = Held(element)
                if await Task.detached(operation: { Reader.press(held.element) }).value { return }
            }
            try clear(place.point, target)
            try await Hands.click(place.point, hand.action == "click" ? .left : hand.action == "right_click" ? .right : .double)
        case "hover":
            guard let place else { throw ComputerProblem("give a ref, or x and y") }
            Hands.hover(place.point)
        case "drag":
            guard let place, let x = hand.toX, let y = hand.toY else { throw ComputerProblem("give where to start and to_x, to_y") }
            let end = try spot(x, y)
            try clear(place.point, target)
            async let shown: Void? = overlay?.move(to: end)
            try await Hands.drag(place.point, end)
            _ = await shown
        case "scroll":
            let point = place?.point ?? CGPoint(x: scene.frame.midX, y: scene.frame.midY)
            try clear(point, target)
            if place == nil { await overlay?.move(to: point) }
            try await Hands.scroll(point, hand.text ?? "down")
        case "type":
            if let place {
                if let element = place.element, Reader.isSecret(element) { throw ComputerProblem("this is a password field, the user has to fill it in") }
                overlay?.ripple()
                if place.element.map(Reader.focus) != true {
                    try clear(place.point, target)
                    try await Hands.click(place.point, .left)
                    try await Task.sleep(for: .milliseconds(120))
                }
            }
            guard !(await Task.detached { Reader.secret(pid) }.value) else { throw ComputerProblem("this is a password field, the user has to fill it in") }
            if hand.replace == true {
                Hands.key(0, .maskCommand, to: pid)
                try await Task.sleep(for: .milliseconds(60))
                if hand.text?.isEmpty != false { Hands.key(51, [], to: pid) }
            }
            try await Hands.type(hand.text ?? "", to: pid)
        case "press":
            guard let keys = Hands.combination(hand.text ?? "") else { throw ComputerProblem("there is no key called \(hand.text ?? "")") }
            Hands.key(keys.code, keys.flags, to: pid)
        case "wait":
            try await Task.sleep(for: .seconds(min(max(Double(hand.text ?? "") ?? 1, 0.1), 10)))
        default:
            throw ComputerProblem("there is no action called \(hand.action)")
        }
    }

    nonisolated private struct Held: @unchecked Sendable {
        let element: AXUIElement
        init(_ element: AXUIElement) { self.element = element }
    }
}
