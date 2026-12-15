import SwiftData
import SwiftUI

enum LoanPaymentRoute: Identifiable, Hashable {
    /// A new payment for a loan.
    case record(loanId: UUID, kind: LoanPaymentKind)
    /// Enter or change the breakdown of a payment that is already recorded.
    case allocate(paymentId: UUID)

    var id: String {
        switch self {
        case .record(let id, let kind): "record-\(id.uuidString)-\(kind.rawValue)"
        case .allocate(let id): "allocate-\(id.uuidString)"
        }
    }
}

/// The typed parts of a payment. Parsing is strict: a part that doesn't parse makes the whole breakdown invalid,
/// so a typo can never be saved as zero.
struct AllocationText: Equatable {
    var principal = ""
    var interest = ""
    var fees = ""
    var escrow = ""
    var insurance = ""
    var other = ""

    init() {}

    init(_ a: LoanAllocation, currencyCode: String) {
        func text(_ v: Int64) -> String { v == 0 ? "" : TransactionDraft.editableAmount(v, currencyCode: currencyCode) }
        principal = text(a.principalMinorUnits); interest = text(a.interestMinorUnits); fees = text(a.feesMinorUnits)
        escrow = text(a.escrowMinorUnits); insurance = text(a.insuranceMinorUnits); other = text(a.otherMinorUnits)
    }

    /// The breakdown, or nil when a part isn't a valid amount. An empty part is zero.
    func allocation(currencyCode: String) -> LoanAllocation? {
        func value(_ text: String) -> Int64? {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return t.isEmpty ? 0 : CurrencyMath.parseTyped(t, currencyCode: currencyCode)
        }
        guard let p = value(principal), let i = value(interest), let f = value(fees), let e = value(escrow), let n = value(insurance),
              let o = value(other) else { return nil }
        return LoanAllocation(principalMinorUnits: p, interestMinorUnits: i, feesMinorUnits: f, escrowMinorUnits: e, insuranceMinorUnits: n,
                              otherMinorUnits: o)
    }
}

/// The breakdown fields with a running "left to assign" line. The parts must add up to the payment exactly.
struct AllocationFields: View {
    @Binding var text: AllocationText
    let paymentMinorUnits: Int64?
    let currencyCode: String
    let showsEscrow: Bool

    var body: some View {
        Section {
            field("Principal", $text.principal, id: "allocation.principal")
            field("Interest", $text.interest, id: "allocation.interest")
            field("Fees", $text.fees, id: "allocation.fees")
            if showsEscrow {
                field("Escrow", $text.escrow, id: "allocation.escrow")
                field("Insurance", $text.insurance, id: "allocation.insurance")
            }
            field("Other charges", $text.other, id: "allocation.other")
            statusRow
        } header: {
            Text("Breakdown From Your Statement")
        } footer: {
            Text(showsEscrow ? "Only principal lowers what you owe. Interest, fees, escrow, insurance and other charges count as spending. If your lender later pays a tax or insurance bill from escrow, mark that bill “Paid from escrow” so it isn't counted twice."
                             : "Only principal lowers what you owe. Interest, fees and other charges count as spending.")
        }
    }

    private func field(_ title: String, _ value: Binding<String>, id: String) -> some View {
        LabeledContent(title) {
            TextField("0", text: value).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
        }
    }

    @ViewBuilder
    private var statusRow: some View {
        if let payment = paymentMinorUnits, let a = text.allocation(currencyCode: currencyCode) {
            let left = a.remaining(ofPayment: payment)
            if left == 0 {
                Label("Adds up to \(payment.loanMoney(currencyCode))", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.income)
            } else if left > 0 {
                Label("\(left.loanMoney(currencyCode)) left to assign", systemImage: "circle.dashed").foregroundStyle(.secondary)
            } else {
                Label("\(left.magnitudeClamped.loanMoney(currencyCode)) more than the payment", systemImage: "exclamationmark.circle")
                    .foregroundStyle(Theme.warning)
            }
        } else if paymentMinorUnits != nil {
            Label("One of the amounts isn't valid", systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning)
        }
    }
}

/// Records a loan payment as one event, or edits the breakdown of one already recorded.
struct RecordLoanPaymentView: View {
    let route: LoanPaymentRoute
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FullLedger private var ledger
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    @State private var amountText = ""
    @State private var date = Date.now
    @State private var methodId: UUID?
    @State private var kind = LoanPaymentKind.regular
    @State private var knowsBreakdown = false
    @State private var parts = AllocationText()
    @State private var message: String?
    @State private var loaded = false
    @State private var recorded: RecordedLoanPayment?

