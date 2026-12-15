import Foundation

// Loan balances and totals. Pure and deterministic: no SwiftData, no clock.
//
// Balance-as-of rule (one rule, used everywhere):
//   1. Start from the latest balance the person reported on or before the day asked about.
//   2. Take off the confirmed principal of payments dated after that report's day.
//   3. Add later disbursements, capitalized interest and added charges; take off later forgiveness and reductions.
// A payment dated on or before the day of a reported balance is already inside that balance and is never applied
// again. A payment without a confirmed breakdown never changes the principal.

/// A payment with the date and amount of its transaction, ready for maths.
struct LoanPaymentFact: Hashable, Sendable, Identifiable {
    var payment: LoanPaymentRecord
    var date: Date
    var amountMinorUnits: Int64
    var id: UUID { payment.id }
    var loanId: UUID { payment.loanId }
    var allocation: LoanAllocation? { payment.allocation }
}

struct LoanBalance: Equatable, Sendable {
    /// The principal owed, never below zero.
    var principalMinorUnits: Int64
    /// The day of the reported balance this starts from.
    var reportedOn: Date
    var reportedMinorUnits: Int64
    /// Confirmed principal applied since that report.
    var principalPaidSinceReport: Int64
    /// Changes since the report other than payments (positive raises the balance).
    var otherChangesSinceReport: Int64
    /// Payments since the report that have no breakdown yet, and their cash total. They are not applied.
    var unallocatedPaymentCount: Int
    var unallocatedMinorUnits: Int64
    /// Confirmed principal beyond what was owed (the balance stops at zero).
    var overpaidMinorUnits: Int64
}

struct LoanTotals: Equatable, Sendable {
    var principalPaidMinorUnits: Int64 = 0
    var interestPaidMinorUnits: Int64 = 0
    var feesPaidMinorUnits: Int64 = 0
    var escrowPaidMinorUnits: Int64 = 0
    var insurancePaidMinorUnits: Int64 = 0
    var otherPaidMinorUnits: Int64 = 0
    /// Every payment's cash, with or without a breakdown.
    var cashPaidMinorUnits: Int64 = 0
    var paymentCount = 0
    var unallocatedCount = 0
    var unallocatedMinorUnits: Int64 = 0
    var forgivenMinorUnits: Int64 = 0
    var capitalizedMinorUnits: Int64 = 0
}

/// One point of recorded balance history, for the chart. Only days where something was recorded.
struct LoanHistoryPoint: Hashable, Sendable, Identifiable {
    var date: Date
    var principalMinorUnits: Int64
    var id: Date { date }
}

enum LoanMath {
    /// The principal owed at the end of `asOf`'s day, or nil when no balance has been reported by then.
    static func balance(loanId: UUID, events: [LoanBalanceEventRecord], payments: [LoanPaymentFact], asOf: Date,
                        calendar: Calendar) -> LoanBalance? {
        let dayEnd = calendar.dayRange(containing: asOf).end
        let mine = events.filter { $0.loanId == loanId && $0.date < dayEnd }
        guard let report = mine.filter({ $0.kind == .reportedBalance })
            .max(by: { ($0.date, $0.createdAt) < ($1.date, $1.createdAt) }) else { return nil }
        let reportDayEnd = calendar.dayRange(containing: report.date).end
        var paid: Int64 = 0, unallocated: Int64 = 0, unallocatedCount = 0
        for p in payments where p.loanId == loanId && p.date >= reportDayEnd && p.date < dayEnd {
            if let a = p.allocation {
                paid = paid.addingClamped(CurrencyMath.clampedAmount(a.principalMinorUnits))
            } else {
                unallocated = unallocated.addingClamped(CurrencyMath.clampedAmount(p.amountMinorUnits))
                unallocatedCount += 1
            }
        }
        var other: Int64 = 0
        for e in mine where e.kind != .reportedBalance && e.date >= reportDayEnd {
            other = other.addingClamped(CurrencyMath.clampedAmount(e.amountMinorUnits).multipliedClamped(by: e.kind.sign))
        }
        let reported = CurrencyMath.clampedAmount(report.amountMinorUnits)
        let raw = reported.subtractingClamped(paid).addingClamped(other)
        return LoanBalance(principalMinorUnits: max(0, raw), reportedOn: report.date, reportedMinorUnits: reported,
                           principalPaidSinceReport: paid, otherChangesSinceReport: other, unallocatedPaymentCount: unallocatedCount,
                           unallocatedMinorUnits: unallocated, overpaidMinorUnits: raw < 0 ? raw.magnitudeClamped : 0)
    }

