import Foundation

// 2.2: one composition for every way of entering a transaction. Quick Add and the full editor show the same entry, and
// hand it to each other whole. Six things stay separate on purpose: the direction (type), what it was for (purpose),
// the category, whether it repeats, whether it is paid, and which bill it belongs to. No SwiftData, no clock reads.

// MARK: - The entry

/// Everything about an entry that isn't saved yet. Quick Add and the full editor edit the same value, so moving
/// between them never loses anything.
struct TransactionComposition: Equatable, Sendable {
    /// Fixed for the life of the entry. A bill or its payment is saved under this id, so a repeated tap or a retry
    /// after an interruption can never record it twice.
    var entryId = UUID()
    var draft: TransactionDraft
    /// A loan, a person or another purpose saved beside the transaction.
    var carried: CarriedPurpose?
    /// The bill or subscription this creates or pays.
    var obligation: ObligationChoice = .none
    /// The Financial Inbox entry this finishes. It is removed in the same save.
    var inboxDraftId: UUID?

    /// What the save button says. It names what will be stored, never a generic "Save".
    var saveTitle: String {
        switch obligation {
        case .create(let setup):
            switch (setup.kind, setup.isPaid) {
            case (.bill, true): return "Save Bill & Payment"
            case (.bill, false): return "Schedule Bill"
            case (.subscription, true): return "Save Subscription & Payment"
            case (.subscription, false): return "Save Subscription"
            }
        case .payExisting: return "Record Payment"
        case .none: break
        }
        if draft.editingId != nil { return "Save Changes" }
        if carried?.purpose == .loanPayment { return "Save Loan Payment" }
        switch draft.type {
        case .income: return draft.isRefund ? "Save Reversal" : "Save Income"
        case .transfer: return "Save Transfer"
        case .adjustment: return "Save Adjustment"
        case .expense: return draft.isRefund ? "Save Refund" : "Save Expense"
        }
    }
}

// MARK: - What an expense is for

/// The first question for an expense. Regular is the default. Loan and card payments become transfers and money lent
/// becomes a purpose, so each keeps its own accounting.
enum ExpenseKind: String, CaseIterable, Identifiable, Sendable {
    case regular, bill, subscription, loanPayment, cardPayment, moneyLent

    var id: String { rawValue }

    var title: String {
        switch self {
        case .regular: "Regular"
        case .bill: "Bill"
        case .subscription: "Subscription"
        case .loanPayment: "Loan Payment"
        case .cardPayment: "Card Payment"
        case .moneyLent: "Money Lent"
        }
    }

    var symbol: String {
        switch self {
        case .regular: "cart.fill"
        case .bill: "calendar.badge.clock"
        case .subscription: "repeat.circle.fill"
        case .loanPayment: "building.columns.fill"
        case .cardPayment: "creditcard.fill"
        case .moneyLent: "person.2.fill"
        }
    }
}

// MARK: - Bills and subscriptions

enum ObligationKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case bill, subscription

    var id: String { rawValue }
    var title: String { self == .bill ? "Bill" : "Subscription" }
    var noun: String { self == .bill ? "bill" : "subscription" }
}

/// A new bill or subscription described while recording. It becomes one `RecurringBill`, and one payment only when
/// `isPaid` is true.
struct ObligationSetup: Codable, Equatable, Hashable, Sendable {
    var kind: ObligationKind
    /// True: this entry is a payment that was made. False: nothing is recorded until it is paid.
    var isPaid = true
    /// Blank uses the merchant, then the description.
    var name = ""
    /// The subscription type (Streaming, Gym & Fitness...).
    var typeId: UUID?
    var rule: RecurrenceRule = .monthly
    var customIntervalText = ""
    /// The amount changes each time, so none is expected in advance.
    var amountVaries = false
    /// The due date for something not paid yet, or the next one after this payment. nil is worked out.
    var dueDate: Date?
    /// `BillSchedule.lastDayOfMonth` when it is due on the last day of every month. nil keeps the day of the due date.
    var dueDay: Int?
    var paysAutomatically = false
    var remindersOn = true
    var startedOn: Date?
    var trialEndsOn: Date?

