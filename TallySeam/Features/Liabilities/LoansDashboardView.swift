import SwiftData
import SwiftUI

// Tally Liabilities: Loans & Debts. Every figure comes from `LoanMath`, `LiabilityOverviewBuilder` or
// `LoanProjection`; nothing is calculated in a view. Balances are what the person reported plus what they confirmed;
// estimates are always labelled as estimates.

extension Int64 {
    /// The amount as money in `code`.
    func loanMoney(_ code: String) -> String { CurrencyMath.format(self, currencyCode: code) }
}

enum LoanText {
    static func day(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }
    static func month(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).year()) }

    static func percent(_ fraction: Decimal) -> String { "\(NSDecimalNumber(decimal: fraction * 100).rounding(accordingToBehavior: wholeNumbers).intValue)%" }

    private static let wholeNumbers = NSDecimalNumberHandler(roundingMode: .down, scale: 0, raiseOnExactness: false, raiseOnOverflow: false,
                                                             raiseOnUnderflow: false, raiseOnDivideByZero: false)

    static func rate(_ loan: LoanRecord, changes: [LoanRateChangeRecord], now: Date) -> String {
        switch loan.interestType {
        case .interestFree: return "Interest-free"
        case .unknown: return "Rate not known"
        case .fixed, .variable:
            guard let r = loan.rate(on: now, changes: changes) else { return "Rate not known" }
            return "\(LoanRate.format(r)) \(loan.interestType == .variable ? "variable" : "fixed")"
        }
    }

    static func payment(_ loan: LoanRecord) -> String? {
        guard let p = loan.paymentMinorUnits else { return nil }
        let text = p.loanMoney(loan.currencyCode) + " " + loan.frequency.title.lowercased()
        return loan.paymentIsEstimate ? text + " (estimate)" : text
    }
}

/// A calm progress bar: teal on a quiet track. No red, whatever the balance.
struct LoanProgressBar: View {
    let fraction: Double
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.brand.opacity(contrast == .increased ? 0.3 : 0.15))
                Capsule().fill(Theme.brand).frame(width: max(0, min(1, fraction)) * geo.size.width)
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

struct LoansDashboardView: View {
    @Environment(AppContainer.self) private var app
    @FullLedger private var ledger
    @Query private var settings: [AppSettings]
    @State private var kindFilter: LoanKind?
    @State private var currencyFilter: String?
    @State private var showClosed = false
    @State private var showAdd = false
    @State private var paymentRoute: LoanPaymentRoute?