    /// Everything confirmed for a loan, over all recorded time.
    static func totals(loanId: UUID, events: [LoanBalanceEventRecord], payments: [LoanPaymentFact]) -> LoanTotals {
        var t = LoanTotals()
        for p in payments where p.loanId == loanId {
            t.paymentCount += 1
            t.cashPaidMinorUnits = t.cashPaidMinorUnits.addingClamped(CurrencyMath.clampedAmount(p.amountMinorUnits))
            guard let a = p.allocation else {
                t.unallocatedCount += 1
                t.unallocatedMinorUnits = t.unallocatedMinorUnits.addingClamped(CurrencyMath.clampedAmount(p.amountMinorUnits))
                continue
            }
            t.principalPaidMinorUnits = t.principalPaidMinorUnits.addingClamped(a.principalMinorUnits)
            t.interestPaidMinorUnits = t.interestPaidMinorUnits.addingClamped(a.interestMinorUnits)
            t.feesPaidMinorUnits = t.feesPaidMinorUnits.addingClamped(a.feesMinorUnits)
            t.escrowPaidMinorUnits = t.escrowPaidMinorUnits.addingClamped(a.escrowMinorUnits)
            t.insurancePaidMinorUnits = t.insurancePaidMinorUnits.addingClamped(a.insuranceMinorUnits)
            t.otherPaidMinorUnits = t.otherPaidMinorUnits.addingClamped(a.otherMinorUnits)
        }
        for e in events where e.loanId == loanId {
            if e.kind == .forgiveness { t.forgivenMinorUnits = t.forgivenMinorUnits.addingClamped(e.amountMinorUnits) }
            if e.kind == .capitalizedInterest { t.capitalizedMinorUnits = t.capitalizedMinorUnits.addingClamped(e.amountMinorUnits) }
        }
        return t
    }

    /// How much of the original amount is paid down, 0...1, or nil when the original amount isn't known.
    static func progress(original: Int64?, current: Int64) -> Decimal? {
        guard let original, original > 0 else { return nil }
        let paid = max(0, original.subtractingClamped(current))
        return min(1, Decimal(paid) / Decimal(original))
    }

    /// The recorded balance on each day something was recorded (a report, a confirmed payment or another change),
    /// oldest first. Nothing is filled in between: days with no record have no point.
    static func history(loanId: UUID, events: [LoanBalanceEventRecord], payments: [LoanPaymentFact], through: Date,
                        calendar: Calendar) -> [LoanHistoryPoint] {
        var days = Set<Date>()
        for e in events where e.loanId == loanId && e.date <= through { days.insert(calendar.startOfDay(for: e.date)) }
        for p in payments where p.loanId == loanId && p.allocation != nil && p.date <= through { days.insert(calendar.startOfDay(for: p.date)) }
        return days.sorted().compactMap { day in
            balance(loanId: loanId, events: events, payments: payments, asOf: day, calendar: calendar)
                .map { LoanHistoryPoint(date: day, principalMinorUnits: $0.principalMinorUnits) }
        }
    }

    /// True when the balance hasn't been reported for longer than `days` (and there is no confirmed payment since
    /// either), so the figure may be out of date.
    static func needsBalanceUpdate(_ balance: LoanBalance, lastConfirmedPayment: Date?, now: Date, days: Int = 60,
                                   calendar: Calendar) -> Bool {
        let latest = max(balance.reportedOn, lastConfirmedPayment ?? balance.reportedOn)
        return (calendar.dateComponents([.day], from: latest, to: now).day ?? 0) > days
    }
}

