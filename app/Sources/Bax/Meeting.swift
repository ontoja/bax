import SwiftUI

@Observable
final class Meeting {
    struct Line: Identifiable {
        let id = UUID()
        let mine: Bool
        let text: String
        var failed = false
        let sent = Date.now
    }

    enum Phase {
        case waiting, talking, over
    }

    var peer: Peer
    var lines: [Line] = []
    var phase = Phase.over
    var shown = 0

    init(_ peer: Peer) {
        self.peer = peer
    }

    func say(_ text: String, mine: Bool, failed: Bool = false) {
        lines.append(Line(mine: mine, text: text, failed: failed))
    }

    func settle() {
        phase = .over
        shown = lines.count
    }
}

struct MeetingCard: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var arrived = false
    @State private var flying: Bool?
    @State private var progress = 0.0
    @State private var hop: Bool?
    let meeting: Meeting
    let live: Bool

    private var partner: Conversation? { store.byID[meeting.peer.id] }
    private var gathered: Bool { live || flying != nil || meeting.shown < meeting.lines.count }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            MeetingStage(
                peer: meeting.peer, gathered: gathered, arrived: arrived || !gathered,
                flying: flying, progress: progress, hop: hop,
                mine: hop == true ? .happy : .idle,
                theirs: hop == false ? .happy : meeting.phase == .talking && flying == nil ? .working : .idle
            )
            ForEach(meeting.lines.prefix(meeting.shown)) { line in
                MeetingBubble(line: line)
                    .transition(still ? .opacity : .scale(scale: 0.7, anchor: line.mine ? .topLeading : .topTrailing).combined(with: .opacity))
            }
            if live, flying == nil, meeting.shown == meeting.lines.count {
                if meeting.phase == .waiting {
                    Text("Waiting until it finishes its current work")
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                } else if meeting.phase == .talking {
                    MeetingReply(partner: partner)
                        .transition(.opacity)
                }
            }
        }
        .padding(14)
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
        .animation(still ? nil : .smooth(duration: 0.45), value: gathered)
        .task(id: meeting.lines.count) { await play() }
    }

    private func play() async {
        if !arrived {
            if still || !live || !meeting.lines.isEmpty && meeting.shown == meeting.lines.count {
                arrived = true
            } else {
                withAnimation(.spring(duration: 0.75, bounce: 0.28)) { arrived = true }
                try? await Task.sleep(for: .milliseconds(620))
            }
        }
        guard let line = meeting.lines.last, meeting.shown < meeting.lines.count else { return }
        meeting.shown = max(meeting.shown, meeting.lines.count - 1)
        if still || line.sent.timeIntervalSinceNow < -3 {
            meeting.shown = meeting.lines.count
            return
        }
        if !line.failed {
            progress = 0
            flying = line.mine
            withAnimation(.timingCurve(0.45, 0, 0.4, 1, duration: 0.85)) { progress = 1 }
            try? await Task.sleep(for: .milliseconds(850))
            flying = nil
            withAnimation(.easeOut(duration: 0.14)) { hop = !line.mine }
        }
        withAnimation(.spring(duration: 0.4, bounce: 0.3)) { meeting.shown = meeting.lines.count }
        try? await Task.sleep(for: .milliseconds(650))
        withAnimation(.bouncy(duration: 0.35)) { hop = nil }
    }
}

struct MeetingStage: View {
    @Environment(Store.self) private var store
    @State private var width: CGFloat = 600
    let peer: Peer
    let gathered: Bool
    let arrived: Bool
    let flying: Bool?
    let progress: Double
    let hop: Bool?
    let mine: Ghost.Mood
    let theirs: Ghost.Mood

    var body: some View {
        HStack(alignment: .bottom, spacing: gathered ? 12 : 8) {
            figure(.home, mood: mine, look: 1, up: hop == true)
                .offset(x: arrived ? 0 : -46)
                .opacity(arrived ? 1 : 0)
            Text("This session")
                .foregroundStyle(Theme.muted)
                .padding(.bottom, gathered ? 6 : 3)
            Spacer(minLength: 24)
            Button { store.open(peer.id) } label: {
                HStack(spacing: 5) {
                    Text(peer.title).fontWeight(.medium).lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help("Open this session")
            .padding(.bottom, gathered ? 6 : 3)
            figure(.session(peer.id), mood: theirs, look: -1, up: hop == false)
                .offset(x: arrived ? 0 : 90, y: arrived ? 0 : -10)
                .opacity(arrived ? 1 : 0)
        }
        .font(.system(size: 13))
        .padding(.top, gathered ? 14 : 0)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .overlay(alignment: .topLeading) {
            if let flying {
                let scarf = flying ? Scarf.home : .session(peer.id)
                ForEach(0..<4) { step in
                    LetterMark(scarf: scarf, tail: step)
                        .modifier(Flight(progress: progress, lag: Double(step) * 0.055, from: flying ? 44 : width - 66, to: flying ? width - 66 : 44))
                }
            }
        }
    }

    private func figure(_ scarf: Scarf, mood: Ghost.Mood, look: CGFloat, up: Bool) -> some View {
        let pixel: CGFloat = 2.5
        let scale: CGFloat = gathered ? 1 : 0.5
        return Group {
            if gathered {
                Ghost(pixel: pixel, mood: mood, gaze: CGSize(width: look, height: 0), scarf: scarf)
            } else {
                GhostFrame(pixel: pixel, mood: .idle, gaze: CGSize(width: look, height: 0), tick: 1, scarf: scarf)
            }
        }
        .frame(width: CGFloat(GhostArt.width) * pixel, height: CGFloat(GhostArt.height) * pixel)
        .scaleEffect(scale)
        .frame(width: CGFloat(GhostArt.width) * pixel * scale, height: CGFloat(GhostArt.height) * pixel * scale)
        .offset(y: up ? -9 : 0)
        .accessibilityHidden(true)
    }
}

struct Flight: ViewModifier, Animatable {
    var progress: Double
    let lag: Double
    let from: CGFloat
    let to: CGFloat

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let at = max(progress - lag, 0)
        content
            .rotationEffect(.degrees((at - 0.5) * (to > from ? 16 : -16)))
            .offset(x: from + (to - from) * at, y: 26 - 104 * at * (1 - at))
            .opacity(progress < 0.03 || progress > 0.985 ? 0 : 1)
    }
}

struct LetterMark: View {
    private static let art = [
        "ooooooooooo",
        "o#o#####o#o",
        "o##o###o##o",
        "o###oro###o",
        "o####r####o",
        "o#########o",
        "ooooooooooo",
    ]
    let scarf: Scarf
    let tail: Int

