import SwiftUI

struct ModelPage: View {
    @Environment(Store.self) private var store
    @State private var picked: String?
    let family: ShelfFamily

    var body: some View {
        VStack(spacing: 0) {
            Header {
                HStack(spacing: 6) {
                    Button("Model library") { store.go(.shelf) }.buttonStyle(.plain).foregroundStyle(Theme.muted)
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.faint)
                    Text(family.title).lineLimit(1)
                }
            } trailing: {}
            Rectangle().fill(Theme.divider).frame(height: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    HStack(alignment: .bottom, spacing: 20) {
                        FamilyWeight(family: family, side: 72)
                        VStack(alignment: .leading, spacing: 6) {
                            HStack(alignment: .firstTextBaseline, spacing: 11) {
                                Text(family.title).font(.system(size: 34, weight: .semibold, design: .rounded)).accessibilityAddTraits(.isHeader)
                                Text(family.maker).font(.system(size: 15)).foregroundStyle(Theme.muted)
                            }
                            Text(family.about + ". " + skills)
                                .font(.system(size: 14.5))
                                .foregroundStyle(Theme.muted)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if let size = chosen {
                        ShelfStage(family: family, size: size) { picked = $0.id }
                        ModelAnswer(family: family, size: size) { picked = $0.id }
                        if size.runs { ShelfPace(family: family, size: size).id(size.id) }
                        ModelFacts(size: size)
                    }
                }
                .frame(maxWidth: 820, alignment: .leading)
                .padding(28)
                .frame(maxWidth: .infinity)
            }
        }
        .task { await store.refreshShelf() }
    }

    private var chosen: ShelfSize? {
        family.sizes.first { $0.id == picked } ?? family.sizes.first { Shelf.shared.pulls[$0.id] != nil }
            ?? family.sizes.last { $0.received > 0 } ?? family.best ?? family.sizes.first
    }

    private var skills: String {
        let words = [
            family.tags.contains("vision") && !family.about.contains("see") ? "sees images" : nil,
            family.tags.contains("thinking") && !family.about.contains("hinks") ? "thinks before it answers" : nil,
            family.tags.contains("tools") ? "can use tools, so it works on your files" : "chats only, without tools",
        ].compactMap { $0 }
        let text = words.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }
}

struct ModelAnswer: View {
    @Environment(Store.self) private var store
    @State private var removing = false
    let family: ShelfFamily
    let size: ShelfSize
    let pick: (ShelfSize) -> Void

    var body: some View {
        let pull = Shelf.shared.pulls[size.id]
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .center, spacing: 20) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(size.label) \(size.fit.verdict.short)")
                        .font(.system(size: 26, weight: .semibold, design: .rounded))
                        .contentTransition(.opacity)
                    Text(detail).foregroundStyle(Theme.muted).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) { buttons(pull) }.fixedSize()
            }
            if let pull {
                VStack(alignment: .leading, spacing: 8) {
                    ProgressView(value: pull.share).tint(Theme.accent)
                    Text(progress(pull)).font(Theme.small).foregroundStyle(Theme.muted).monospacedDigit()
                }
            }
        }
        .confirmationDialog("Remove \(family.title) \(size.label)?", isPresented: $removing) {
            Button("Remove", role: .destructive) { Task { await store.removeModel(size) } }
        } message: {
            Text("This frees \(max(size.received, 0).gigabytes). You can download it again later.")
        }
    }

    @ViewBuilder private func buttons(_ pull: Pull?) -> some View {
        if let pull {
            Button(pull.pausing ? "Pausing…" : "Pause") { Task { await store.pausePull(size) } }
                .buttonStyle(PillButton(large: true))
                .disabled(pull.pausing)
        } else if size.ready {
            Button("Remove") { removing = true }.buttonStyle(PillButton(large: true))
            if size.runs { Button("Start a chat") { store.useModel(size) }.buttonStyle(PillButton(prominent: true, large: true)) }
        } else if size.received > 0 {
            Button("Remove") { removing = true }.buttonStyle(PillButton(large: true))
            if size.runs {
                Button("Continue, \((size.bytes - size.received).gigabytes) left") { store.pull(size) }
                    .buttonStyle(PillButton(prominent: true, large: true))
            }
        } else if size.runs {
            Button("Download, \(size.bytes.gigabytes)") { store.pull(size) }.buttonStyle(PillButton(prominent: true, large: true))
        } else if let best = family.best {
            Button("Try \(best.label) instead") { pick(best) }.buttonStyle(PillButton(large: true))
        }
    }

    private var detail: String {
        let fit = size.fit
        if Shelf.shared.mac?.supported == false { return "Models from the library need a Mac with Apple silicon." }
        if fit.verdict == .no {
            let start = "It needs \(fit.need.gigabytes) of memory, and this Mac can give a model \(fit.room.gigabytes)."
            guard let memory = ShelfMac.needed(for: fit.need) else { return start + " No Mac has enough for it." }
            return start + " A Mac with \(memory) GB can run it."
        }
        let speed = max(1, Int(fit.speed.rounded()))
        let pace = fit.measured ? "\(speed) tokens a second, measured here." : "About \(speed) tokens a second, an estimate until your first chat."
        let memory = "Uses \(fit.need.gigabytes) of \(fit.room.gigabytes) for models."
        return "\(pace) \(memory)" + (fit.verdict == .tight ? " Close other big apps first." : "")
    }

    private func progress(_ pull: Pull) -> String {
        let parts = [
            "\(pull.received.gigabytes) of \(pull.total.gigabytes)",
            pull.rate > 0 ? "\(Int(pull.rate / 1e6)) MB a second" : nil, pull.left,
        ]
        return parts.compactMap { $0 }.joined(separator: ", ")
    }
}

struct ModelFacts: View {
    let size: ShelfSize

    var body: some View {
        VStack(spacing: 0) {
            if size.runs { fact("Remembers in one chat", "\(size.fit.context.formatted(.number.locale(Locale(identifier: "en_US")))) tokens") }
            fact("License", size.license == "other" ? "The maker’s own terms" : size.license)
            HStack {
                Text("Files").foregroundStyle(Theme.muted)
                Spacer()
                if let page = URL(string: size.page) { Link("Hugging Face", destination: page).foregroundStyle(Theme.text).underline() }
            }
            .frame(minHeight: 40)
        }
        .padding(.top, 4)
    }

    private func fact(_ name: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                Text(name).foregroundStyle(Theme.muted)
                Spacer()
                Text(value)
            }
            .frame(minHeight: 40)
            Rectangle().fill(Theme.divider).frame(height: 1)
        }
    }
}
