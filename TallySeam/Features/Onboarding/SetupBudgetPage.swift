import SwiftUI
import SwiftData

/// "How much would you like to spend each month?" The same budgets as in Settings > Budgets, with a preview worked out by the
/// Daily Allowance itself.
struct SetupBudgetPage: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Bindable var model: SetupModel
    @FocusState private var typing: Field?
    @State private var showsAdvanced = false
    @State private var showsAllCategories = false

    private enum Field: Hashable { case monthly, category(UUID) }

    private var budget: SetupBudget { model.draft.budget }
    private var currency: String { model.draft.currency }
    private var hasMonthly: Bool { budget.savedBudget(for: nil, currency: currency) != nil }
    private var expenseCategories: [SpendingCategory] { categories.filter { $0.kind == .expense } }

    var body: some View {
        SetupPage(model: model, section: .budget, title: "How much would you like to spend each month?",
                  text: "Set a monthly spending limit to see how much you have left and plan your daily spending.", isTyping: typing != nil) {
            Section {
                SetupChoiceRow(title: hasMonthly ? "Review My Monthly Budget" : "Set My Monthly Budget",
                               detail: hasMonthly ? "You already have one. It stays as it is unless you change it here." : nil,
                               systemImage: "gauge.with.dots.needle.33percent", isOn: budget.setsMonthly) {
                    typing = nil
                    withMotion(.expand) { model.draft.budget.toggleMonthly(currency: currency) }
                }
                .accessibilityIdentifier("setup.budget.monthly")
                if budget.setsMonthly { monthlyRows }
                SetupChoiceRow(title: "Set Up Category Budgets", detail: "A limit for groceries, dining and so on", systemImage: "square.grid.2x2", isOn: budget.setsCategories) {
                    typing = nil
                    withMotion(.expand) { model.draft.budget.toggleCategories(currency: currency) }
                }
                .accessibilityIdentifier("setup.budget.categories")
                if budget.setsCategories { categoryRows }
                SetupChoiceRow(title: "I'll Decide Later", systemImage: "clock", isOn: !budget.setsMonthly && !budget.setsCategories, isExclusive: true) {
                    typing = nil
                    withMotion(.expand) { model.draft.budget.decideLater() }
                }
                .accessibilityIdentifier("setup.budget.later")
            } footer: {
                Text("A budget is a limit you choose. It has nothing to do with your income, and TallySeam doesn't ask what you earn.")
            }
            if budget.setsMonthly || hasMonthly { advancedSection }
        }
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { typing = nil }
            }
        }
    }

    @ViewBuilder
    private var monthlyRows: some View {
        VStack(alignment: .leading, spacing: Space.xs) {
            amountField("Monthly budget", text: $model.draft.budget.monthlyText, field: .monthly)
                .font(Typography.cardAmount)
            if let problem = budget.problem(with: budget.monthlyText, currency: currency) { problemText(problem) }
        }
        if let preview = SetupBudgetPreview(monthlyMinorUnits: budget.monthlyAmount(currency: currency), currency: currency, now: .now, calendar: app.finance.calendar) {
            VStack(alignment: .leading, spacing: Space.xxs) {
                AdaptiveRow {
                    Text("Estimated daily allowance")
                } trailing: {
                    Text(CurrencyMath.format(preview.perDayMinorUnits, currencyCode: currency)).font(Typography.cardAmount).amountLine()
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("setup.budget.preview")
                Text(preview.explanation(calendar: app.finance.calendar)).font(Typography.helper).foregroundStyle(Theme.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        if hasMonthly {
            Text("A new limit also applies to earlier months.").font(Typography.helper).foregroundStyle(Theme.textSecondary)
        }
    }

    @ViewBuilder
    private var categoryRows: some View {
        let all = expenseCategories
        let shown = showsAllCategories ? all : Array(all.prefix(5))
        // One that has a limit already is never out of sight.
        ForEach(all.filter { c in shown.contains { $0.id == c.id } || !(budget.categoryTexts[c.id] ?? "").isEmpty }) { category in
            VStack(alignment: .leading, spacing: Space.xxs) {
                amountField(category.name, text: Binding(get: { budget.categoryTexts[category.id] ?? "" }, set: { model.draft.budget.categoryTexts[category.id] = $0 }),
                            field: .category(category.id))
                if let problem = budget.problem(with: budget.categoryTexts[category.id] ?? "", currency: currency) { problemText(problem) }
            }
        }
        if all.count > 5, !showsAllCategories {
            Button { withMotion(.expand) { showsAllCategories = true } } label: { Label("Show All Categories", systemImage: "chevron.down") }
                .accessibilityIdentifier("setup.budget.allCategories")
        }
        if budget.categoriesExceedMonthly(currency: currency) {
            Label("Together these are more than your monthly budget. That's fine if you mean it: each limit is counted by itself.", systemImage: "info.circle")
                .font(Typography.helper).foregroundStyle(Theme.textSecondary)
        }
    }

    private var advancedSection: some View {
        Section {
            ExpandableSection("Daily Allowance Options", isExpanded: $showsAdvanced, identifier: "setup.budget.options") {
                Toggle("Set Aside Upcoming Bills", isOn: $model.draft.budget.includesBills).accessibilityIdentifier("setup.budget.bills")
                Picker("At Month's End", selection: $model.draft.budget.rollover) {
                    ForEach(AllowanceRolloverMode.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show Daily Allowance on Home", isOn: $model.draft.budget.showsOnHome).accessibilityIdentifier("setup.budget.onHome")
            }
        }
    }

    private func amountField(_ title: String, text: Binding<String>, field: Field) -> some View {
        TextRow(title) { stacked in
            HStack(spacing: Space.xs) {
                TextField("Amount", text: text)
                    .keyboardType(CurrencyMath.exponent(for: currency) == 0 ? .numberPad : .decimalPad)
                    .multilineTextAlignment(stacked ? .leading : .trailing)
                    .monospacedDigit()
                    .focused($typing, equals: field)
                    .accessibilityLabel("\(title), \(currency)")
                    .accessibilityIdentifier(field == .monthly ? "setup.budget.amount" : "setup.budget.category")
                Text(currency).font(Typography.secondary).foregroundStyle(Theme.textSecondary).accessibilityHidden(true)
            }
        }
    }

    private func problemText(_ problem: SetupBudget.Problem) -> some View {
        Label(problem.localizedDescription, systemImage: "exclamationmark.circle").font(Typography.helper).foregroundStyle(Theme.expense)
            .fixedSize(horizontal: false, vertical: true)
    }
}
