import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Planning and scheduling bill reminders. A fake stands in for the notification center. Synthetic data only.
final class BillReminderPlannerTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()

    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 9, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
    }

    private func bill(_ title: String = "Rent", amount: Int64? = 120_000, rule: RecurrenceRule = .monthly,
                      due: Date, active: Bool = true) -> BillReminderInput {
        BillReminderInput(id: UUID(), title: title, amountMinorUnits: amount, currencyCode: "USD", rule: rule,
                          customIntervalDays: nil, nextDueDate: due, isActive: active)
    }

    private func settings(days: Int = 1, minute: Int = 9 * 60, details: Bool = false) -> BillReminderSettings {
        BillReminderSettings(isEnabled: true, daysBefore: days, minuteOfDay: minute, showDetails: details)
    }

    func testRemindersAreOffByDefault() throws {
        let suite = "BillReminderTests-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        let s = BillReminderSettings.load(d)
        XCTAssertEqual(s, BillReminderSettings())
        XCTAssertFalse(s.isEnabled)
        XCTAssertFalse(s.showDetails)
        XCTAssertEqual(s.daysBefore, 1)
        XCTAssertEqual(s.minuteOfDay, 540)
        XCTAssertTrue(BillReminderPlanner.plan([bill(due: date(2026, 12, 10))], settings: s, now: date(2026, 12, 1), calendar: cal).isEmpty)
        // Values that aren't offered fall back to the defaults.
        d.set(5, forKey: BillReminderSettings.daysBeforeKey)
        d.set(99_999, forKey: BillReminderSettings.minuteOfDayKey)
        XCTAssertEqual(BillReminderSettings.load(d).daysBefore, 1)
        XCTAssertEqual(BillReminderSettings.load(d).minuteOfDay, 540)
    }

    func testFiresTheChosenDaysBeforeAtTheChosenTime() {
        let rent = bill(due: date(2026, 12, 10, 14))
        let now = date(2026, 12, 1, 8)
        let threeBefore = BillReminderPlanner.plan([rent], settings: settings(days: 3, minute: 9 * 60 + 30), now: now, calendar: cal)
        XCTAssertEqual(threeBefore.first?.fireDate, date(2026, 12, 7, 9, 30))
        let onTheDay = BillReminderPlanner.plan([rent], settings: settings(days: 0, minute: 9 * 60 + 30), now: now, calendar: cal)
        XCTAssertEqual(onTheDay.first?.fireDate, date(2026, 12, 10, 9, 30))
        let weekBefore = BillReminderPlanner.plan([rent], settings: settings(days: 7), now: now, calendar: cal)
        XCTAssertEqual(weekBefore.first?.fireDate, date(2026, 12, 3, 9))
    }

    func testPassedRemindersAreSkippedAndLaterDatesFollow() {
        let gym = bill("Gym", rule: .weekly, due: date(2026, 12, 10))
        let plan = BillReminderPlanner.plan([gym], settings: settings(days: 0), now: date(2026, 12, 10, 10), calendar: cal)
        XCTAssertEqual(plan.map(\.fireDate), [date(2026, 12, 17), date(2026, 12, 24), date(2026, 12, 31)])
    }

    func testOverdueBillWalksForwardToComingDates() {
        let phone = bill("Phone", due: date(2026, 9, 15))
        let plan = BillReminderPlanner.plan([phone], settings: settings(days: 1), now: date(2026, 12, 1), calendar: cal)
        XCTAssertEqual(plan.map(\.fireDate), [date(2026, 12, 14), date(2027, 1, 14), date(2027, 2, 14)])
    }

    func testPausedBillsAndFarOffDatesAreLeftOut() {
        let now = date(2026, 12, 1)
        let paused = bill("Paused", due: date(2026, 12, 10), active: false)
        let farYearly = bill("Insurance", rule: .yearly, due: date(2027, 7, 1))
        let nearYearly = bill("Domain", rule: .yearly, due: date(2026, 12, 20))
        XCTAssertTrue(BillReminderPlanner.plan([paused, farYearly], settings: settings(), now: now, calendar: cal).isEmpty)
        XCTAssertEqual(BillReminderPlanner.plan([nearYearly], settings: settings(), now: now, calendar: cal).count, 1)
    }

    func testNeverMoreThanSixtyAndSoonestFirst() {
        let bills = (0..<30).map { bill("Bill \($0)", rule: .weekly, due: date(2026, 12, 2 + $0 % 7)) }
        let plan = BillReminderPlanner.plan(bills, settings: settings(details: true), now: date(2026, 12, 1), calendar: cal)
        XCTAssertEqual(plan.count, BillReminderPlanner.maxPending)
        XCTAssertEqual(plan.map(\.fireDate), plan.map(\.fireDate).sorted())
    }

    func testPrivateByDefaultAndSameDayBillsShareOneReminder() {
        let due = date(2026, 12, 10)
        let bills = [bill("Rent", amount: 120_000, due: due), bill("Netflix", amount: 1_299, due: due)]
        let now = date(2026, 12, 1)

        let privatePlan = BillReminderPlanner.plan(bills, settings: settings(days: 1), now: now, calendar: cal)
        XCTAssertEqual(privatePlan.count, 3, "one shared reminder per date, three dates")
        let first = privatePlan[0]
        XCTAssertEqual(first.title, "Bill Reminder")
        XCTAssertEqual(first.body, "2 bills are due tomorrow. Open TallySeam to see details.")
        for r in privatePlan {
            XCTAssertFalse(r.title.contains("Rent") || r.body.contains("Rent") || r.body.contains("Netflix"))
            XCTAssertFalse(r.body.contains(CurrencyMath.format(1_299, currencyCode: "USD")))
        }
        XCTAssertEqual(BillReminderPlanner.privateBody(count: 1, daysBefore: 0), "A bill is due today. Open TallySeam to see details.")
        XCTAssertEqual(BillReminderPlanner.privateBody(count: 1, daysBefore: 3), "A bill is due in 3 days. Open TallySeam to see details.")

        let detailed = BillReminderPlanner.plan(bills, settings: settings(days: 1, details: true), now: now, calendar: cal)
        XCTAssertEqual(detailed.count, 6)
        let netflix = detailed.first { $0.title == "Netflix" }
        XCTAssertEqual(netflix?.body, "Due tomorrow · " + CurrencyMath.format(1_299, currencyCode: "USD"))
        let varies = BillReminderPlanner.plan([bill("Power", amount: nil, due: due)], settings: settings(days: 0, details: true),
                                              now: now, calendar: cal)
        XCTAssertEqual(varies.first?.body, "Due today · Amount varies")
    }

    func testIdsAreUniqueStableAndMarkedAsTallySeamReminders() {
        let bills = [bill("Rent", due: date(2026, 12, 10)), bill("Gym", rule: .weekly, due: date(2026, 12, 4))]
        for details in [false, true] {
            let a = BillReminderPlanner.plan(bills, settings: settings(details: details), now: date(2026, 12, 1), calendar: cal)
            let b = BillReminderPlanner.plan(bills, settings: settings(details: details), now: date(2026, 12, 1), calendar: cal)
            XCTAssertEqual(a, b)
            XCTAssertEqual(Set(a.map(\.id)).count, a.count)
            XCTAssertTrue(a.allSatisfy { $0.id.hasPrefix(BillReminderPlanner.idPrefix) })
        }
    }
}

