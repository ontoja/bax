import AppKit
import SwiftTerm
import SwiftUI

final class ClipboardGuard: TerminalViewDelegate {
    weak var view: LocalProcessTerminalView?

    func sizeChanged(source: TerminalView, newCols: Int, newRows: Int) { view?.sizeChanged(source: source, newCols: newCols, newRows: newRows) }
    func setTerminalTitle(source: TerminalView, title: String) { view?.setTerminalTitle(source: source, title: title) }
    func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) { view?.hostCurrentDirectoryUpdate(source: source, directory: directory) }
    func send(source: TerminalView, data: ArraySlice<UInt8>) { view?.send(source: source, data: data) }
    func scrolled(source: TerminalView, position: Double) { view?.scrolled(source: source, position: position) }
    func rangeChanged(source: TerminalView, startY: Int, endY: Int) { view?.rangeChanged(source: source, startY: startY, endY: endY) }
    func requestOpenLink(source: TerminalView, request: TerminalLinkRequest) { view?.requestOpenLink(source: source, request: request) }
    func clipboardCopy(source: TerminalView, content: Data) { view?.clipboardCopy(source: source, content: content) }
    func clipboardRead(source: TerminalView) -> Data? { nil }
}

@Observable
final class Shell: Identifiable, LocalProcessTerminalViewDelegate {
    let id = UUID()
    let number: Int
    let folder: String
    var title: String
    var ended = false
    @ObservationIgnored var eager = true
    @ObservationIgnored let view: LocalProcessTerminalView
    @ObservationIgnored private let gate = ClipboardGuard()
    @ObservationIgnored var closed: () -> Void = {}

    init(folder: String, number: Int) {
        self.folder = folder
        self.number = number
        let path = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let name = URL(fileURLWithPath: path).lastPathComponent
        title = name
        view = LocalProcessTerminalView(frame: CGRect(x: 0, y: 0, width: 800, height: 600))
        view.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        view.optionAsMetaKey = false
        view.processDelegate = self
        gate.view = view
        view.terminalDelegate = gate
        var environment = ProcessInfo.processInfo.environment
        environment["TERM"] = "xterm-256color"
        environment["COLORTERM"] = "truecolor"
        environment["TERM_PROGRAM"] = "Bax"
        environment["LANG"] = environment["LANG"] ?? "en_US.UTF-8"
        let exists = FileManager.default.fileExists(atPath: folder)
        view.startProcess(
            executable: path,
            environment: environment.map { "\($0.key)=\($0.value)" },
            execName: "-\(name)",
            currentDirectory: exists ? folder : NSHomeDirectory()
        )
    }

    var name: String { number == 1 ? "Terminal" : "Terminal \(number)" }

    func paint(dark: Bool) {
        let shades: [UInt32] = dark
            ? [0x3B3B3B, 0xE98B8E, 0x4CC26B, 0xD9A23B, 0x6AA5F0, 0xB79AF2, 0x4FBFC4, 0xD6D6D6, 0x7A7A7A, 0xF2A5A7, 0x7AD592, 0xE9BE6B, 0x92BEF6, 0xCDB8F7, 0x7FD5D9, 0xF1F1F1]
            : [0x1A1A1A, 0xC0353A, 0x1A7F37, 0x9A6100, 0x2566B8, 0x6A4CB8, 0x11757A, 0x6B6B70, 0x55555A, 0xD0494E, 0x2B9A4B, 0xB87A12, 0x3A7FD8, 0x8466D2, 0x1F8F95, 0x1A1A1A]
        view.installColors(shades.map { SwiftTerm.Color(red8: UInt16($0 >> 16 & 0xFF), green8: UInt16($0 >> 8 & 0xFF), blue8: UInt16($0 & 0xFF)) })
        view.nativeBackgroundColor = NSColor(hex: dark ? 0x202024 : 0xFFFFFF)
        view.nativeForegroundColor = NSColor(hex: dark ? 0xECEAF0 : 0x1B1920)
        view.caretColor = NSColor(hex: dark ? 0xA08BE8 : 0x6A4FC0)
        view.selectedTextBackgroundColor = NSColor(hex: dark ? 0x4A4659 : 0xDCD6F0)
    }

    var words: String {
        if let picked = view.getSelection(), !picked.isEmpty { return picked }
        let text = String(decoding: view.getBufferAsData(), as: UTF8.self)
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).map { $0.replacing(#/\s+$/#, with: "") }
        let end = lines.lastIndex { !$0.isEmpty } ?? 0
        return lines.prefix(end + 1).suffix(80).joined(separator: "\n")
    }

    func stop() {
        closed = {}
        if !ended { view.terminate() }
    }

    nonisolated func sizeChanged(source: LocalProcessTerminalView, newCols: Int, newRows: Int) {}
    nonisolated func hostCurrentDirectoryUpdate(source: TerminalView, directory: String?) {}

    nonisolated func setTerminalTitle(source: LocalProcessTerminalView, title: String) {
        MainActor.assumeIsolated {
            let short = title.split(separator: "/").last.map(String.init) ?? title
            if !short.isEmpty { self.title = String(short.prefix(28)) }
        }
    }

    nonisolated func processTerminated(source: TerminalView, exitCode: Int32?) {
        MainActor.assumeIsolated {
            ended = true
            closed()
        }
    }
}

struct ShellPane: View {
    @Environment(Store.self) private var store
    let talk: Conversation
    let shell: Shell

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text((shell.folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 8)
                Button("Add to message") {
                    store.attach(Snippet(symbol: "terminal", title: "Terminal output", text: shell.words), to: talk)
                }
                .buttonStyle(PillButton())
                .help("Give bax the selected text, or the last lines when nothing is selected")
            }
            .font(Theme.small)
            .foregroundStyle(Theme.muted)
            .padding(.leading, 16)
            .padding(.trailing, 10)
            .frame(height: 42)
            ShellScreen(shell: shell)
                .padding(.leading, 14)
                .padding(.trailing, 4)
                .padding(.bottom, 10)
        }
        .background(Theme.main)
    }
}

struct ShellScreen: NSViewRepresentable {
    @Environment(\.colorScheme) private var scheme
    let shell: Shell

    func makeNSView(context: Context) -> NSView {
        let holder = NSView()
        shell.view.removeFromSuperview()
        shell.view.autoresizingMask = [.width, .height]
        shell.view.frame = holder.bounds
        holder.addSubview(shell.view)
        shell.paint(dark: scheme == .dark)
        let view = shell.view
        if shell.eager {
            shell.eager = false
            DispatchQueue.main.async { view.window?.makeFirstResponder(view) }
        }
        return holder
    }

    func updateNSView(_ holder: NSView, context: Context) {
        shell.paint(dark: scheme == .dark)
    }
}
