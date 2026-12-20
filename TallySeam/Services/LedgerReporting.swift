import Foundation

// How confirmed purposes change spending and income totals. Pure and deterministic.
//
// One transaction is one cash event. Its effects (spending, debt reduction, money lent, a reimbursement) are
// derived here from the rows linked to it, each time, and are never stored as totals. The same pattern as
// `SplitMath.personalRecords`: totals are calculated over the records this returns.

/// What the records are for.
enum ReportingMode: Sendable {
    /// Spending and income as they are reported: debt principal is not spending.
    case spending
    /// Money that has left the spending plan: debt payments count in full.
    case cashPlan
}

enum LedgerReporting {
    /// Records as they count in spending and income totals:
    /// - a transaction whose confirmed purpose is not spending or income (a transfer between own accounts, money lent
    ///   or borrowed, principal, an investment contribution, a card repayment, a reimbursement received) is left out;
    /// - a loan payment with a confirmed breakdown counts only its interest, fees, escrow, insurance and other charges;
    /// - a loan payment without a breakdown counts as it was recorded, because nothing may be invented for it;
    /// - a loan payment recorded as a transfer counts its confirmed interest, fees and other charges as spending;
    /// - an expense with reimbursements or refunds linked to it counts what is left after them.
    /// Transactions with no classification, transfers and adjustments are returned unchanged. A classification that
    /// no longer fits the way the money moved (the transaction was edited since) is ignored.
    ///
    /// With `.cashPlan` (budgets, Daily Allowance, forecasts) a loan payment and money paid back to a person count in
    /// full instead: the money has left the plan even though part of it reduced a debt, so paying a loan never makes
    /// the allowance grow. Everything else is the same.
    static func reportingRecords(_ records: [TransactionRecord], ledger: LiabilityLedger, mode: ReportingMode = .spending) -> [TransactionRecord] {
        guard !ledger.classifications.isEmpty || !ledger.payments.isEmpty else { return records }
        let purposes = Dictionary(ledger.classifications.map { ($0.transactionId, $0) }, uniquingKeysWith: { a, _ in a })
        let payments = Dictionary(ledger.payments.map { ($0.payment.transactionId, $0) }, uniquingKeysWith: { a, _ in a })
        let paidBack = paidBackByExpense(records, classifications: ledger.classifications)
        return records.compactMap { record in
            var r = record
            if r.transactionType == .transfer {
                guard purposes[r.id]?.purpose == .loanPayment, payments[r.id] != nil else { return r }
                if mode == .cashPlan {
                    // The whole payment left the plan, whatever its parts.
                    r.transactionType = .expense
                    r.transferDestinationPaymentMethodId = nil
                    return r
                }
                // A loan payment recorded as a transfer: its confirmed interest, fees and other charges are spending.
                // Without a breakdown it stays a transfer, because nothing may be invented for it.
                guard let allocation = payments[r.id]?.allocation, allocation.isValid(forPayment: r.amountMinorUnits),
                      allocation.spendingMinorUnits > 0 else { return r }
                r.transactionType = .expense
                r.amountMinorUnits = allocation.spendingMinorUnits
                r.transferDestinationPaymentMethodId = nil
                return r
            }
            guard r.transactionType == .expense || r.transactionType == .income else { return r }
            if let c = purposes[r.id], c.purpose.directions.contains(CashDirection(r)) {
                switch c.purpose.treatment {
                case .notCounted:
                    if mode == .cashPlan, c.purpose == .borrowedMoneyRepaid { break }
                    return nil
                case .byAllocation:
                    if mode == .spending, r.transactionType == .expense, !r.isRefund, let allocation = payments[r.id]?.allocation,
                       allocation.isValid(forPayment: r.amountMinorUnits) {
                        r.amountMinorUnits = allocation.spendingMinorUnits
                        if r.amountMinorUnits == 0 { return nil }
                    }
                case .counted:
                    break
                }
            }
            if r.transactionType == .expense, !r.isRefund, let back = paidBack[r.id] {
                r.amountMinorUnits = max(0, r.amountMinorUnits.subtractingClamped(back))
                if r.amountMinorUnits == 0 { return nil }
            }
            return r
        }
    }

    /// For each expense: the total of the reimbursements and refunds linked to it, in the expense's currency.
    static func paidBackByExpense(_ records: [TransactionRecord], classifications: [TransactionClassificationRecord]) -> [UUID: Int64] {
        let links = classifications.filter { $0.purpose.canLinkExpense && $0.linkedTransactionId != nil }
        guard !links.isEmpty else { return [:] }
        let byId = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var back: [UUID: Int64] = [:]
        for c in links {
            guard let expenseId = c.linkedTransactionId, let source = byId[c.transactionId], let expense = byId[expenseId],
                  source.currencyCode == expense.currencyCode, source.transactionType == .income, !source.isRefund else { continue }
            back[expenseId, default: 0] = back[expenseId, default: 0].addingClamped(CurrencyMath.clampedAmount(source.amountMinorUnits))
        }
        return back
    }
}

