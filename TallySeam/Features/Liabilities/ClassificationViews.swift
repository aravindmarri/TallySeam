import SwiftData
import SwiftUI

// What a transaction was for. The section on the transaction screen explains the transaction from stored rows only,
// and the assistant asks instead of guessing: nothing is reclassified until the person picks a purpose and saves.

/// The "What this was" section of the transaction screen.
struct TransactionPurposeSection: View {
    let record: TransactionRecord
    @Environment(AppContainer.self) private var app
    @FullLedger private var ledger
    @Query private var methods: [PaymentMethod]
    @Query private var transactions: [MoneyTransaction]
    @State private var showPicker = false
    @State private var associate: AssociateTarget?
    @State private var pendingAssociate: AssociateTarget?
    @State private var paymentRoute: LoanPaymentRoute?
    @State private var errorMessage: String?

    struct AssociateTarget: Identifiable {
        var loanId: UUID?
        var id: String { loanId?.uuidString ?? "none" }
    }

    private var calendar: Calendar { app.finance.calendar }

    var body: some View {
        if record.transactionType != .adjustment {
            let ledger = self.ledger
            let code = record.currencyCode
            let related = relatedRecords(ledger)
            let names = Dictionary(methods.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let e = TransactionExplainer.explain(record, ledger: ledger, accountNames: names, allRecords: related)
            let payment = ledger.payments.first { $0.payment.transactionId == record.id }
            let classification = ledger.classifications.first { $0.transactionId == record.id }
            let direction = CashDirection(record)
            let question = ClassificationAdvisor.question(
                for: record,
                context: ClassificationContext(accounts: methods.map { .init(id: $0.id, name: $0.name, type: $0.type) }, ledger: ledger,
                                               records: related, calendar: calendar))
            Section {
                Label {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.purpose == .unclassified ? "No purpose set" : e.purpose.title).font(.body.weight(.medium))
                        Text(e.headline).font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                } icon: {
                    Image(systemName: e.purpose.symbol).foregroundStyle(Theme.brand)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("purpose.summary")
                if let affected = e.affected { Text(affected).font(.subheadline) }
                ForEach(e.lines) { line in LabeledContent(line.label, value: line.minorUnits.loanMoney(code)) }
                if direction != .moneyIn || e.spendingMinorUnits > 0 {
                    LabeledContent("Counts as spending", value: e.spendingMinorUnits.loanMoney(code))
                }
                if direction == .moneyIn { LabeledContent("Counts as income", value: e.incomeMinorUnits.loanMoney(code)) }
                if e.debtReductionMinorUnits > 0 { LabeledContent("Reduces what you owe", value: e.debtReductionMinorUnits.loanMoney(code)) }
                if let needs = e.needsConfirmation {
                    Label(needs, systemImage: "hand.point.right").font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                if let payment {
                    Button(payment.allocation == nil ? "Enter Breakdown" : "Change Breakdown") { paymentRoute = .allocate(paymentId: payment.id) }
                        .accessibilityIdentifier("purpose.breakdown")
                    Button("Remove From Loan", role: .destructive) {
                        do { try app.liabilities.unlinkPayment(transactionId: record.id) } catch { errorMessage = error.localizedDescription }
                    }
                } else {
                    if classification == nil, let q = question, q.isAmbiguous {
                        Button { showPicker = true } label: {
                            Label(q.prompt, systemImage: "questionmark.bubble").font(.body.weight(.medium))
                        }
                        .accessibilityIdentifier("purpose.ask")
                    } else {
                        Button(classification == nil ? "Set Purpose" : "Change Purpose") { showPicker = true }
                            .accessibilityIdentifier("purpose.set")
                    }
                    if direction != .moneyIn, !record.isRefund, ledger.loans.contains(where: { $0.status.isOpen && $0.currencyCode == code }) {
                        Button { associate = AssociateTarget(loanId: nil) } label: { Label("Associate with Loan", systemImage: "building.columns") }
                            .accessibilityIdentifier("purpose.associate")
                    }
                    if classification != nil {
                        Button("Remove Purpose", role: .destructive) {
                            do { try app.liabilities.removeClassification(transactionId: record.id) } catch { errorMessage = error.localizedDescription }
                        }
                    }
                }
            } header: {
                Text("What This Was")
            } footer: {
                if classification == nil && payment == nil {
                    Text("Until you choose, this counts by its type. TallySeam never changes a purpose on its own.")
                }
            }
            .sheet(isPresented: $showPicker, onDismiss: {
                // A loan payment continues in the loan flow once the picker has closed.
                if let next = pendingAssociate {
                    pendingAssociate = nil
                    associate = next
                }
            }) {
                PurposePickerView(record: record) { loanId in pendingAssociate = AssociateTarget(loanId: loanId) }
            }
            .sheet(item: $associate) { AssociateLoanView(transactionId: record.id, suggestedLoanId: $0.loanId) }
            .sheet(item: $paymentRoute) { RecordLoanPaymentView(route: $0) }
            .alert("Something Went Wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    /// This transaction plus the ones its purpose links to or that link to it. Enough for the explanation without
    /// turning every transaction into a record.
    private func relatedRecords(_ ledger: LiabilityLedger) -> [TransactionRecord] {
        var ids: Set<UUID> = [record.id]
        for c in ledger.classifications {
            if c.transactionId == record.id, let linked = c.linkedTransactionId { ids.insert(linked) }
            if c.linkedTransactionId == record.id { ids.insert(c.transactionId) }
            if c.purpose == .reimbursableExpense { ids.insert(c.transactionId) }
        }
        if ids.count == 1 { return [record] }
        return transactions.filter { ids.contains($0.id) }.map(\.record)
    }
}

// MARK: Purpose picker (the classification assistant)

struct PurposePickerView: View {
    let record: TransactionRecord
    /// Called when the person says this is a loan payment; the loan flow takes over after this sheet closes.
    let onLoanPayment: (UUID?) -> Void
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FullLedger private var ledger
    @Query private var methods: [PaymentMethod]
    @Query private var transactions: [MoneyTransaction]
    @State private var chosen: ClassificationSuggestion?
    @State private var showAll = false

    init(record: TransactionRecord, onLoanPayment: @escaping (UUID?) -> Void) {
        self.record = record
        self.onLoanPayment = onLoanPayment
        let code = record.currencyCode
        _transactions = Query(filter: #Predicate<MoneyTransaction> { $0.currencyCode == code }, sort: \MoneyTransaction.transactionDate, order: .reverse)
    }

    private static let loanPaymentPurposes: Set<TransactionPurpose> = [.loanPayment, .loanPrincipalRepayment, .loanInterest, .loanFees]

    var body: some View {
        let ledger = self.ledger
        let direction = CashDirection(record)
        let records = candidateRecords()
        let withoutOwn = Self.removing(record.id, from: ledger)
        let question = ClassificationAdvisor.question(
            for: record,
            context: ClassificationContext(accounts: methods.map { .init(id: $0.id, name: $0.name, type: $0.type) },
                                           ledger: withoutOwn,
                                           records: records, calendar: app.finance.calendar))
        let suggestions = question?.suggestions ?? []
        let offered = Set(suggestions.map(\.purpose))
        let others = TransactionPurpose.choices(for: direction)
            .filter { !offered.contains($0) && !Self.loanPaymentPurposes.subtracting([.loanPayment]).contains($0) }
        NavigationStack {
            BrandList {
                Section {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(record.merchant ?? record.title).font(.headline)
                        Text("\(record.amountMinorUnits.loanMoney(record.currencyCode)) · \(LoanText.day(record.transactionDate))")
                            .font(.subheadline).foregroundStyle(Theme.textSecondary).monospacedDigit()
                    }
                    if let channel = question?.channel ?? PaymentChannel.detect(in: record) {
                        Label("Sent through \(channel.title). That shows how the money moved, not what it was for.", systemImage: "arrow.left.arrow.right")
                            .font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
                Section(question?.prompt ?? "What was this for?") {
                    ForEach(suggestions) { s in suggestionRow(s) }
                }
                if !others.isEmpty {
                    Section {
                        DisclosureGroup("Something else", isExpanded: $showAll) {
                            ForEach(others) { p in
                                suggestionRow(ClassificationSuggestion(purpose: p, title: p.title, evidence: nil))
                            }
                        }
                    }
                }
            }
            .navigationTitle("Purpose")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .navigationDestination(item: $chosen) { s in
                PurposeDetailView(record: record, suggestion: s, ledger: ledger, candidates: records) { dismiss() }
            }
        }
    }

    /// The assistant asks again when a purpose is being changed, so the current one is set aside for the question.
    private static func removing(_ transactionId: UUID, from ledger: LiabilityLedger) -> LiabilityLedger {
        var l = ledger
        l.classifications.removeAll { $0.transactionId == transactionId }
        return l
    }

    private func suggestionRow(_ s: ClassificationSuggestion) -> some View {
        Button {
            if Self.loanPaymentPurposes.contains(s.purpose) {
                onLoanPayment(s.loanId)
                dismiss()
            } else {
                chosen = s
            }
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.title).foregroundStyle(Theme.textPrimary)
                    if let evidence = s.evidence { Text(evidence).font(.caption).foregroundStyle(Theme.textSecondary) }
                }
            } icon: {
                Image(systemName: s.purpose.symbol).foregroundStyle(Theme.brand)
            }
        }
        .accessibilityIdentifier("purposeChoice.\(s.purpose.rawValue)")
    }

    /// Expenses a reimbursement could pay back: same currency, in the year before this transaction. At most 300.
    private func candidateRecords() -> [TransactionRecord] {
        let earliest = app.finance.calendar.date(byAdding: .year, value: -1, to: record.transactionDate) ?? .distantPast
        var out: [TransactionRecord] = [record]
        for t in transactions where t.id != record.id && t.transactionDate >= earliest && t.transactionDate <= record.transactionDate.addingTimeInterval(86_400) {
            let r = t.record
            if r.transactionType == .expense && !r.isRefund { out.append(r) }
            if out.count > 300 { break }
        }
        return out
    }
}

/// The few details a purpose needs before it is saved.
private struct PurposeDetailView: View {
    let record: TransactionRecord
    let suggestion: ClassificationSuggestion
    let ledger: LiabilityLedger
    let candidates: [TransactionRecord]
    let onSaved: () -> Void
    @Environment(AppContainer.self) private var app
    @State private var counterparty = ""
    @State private var debtId: UUID?
    @State private var loanId: UUID?
    @State private var expenseId: UUID?
    @State private var expectedText = ""
    @State private var message: String?
    @State private var loaded = false

    private var purpose: TransactionPurpose { suggestion.purpose }
    private var code: String { record.currencyCode }

    private var debtDirection: PersonalDebtDirection? {
        switch purpose {
        case .moneyLent, .loanRepaymentReceived: .lent
        case .moneyBorrowed, .borrowedMoneyRepaid: .borrowed
        default: nil
        }
    }

    private var startsDebt: Bool { purpose == .moneyLent || purpose == .moneyBorrowed }

    private var openDebts: [PersonalDebtRecord] {
        guard let direction = debtDirection else { return [] }
        return ledger.debts.filter { $0.direction == direction && $0.currencyCode == code && $0.closedAt == nil }
            .sorted { ($0.counterparty, $0.id.uuidString) < ($1.counterparty, $1.id.uuidString) }
    }

    var body: some View {
        BrandForm {
            Section {
                Label(purpose.title, systemImage: purpose.symbol).font(.headline)
                Text(purpose.explanation).font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            if debtDirection != nil { debtSection } else if purpose == .loanDisbursement { loanSection } else {
                if purpose.canLinkExpense { expenseSection }
                if purpose == .reimbursableExpense { expectedSection }
                Section {
                    TextField(CashDirection(record) == .moneyIn ? "Who sent it? (optional)" : "Who received it? (optional)", text: $counterparty)
                        .textInputAutocapitalization(.words)
                }
            }
            Section {
                LabeledContent("Counts as", value: countsAs)
            } footer: {
                Text("You can change or remove this at any time. The transaction itself is not changed.")
            }
            if let message {
                Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
            }
        }
        .navigationTitle("Confirm")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("purpose.save") } }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            debtId = suggestion.personalDebtId
            loanId = suggestion.loanId
            expenseId = suggestion.linkedTransactionId
            counterparty = suggestion.counterparty ?? ""
        }
    }

    private var countsAs: String {
        switch purpose.treatment {
        case .counted: CashDirection(record) == .moneyIn ? "Income" : "Spending"
        case .notCounted: purpose.canLinkExpense ? "Not income. Lowers the linked expense." : "Not spending or income"
        case .byAllocation: "By its breakdown"
        }
    }

    @ViewBuilder
    private var debtSection: some View {
        let debts = openDebts
        Section {
            if startsDebt {
                Picker("Record", selection: $debtId) {
                    Text("New record").tag(UUID?.none)
                    ForEach(debts) { Text("Add to \($0.counterparty)").tag(UUID?.some($0.id)) }
                }
                if debtId == nil {
                    TextField(purpose == .moneyLent ? "Who did you lend it to?" : "Who did you borrow it from?", text: $counterparty)
                        .textInputAutocapitalization(.words)
                        .accessibilityIdentifier("purpose.counterparty")
                }
            } else if debts.isEmpty {
                Text(purpose == .loanRepaymentReceived
                     ? "There is no open record of money you lent in \(code). Add it under Loans & Debts › Lent & Borrowed first, then come back."
                     : "There is no open record of money you borrowed in \(code). Add it under Loans & Debts › Lent & Borrowed first, then come back.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            } else {
                Picker(purpose == .loanRepaymentReceived ? "Repayment from" : "Repayment to", selection: $debtId) {
                    Text("Choose").tag(UUID?.none)
                    ForEach(debts) { d in
                        Text("\(d.counterparty) · \(PersonalDebtMath.balance(d, entries: ledger.debtEntries).remainingMinorUnits.loanMoney(code))").tag(UUID?.some(d.id))
                    }
                }
            }
        } footer: {
            if !startsDebt && !debts.isEmpty { Text("The repayment can't be more than is still owed.") }
        }
    }

    private var loanSection: some View {
        let loans = ledger.loans.filter { $0.currencyCode == code }.sorted { $0.name < $1.name }
        return Section {
            if loans.isEmpty {
                Text("Add the loan under Loans & Debts first, then come back.").font(.footnote).foregroundStyle(Theme.textSecondary)
            } else {
                Picker("Loan", selection: $loanId) {
                    Text("Choose").tag(UUID?.none)
                    ForEach(loans) { Text($0.name).tag(UUID?.some($0.id)) }
                }
            }
        } footer: {
            Text("This marks the money as borrowed, so it isn't income. It doesn't change the loan's balance: update the balance from your lender's statement.")
        }
    }

    private var expenseSection: some View {
        let back = LedgerReporting.paidBackByExpense(candidates, classifications: ledger.classifications)
        let waiting = Set(ledger.classifications.filter { $0.purpose == .reimbursableExpense }.map(\.transactionId))
        let options = candidates.filter { $0.id != record.id && $0.transactionType == .expense && !$0.isRefund
            && $0.amountMinorUnits.subtractingClamped(back[$0.id] ?? 0) >= record.amountMinorUnits }
            .sorted { (waiting.contains($0.id) ? 0 : 1, $1.transactionDate) < (waiting.contains($1.id) ? 0 : 1, $0.transactionDate) }
        return Section {
            Picker("Expense it pays back", selection: $expenseId) {
                Text("Not linked yet").tag(UUID?.none)
                ForEach(options.prefix(60)) { r in
                    Text("\(r.merchant ?? r.title) · \(r.amountMinorUnits.loanMoney(code)) · \(LoanText.day(r.transactionDate))").tag(UUID?.some(r.id))
                }
            }
            .pickerStyle(.navigationLink)
        } footer: {
            Text("Linking shows what the expense really cost you. Without a link the money is still kept out of income, and it stays listed under Reimbursements until you link it. Expenses split in Settle Up can't be linked, so they are never lowered twice.")
        }
    }

    private var expectedSection: some View {
        Section {
            LabeledContent("Expected back") {
                TextField(TransactionDraft.editableAmount(record.amountMinorUnits, currencyCode: code), text: $expectedText)
                    .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                    .accessibilityLabel("Expected back")
            }
        } footer: {
            Text("Leave empty if you expect all of it back. The expense counts in full until a reimbursement is linked to it.")
        }
    }

    private func save() {
        message = nil
        let now = Date.now
        do {
            if let direction = debtDirection {
                if startsDebt, debtId == nil {
                    try app.liabilities.createDebt(PersonalDebtRecord(direction: direction, counterparty: counterparty,
                                                                      originalMinorUnits: record.amountMinorUnits, currencyCode: code,
                                                                      date: record.transactionDate, transactionId: record.id, createdAt: now), now: now)
                } else {
                    guard let debtId else { message = ClassificationError.personalDebtRequired.errorDescription; return }
                    try app.liabilities.addDebtEntry(PersonalDebtEntryRecord(debtId: debtId, kind: startsDebt ? .increase : .repayment,
                                                                             amountMinorUnits: record.amountMinorUnits, date: record.transactionDate,
                                                                             transactionId: record.id, createdAt: now), now: now)
                }
            } else {
                var expected: Int64?
                let typed = expectedText.trimmingCharacters(in: .whitespacesAndNewlines)
                if purpose == .reimbursableExpense, !typed.isEmpty {
                    guard let v = CurrencyMath.parseTyped(typed, currencyCode: code) else { message = ClassificationError.invalidExpectedAmount.errorDescription; return }
                    expected = v
                }
                try app.liabilities.classify(TransactionClassificationRecord(
                    transactionId: record.id, purpose: purpose, counterparty: counterparty, channel: PaymentChannel.detect(in: record),
                    loanId: purpose == .loanDisbursement ? loanId : nil, linkedTransactionId: purpose.canLinkExpense ? expenseId : nil,
                    expectedBackMinorUnits: expected, confirmedAt: now), now: now)
            }
            onSaved()
        } catch { message = error.localizedDescription }
    }
}

// MARK: Reimbursements

/// Expenses waiting to be paid back, what has come back, and money marked as a reimbursement that isn't linked yet.
struct ReimbursementsView: View {
    @FullLedger private var ledger
    @Query private var transactions: [MoneyTransaction]

    var body: some View {
        let ledger = self.ledger
        let report = LedgerReporting.reimbursements(relevantRecords(ledger), ledger: ledger)
        let waiting = report.lines.filter { $0.outstandingMinorUnits > 0 }
        let done = report.lines.filter { $0.outstandingMinorUnits == 0 }
        BrandList {
            if report.lines.isEmpty && report.unlinked.isEmpty {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Reimbursements", systemImage: "arrow.uturn.backward.circle").font(.headline)
                        Text("When someone will pay you back for an expense, open the expense and set its purpose to “Expense to be reimbursed”. When the money arrives, set that transaction's purpose to “Reimbursement” and link the expense.")
                            .font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                    .padding(.vertical, 4)
                }
            }
            if !report.outstandingByCurrency.isEmpty {
                Section("Still Expected") {
                    ForEach(report.outstandingByCurrency, id: \.currencyCode) { a in
                        LabeledContent(a.currencyCode, value: a.minorUnits.loanMoney(a.currencyCode))
                    }
                }
            }
            if !waiting.isEmpty {
                Section("Waiting to Be Paid Back") { ForEach(waiting) { line in lineRow(line) } }
            }
            if !report.unlinked.isEmpty {
                Section {
                    ForEach(report.unlinked) { r in
                        NavigationLink { TransactionDetailView(transactionID: r.id) } label: {
                            LabeledContent {
                                Text(r.amountMinorUnits.loanMoney(r.currencyCode)).monospacedDigit()
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(r.merchant ?? r.title)
                                    Text(LoanText.day(r.transactionDate)).font(.caption).foregroundStyle(Theme.textSecondary)
                                }
                            }
                        }
                    }
                } header: {
                    Text("Not Linked to an Expense")
                } footer: {
                    Text("These are kept out of income, but no expense has been lowered for them. Open one to link the expense it paid back.")
                }
            }
            if !done.isEmpty {
                Section("Paid Back") { ForEach(done) { line in lineRow(line) } }
            }
        }
        .brandScreen()
        .navigationTitle("Reimbursements")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func lineRow(_ line: ReimbursementLine) -> some View {
        let code = line.expense.currencyCode
        return NavigationLink { TransactionDetailView(transactionID: line.expense.id) } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text(line.expense.merchant ?? line.expense.title).font(.body.weight(.medium))
                    Spacer()
                    Text(line.grossMinorUnits.loanMoney(code)).monospacedDigit()
                }
                Text("Paid back \(line.reimbursedMinorUnits.loanMoney(code)) · Your cost \(line.netMinorUnits.loanMoney(code))")
                    .font(.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                if line.outstandingMinorUnits > 0 {
                    Text("Still expected \(line.outstandingMinorUnits.loanMoney(code))").font(.caption).foregroundStyle(Theme.textSecondary).monospacedDigit()
                }
            }
            .accessibilityElement(children: .combine)
        }
    }

