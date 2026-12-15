import Foundation

// What one transaction means, in plain words, for the transaction detail screen. Pure and deterministic.
// Every line comes from the transaction and the rows the person linked to it. A relationship that isn't stored is
// never shown.

struct TransactionExplanation: Equatable, Sendable {
    struct Line: Hashable, Sendable, Identifiable {
        var label: String
        var minorUnits: Int64
        var id: String { label }
    }

    /// The confirmed purpose, or `.unclassified`.
    var purpose: TransactionPurpose
    /// What happened.
    var headline: String
    /// Where the money went or came from, and which account, loan or person was affected. nil when nothing is stored.
    var affected: String?
    /// How the amount divides (principal, interest…), when a breakdown is confirmed.
    var lines: [Line] = []
    /// How much of the amount counts as spending.
    var spendingMinorUnits: Int64 = 0
    /// How much counts as income.
    var incomeMinorUnits: Int64 = 0
    /// How much reduced a debt the person owes.
    var debtReductionMinorUnits: Int64 = 0
    /// What still needs the person, if anything.
    var needsConfirmation: String?
}

enum TransactionExplainer {
    /// `accountNames` maps payment method ids to names, for transfers.
    static func explain(_ record: TransactionRecord, ledger: LiabilityLedger, accountNames: [UUID: String] = [:],
                        allRecords: [TransactionRecord] = []) -> TransactionExplanation {
        let amount = CurrencyMath.clampedAmount(record.amountMinorUnits)
        let direction = CashDirection(record)
        let classification = ledger.classifications.first { $0.transactionId == record.id && $0.purpose.directions.contains(direction) }
        let purpose = classification?.purpose ?? .unclassified
        var e = TransactionExplanation(purpose: purpose, headline: purpose == .unclassified ? defaultHeadline(record) : purpose.explanation)

        // By type, before any purpose.
        switch record.transactionType {
        case .expense: if !record.isRefund { e.spendingMinorUnits = amount }
        case .income: if !record.isRefund { e.incomeMinorUnits = amount }
        case .transfer:
            let from = record.paymentMethodId.flatMap { accountNames[$0] }
            let to = record.transferDestinationPaymentMethodId.flatMap { accountNames[$0] }
            if let from, let to { e.affected = "From \(from) to \(to)." }
            else if let to { e.affected = "To \(to)." }
            else if let from { e.affected = "From \(from)." }
        case .adjustment: break
        }
        guard let c = classification else { return e }

        if c.purpose.treatment == .notCounted {
            e.spendingMinorUnits = 0
            e.incomeMinorUnits = 0
        }
        let who = c.counterparty.map { " \($0)" } ?? ""
        switch c.purpose {
        case .loanPayment:
            let loan = c.loanId.flatMap { id in ledger.loans.first { $0.id == id } }
            e.affected = loan.map { "\($0.name)\($0.lender.isEmpty ? "" : ", \($0.lender)")." }
            if let a = ledger.payments.first(where: { $0.payment.transactionId == record.id })?.allocation, a.isValid(forPayment: record.amountMinorUnits) {
                let parts: [(String, Int64)] = [("Principal", a.principalMinorUnits), ("Interest", a.interestMinorUnits), ("Fees", a.feesMinorUnits),
                                                ("Escrow", a.escrowMinorUnits), ("Insurance", a.insuranceMinorUnits), ("Other charges", a.otherMinorUnits)]
                e.lines = parts.filter { $0.1 > 0 || $0.0 == "Principal" || $0.0 == "Interest" }.map { .init(label: $0.0, minorUnits: $0.1) }
                e.spendingMinorUnits = a.spendingMinorUnits
                e.debtReductionMinorUnits = a.principalMinorUnits
                if a.principalMinorUnits == amount { e.headline = TransactionPurpose.loanPrincipalRepayment.explanation }
            } else {
                // Nothing is invented: without a breakdown the debt isn't reduced, and the payment counts as recorded.
                e.needsConfirmation = "Enter the principal and interest from your statement. Until then this payment doesn't lower the loan balance."
            }
        case .loanDisbursement:
            e.affected = c.loanId.flatMap { id in ledger.loans.first { $0.id == id } }.map { "\($0.name)." }
        case .moneyLent: e.affected = "Owed to you by\(who.isEmpty ? " the person you lent it to" : who)."
        case .moneyBorrowed: e.affected = "You owe it to\(who.isEmpty ? " the lender" : who)."
        case .loanRepaymentReceived: e.affected = "Lowers what\(who.isEmpty ? " they owe" : "\(who) owes") you."
        case .borrowedMoneyRepaid:
            e.affected = "Lowers what you owe\(who)."
            e.debtReductionMinorUnits = amount
        case .reimbursement, .refund:
            if let expenseId = c.linkedTransactionId, let expense = allRecords.first(where: { $0.id == expenseId }) {
                e.affected = "Lowers the expense “\(expense.title)” from \(expense.transactionDate.formatted(date: .abbreviated, time: .omitted))."
            } else {
                e.needsConfirmation = "Link the expense this pays back, so that expense shows what it really cost you."
            }
        case .reimbursableExpense:
            let back = LedgerReporting.paidBackByExpense(allRecords, classifications: ledger.classifications)[record.id] ?? 0
            let expected = min(amount, c.expectedBackMinorUnits ?? amount)
            e.lines = [.init(label: "Expense", minorUnits: amount), .init(label: "Paid back so far", minorUnits: min(amount, back)),
                       .init(label: "Still expected", minorUnits: max(0, expected.subtractingClamped(back)))]
            e.spendingMinorUnits = max(0, amount.subtractingClamped(back))
        case .creditCardRepayment:
            if e.affected == nil, let name = c.counterparty { e.affected = "\(name)." }
        default:
            if e.affected == nil, let name = c.counterparty { e.affected = name + "." }
        }
        // An ordinary expense with reimbursements linked to it.
        if c.purpose != .reimbursableExpense, record.transactionType == .expense, !record.isRefund {
            let back = LedgerReporting.paidBackByExpense(allRecords, classifications: ledger.classifications)[record.id] ?? 0
            if back > 0 {
                e.lines.append(.init(label: "Paid back to you", minorUnits: min(amount, back)))
                e.spendingMinorUnits = max(0, e.spendingMinorUnits.subtractingClamped(back))
            }
        }
        return e
    }

