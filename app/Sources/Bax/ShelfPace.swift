import SwiftUI

struct ShelfPace: View {
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var start = Date.now.addingTimeInterval(1.1)
    @State private var done = false
    let family: ShelfFamily
    let size: ShelfSize

    var body: some View {
        let text = words
        let speed = max(0.5, size.fit.speed)
        let length = Double(text.count) / (speed * 4)
        HStack(alignment: .top, spacing: 16) {
            Group {
                if done || still {
                    GhostFrame(pixel: 2.5, mood: .idle, gaze: .zero, tick: 1).frame(width: 40, height: 47.5)
                } else {
                    Ghost(pixel: 2.5, mood: .speaking)
                }
            }
            .accessibilityHidden(true)
            .padding(.top, 8)
            VStack(alignment: .leading, spacing: 10) {
                TimelineView(.animation(minimumInterval: 1.0 / 20, paused: done || still)) { context in
                    let shown = done || still ? text.count : min(text.count, max(0, Int(context.date.timeIntervalSince(start) * speed * 4)))
                    let cut = text.index(text.startIndex, offsetBy: shown)
                    Text("\(Text(verbatim: String(text[..<cut])))\(Text(verbatim: String(text[cut...])).foregroundStyle(.clear))")
                        .font(.system(size: 14.5))
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityLabel(text)
                HStack(spacing: 10) {
                    Text(size.fit.measured ? "Real speed, measured on this Mac" : "Written at the speed you can expect here").foregroundStyle(Theme.muted)
                    if done, !still {
                        Button("Play again") {
                            start = .now
                            done = false
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(Theme.accent)
                    }
                }
                .font(Theme.small)
            }
            .padding(18)
            .background(Theme.card, in: .rect(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.border) }
        }
        .task(id: start) {
            try? await Task.sleep(for: .seconds(max(0, start.timeIntervalSinceNow) + length + 0.1))
            if !Task.isCancelled { done = true }
        }
    }

    private var words: String {
        let speed = max(1, Int(size.fit.speed.rounded()))
        let work = family.tags.contains("tools")
            ? "Ask me to read your files, fix some code or explain a letter."
            : "Ask me a question, or give me a text to shorten or translate."
        return "Hi, I’m \(family.title) \(size.label). This is how fast I write on your Mac, about \(speed) tokens a second. "
            + "\(work) I stay on this computer, so I answer even without the internet."
    }
}
