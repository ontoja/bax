import SwiftUI

@Observable
final class Crew {
    @Observable
    final class Helper: Identifiable {
        enum State { case working, done, failed }

        let id: Int
        let name: String
        let job: String
        let model: String?
        var step = ""
        var state = State.working
        var report = ""
        var ended: Date?

        init(id: Int, _ entry: HelperEntry) {
            self.id = id
            name = entry.name
            job = entry.job
            model = entry.model
            if let ok = entry.ok {
                state = ok ? .done : .failed
                report = entry.text ?? ""
            }
        }
    }

    let id: String
    let title: String
    let helpers: [Helper]
    let started: Date?
    var ended: Date?

    init(id: String, title: String, _ entries: [HelperEntry], live: Bool) {
        self.id = id
        self.title = title
        helpers = entries.enumerated().map { Helper(id: $0.offset, $0.element) }
        started = live ? .now : nil
    }

    var finished: Int { helpers.count { $0.state != .working } }
    var working: Bool { finished < helpers.count }

    func end(_ at: Int, ok: Bool, _ text: String) {
        guard helpers.indices.contains(at) else { return }
        helpers[at].state = ok ? .done : .failed
        helpers[at].report = text
        helpers[at].ended = .now
        if !working { ended = .now }
    }

    func close() {
        for helper in helpers where helper.state == .working { end(helper.id, ok: false, "Stopped before it finished") }
    }
}

struct CrewCard: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var open: Bool?
    let crew: Crew

    var body: some View {
        let shown = open ?? crew.working
        VStack(alignment: .leading, spacing: 0) {
            Button { withAnimation(still ? nil : .snappy(duration: 0.25)) { open = !shown } } label: {
                HStack(spacing: 10) {
                    Text(crew.title).fontWeight(.medium).lineLimit(1)
                    if !shown { GhostRow(scarves: crew.helpers.map { .helper($0.id) }) }
                    Text(count).foregroundStyle(Theme.muted).lineLimit(1)
                    Spacer(minLength: 8)
                    if let started = crew.started { Elapsed(from: started, to: crew.ended) }
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Theme.muted)
                        .rotationEffect(.degrees(shown ? 90 : 0))
                }
                .padding(.horizontal, 16)
                .frame(height: 42)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            if shown {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(crew.helpers) { helper in
                        HelperRow(helper: helper, since: crew.started)
                            .overlay(alignment: .topLeading) {
                                if helper.id > 0, helper.state == .working, crew.helpers[helper.id - 1].state == .working {
                                    Handover(at: helper.id).frame(width: 18, height: 46).offset(y: -23)
                                }
                            }
                    }
                }
                .padding(.bottom, 8)
                .transition(.opacity)
            }
        }
        .font(.system(size: 13))
        .background(Theme.card, in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
        .clipShape(.rect(cornerRadius: 18))
        .animation(still ? nil : .snappy(duration: 0.3), value: crew.working)
    }

    private var count: String {
        let failed = crew.helpers.count { $0.state == .failed }
        if crew.working { return "\(crew.finished) of \(crew.helpers.count) done" }
        let all = crew.helpers.count == 1 ? "1 helper" : "\(crew.helpers.count) helpers"
        return failed == 0 ? all : "\(all), \(failed) failed"
    }
}

struct HelperRow: View {
    @State private var open = false
    @State private var landed = false
    @State private var hop = false
    @Environment(\.accessibilityReduceMotion) private var still
    let helper: Crew.Helper
    let since: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { if !helper.report.isEmpty { open.toggle() } } label: {
                HStack(spacing: 12) {
                    figure
                    VStack(alignment: .leading, spacing: 2) {
                        Text(helper.name).lineLimit(1)
                        Text(status)
                            .font(Theme.small)
                            .foregroundStyle(helper.state == .failed ? Theme.removed : Theme.muted)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 8)
                    if let since, let ended = helper.ended { Elapsed(from: since, to: ended) }
                    if !helper.report.isEmpty {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(Theme.faint)
                            .rotationEffect(.degrees(open ? 90 : 0))
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 46)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .help(helper.model.map { ModelName.short($0) } ?? "")
            if open {
                MarkdownView(text: helper.report)
                    .padding(.leading, 52)
                    .padding(.trailing, 16)
                    .padding(.top, 2)
                    .padding(.bottom, 14)
            }
        }
        .onAppear {
            guard helper.state == .working, !still else { return landed = true }
            withAnimation(.spring(duration: 0.5, bounce: 0.4).delay(Double(helper.id) * 0.09)) { landed = true }
        }
        .onChange(of: helper.state) {
            guard !still, helper.state == .done else { return }
            Task {
                withAnimation(.easeOut(duration: 0.13)) { hop = true }
                try? await Task.sleep(for: .milliseconds(130))
                withAnimation(.bouncy(duration: 0.4, extraBounce: 0.2)) { hop = false }
            }
        }
    }

    private var figure: some View {
        ZStack {
            if helper.state == .working {
                Ghost(pixel: 1.5, mood: .working, scarf: .helper(helper.id))
            } else {
                GhostFrame(pixel: 1.5, mood: helper.state == .done ? .happy : .idle, gaze: CGSize(width: 0, height: 1), tick: 1, scarf: .helper(helper.id))
                    .opacity(helper.state == .failed ? 0.45 : 1)
            }
        }
        .frame(width: CGFloat(GhostArt.width) * 1.5, height: CGFloat(GhostArt.height) * 1.5)
        .scaleEffect(landed ? 1 : 0.2, anchor: .bottom)
        .overlay { if !still { Burst(color: Scarf.helper(helper.id).color, fires: helper.state == .done).frame(width: 90, height: 80) } }
        .offset(y: hop ? -7 : 0)
    }

    private var status: String {
        switch helper.state {
        case .working: helper.step.isEmpty ? "Getting started" : helper.step
        case .failed: helper.report.isEmpty ? "Failed" : String(helper.report.prefix(200))
        case .done:
            switch helper.job {
            case "check": "Checked"
            case "work": "Built"
            default: "Explored"
            }
        }
    }
}

struct GhostRow: View {
    let scarves: [Scarf]
    var pixel: CGFloat = 1

    var body: some View {
        HStack(spacing: -5 * pixel) {
            ForEach(scarves.indices, id: \.self) { at in
                GhostFrame(pixel: pixel, mood: .idle, gaze: .zero, tick: 1, scarf: scarves[at])
                    .frame(width: CGFloat(GhostArt.width) * pixel, height: CGFloat(GhostArt.height) * pixel)
            }
        }
        .accessibilityHidden(true)
    }
}

struct Elapsed: View {
    let from: Date
    let to: Date?

    var body: some View {
        TimelineView(.periodic(from: from, by: to == nil ? 1 : 3600)) { context in
            Text(Self.time(from: from, to: to ?? context.date)).monospacedDigit().foregroundStyle(Theme.faint)
        }
    }

    static func time(from start: Date, to now: Date) -> String {
        let seconds = max(Int(now.timeIntervalSince(start)), 0)
        return seconds < 60 ? "\(seconds)s" : "\(seconds / 60)m \(seconds % 60)s"
    }
}