/// Stands in for the notification center.
private actor FakeNotificationScheduler: NotificationScheduling {
    var status: ReminderAuthorization
    var ids: Set<String>
    var added: [String: PlannedReminder] = [:]
    var delivered: Set<String>

    init(status: ReminderAuthorization, pending: Set<String> = [], delivered: Set<String> = []) {
        self.status = status
        self.ids = pending
        self.delivered = delivered
    }

    func authorization() -> ReminderAuthorization { status }
    func requestAuthorization() -> Bool { status = .allowed; return true }
    func pendingIdentifiers() -> [String] { Array(ids.union(added.keys)) }
    func removePending(_ identifiers: [String]) {
        for id in identifiers { ids.remove(id); added[id] = nil }
    }
    func deliveredIdentifiers() -> [String] { Array(delivered) }
    func removeDelivered(_ identifiers: [String]) { delivered.subtract(identifiers) }
    func add(_ reminder: PlannedReminder, calendar: Calendar) { added[reminder.id] = reminder }
    func pending() -> Set<String> { ids.union(added.keys) }
    func shown() -> Set<String> { delivered }
    func reminders() -> [PlannedReminder] { Array(added.values) }
}

@MainActor
final class BillReminderServiceTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!
    private let now = Date()

    override func setUp() {
        super.setUp()
        suite = "BillReminderServiceTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func store(bills: [RecurringBill]) throws -> PersistenceService {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        bills.forEach { p.context.insert($0) }
        try p.context.save()
        return p
    }

    private func soon(_ days: Int) -> Date { Calendar.current.date(byAdding: .day, value: days, to: now)! }

    func testRefreshReplacesOnlyTallySeamBillReminders() async throws {
        defaults.set(true, forKey: BillReminderSettings.enabledKey)
        let p = try store(bills: [RecurringBill(title: "Rent", expectedAmountMinorUnits: 120_000, recurrenceRule: .monthly, nextDueDate: soon(10))])
        let fake = FakeNotificationScheduler(status: .allowed, pending: ["someone-else", BillReminderPlanner.idPrefix + "stale"])
        let service = BillReminderService(context: p.context, scheduler: fake, defaults: defaults)

        await service.refresh(now: now).value
        let pending = await fake.pending()
        XCTAssertTrue(pending.contains("someone-else"), "other notifications are left alone")
        XCTAssertFalse(pending.contains(BillReminderPlanner.idPrefix + "stale"), "old bill reminders are replaced")
        let reminders = await fake.reminders()
        XCTAssertFalse(reminders.isEmpty)
        XCTAssertTrue(reminders.allSatisfy { $0.fireDate > now && $0.title == "Bill Reminder" })
    }

    func testTurningOffOrDeletingTheBillRemovesReminders() async throws {
        defaults.set(true, forKey: BillReminderSettings.enabledKey)
        let rent = RecurringBill(title: "Rent", expectedAmountMinorUnits: 120_000, recurrenceRule: .monthly, nextDueDate: soon(10))
        let p = try store(bills: [rent])
        let fake = FakeNotificationScheduler(status: .allowed)
        let service = BillReminderService(context: p.context, scheduler: fake, defaults: defaults)
        await service.refresh(now: now).value
        let before = await fake.reminders().count
        XCTAssertGreaterThan(before, 0)

        p.context.delete(rent)
        try p.context.save()
        await service.refresh(now: now).value
        let afterDelete = await fake.reminders().count
        XCTAssertEqual(afterDelete, 0)

        p.context.insert(RecurringBill(title: "Gym", expectedAmountMinorUnits: 4_000, recurrenceRule: .weekly, nextDueDate: soon(3)))
        try p.context.save()
        await service.refresh(now: now).value
        let withGym = await fake.reminders().count
        XCTAssertGreaterThan(withGym, 0)
        defaults.set(false, forKey: BillReminderSettings.enabledKey)
        await service.refresh(now: now).value
        let afterOff = await fake.reminders().count
        XCTAssertEqual(afterOff, 0)
    }

    func testNothingIsScheduledWithoutPermission() async throws {
        defaults.set(true, forKey: BillReminderSettings.enabledKey)
        let p = try store(bills: [RecurringBill(title: "Rent", expectedAmountMinorUnits: 120_000, recurrenceRule: .monthly, nextDueDate: soon(10))])
        for status in [ReminderAuthorization.denied, .notDetermined] {
            let fake = FakeNotificationScheduler(status: status)
            let service = BillReminderService(context: p.context, scheduler: fake, defaults: defaults)
            await service.refresh(now: now).value
            let count = await fake.reminders().count
            XCTAssertEqual(count, 0, "\(status)")
        }
    }

    func testRepeatedRefreshesDoNotDuplicate() async throws {
        defaults.set(true, forKey: BillReminderSettings.enabledKey)
        defaults.set(true, forKey: BillReminderSettings.showDetailsKey)
        let p = try store(bills: [RecurringBill(title: "Rent", expectedAmountMinorUnits: 120_000, recurrenceRule: .monthly, nextDueDate: soon(10)),
                                  RecurringBill(title: "Gym", expectedAmountMinorUnits: 4_000, recurrenceRule: .weekly, nextDueDate: soon(2))])
        let fake = FakeNotificationScheduler(status: .allowed)
        let service = BillReminderService(context: p.context, scheduler: fake, defaults: defaults)
        service.refresh(now: now)
        service.refresh(now: now)
        await service.refresh(now: now).value
        let reminders = await fake.reminders()
        XCTAssertEqual(reminders.count, 6, "three dates for each of two bills")
        XCTAssertEqual(Set(reminders.map(\.title)), ["Rent", "Gym"])
    }

    func testTurningOffDetailsRemovesDeliveredDetailedReminders() async throws {
        defaults.set(true, forKey: BillReminderSettings.enabledKey)
        defaults.set(false, forKey: BillReminderSettings.showDetailsKey)
        let rent = RecurringBill(title: "Rent", expectedAmountMinorUnits: 120_000, recurrenceRule: .monthly, nextDueDate: soon(10))
        let p = try store(bills: [rent])
        let detailed = BillReminderPlanner.idPrefix + rent.id.uuidString + ".202612090900"
        let shared = BillReminderPlanner.idPrefix + "day.202612090900"
        let fake = FakeNotificationScheduler(status: .allowed, delivered: [detailed, shared, "someone-else"])
        let service = BillReminderService(context: p.context, scheduler: fake, defaults: defaults)
        await service.refresh(now: now).value
        let shown = await fake.shown()
        XCTAssertEqual(shown, [shared, "someone-else"])
    }
}
