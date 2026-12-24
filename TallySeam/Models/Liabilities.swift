import Foundation

// Tally Liabilities: Loans & Debts (schema 12.0.0). Pure value types and their rules: no SwiftData, no clock.
//
// A loan is something the person owes. Its balance is only ever what the person reported plus what they
// confirmed afterwards: TallySeam never invents a balance, a rate or a principal-and-interest breakdown.

// MARK: Loan kinds

enum LoanKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case student, auto, mortgage, personal, education, business, homeEquity, medical, creditCard, lineOfCredit
    case buyNowPayLater, installment, friendsAndFamily, interestFree, custom

    var id: String { rawValue }

    var title: String {
        switch self {
        case .student: "Student loan"
        case .auto: "Auto loan"
        case .mortgage: "Mortgage"
        case .personal: "Personal loan"
        case .education: "Education loan"
        case .business: "Business loan"
        case .homeEquity: "Home equity loan"
        case .medical: "Medical debt"
        case .creditCard: "Credit card debt"
        case .lineOfCredit: "Line of credit"
        case .buyNowPayLater: "Buy Now, Pay Later"
        case .installment: "Installment purchase"
        case .friendsAndFamily: "Loan from friends or family"
        case .interestFree: "Interest-free loan"
        case .custom: "Custom loan"
        }
    }

    var symbol: String {
        switch self {
        case .student, .education: "graduationcap.fill"
        case .auto: "car.fill"
        case .mortgage: "house.fill"
        case .personal: "person.fill"
        case .business: "briefcase.fill"
        case .homeEquity: "house.lodge.fill"
        case .medical: "cross.case.fill"
        case .creditCard: "creditcard.fill"
        case .lineOfCredit: "arrow.triangle.2.circlepath"
        case .buyNowPayLater: "cart.fill"
        case .installment: "calendar.badge.clock"
        case .friendsAndFamily: "person.2.fill"
        case .interestFree: "percent"
        case .custom: "doc.text.fill"
        }
    }

    /// Balances that go up and down with use. A fixed repayment schedule would mislead, so these are tracked by hand.
    var isRevolving: Bool { self == .creditCard || self == .lineOfCredit }
    var isEducation: Bool { self == .student || self == .education }
    /// Kinds whose payments can include escrow and insurance.
    var hasEscrow: Bool { self == .mortgage || self == .homeEquity }
    /// The label for the optional thing the loan paid for. The loan and that thing are separate: no value is kept for it.
    var assetLabel: String? {
        switch self {
        case .auto: "Vehicle"
        case .mortgage, .homeEquity: "Property"
        default: nil
        }
    }
}

enum LoanInterestType: String, Codable, CaseIterable, Identifiable, Sendable {
    case fixed, variable, interestFree, unknown
    var id: String { rawValue }
    var title: String {
        switch self {
        case .fixed: "Fixed rate"
        case .variable: "Variable rate"
        case .interestFree: "Interest-free"
        case .unknown: "I don't know"
        }
    }
}

/// How interest builds up, as far as the person knows.
enum LoanAccrualMethod: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Interest is charged once per payment period on the balance (ordinary installment loans).
    case perPeriod
    /// Interest builds up daily on the balance (many student and auto loans).
    case dailySimple
    case unknown
    var id: String { rawValue }
    var title: String {
        switch self {
        case .perPeriod: "Once per payment period"
        case .dailySimple: "Daily, on the balance"
        case .unknown: "I don't know"
        }
    }
}

enum LoanPaymentFrequency: String, Codable, CaseIterable, Identifiable, Sendable {
    case weekly, everyTwoWeeks, twiceAMonth, monthly, quarterly, yearly
    var id: String { rawValue }
    var title: String {
        switch self {
        case .weekly: "Every week"
        case .everyTwoWeeks: "Every two weeks"
        case .twiceAMonth: "Twice a month"
        case .monthly: "Every month"
        case .quarterly: "Every three months"
        case .yearly: "Every year"
        }
    }
    var periodsPerYear: Int {
        switch self {
        case .weekly: 52
        case .everyTwoWeeks: 26
        case .twiceAMonth: 24
        case .monthly: 12
        case .quarterly: 4
        case .yearly: 1
        }
    }
    /// The date of the payment after `date`: one period on, by the calendar. A date on the 29th to 31st moves to the
    /// last day of a shorter month and stays there, because only the next date is stored (a loan paid on the 28th
    /// stays on the 28th). Schedules use `date(periods:after:calendar:)`, which counts from one date and keeps the day.
    func next(after date: Date, calendar: Calendar) -> Date {
        self.date(periods: 1, after: date, calendar: calendar)
    }