// MARK: Personal lending

struct PersonalDebtBalance: Equatable, Sendable {
    /// What is still owed, never below zero.
    var remainingMinorUnits: Int64
    var repaidMinorUnits: Int64
    var interestMinorUnits: Int64
    var forgivenMinorUnits: Int64
    /// The original amount plus anything added later.
    var totalLentOrBorrowedMinorUnits: Int64
    var isSettled: Bool { remainingMinorUnits == 0 }
}

enum PersonalDebtMath {
    static func balance(_ debt: PersonalDebtRecord, entries: [PersonalDebtEntryRecord]) -> PersonalDebtBalance {
        var total = CurrencyMath.clampedAmount(debt.originalMinorUnits)
        var repaid: Int64 = 0, interest: Int64 = 0, forgiven: Int64 = 0
        for e in entries where e.debtId == debt.id {
            let amount = CurrencyMath.clampedAmount(e.amountMinorUnits)
            switch e.kind {
            case .repayment: repaid = repaid.addingClamped(amount)
            case .interest: interest = interest.addingClamped(amount)
            case .increase: total = total.addingClamped(amount)
            case .forgiven: forgiven = forgiven.addingClamped(amount)
            }
        }
        return PersonalDebtBalance(remainingMinorUnits: max(0, total.subtractingClamped(repaid).subtractingClamped(forgiven)),
                                   repaidMinorUnits: repaid, interestMinorUnits: interest, forgivenMinorUnits: forgiven,
                                   totalLentOrBorrowedMinorUnits: total)
    }
}

// MARK: Everything the person owes and is owed

/// The loan data other calculations need, loaded once.
struct LiabilityLedger: Sendable {
    var loans: [LoanRecord] = []
    var events: [LoanBalanceEventRecord] = []
    var rateChanges: [LoanRateChangeRecord] = []
    var payments: [LoanPaymentFact] = []
    var debts: [PersonalDebtRecord] = []
    var debtEntries: [PersonalDebtEntryRecord] = []
    var classifications: [TransactionClassificationRecord] = []

    static let empty = LiabilityLedger()

    /// Only what spending and income totals need: purposes and payment breakdowns. Payment dates and amounts are not
    /// filled in, so this must not be used for balances.
    static func forReporting(classifications: [TransactionClassificationRecord], payments: [LoanPaymentRecord]) -> LiabilityLedger {
        var l = LiabilityLedger()
        l.classifications = classifications
        l.payments = payments.map { LoanPaymentFact(payment: $0, date: .distantPast, amountMinorUnits: 0) }
        return l
    }
    var isEmpty: Bool { loans.isEmpty && debts.isEmpty && classifications.isEmpty && payments.isEmpty }

    func balance(of loan: LoanRecord, asOf: Date, calendar: Calendar) -> LoanBalance? {
        LoanMath.balance(loanId: loan.id, events: events, payments: payments, asOf: asOf, calendar: calendar)
    }
}

/// A total in one currency. Currencies are never added together.
struct CurrencyAmount: Hashable, Sendable, Identifiable {
    var currencyCode: String
    var minorUnits: Int64
    var id: String { currencyCode }
}

struct LiabilityOverview: Equatable, Sendable {
    /// Outstanding principal of open loans, one total per currency, largest first.
    var outstanding: [CurrencyAmount] = []
    /// Regular payments of open loans in repayment, as a monthly figure per currency (weekly ×52÷12 and so on, rounded down).
    var monthlyObligations: [CurrencyAmount] = []
    var principalPaid: [CurrencyAmount] = []
    var interestPaid: [CurrencyAmount] = []
    var borrowedFromPeople: [CurrencyAmount] = []
    var owedToMe: [CurrencyAmount] = []
    var openLoanCount = 0
    var closedLoanCount = 0
    var loansNeedingBalanceUpdate: [UUID] = []
    var paymentsNeedingAllocation: [UUID] = []
    /// Open loans in repayment whose regular payment isn't known, so they are missing from `monthlyObligations`.
    var loansWithoutPayment = 0
}

