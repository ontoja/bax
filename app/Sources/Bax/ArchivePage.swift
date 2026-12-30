import SwiftUI

struct ArchivePage: View {
    @Environment(Store.self) private var store
    @State private var query = ""

    var body: some View {
        let away = store.sessions.filter(\.archived)
        let list = query.isEmpty ? away : away.filter { Rank.match(query, $0.title) != nil }
        let old = Self.old(store.sessions, pins: store.pins, busy: store.busy)
        VStack(spacing: 0) {
            Header { Text("Archive") } trailing: {}
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    PageTitle(title: "Put away, not gone", about: "Archived sessions leave the sidebar but keep everything that was said. ⌘K still finds them, and writing in one brings it back.")
                    ArchiveScene(count: away.count)
                    if !old.isEmpty {
                        RowCard {
                            SettingsRow(title: old.count == 1 ? "1 session was not touched for 30 days" : "\(old.count) sessions were not touched for 30 days", detail: "Pinned sessions are left out") {
                                Button("Archive") { store.archive(old, true) }.buttonStyle(PillButton())
                            }
                        }
                    }
                    if away.isEmpty {
                        Text("Right-click a session in the sidebar and choose Archive.").foregroundStyle(Theme.muted)
                    } else {
                        VStack(alignment: .leading, spacing: 14) {
                            HStack {
                                Text("Archived").font(.system(size: 22, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                                Spacer()
                                TextField("Filter", text: $query)
                                    .textFieldStyle(.plain)
                                    .padding(.horizontal, 12)
                                    .frame(width: 180, height: 28)
                                    .background(Theme.code, in: .capsule)
                            }
                            LazyVStack(spacing: 0) {
                                ForEach(list) { ArchiveRow(session: $0) }
                            }
                        }
                    }
                }
                .frame(maxWidth: 780, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .task { await store.refreshSessions() }
    }

    static func old(_ sessions: [Summary], pins: [String], busy: Set<String>, now: Date = .now) -> [String] {
        let edge = Int(now.timeIntervalSince1970) - 30 * 86400
        return sessions.filter { !$0.archived && $0.updated < edge && !pins.contains($0.id) && !busy.contains($0.id) }.map(\.id)
    }
}

struct ArchiveRow: View {
    @Environment(Store.self) private var store
    @State private var hovering = false
    let session: Summary

    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: session.members.isEmpty ? PaletteIndex.symbol(session.chat) : "bubble.left.and.bubble.right")
                .font(.system(size: 13))
                .foregroundStyle(Theme.muted)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 3) {
                Text(session.title).lineLimit(1)
                Text(session.members.isEmpty ? GroupSheet.place(session) : "Group chat").font(Theme.small).foregroundStyle(Theme.muted).lineLimit(1)
            }
            Spacer(minLength: 12)
            Text(Date(timeIntervalSince1970: TimeInterval(session.updated)), format: .relative(presentation: .named).locale(Locale(identifier: "en_US")))
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
            Button("Restore") { store.archive([session.id], false) }.buttonStyle(PillButton())
            IconButton(symbol: "trash", help: "Move to Trash", size: 12.5) { store.trash(session.id) }
        }
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 58)
        .background(hovering ? Theme.hover : .clear, in: .rect(cornerRadius: 14))
        .contentShape(.rect)
        .onTapGesture { store.open(session.id) }
        .onHover { hovering = $0 }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Open") { store.open(session.id) }
    }
}

struct ArchiveScene: View {
    let count: Int

    var body: some View {
        Diorama(height: 170, wake: count) { beat in
            SwiftUI.Canvas { context, size in
                let floor = size.height - 30
                context.fill(Path(CGRect(x: 0, y: floor, width: size.width, height: 3)), with: .color(Theme.border))
                let box = CGSize(width: 54, height: 36)
                let shown = min(count, max(Int((size.width - 190) / 66), 1) * 3)
                for at in 0 ..< shown {
                    let time = beat.still ? 9 : beat.time - Double(at) * 0.07
                    guard time > 0 else { continue }
                    let fall = Motion.smooth(time / 0.32)
                    let y = floor - box.height * CGFloat(at % 3 + 1) - 90 * (1 - fall) - Motion.bounce(time - 0.32, height: 7, beat: 0.16)
                    draw(context, CGRect(origin: CGPoint(x: 160 + CGFloat(at / 3) * 66, y: y.rounded()), size: box), hue: at)
                }
                Motion.ghost(context, feet: CGPoint(x: 84, y: floor), pixel: 4, mood: count == 0 ? .asleep : .happy, gaze: CGSize(width: 1, height: 0), time: beat.time)
            }
        } front: {}
        .accessibilityHidden(true)
    }

    private func draw(_ context: GraphicsContext, _ rect: CGRect, hue: Int) {
        let color = [Color(light: 0xD9A46B, dark: 0xB98550), Color(light: 0xC98F55, dark: 0xA47244), Color(light: 0xE2B380, dark: 0xC79460)][hue * 7 % 3]
        context.fill(Path(rect), with: .color(Theme.ghostLine), style: FillStyle(antialiased: false))
        context.fill(Path(rect.insetBy(dx: 3, dy: 3)), with: .color(color), style: FillStyle(antialiased: false))
        context.fill(Path(CGRect(x: rect.minX + 3, y: rect.minY + 3, width: rect.width - 6, height: 6)), with: .color(color.mix(with: .black, by: 0.18)), style: FillStyle(antialiased: false))
        context.fill(Path(CGRect(x: rect.midX - 9, y: rect.minY + 15, width: 18, height: 9)), with: .color(.white.opacity(0.85)), style: FillStyle(antialiased: false))
    }
}