    /// The date `periods` periods after `anchor`, counted from the anchor rather than step by step, so the day of
    /// the month never drifts: Jan 31 gives Feb 28, then Mar 31 (stepping gives Mar 28 and stays there).
    func date(periods: Int, after anchor: Date, calendar: Calendar) -> Date {
        let result: Date? = switch self {
        case .weekly: calendar.date(byAdding: .day, value: 7 * periods, to: anchor)
        case .everyTwoWeeks: calendar.date(byAdding: .day, value: 14 * periods, to: anchor)
        case .twiceAMonth: calendar.date(byAdding: .day, value: 15 * periods, to: anchor)
        case .monthly, .quarterly: calendar.date(byAdding: .month, value: (monthsPerPeriod ?? 1) * periods, to: anchor)
        case .yearly: calendar.date(byAdding: .year, value: periods, to: anchor)
        }
        return result ?? anchor
    }

    /// Months in one period for the frequencies counted in calendar months; nil for those counted in days.
    var monthsPerPeriod: Int? {
        switch self {
        case .monthly: 1
        case .quarterly: 3
        case .yearly: 12
        case .weekly, .everyTwoWeeks, .twiceAMonth: nil
        }
    }
    /// The bill repeat rule used for this loan's reminders. Rules bills don't have use a custom interval in days.
    var recurrenceRule: RecurrenceRule {
        switch self {
        case .weekly: .weekly
        case .monthly: .monthly
        case .yearly: .yearly
        case .everyTwoWeeks, .twiceAMonth, .quarterly: .custom
        }
    }
    var customIntervalDays: Int? {
        switch self {
        case .everyTwoWeeks: 14
        case .twiceAMonth: 15
        case .quarterly: 91
        case .weekly, .monthly, .yearly: nil
        }
    }
}

enum LoanStatus: String, Codable, CaseIterable, Identifiable, Sendable {
    case active, inGrace, deferment, forbearance, paidOff, closed
    var id: String { rawValue }
    var title: String {
        switch self {
        case .active: "In repayment"
        case .inGrace: "Grace period"
        case .deferment: "Deferment"
        case .forbearance: "Forbearance"
        case .paidOff: "Paid off"
        case .closed: "Closed"
        }
    }
    var isOpen: Bool { self != .paidOff && self != .closed }
    /// Payments aren't expected in these states, so no schedule or reminder is shown.
    var paymentsPaused: Bool { self == .inGrace || self == .deferment || self == .forbearance }
}

// MARK: Loan

/// An interest rate as thousandths of a percent per year: 6.875% is 6_875. Never a floating-point number.
enum LoanRate {
    static let maximumMilliPercent = 100_000   // 100% a year

    /// Parses "6.875", "6,5" or "7". Returns nil for anything else, a negative rate or more than three decimals.
    static func parse(_ text: String) -> Int? {
        guard let text = NumberText.western(text, fractionDigits: 3) else { return nil }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "%", with: "").replacingOccurrences(of: ",", with: ".")
        guard !t.isEmpty, t.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." }), t.filter({ $0 == "." }).count <= 1 else { return nil }
        let parts = t.split(separator: ".", omittingEmptySubsequences: false)
        let whole = String(parts[0]), fraction = parts.count > 1 ? String(parts[1]) : ""
        guard fraction.count <= 3, whole.count <= 3, !(whole.isEmpty && fraction.isEmpty) else { return nil }
        let padded = fraction + String(repeating: "0", count: 3 - fraction.count)
        guard let w = Int(whole.isEmpty ? "0" : whole), let f = Int(padded.isEmpty ? "0" : padded) else { return nil }
        let value = w * 1_000 + f
        return value <= maximumMilliPercent ? value : nil
    }

    /// "6.875%" for 6_875, with no trailing zeros ("6.5%", "7%").
    static func format(_ milliPercent: Int) -> String {
        let whole = milliPercent / 1_000, fraction = milliPercent % 1_000
        guard fraction != 0 else { return "\(whole)%" }
        var digits = String(format: "%03d", fraction)
        while digits.hasSuffix("0") { digits.removeLast() }
        return "\(whole).\(digits)%"
    }

    /// The yearly rate as a fraction (0.06875).
    static func fraction(_ milliPercent: Int) -> Decimal { Decimal(milliPercent) / Decimal(100_000) }
}

