import Foundation

/// How often a bill repeats. Stored as text on `RecurringBill`, so `once` (2.2) needed no schema change.
enum RecurrenceRule: String, Codable, CaseIterable, Identifiable, Sendable {
    case weekly, monthly, yearly, custom
    /// A bill that is due a single time. It has no next due date, and paying it finishes it.
    case once
    var id: String { rawValue }
    var displayName: String { self == .once ? "One time" : rawValue.capitalized }
    /// The rules a subscription can use: it always renews.
    static let repeating: [RecurrenceRule] = [.weekly, .monthly, .yearly, .custom]
}

/// Due status of a bill relative to today, compared by calendar day.
enum BillDueStatus: Equatable, Sendable {
    case inactive
    case overdue(days: Int)
    case dueToday
    case dueSoon(days: Int)
    case upcoming(days: Int)

    var label: String {
        switch self {
        case .inactive: "Paused"
        case .overdue(let d): d == 1 ? "1 day overdue" : "\(d) days overdue"
        case .dueToday: "Due today"
        case .dueSoon(let d), .upcoming(let d): d == 1 ? "Due tomorrow" : "Due in \(d) days"
        }
    }

    var symbol: String {
        switch self {
        case .inactive: "pause.circle"
        case .overdue: "exclamationmark.circle.fill"
        case .dueToday: "clock.badge.exclamationmark.fill"
        case .dueSoon: "clock.fill"
        case .upcoming: "calendar"
        }
    }

    /// Overdue and due today/soon need attention.
    var needsAttention: Bool {
        switch self {
        case .overdue, .dueToday, .dueSoon: true
        case .inactive, .upcoming: false
        }
    }
}

/// Pure scheduling rules for recurring bills. Bills are obligations; nothing here touches totals.
enum BillSchedule {
    /// A bill due within this many days (but not today) is "due soon".
    static let dueSoonDays = 7
    static let maxCustomIntervalDays = 3_660

