import SwiftUI

struct EffortMenu: View {
    @Environment(Store.self) private var store
    @State private var levels: [Effort] = []
    @State private var open = false
    @State private var before = false
    let talk: Conversation
    let tight: Bool

    var body: some View {
        let chosen = (Effort(rawValue: talk.effort) ?? .auto).fitted(to: levels)
        ZStack {
            if !levels.isEmpty || !talk.isChat {
                Button { open.toggle() } label: {
                    HStack(spacing: 6) {
                        if talk.haunt {
                            TeamBadge(launch: talk.launches)
                        } else if !tight {
                            Image(systemName: "gauge.with.dots.needle.50percent").font(.system(size: 12))
                        }
                        Text(label(chosen)).lineLimit(1)
                        Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
                    }
                    .foregroundStyle(talk.haunt ? Theme.accent : Theme.text)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .fixedSize()
                .padding(.leading, tight ? 10 : 14)
                .help("Effort, how long the model thinks")
                .accessibilityLabel("Effort, \(chosen.title)\(talk.haunt ? ", Haunt on" : "")")
                .popover(isPresented: $open, arrowEdge: .top) { EffortPanel(talk: talk, levels: levels) }
                .onChange(of: open) {
                    if open { before = talk.haunt } else if talk.haunt, !before { talk.launches += 1 }
                }
            }
        }
        .task(id: talk.model) { levels = await store.levels(for: talk.model) }
    }

    private func label(_ chosen: Effort) -> String {
        guard talk.haunt else { return levels.isEmpty ? "Effort" : chosen.title }
        return tight || levels.isEmpty ? "Haunt" : "\(chosen.title) + Haunt"
    }
}

struct EffortPanel: View {
    @Environment(Store.self) private var store
    @State private var level = Effort.auto
    let talk: Conversation
    let levels: [Effort]

    private var source: CGPoint {
        guard !levels.isEmpty else { return CGPoint(x: 278, y: Swarm.row) }
        let stops = [.auto] + levels
        return CGPoint(x: GhostSlider.place(stops.firstIndex(of: level) ?? 0, of: stops.count, in: 294), y: 42)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !levels.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text(level.title)
                        .font(.system(size: 24, weight: .semibold, design: .rounded))
                        .contentTransition(.opacity)
                    Text(level.about).foregroundStyle(Theme.muted)
                }
                .animation(.easeOut(duration: 0.15), value: level)
                GhostSlider(level: $level, stops: [.auto] + levels, crowd: talk.haunt) {
                    store.setEffort(level.rawValue, for: talk)
                }
                .padding(.top, 10)
                HStack {
                    Text("Faster")
                    Spacer()
                    Text("Thinks longer")
                }
                .font(Theme.small)
                .foregroundStyle(Theme.muted)
                .padding(.top, 8)
            }
            if !talk.isChat {
                Swarm(on: talk.haunt, source: source, above: levels.isEmpty ? 0 : 128)
                    .padding(.top, levels.isEmpty ? 0 : 20)
                    .zIndex(1)
                Rectangle().fill(Theme.border).frame(height: 1).padding(.bottom, 14)
                Toggle(isOn: Bindable(talk).haunt) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Haunt").fontWeight(.medium)
                        Text("Helpers explore, build and check at the same time. Best for big tasks, uses many more tokens.")
                            .font(Theme.small)
                            .foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(Theme.text)
        .tint(Theme.accent)
        .padding(18)
        .frame(width: 330)
        .onAppear { level = (Effort(rawValue: talk.effort) ?? .auto).fitted(to: levels) }
    }
}

