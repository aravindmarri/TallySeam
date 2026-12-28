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
    @AppStorage(DisplayPrivacy.hideIncomeKey) private var hidesIncome = false
    @AppStorage(PersonalizationStore.goalsKey) private var goals = ""
    @AppStorage(PersonalizationStore.guidanceKey) private var guidance: PersonalizationStore.Guidance = .notStarted
    @State private var showAccountSetup = false
    @State private var showBudget = false
    @State private var showCheckIn = false
    @State private var showScreenshots = false
    @State private var showVoice = false
    @State private var capture = FinancialInboxCapture()
    @State private var model = DashboardViewModel()
    @State private var editorRoute: TransactionEditorRoute?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    /// A month or a year, as it was left: kept with the other settings.
    private var period: DashboardPeriod { settings.first?.selectedDashboardPeriod ?? .month }
    private var text: DashboardPeriodText {
        DashboardPeriodText(period: period, title: model.title(period), isCurrent: model.isCurrent(period), hidesIncome: hidesIncome,
                            calendar: app.finance.calendar)
    }

    /// A total or an allowance from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_transactions.fetchError, _splitShares.fetchError, _splitLedger.fetchError, $reportingLedger, _budgets.fetchError, _bills.fetchError, _reserves.fetchError)
    }

    var body: some View {
        let allRecords = transactions.map(\.record)
        // Split expenses count only the user's share; repayments received aren't income.
        let personal = SplitMath.personalRecords(allRecords, splits: splitShares.map(\.value), ledger: splitLedger.map(\.value))
        // Confirmed purposes: money moved, lent, borrowed or paid toward principal is not spending or income.
        let records = LedgerReporting.reportingRecords(personal, ledger: reportingLedger)
        // Budgets and the allowance count a loan payment in full: the money has left the plan.
        let planRecords = LedgerReporting.reportingRecords(personal, ledger: reportingLedger, mode: .cashPlan)
        let summary = model.summary(records: records, currencyCode: currency, finance: app.finance, period: period)
        // Reuse the records built above instead of building a second record per transaction.
        let recent = model.recent(transactions, records: allRecords, period: period)
        let categoryByID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })

        NavigationStack {
            ScrollView {
                CardStack {
                    HomeGreetingLine().spansColumns()
                    if cannotRead {
                        periodSelector.spansColumns()
                        RecordsUnavailableCard().spansColumns()
                        quickActions.spansColumns()
                    } else {
                        periodSelector.spansColumns()
                        // Someone with no transactions yet sees how to add the first one before four $0.00 tiles.
                        if transactions.isEmpty { todaySection }
                        summaryGrid(summary)
                        if summary.excludedOtherCurrencyCount > 0 {
                            Label(DashboardPeriodText.otherCurrencies(summary.excludedOtherCurrencyCount), systemImage: "info.circle")
                                .font(.footnote).foregroundStyle(Theme.textSecondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        // Recording comes right after the period's figures, near the top at every text size.
                        quickActions
                        // Your Daily Tally, Tally Rings and Tally Confidence, once: here, or above for someone new.
                        if !transactions.isEmpty { todaySection }
                        // What asks for something, then what fits the goals. Each is there only when it applies.
                        StatementFollowUpCard()
                        SetupChecklistCard(hasBudget: !budgets.isEmpty, hasPaymentMethod: !paymentMethods.isEmpty, hasStatement: !statementLines.isEmpty,
                                           addBudget: { showBudget = true }, addPaymentMethod: { showAccountSetup = true })
                        HomeShortcutsCard()
                        // Someone new sets up cards and cash first; later the prompt waits below what they came to see. After
                        // Getting Started the list above has it.
                        if asksForAccounts, transactions.isEmpty { accountSetupPrompt }
                        // The goals decide the order, and only the goals: nothing moves by itself.
                        ForEach(HomeLayout.sections(for: FinancialFocus.decode(goals)), id: \.self) { section in
                            switch section {
                            case .allowance: if let allowance = allowanceReport(records: planRecords) { DailyAllowanceCard(report: allowance) }
                            case .budgets: budgetsSection(records: planRecords, categoryByID: categoryByID)
                            case .netWorth: NetWorthCard(currencyCode: currency) { showCheckIn = true }
                            case .bills: billsSection
                            case .recent:
                                recentSection(recent, categoryByID: categoryByID)
                                if asksForAccounts, !transactions.isEmpty { accountSetupPrompt }
                            case .spending: spendingSection(records: records, categories: categories)
                            case .cashFlow: cashFlowSection(records: records)
                            case .owedToMe: OwedToMeCard(currencyCode: currency)
                            }
                        }
                    }
                }
                .padding(.horizontal)
                .padding(.bottom, Theme.spacing)
            }
            .brandScreen()
            .navigationTitle("Home")
            .onPossibleNewDay { model.followToday(period) }
            .sheet(item: $editorRoute) { TransactionEditorView(route: $0) }
            .sheet(isPresented: $showAccountSetup) { AccountSetupView() }
            .sheet(isPresented: $showBudget) { BudgetEditorView(route: .new(currencyCode: currency)) }
            .sheet(isPresented: $showCheckIn) { MonthlyCheckInView() }
        }
    }

    /// Today's allowance in the preferred currency, only when there's an overall budget for it and the
    /// card isn't hidden. Always about today, whichever month or year is selected above.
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

    private var asksForAccounts: Bool { paymentMethods.isEmpty && guidance == .notStarted }

    private var todaySection: some View {
        HomeTodaySection(transactionCount: transactions.count, statementLineCount: statementLines.count,
                         period: model.range(period), periodTitle: text.title)
    }

    private var periodSelector: some View {
        DashboardPeriodSelector(text: text) { chosen in
            withMotion(.content) { show(chosen) }
            announce(chosen)
        } move: { delta in
            withMotion(.content) { model.move(period, by: delta) }
            announce(period)
        } showCurrent: {
            withMotion(.content) { model.showCurrentPeriod() }
            announce(period)
        }
    }

    /// Remembers the choice. A choice that can't be saved still shows for as long as Home is open.
    private func show(_ chosen: DashboardPeriod) {
        guard let kept = settings.first ?? (try? app.persistence.settings()) else { return }
        kept.selectedDashboardPeriod = chosen
        try? app.persistence.context.save()
    }

    /// The new period's name for VoiceOver, whose focus stays on the button that was tapped.
    private func announce(_ shown: DashboardPeriod) {
        AccessibilityNotification.Announcement(model.title(shown)).post()
    }

    /// Hiding income hides what income can be worked out from too: with expenses on screen, the net cash flow or the
    /// percentage would give it away.
    private func summaryGrid(_ s: PeriodSummary) -> some View {
        let ratio = s.expenseToIncomeRatio.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? "—"
        let income = CurrencyMath.format(s.incomeMinorUnits, currencyCode: currency)
        let expenses = CurrencyMath.format(s.expenseMinorUnits, currencyCode: currency)
        let net = CurrencyMath.format(s.netCashFlowMinorUnits, currencyCode: currency)
        // Hidden amounts don't count here, or the layout would tell how long they are.
        let longest = (hidesIncome ? [expenses] : [income, expenses, net]).map(\.count).max() ?? 0
        let columns = Array(repeating: GridItem(.flexible(), spacing: 12),
                            count: SummaryCard.columnCount(for: dynamicTypeSize, longestValue: longest))
        return LazyVGrid(columns: columns, spacing: 12) {
            SummaryCard(title: "Income", value: income, systemImage: "arrow.down.circle.fill", tint: Theme.income,
                        isHidden: hidesIncome, eye: $hidesIncome)
            SummaryCard(title: "Expenses", value: expenses, systemImage: "arrow.up.circle.fill", tint: Theme.expense)
            SummaryCard(title: "Net Cash Flow", value: net, systemImage: "equal.circle.fill", tint: Theme.net, isHidden: hidesIncome)
            SummaryCard(title: "Spent of Income", value: ratio, systemImage: "percent", tint: Theme.warning, isHidden: hidesIncome)
        }
    }

    private var accountSetupPrompt: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Add your cards and cash", systemImage: "creditcard.and.123").font(.headline)
            Text("See spending by debit card, credit card, cash, or whatever you use.")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
            Button { showAccountSetup = true } label: {
                Text("Set Up Accounts")
            }
            .buttonStyle(.tally(.primary))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    /// Four ways to record: one row while every name fits in full, otherwise two by two, and one under the other at the
    /// accessibility text sizes. Each opens a review before anything is saved.
    private var quickActions: some View {
        QuickActionLayout {
            quickAction("Add", systemImage: "plus", prominent: true) { app.presentQuickCapture() }
                .accessibilityLabel("Add")
                .accessibilityHint("Quick Add: amount, category, save.")
            receiptAction
            // Momentum Phase 8: payment confirmations, read on this iPhone and reviewed before anything is saved.
            quickAction("Screenshot", systemImage: "rectangle.on.rectangle") { showScreenshots = true }
                .accessibilityLabel("Import Payment Screenshot")
                .accessibilityHint("Pick screenshots in the photo picker. Nothing is saved until you review each one.")
            // Momentum Phase 9: Tally Voice.
            quickAction("Speak", systemImage: "mic") { showVoice = true }
                .accessibilityLabel("Speak or Type an Entry")
                .accessibilityHint("Recognized on this iPhone. Nothing is saved until you review it.")
        }
        .buttonStyle(PressFeedbackStyle())
        .screenshotImport(isPresented: $showScreenshots, currency: currency)
        .tallyVoice(isPresented: $showVoice, currency: currency)
        .financialInboxCapture($capture, currency: currency)
    }

    /// A receipt is scanned or picked right here and opens for review; Home stays behind it.
    private var receiptAction: some View {
        ReceiptCaptureMenu(capture: $capture) {
            QuickActionLabel(title: "Receipt", systemImage: "doc.viewfinder")
        }
        .disabled(capture.isProcessing)
        .accessibilityLabel("Import Receipt")
        .accessibilityHint("Take or choose a photo. Nothing is recorded until you review it.")
    }

    private func quickAction(_ title: String, systemImage: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) { QuickActionLabel(title: title, systemImage: systemImage, isPrimary: prominent) }
    }

    private func spendingSection(records: [TransactionRecord], categories: [SpendingCategory]) -> some View {
        let totals = app.finance.expensesByCategory(records, in: model.range(period), currencyCode: currency)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Spending Breakdown").font(.headline).accessibilityAddTraits(.isHeader)
            if totals.isEmpty {
                Text("No spending recorded for \(text.title).")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            } else {
                CategoryChart(slices: ChartSlices.categories(totals, categories: categories), currencyCode: currency)
            }
        }
        .card()
    }

    private func cashFlowSection(records: [TransactionRecord]) -> some View {
        let flows = model.cashFlow(records: records, currencyCode: currency, finance: app.finance, period: period)
        let notYet = DashboardPeriodText.notYet(flows, now: .now, hidesIncome: hidesIncome)
        let hasData = text.showsCashFlow(flows)
        return VStack(alignment: .leading, spacing: 12) {
            Text("Cash Flow").font(.headline).accessibilityAddTraits(.isHeader)
            Text(text.cashFlowCaption(flows, notYet: hasData ? notYet : []))
                .font(.caption).foregroundStyle(Theme.textSecondary)
                .fixedSize(horizontal: false, vertical: true)
            if hasData {
                MonthlyCashFlowChart(flows: flows, currencyCode: currency, hidesIncome: hidesIncome, notYet: notYet)
            } else {
                Text(text.noCashFlow(flows))
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
        }
        .card()
    }

    @ViewBuilder
    private func recentSection(_ items: [MoneyTransaction], categoryByID: [UUID: SpendingCategory]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recent Transactions").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button { app.selectedTab = .transactions } label: { AllLinkLabel() }
                    .accessibilityLabel("All transactions")
                    .accessibilityIdentifier("home.recent.all")
            }
            if items.isEmpty {
                Text("No transactions recorded for \(text.title).")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            } else {
                let purposes = Dictionary(classifications.map { ($0.transactionId, $0.purposeRaw) }, uniquingKeysWith: { a, _ in a })
                ForEach(items) { t in
                    NavigationLink { TransactionDetailView(transactionID: t.id) } label: {
                        TransactionRow(transaction: t, category: t.categoryId.flatMap { categoryByID[$0] },
                                       purpose: purposes[t.id].flatMap(TransactionPurpose.init(rawValue:)),
                                       hidesIncome: hidesIncome)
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
                Text(BillSchedule.homeTitle(dueDates: bills.map(\.nextDueDate), now: now, calendar: app.finance.calendar))
                    .font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                NavigationLink { BillsView() } label: { AllLinkLabel() }
                    .accessibilityLabel("All bills")
            }
            if bills.isEmpty {
                Text("No bills yet. Unpaid bills are tracked separately and never counted as spending.")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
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
        let progress = model.budgetProgress(budgets: budgets.map(\.record), records: records, calculator: app.budgetCalculator, period: period)
        if !progress.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Budget Progress").font(.headline).accessibilityAddTraits(.isHeader)
                    Spacer()
                    NavigationLink { BudgetsView() } label: { AllLinkLabel() }
                        .accessibilityLabel("All budgets")
                }
                if let note = text.budgetNote(now: .now) {
                    Text(note).font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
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

/// Lays out Home's quick actions. Each is as wide as the others, at least 44 points high, and never cut short.
struct QuickActionLayout<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(spacing: 8) { content }
        } else {
            ViewThatFits(in: .horizontal) {
                EqualWidthRow(columns: 4, spacing: 4) { content }
                EqualWidthRow(columns: 2, spacing: 8) { content }
            }
        }
    }
}

/// Rows of equally wide views. Its ideal width is what the widest one needs times the columns, which is how
/// `ViewThatFits` knows whether every name fits.
struct EqualWidthRow: Layout {
    let columns: Int
    let spacing: CGFloat

    private func cell(_ subviews: Subviews, width: CGFloat?) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
        return CGSize(width: width ?? (sizes.map(\.width).max() ?? 0), height: sizes.map(\.height).max() ?? 0)
    }

    private func cellWidth(_ total: CGFloat) -> CGFloat { max(0, (total - spacing * CGFloat(columns - 1)) / CGFloat(columns)) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = cell(subviews, width: nil).width * CGFloat(columns) + spacing * CGFloat(columns - 1)
        let width = proposal.width ?? ideal
        guard width.isFinite else { return CGSize(width: ideal, height: cell(subviews, width: nil).height) }
        let rows = (subviews.count + columns - 1) / columns
        return CGSize(width: width, height: cell(subviews, width: cellWidth(width)).height * CGFloat(rows) + spacing * CGFloat(max(0, rows - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let size = cell(subviews, width: cellWidth(bounds.width))
        for (i, view) in subviews.enumerated() {
            let origin = CGPoint(x: bounds.minX + CGFloat(i % columns) * (size.width + spacing),
                                 y: bounds.minY + CGFloat(i / columns) * (size.height + spacing))
            view.place(at: origin, proposal: ProposedViewSize(size))
        }
    }
}

/// An icon over its name, or beside it at the accessibility text sizes where each action has its own row.
struct QuickActionLabel: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let title: String
    let systemImage: String
    var isPrimary = false

    var body: some View {
        let shape = RoundedRectangle.tally(Radius.button)
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(HStackLayout(spacing: 12)) : AnyLayout(VStackLayout(spacing: 4))
        layout {
            Image(systemName: systemImage).font(.body.weight(.semibold)).accessibilityHidden(true)
            Text(title).font(.footnote.weight(.semibold)).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 50, maxHeight: .infinity)
        .foregroundStyle(isPrimary ? Theme.onBrand : Theme.brandText)
        .background(isPrimary ? Theme.brand : Theme.surface, in: shape)
        .overlay { if !isPrimary { shape.strokeBorder(Theme.controlBorder, lineWidth: 1) } }
        .contentShape(shape)
    }
}