// MARK: Cash flow

/// Where money went in a period, in one currency. Cash out is every recorded outflow; the lines under it say how
/// much of that was spending and how much reduced debt or moved to something the person still owns.
struct CashFlowBreakdown: Equatable, Sendable {
    var currencyCode: String
    /// Everything recorded as leaving the person's accounts (expenses, net of refunds), whatever it was for.
    var cashOutMinorUnits: Int64 = 0
    /// The part of cash out that counts as spending.
    var spendingMinorUnits: Int64 = 0
    /// Confirmed principal paid on loans and money paid back to people.
    var debtPrincipalMinorUnits: Int64 = 0
    /// Confirmed loan interest and fees (already inside spending).
    var interestAndFeesMinorUnits: Int64 = 0
    /// Escrow and insurance paid with loan payments (already inside spending).
    var escrowAndInsuranceMinorUnits: Int64 = 0
    /// Moved to investments or savings (expenses or transfers with that confirmed purpose), or lent: still the person's.
    var movedOrLentMinorUnits: Int64 = 0
    /// Loan payments without a breakdown. They count as spending until the breakdown is entered.
    var unallocatedLoanPaymentsMinorUnits: Int64 = 0
    /// Everything recorded as coming in.
    var cashInMinorUnits: Int64 = 0
    /// The part of cash in that counts as income.
    var incomeMinorUnits: Int64 = 0
    /// Borrowed, paid back to the person, reimbursed or moved from the person's own accounts: not income.
    var notIncomeMinorUnits: Int64 { cashInMinorUnits.subtractingClamped(incomeMinorUnits) }
    /// Cash out that was neither spending, debt principal nor moved or lent (card repayments, cash withdrawals…).
    var otherNotSpendingMinorUnits: Int64 {
        max(0, cashOutMinorUnits.subtractingClamped(spendingMinorUnits).subtractingClamped(debtPrincipalMinorUnits)
            .subtractingClamped(movedOrLentMinorUnits))
    }
    /// True when a confirmed purpose makes any line differ from the plain income and expense totals.
    var hasDetail: Bool {
        cashOutMinorUnits != spendingMinorUnits || cashInMinorUnits != incomeMinorUnits || interestAndFeesMinorUnits != 0
            || unallocatedLoanPaymentsMinorUnits != 0
    }
}

extension LedgerReporting {
    /// `records` are personal records (after `SplitMath.personalRecords`), before `reportingRecords`.
    static func cashFlow(_ records: [TransactionRecord], ledger: LiabilityLedger, in range: DateRange, currencyCode: String,
                         calendar: Calendar) -> CashFlowBreakdown {
        var b = CashFlowBreakdown(currencyCode: currencyCode)
        let finance = FinanceCalculationService(calendar: calendar)
        let raw = finance.summary(of: records, in: range, currencyCode: currencyCode)
        let counted = finance.summary(of: reportingRecords(records, ledger: ledger), in: range, currencyCode: currencyCode)
        b.cashOutMinorUnits = raw.expenseMinorUnits
        b.cashInMinorUnits = raw.incomeMinorUnits
        b.spendingMinorUnits = counted.expenseMinorUnits
        b.incomeMinorUnits = counted.incomeMinorUnits
        let purposes = Dictionary(ledger.classifications.map { ($0.transactionId, $0.purpose) }, uniquingKeysWith: { a, _ in a })
        let payments = Dictionary(ledger.payments.map { ($0.payment.transactionId, $0) }, uniquingKeysWith: { a, _ in a })
        for r in records where !r.isRefund && r.currencyCode == currencyCode && range.contains(r.reportingDate(in: calendar)) {
            guard r.transactionType == .expense || r.transactionType == .transfer, let purpose = purposes[r.id] else { continue }
            let amount = CurrencyMath.clampedAmount(r.amountMinorUnits)
            if r.transactionType == .transfer {
                // A transfer between the person's everyday accounts is neither cash out nor cash in. A loan payment
                // leaves them, and so does money moved into an investment or savings account: it is still the
                // person's, so it is shown on its own line ("Invested, saved or lent") and never as spending.
                // Money taken back out of an investment account is cash in that is not income.
                switch purpose {
                case .loanPayment, .investmentContribution, .savingsContribution:
                    b.cashOutMinorUnits = b.cashOutMinorUnits.addingClamped(amount)
                case .investmentWithdrawal:
                    b.cashInMinorUnits = b.cashInMinorUnits.addingClamped(amount)
                    continue
                default:
                    continue
                }
            }
            switch purpose {
            case .loanPayment:
                if let a = payments[r.id]?.allocation, a.isValid(forPayment: r.amountMinorUnits) {
                    b.debtPrincipalMinorUnits = b.debtPrincipalMinorUnits.addingClamped(a.principalMinorUnits)
                    b.interestAndFeesMinorUnits = b.interestAndFeesMinorUnits.addingClamped(a.interestMinorUnits).addingClamped(a.feesMinorUnits)
                    b.escrowAndInsuranceMinorUnits = b.escrowAndInsuranceMinorUnits.addingClamped(a.escrowMinorUnits).addingClamped(a.insuranceMinorUnits)
                } else {
                    b.unallocatedLoanPaymentsMinorUnits = b.unallocatedLoanPaymentsMinorUnits.addingClamped(amount)
                }
            case .borrowedMoneyRepaid:
                b.debtPrincipalMinorUnits = b.debtPrincipalMinorUnits.addingClamped(amount)
            case .investmentContribution, .savingsContribution, .moneyLent:
                b.movedOrLentMinorUnits = b.movedOrLentMinorUnits.addingClamped(amount)
            default:
                break
            }
        }
        return b
    }
}