struct GhostSlider: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var width: CGFloat = 294
    @State private var held: CGFloat?
    @State private var hop = false
    @FocusState private var focused: Bool
    @Binding var level: Effort
    let stops: [Effort]
    let crowd: Bool
    let commit: () -> Void

    private let pixel: CGFloat = 2.5
    private static let inset: CGFloat = 22
    private var ghost: CGSize { CGSize(width: CGFloat(GhostArt.width) * pixel, height: CGFloat(GhostArt.height) * pixel) }
    private var index: Int { stops.firstIndex(of: level) ?? 0 }
    private var heat: Double { index == 0 ? 0 : Double(index) / Double(max(stops.count - 1, 1)) }
    private var x: CGFloat { held ?? place(index) }

    var body: some View {
        let color = Theme.faint.mix(with: Theme.accent, by: heat)
        ZStack(alignment: .topLeading) {
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.track).frame(height: 8)
                Capsule().fill(color).frame(width: x + 4, height: 8)
                ForEach(stops.indices, id: \.self) { at in
                    Circle()
                        .fill(place(at) <= x + 1 ? Theme.main.opacity(0.85) : Theme.faint)
                        .frame(width: 4, height: 4)
                        .offset(x: place(at) - 2)
                }
            }
            .frame(height: 8)
            .offset(y: 62)
            if heat > 0.7, !still {
                Sparks(count: heat == 1 ? 7 : 4, color: Theme.accent)
                    .frame(width: 60, height: 26)
                    .offset(x: x - 30, y: -4)
                    .transition(.opacity)
            }
            Ghost(pixel: pixel, mood: mood)
                .frame(width: ghost.width, height: ghost.height)
                .offset(x: x - ghost.width / 2, y: 62 - ghost.height + 1 - (hop ? 9 : 0))
        }
        .frame(maxWidth: .infinity, minHeight: 72, maxHeight: 72, alignment: .topLeading)
        .contentShape(.rect)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .gesture(
            DragGesture(minimumDistance: 0)
                .onChanged { value in
                    let to = min(max(value.location.x, Self.inset), width - Self.inset)
                    if held == nil, !still {
                        withAnimation(.snappy(duration: 0.16)) { held = to }
                    } else {
                        held = to
                    }
                    level = stops[nearest(to)]
                }
                .onEnded { _ in
                    withAnimation(still ? nil : .spring(duration: 0.35, bounce: 0.4)) { held = nil }
                    land()
                }
        )
        .focusable()
        .focused($focused)
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { step(-1) }
        .onKeyPress(.rightArrow) { step(1) }
        .onAppear { focused = true }
        .onChange(of: crowd) { if crowd, !still { jump(after: 0.3) } }
        .accessibilityElement()
        .accessibilityLabel("Effort")
        .accessibilityValue(level.title)
        .accessibilityAdjustableAction { _ = step($0 == .increment ? 1 : -1) }
    }

    private var mood: Ghost.Mood {
        switch level {
        case .auto, .medium: .idle
        case .low: .happy
        case .high: .waiting
        case .xhigh, .max: .working
        }
    }

    private func place(_ at: Int) -> CGFloat {
        Self.place(at, of: stops.count, in: width)
    }

    static func place(_ at: Int, of count: Int, in width: CGFloat) -> CGFloat {
        inset + CGFloat(at) * (width - inset * 2) / CGFloat(max(count - 1, 1))
    }

    private func nearest(_ spot: CGFloat) -> Int {
        stops.indices.min { abs(place($0) - spot) < abs(place($1) - spot) } ?? 0
    }

    private func step(_ by: Int) -> KeyPress.Result {
        let next = index + by
        guard stops.indices.contains(next) else { return .handled }
        withAnimation(still ? nil : .spring(duration: 0.35, bounce: 0.4)) { level = stops[next] }
        land()
        return .handled
    }

    private func land() {
        commit()
        if !still { jump() }
    }

    private func jump(after delay: Double = 0) {
        Task {
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            withAnimation(.easeOut(duration: 0.12)) { hop = true }
            try? await Task.sleep(for: .milliseconds(120))
            withAnimation(.bouncy(duration: 0.35, extraBounce: 0.15)) { hop = false }
        }
    }
}

struct Sparks: View {
    let count: Int
    let color: Color

    var body: some View {
        TimelineView(.animation(minimumInterval: 0.08)) { context in
            let time = context.date.timeIntervalSinceReferenceDate
            SwiftUI.Canvas { canvas, size in
                for spark in 0..<count {
                    let seed = Double(spark) * 0.618
                    let phase = (time * 0.7 + seed).truncatingRemainder(dividingBy: 1)
                    let sway = sin(time * 2 + seed * 9) * 4
                    let spread = (seed.truncatingRemainder(dividingBy: 1) - 0.5) * size.width * 0.8
                    let x = ((size.width / 2 + spread + sway) / 2.5).rounded() * 2.5
                    let y = (size.height * (1 - phase) / 2.5).rounded() * 2.5
                    let box = CGRect(x: x, y: y, width: 2.5, height: 2.5)
                    canvas.fill(Path(box), with: .color(color.opacity(1 - phase)), style: FillStyle(antialiased: false))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