    init(kind: ObligationKind, isPaid: Bool = true) {
        self.kind = kind
        self.isPaid = isPaid
    }

    var customIntervalDays: Int? { rule == .custom ? Int(customIntervalText.trimmingCharacters(in: .whitespaces)) : nil }
    var hasValidInterval: Bool { rule != .custom || (1...BillSchedule.maxCustomIntervalDays).contains(customIntervalDays ?? 0) }

    /// The name it is saved with.
    func resolvedName(for draft: TransactionDraft) -> String {
        for text in [name, draft.merchant, draft.title] {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return ""
    }

    /// The day of the month it keeps. Worked out from a payment on the 30th, the next due date may be February 28: the
    /// 30th is what is kept.
    func resolvedDueDay(paidOn: Date, calendar: Calendar) -> Int? {
        if let dueDay { return dueDay }
        guard isPaid, dueDate == nil else { return nil }
        return BillSchedule.dueDay(stored: nil, rule: rule, dueDate: paidOn, calendar: calendar)
    }

    /// The due date it is saved with: the first one for something unpaid, the one after this payment otherwise.
    /// Nothing is due before a free trial ends. A paid one-time bill keeps its payment date.
    func resolvedDueDate(paidOn: Date, now: Date, calendar: Calendar) -> Date? {
        if !isPaid { return dueDate ?? trialEndsOn.map { max($0, paidOn) } ?? paidOn }
        if rule == .once { return paidOn }
        return dueDate ?? BillSchedule.firstDueDate(afterPayment: paidOn, rule: rule, customIntervalDays: customIntervalDays, now: now, calendar: calendar)
    }

    func terms(billId: UUID) -> BillTermsRecord {
        BillTermsRecord(billId: billId, paysAutomatically: paysAutomatically, remindersOff: !remindersOn, startedOn: startedOn, trialEndsOn: trialEndsOn)
    }
}

/// What an entry does about bills and subscriptions.
enum ObligationChoice: Codable, Equatable, Hashable, Sendable {
    case none
    case create(ObligationSetup)
    /// A payment of a bill or subscription that is already set up, by its id.
    case payExisting(UUID)

    var setup: ObligationSetup? {
        if case .create(let s) = self { return s }
        return nil
    }

    /// Only an obligation is saved: no money has moved, so there is no transaction.
    var recordsNoPayment: Bool { setup.map { !$0.isPaid } ?? false }
}

/// A saved bill or subscription a payment can belong to (decoupled from SwiftData).
struct ObligationOption: Identifiable, Equatable, Hashable, Sendable {
    var id: UUID
    var kind: ObligationKind
    var title: String
    var expectedAmountMinorUnits: Int64?
    var currencyCode: String
    var categoryId: UUID?
    var paymentMethodId: UUID?
    var rule: RecurrenceRule
    var customIntervalDays: Int?
    var nextDueDate: Date
    /// The days it was paid on, for noticing a period that is already covered.
    var paidOn: [Date] = []
}

/// Something still missing or wrong, in plain words.
enum ObligationIssue: Error, Equatable, Hashable, Sendable, LocalizedError {
    case missingName(ObligationKind), missingAmount, invalidInterval, dueBeforePayment, trialBeforeStart, chooseExisting
    case notAnExpense, otherCurrency(String)
    /// A loan payment, money lent or another purpose that is saved its own way.
    case otherPurpose
    case alreadyLinked