    static func status(dueDate: Date, isActive: Bool, now: Date, calendar: Calendar) -> BillDueStatus {
        guard isActive else { return .inactive }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: dueDate)).day ?? 0
        if days < 0 { return .overdue(days: -days) }
        if days == 0 { return .dueToday }
        if days <= dueSoonDays { return .dueSoon(days: days) }
        return .upcoming(days: days)
    }

    /// The title of Home's bills card, so a bill that is already late is never called upcoming.
    static func homeTitle(dueDates: [Date], now: Date, calendar: Calendar) -> String {
        let overdue = dueDates.filter { $0 < calendar.startOfDay(for: now) }.count
        if overdue == 0 { return "Upcoming Bills" }
        return overdue == dueDates.count ? "Overdue Bills" : "Overdue and Upcoming Bills"
    }

    /// The `dueDay` that means the last day of every month.
    static let lastDayOfMonth = 31

    /// The due date one period after `dueDate`.
    ///
    /// `customIntervalDays` is the interval of a custom rule. For a monthly or yearly bill the same stored number is
    /// its day of the month (1 to 31), so a short month moves one due date and never the ones after it: due on the
    /// 30th gives Jan 30, Feb 28, Mar 30, and 31 is the last day of every month. A bill saved before 2.2.1 has no
    /// stored day: on a month's last day it stays on the last day, as it always did.
    /// Returns nil for a custom rule without a valid interval, and for a one-time bill, which has no next date.
    static func nextDueDate(after dueDate: Date, rule: RecurrenceRule, customIntervalDays: Int?, calendar: Calendar) -> Date? {
        step(dueDate, by: 1, rule: rule, customIntervalDays: customIntervalDays, calendar: calendar)
    }

    /// The due date one period before `dueDate`: the exact reverse of `nextDueDate(after:)`.
    static func previousDueDate(before dueDate: Date, rule: RecurrenceRule, customIntervalDays: Int?, calendar: Calendar) -> Date? {
        step(dueDate, by: -1, rule: rule, customIntervalDays: customIntervalDays, calendar: calendar)
    }

    private static func step(_ dueDate: Date, by periods: Int, rule: RecurrenceRule, customIntervalDays: Int?, calendar: Calendar) -> Date? {
        switch rule {
        case .once:
            return nil
        case .weekly:
            return calendar.date(byAdding: .day, value: 7 * periods, to: dueDate)
        case .custom:
            guard let n = customIntervalDays, (1...maxCustomIntervalDays).contains(n) else { return nil }
            return calendar.date(byAdding: .day, value: n * periods, to: dueDate)
        case .monthly, .yearly:
            let component: Calendar.Component = rule == .monthly ? .month : .year
            guard let moved = calendar.date(byAdding: component, value: periods, to: dueDate) else { return nil }
            guard let day = dueDay(stored: customIntervalDays, rule: rule, dueDate: dueDate, calendar: calendar) else { return moved }
            return date(onDay: day, ofMonthContaining: moved, matchingTimeOf: dueDate, calendar: calendar) ?? moved
        }
    }

    /// The day of the month a monthly or yearly bill keeps, or nil for the other rules.
    /// A stored day counts only while it agrees with the due date. When the date was set some other way since, the date
    /// itself says the day.
    static func dueDay(stored: Int?, rule: RecurrenceRule, dueDate: Date, calendar: Calendar) -> Int? {
        guard rule == .monthly || rule == .yearly, let days = calendar.range(of: .day, in: .month, for: dueDate)?.count else { return nil }
        let day = calendar.component(.day, from: dueDate)
        if let stored, (1...lastDayOfMonth).contains(stored), min(stored, days) == day { return stored }
        return day == days ? lastDayOfMonth : day
    }

    /// The day a bill with this due date is saved with: the chosen one while it still fits the date, otherwise the date's
    /// own. A day kept from an earlier date never turns a new date into "the last day of every month".
    static func chosenDay(_ day: Int?, dueDate: Date, calendar: Calendar) -> Int {
        let own = calendar.component(.day, from: dueDate)
        guard let day, let days = calendar.range(of: .day, in: .month, for: dueDate)?.count, min(day, days) == own else { return own }
        return day
    }

    /// What to keep in `RecurringBill.customIntervalDays`: the interval of a custom rule, the day of a monthly or
    /// yearly one, nothing otherwise. Read it before a due date is moved, so the day survives a short month.
    static func storedInterval(_ stored: Int?, rule: RecurrenceRule, dueDate: Date, calendar: Calendar) -> Int? {
        rule == .custom ? stored : dueDay(stored: stored, rule: rule, dueDate: dueDate, calendar: calendar)
    }

    /// "Monthly on the 30th", "Monthly on the last day", "Every 10 days". The day is named only when a short month moves it.
    static func repeatText(rule: RecurrenceRule, customIntervalDays: Int?, dueDate: Date, calendar: Calendar) -> String {
        if rule == .custom, let n = customIntervalDays { return n == 1 ? "Every day" : "Every \(n) days" }
        guard rule == .monthly, let day = dueDay(stored: customIntervalDays, rule: rule, dueDate: dueDate, calendar: calendar), day > 28 else {
            return rule.displayName
        }
        return day == lastDayOfMonth ? "Monthly on the last day" : "Monthly on the \(day)th"
    }

    /// The date of an earlier payment that already covers the period a payment on `paidOn` would be for, or nil.
    /// Asked before a payment is recorded, so a repeated tap or the same bill entered twice is noticed: the bill has
    /// moved on, its next due date is more than half a period away, and a payment sits less than half a period from
    /// this one. A bill that isn't due yet is also asked about when a payment was recorded within a day, which is how a
    /// late payment entered twice looks. A bill with several overdue periods can still be caught up on one day.
    static func earlierPayment(near paidOn: Date, payments: [Date], nextDueDate: Date, rule: RecurrenceRule, customIntervalDays: Int?,
                               calendar: Calendar) -> Date? {
        func days(_ a: Date, _ b: Date) -> Int {
            calendar.dateComponents([.day], from: calendar.startOfDay(for: a), to: calendar.startOfDay(for: b)).day ?? 0
        }
        if rule == .once { return payments.max() }
        guard let following = Self.nextDueDate(after: nextDueDate, rule: rule, customIntervalDays: customIntervalDays, calendar: calendar) else { return nil }
        let period = days(nextDueDate, following), ahead = days(paidOn, nextDueDate)
        guard ahead * 2 > period else {
            return ahead > 0 ? payments.filter { abs(days($0, paidOn)) <= 1 }.max() : nil
        }
        return payments.filter { abs(days($0, paidOn)) * 2 < period }.max()
    }

    /// True when a payment on `paidOn` belongs to the period that is due now rather than to an earlier one that is
    /// already behind the bill. Linking an older payment never moves the schedule.
    static func paysCurrentPeriod(paidOn: Date, nextDueDate: Date, rule: RecurrenceRule, customIntervalDays: Int?, calendar: Calendar) -> Bool {
        guard rule != .once else { return true }
        guard let following = Self.nextDueDate(after: nextDueDate, rule: rule, customIntervalDays: customIntervalDays, calendar: calendar) else { return false }
        let start = calendar.startOfDay(for: nextDueDate)
        let period = calendar.dateComponents([.day], from: start, to: calendar.startOfDay(for: following)).day ?? 0
        let ahead = calendar.dateComponents([.day], from: calendar.startOfDay(for: paidOn), to: start).day ?? 0
        return ahead * 2 <= period
    }

    /// The first due date after a payment on `paidOn` that isn't already behind `now`, counted from the payment's own
    /// day, so the 30th stays the 30th where the month has one. nil for a one-time bill or an invalid interval.
    static func firstDueDate(afterPayment paidOn: Date, rule: RecurrenceRule, customIntervalDays: Int?, now: Date, calendar: Calendar) -> Date? {
        guard rule != .once else { return nil }
        let today = calendar.startOfDay(for: now)
        guard rule == .monthly || rule == .yearly, !isLastDayOfMonth(paidOn, calendar: calendar) else {
            var due = nextDueDate(after: paidOn, rule: rule, customIntervalDays: customIntervalDays, calendar: calendar)
            var steps = 0
            while let d = due, d < today, steps < 5_000 {
                due = nextDueDate(after: d, rule: rule, customIntervalDays: customIntervalDays, calendar: calendar)
                steps += 1
            }
            return due
        }
        let component: Calendar.Component = rule == .monthly ? .month : .year
        for n in 1...1_200 {
            guard let due = calendar.date(byAdding: component, value: n, to: paidOn) else { return nil }
            if due >= today { return due }
        }
        return nil
    }

    static func isLastDayOfMonth(_ date: Date, calendar: Calendar) -> Bool {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: date) else { return false }
        return calendar.component(.month, from: tomorrow) != calendar.component(.month, from: date)
    }

    /// True when removing a payment made on `paidOn` leaves the period before `nextDueDate` owed again: no other payment
    /// is newer, and it belonged to that period rather than to one that was skipped or caught up since.
    static func removalReopensPeriod(paidOn: Date, otherPayments: [Date], nextDueDate: Date, rule: RecurrenceRule, customIntervalDays: Int?,
                                     calendar: Calendar) -> Date? {
        guard !otherPayments.contains(where: { calendar.startOfDay(for: $0) > calendar.startOfDay(for: paidOn) }),
              let previous = previousDueDate(before: nextDueDate, rule: rule, customIntervalDays: customIntervalDays, calendar: calendar),
              paysCurrentPeriod(paidOn: paidOn, nextDueDate: previous, rule: rule, customIntervalDays: customIntervalDays, calendar: calendar) else {
            return nil
        }
        return previous
    }

    private static func date(onDay day: Int, ofMonthContaining date: Date, matchingTimeOf time: Date, calendar: Calendar) -> Date? {
        guard let days = calendar.range(of: .day, in: .month, for: date)?.count else { return nil }
        var c = calendar.dateComponents([.year, .month], from: date)
        let t = calendar.dateComponents([.hour, .minute, .second], from: time)
        c.day = min(day, days); c.hour = t.hour; c.minute = t.minute; c.second = t.second
        return calendar.date(from: c)
    }
}