enum LiabilityOverviewBuilder {
    static func build(_ ledger: LiabilityLedger, now: Date, calendar: Calendar) -> LiabilityOverview {
        var o = LiabilityOverview()
        var outstanding: [String: Int64] = [:], monthly: [String: Int64] = [:], principal: [String: Int64] = [:], interest: [String: Int64] = [:]
        for loan in ledger.loans {
            let totals = LoanMath.totals(loanId: loan.id, events: ledger.events, payments: ledger.payments)
            principal[loan.currencyCode, default: 0] = principal[loan.currencyCode, default: 0].addingClamped(totals.principalPaidMinorUnits)
            interest[loan.currencyCode, default: 0] = interest[loan.currencyCode, default: 0].addingClamped(totals.interestPaidMinorUnits)
            guard loan.status.isOpen else { o.closedLoanCount += 1; continue }
            o.openLoanCount += 1
            if let b = ledger.balance(of: loan, asOf: now, calendar: calendar) {
                outstanding[loan.currencyCode, default: 0] = outstanding[loan.currencyCode, default: 0].addingClamped(b.principalMinorUnits)
                let lastPayment = ledger.payments.filter { $0.loanId == loan.id && $0.allocation != nil }.map(\.date).max()
                if b.principalMinorUnits > 0, LoanMath.needsBalanceUpdate(b, lastConfirmedPayment: lastPayment, now: now, calendar: calendar) {
                    o.loansNeedingBalanceUpdate.append(loan.id)
                }
            }
            if !loan.status.paymentsPaused {
                if let payment = loan.paymentMinorUnits {
                    let perMonth = CurrencyMath.clampedAmount(payment).multipliedClamped(by: Int64(loan.frequency.periodsPerYear)) / 12
                    monthly[loan.currencyCode, default: 0] = monthly[loan.currencyCode, default: 0].addingClamped(perMonth)
                } else {
                    o.loansWithoutPayment += 1
                }
            }
        }
        var borrowed: [String: Int64] = [:], lent: [String: Int64] = [:]
        for d in ledger.debts where d.closedAt == nil {
            let remaining = PersonalDebtMath.balance(d, entries: ledger.debtEntries).remainingMinorUnits
            if d.direction == .borrowed {
                borrowed[d.currencyCode, default: 0] = borrowed[d.currencyCode, default: 0].addingClamped(remaining)
            } else {
                lent[d.currencyCode, default: 0] = lent[d.currencyCode, default: 0].addingClamped(remaining)
            }
        }
        func list(_ d: [String: Int64]) -> [CurrencyAmount] {
            d.filter { $0.value != 0 }.map { CurrencyAmount(currencyCode: $0.key, minorUnits: $0.value) }
                .sorted { $0.minorUnits != $1.minorUnits ? $0.minorUnits > $1.minorUnits : $0.currencyCode < $1.currencyCode }
        }
        o.outstanding = list(outstanding)
        o.monthlyObligations = list(monthly)
        o.principalPaid = list(principal)
        o.interestPaid = list(interest)
        o.borrowedFromPeople = list(borrowed)
        o.owedToMe = list(lent)
        o.paymentsNeedingAllocation = ledger.payments.filter { $0.allocation == nil }
            .sorted { $0.date != $1.date ? $0.date > $1.date : $0.id.uuidString < $1.id.uuidString }.map(\.id)
        return o
    }
}

// MARK: Net worth

