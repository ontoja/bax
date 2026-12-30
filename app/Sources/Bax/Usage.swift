import SwiftUI

struct UsageButton: View {
    @Environment(Store.self) private var store
    @State private var open = false

    var body: some View {
        Button { open.toggle() } label: {
            ContextRing(used: store.current.used, limit: store.limit).frame(width: 28, height: 26)
        }
        .buttonStyle(RowButton(selected: open, radius: 7))
        .help("Usage")
        .accessibilityHint("Shows context and costs")
        .popover(isPresented: $open, arrowEdge: .top) { UsagePanel() }
    }
}

struct UsagePanel: View {
    @Environment(Store.self) private var store
    @State private var stats: TokenStats?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("Usage").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                Spacer()
            }
            .frame(height: 20)
            if let stats, stats.spent > 0 || stats.budget > 0 { MonthBill(stats: stats) }
            Rectangle().fill(Theme.border).frame(height: 1)
            UsageBar(
                name: "Context in this conversation",
                detail: "\(short(store.current.used)) of \(short(store.limit))",
                part: Double(store.current.used) / Double(max(store.limit, 1))
            )
        }
        .font(Theme.small)
        .padding(16)
        .frame(width: 372)
        .task { stats = try? await store.engine.call("stats") }
    }

    private func short(_ tokens: Int) -> String {
        tokens.formatted(.number.notation(.compactName).precision(.fractionLength(0)))
    }
}

struct UsageBar: View {
    let name: String
    let detail: String?
    let part: Double

    var body: some View {
        let part = min(max(part, 0), 1)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text(name).lineLimit(1)
                Spacer(minLength: 4)
                if let detail { Text(detail).foregroundStyle(Theme.muted).lineLimit(1) }
                Text(part.formatted(.percent.precision(.fractionLength(0))))
                    .monospacedDigit()
                    .frame(minWidth: 32, alignment: .trailing)
            }
            Capsule()
                .fill(Theme.track)
                .overlay(alignment: .leading) {
                    GeometryReader { space in
                        Capsule()
                            .fill(part >= 0.9 ? Theme.removed : Theme.accent)
                            .frame(width: part == 0 ? 0 : max(space.size.width * part, 4))
                    }
                }
                .frame(height: 4)
        }
        .accessibilityElement(children: .combine)
    }
}
