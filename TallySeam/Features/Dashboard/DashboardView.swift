import SwiftUI
import SwiftData

struct DashboardView: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \MoneyTransaction.transactionDate, order: .reverse) private var transactions: [MoneyTransaction]
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(filter: #Predicate<RecurringBill> { $0.isActive }, sort: \RecurringBill.nextDueDate) private var bills: [RecurringBill]
    @Query private var budgets: [Budget]
    @Query private var settings: [AppSettings]
    @Query private var classifications: [TransactionClassification]
    @Query private var paymentMethods: [PaymentMethod]
    @Query private var statementLines: [StatementTransaction]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @Query private var reserves: [SpendingReserve]
    @ReportingLedger private var reportingLedger
    @AppStorage(AllowancePreferences.showOnHomeKey) private var showAllowance = true
    @AppStorage(AllowancePreferences.rolloverKey) private var allowanceRollover: AllowanceRolloverMode = .off
    @AppStorage(AllowancePreferences.includeBillsKey) private var allowanceIncludesBills = true
    @State private var showAccountSetup = false
    @State private var showCheckIn = false
    @State private var showScreenshots = false
    @State private var showVoice = false
    @State private var capture = FinancialInboxCapture()
    @State private var model = DashboardViewModel()
    @State private var editorRoute: TransactionEditorRoute?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        let allRecords = transactions.map(\.record)
        // Split expenses count only the user's share; repayments received aren't income.
        let personal = SplitMath.personalRecords(allRecords, splits: splitShares.map(\.value), ledger: splitLedger.map(\.value))
        // Confirmed purposes: money moved, lent, borrowed or paid toward principal is not spending or income.
        let records = LedgerReporting.reportingRecords(personal, ledger: reportingLedger)
        // Budgets and the allowance count a loan payment in full: the money has left the plan.
        let planRecords = LedgerReporting.reportingRecords(personal, ledger: reportingLedger, mode: .cashPlan)
        let summary = model.summary(records: records, currencyCode: currency, finance: app.finance)
        // Reuse the records built above instead of building a second record per transaction.
        let monthTransactions = zip(transactions, allRecords)
            .filter { model.range.contains($0.1.reportingDate(in: app.finance.calendar)) }
            .map { $0.0 }
        let categoryByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })

        NavigationStack {
            ScrollView {
                VStack(spacing: Theme.spacing) {
                    monthSelector
                    // Someone with no transactions yet sees how to add the first one before four $0.00 tiles.
                    if transactions.isEmpty { todaySection }
                    summaryGrid(summary)
                    if summary.excludedOtherCurrencyCount > 0 {
                        Label("\(summary.excludedOtherCurrencyCount) transactions in other currencies are not included.",
                              systemImage: "info.circle")
                            .font(.footnote).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    // Your Daily Tally, Tally Rings and Tally Confidence, once: here, or above for someone new.
                    if !transactions.isEmpty { todaySection }
                    if let allowance = allowanceReport(records: planRecords) {
                        DailyAllowanceCard(report: allowance)
                    }
                    quickActions
                    // Someone new sets up cards and cash first; later the prompt waits below what they came to see.
                    if paymentMethods.isEmpty && transactions.isEmpty { accountSetupPrompt }
                    billsSection
                    recentSection(monthTransactions, categoryByID: categoryByID)
                    if paymentMethods.isEmpty && !transactions.isEmpty { accountSetupPrompt }
                    budgetsSection(records: planRecords, categoryByID: categoryByID)
                    spendingSection(records: records, categories: categories)
                    cashFlowSection(records: records)
                    NetWorthCard(currencyCode: currency) { showCheckIn = true }
                    OwedToMeCard(currencyCode: currency)
                }
                .padding(.horizontal)
                .padding(.bottom, Theme.spacing)
            }
            .brandScreen()
            .navigationTitle("Home")
            .onPossibleNewDay { model.followToday() }
            .sheet(item: $editorRoute) { TransactionEditorView(route: $0) }
            .sheet(isPresented: $showAccountSetup) { AccountSetupView() }
            .sheet(isPresented: $showCheckIn) { MonthlyCheckInView() }
        }
    }

    /// Today's allowance in the preferred currency, only when there's an overall budget for it and the
    /// card isn't hidden. Always about today, whichever month is selected above.
    private func allowanceReport(records: [TransactionRecord]) -> DailyAllowanceReport? {
        guard showAllowance else { return nil }
        let calendar = app.finance.calendar
        let now = Date.now
        let budgetRecords = budgets.map(\.record)
        guard DailyAllowanceService.overallBudget(budgetRecords, currencyCode: currency, month: now, calendar: calendar) != nil else { return nil }
        return DailyAllowanceService.reports(records: records, budgets: budgetRecords, bills: bills.map(\.allowanceInput),
                                             reserves: reserves.map(\.record), preferredCurrency: currency, now: now, calendar: calendar,
                                             rollover: allowanceRollover,
                                             includeBills: allowanceIncludesBills)
            .first { $0.currencyCode == currency && $0.state == .measured }
    }

    private var todaySection: some View {
        HomeTodaySection(transactionCount: transactions.count, statementLineCount: statementLines.count,
                         period: model.range, periodTitle: model.monthTitle)
    }

    private var monthSelector: some View {
        HStack {
            Button { withAnimation { model.moveMonth(by: -1) } } label: {
                Image(systemName: "chevron.left")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Previous month")
            Spacer()
            // One line at every text size: at the largest sizes it shrinks rather than hyphenating ("Decem-ber").
            Text(model.monthTitle).font(.headline).lineLimit(1).minimumScaleFactor(0.5)
            Spacer()
            Button { withAnimation { model.moveMonth(by: 1) } } label: {
                Image(systemName: "chevron.right")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Next month")
        }
        .hero()
    }

    private func summaryGrid(_ s: PeriodSummary) -> some View {
        let ratio = s.expenseToIncomeRatio.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—"
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: SummaryCard.columnCount(for: dynamicTypeSize))
        return LazyVGrid(columns: columns, spacing: 12) {
            SummaryCard(title: "Income", value: CurrencyMath.format(s.incomeMinorUnits, currencyCode: currency),
                        systemImage: "arrow.down.circle.fill", tint: Theme.income)
            SummaryCard(title: "Expenses", value: CurrencyMath.format(s.expenseMinorUnits, currencyCode: currency),
                        systemImage: "arrow.up.circle.fill", tint: Theme.expense)
            SummaryCard(title: "Net Cash Flow", value: CurrencyMath.format(s.netCashFlowMinorUnits, currencyCode: currency),
                        systemImage: "equal.circle.fill", tint: Theme.net)
            SummaryCard(title: "Spent of Income", value: ratio, systemImage: "percent", tint: Theme.warning)
        }
    }

    private var accountSetupPrompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Add your cards and cash", systemImage: "creditcard.and.123").font(.headline)
            Text("See spending by debit card, credit card, cash, or whatever you use.")
                .font(.subheadline).foregroundStyle(.secondary)
            Button { showAccountSetup = true } label: {
                Text("Set Up Accounts").foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Four ways to record, as an even 2 × 2 grid (one column at accessibility text sizes). Phase 19 replaced two
    /// uneven rows. Each opens a review before anything is saved.
    private var quickActions: some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 12) {
            quickAction("Add", systemImage: "plus.circle.fill", prominent: true) { app.presentQuickCapture() }
                .accessibilityLabel("Add")
                .accessibilityHint("Quick Add: amount, category, save.")
            receiptAction
            // Momentum Phase 8: payment confirmations, read on this iPhone and reviewed before anything is saved.
            quickAction("Screenshot", systemImage: "rectangle.on.rectangle") { showScreenshots = true }
                .accessibilityLabel("Import Payment Screenshot")
                .accessibilityHint("Pick screenshots in the photo picker. Nothing is saved until you review each one.")
            // Momentum Phase 9: Tally Voice.
            quickAction("Speak", systemImage: "mic.fill") { showVoice = true }
                .accessibilityLabel("Speak or Type an Entry")
                .accessibilityHint("Recognized on this iPhone. Nothing is saved until you review it.")
        }
        .screenshotImport(isPresented: $showScreenshots, currency: currency)
        .tallyVoice(isPresented: $showVoice, currency: currency)
        .financialInboxCapture($capture, currency: currency)
    }

    /// A receipt is scanned or picked right here and opens for review; Home stays behind it.
    private var receiptAction: some View {
        ReceiptCaptureMenu(capture: $capture) {
            Label("Receipt", systemImage: "doc.viewfinder")
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .disabled(capture.isProcessing)
        .accessibilityLabel("Import Receipt")
        .accessibilityHint("Take or choose a photo. Nothing is recorded until you review it.")
    }

    @ViewBuilder
    private func quickAction(_ title: String, systemImage: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        let label = Label(title, systemImage: systemImage)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
            .frame(maxWidth: .infinity, minHeight: 44)
        if prominent {
            Button(action: action) { label.foregroundStyle(Theme.onBrand) }
                .buttonStyle(.borderedProminent)
                .tint(Theme.brand)
                .controlSize(.large)
        } else {
            Button(action: action) { label }
                .buttonStyle(.bordered)
                .controlSize(.large)
        }
    }

    private func spendingSection(records: [TransactionRecord], categories: [SpendingCategory]) -> some View {
        let totals = app.finance.expensesByCategory(records, in: model.range, currencyCode: currency)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Spending Breakdown").font(.headline)
            if totals.isEmpty {
                Text("No spending recorded for \(model.monthTitle).")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                CategoryChart(slices: ChartSlices.categories(totals, categories: categories), currencyCode: currency)
            }
        }
        .card()
    }

    private func cashFlowSection(records: [TransactionRecord]) -> some View {
        let flows = app.finance.monthlyFlows(records, endingWith: model.selectedMonth, count: 6, currencyCode: currency)
        let hasData = flows.contains { $0.incomeMinorUnits != 0 || $0.expenseMinorUnits != 0 }
        return VStack(alignment: .leading, spacing: 12) {
            Text("Cash Flow").font(.headline)
            Text("Income and expenses, last 6 months").font(.caption).foregroundStyle(.secondary)
            if hasData {
                MonthlyCashFlowChart(flows: flows, currencyCode: currency)
            } else {
                Text("No income or expenses in the last 6 months.")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .card()
    }

    @ViewBuilder
    private func recentSection(_ items: [MoneyTransaction], categoryByID: [UUID: SpendingCategory]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recent Transactions").font(.headline)
                Spacer()
                Button { app.selectedTab = .transactions } label: { AllLinkLabel() }
                    .accessibilityLabel("All transactions")
                    .accessibilityIdentifier("home.recent.all")
            }
            if items.isEmpty {
                Text("No transactions recorded for \(model.monthTitle).")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                let purposes = Dictionary(classifications.map { ($0.transactionId, $0.purposeRaw) }, uniquingKeysWith: { a, _ in a })
                ForEach(items.prefix(5)) { t in
                    NavigationLink { TransactionDetailView(transactionID: t.id) } label: {
                        TransactionRow(transaction: t, category: t.categoryId.flatMap { categoryByID[$0] },
                                       purpose: purposes[t.id].flatMap(TransactionPurpose.init(rawValue:)))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("home.recent.row")
                }
            }
        }
        .card()
    }

    private var billsSection: some View {
        let now = Date.now
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(BillSchedule.homeTitle(dueDates: bills.map(\.nextDueDate), now: now, calendar: app.finance.calendar)).font(.headline)
                Spacer()
                NavigationLink { BillsView() } label: { AllLinkLabel() }
                    .accessibilityLabel("All bills")
            }
            if bills.isEmpty {
                Text("No bills yet. Unpaid bills are tracked separately and never counted as spending.")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                ForEach(bills.prefix(3)) { bill in
                    NavigationLink { BillDetailView(bill: bill) } label: {
                        BillRow(bill: bill, now: now).frame(minHeight: 44).contentShape(Rectangle())
                    }
                        .buttonStyle(.plain)
                }
            }
        }
        .card()
    }

    @ViewBuilder
    private func budgetsSection(records: [TransactionRecord], categoryByID: [UUID: SpendingCategory]) -> some View {
        let progress = app.budgetCalculator.progress(budgets: budgets.map(\.record), records: records, month: model.range.start)
        if !progress.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Budget Progress").font(.headline)
                    Spacer()
                    NavigationLink { BudgetsView() } label: { AllLinkLabel() }
                        .accessibilityLabel("All budgets")
                }
                ForEach(progress.prefix(3)) { p in
                    NavigationLink { BudgetsView() } label: {
                        BudgetProgressRow(progress: p, name: BudgetsView.name(p.budget, categoryByID.mapValues(\.name)))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .card()
        }
    }
}

/// "All" at the end of a Home section header, with a 44-point tap area (the bare text was 17 × 18 points).
struct AllLinkLabel: View {
    var body: some View {
        Text("All")
            .font(.subheadline)
            .frame(minWidth: 44, minHeight: 44, alignment: .trailing)
            .contentShape(Rectangle())
    }
}