    var errorDescription: String? {
        switch self {
        case .missingName(let k): "Enter a merchant or a name for the \(k.noun)."
        case .missingAmount: "Enter the amount, or turn on “Amount changes each time”."
        case .invalidInterval: "Enter how many days between payments (1 to \(BillSchedule.maxCustomIntervalDays))."
        case .dueBeforePayment: "The next due date must be after this payment."
        case .trialBeforeStart: "The trial can't end before the start date."
        case .chooseExisting: "Choose the bill or subscription this pays."
        case .notAnExpense: "Only an expense can be a bill or subscription payment."
        case .otherPurpose: "This is recorded as a loan or money between people, so it can't also be a bill. Change what it was for first."
        case .alreadyLinked: "This transaction already belongs to a bill or subscription. Unlink it first."
        case .otherCurrency(let code): "That one is in \(code). Enter the payment in \(code)."
        }
    }
}

/// A likely duplicate. It is asked about once and the person decides; nothing is saved until they do.
enum ObligationDuplicate: Error, Equatable, Hashable, Sendable, LocalizedError {
    /// The period this payment is for already has one.
    case periodAlreadyPaid(title: String, paidOn: Date, nextDueDate: Date)
    /// An active bill or subscription with this name is already set up.
    case nameAlreadyUsed(id: UUID, title: String, kind: ObligationKind)
    /// The same amount at the same place is already recorded within a day.
    case paymentAlreadyRecorded(id: UUID, title: String, on: Date)
    /// Not a duplicate, but asked the same way: the payment is below the expected amount, and recording it finishes the
    /// period. nil when the bill has no later date.
    case lessThanExpected(title: String, paid: Int64, expected: Int64, currencyCode: String, nextDueDate: Date?)

    enum Check: String, CaseIterable, Sendable { case period, name, payment, amount }

    var check: Check {
        switch self {
        case .periodAlreadyPaid: .period
        case .nameAlreadyUsed: .name
        case .paymentAlreadyRecorded: .payment
        case .lessThanExpected: .amount
        }
    }

    var title: String {
        switch self {
        case .periodAlreadyPaid: "Already Paid?"
        case .nameAlreadyUsed(_, _, let kind): "\(kind.title) Already Set Up?"
        case .paymentAlreadyRecorded: "Already Recorded?"
        case .lessThanExpected: "Less Than Expected"
        }
    }

    var errorDescription: String? { message(now: .now, calendar: .current) }

    func message(now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        switch self {
        case let .periodAlreadyPaid(title, paidOn, next):
            return ObligationText.duplicateQuestion(title: title, paidOn: paidOn, nextDueDate: next, now: now, calendar: calendar, locale: locale)
        case let .nameAlreadyUsed(_, title, kind):
            return "You already have a \(kind.noun) called \(title). Record a payment for it, or set up another one."
        case let .paymentAlreadyRecorded(_, title, on):
            return "\(title) for the same amount is already recorded on \(ObligationText.day(on, now: now, calendar: calendar, locale: locale)). Use that one, or record another."
        case let .lessThanExpected(title, paid, expected, code, next):
            func money(_ v: Int64) -> String { CurrencyMath.format(v, currencyCode: code, locale: locale) }
            let after = next.map { "moves to \(ObligationText.day($0, now: now, calendar: calendar, locale: locale))" } ?? "is finished"
            return "\(money(paid)) is \(money(expected - paid)) less than the \(money(expected)) expected for \(title). If you record it, this payment counts as paid in full and \(title) \(after). TallySeam doesn't keep track of the rest."
        }
    }
}

/// The questions the person already answered about an entry. An answer is for the entry it was asked about: when the
/// amount, the name, the day or the bill changes, it is asked again.
struct ObligationAnswers: Equatable, Sendable {
    private var checks: Set<ObligationDuplicate.Check> = []
    private var draft: TransactionDraft?
    private var choice: ObligationChoice = .none

    init() {}

    mutating func allow(_ check: ObligationDuplicate.Check, draft: TransactionDraft, choice: ObligationChoice) {
        checks = allowed(draft: draft, choice: choice).union([check])
        self.draft = draft
        self.choice = choice
    }