struct LoanRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumNameLength = 60
    static let maximumNotesLength = 2_000
    static let maximumLoans = 200
    static let maximumTermMonths = 600

    var id: UUID
    var name: String
    var kind: LoanKind
    var lender: String
    var currencyCode: String
    /// What was first borrowed, if the person knows it.
    var originalPrincipalMinorUnits: Int64?
    /// True when the person marked the original amount as their best guess.
    var originalPrincipalIsEstimate: Bool
    var startDate: Date?
    var maturityDate: Date?
    var interestType: LoanInterestType
    /// Thousandths of a percent a year. nil when interest-free or unknown.
    var rateMilliPercent: Int?
    var accrual: LoanAccrualMethod
    var paymentMinorUnits: Int64?
    var paymentIsEstimate: Bool
    var frequency: LoanPaymentFrequency
    var nextPaymentDate: Date?
    var termMonths: Int?
    /// The account payments usually come from.
    var paymentMethodId: UUID?
    /// For credit card debt: the card it is. One loan per card, so a card's debt is never listed twice.
    var cardPaymentMethodId: UUID?
    /// The bill that carries this loan's reminders, when the person turned them on.
    var billId: UUID?
    /// A servicer or portfolio name that groups loans ("Education loans").
    var groupName: String?
    var status: LoanStatus
    var graceEndDate: Date?
    var repaymentStartDate: Date?
    /// A promotional rate and the day it ends.
    var promoRateMilliPercent: Int?
    var promoEndDate: Date?
    /// The vehicle or property, as a label only. No value is kept for it.
    var assetName: String?
    var notes: String
    var createdAt: Date
    var updatedAt: Date
    var closedAt: Date?

    init(id: UUID = UUID(), name: String, kind: LoanKind, lender: String = "", currencyCode: String,
         originalPrincipalMinorUnits: Int64? = nil, originalPrincipalIsEstimate: Bool = false, startDate: Date? = nil,
         maturityDate: Date? = nil, interestType: LoanInterestType = .unknown, rateMilliPercent: Int? = nil,
         accrual: LoanAccrualMethod = .unknown, paymentMinorUnits: Int64? = nil, paymentIsEstimate: Bool = false,
         frequency: LoanPaymentFrequency = .monthly, nextPaymentDate: Date? = nil, termMonths: Int? = nil,
         paymentMethodId: UUID? = nil, cardPaymentMethodId: UUID? = nil, billId: UUID? = nil, groupName: String? = nil,
         status: LoanStatus = .active, graceEndDate: Date? = nil, repaymentStartDate: Date? = nil,
         promoRateMilliPercent: Int? = nil, promoEndDate: Date? = nil, assetName: String? = nil, notes: String = "",
         createdAt: Date, updatedAt: Date? = nil, closedAt: Date? = nil) {
        self.id = id; self.name = name; self.kind = kind; self.lender = lender; self.currencyCode = currencyCode
        self.originalPrincipalMinorUnits = originalPrincipalMinorUnits; self.originalPrincipalIsEstimate = originalPrincipalIsEstimate
        self.startDate = startDate; self.maturityDate = maturityDate; self.interestType = interestType
        self.rateMilliPercent = rateMilliPercent; self.accrual = accrual; self.paymentMinorUnits = paymentMinorUnits
        self.paymentIsEstimate = paymentIsEstimate; self.frequency = frequency; self.nextPaymentDate = nextPaymentDate
        self.termMonths = termMonths; self.paymentMethodId = paymentMethodId; self.cardPaymentMethodId = cardPaymentMethodId
        self.billId = billId; self.groupName = groupName; self.status = status; self.graceEndDate = graceEndDate
        self.repaymentStartDate = repaymentStartDate; self.promoRateMilliPercent = promoRateMilliPercent; self.promoEndDate = promoEndDate
        self.assetName = assetName; self.notes = notes; self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt
        self.closedAt = closedAt
    }

    /// The yearly rate that applies on `date`: the promotional rate until it ends, then the latest rate change on or
    /// before `date`, then the loan's own rate. Zero for an interest-free loan; nil when the rate isn't known.
    func rate(on date: Date, changes: [LoanRateChangeRecord]) -> Int? {
        if interestType == .interestFree { return 0 }
        if let promo = promoRateMilliPercent, let end = promoEndDate, date < end { return promo }
        let applicable = changes.filter { $0.loanId == id && $0.effectiveDate <= date }
            .max { ($0.effectiveDate, $0.createdAt) < ($1.effectiveDate, $1.createdAt) }
        if let applicable { return applicable.rateMilliPercent }
        return interestType == .unknown ? nil : rateMilliPercent
    }
}

