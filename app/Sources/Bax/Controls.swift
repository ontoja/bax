import SwiftUI

struct SearchField: View {
    let prompt: String
    @Binding var text: String
    var small = false
    var submit: () -> Void = {}

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Theme.muted)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .onSubmit(submit)
                .onKeyPress(.escape) {
                    guard !text.isEmpty else { return .ignored }
                    text = ""
                    return .handled
                }
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.faint) }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear")
            }
        }
        .font(small ? Theme.small : Theme.body)
        .padding(.horizontal, 12)
        .frame(height: small ? 30 : 34)
        .background(Theme.code, in: .capsule)
    }
}

struct PillMenu<Content: View>: View {
    let title: String
    let shown: String
    @ViewBuilder let content: Content

    var body: some View {
        Menu {
            content
        } label: {
            HStack(spacing: 6) {
                Text(shown).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Theme.muted)
            }
        }
        .menuStyle(.button)
        .buttonStyle(PillButton())
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(title)
        .accessibilityValue(shown)
    }
}

struct PillPicker<Value: Hashable>: View {
    let title: String
    let items: [Value]
    @Binding var chosen: Value
    let name: (Value) -> String

    var body: some View {
        PillMenu(title: title, shown: name(chosen)) {
            Picker(title, selection: $chosen) {
                ForEach(items, id: \.self) { Text(name($0)).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }
}

struct SectionTitle: View {
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
    }
}

struct ChoiceMark: View {
    let selected: Bool

    var body: some View {
        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 17))
            .foregroundStyle(selected ? Theme.accent : Theme.faint)
            .frame(width: 20)
            .accessibilityHidden(true)
    }
}