/// What a bill or subscription has beyond its schedule (schema 14.0.0). Notes for the person, except `remindersOff`,
/// which keeps the bill out of the bill reminders, and `cancelledOn`, which says a stopped subscription was cancelled
/// rather than paused. None of it moves money: a bill marked as paid automatically still waits for a recorded payment.
struct BillTermsRecord: Codable, Equatable, Hashable, Sendable {
    var billId: UUID
    var paysAutomatically = false
    var remindersOff = false
    var startedOn: Date?
    var trialEndsOn: Date?
    var cancelledOn: Date?

    /// Nothing worth storing.
    var isDefault: Bool { !paysAutomatically && !remindersOff && startedOn == nil && trialEndsOn == nil && cancelledOn == nil }

    func validate() -> Bool {
        guard let start = startedOn, let trial = trialEndsOn else { return true }
        return trial >= start
    }
}

/// Editable form state for a recurring bill.
struct BillDraft: Equatable, Sendable {
    enum ValidationError: Error, Equatable, Sendable, LocalizedError {
        case missingTitle, invalidAmount, invalidInterval

        var errorDescription: String? {
            switch self {
            case .missingTitle: "Enter a name for the bill."
            case .invalidAmount: "Enter a valid amount greater than zero, or leave it empty if it varies."
            case .invalidInterval: "Enter how many days between payments (1 to \(BillSchedule.maxCustomIntervalDays))."
            }
        }
    }

