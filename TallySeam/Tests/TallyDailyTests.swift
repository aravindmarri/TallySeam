import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 3 (Tally Daily): pure rules for days, activity, review states, the Home card,
/// coverage, the calendar grid, reminders and the backup section. Synthetic data only.
final class TallyDailyTests: XCTestCase {
    private func zone(_ id: String) -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: id)!
        return c
    }
    private lazy var chicago = zone("America/Chicago")
    private lazy var tokyo = zone("Asia/Tokyo")

    private func key(_ y: Int, _ m: Int, _ d: Int) -> DayKey { DayKey(year: y, month: m, day: d)! }
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0, _ s: Int = 0, in cal: Calendar? = nil) -> Date {
        (cal ?? chicago).date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    private func record(_ type: TransactionType, _ amount: Int64, currency: String = "USD", refund: Bool = false,
                        on day: Date? = nil, id: UUID = UUID()) -> TransactionRecord {
        TransactionRecord(id: id, transactionDate: day ?? date(2026, 12, 10), amountMinorUnits: amount, currencyCode: currency,
                          title: "Synthetic", transactionType: type, isRefund: refund)
    }

    private func review(_ day: DayKey, _ declaration: DailyDeclaration, records: [TransactionRecord]) -> DailyReviewRecord {
        DailyReviewRecord(id: UUID(), dayKey: day, status: .reviewed, declaration: declaration, timeZoneIdentifier: "America/Chicago",
                          firstReviewedAt: date(2026, 12, 10), reviewedAt: date(2026, 12, 10), updatedAt: date(2026, 12, 10), revision: 1,
                          activityFingerprint: DailyActivityFingerprint.make(records), reviewedRecordCount: records.count)
    }

    // MARK: Days

    func testDayKeyParsesFormatsAndRejectsImpossibleDates() {
        XCTAssertEqual(DayKey(string: "2026-12-10"), key(2026, 12, 10))
        XCTAssertEqual(key(2026, 1, 5).string, "2026-01-05")
        for bad in ["2026-02-30", "2026-13-01", "26-12-10", "2026-1-05", "2026-12-10T00", "", "abcd-ef-gh", "２０２６-12-10"] {
            XCTAssertNil(DayKey(string: bad), bad)
        }
        XCTAssertNotNil(DayKey(string: "2028-02-29"), "leap day")
        XCTAssertNil(DayKey(string: "2027-02-29"))
    }

    func testDayKeyArithmeticAndOrder() {
        XCTAssertEqual(key(2026, 12, 31).adding(days: 1), key(2027, 1, 1))
        XCTAssertEqual(key(2026, 3, 1).adding(days: -1), key(2026, 2, 28))
        XCTAssertEqual(key(2026, 12, 1).days(to: key(2026, 12, 10)), 9)
        XCTAssertLessThan(key(2026, 9, 30), key(2026, 10, 1))
        XCTAssertEqual(key(2026, 12, 10).weekday, 5, "a Thursday")
        XCTAssertEqual(key(2026, 1, 31).addingMonths(1), key(2026, 2, 1))
    }

    func testDayKeyCodesAsPlainText() throws {
        let data = try JSONEncoder().encode([key(2026, 12, 10)])
        XCTAssertEqual(String(data: data, encoding: .utf8), #"["2026-12-10"]"#)
        XCTAssertThrowsError(try JSONDecoder().decode([DayKey].self, from: Data(#"["2026-02-31"]"#.utf8)))
    }

    func testMidnightBoundaries() {
        let day = key(2026, 12, 10)
        let range = day.range(in: chicago)
        XCTAssertTrue(range.contains(date(2026, 12, 10, 0, 0, 0)))
        XCTAssertTrue(range.contains(date(2026, 12, 10, 23, 59, 59)))
        XCTAssertFalse(range.contains(date(2026, 12, 11, 0, 0, 0)), "midnight belongs to the next day")
        XCTAssertEqual(DayKey(date(2026, 12, 10, 23, 59, 59), calendar: chicago), day)
        XCTAssertEqual(DayKey(date(2026, 12, 11, 0, 0, 0), calendar: chicago), key(2026, 12, 11))
    }

    func testDaylightSavingDaysAre23And25Hours() {
        let spring = key(2026, 3, 8).range(in: chicago)
        let fall = key(2026, 11, 1).range(in: chicago)
        XCTAssertEqual(spring.end.timeIntervalSince(spring.start), 23 * 3600)
        XCTAssertEqual(fall.end.timeIntervalSince(fall.start), 25 * 3600)
        XCTAssertEqual(key(2026, 3, 8).adding(days: 1), key(2026, 3, 9))
    }

    func testTheSameInstantIsADifferentDayInAnotherTimeZone() {
        let instant = date(2026, 12, 10, 20, 0, 0)   // 8 PM in Chicago is 11 AM next day in Tokyo
        XCTAssertEqual(DayKey(instant, calendar: chicago), key(2026, 12, 10))
        XCTAssertEqual(DayKey(instant, calendar: tokyo), key(2026, 12, 11))
    }

    func testAReviewedDayKeepsItsTimeZone() {
        let r = review(key(2026, 12, 10), .allRecorded, records: [])
        let reviewedCalendar = DailyDayCalendar.calendar(for: r, base: tokyo)
        XCTAssertEqual(reviewedCalendar.timeZone.identifier, "America/Chicago")
        XCTAssertEqual(DailyDayCalendar.calendar(for: nil, base: tokyo).timeZone.identifier, "Asia/Tokyo")
        var unknown = r
        unknown.timeZoneIdentifier = "Not/AZone"
        XCTAssertEqual(DailyDayCalendar.calendar(for: unknown, base: tokyo).timeZone.identifier, "Asia/Tokyo")
    }

    func testDayKeysStayGregorianOnOtherDeviceCalendars() {
        var buddhist = Calendar(identifier: .buddhist)
        buddhist.timeZone = chicago.timeZone
        XCTAssertEqual(DayKey(date(2026, 12, 10), calendar: buddhist), key(2026, 12, 10))
    }

    // MARK: Activity

    func testActivitySeparatesIncomeTransfersRefundsAndCurrencies() {
        let records = [
            record(.expense, 1_250), record(.expense, 300, refund: true), record(.income, 50_000),
            record(.transfer, 20_000), record(.expense, 900, currency: "EUR"), record(.adjustment, 77),
            record(.income, 1_000, refund: true),
        ]
        let a = DailyActivity(day: key(2026, 12, 10), records: records)
        XCTAssertEqual(a.recordCount, 7)
        XCTAssertEqual(a.expenseCount, 2)
        XCTAssertEqual(a.refundCount, 1)
        XCTAssertEqual(a.incomeCount, 1)
        XCTAssertEqual(a.reversalCount, 1)
        XCTAssertEqual(a.transferCount, 1)
        XCTAssertEqual(a.adjustmentCount, 1)
        XCTAssertEqual(a.totals.map(\.currencyCode), ["EUR", "USD"], "never added together")
        let usd = a.totals[1]
        XCTAssertEqual(usd.spentMinorUnits, 1_250)
        XCTAssertEqual(usd.netSpentMinorUnits, 950)
        XCTAssertEqual(usd.netIncomeMinorUnits, 49_000)
        XCTAssertEqual(usd.transferMinorUnits, 20_000, "transfers aren't income or spending")
        XCTAssertEqual(a.totals[0].spentMinorUnits, 900)
    }

    func testIncomeOrTransfersAloneIsNotSpending() {
        let a = DailyActivity(day: key(2026, 12, 10), records: [record(.income, 100), record(.transfer, 50)])
        XCTAssertFalse(a.hasSpending)
        XCTAssertFalse(a.isEmpty)
        let refundOnly = DailyActivity(day: key(2026, 12, 10), records: [record(.expense, 100, refund: true)])
        XCTAssertFalse(refundOnly.hasSpending, "a refund isn't spending")
    }

    func testTotalsNeverOverflow() {
        let huge = (0..<3).map { _ in record(.expense, Int64.max / 2) }
        XCTAssertEqual(DailyActivity(day: key(2026, 12, 10), records: huge).totals.first?.spentMinorUnits, .max)
    }

    // MARK: Fingerprint

    func testFingerprintIgnoresMetadataAndOrder() {
        let a = record(.expense, 1_000), b = record(.income, 2_000)
        var edited = a
        edited.notes = "Changed"; edited.title = "Other"; edited.merchant = "Synthetic Cafe"
        edited.categoryId = UUID(); edited.paymentMethodId = UUID(); edited.countedMonth = 202701
        edited.transactionDate = edited.transactionDate.addingTimeInterval(600)
        XCTAssertEqual(DailyActivityFingerprint.make([a, b]), DailyActivityFingerprint.make([b, edited]))
    }

    func testFingerprintNoticesAmountCurrencyTypeRefundAndMembership() {
        let a = record(.expense, 1_000)
        let base = DailyActivityFingerprint.make([a])
        var amount = a; amount.amountMinorUnits = 1_001
        var currency = a; currency.currencyCode = "EUR"
        var type = a; type.transactionType = .income
        var refund = a; refund.isRefund = true
        for changed in [amount, currency, type, refund] {
            XCTAssertNotEqual(DailyActivityFingerprint.make([changed]), base)
        }
        XCTAssertNotEqual(DailyActivityFingerprint.make([a, record(.expense, 5)]), base)
        XCTAssertNotEqual(DailyActivityFingerprint.make([]), base)
        XCTAssertTrue(DailyActivityFingerprint.isWellFormed(base))
        XCTAssertFalse(DailyActivityFingerprint.isWellFormed(base.uppercased()))
        XCTAssertFalse(DailyActivityFingerprint.isWellFormed("abc"))
    }

    // MARK: Rules

    func testAllowedDeclarations() {
        let day = key(2026, 12, 10)
        XCTAssertEqual(DailyReviewRules.allowedDeclarations(for: DailyActivity(day: day, records: [])), [.noActivity])
        XCTAssertEqual(DailyReviewRules.allowedDeclarations(for: DailyActivity(day: day, records: [record(.expense, 1)])), [.allRecorded])
        XCTAssertEqual(DailyReviewRules.allowedDeclarations(for: DailyActivity(day: day, records: [record(.income, 1)])), [.allRecorded, .noSpending])
    }

    func testFutureDaysCantBeReviewed() {
        let tomorrow = DailyActivity(day: key(2026, 12, 11), records: [])
        XCTAssertThrowsError(try DailyReviewRules.validate(.noActivity, activity: tomorrow, today: key(2026, 12, 10))) {
            XCTAssertEqual($0 as? DailyReviewError, .futureDay)
        }
        XCTAssertNil(DailyReviewRules.starting(nil, day: key(2026, 12, 11), timeZone: chicago.timeZone, today: key(2026, 12, 10), now: .now))
    }

    func testDeclarationsMustFitTheRecords() {
        let today = key(2026, 12, 10)
        let spent = DailyActivity(day: today, records: [record(.expense, 1)])
        let empty = DailyActivity(day: today, records: [])
        XCTAssertThrowsError(try DailyReviewRules.validate(.noActivity, activity: spent, today: today)) {
            XCTAssertEqual($0 as? DailyReviewError, .dayHasActivity)
        }
        XCTAssertThrowsError(try DailyReviewRules.validate(.noSpending, activity: spent, today: today)) {
            XCTAssertEqual($0 as? DailyReviewError, .dayHasSpending)
        }
        XCTAssertThrowsError(try DailyReviewRules.validate(.allRecorded, activity: empty, today: today)) {
            XCTAssertEqual($0 as? DailyReviewError, .dayIsEmpty, "an empty day is never read as complete by itself")
        }
        XCTAssertNoThrow(try DailyReviewRules.validate(.noActivity, activity: empty, today: today))
        XCTAssertNoThrow(try DailyReviewRules.validate(.noSpending, activity: DailyActivity(day: today, records: [record(.transfer, 1)]), today: today))
    }

    func testConfirmingAgainKeepsTheSameReviewAndCountsRevisions() throws {
        let day = key(2026, 12, 9)
        let empty = DailyActivity(day: day, records: [])
        let first = try DailyReviewRules.confirming(nil, declaration: .noActivity, activity: empty, timeZone: chicago.timeZone,
                                                    today: key(2026, 12, 10), now: date(2026, 12, 9, 21))
        XCTAssertEqual(first.revision, 1)
        XCTAssertEqual(first.timeZoneIdentifier, "America/Chicago")
        let withRecord = DailyActivity(day: day, records: [record(.expense, 500)])
        let second = try DailyReviewRules.confirming(first, declaration: .allRecorded, activity: withRecord, timeZone: tokyo.timeZone,
                                                     today: key(2026, 12, 10), now: date(2026, 12, 10, 9))
        XCTAssertEqual(second.id, first.id)
        XCTAssertEqual(second.revision, 2)
        XCTAssertEqual(second.firstReviewedAt, first.firstReviewedAt, "the first review time is kept")
        XCTAssertEqual(second.timeZoneIdentifier, "America/Chicago", "a reviewed day keeps its time zone")
        XCTAssertEqual(second.reviewedRecordCount, 1)
        XCTAssertEqual(second.declaration, .allRecorded)
    }

    func testReviewLaterNeverDowngradesAReview() {
        let reviewed = review(key(2026, 12, 10), .allRecorded, records: [])
        XCTAssertNil(DailyReviewRules.starting(reviewed, day: key(2026, 12, 10), timeZone: chicago.timeZone, today: key(2026, 12, 10), now: .now))
        let started = DailyReviewRules.starting(nil, day: key(2026, 12, 10), timeZone: chicago.timeZone, today: key(2026, 12, 10), now: .now)
        XCTAssertEqual(started?.status, .started)
        XCTAssertEqual(started?.revision, 0)
        XCTAssertNil(started?.declaration)
    }

    // MARK: States

    func testStatesAndWhatChanged() {
        let today = key(2026, 12, 10)
        let a = record(.expense, 1_000)
        let reviewed = review(today, .allRecorded, records: [a])
        func state(_ records: [TransactionRecord], _ r: DailyReviewRecord?) -> DailyDayState {
            DailyReviewEvaluator.state(of: DailyActivity(day: today, records: records), review: r, today: today)
        }
        XCTAssertEqual(state([], nil), .notReviewed, "an empty day without a review is just not reviewed")
        XCTAssertEqual(state([a], reviewed), .reviewed(.allRecorded))
        XCTAssertEqual(state([a, record(.expense, 1)], reviewed), .needsAnotherReview(.allRecorded, .added(1)))
        XCTAssertEqual(state([], reviewed), .needsAnotherReview(.allRecorded, .removed(1)))
        var changed = a; changed.amountMinorUnits = 2_000
        XCTAssertEqual(state([changed], reviewed), .needsAnotherReview(.allRecorded, .changed))
        XCTAssertEqual(state([a], review(today, .noActivity, records: [])), .needsAnotherReview(.noActivity, .activityAfterNoActivity(1)))
        let income = record(.income, 10)
        XCTAssertEqual(state([income, a], review(today, .noSpending, records: [income])), .needsAnotherReview(.noSpending, .spendingAfterNoSpending))
        var started = reviewed; started.status = .started
        XCTAssertEqual(state([a], started), .inProgress)
        XCTAssertEqual(DailyReviewEvaluator.state(of: DailyActivity(day: today.adding(days: 1), records: []), review: nil, today: today), .future)
    }

    func testChangeExplanationsAreNeutral() {
        let all: [DailyChange] = [.added(1), .added(3), .removed(1), .removed(2), .changed, .activityAfterNoActivity(1), .spendingAfterNoSpending]
        for c in all {
            XCTAssertFalse(c.explanation.isEmpty)
            XCTAssertFalse(DailyTallyLanguage.containsShame(c.explanation), c.explanation)
        }
        XCTAssertEqual(DailyChange.added(1).explanation, "1 record was added after you reviewed this day.")
    }

    // MARK: Home card

    func testCardStatus() {
        let make = DailyCardStatus.make
        XCTAssertEqual(make(.notReviewed, .notReviewed, false), .notStarted, "new users aren't told about yesterday")
        XCTAssertEqual(make(.notReviewed, .notReviewed, true), .previousDayNotReviewed)
        XCTAssertEqual(make(.notReviewed, .reviewed(.allRecorded), true), .notStarted)
        XCTAssertEqual(make(.inProgress, .notReviewed, true), .inProgress)
        XCTAssertEqual(make(.reviewed(.allRecorded), .notReviewed, true), .reviewed)
        XCTAssertEqual(make(.reviewed(.noSpending), .notReviewed, true), .reviewed)
        XCTAssertEqual(make(.reviewed(.noActivity), .notReviewed, true), .noActivityDeclared)
        XCTAssertEqual(make(.needsAnotherReview(.allRecorded, .changed), .reviewed(.allRecorded), true), .needsAnotherReview)
    }

    func testCardWordingIsCalmAndNeverClaimsBankVerification() {
        let statuses: [DailyCardStatus] = [.notStarted, .inProgress, .reviewed, .noActivityDeclared, .needsAnotherReview, .previousDayNotReviewed]
        for s in statuses {
            let text = s.title + " " + s.message
            XCTAssertFalse(DailyTallyLanguage.containsShame(text), text)
            XCTAssertFalse(text.lowercased().contains("verified"), text)
            XCTAssertFalse(text.lowercased().contains("streak"), text)
            XCTAssertFalse(s.systemImage.isEmpty)
        }
        for m in DailyTallyWording.closingMessages { XCTAssertFalse(DailyTallyLanguage.containsShame(m)) }
    }

    // MARK: Coverage and rings

    func testCoverageCountsDaysNotMoney() {
        let states: [DailyDayState] = [.reviewed(.allRecorded), .reviewed(.noActivity), .reviewed(.noSpending), .notReviewed, .inProgress,
                                       .needsAnotherReview(.allRecorded, .changed), .future, .future]
        let c = DailyReviewCoverage(states: states)
        XCTAssertEqual(c.eligibleDays, 6)
        XCTAssertEqual(c.reviewedDays, 3)
        XCTAssertEqual(c.noActivityDays, 1)
        XCTAssertEqual(c.noSpendingDays, 1)
        XCTAssertEqual(c.needsAnotherReviewDays, 1)
        XCTAssertEqual(c.awareDays, 5)
        XCTAssertEqual(c.measure, .measured(numerator: 3, denominator: 6))
        XCTAssertEqual(DailyReviewCoverage(states: [.future]).measure.percent, nil)
    }

    func testRingSignalsDontDependOnSpending() {
        let c = DailyReviewCoverage(states: [.reviewed(.allRecorded), .notReviewed])
        let lines = [
            ConfidenceStatementLine(id: UUID(), statementId: UUID(), transactionDate: .now, status: .matched, matchedTransactionId: UUID(), isPending: false),
            ConfidenceStatementLine(id: UUID(), statementId: UUID(), transactionDate: .now, status: .unmatched, matchedTransactionId: nil, isPending: false),
        ]
        let s = DailyRingSignals(coverage: c, weekStatementLines: lines)
        XCTAssertEqual(s.dailyRecordReview, .init(numerator: 1, denominator: 2))
        XCTAssertEqual(s.dailyAwareness, .init(numerator: 1, denominator: 2))
        XCTAssertEqual(s.weeklyStatementReconciliation, .init(numerator: 1, denominator: 2))
        XCTAssertNil(DailyRingSignals(coverage: c, weekStatementLines: []).weeklyStatementReconciliation)
    }

    // MARK: Calendar grid

    func testLastSevenDaysEndToday() {
        let days = DailyCalendarGrid.lastSevenDays(endingOn: key(2026, 12, 3))
        XCTAssertEqual(days.first, key(2026, 11, 27))
        XCTAssertEqual(days.last, key(2026, 12, 3))
        XCTAssertEqual(days.count, 7)
    }

    func testMonthGrid() {
        // December 2026 starts on a Tuesday.
        let sunday = DailyCalendarGrid.month(containing: key(2026, 12, 15), firstWeekday: 1)
        XCTAssertEqual(sunday.first?.prefix(2).allSatisfy { $0 == nil }, true)
        XCTAssertEqual(sunday.first?[2], key(2026, 12, 1))
        XCTAssertEqual(sunday.flatMap { $0 }.compactMap { $0 }.count, 31)
        XCTAssertTrue(sunday.allSatisfy { $0.count == 7 })
        let monday = DailyCalendarGrid.month(containing: key(2026, 12, 15), firstWeekday: 2)
        XCTAssertEqual(monday.first?[1], key(2026, 12, 1))
        XCTAssertEqual(DailyCalendarGrid.month(containing: key(2028, 2, 10), firstWeekday: 1).flatMap { $0 }.compactMap { $0 }.count, 29)
    }

    // MARK: Reminders

    private func settings(enabled: Bool = true, minute: Int = DailyReminderSettings.defaultMinuteOfDay, weekdays: Set<Int> = DailyReminderSettings.allWeekdays,
                          paused: DayKey? = nil) -> DailyReminderSettings {
        DailyReminderSettings(isEnabled: enabled, minuteOfDay: minute, weekdays: weekdays, pausedThrough: paused)
    }

    func testRemindersAreOffByDefaultAndAt830PM() {
        let defaults = UserDefaults(suiteName: "TallyDailyTests-\(UUID().uuidString)")!
        let loaded = DailyReminderSettings.load(defaults)
        XCTAssertFalse(loaded.isEnabled)
        XCTAssertEqual(loaded.minuteOfDay, 20 * 60 + 30)
        XCTAssertEqual(loaded.weekdays, Set(1...7))
        XCTAssertTrue(DailyReminderPlanner.plan(settings: loaded, reviewedDays: [], now: date(2026, 12, 10, 9), calendar: chicago).isEmpty)
    }

    func testSettingsRoundTripAndIgnoreBadValues() {
        let defaults = UserDefaults(suiteName: "TallyDailyTests-\(UUID().uuidString)")!
        settings(minute: 7 * 60, weekdays: [2, 4], paused: key(2026, 12, 20)).save(defaults)
        XCTAssertEqual(DailyReminderSettings.load(defaults), settings(minute: 7 * 60, weekdays: [2, 4], paused: key(2026, 12, 20)))
        defaults.set(99_999, forKey: DailyReminderSettings.minuteOfDayKey)
        defaults.set("0,3,9,x", forKey: DailyReminderSettings.weekdaysKey)
        defaults.set("not a day", forKey: DailyReminderSettings.pausedUntilKey)
        let s = DailyReminderSettings.load(defaults)
        XCTAssertEqual(s.minuteOfDay, DailyReminderSettings.defaultMinuteOfDay)
        XCTAssertEqual(s.weekdays, [3])
        XCTAssertNil(s.pausedThrough)
        XCTAssertEqual(DailyReminderSettings.decodeWeekdays(""), [], "no days chosen means no reminders, not every day")
    }

    func testPlanSkipsReviewedDaysPastTimesAndUnchosenWeekdays() {
        let now = date(2026, 12, 10, 21)   // Thursday, after 8:30 PM
        let plan = DailyReminderPlanner.plan(settings: settings(), reviewedDays: [key(2026, 12, 12)], now: now, calendar: chicago)
        XCTAssertEqual(plan.map(\.id), ["11", "13", "14", "15", "16"].map { "daily-tally.2026-12-\($0)" })
        XCTAssertTrue(plan.allSatisfy { $0.fireDate > now })
        XCTAssertEqual(chicago.dateComponents([.hour, .minute], from: plan[0].fireDate), DateComponents(hour: 20, minute: 30))

        let weekdaysOnly = DailyReminderPlanner.plan(settings: settings(weekdays: [2, 3, 4, 5, 6]), reviewedDays: [], now: date(2026, 12, 10, 9), calendar: chicago)
        XCTAssertTrue(weekdaysOnly.allSatisfy { ![1, 7].contains(DayKey($0.fireDate, calendar: chicago).weekday) })
        XCTAssertEqual(weekdaysOnly.count, 5)
        XCTAssertTrue(DailyReminderPlanner.plan(settings: settings(weekdays: []), reviewedDays: [], now: now, calendar: chicago).isEmpty)
    }

    func testPausedRemindersResumeAfterThePause() {
        let plan = DailyReminderPlanner.plan(settings: settings(paused: key(2026, 12, 13)), reviewedDays: [], now: date(2026, 12, 10, 9), calendar: chicago)
        XCTAssertEqual(plan.first?.id, "daily-tally.2026-12-14")
    }

    func testOneReminderPerDayAndStableIds() {
        let now = date(2026, 12, 10, 9)
        let a = DailyReminderPlanner.plan(settings: settings(), reviewedDays: [], now: now, calendar: chicago)
        let b = DailyReminderPlanner.plan(settings: settings(), reviewedDays: [], now: now, calendar: chicago)
        XCTAssertEqual(a, b)
        XCTAssertEqual(Set(a.map(\.id)).count, a.count)
        XCTAssertLessThanOrEqual(a.count, DailyReminderPlanner.maxPending)
        XCTAssertLessThanOrEqual(DailyReminderPlanner.maxPending + BillReminderPlanner.maxPending, 64, "both fit under the iOS limit")
    }

    func testRemindersFollowDaylightSavingAndLocalTime() {
        // A 2:30 AM reminder on the day clocks go forward (2:00 → 3:00) still fires once, at the next valid time.
        let plan = DailyReminderPlanner.plan(settings: settings(minute: 2 * 60 + 30), reviewedDays: [], now: date(2026, 3, 7, 12), calendar: chicago)
        let dstDay = plan.first { $0.id == "daily-tally.2026-03-08" }
        XCTAssertNotNil(dstDay)
        XCTAssertEqual(DayKey(dstDay!.fireDate, calendar: chicago), key(2026, 3, 8))
        // After the clocks change, 8:30 PM is still 8:30 PM local time.
        let after = DailyReminderPlanner.plan(settings: settings(), reviewedDays: [], now: date(2026, 3, 7, 12), calendar: chicago)
        for r in after { XCTAssertEqual(chicago.dateComponents([.hour, .minute], from: r.fireDate), DateComponents(hour: 20, minute: 30)) }
        // In another time zone the plan uses that zone's evening.
        let tokyoPlan = DailyReminderPlanner.plan(settings: settings(), reviewedDays: [], now: date(2026, 12, 10, 9, in: tokyo), calendar: tokyo)
        XCTAssertEqual(tokyo.dateComponents([.hour, .minute], from: tokyoPlan[0].fireDate), DateComponents(hour: 20, minute: 30))
    }

    func testReminderTextIsPrivate() {
        let plan = DailyReminderPlanner.plan(settings: settings(), reviewedDays: [], now: date(2026, 12, 10, 9), calendar: chicago)
        let texts = plan.flatMap { [$0.title, $0.body] } + DailyReminderPlanner.titles + DailyReminderPlanner.bodies
        for t in texts {
            XCTAssertNil(t.rangeOfCharacter(from: .decimalDigits), "no amounts: \(t)")
            XCTAssertNil(t.rangeOfCharacter(from: CharacterSet(charactersIn: "$€£¥₹")), t)
            XCTAssertFalse(DailyTallyLanguage.containsShame(t), t)
        }
    }

    func testStaleDeliveredOnlyTouchesDailyReminders() {
        let delivered = ["daily-tally.2026-12-10", "daily-tally.2026-12-09", "bill-reminder.day.202612100900", "other.app"]
        XCTAssertEqual(DailyReminderPlanner.staleDelivered(delivered, settings: settings(), reviewedDays: [key(2026, 12, 10)]),
                       ["daily-tally.2026-12-10"])
        XCTAssertEqual(Set(DailyReminderPlanner.staleDelivered(delivered, settings: settings(enabled: false), reviewedDays: [])),
                       ["daily-tally.2026-12-10", "daily-tally.2026-12-09"])
    }

    // MARK: Backup section

    private func backup(_ reviews: [DailyReviewRecord]) -> BackupDailyReviewData { BackupDailyReviewData(reviews: reviews) }

    func testBackupSectionValidation() {
        let exported = date(2026, 12, 10)
        let ok = review(key(2026, 12, 9), .allRecorded, records: [record(.expense, 1)])
        XCTAssertNoThrow(try backup([ok]).validate(exportedAt: exported))

        var sameDay = ok; sameDay.id = UUID()
        var future = ok; future.dayKey = key(2027, 1, 1)
        var badFingerprint = ok; badFingerprint.activityFingerprint = "zz"
        var negative = ok; negative.revision = -1
        var startedWithDeclaration = ok; startedWithDeclaration.status = .started
        var reviewedWithoutDeclaration = ok; reviewedWithoutDeclaration.declaration = nil
        var ancient = ok; ancient.dayKey = key(1999, 12, 31)
        for bad in [[ok, sameDay], [ok, ok], [future], [badFingerprint], [negative], [startedWithDeclaration], [reviewedWithoutDeclaration], [ancient]] {
            XCTAssertThrowsError(try backup(bad).validate(exportedAt: exported)) { XCTAssertEqual($0 as? BackupError, .invalidContents) }
        }
    }

    // MARK: Accessibility and wording

    func testEveryStateHasADistinctSpokenTitle() {
        let states: [DailyDayState] = [.future, .notReviewed, .inProgress, .reviewed(.allRecorded), .reviewed(.noSpending), .reviewed(.noActivity),
                                       .needsAnotherReview(.allRecorded, .changed)]
        XCTAssertEqual(Set(states.map(\.title)).count, states.count)
        for s in states { XCTAssertFalse(DailyTallyLanguage.containsShame(s.title)) }
    }

    func testDeclarationAndErrorTextNeverClaimVerification() {
        for d in DailyDeclaration.allCases { XCTAssertFalse(d.title.lowercased().contains("verif")) }
        for e in [DailyReviewError.futureDay, .dayHasActivity, .dayHasSpending, .dayIsEmpty] { XCTAssertNotNil(e.errorDescription) }
    }

    func testCompactTotalsTextKeepsCurrenciesApart() {
        var t = DailyCurrencyTotals(currencyCode: "USD")
        t.spentMinorUnits = 1_250; t.incomeMinorUnits = 0; t.transferMinorUnits = 500
        let text = DailyTotalsText.compact(t)
        XCTAssertTrue(text.contains("Spent"))
        XCTAssertTrue(text.contains("Moved"))
        XCTAssertFalse(text.contains("Income"))
        XCTAssertEqual(DailyTotalsText.compact(DailyCurrencyTotals(currencyCode: "JPY")), "")
    }
}

/// Words Tally Daily never uses about the user's days.
enum DailyTallyLanguage {
    static let shameWords = ["missed", "failed", "failure", "broke", "lost your", "don't break", "shame", "behind", "lazy", "bad day", "overspent"]

    static func containsShame(_ text: String) -> Bool {
        let lower = text.lowercased()
        return shameWords.contains { lower.contains($0) }
    }
}