/// Tracked net worth with loans, borrowed money and money owed to the person, in one currency.
///
/// Nothing is counted twice:
/// - Credit card debt comes from the monthly check-in when it reports any. Card-kind loans are then left out, because
///   they are the same debt.
/// - Other loans come from their own balance (the balance-as-of rule), never from transactions again.
/// - Investments and cash are unchanged from `NetWorth`.
struct NetWorthStatement: Equatable, Sendable {
    var currencyCode: String
    var base: NetWorth
    var loansMinorUnits: Int64 = 0
    var cardLoansMinorUnits: Int64 = 0
    var borrowedMinorUnits: Int64 = 0
    var receivablesMinorUnits: Int64 = 0
    /// True when card-kind loans were left out because the check-in already reports card debt.
    var cardLoansCoveredByCheckIn = false
    var warnings: [String] = []

    var assetsMinorUnits: Int64 { base.assetsMinorUnits.addingClamped(receivablesMinorUnits) }
    var liabilitiesMinorUnits: Int64 {
        base.liabilitiesMinorUnits.addingClamped(loansMinorUnits).addingClamped(cardLoansMinorUnits).addingClamped(borrowedMinorUnits)
    }
    var netWorthMinorUnits: Int64 { assetsMinorUnits.subtractingClamped(liabilitiesMinorUnits) }
    /// True when loans, borrowed money or receivables change the figure.
    var includesLiabilities: Bool { loansMinorUnits != 0 || cardLoansMinorUnits != 0 || borrowedMinorUnits != 0 || receivablesMinorUnits != 0 }

    static func make(base: NetWorth, currencyCode: String, ledger: LiabilityLedger, now: Date, calendar: Calendar) -> NetWorthStatement {
        var s = NetWorthStatement(currencyCode: currencyCode, base: base)
        var otherCurrencies = Set<String>(), stale = 0, missing = 0, unallocated = 0
        let checkInReportsCards = base.creditCardDebtMinorUnits > 0
        for loan in ledger.loans where loan.status.isOpen {
            guard loan.currencyCode == currencyCode else { otherCurrencies.insert(loan.currencyCode); continue }
            guard let b = ledger.balance(of: loan, asOf: now, calendar: calendar) else { missing += 1; continue }
            unallocated += b.unallocatedPaymentCount
            let lastPayment = ledger.payments.filter { $0.loanId == loan.id && $0.allocation != nil }.map(\.date).max()
            if b.principalMinorUnits > 0, LoanMath.needsBalanceUpdate(b, lastConfirmedPayment: lastPayment, now: now, calendar: calendar) { stale += 1 }
            if loan.kind == .creditCard {
                if checkInReportsCards { s.cardLoansCoveredByCheckIn = true } else { s.cardLoansMinorUnits = s.cardLoansMinorUnits.addingClamped(b.principalMinorUnits) }
            } else {
                s.loansMinorUnits = s.loansMinorUnits.addingClamped(b.principalMinorUnits)
            }
        }
        for d in ledger.debts where d.closedAt == nil {
            guard d.currencyCode == currencyCode else { otherCurrencies.insert(d.currencyCode); continue }
            let remaining = PersonalDebtMath.balance(d, entries: ledger.debtEntries).remainingMinorUnits
            if d.direction == .borrowed {
                s.borrowedMinorUnits = s.borrowedMinorUnits.addingClamped(remaining)
            } else {
                s.receivablesMinorUnits = s.receivablesMinorUnits.addingClamped(remaining)
            }
        }
        if !otherCurrencies.isEmpty {
            s.warnings.append("Loans or debts in \(otherCurrencies.sorted().joined(separator: ", ")) are not included. Currencies are never added together.")
        }
        if s.cardLoansCoveredByCheckIn {
            s.warnings.append("Credit card debt comes from your monthly check-in, so card balances under Loans & Debts are not added again.")
        }
        if stale > 0 { s.warnings.append(stale == 1 ? "1 loan balance hasn't been updated in over 60 days." : "\(stale) loan balances haven't been updated in over 60 days.") }
        if unallocated > 0 {
            s.warnings.append(unallocated == 1 ? "1 loan payment has no breakdown yet, so it hasn't lowered a balance."
                                               : "\(unallocated) loan payments have no breakdown yet, so they haven't lowered a balance.")
        }
        if missing > 0 { s.warnings.append("Some loans have no reported balance and are not included.") }
        return s
    }
}
