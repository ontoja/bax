import AppKit
import SwiftUI

struct Snippet: Identifiable, Equatable {
    let id = UUID()
    let symbol: String
    let title: String
    let text: String

    var note: String { "The user attached \(title):\n```\n\(text)\n```" }
}

@Observable
final class OpenFile: Identifiable {
    enum Kind { case text, picture, other }

    let url: URL
    let kind: Kind
    var text = ""
    var saved = ""
    var stale = false
    var line: Int?
    var picked = NSRange()
    @ObservationIgnored private var stamp: Date?

    var id: String { url.path }
    var name: String { url.lastPathComponent }
    var dirty: Bool { text != saved }

    init(_ url: URL) {
        self.url = url
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        if ["png", "jpg", "jpeg", "gif", "webp", "heic", "tiff", "icns", "bmp"].contains(url.pathExtension.lowercased()) {
            kind = .picture
        } else if size < 2_000_000, let found = try? String(contentsOf: url, encoding: .utf8) {
            kind = .text
            text = found
            saved = found
        } else {
            kind = .other
        }
        stamp = changed
    }

    private var changed: Date? { (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date }

    func check() {
        guard kind == .text, let now = changed, now != stamp else { return }
        guard let found = try? String(contentsOf: url, encoding: .utf8) else { return }
        if found == saved {
            stamp = now
        } else if dirty {
            stale = true
        } else {
            text = found
            saved = found
            stamp = now
        }
    }

    func reload() {
        guard let found = try? String(contentsOf: url, encoding: .utf8) else { return }
        text = found
        saved = found
        stamp = changed
        stale = false
    }

    func save(over: Bool = false) throws {
        check()
        if stale && !over { return }
        try Data(text.utf8).write(to: url)
        saved = text
        stamp = changed
        stale = false
    }

    var pickedLines: (first: Int, last: Int, text: String)? {
        let whole = text as NSString
        guard picked.length > 0, NSMaxRange(picked) <= whole.length else { return nil }
        let first = whole.substring(to: picked.location).count { $0 == "\n" } + 1
        let part = whole.substring(with: picked)
        let last = first + part.trimmingCharacters(in: .newlines).count { $0 == "\n" }
        return (first, last, part)
    }
}

struct FileNode: Identifiable, Equatable {
    let path: String
    let name: String
    let folder: Bool
    let depth: Int
    var id: String { path }
}

@Observable
final class Desk {
    let root: String
    var open: [OpenFile] = []
    var active: String?
    var expanded: Set<String> = []
    var query = ""
    var showTree = true
    private(set) var rows: [FileNode] = []
    private(set) var found: [String] = []
    @ObservationIgnored private var all: [String] = []

    init(root: String) {
        self.root = root
        refresh()
    }

    var current: OpenFile? { open.first { $0.id == active } }

    func refresh() {
        var rows: [FileNode] = []
        walk(root, depth: 0, into: &rows)
        if rows != self.rows { self.rows = rows }
        open.forEach { $0.check() }
    }