    var body: some View {
        let ledger = self.ledger
        NavigationStack {
            Group {
                if let recorded {
                    confirmation(recorded, ledger: ledger)
                } else if let loan = loan(ledger) {
                    form(loan, ledger: ledger)
                } else {
                    ContentUnavailableView("No Longer Available", systemImage: "building.columns")
                }
            }
            .navigationTitle(navigationTitle)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if recorded == nil {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                    ToolbarItem(placement: .confirmationAction) { Button("Save") { save(ledger) }.accessibilityIdentifier("loanPayment.save") }
                }
            }
            .onAppear { load(ledger) }
        }
    }

    private var navigationTitle: String {
        switch route {
        case .record(_, let kind): kind == .extra ? "Extra Payment" : "Record Payment"
        case .allocate: "Payment Breakdown"
        }
    }

    private func existingPayment(_ ledger: LiabilityLedger) -> LoanPaymentFact? {
        guard case .allocate(let id) = route else { return nil }
        return ledger.payments.first { $0.id == id }
    }

    private func loan(_ ledger: LiabilityLedger) -> LoanRecord? {
        switch route {
        case .record(let id, _): ledger.loans.first { $0.id == id }
        case .allocate: existingPayment(ledger).flatMap { p in ledger.loans.first { $0.id == p.loanId } }
        }
    }

    private func payment(_ loan: LoanRecord, _ ledger: LiabilityLedger) -> Int64? {
        if let p = existingPayment(ledger) { return p.amountMinorUnits }
        return CurrencyMath.parseTyped(amountText, currencyCode: loan.currencyCode)
    }

    private func form(_ loan: LoanRecord, ledger: LiabilityLedger) -> some View {
        Form {
            if let p = existingPayment(ledger) {
                Section {
                    LabeledContent("Loan", value: loan.name)
                    LabeledContent("Payment", value: p.amountMinorUnits.loanMoney(loan.currencyCode))
                    LabeledContent("Date", value: LoanText.day(p.date))
                } footer: {
                    Text("The amount and date belong to the transaction. Change them by editing the transaction.")
                }
            } else {
                Section {
                    LabeledContent("Loan", value: loan.name)
                    TextField("Total paid", text: $amountText).keyboardType(.decimalPad).monospacedDigit()
                        .accessibilityIdentifier("loanPayment.amount")
                    DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                    Picker("Paid from", selection: $methodId) {
                        Text("Not specified").tag(UUID?.none)
                        ForEach(methods.filter { $0.isActive }) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    Picker("Kind", selection: $kind) { ForEach(LoanPaymentKind.allCases) { Text($0.title).tag($0) } }
                } footer: {
                    Text("This records one transaction for the money that left your account. Nothing else is created.")
                }
            }
            Section {
                Toggle("I know the breakdown", isOn: $knowsBreakdown).accessibilityIdentifier("loanPayment.knowsBreakdown")
            } footer: {
                if !knowsBreakdown {
                    Text("The payment is saved as cash paid. It doesn't lower the loan balance until you add the breakdown from your statement, and TallySeam won't guess it.")
                } else if kind == .extra {
                    Text("An extra payment isn't always applied to principal. Check how your lender applied it.")
                }
            }
            if knowsBreakdown {
                AllocationFields(text: $parts, paymentMinorUnits: payment(loan, ledger), currencyCode: loan.currencyCode, showsEscrow: loan.kind.hasEscrow)
            }
            if let message {
                Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
            }
        }
    }

    private func confirmation(_ r: RecordedLoanPayment, ledger: LiabilityLedger) -> some View {
        let code = r.transaction.currencyCode
        return List {
            Section {
                Label("Payment recorded", systemImage: "checkmark.circle.fill").font(.headline).foregroundStyle(Theme.income)
                LabeledContent("Cash paid", value: r.transaction.amountMinorUnits.loanMoney(code))
                if let a = r.payment.allocation {
                    LabeledContent("Principal", value: a.principalMinorUnits.loanMoney(code))
                    LabeledContent("Counts as spending", value: a.spendingMinorUnits.loanMoney(code))
                } else {
                    Text("No breakdown yet, so the loan balance is unchanged.").font(.footnote).foregroundStyle(.secondary)
                }
            }
            Section {
                Button("Done") { dismiss() }.accessibilityIdentifier("loanPayment.done")
                Button("Undo", role: .destructive) {
                    do {
                        try app.liabilities.undo(r)
                        dismiss()
                    } catch { message = error.localizedDescription }
                }
            } footer: {
                if let message { Text(message) }
            }
        }
    }

    private func load(_ ledger: LiabilityLedger) {
        guard !loaded, let loan = loan(ledger) else { return }
        loaded = true
        if let p = existingPayment(ledger) {
            knowsBreakdown = true
            if let a = p.allocation { parts = AllocationText(a, currencyCode: loan.currencyCode) }
            return
        }
        if case .record(_, let k) = route { kind = k }
        methodId = loan.paymentMethodId
        if kind == .regular, let p = loan.paymentMinorUnits { amountText = TransactionDraft.editableAmount(p, currencyCode: loan.currencyCode) }
    }

    private func save(_ ledger: LiabilityLedger) {
        message = nil
        guard let loan = loan(ledger) else { return }
        var allocation: LoanAllocation?
        if knowsBreakdown {
            guard let a = parts.allocation(currencyCode: loan.currencyCode) else { message = "One of the breakdown amounts isn't valid."; return }
            allocation = a
        }
        do {
            if let p = existingPayment(ledger) {
                try app.liabilities.setAllocation(allocation, paymentId: p.id, now: .now)
                dismiss()
            } else {
                guard let amount = CurrencyMath.parseTyped(amountText, currencyCode: loan.currencyCode), amount > 0 else {
                    message = LiabilityError.invalidAmount.errorDescription
                    return
                }
                recorded = try app.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: amount, date: date,
                                                                              paymentMethodId: methodId, kind: kind, allocation: allocation), now: .now)
                app.reminders.refresh()
            }
        } catch {
            message = error.localizedDescription
        }
    }
}