    /// Only the transactions a purpose mentions, so a large history isn't turned into records.
    private func relevantRecords(_ ledger: LiabilityLedger) -> [TransactionRecord] {
        var ids = Set<UUID>()
        for c in ledger.classifications where c.purpose.canLinkExpense || c.purpose == .reimbursableExpense {
            ids.insert(c.transactionId)
            if let linked = c.linkedTransactionId { ids.insert(linked) }
        }
        guard !ids.isEmpty else { return [] }
        return transactions.filter { ids.contains($0.id) }.map(\.record)
    }
}

// MARK: Inbox review

/// Financial Inbox: recent transactions where a stored fact suggests a purpose. Opening one shows the question;
/// nothing is applied from here.
struct PurposeReviewSection: View {
    @Environment(AppContainer.self) private var app
    @FullLedger private var ledger
    @Query private var methods: [PaymentMethod]
    @Query private var recent: [MoneyTransaction]

    init() {
        let earliest = Date.now.addingTimeInterval(-Double(ClassificationAdvisor.reviewWindowDays + 366) * 86_400)
        _recent = Query(filter: #Predicate<MoneyTransaction> { $0.transactionDate >= earliest }, sort: \MoneyTransaction.transactionDate, order: .reverse)
    }

    var body: some View {
        let ledger = self.ledger
        // Without a loan, a personal debt or an expense waiting for money back there is no fact to suggest from.
        if !ledger.loans.isEmpty || !ledger.debts.isEmpty || ledger.classifications.contains(where: { $0.purpose == .reimbursableExpense }) {
            let records = recent.map(\.record)
            let items = ClassificationAdvisor.review(
                records, context: ClassificationContext(accounts: methods.map { .init(id: $0.id, name: $0.name, type: $0.type) }, ledger: ledger,
                                                        records: records, calendar: app.finance.calendar), now: .now)
            if !items.isEmpty {
                Section {
                    ForEach(items) { item in
                        NavigationLink { TransactionDetailView(transactionID: item.record.id) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(item.record.merchant ?? item.record.title).font(.body.weight(.medium))
                                    Spacer()
                                    Text(item.record.amountMinorUnits.loanMoney(item.record.currencyCode)).monospacedDigit()
                                }
                                Text("Possibly: \(item.suggestion.title)").font(.subheadline)
                                if let evidence = item.suggestion.evidence { Text(evidence).font(.caption).foregroundStyle(Theme.textSecondary) }
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                } header: {
                    Text("Check the Purpose")
                } footer: {
                    Text("Suggestions from your loans, money lent or borrowed and expenses waiting to be paid back. Nothing changes until you open one and confirm.")
                }
            }
        }
    }
}