    private func walk(_ path: String, depth: Int, into rows: inout [FileNode]) {
        let base = URL(fileURLWithPath: path)
        let list = (try? FileManager.default.contentsOfDirectory(at: base, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        let nodes = list.filter { ![".git", ".DS_Store"].contains($0.lastPathComponent) }.map { url in
            FileNode(path: "\(path)/\(url.lastPathComponent)", name: url.lastPathComponent, folder: (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) ?? false, depth: depth)
        }
        let sorted = nodes.sorted { $0.folder == $1.folder ? $0.name.localizedStandardCompare($1.name) == .orderedAscending : $0.folder }
        for node in sorted.prefix(1500) {
            rows.append(node)
            if node.folder, expanded.contains(node.path) { walk(node.path, depth: depth + 1, into: &rows) }
        }
    }

    func toggle(_ node: FileNode) {
        if expanded.remove(node.path) == nil { expanded.insert(node.path) }
        refresh()
    }

    func show(_ path: String, line: Int? = nil) {
        let url = path.contains("/../") ? URL(fileURLWithPath: path).standardizedFileURL : URL(fileURLWithPath: path)
        let file = open.first { $0.id == url.path } ?? OpenFile(url)
        file.check()
        if !open.contains(where: { $0.id == file.id }) { open.append(file) }
        file.line = line
        active = file.id
        var folder = url.deletingLastPathComponent().path
        while folder.hasPrefix(root + "/") {
            expanded.insert(folder)
            folder = (folder as NSString).deletingLastPathComponent
        }
        refresh()
    }

    func close(_ file: OpenFile) {
        let at = open.firstIndex { $0.id == file.id } ?? 0
        open.removeAll { $0.id == file.id }
        if active == file.id { active = open.isEmpty ? nil : open[min(at, open.count - 1)].id }
    }

    func search(with engine: Engine) async {
        guard !query.isEmpty else {
            found = []
            all = []
            return
        }
        if all.isEmpty { all = (try? await engine.call("files", ["cwd": root])) ?? [] }
        let words = query.lowercased().split(separator: " ")
        let names = all
        found = await Task.detached {
            let hits = names.filter { name in
                let low = name.lowercased()
                return words.allSatisfy { low.contains($0) }
            }
            return Array(hits.sorted { $0.count < $1.count }.prefix(80))
        }.value
    }
}

struct FilesPane: View {
    @Environment(Store.self) private var store
    @State private var closing: OpenFile?
    let talk: Conversation
    @Bindable var desk: Desk

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                IconButton(symbol: "sidebar.left", help: desk.showTree ? "Hide file list" : "Show file list", size: 13, active: desk.showTree) { desk.showTree.toggle() }
                ScrollView(.horizontal) {
                    HStack(spacing: 4) {
                        ForEach(desk.open) { file in
                            FileTab(file: file, chosen: desk.active == file.id) { desk.active = file.id } close: {
                                if file.dirty { closing = file } else { desk.close(file) }
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
            }
            .padding(.horizontal, 8)
            .frame(height: 38)
            Rectangle().fill(Theme.divider).frame(height: 1)
            HStack(spacing: 0) {
                if desk.showTree || desk.current == nil {
                    FileTree(desk: desk)
                        .frame(width: desk.current == nil ? nil : 200)
                        .frame(maxWidth: desk.current == nil ? .infinity : nil)
                    Rectangle().fill(Theme.divider).frame(width: 1)
                }
                if let file = desk.current { FileView(file: file, talk: talk, root: desk.root).id(file.id) }
            }
            .frame(maxHeight: .infinity)
        }
        .background(Theme.main)
        .onAppear { desk.refresh() }
        .onChange(of: talk.changed) { desk.refresh() }
        .onChange(of: talk.running) { desk.refresh() }
        .onChange(of: store.windowShown) { desk.refresh() }
        .confirmationDialog("Save \(closing?.name ?? "") before closing?", isPresented: Binding(get: { closing != nil }, set: { if !$0 { closing = nil } }), presenting: closing) { file in
            Button("Save") {
                store.save(file)
                if !file.dirty { desk.close(file) }
            }
            Button("Close Without Saving", role: .destructive) { desk.close(file) }
        }
    }
}

struct FileTab: View {
    @State private var hovering = false
    let file: OpenFile
    let chosen: Bool
    let choose: () -> Void
    let close: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(file.name).foregroundStyle(chosen ? Theme.text : Theme.muted)
            Button(action: close) {
                Image(systemName: file.dirty && !hovering ? "circle.fill" : "xmark")
                    .font(.system(size: file.dirty && !hovering ? 7 : 8, weight: .bold))
                    .foregroundStyle(file.dirty && !hovering ? Theme.accent : Theme.muted)
                    .frame(width: 14, height: 14)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close \(file.name)")
        }
        .font(Theme.small.weight(.medium))
        .lineLimit(1)
        .padding(.leading, 12)
        .padding(.trailing, 7)
        .frame(height: 26)
        .background(chosen ? Theme.button : .clear, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture(perform: choose)
        .onHover { hovering = $0 }
        .help(file.url.path)
    }
}

struct FileTree: View {
    @Environment(Store.self) private var store
    @Bindable var desk: Desk

    var body: some View {
        VStack(spacing: 0) {
            TextField("Find a file", text: $desk.query)
                .textFieldStyle(.plain)
                .font(Theme.small)
                .padding(.horizontal, 12)
                .frame(height: 28)
                .background(Theme.code, in: .capsule)
                .padding(8)
                .onSubmit { if let first = desk.found.first { desk.show("\(desk.root)/\(first)") } }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    if desk.query.isEmpty {
                        ForEach(desk.rows) { node in
                            Button { node.folder ? desk.toggle(node) : desk.show(node.path) } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "chevron.right")
                                        .font(.system(size: 8, weight: .bold))
                                        .foregroundStyle(Theme.faint)
                                        .rotationEffect(.degrees(desk.expanded.contains(node.path) ? 90 : 0))
                                        .opacity(node.folder ? 1 : 0)
                                        .frame(width: 10)
                                    Text(node.name).lineLimit(1).foregroundStyle(node.name.hasPrefix(".") ? Theme.muted : Theme.text)
                                    Spacer(minLength: 0)
                                }
                                .padding(.leading, 8 + CGFloat(node.depth) * 13)
                                .padding(.trailing, 6)
                                .frame(height: 25)
                            }
                            .buttonStyle(RowButton(selected: desk.active == node.path, radius: 6))
                        }
                    } else {
                        ForEach(desk.found, id: \.self) { name in
                            Button { desk.show("\(desk.root)/\(name)") } label: {
                                VStack(alignment: .leading, spacing: 1) {
                                    Text((name as NSString).lastPathComponent).lineLimit(1)
                                    let folder = (name as NSString).deletingLastPathComponent
                                    if !folder.isEmpty { Text(folder).font(.system(size: 11)).foregroundStyle(Theme.muted).lineLimit(1).truncationMode(.head) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                            }
                            .buttonStyle(RowButton(radius: 6))
                        }
                        if desk.found.isEmpty { Text("No file has this name").foregroundStyle(Theme.muted).padding(10) }
                    }
                }
                .font(Theme.small)
                .padding(.horizontal, 6)
                .padding(.bottom, 8)
            }
        }
        .task(id: desk.query) { await desk.search(with: store.engine) }
    }
}

struct FileView: View {
    @Environment(Store.self) private var store
    @Bindable var file: OpenFile
    let talk: Conversation
    let root: String

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(shown).lineLimit(1).truncationMode(.head).foregroundStyle(Theme.muted).help(file.url.path)
                Spacer(minLength: 8)
                if let picked = file.pickedLines {
                    Button("Add to message") {
                        let lines = picked.first == picked.last ? "\(picked.first)" : "\(picked.first)–\(picked.last)"
                        store.attach(Snippet(symbol: "text.quote", title: "\(shown), line \(lines)", text: picked.text), to: talk)
                    }
                    .buttonStyle(PillButton())
                    .help("Give bax the selected lines with your next message")
                }
                if file.dirty {
                    Button("Save") { store.save(file) }.buttonStyle(PillButton(prominent: true)).keyboardShortcut("s")
                }
                Menu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                    Button("Open in Default App") { NSWorkspace.shared.open(file.url) }
                    Button("Copy Path") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(file.url.path, forType: .string)
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 12)).frame(width: 26, height: 24).contentShape(.rect)
                }
                .menuStyle(.button)
                .buttonStyle(RowButton(radius: 7))
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("File actions")
            }
            .font(Theme.small)
            .padding(.horizontal, 12)
            .frame(height: 36)
            if file.stale {
                HStack(spacing: 8) {
                    Text("This file changed on disk while you were editing it.").foregroundStyle(Theme.waiting)
                    Spacer(minLength: 4)
                    Button("Load the new one") { file.reload() }.buttonStyle(PillButton())
                    Button("Keep mine") { store.save(file, over: true) }.buttonStyle(PillButton())
                }
                .font(Theme.small)
                .padding(.horizontal, 12)
                .padding(.bottom, 8)
            }
            switch file.kind {
            case .text:
                CodeEditor(file: file)
            case .picture:
                if let image = NSImage(contentsOf: file.url) {
                    Image(nsImage: image).resizable().scaledToFit().frame(maxWidth: image.size.width, maxHeight: image.size.height).padding(20).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .other:
                VStack(spacing: 12) {
                    Text("This file is not text").foregroundStyle(Theme.muted)
                    Button("Open in Default App") { NSWorkspace.shared.open(file.url) }.buttonStyle(PillButton())
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private var shown: String { file.url.path.hasPrefix(root + "/") ? String(file.url.path.dropFirst(root.count + 1)) : file.name }
}