// MARK: Balance history

enum LoanBalanceEventKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The balance the person reported on a date. Everything before it is replaced by it.
    case reportedBalance
    /// More money borrowed on the same loan.
    case disbursement
    /// Unpaid interest added to the principal.
    case capitalizedInterest
    /// Part of the loan forgiven or written off, as recorded by the person.
    case forgiveness
    /// A fee or charge the lender added to the balance.
    case chargeAdded
    /// A correction that lowers the balance for another reason.
    case reduction

    var id: String { rawValue }
    var title: String {
        switch self {
        case .reportedBalance: "Balance update"
        case .disbursement: "More borrowed"
        case .capitalizedInterest: "Interest added to the balance"
        case .forgiveness: "Forgiven"
        case .chargeAdded: "Charge added"
        case .reduction: "Balance lowered"
        }
    }
    /// +1 raises the principal, -1 lowers it, 0 replaces it.
    var sign: Int64 {
        switch self {
        case .reportedBalance: 0
        case .disbursement, .capitalizedInterest, .chargeAdded: 1
        case .forgiveness, .reduction: -1
        }
    }
}

struct LoanBalanceEventRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumNoteLength = 200
    static let maximumEvents = 20_000

    var id: UUID
    var loanId: UUID
    var date: Date
    var kind: LoanBalanceEventKind
    /// For a reported balance: the principal owed. For every other kind: the size of the change. Never negative.
    var amountMinorUnits: Int64
    var note: String
    /// For a disbursement: the transaction that brought the money in, if there is one.
    var linkedTransactionId: UUID?
    var createdAt: Date

    init(id: UUID = UUID(), loanId: UUID, date: Date, kind: LoanBalanceEventKind, amountMinorUnits: Int64, note: String = "",
         linkedTransactionId: UUID? = nil, createdAt: Date) {
        self.id = id; self.loanId = loanId; self.date = date; self.kind = kind; self.amountMinorUnits = amountMinorUnits
        self.note = note; self.linkedTransactionId = linkedTransactionId; self.createdAt = createdAt
    }
}

struct LoanRateChangeRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumChanges = 5_000

    var id: UUID
    var loanId: UUID
    var effectiveDate: Date
    var rateMilliPercent: Int
    var note: String
    var createdAt: Date

    init(id: UUID = UUID(), loanId: UUID, effectiveDate: Date, rateMilliPercent: Int, note: String = "", createdAt: Date) {
        self.id = id; self.loanId = loanId; self.effectiveDate = effectiveDate; self.rateMilliPercent = rateMilliPercent
        self.note = note; self.createdAt = createdAt
    }
}

// MARK: Payments