    private static func defaultHeadline(_ r: TransactionRecord) -> String {
        switch r.transactionType {
        case .expense: r.isRefund ? "A refund of money you spent." : "Money you spent."
        case .income: "Money you received."
        case .transfer: "Money moved between accounts."
        case .adjustment: "A balance correction."
        }
    }
}

/// What linking a recorded transaction to a loan would change, shown before the person confirms. Pure: it reads the
/// same projections the reports use, with and without the link.
struct LoanAssociationPreview: Equatable, Sendable {
    var spendingBeforeMinorUnits: Int64
    var spendingAfterMinorUnits: Int64
    var principalMinorUnits: Int64
    var balanceBeforeMinorUnits: Int64?
    var balanceAfterMinorUnits: Int64?
    /// Plain sentences: what stays, what changes.
    var notes: [String]

    static func make(record: TransactionRecord, loan: LoanRecord, allocation: LoanAllocation?, ledger: LiabilityLedger,
                     hasReceipt: Bool, hasStatementMatch: Bool, hasBill: Bool, now: Date, calendar: Calendar) -> LoanAssociationPreview {
        let amount = CurrencyMath.clampedAmount(record.amountMinorUnits)
        let before = record.transactionType == .expense && !record.isRefund ? amount : 0
        var after = before
        var notes: [String] = ["The transaction keeps its amount, date and identity. No second transaction is created."]
        let valid = allocation.map { $0.isValid(forPayment: record.amountMinorUnits) } ?? false
        if let a = allocation, valid {
            after = a.spendingMinorUnits
            if a.principalMinorUnits > 0 {
                notes.append("\(CurrencyMath.format(a.principalMinorUnits, currencyCode: record.currencyCode)) of principal stops counting as spending in reports and lowers the loan balance.")
            }
            if record.transactionType == .transfer, a.spendingMinorUnits > 0 {
                notes.append("This is recorded as a transfer, so none of it counts as spending today. Its interest, fees and other charges (\(CurrencyMath.format(a.spendingMinorUnits, currencyCode: record.currencyCode))) will count as spending.")
            }
        } else {
            notes.append("Without a breakdown the loan balance isn't changed and the payment counts as it does now. You can add the breakdown later.")
        }
        notes.append("Budgets and Daily Allowance count the whole payment, because the money has left your plan.")
        if hasReceipt { notes.append("Its receipt stays attached.") }
        if hasStatementMatch { notes.append("Its statement match stays as it is.") }
        if hasBill { notes.append("It stays recorded as a bill payment.") }
        let balance = ledger.balance(of: loan, asOf: max(now, record.transactionDate), calendar: calendar)
        var balanceAfter = balance?.principalMinorUnits
        if let b = balance, let a = allocation, valid {
            // A payment dated on or before the latest reported balance is already inside that balance.
            if record.transactionDate >= calendar.dayRange(containing: b.reportedOn).end {
                balanceAfter = max(0, b.principalMinorUnits.subtractingClamped(a.principalMinorUnits))
            } else if a.principalMinorUnits > 0 {
                notes.append("This payment is dated on or before your last balance update (\(b.reportedOn.formatted(date: .abbreviated, time: .omitted))), so that balance already includes it and it isn't taken off again.")
            }
        }
        return LoanAssociationPreview(spendingBeforeMinorUnits: before, spendingAfterMinorUnits: after,
                                      principalMinorUnits: valid ? (allocation?.principalMinorUnits ?? 0) : 0,
                                      balanceBeforeMinorUnits: balance?.principalMinorUnits, balanceAfterMinorUnits: balanceAfter, notes: notes)
    }
}