/// Links a transaction that is already recorded to a loan, after showing what will change. Nothing is linked until
/// the person confirms, and the transaction itself is never rewritten.
struct AssociateLoanView: View {
    let transactionId: UUID
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FullLedger private var ledger
    @Query private var transactions: [MoneyTransaction]
    @Query private var statementMatches: [ReconciliationMatch]
    @State private var loanId: UUID?
    @State private var kind = LoanPaymentKind.regular
    @State private var knowsBreakdown = true
    @State private var parts = AllocationText()
    @State private var message: String?

    init(transactionId: UUID, suggestedLoanId: UUID? = nil) {
        self.transactionId = transactionId
        _loanId = State(initialValue: suggestedLoanId)
        _transactions = Query(filter: #Predicate<MoneyTransaction> { $0.id == transactionId })
    }

    var body: some View {
        let ledger = self.ledger
        NavigationStack {
            Group {
                if let t = transactions.first {
                    form(t.record, ledger: ledger)
                } else {
                    ContentUnavailableView("Transaction Deleted", systemImage: "trash")
                }
            }
            .navigationTitle("Associate with Loan")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Confirm") { confirm() }.disabled(loanId == nil) }
            }
        }
    }

    private func form(_ record: TransactionRecord, ledger: LiabilityLedger) -> some View {
        let loans = ledger.loans.filter { $0.status.isOpen && $0.currencyCode == record.currencyCode }
        let loan = loans.first { $0.id == loanId }
        return Form {
            Section {
                LabeledContent("Transaction", value: record.merchant ?? record.title)
                LabeledContent("Amount", value: record.amountMinorUnits.loanMoney(record.currencyCode))
                LabeledContent("Date", value: LoanText.day(record.transactionDate))
            } header: {
                Text("1. This Payment")
            }
            Section {
                if loans.isEmpty {
                    Text("There's no open loan in \(record.currencyCode). Add the loan first under Loans & Debts.").foregroundStyle(.secondary)
                } else {
                    Picker("Loan", selection: $loanId) {
                        Text("Choose").tag(UUID?.none)
                        ForEach(loans) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                    Picker("Kind", selection: $kind) { ForEach(LoanPaymentKind.allCases) { Text($0.title).tag($0) } }
                }
            } header: {
                Text("2. The Loan")
            }
            Section {
                Toggle("I know the breakdown", isOn: $knowsBreakdown)
            } header: {
                Text("3. Principal, Interest and Fees")
            }
            if knowsBreakdown {
                AllocationFields(text: $parts, paymentMinorUnits: record.amountMinorUnits, currencyCode: record.currencyCode,
                                 showsEscrow: loan?.kind.hasEscrow ?? false)
            }
            if let loan { previewSection(record, loan: loan, ledger: ledger) }
            if let message {
                Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
            }
        }
    }

    private func previewSection(_ record: TransactionRecord, loan: LoanRecord, ledger: LiabilityLedger) -> some View {
        let allocation = knowsBreakdown ? parts.allocation(currencyCode: record.currencyCode) : nil
        let preview = LoanAssociationPreview.make(record: record, loan: loan, allocation: allocation, ledger: ledger,
                                                  hasReceipt: record.receiptId != nil,
                                                  hasStatementMatch: statementMatches.contains { $0.transactionId == record.id },
                                                  hasBill: record.recurringBillId != nil, now: .now, calendar: app.finance.calendar)
        return Section {
            LabeledContent("Counts as spending now", value: preview.spendingBeforeMinorUnits.loanMoney(record.currencyCode))
            LabeledContent("After linking", value: preview.spendingAfterMinorUnits.loanMoney(record.currencyCode))
            if let before = preview.balanceBeforeMinorUnits, let after = preview.balanceAfterMinorUnits {
                LabeledContent("Loan balance", value: before == after ? before.loanMoney(loan.currencyCode)
                                                                      : "\(before.loanMoney(loan.currencyCode)) → \(after.loanMoney(loan.currencyCode))")
            }
            ForEach(preview.notes, id: \.self) { note in
                Label(note, systemImage: "info.circle").font(.footnote).foregroundStyle(.secondary)
            }
        } header: {
            Text("4. What Changes")
        }
    }

    private func confirm() {
        message = nil
        guard let loanId, let t = transactions.first else { return }
        var allocation: LoanAllocation?
        if knowsBreakdown {
            guard let a = parts.allocation(currencyCode: t.currencyCode) else { message = "One of the breakdown amounts isn't valid."; return }
            allocation = a
        }
        do {
            try app.liabilities.associate(transactionId: t.id, loanId: loanId, allocation: allocation, kind: kind, now: .now)
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}

// MARK: Balance, changes and rates

enum LoanBalanceRoute: Identifiable, Hashable {
    case update(loanId: UUID)
    case change(loanId: UUID)
    case rate(loanId: UUID)

    var id: String {
        switch self {
        case .update(let id): "update-\(id.uuidString)"
        case .change(let id): "change-\(id.uuidString)"
        case .rate(let id): "rate-\(id.uuidString)"
        }
    }
    var loanId: UUID {
        switch self {
        case .update(let id), .change(let id), .rate(let id): id
        }
    }
}

struct LoanBalanceEditorView: View {
    let route: LoanBalanceRoute
    let currencyCode: String
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var date = Date.now
    @State private var kind = LoanBalanceEventKind.capitalizedInterest
    @State private var note = ""
    @State private var message: String?

    var body: some View {
        NavigationStack {
            Form {
                switch route {
                case .update:
                    Section {
                        TextField("Principal owed", text: $amountText).keyboardType(.decimalPad).monospacedDigit()
                            .accessibilityIdentifier("loanBalance.amount")
                        DatePicker("As of", selection: $date, in: ...Date.now, displayedComponents: .date)
                    } footer: {
                        Text("From your lender's statement. Payments dated on or before this day are already inside this balance and won't be taken off again; later confirmed payments will.")
                    }
                case .change:
                    Section {
                        Picker("What changed", selection: $kind) {
                            ForEach(LoanBalanceEventKind.allCases.filter { $0 != .reportedBalance }) { Text($0.title).tag($0) }
                        }
                        TextField("Amount", text: $amountText).keyboardType(.decimalPad).monospacedDigit()
                        DatePicker("Date", selection: $date, in: ...Date.now, displayedComponents: .date)
                    } footer: {
                        Text(kind == .forgiveness ? "Record only what your lender has confirmed. TallySeam doesn't work out eligibility for forgiveness or any repayment programme."
                                                  : "Record what your statement shows. This changes the balance from this date on.")
                    }
                case .rate:
                    Section {
                        TextField("New yearly rate, such as 7.25", text: $amountText).keyboardType(.decimalPad).monospacedDigit()
                        DatePicker("From", selection: $date, displayedComponents: .date)
                    } footer: {
                        Text("Estimates use this rate from that date. Recorded payments aren't changed.")
                    }
                }
                Section { TextField("Note (optional)", text: $note) }
                if let message {
                    Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("loanBalance.save") }
            }
        }
    }

    private var title: String {
        switch route {
        case .update: "Update Balance"
        case .change: "Balance Change"
        case .rate: "Rate Change"
        }
    }

    private func save() {
        message = nil
        do {
            switch route {
            case .update(let loanId):
                guard let v = CurrencyMath.parseTyped(amountText, currencyCode: currencyCode) else { message = "Enter the balance. Use 0 if nothing is owed."; return }
                try app.liabilities.addBalanceEvent(LoanBalanceEventRecord(loanId: loanId, date: date, kind: .reportedBalance, amountMinorUnits: v,
                                                                           note: note, createdAt: .now), now: .now)
            case .change(let loanId):
                guard let v = CurrencyMath.parseTyped(amountText, currencyCode: currencyCode), v > 0 else {
                    message = LiabilityError.invalidAmount.errorDescription
                    return
                }
                try app.liabilities.addBalanceEvent(LoanBalanceEventRecord(loanId: loanId, date: date, kind: kind, amountMinorUnits: v, note: note,
                                                                           createdAt: .now), now: .now)
            case .rate(let loanId):
                guard let r = LoanRate.parse(amountText) else { message = LiabilityError.invalidRate.errorDescription; return }
                try app.liabilities.addRateChange(LoanRateChangeRecord(loanId: loanId, effectiveDate: date, rateMilliPercent: r, note: note,
                                                                       createdAt: .now), now: .now)
            }
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}