    func allowed(draft: TransactionDraft, choice: ObligationChoice) -> Set<ObligationDuplicate.Check> {
        self.draft == draft && self.choice == choice ? checks : []
    }
}

extension TransactionDraft {
    /// Clears what an earlier choice of bill filled in and nobody changed since, so the next choice fills in its own.
    /// What was typed or chosen stays.
    mutating func clearValues(filledFrom o: ObligationOption) {
        if let expected = o.expectedAmountMinorUnits, o.currencyCode == currencyCode, amountMinorUnits == expected { amountText = "" }
        if merchant == o.title { merchant = "" }
        if categoryId == o.categoryId { categoryId = nil }
        if paymentMethodId == o.paymentMethodId { paymentMethodId = nil }
    }
}

enum ObligationRules {
    /// What is still needed, in screen order. The same rules run again when it is saved.
    static func issues(_ choice: ObligationChoice, draft: TransactionDraft, options: [ObligationOption], now: Date,
                       calendar: Calendar) -> [ObligationIssue] {
        guard choice != .none else { return [] }
        guard draft.type == .expense, !draft.isRefund else { return [.notAnExpense] }
        var out: [ObligationIssue] = []
        switch choice {
        case .none:
            break
        case .payExisting(let id):
            guard let option = options.first(where: { $0.id == id }) else { return [.chooseExisting] }
            if option.currencyCode != draft.currencyCode { out.append(.otherCurrency(option.currencyCode)) }
        case .create(let s):
            if s.resolvedName(for: draft).isEmpty { out.append(.missingName(s.kind)) }
            if !s.isPaid, !s.amountVaries, (draft.amountMinorUnits ?? 0) <= 0 { out.append(.missingAmount) }
            if !s.hasValidInterval { out.append(.invalidInterval) }
            if s.isPaid, s.rule != .once, let due = s.dueDate, calendar.startOfDay(for: due) <= calendar.startOfDay(for: draft.date) {
                out.append(.dueBeforePayment)
            }
            if !s.terms(billId: UUID()).validate() { out.append(.trialBeforeStart) }
        }
        return out
    }
}

// MARK: - Saying what will happen

enum ObligationText {
    /// "January 5", with the year when it isn't this one.
    static func day(_ date: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .omitted, locale: locale, calendar: calendar, timeZone: calendar.timeZone).month(.wide).day()
        if calendar.component(.year, from: date) != calendar.component(.year, from: now) { style = style.year() }
        return date.formatted(style)
    }

    private static func onDay(_ date: Date, now: Date, calendar: Calendar, locale: Locale) -> String {
        calendar.isDate(date, inSameDayAs: now) ? "today" : "on " + day(date, now: now, calendar: calendar, locale: locale)
    }

    /// One or two plain sentences saying what saving does. nil while something is still missing.
    static func effect(of choice: ObligationChoice, draft: TransactionDraft, options: [ObligationOption], now: Date, calendar: Calendar,
                       locale: Locale = .current) -> String? {
        let amount = draft.amountMinorUnits.flatMap { $0 > 0 ? CurrencyMath.format($0, currencyCode: draft.currencyCode, locale: locale) : nil }
        let paidOn = onDay(draft.date, now: now, calendar: calendar, locale: locale)
        switch choice {
        case .none:
            return nil
        case .create(let s):
            if !s.isPaid {
                let due = day(s.resolvedDueDate(paidOn: draft.date, now: now, calendar: calendar) ?? draft.date, now: now, calendar: calendar, locale: locale)
                return s.kind == .bill ? "This bill is scheduled for \(due). No payment will be recorded today."
                                       : "This subscription starts on \(due). No payment will be recorded today."
            }
            guard let amount else { return nil }
            let recorded = "\(amount) will be recorded \(paidOn)."
            if s.rule == .once { return recorded + " Nothing else will be scheduled." }
            guard s.hasValidInterval, let next = s.resolvedDueDate(paidOn: draft.date, now: now, calendar: calendar) else { return nil }
            let what = s.kind == .bill ? "The next payment is due" : "The next renewal is"
            return recorded + " \(what) \(day(next, now: now, calendar: calendar, locale: locale))."
        case .payExisting(let id):
            guard let amount, let o = options.first(where: { $0.id == id }) else { return nil }
            let recorded = "\(amount) will be recorded \(paidOn) for \(o.title)."
            guard let next = BillSchedule.nextDueDate(after: o.nextDueDate, rule: o.rule, customIntervalDays: o.customIntervalDays, calendar: calendar) else {
                return recorded + (o.rule == .once ? " The bill is then finished." : "")
            }
            let what = o.kind == .bill ? "The next payment is then due" : "The next renewal is then"
            return recorded + " \(what) \(day(next, now: now, calendar: calendar, locale: locale))."
        }
    }

