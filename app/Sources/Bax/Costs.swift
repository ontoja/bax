import SwiftUI

nonisolated enum Money {
    static func text(_ dollars: Double) -> String {
        if dollars > 0, dollars < 0.01 { return "under $0.01" }
        return dollars.formatted(.currency(code: "USD").locale(Locale(identifier: "en_US")))
    }

    static func limit(_ dollars: Double) -> String {
        dollars.formatted(.currency(code: "USD").precision(.fractionLength(dollars.rounded() == dollars ? 0 : 2)).locale(Locale(identifier: "en_US")))
    }

    static func parse(_ text: String) -> Double? {
        let plain = text.replacing("$", with: "").replacing(",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let value = Double(plain), value.isFinite, (1 ... 100_000).contains(value) else { return nil }
        return (value * 100).rounded() / 100
    }

    static func warning(spent: Double, budget: Double, stop: Bool) -> String {
        guard spent >= budget else { return "API keys have used \(text(spent)) of this month’s \(limit(budget))." }
        return "API keys have reached this month’s limit of \(limit(budget)). " + (stop ? "Models from API keys are paused until you raise it in Settings, under Usage." : "They still work, because the limit only warns you.")
    }
}

struct MonthBill: View {
    let stats: TokenStats

    var body: some View {
        if stats.budget > 0 {
            UsageBar(name: "API keys this month", detail: "\(Money.text(stats.spent)) of \(Money.limit(stats.budget))", part: stats.spent / stats.budget)
        } else {
            HStack {
                Text("API keys this month")
                Spacer()
                Text(Money.text(stats.spent)).monospacedDigit().foregroundStyle(Theme.muted)
            }
        }
    }
}

struct CostSettings: View {
    @Environment(Store.self) private var store
    @State private var naming = false
    @State private var typed = ""
    let stats: TokenStats

    private static let choices = [5.0, 10, 20, 50]
    private var budget: Double { store.hello?.budget ?? stats.budget }

    var body: some View {
        SettingsGroup(title: "API keys this month", note: note) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(Money.text(stats.spent)).font(.system(size: 34, weight: .semibold, design: .rounded)).monospacedDigit().contentTransition(.numericText())
                    if budget > 0 { Text("of \(Money.limit(budget))").foregroundStyle(Theme.muted) }
                    Spacer()
                }
                .accessibilityElement(children: .combine)
                if budget > 0 {
                    let part = min(stats.spent / budget, 1)
                    Capsule()
                        .fill(Theme.track)
                        .overlay(alignment: .leading) {
                            GeometryReader { space in
                                Capsule()
                                    .fill(part >= 1 ? Theme.removed : part >= 0.8 ? Theme.waiting : Theme.accent)
                                    .frame(width: part == 0 ? 0 : max(space.size.width * part, 8))
                            }
                        }
                        .frame(height: 8)
                        .accessibilityHidden(true)
                }
            }
            .padding(16)
            ForEach(stats.bills.prefix(6)) { bill in
                HStack {
                    Text(ModelName.short(bill.model)).lineLimit(1).help(bill.model)
                    Spacer()
                    Text(Money.text(bill.cost)).monospacedDigit().foregroundStyle(Theme.muted)
                }
                .font(Theme.small)
                .padding(.horizontal, 16)
                .frame(height: 40)
                .accessibilityElement(children: .combine)
            }
            SettingsRow(title: "Monthly limit", detail: "bax tells you at 80% and at the limit") {
                Menu(budget > 0 ? Money.limit(budget) : "Off") {
                    Button("Off") { set(0) }
                    Divider()
                    ForEach(Self.choices, id: \.self) { value in Button(Money.limit(value)) { set(value) } }
                    Divider()
                    Button("Other…") {
                        typed = budget > 0 ? budget.formatted(.number.grouping(.never).locale(Locale(identifier: "en_US"))) : ""
                        naming = true
                    }
                }
                .menuStyle(.button)
                .buttonStyle(PillButton())
                .fixedSize()
            }
            if budget > 0 {
                SettingsRow(title: "Stop at the limit", detail: "Pauses models from API keys until the next month. Free models and models on this Mac keep working") {
                    Toggle("Stop at the limit", isOn: Binding(get: { store.hello?.budgetStop ?? false }, set: { store.configure(["budget_stop": $0]) }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
            }
        }
        .alert("Monthly limit", isPresented: $naming) {
            TextField("Dollars", text: $typed)
            Button("Save") { if let value = Money.parse(typed) { set(value) } else { store.tell("Type an amount from $1 to $100,000") } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("In US dollars, for all API keys together.")
        }
    }

    private var note: String {
        let base = "An estimate from list prices on models.dev. Free tiers and discounts are not taken off."
        guard !stats.unknown.isEmpty else { return base }
        return base + " No price is known for \(stats.unknown.prefix(3).map { ModelName.short($0) }.formatted(.list(type: .and).locale(Locale(identifier: "en_US"))))."
    }

    private func set(_ value: Double) { store.configure(["budget": value]) }
}