/// The parts of one loan payment, from the lender's statement. Each part is zero or more and they add up to the
/// payment exactly.
struct LoanAllocation: Codable, Hashable, Sendable {
    var principalMinorUnits: Int64 = 0
    var interestMinorUnits: Int64 = 0
    var feesMinorUnits: Int64 = 0
    var escrowMinorUnits: Int64 = 0
    var insuranceMinorUnits: Int64 = 0
    var otherMinorUnits: Int64 = 0

    var parts: [Int64] { [principalMinorUnits, interestMinorUnits, feesMinorUnits, escrowMinorUnits, insuranceMinorUnits, otherMinorUnits] }

    /// The checked sum of the parts, or nil if it would overflow.
    var totalMinorUnits: Int64? {
        var total: Int64 = 0
        for p in parts {
            let (sum, overflow) = total.addingReportingOverflow(p)
            if overflow { return nil }
            total = sum
        }
        return total
    }

    /// Everything except principal: what counts as spending.
    var spendingMinorUnits: Int64 { (totalMinorUnits ?? 0).subtractingClamped(principalMinorUnits) }

    /// True when every part is in range and the parts add up to `payment` exactly.
    func isValid(forPayment payment: Int64) -> Bool {
        parts.allSatisfy { $0 >= 0 && $0 <= CurrencyMath.maximumMinorUnits } && totalMinorUnits == payment
    }

    /// What is still to be assigned (positive) or over-assigned (negative) against `payment`.
    func remaining(ofPayment payment: Int64) -> Int64 { payment.subtractingClamped(parts.clampedSum()) }
}

enum LoanPaymentKind: String, Codable, CaseIterable, Identifiable, Sendable {
    case regular, extra, payoff
    var id: String { rawValue }
    var title: String {
        switch self {
        case .regular: "Regular payment"
        case .extra: "Extra payment"
        case .payoff: "Final payment"
        }
    }
}

/// One loan payment: a link from the transaction that moved the money to the loan, with the breakdown when it is
/// known. The amount and date are the transaction's; they are not copied here, so they can't disagree.
struct LoanPaymentRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumPayments = 50_000

    var id: UUID
    var loanId: UUID
    /// The one transaction that moved the money. One payment per transaction.
    var transactionId: UUID
    var kind: LoanPaymentKind
    /// nil until the person enters the breakdown. An unallocated payment never changes the principal.
    var allocation: LoanAllocation?
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(), loanId: UUID, transactionId: UUID, kind: LoanPaymentKind = .regular, allocation: LoanAllocation? = nil,
         createdAt: Date, updatedAt: Date? = nil) {
        self.id = id; self.loanId = loanId; self.transactionId = transactionId; self.kind = kind; self.allocation = allocation
        self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt
    }
}

// MARK: Personal lending and borrowing

enum PersonalDebtDirection: String, Codable, CaseIterable, Identifiable, Sendable {
    /// The person lent money: it is owed to them (a receivable).
    case lent
    /// The person borrowed money: they owe it (a liability).
    case borrowed
    var id: String { rawValue }
    var title: String { self == .lent ? "Money I lent" : "Money I borrowed" }
    var balanceTitle: String { self == .lent ? "Owed to me" : "I owe" }
}

struct PersonalDebtRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumDebts = 500

    var id: UUID
    var direction: PersonalDebtDirection
    /// The person or organization, as typed. Never read from Contacts.
    var counterparty: String
    var originalMinorUnits: Int64
    var currencyCode: String
    var date: Date
    var dueDate: Date?
    /// Optional agreed interest, thousandths of a percent a year. Shown only; interest is recorded when it is paid.
    var rateMilliPercent: Int?
    var notes: String
    /// The transaction that moved the original money, if it was recorded.
    var transactionId: UUID?
    var createdAt: Date
    var updatedAt: Date
    var closedAt: Date?

    init(id: UUID = UUID(), direction: PersonalDebtDirection, counterparty: String, originalMinorUnits: Int64, currencyCode: String,
         date: Date, dueDate: Date? = nil, rateMilliPercent: Int? = nil, notes: String = "", transactionId: UUID? = nil,
         createdAt: Date, updatedAt: Date? = nil, closedAt: Date? = nil) {
        self.id = id; self.direction = direction; self.counterparty = counterparty; self.originalMinorUnits = originalMinorUnits
        self.currencyCode = currencyCode; self.date = date; self.dueDate = dueDate; self.rateMilliPercent = rateMilliPercent
        self.notes = notes; self.transactionId = transactionId; self.createdAt = createdAt; self.updatedAt = updatedAt ?? createdAt
        self.closedAt = closedAt
    }
}