    /// Asked before a second payment of a period that already has one.
    static func duplicateQuestion(title: String, paidOn: Date, nextDueDate: Date, now: Date, calendar: Calendar, locale: Locale = .current) -> String {
        let paid = day(paidOn, now: now, calendar: calendar, locale: locale), next = day(nextDueDate, now: now, calendar: calendar, locale: locale)
        return "\(title) already has a payment on \(paid), and the next one isn't due until \(next). Record another only if you paid twice."
    }
}

// MARK: - Suggestions

/// A suggestion worked out on this iPhone from the person's own bills and the merchant's name. It is shown as an
/// offer: nothing is ever set up, linked or marked as repeating until the person taps it.
enum ObligationSuggestion: Equatable, Hashable, Sendable {
    /// A bill or subscription with this name is already set up.
    case payExisting(ObligationOption)
    /// The name usually belongs to a bill or a subscription.
    case setUp(ObligationKind)

    var prompt: String {
        switch self {
        case .payExisting(let o): "You have a \(o.kind.noun) called \(o.title). Is this its payment?"
        case .setUp(let k): "This looks like a \(k.noun). Set it up?"
        }
    }
}

enum ObligationAdvisor {
    /// Whole words in a name that usually mean a bill. Subscriptions use `SubscriptionMath.keywords`.
    static let billWords = ["rent", "mortgage", "hoa", "electric", "electricity", "power", "energy", "water", "sewer", "gas bill", "utility",
                            "utilities", "internet", "insurance", "tuition", "council tax", "property tax", "phone bill"]

    /// Types from the subscription keywords that are ordinarily bills.
    private static let billTypes: Set<String> = ["Car", "Phone & Internet"]

    static func suggestion(merchant: String, options: [ObligationOption], currencyCode: String) -> ObligationSuggestion? {
        if let match = match(merchant: merchant, options: options, currencyCode: currencyCode) { return .payExisting(match) }
        return likelyKind(for: merchant).map(ObligationSuggestion.setUp)
    }

    /// The saved bill or subscription this name belongs to: the same name first, then one that contains the other.
    static func match(merchant: String, options: [ObligationOption], currencyCode: String) -> ObligationOption? {
        let name = MerchantName.normalize(merchant)
        guard name.count >= 3 else { return nil }
        let same = options.filter { $0.currencyCode == currencyCode }
        if let exact = same.first(where: { MerchantName.normalize($0.title) == name }) { return exact }
        return same.first { o in
            let title = MerchantName.normalize(o.title)
            return title.count >= 3 && (MerchantName.containsPhrase(name, title) || MerchantName.containsPhrase(title, name))
        }
    }

    static func likelyKind(for merchant: String) -> ObligationKind? {
        let name = MerchantName.normalize(merchant)
        guard !name.isEmpty else { return nil }
        if billWords.contains(where: { MerchantName.containsPhrase(name, $0) }) { return .bill }
        guard let type = SubscriptionMath.suggestedTypeName(for: merchant) else { return nil }
        return billTypes.contains(type) ? .bill : .subscription
    }

    /// The bills or subscriptions to offer for a payment: the ones this name matches first, then the soonest due.
    static func ranked(_ options: [ObligationOption], kind: ObligationKind, merchant: String, currencyCode: String) -> [ObligationOption] {
        let best = match(merchant: merchant, options: options.filter { $0.kind == kind }, currencyCode: currencyCode)?.id
        return options.filter { $0.kind == kind }.sorted { a, b in
            if (a.id == best) != (b.id == best) { return a.id == best }
            if (a.currencyCode == currencyCode) != (b.currencyCode == currencyCode) { return a.currencyCode == currencyCode }
            return (a.nextDueDate, a.title, a.id.uuidString) < (b.nextDueDate, b.title, b.id.uuidString)
        }
    }
}
