import Foundation
import SwiftData

/// What a bill or subscription has beyond its schedule (schema 14.0.0), one optional row per `RecurringBill`.
/// `RecurringBill` itself is unchanged, and a bill without a row behaves as it did before 14.0.0.
@Model
final class BillTerms {
    @Attribute(.unique) var id: UUID
    var billId: UUID
    /// The biller takes the payment by itself. A note: TallySeam still records a payment only when the person does.
    var paysAutomatically: Bool
    /// Keeps this bill out of the bill reminders.
    var remindersOff: Bool
    var startedOn: Date?
    var trialEndsOn: Date?
    /// Set when it was cancelled, nil when it is active or only paused.
    var cancelledOn: Date?
    var updatedAt: Date

    init(id: UUID = UUID(), record r: BillTermsRecord, updatedAt: Date) {
        self.id = id; self.billId = r.billId; self.paysAutomatically = r.paysAutomatically; self.remindersOff = r.remindersOff
        self.startedOn = r.startedOn; self.trialEndsOn = r.trialEndsOn; self.cancelledOn = r.cancelledOn; self.updatedAt = updatedAt
    }

    var record: BillTermsRecord {
        BillTermsRecord(billId: billId, paysAutomatically: paysAutomatically, remindersOff: remindersOff, startedOn: startedOn,
                        trialEndsOn: trialEndsOn, cancelledOn: cancelledOn)
    }

    func apply(_ r: BillTermsRecord, now: Date) {
        paysAutomatically = r.paysAutomatically; remindersOff = r.remindersOff
        startedOn = r.startedOn; trialEndsOn = r.trialEndsOn; cancelledOn = r.cancelledOn; updatedAt = now
    }
}