enum PersonalDebtEntryKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Principal paid back.
    case repayment
    /// Interest paid on top. Never changes what is owed.
    case interest
    /// More lent or borrowed on the same record.
    case increase
    /// Part let go (forgiven or written off).
    case forgiven
    var id: String { rawValue }
    var title: String {
        switch self {
        case .repayment: "Repayment"
        case .interest: "Interest"
        case .increase: "More added"
        case .forgiven: "Forgiven"
        }
    }
}

struct PersonalDebtEntryRecord: Codable, Hashable, Sendable, Identifiable {
    static let maximumEntries = 20_000

    var id: UUID
    var debtId: UUID
    var kind: PersonalDebtEntryKind
    var amountMinorUnits: Int64
    var date: Date
    var note: String
    /// The transaction that moved the money, if it was recorded. One entry per transaction.
    var transactionId: UUID?
    var createdAt: Date

    init(id: UUID = UUID(), debtId: UUID, kind: PersonalDebtEntryKind, amountMinorUnits: Int64, date: Date, note: String = "",
         transactionId: UUID? = nil, createdAt: Date) {
        self.id = id; self.debtId = debtId; self.kind = kind; self.amountMinorUnits = amountMinorUnits; self.date = date
        self.note = note; self.transactionId = transactionId; self.createdAt = createdAt
    }
}

// MARK: Errors and rules

enum LiabilityError: Error, Equatable, LocalizedError {
    case missingName, nameTooLong, notesTooLong, invalidCurrency, invalidAmount, invalidRate, invalidTerm, invalidDates
    case tooMany, notFound, cardAlreadyTracked, currencyMismatch
    case allocationDoesNotAddUp, transactionAlreadyLinked, transactionNotFound, notAnOutflow, transactionIsSplit
    case repaymentTooLarge, paymentNotFound, loanClosed, statementMatchWouldBreak, possibleDuplicatePayment
    case editWouldOverpayDebt, debtCurrencyInUse, removalWouldOverpayDebt

    var errorDescription: String? {
        switch self {
        case .missingName: "Enter a name."
        case .nameTooLong: "Use a name of up to \(LoanRecord.maximumNameLength) characters."
        case .notesTooLong: "Shorten the notes."
        case .invalidCurrency: "Choose a currency."
        case .invalidAmount: "Enter an amount above zero."
        case .invalidRate: "Enter a yearly rate between 0% and 100%, with up to three decimals."
        case .invalidTerm: "Enter a term between 1 and \(LoanRecord.maximumTermMonths) months."
        case .invalidDates: "Check the dates: one of them comes before the date it depends on."
        case .tooMany: "You've reached the most TallySeam keeps here. Remove some you no longer need."
        case .notFound: "This no longer exists."
        case .cardAlreadyTracked: "That card's debt is already tracked. Open it instead of adding it again."
        case .currencyMismatch: "The transaction is in a different currency from the loan."
        case .allocationDoesNotAddUp: "The parts must add up to the payment exactly."
        case .transactionAlreadyLinked: "That transaction is already linked to a loan or a person."
        case .transactionNotFound: "That transaction no longer exists."
        case .notAnOutflow: "Only money that left an account can be a loan payment."
        case .transactionIsSplit: "That expense is split with other people. Remove the split before linking it to a loan."
        case .repaymentTooLarge: "That is more than is still owed. Record the extra as interest or a gift."
        case .paymentNotFound: "That payment no longer exists."
        case .loanClosed: "This loan is closed. Reopen it to record a payment."
        case .statementMatchWouldBreak: "This change would break a statement match."
        case .possibleDuplicatePayment: "A payment of this amount on this day is already recorded for this loan."
        case .editWouldOverpayDebt: "With this amount, more would be paid back than is owed. Change the repayment from the person's page first."
        case .debtCurrencyInUse: "A transaction in this currency is linked to it, so the currency can't change. Unlink that transaction first."
        case .removalWouldOverpayDebt: "Without this, more would be paid back than was lent or borrowed. Remove the repayment from the person's page first."
        }
    }
}