    private var calendar: Calendar { app.finance.calendar }
    private var preferredCurrency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        let ledger = self.ledger
        let now = Date.now
        let overview = LiabilityOverviewBuilder.build(ledger, now: now, calendar: calendar)
        let open = filtered(ledger.loans.filter { $0.status.isOpen })
        let closed = filtered(ledger.loans.filter { !$0.status.isOpen })
        BrandList {
            if ledger.loans.isEmpty && ledger.debts.isEmpty {
                emptySection
            } else {
                Section { LoanOverviewCard(overview: overview) }
                    .listRowInsets(EdgeInsets())
                    .listRowBackground(Color.clear)
                attentionSection(overview, ledger: ledger)
                upcomingSection(ledger: ledger, now: now)
                if ledger.loans.count > 1 { filterSection(ledger) }
                if !open.isEmpty {
                    Section("Loans") {
                        ForEach(open) { loan in
                            NavigationLink { LoanDetailView(loanId: loan.id) } label: {
                                LoanCardRow(loan: loan, balance: ledger.balance(of: loan, asOf: now, calendar: calendar))
                            }
                        }
                    }
                }
            }
            Section {
                NavigationLink { PersonalLendingView() } label: {
                    LabeledContent {
                        Text(peopleSummary(overview)).foregroundStyle(Theme.textSecondary)
                    } label: { Label("Lent & Borrowed", systemImage: "person.2.fill") }
                }
                NavigationLink { ReimbursementsView() } label: { Label("Reimbursements", systemImage: "arrow.uturn.backward.circle") }
                if ledger.loans.contains(where: { $0.status.isOpen }) {
                    NavigationLink { DebtPlannerView() } label: { Label("Repayment Planner", systemImage: "list.number") }
                }
                NavigationLink { CheckRecordsView() } label: { Label("Check Records", systemImage: "checkmark.shield") }
                    .accessibilityIdentifier("loans.checkRecords")
            } header: {
                Text("More")
            }
            if !closed.isEmpty {
                Section {
                    DisclosureGroup("Paid off and closed (\(closed.count))", isExpanded: $showClosed) {
                        ForEach(closed) { loan in
                            NavigationLink { LoanDetailView(loanId: loan.id) } label: {
                                LoanCardRow(loan: loan, balance: ledger.balance(of: loan, asOf: now, calendar: calendar))
                            }
                        }
                    }
                }
            }
            Section {
                Text("Balances are what you report from your lender plus the principal you confirm on each payment. TallySeam never guesses a balance, a rate or a breakdown, and nothing here leaves your iPhone.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
        .brandScreen()
        .navigationTitle("Loans & Debts")
        .toolbar {
            Button { showAdd = true } label: { Image(systemName: "plus") }
                .accessibilityLabel("Add loan")
        }
        .sheet(isPresented: $showAdd) { LoanSetupView(route: .new(currencyCode: preferredCurrency)) }
        .sheet(item: $paymentRoute) { RecordLoanPaymentView(route: $0) }
    }

    private func filtered(_ loans: [LoanRecord]) -> [LoanRecord] {
        loans.filter { (kindFilter == nil || $0.kind == kindFilter) && (currencyFilter == nil || $0.currencyCode == currencyFilter) }
    }

    private func peopleSummary(_ o: LiabilityOverview) -> String {
        if o.owedToMe.isEmpty && o.borrowedFromPeople.isEmpty { return "None" }
        var parts: [String] = []
        if let first = o.owedToMe.first { parts.append("Owed \(first.minorUnits.loanMoney(first.currencyCode))") }
        if let first = o.borrowedFromPeople.first { parts.append("Owe \(first.minorUnits.loanMoney(first.currencyCode))") }
        return parts.joined(separator: " · ")
    }

    private var emptySection: some View {
        Section {
            ContentUnavailableView {
                Label("No Loans or Debts Yet", systemImage: "building.columns")
            } description: {
                Text("Add a loan with just its current balance. You can fill in the rate, payment and term whenever you know them.")
            } actions: {
                Button("Add a Loan") { showAdd = true }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .tint(Theme.brand)
            }
        }
    }

    @ViewBuilder
    private func attentionSection(_ o: LiabilityOverview, ledger: LiabilityLedger) -> some View {
        if !o.loansNeedingBalanceUpdate.isEmpty || !o.paymentsNeedingAllocation.isEmpty {
            Section("To Review") {
                ForEach(ledger.payments.filter { o.paymentsNeedingAllocation.contains($0.id) }.prefix(5)) { p in
                    Button { paymentRoute = .allocate(paymentId: p.id) } label: {
                        LabeledContent {
                            Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("Add the breakdown").foregroundStyle(Theme.textPrimary)
                                    Text("\(loanName(p.loanId, ledger)) · \(p.amountMinorUnits.loanMoney(loanCurrency(p.loanId, ledger))) · \(LoanText.day(p.date))")
                                        .font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                            } icon: { Image(systemName: "chart.pie").foregroundStyle(Theme.brand) }
                        }
                    }
                }
                if o.paymentsNeedingAllocation.count > 5 {
                    Text("\(o.paymentsNeedingAllocation.count - 5) more payments need a breakdown. Open a loan to see them.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                ForEach(ledger.loans.filter { o.loansNeedingBalanceUpdate.contains($0.id) }) { loan in
                    NavigationLink { LoanDetailView(loanId: loan.id) } label: {
                        Label {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Check the balance")
                                Text("\(loan.name) hasn't been updated in over 60 days.").font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                        } icon: { Image(systemName: "calendar.badge.clock").foregroundStyle(Theme.brand) }
                    }
                }
            }
        }
    }

    private func loanName(_ id: UUID, _ ledger: LiabilityLedger) -> String { ledger.loans.first { $0.id == id }?.name ?? "Loan" }
    private func loanCurrency(_ id: UUID, _ ledger: LiabilityLedger) -> String { ledger.loans.first { $0.id == id }?.currencyCode ?? preferredCurrency }

    @ViewBuilder
    private func upcomingSection(ledger: LiabilityLedger, now: Date) -> some View {
        let upcoming = UpcomingLoanPayments.next(ledger.loans, now: now, days: 31, calendar: calendar)
        if !upcoming.isEmpty {
            Section {
                ForEach(upcoming) { item in
                    Button { paymentRoute = .record(loanId: item.loan.id, kind: .regular) } label: {
                        LabeledContent {
                            Text(item.loan.paymentMinorUnits.map { $0.loanMoney(item.loan.currencyCode) } ?? "Amount varies")
                                .monospacedDigit().foregroundStyle(Theme.textPrimary)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.loan.name).foregroundStyle(Theme.textPrimary)
                                Text(item.isPast ? "Date passed \(LoanText.day(item.date)). Record it or move the date." : LoanText.day(item.date))
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    .accessibilityHint("Records this payment")
                }
            } header: {
                Text("Upcoming Payments")
            } footer: {
                Text("From the dates you entered. A date that has passed doesn't mean a payment was missed.")
            }
        }
    }

    private func filterSection(_ ledger: LiabilityLedger) -> some View {
        let kinds = Array(Set(ledger.loans.map(\.kind))).sorted { $0.title < $1.title }
        let currencies = Array(Set(ledger.loans.map(\.currencyCode))).sorted()
        return Section {
            Picker("Type", selection: $kindFilter) {
                Text("All types").tag(LoanKind?.none)
                ForEach(kinds) { Text($0.title).tag(LoanKind?.some($0)) }
            }
            if currencies.count > 1 {
                Picker("Currency", selection: $currencyFilter) {
                    Text("All currencies").tag(String?.none)
                    ForEach(currencies, id: \.self) { Text($0).tag(String?.some($0)) }
                }
            }
        }
    }
}

/// The next payment date of each open loan in repayment, soonest first. Pure, so it can be tested.
enum UpcomingLoanPayments {
    struct Item: Identifiable, Hashable, Sendable {
        var loan: LoanRecord
        var date: Date
        var isPast: Bool
        var id: UUID { loan.id }
    }

    static func next(_ loans: [LoanRecord], now: Date, days: Int, calendar: Calendar) -> [Item] {
        let today = calendar.startOfDay(for: now)
        guard let limit = calendar.date(byAdding: .day, value: days, to: today) else { return [] }
        return loans.filter { $0.status.isOpen && !$0.status.paymentsPaused }.compactMap { loan in
            guard let date = loan.nextPaymentDate, date < limit else { return nil }
            return Item(loan: loan, date: date, isPast: date < today)
        }
        .sorted { $0.date != $1.date ? $0.date < $1.date : $0.loan.name < $1.loan.name }
    }
}

/// The summary at the top: totals per currency, never added across currencies.
struct LoanOverviewCard: View {
    let overview: LiabilityOverview

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text("Outstanding").font(.subheadline).foregroundStyle(Color.white.opacity(0.85))
                if overview.outstanding.isEmpty {
                    Text("Nothing owed").font(.title.weight(.bold)).foregroundStyle(Color.white)
                } else {
                    ForEach(overview.outstanding) { total in
                        Text(total.minorUnits.loanMoney(total.currencyCode))
                            .font(.title.weight(.bold).monospacedDigit()).foregroundStyle(Color.white)
                            .minimumScaleFactor(0.6).lineLimit(1)
                    }
                }
                if overview.outstanding.count > 1 {
                    Text("Each currency is totalled on its own. Nothing is converted.").font(.caption).foregroundStyle(Color.white.opacity(0.85))
                }
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 16) { tiles }
                VStack(alignment: .leading, spacing: 10) { tiles }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hero()
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var tiles: some View {
        tile("Each month", overview.monthlyObligations, empty: "Not set")
        tile("Principal repaid", overview.principalPaid, empty: "None confirmed")
        tile("Interest paid", overview.interestPaid, empty: "None confirmed")
    }

    private func tile(_ title: String, _ totals: [CurrencyAmount], empty: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Color.white.opacity(0.85))
            if totals.isEmpty {
                Text(empty).font(.subheadline.weight(.semibold)).foregroundStyle(Color.white)
            } else {
                ForEach(totals) { t in
                    Text(t.minorUnits.loanMoney(t.currencyCode)).font(.subheadline.weight(.semibold).monospacedDigit()).foregroundStyle(Color.white)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LoanCardRow: View {
    let loan: LoanRecord
    let balance: LoanBalance?

    var body: some View {
        let progress = balance.flatMap { LoanMath.progress(original: loan.originalPrincipalMinorUnits, current: $0.principalMinorUnits) }
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(loan.name).font(.headline)
                        Text(subtitle).font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                } icon: {
                    Image(systemName: loan.kind.symbol).foregroundStyle(Theme.brand)
                }
                Spacer(minLength: 8)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(balance.map { $0.principalMinorUnits.loanMoney(loan.currencyCode) } ?? "No balance")
                        .font(.headline.monospacedDigit())
                    if let b = balance { Text("as of \(LoanText.day(b.reportedOn))").font(.caption2).foregroundStyle(Theme.textSecondary) }
                }
            }
            if let progress {
                LoanProgressBar(fraction: NSDecimalNumber(decimal: progress).doubleValue)
                Text("\(LoanText.percent(progress)) of \(loan.originalPrincipalIsEstimate ? "about " : "")\((loan.originalPrincipalMinorUnits ?? 0).loanMoney(loan.currencyCode)) repaid")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var subtitle: String {
        var parts = [loan.kind.title]
        if !loan.lender.isEmpty { parts.append(loan.lender) }
        if loan.status != .active { parts.append(loan.status.title) }
        return parts.joined(separator: " · ")
    }
}

// MARK: Entry points on other screens

/// Reports: the way into Loans & Debts, with one line of what is owed. No amounts until the person adds a loan.
struct LoansEntryCard: View {
    @Environment(AppContainer.self) private var app
    @FullLedger private var ledger

    var body: some View {
        let overview = LiabilityOverviewBuilder.build(ledger, now: .now, calendar: app.finance.calendar)
        NavigationLink { LoansDashboardView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "building.columns.fill").font(.title3).foregroundStyle(Theme.brand).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Loans & Debts").font(.headline)
                    Text(Self.summary(overview)).font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .card()
        .accessibilityIdentifier("reports.loans")
    }

    static func summary(_ o: LiabilityOverview) -> String {
        if o.openLoanCount == 0 && o.owedToMe.isEmpty && o.borrowedFromPeople.isEmpty { return "Track loans, money lent and borrowed, and reimbursements." }
        var parts: [String] = []
        if !o.outstanding.isEmpty { parts.append("Owed " + o.outstanding.map { $0.minorUnits.loanMoney($0.currencyCode) }.joined(separator: " · ")) }
        if o.openLoanCount > 0 { parts.append(o.openLoanCount == 1 ? "1 loan" : "\(o.openLoanCount) loans") }
        if parts.isEmpty { parts.append("Lent and borrowed") }
        return parts.joined(separator: " · ")
    }
}

/// Reports: how the period's cash divides once purposes are confirmed. Shown only when a purpose changes a total.
struct CashFlowBreakdownCard: View {
    let flow: CashFlowBreakdown

    var body: some View {
        let code = flow.currencyCode
        VStack(alignment: .leading, spacing: 8) {
            Text("Where the Money Went").font(.headline).accessibilityAddTraits(.isHeader)
            row("Total cash out", flow.cashOutMinorUnits, code, bold: true)
            row("Spending", flow.spendingMinorUnits, code)
            if flow.interestAndFeesMinorUnits > 0 { row("of which loan interest and fees", flow.interestAndFeesMinorUnits, code, inset: true) }
            if flow.escrowAndInsuranceMinorUnits > 0 { row("of which escrow and insurance", flow.escrowAndInsuranceMinorUnits, code, inset: true) }
            if flow.unallocatedLoanPaymentsMinorUnits > 0 {
                row("of which loan payments without a breakdown", flow.unallocatedLoanPaymentsMinorUnits, code, inset: true)
            }
            if flow.debtPrincipalMinorUnits > 0 { row("Debt principal repaid", flow.debtPrincipalMinorUnits, code) }
            if flow.movedOrLentMinorUnits > 0 { row("Invested, saved or lent", flow.movedOrLentMinorUnits, code) }
            if flow.otherNotSpendingMinorUnits > 0 { row("Other, not spending", flow.otherNotSpendingMinorUnits, code) }
            if flow.cashInMinorUnits != flow.incomeMinorUnits {
                Divider()
                row("Total cash in", flow.cashInMinorUnits, code, bold: true)
                row("Income", flow.incomeMinorUnits, code)
                row("Borrowed, repaid to you or reimbursed", flow.notIncomeMinorUnits, code)
            }
            Text("From the purposes and loan breakdowns you confirmed. Principal lowers what you owe, so it isn't spending, but it is still cash that left your accounts.")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private func row(_ title: String, _ value: Int64, _ code: String, bold: Bool = false, inset: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(inset ? Theme.textSecondary : Theme.textPrimary).padding(.leading, inset ? 12 : 0)
            Spacer()
            Text(value.loanMoney(code)).monospacedDigit()
        }
        .font(inset ? .footnote : .subheadline)
        .fontWeight(bold ? .semibold : .regular)
        .accessibilityElement(children: .combine)
    }
}

/// Tally Insights: facts about loans and debts, worked out from the person's records. No advice, no product
/// suggestions, and nothing is estimated. Empty (and invisible) until there is something to say.
struct DebtInsightsSection: View {
    @Environment(AppContainer.self) private var app
    @FullLedger private var ledger
    @Query private var transactions: [MoneyTransaction]

    var body: some View {
        let ledger = self.ledger
        let insights = ledger.isEmpty ? [] : DebtInsights.build(ledger: ledger, records: relevantRecords(ledger), now: .now, calendar: app.finance.calendar)
        if !insights.isEmpty {
            Section {
                ForEach(insights) { insight in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(insight.title).font(.headline)
                        Text(insight.detail).font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
                NavigationLink("Open Loans & Debts") { LoansDashboardView() }
            } header: {
                Text("Loans & Debts")
            } footer: {
                Text("From the balances, dates and breakdowns you entered. A date passing never means a payment was missed, and TallySeam doesn't recommend loans or refinancing.")
            }
        }
    }

    /// Only transactions a loan payment or reimbursement purpose mentions.
    private func relevantRecords(_ ledger: LiabilityLedger) -> [TransactionRecord] {
        var ids = Set(ledger.payments.filter { $0.allocation == nil }.map(\.payment.transactionId))
        for c in ledger.classifications where c.purpose.canLinkExpense || c.purpose == .reimbursableExpense {
            ids.insert(c.transactionId)
            if let linked = c.linkedTransactionId { ids.insert(linked) }
        }
        guard !ids.isEmpty else { return [] }
        return transactions.filter { ids.contains($0.id) }.map(\.record)
    }
}