// MARK: Reimbursements

/// One expense and what has come back for it.
struct ReimbursementLine: Hashable, Sendable, Identifiable {
    var expense: TransactionRecord
    /// The expense as recorded.
    var grossMinorUnits: Int64
    /// Linked reimbursements and refunds, at most the expense.
    var reimbursedMinorUnits: Int64
    /// What the person expects back in total, when they marked the expense as reimbursable.
    var expectedMinorUnits: Int64?
    var id: UUID { expense.id }
    var netMinorUnits: Int64 { max(0, grossMinorUnits.subtractingClamped(reimbursedMinorUnits)) }
    /// What is still expected back. Zero when the expense was never marked as reimbursable.
    var outstandingMinorUnits: Int64 { max(0, (expectedMinorUnits ?? 0).subtractingClamped(reimbursedMinorUnits)) }
}

struct ReimbursementReport: Equatable, Sendable {
    var lines: [ReimbursementLine] = []
    /// Money marked as a reimbursement or refund that isn't linked to an expense yet. It is not income, and no
    /// expense has been lowered for it.
    var unlinked: [TransactionRecord] = []
    var outstandingByCurrency: [CurrencyAmount] = []
}

extension LedgerReporting {
    /// `records` are raw transaction records.
    static func reimbursements(_ records: [TransactionRecord], ledger: LiabilityLedger) -> ReimbursementReport {
        let byId = Dictionary(records.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let back = paidBackByExpense(records, classifications: ledger.classifications)
        var expected: [UUID: Int64?] = [:]
        for c in ledger.classifications where c.purpose == .reimbursableExpense { expected.updateValue(c.expectedBackMinorUnits, forKey: c.transactionId) }
        var report = ReimbursementReport()
        var outstanding: [String: Int64] = [:]
        for id in Set(back.keys).union(expected.keys) {
            guard let expense = byId[id], expense.transactionType == .expense, !expense.isRefund else { continue }
            let gross = CurrencyMath.clampedAmount(expense.amountMinorUnits)
            let wanted: Int64? = expected.keys.contains(id) ? min(gross, (expected[id] ?? nil) ?? gross) : nil
            let line = ReimbursementLine(expense: expense, grossMinorUnits: gross, reimbursedMinorUnits: min(gross, back[id] ?? 0),
                                         expectedMinorUnits: wanted)
            report.lines.append(line)
            if line.outstandingMinorUnits > 0 {
                outstanding[expense.currencyCode, default: 0] = outstanding[expense.currencyCode, default: 0].addingClamped(line.outstandingMinorUnits)
            }
        }
        report.lines.sort { $0.expense.transactionDate != $1.expense.transactionDate ? $0.expense.transactionDate > $1.expense.transactionDate
                                                                                    : $0.id.uuidString < $1.id.uuidString }
        report.unlinked = ledger.classifications
            .filter { $0.purpose.canLinkExpense && ($0.linkedTransactionId == nil || byId[$0.linkedTransactionId ?? $0.transactionId] == nil) }
            .compactMap { byId[$0.transactionId] }
            .sorted { $0.transactionDate != $1.transactionDate ? $0.transactionDate > $1.transactionDate : $0.id.uuidString < $1.id.uuidString }
        report.outstandingByCurrency = outstanding.map { CurrencyAmount(currencyCode: $0.key, minorUnits: $0.value) }
            .sorted { $0.currencyCode < $1.currencyCode }
        return report
    }
}