enum LiabilityRules {
    static func validCurrency(_ code: String) -> Bool { code.count == 3 && code.allSatisfy { $0.isASCII && $0.isUppercase } }
    static func validAmount(_ v: Int64) -> Bool { v > 0 && v <= CurrencyMath.maximumMinorUnits }
    static func validRate(_ v: Int) -> Bool { (0...LoanRate.maximumMilliPercent).contains(v) }

    static func validate(_ l: LoanRecord) throws {
        let name = l.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LiabilityError.missingName }
        guard name.count <= LoanRecord.maximumNameLength, l.lender.count <= LoanRecord.maximumNameLength,
              (l.groupName?.count ?? 0) <= LoanRecord.maximumNameLength, (l.assetName?.count ?? 0) <= LoanRecord.maximumNameLength else {
            throw LiabilityError.nameTooLong
        }
        guard l.notes.count <= LoanRecord.maximumNotesLength else { throw LiabilityError.notesTooLong }
        guard validCurrency(l.currencyCode) else { throw LiabilityError.invalidCurrency }
        if let v = l.originalPrincipalMinorUnits { guard validAmount(v) else { throw LiabilityError.invalidAmount } }
        if let v = l.paymentMinorUnits { guard validAmount(v) else { throw LiabilityError.invalidAmount } }
        if let r = l.rateMilliPercent { guard validRate(r) else { throw LiabilityError.invalidRate } }
        if let r = l.promoRateMilliPercent { guard validRate(r) else { throw LiabilityError.invalidRate } }
        if let t = l.termMonths { guard (1...LoanRecord.maximumTermMonths).contains(t) else { throw LiabilityError.invalidTerm } }
        if let start = l.startDate, let end = l.maturityDate { guard end >= start else { throw LiabilityError.invalidDates } }
    }

    static func validate(_ e: LoanBalanceEventRecord) throws {
        // A reported balance may be zero (paid off); every other change must be above zero.
        let ok = e.kind == .reportedBalance ? (0...CurrencyMath.maximumMinorUnits).contains(e.amountMinorUnits) : validAmount(e.amountMinorUnits)
        guard ok else { throw LiabilityError.invalidAmount }
        guard e.note.count <= LoanBalanceEventRecord.maximumNoteLength else { throw LiabilityError.notesTooLong }
    }

    static func validate(_ c: LoanRateChangeRecord) throws {
        guard validRate(c.rateMilliPercent) else { throw LiabilityError.invalidRate }
        guard c.note.count <= LoanBalanceEventRecord.maximumNoteLength else { throw LiabilityError.notesTooLong }
    }

    static func validate(_ d: PersonalDebtRecord) throws {
        let name = d.counterparty.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw LiabilityError.missingName }
        guard name.count <= LoanRecord.maximumNameLength else { throw LiabilityError.nameTooLong }
        guard d.notes.count <= LoanRecord.maximumNotesLength else { throw LiabilityError.notesTooLong }
        guard validCurrency(d.currencyCode) else { throw LiabilityError.invalidCurrency }
        guard validAmount(d.originalMinorUnits) else { throw LiabilityError.invalidAmount }
        if let r = d.rateMilliPercent { guard validRate(r) else { throw LiabilityError.invalidRate } }
        // By day, wherever the iPhone was: a debt can be due on the day it was made, whatever the time of either.
        if let due = d.dueDate { guard due.addingTimeInterval(86_400) > d.date else { throw LiabilityError.invalidDates } }
    }

    static func validate(_ e: PersonalDebtEntryRecord) throws {
        guard validAmount(e.amountMinorUnits) else { throw LiabilityError.invalidAmount }
        guard e.note.count <= LoanBalanceEventRecord.maximumNoteLength else { throw LiabilityError.notesTooLong }
    }
}