    var editingId: UUID?
    var title = ""
    /// Empty means the amount varies and is entered when paying.
    var amountText = ""
    var currencyCode: String
    var categoryId: UUID?
    var paymentMethodId: UUID?
    var rule: RecurrenceRule = .monthly
    var customIntervalText = ""
    var nextDueDate: Date
    /// The day of the month a monthly or yearly bill keeps, when the date alone doesn't say it: the 30th for a bill that
    /// is due on February 28 this time, or `BillSchedule.lastDayOfMonth`. nil takes the day from `nextDueDate`.
    var dueDay: Int?
    var notes = ""
    var isActive = true
    /// Auto-pay, reminder and subscription details to save with the bill. nil leaves what is stored as it is.
    var terms: BillTermsRecord?

    init(currencyCode: String, nextDueDate: Date) {
        self.currencyCode = currencyCode
        self.nextDueDate = nextDueDate
    }

    var trimmedTitle: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    var customIntervalDays: Int? { Int(customIntervalText.trimmingCharacters(in: .whitespaces)) }

    /// nil when empty; `.some(nil)` when the text is not a valid positive amount.
    var expectedAmount: Int64?? {
        let t = amountText.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { return .some(nil) }
        guard let v = CurrencyMath.parseTyped(t, currencyCode: currencyCode), v > 0 else { return nil }
        return .some(v)
    }

    var validationErrors: [ValidationError] {
        var e: [ValidationError] = []
        if trimmedTitle.isEmpty { e.append(.missingTitle) }
        if expectedAmount == nil { e.append(.invalidAmount) }
        if rule == .custom, !(1...BillSchedule.maxCustomIntervalDays).contains(customIntervalDays ?? 0) { e.append(.invalidInterval) }
        return e
    }
}

/// Editable form state for a monthly budget.
struct BudgetDraft: Equatable, Sendable {
    enum ValidationError: Error, Equatable, Sendable, LocalizedError {
        case invalidAmount, duplicate, notExpenseCategory

        var errorDescription: String? {
            switch self {
            case .invalidAmount: "Enter a monthly limit greater than zero."
            case .duplicate: "There is already an active budget for this category and currency."
            case .notExpenseCategory: "Budgets can only use expense categories."
            }
        }
    }

    var editingId: UUID?
    /// nil = overall spending budget.
    var categoryId: UUID?
    var amountText = ""
    var currencyCode: String
    var isActive = true

    init(currencyCode: String) { self.currencyCode = currencyCode }

    var amountMinorUnits: Int64? {
        guard let v = CurrencyMath.parseTyped(amountText, currencyCode: currencyCode), v > 0 else { return nil }
        return v
    }
}
