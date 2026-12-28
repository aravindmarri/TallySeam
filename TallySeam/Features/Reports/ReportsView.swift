import SwiftUI
import SwiftData

struct ReportsView: View {
    @Environment(AppContainer.self) private var app
    @Query private var transactions: [MoneyTransaction]
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    @Query private var settings: [AppSettings]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @ReportingLedger private var reportingLedger
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var model = ReportsViewModel()

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    /// A total or an allowance from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_transactions.fetchError, _splitShares.fetchError, _splitLedger.fetchError, $reportingLedger)
    }

    var body: some View {
        NavigationStack {
            Group {
                if transactions.isEmpty {
                    EmptyStateView(title: "No Data to Report",
                                   systemImage: "chart.bar.xaxis",
                                   message: "Reports are calculated from your recorded transactions. Add income or expenses to see them here.")
                } else {
                    let ledger = reportingLedger
                    let personal = SplitMath.personalRecords(transactions.map(\.record), splits: splitShares.map(\.value), ledger: splitLedger.map(\.value))
                    let snap = model.snapshot(records: LedgerReporting.reportingRecords(personal, ledger: ledger), currencyCode: currency, finance: app.finance)
                    let flow = LedgerReporting.cashFlow(personal, ledger: ledger, in: snap.range, currencyCode: currency, calendar: app.finance.calendar)
                    ScrollView {
                        CardStack {
                            periodPicker.spansColumns()
                            // Phase 13: computed only when opened.
                            InsightsEntryCard()
                            // Phase 15: each currency, the user's own rates and money sent abroad.
                            TallyGlobalEntryCard()
                            // Phase 17: a short story of the week, month or year so far.
                            WrappedEntryCard()
                            summaryCard(snap)
                            if flow.hasDetail { CashFlowBreakdownCard(flow: flow) }
                            LoansEntryCard()
                            if snap.summary.transactionCount == 0 {
                                Text("No \(currency) transactions in this period.")
                                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
                                    .frame(maxWidth: .infinity).card()
                            } else {
                                incomeVsExpenses(snap)
                                categorySection(snap)
                                paymentSection(snap)
                                merchantsSection(snap)
                                dailySection(snap)
                            }
                            comparisonSection(snap.monthOverMonth)
                            yearToDateSection(snap.yearToDate)
                            Text("Net cash flow is income minus expenses for the period. It is not your bank balance or net worth. Transfers, including credit-card payments, are not counted. When you confirm what a transaction was for, loan principal, money you lent or borrowed, reimbursements and moves between your own accounts are left out of income and expenses.")
                                .font(.footnote).foregroundStyle(Theme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .spansColumns()
                        }
                        .padding(.horizontal)
                        .padding(.bottom, Theme.spacing)
                        .motion(.content, value: model.period)
                    }
                }
            }
            .brandScreen()
            .unavailable(when: cannotRead)
            .navigationTitle("Reports")
        }
    }

    // MARK: Sections

    private var periodChoices: some View {
        ForEach(ReportPeriod.allCases) { Text($0.displayName).tag($0) }
    }

    private var periodPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            if dynamicTypeSize.isAccessibilitySize {
                // A menu picker cuts off a name that needs two lines.
                Menu {
                    Picker("Period", selection: $model.period) { periodChoices }
                } label: {
                    Label(model.period.displayName, systemImage: "chevron.up.chevron.down")
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, minHeight: Theme.minTapTarget, alignment: .leading)
                }
                .accessibilityLabel("Period")
                .accessibilityValue(model.period.displayName)
            } else {
                Picker("Period", selection: $model.period) { periodChoices }
                    .pickerStyle(.menu)
            }
            if model.period == .custom {
                DateRow("From", date: $model.customStart)
                DateRow("To", date: $model.customEnd)
            }
        }
        .card()
    }

    private func summaryCard(_ s: ReportSnapshot) -> some View {
        let lastDay = s.range.end.addingTimeInterval(-1)
        return VStack(alignment: .leading, spacing: 12) {
            Text("\(s.range.start.formatted(date: .abbreviated, time: .omitted)) – \(lastDay.formatted(date: .abbreviated, time: .omitted))")
                .font(.caption).foregroundStyle(Theme.textSecondary)
            row("Income", s.summary.incomeMinorUnits, Theme.income)
            row("Expenses", s.summary.expenseMinorUnits, Theme.expense)
            Divider()
            row("Net cash flow", s.summary.netCashFlowMinorUnits, Theme.textPrimary).fontWeight(.semibold)
            if s.summary.excludedOtherCurrencyCount > 0 {
                Text("Not included: \(s.summary.excludedOtherCurrencyCount.counted("transaction")) in other currencies.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
        .card()
    }

    private func incomeVsExpenses(_ s: ReportSnapshot) -> some View {
        section("Monthly Income vs. Expenses") {
            MonthlyCashFlowChart(flows: s.monthly, currencyCode: currency)
        }
    }

    private func categorySection(_ s: ReportSnapshot) -> some View {
        section("Spending by Category") {
            if s.byCategory.isEmpty { emptyLine("No spending in this period.") }
            else { CategoryChart(slices: ChartSlices.categories(s.byCategory, categories: categories), currencyCode: currency) }
        }
    }

    private func paymentSection(_ s: ReportSnapshot) -> some View {
        section("Spending by Payment Method") {
            if s.byPaymentMethod.isEmpty { emptyLine("No spending in this period.") }
            else { RankedBarChart(slices: ChartSlices.paymentMethods(s.byPaymentMethod, methods: methods), currencyCode: currency) }
        }
    }

    private func merchantsSection(_ s: ReportSnapshot) -> some View {
        section("Top Merchants") {
            if s.topMerchants.isEmpty { emptyLine("No merchants in this period.") }
            else {
                VStack(spacing: 12) {
                    ForEach(Array(s.topMerchants.enumerated()), id: \.element.id) { i, m in
                        HStack {
                            Text("\(i + 1)").font(.caption.weight(.bold)).foregroundStyle(Theme.textSecondary).frame(width: 18)
                            VStack(alignment: .leading) {
                                Text(m.name).titleLine()
                                Text("\(m.count) transaction\(m.count == 1 ? "" : "s")").font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                            Spacer()
                            Text(CurrencyMath.format(m.minorUnits, currencyCode: currency)).monospacedDigit()
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func dailySection(_ s: ReportSnapshot) -> some View {
        section("Daily Spending") {
            DailySpendingChart(days: s.daily, currencyCode: currency)
        }
    }

    private func comparisonSection(_ c: PeriodComparison) -> some View {
        section("This Month vs. Last Month") {
            VStack(spacing: 12) {
                comparisonRow("Income", current: c.current.incomeMinorUnits, previous: c.previous.incomeMinorUnits,
                              change: c.incomeChange, higherIsGood: true)
                comparisonRow("Expenses", current: c.current.expenseMinorUnits, previous: c.previous.expenseMinorUnits,
                              change: c.expenseChange, higherIsGood: false)
            }
        }
    }

    private func yearToDateSection(_ s: PeriodSummary) -> some View {
        section("Year to Date") {
            VStack(spacing: 12) {
                row("Income", s.incomeMinorUnits, Theme.income)
                row("Expenses", s.expenseMinorUnits, Theme.expense)
                row("Net cash flow", s.netCashFlowMinorUnits, Theme.textPrimary)
                if let ratio = s.expenseToIncomeRatio {
                    AmountRow(label: "Spent of income", amount: ratio.formatted(.percent.precision(.fractionLength(0))), labelStyle: Theme.textPrimary)
                }
            }
        }
    }

    // MARK: Building blocks

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .card()
    }

    private func emptyLine(_ text: String) -> some View {
        Text(text).font(.subheadline).foregroundStyle(Theme.textSecondary)
    }

    private func row(_ label: String, _ minor: Int64, _ tint: Color) -> some View {
        AmountRow(label: label, amount: CurrencyMath.format(minor, currencyCode: currency), amountStyle: tint, labelStyle: Theme.textPrimary)
    }

    private func comparisonRow(_ label: String, current: Int64, previous: Int64, change: Decimal?, higherIsGood: Bool) -> some View {
        let changeText = change.map { $0.formatted(.percent.precision(.fractionLength(0)).sign(strategy: .always())) } ?? "—"
        let isUp = (change ?? 0) > 0
        let good = change == nil || change == 0 ? nil : (isUp == higherIsGood)
        return HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                Text("Last month \(CurrencyMath.format(previous, currencyCode: currency))").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(CurrencyMath.format(current, currencyCode: currency)).monospacedDigit()
                Label(changeText, systemImage: good == nil ? "arrow.right" : isUp ? "arrow.up.right" : "arrow.down.right")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(good == nil ? Theme.textSecondary : (good! ? Theme.income : Theme.expense))
                    .labelStyle(.titleAndIcon)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
