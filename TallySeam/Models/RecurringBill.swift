import Foundation
import SwiftData

/// A bill is an *obligation*, never an expense. Paying it creates or links exactly one
/// transaction and advances `nextDueDate`. Calculations never read bills, so they cannot double-count.
@Model
final class RecurringBill {
    @Attribute(.unique) var id: UUID
    var title: String
    var expectedAmountMinorUnits: Int64?
    var currencyCode: String
    var categoryId: UUID?
    var paymentMethodId: UUID?
    var recurrenceRaw: String
    /// Interval in days when the rule is `.custom`. For a monthly or yearly bill, its day of the month (31 is the last
    /// day), so a short month doesn't move the later due dates. See `BillSchedule.nextDueDate(after:)`.
    var customIntervalDays: Int?
    var nextDueDate: Date
    var isActive: Bool
    var notes: String?

    init(id: UUID = UUID(), title: String, expectedAmountMinorUnits: Int64?, currencyCode: String = CurrencyMath.defaultCode,
         recurrenceRule: RecurrenceRule, nextDueDate: Date, isActive: Bool = true) {
        self.id = id; self.title = title; self.expectedAmountMinorUnits = expectedAmountMinorUnits
        self.currencyCode = currencyCode; self.recurrenceRaw = recurrenceRule.rawValue
        self.nextDueDate = nextDueDate; self.isActive = isActive
    }

    var recurrenceRule: RecurrenceRule {
        get { RecurrenceRule(rawValue: recurrenceRaw) ?? .monthly }
        set { recurrenceRaw = newValue.rawValue }
    }
}

extension RecurringBill {
    /// What to pass as `customIntervalDays` when several due dates are worked out in a row: a bill saved before its day
    /// was kept gets it from its due date, once, instead of from each date in turn.
    var scheduleInterval: Int? {
        BillSchedule.storedInterval(customIntervalDays, rule: recurrenceRule, dueDate: nextDueDate, calendar: .current)
    }
}