    var body: some View {
        if tail == 0 {
            SwiftUI.Canvas { context, _ in
                for (y, row) in Self.art.enumerated() {
                    for (x, cell) in row.enumerated() {
                        let color = cell == "o" ? Theme.ghostLine : cell == "r" ? scarf.color : Theme.ghost
                        context.fill(
                            Path(CGRect(x: x * 2, y: y * 2, width: 2, height: 2)),
                            with: .color(color), style: FillStyle(antialiased: false)
                        )
                    }
                }
            }
            .frame(width: 22, height: 14)
        } else {
            Rectangle()
                .fill(scarf.color.opacity(0.75 - Double(tail) * 0.18))
                .frame(width: 5 - CGFloat(tail), height: 5 - CGFloat(tail))
                .frame(width: 22, height: 14)
        }
    }
}

struct MeetingBubble: View {
    @State private var expanded = false
    let line: Meeting.Line

    var body: some View {
        let long = line.text.count > 900 || line.text.split(separator: "\n", omittingEmptySubsequences: false).count > 12
        HStack(spacing: 0) {
            if !line.mine { Spacer(minLength: 56) }
            VStack(alignment: .leading, spacing: 8) {
                if line.failed {
                    Label(line.text.prefix(1).uppercased() + line.text.dropFirst(), systemImage: "exclamationmark.circle")
                        .foregroundStyle(Theme.removed)
                } else if long && !expanded {
                    MarkdownView(text: line.text)
                        .frame(height: 210, alignment: .top)
                        .clipped()
                } else {
                    Snug { MarkdownView(text: line.text) }
                }
                if long {
                    Button(expanded ? "Show less" : "Show all") { expanded.toggle() }
                        .buttonStyle(.plain)
                        .font(Theme.small)
                        .foregroundStyle(Theme.muted)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .background(line.mine ? Theme.raised : Theme.main, in: .rect(cornerRadius: 16))
            .overlay {
                if !line.mine { RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.border) }
            }
            if line.mine { Spacer(minLength: 56) }
        }
    }
}

struct MeetingReply: View {
    let partner: Conversation?

    var body: some View {
        let asks = partner?.questions.isEmpty == false
        HStack(spacing: 8) {
            Text(asks ? "Waiting for your answer" : partner?.status ?? "Thinking").lineLimit(1)
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .symbolEffect(.variableColor.iterative, isActive: !asks)
        }
        .font(Theme.small)
        .foregroundStyle(asks ? Theme.waiting : Theme.muted)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background(Theme.main, in: .capsule)
        .overlay { Capsule().strokeBorder(Theme.border) }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 56)
    }
}

struct Snug: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard let view = subviews.first else { return .zero }
        let ideal = view.sizeThatFits(.unspecified).width.rounded(.up)
        return view.sizeThatFits(ProposedViewSize(width: min(ideal, proposal.width ?? ideal), height: nil))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        subviews.first?.place(at: bounds.origin, proposal: ProposedViewSize(width: bounds.width, height: bounds.height))
    }
}

struct PeerBubble: View {
    @Environment(Store.self) private var store
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var landed = false
    let item: Item
    let peer: Peer

    var body: some View {
        VStack(alignment: .trailing, spacing: 5) {
            Button { store.open(peer.id) } label: {
                HStack(spacing: 7) {
                    if peer.group == true { Image(systemName: "bubble.left.and.bubble.right").font(.system(size: 11)) }
                    Text("From \(Text(peer.title).fontWeight(.medium).foregroundStyle(Theme.text))").lineLimit(1)
                    if peer.group != true {
                        GhostFrame(pixel: 1.5, mood: .idle, gaze: CGSize(width: -1, height: 0), tick: 1, scarf: .session(peer.id))
                            .frame(width: CGFloat(GhostArt.width) * 1.5, height: CGFloat(GhostArt.height) * 1.5)
                    }
                }
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(peer.group == true ? "Open this group chat" : "Open this session")
            UserBubble(text: item.text, pictures: item.pictures)
        }
        .offset(x: landed || !item.arriving ? 0 : 60)
        .opacity(landed || !item.arriving ? 1 : 0)
        .onAppear {
            withAnimation(still ? nil : .spring(duration: 0.6, bounce: 0.3)) { landed = true }
            item.arriving = false
        }
    }
}
