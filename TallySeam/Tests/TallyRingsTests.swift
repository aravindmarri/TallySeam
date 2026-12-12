import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 4 (Tally Rings): the pure ring rules. Weeks, first use, future days, goals versus
/// coverage, statement reconciliation status, balance check-ins, bounds, milestones, the
/// privacy-safe summary and wording. Synthetic data only.
final class TallyRingsTests: XCTestCase {
    private func key(_ y: Int, _ m: Int, _ d: Int) -> DayKey { DayKey(year: y, month: m, day: d)! }
    private let thursday = DayKey(year: 2026, month: 12, day: 10)!   // weeks start Sunday Dec 6 (or Monday Dec 7)

    private func input(today: DayKey? = nil, firstWeekday: Int = 1, goal: Int? = nil, start: DayKey? = nil,
                       states: [DayKey: DailyDayState] = [:], statements: [RingStatementInput] = [],
                       checkIns: [RingCheckInInput] = [], currency: String = "USD") -> TallyRingsInput {
        TallyRingsInput(today: today ?? thursday, firstWeekday: firstWeekday, weeklyGoal: goal, trackingStart: start,
                        weekStates: states, statements: statements, checkIns: checkIns, preferredCurrency: currency)
    }

    private func reviewed(_ days: [DayKey], _ d: DailyDeclaration = .allRecorded) -> [DayKey: DailyDayState] {
        Dictionary(uniqueKeysWithValues: days.map { ($0, DailyDayState.reviewed(d)) })
    }

    private func statement(lines: Int = 3, open: Int = 0, confirmed: Int = 3, skipped: Int = 0, missing: Int = 0,
                           verdict: BalanceVerdict = .verified, balances: Bool = true, unread: Int = 0,
                           day: DayKey? = nil) -> RingStatementInput {
        RingStatementInput(id: UUID(), displayName: "Synthetic Bank", balanceDay: day ?? key(2026, 11, 30), lineCount: lines,
                           openLineCount: open, confirmedLineCount: confirmed, skippedLineCount: skipped,
                           missingTransactionCount: missing, balanceVerdict: verdict, hasOpeningAndClosingBalance: balances,
                           unreadLineCount: unread)
    }

    // MARK: Weeks

    func testWeekBoundariesFollowTheFirstWeekday() {
        let sunday = TallyRingsService.week(containing: thursday, firstWeekday: 1)
        XCTAssertEqual(sunday.start, key(2026, 12, 6))
        XCTAssertEqual(sunday.end, key(2026, 12, 12))
        let monday = TallyRingsService.week(containing: thursday, firstWeekday: 2)
        XCTAssertEqual(monday.start, key(2026, 12, 7))
        XCTAssertEqual(TallyRingsService.week(containing: key(2026, 12, 6), firstWeekday: 2).start, key(2026, 11, 30), "Sunday belongs to the Monday week before")
    }

    func testWeekAcrossMonthAndYearBoundaries() {
        let w = TallyRingsService.week(containing: key(2026, 12, 31), firstWeekday: 1)
        XCTAssertEqual(w.start, key(2026, 12, 27))
        XCTAssertEqual(w.end, key(2027, 1, 2))
        let ring = TallyRingsService.dailyReview(input(today: key(2027, 1, 1), start: key(2026, 12, 1),
                                                        states: reviewed([key(2026, 12, 27), key(2026, 12, 31), key(2027, 1, 1)])))
        XCTAssertEqual(ring.completed, 3)
        XCTAssertEqual(ring.total, 6, "Sunday Dec 27 through Friday Jan 1")
    }

    // MARK: Daily Review ring

    func testNoReviewsYetIsAwaitingNotZero() {
        let ring = TallyRingsService.dailyReview(input())
        XCTAssertEqual(ring.availability, .awaiting("Review a day to start this ring."))
        XCTAssertEqual(ring.total, 0)
        XCTAssertNil(ring.coverageFraction)
        XCTAssertNil(ring.ringFraction)
        XCTAssertFalse(ring.isComplete, "a zero denominator never makes a complete ring")
        XCTAssertEqual(ring.recommendation?.action, .reviewDay(thursday))
    }

    func testFutureDaysAreNotMissed() {
        // Sunday–Thursday elapsed; Friday and Saturday are still to come.
        let days = [key(2026, 12, 6), key(2026, 12, 7), key(2026, 12, 8), key(2026, 12, 9), thursday]
        let ring = TallyRingsService.dailyReview(input(start: key(2026, 11, 1), states: reviewed(days)))
        XCTAssertEqual(ring.completed, 5)
        XCTAssertEqual(ring.total, 5)
        XCTAssertEqual(ring.summary, "5 of 5 days so far")
        XCTAssertTrue(ring.isComplete)
        XCTAssertNil(ring.recommendation)
    }

    func testDaysBeforeFirstUseAreNotMissed() {
        let ring = TallyRingsService.dailyReview(input(start: key(2026, 12, 9), states: reviewed([key(2026, 12, 9)])))
        XCTAssertEqual(ring.total, 2, "Wednesday and Thursday only")
        XCTAssertEqual(ring.completed, 1)
        XCTAssertEqual(ring.recommendation?.action, .reviewDay(thursday))
        XCTAssertTrue(ring.evidence.contains { $0.label == "Counting from" })
    }

    func testAFutureTrackingStartIsClampedToToday() {
        let ring = TallyRingsService.dailyReview(input(start: key(2026, 12, 12)))
        XCTAssertEqual(ring.total, 1)
    }

    func testAllThreeDeclarationsCountAndReopenedDaysDont() {
        let states: [DayKey: DailyDayState] = [
            key(2026, 12, 6): .reviewed(.noActivity), key(2026, 12, 7): .reviewed(.noSpending), key(2026, 12, 8): .reviewed(.allRecorded),
            key(2026, 12, 9): .needsAnotherReview(.allRecorded, .added(1)), thursday: .inProgress,
        ]
        let ring = TallyRingsService.dailyReview(input(start: key(2026, 12, 1), states: states))
        XCTAssertEqual(ring.completed, 3)
        XCTAssertEqual(ring.total, 5)
        XCTAssertEqual(ring.reopenedReason, "1 record was added after you reviewed this day.")
        XCTAssertEqual(ring.recommendation?.action, .reviewDay(key(2026, 12, 9)))
        XCTAssertTrue(ring.evidence.contains { $0.label == "Changed after review" && $0.value == "1" })
        XCTAssertTrue(ring.evidence.contains { $0.label == "Started, not finished" })
    }

    func testGoalIsSeparateFromCoverage() {
        // Saturday: 5 of 7 days reviewed, goal 5.
        let saturday = key(2026, 12, 12)
        let days = [key(2026, 12, 6), key(2026, 12, 7), key(2026, 12, 9), thursday, saturday]
        let ring = TallyRingsService.dailyReview(input(today: saturday, goal: 5, start: key(2026, 11, 1), states: reviewed(days)))
        XCTAssertEqual(ring.summary, "5 of 7 days reviewed", "coverage stays exact")
        XCTAssertEqual(ring.coverageFraction!, 5.0 / 7.0, accuracy: 0.0001)
        XCTAssertEqual(ring.ringFraction, 1)
        XCTAssertEqual(ring.goal?.achieved, true)
        XCTAssertTrue(ring.isComplete)
        XCTAssertFalse(ring.summary.contains("week reviewed"))
        XCTAssertEqual(ring.recommendation?.action, .reviewDay(key(2026, 12, 11)), "unreviewed days can still be reviewed")
    }

    func testGoalProgressMidWeek() {
        let ring = TallyRingsService.dailyReview(input(goal: 5, start: key(2026, 11, 1), states: reviewed([key(2026, 12, 7), key(2026, 12, 8)])))
        let g = try! XCTUnwrap(ring.goal)
        XCTAssertEqual(g.effectiveTarget, 5)
        XCTAssertEqual(g.remainingNeeded, 3)
        XCTAssertEqual(g.remainingDays, 3, "today, Friday and Saturday")
        XCTAssertTrue(g.canStillBeMet)
        XCTAssertEqual(ring.ringFraction!, 0.4, accuracy: 0.0001)
        XCTAssertFalse(ring.isComplete)
    }

    func testGoalOutOfReachIsStatedCalmly() {
        let saturday = key(2026, 12, 12)
        let ring = TallyRingsService.dailyReview(input(today: saturday, goal: 7, start: key(2026, 11, 1), states: reviewed([key(2026, 12, 6)])))
        XCTAssertEqual(ring.goal?.canStillBeMet, false)
        XCTAssertTrue(ring.evidence.contains { $0.label == "Goal" && $0.value == "Not this week" })
        for e in ring.evidence { XCTAssertFalse(DailyTallyLanguage.containsShame(e.value)) }
    }

    func testFirstWeekGoalIsScaledToTrackedDays() {
        // Started Thursday: Thursday–Saturday is three days, so a goal of 5 becomes 3 this week.
        let ring = TallyRingsService.dailyReview(input(goal: 5, start: thursday, states: reviewed([thursday])))
        XCTAssertEqual(ring.goal?.effectiveTarget, 3)
        XCTAssertEqual(ring.goal?.target, 5)
        XCTAssertTrue(ring.evidence.contains { $0.value.contains("first week") })
    }

    func testWithoutAGoalTheRingIsCoverage() {
        let ring = TallyRingsService.dailyReview(input(start: key(2026, 11, 1), states: reviewed([key(2026, 12, 6), key(2026, 12, 7)])))
        XCTAssertNil(ring.goal)
        XCTAssertEqual(ring.ringFraction!, 2.0 / 5.0, accuracy: 0.0001)
        XCTAssertEqual(ring.summary, "2 of 5 days so far")
    }

    // MARK: Statements

    func testReconciliationStatusFollowsTheDomainRules() {
        XCTAssertEqual(TallyRingsService.status(of: statement()), .reconciled)
        XCTAssertEqual(TallyRingsService.status(of: statement(open: 2, confirmed: 1)), .linesOpen(2))
        XCTAssertEqual(TallyRingsService.status(of: statement(confirmed: 0, skipped: 3)), .nothingConfirmed, "every line skipped isn't reconciled")
        XCTAssertEqual(TallyRingsService.status(of: statement(missing: 1)), .missingTransactions(1))
        XCTAssertEqual(TallyRingsService.status(of: statement(verdict: .differences)), .balanceDifferences)
        if case .balanceNotProven(let why) = TallyRingsService.status(of: statement(verdict: .notEnoughInformation, balances: false)) {
            XCTAssertTrue(why.contains("opening"))
        } else { XCTFail("missing balances must not be reconciled") }
        if case .balanceNotProven(let why) = TallyRingsService.status(of: statement(verdict: .notEnoughInformation, unread: 2)) {
            XCTAssertTrue(why.contains("incomplete"))
        } else { XCTFail("unread lines must not be reconciled") }
        XCTAssertEqual(TallyRingsService.status(of: statement(lines: 0, confirmed: 0)), .reconciled, "a statement with no activity that balances")
        XCTAssertEqual(TallyRingsService.status(of: statement(open: 0, confirmed: 3, verdict: .notEnoughInformation)),
                       .balanceNotProven("The balance can't be proven from what was read."), "reviewing every line isn't enough")
    }

    func testNoStatementsIsNotApplicable() {
        let ring = TallyRingsService.statements(input(), config: TallyRingsConfig())
        XCTAssertEqual(ring.availability, .notApplicable("Not applicable — no statements imported."))
        XCTAssertNil(ring.ringFraction)
        XCTAssertNil(ring.recommendation, "manual-only users aren't pushed to import")
    }

    func testOnlyOldStatementsIsNotApplicable() {
        let ring = TallyRingsService.statements(input(statements: [statement(day: key(2026, 6, 1))]), config: TallyRingsConfig())
        XCTAssertEqual(ring.availability, .notApplicable("No statements from the last 90 days."))
        XCTAssertEqual(ring.recommendation?.action, .importStatement)
    }

    func testPartiallyReconciledStatements() {
        let open = statement(open: 1, confirmed: 2)
        let ring = TallyRingsService.statements(input(statements: [statement(), statement(), open]), config: TallyRingsConfig())
        XCTAssertEqual(ring.completed, 2)
        XCTAssertEqual(ring.total, 3)
        XCTAssertEqual(ring.summary, "2 of 3 reconciled")
        XCTAssertEqual(ring.recommendation?.action, .openStatement(open.id))
        XCTAssertTrue(ring.evidence.contains { $0.label == "Lines reviewed" && $0.value == "8 of 9" })
        XCTAssertTrue(ring.evidence.contains { $0.label == "Balance proven" && $0.value == "3 of 3" })
    }

    func testRecommendationPriorityAndOverview() {
        let broken = statement(missing: 1), diff = statement(verdict: .differences)
        let ring = TallyRingsService.statements(input(statements: [diff, broken]), config: TallyRingsConfig())
        XCTAssertEqual(ring.recommendation?.action, .openStatement(broken.id), "deleted matches first")
        let many = TallyRingsService.statements(input(statements: [statement(open: 1), statement(open: 2)]), config: TallyRingsConfig())
        XCTAssertEqual(many.recommendation?.action, .reconciliationOverview)
        XCTAssertEqual(many.recommendation?.title, "Review 3 statement lines")
    }

    // MARK: Balance check-in

    private func checkIn(_ month: Int, _ currency: String = "USD") -> RingCheckInInput {
        RingCheckInInput(month: month, currencyCode: currency, recordedAt: Date(timeIntervalSince1970: 1_790_000_000))
    }

    func testNoCheckInsIsAwaiting() {
        let ring = TallyRingsService.balance(input(), config: TallyRingsConfig())
        XCTAssertEqual(ring.availability, .awaiting("No balance check-ins yet."))
        XCTAssertEqual(ring.recommendation?.action, .recordBalanceCheckIn)
        XCTAssertNil(ring.ringFraction)
    }

    func testThisMonthsCheckInCompletesTheRing() {
        let ring = TallyRingsService.balance(input(checkIns: [checkIn(202611), checkIn(202612)]), config: TallyRingsConfig())
        XCTAssertEqual(ring.completed, 1)
        XCTAssertEqual(ring.total, 1)
        XCTAssertTrue(ring.isComplete)
        XCTAssertEqual(ring.summary, "Done this month")
        XCTAssertEqual(ring.period.start, key(2026, 12, 1))
        XCTAssertEqual(ring.period.end, key(2026, 12, 31))
    }

    func testLastMonthsCheckInIsStaleButShown() {
        let ring = TallyRingsService.balance(input(checkIns: [checkIn(202611)]), config: TallyRingsConfig())
        XCTAssertEqual(ring.completed, 0)
        XCTAssertEqual(ring.summary, "Due this month")
        XCTAssertTrue(ring.evidence.contains { $0.value == "Last: November 2026" })
        XCTAssertTrue(ring.evidence.contains { $0.label == "Source" && $0.value.contains("Monthly check-in") })
        XCTAssertEqual(ring.recommendation?.action, .recordBalanceCheckIn)
    }

    func testMultipleCurrenciesAreCountedSeparately() {
        let ring = TallyRingsService.balance(input(checkIns: [checkIn(202612), checkIn(202610, "EUR"), checkIn(202605, "JPY")]),
                                             config: TallyRingsConfig())
        XCTAssertEqual(ring.total, 2, "USD and EUR (checked in within three months); JPY is too old to expect")
        XCTAssertEqual(ring.completed, 1)
        XCTAssertEqual(ring.summary, "1 of 2 currencies")
    }

    func testCheckInRingAcrossTheYearBoundary() {
        let ring = TallyRingsService.balance(input(today: key(2027, 1, 3), checkIns: [checkIn(202612)]), config: TallyRingsConfig())
        XCTAssertEqual(ring.completed, 0)
        XCTAssertEqual(ring.period.start, key(2027, 1, 1))
        XCTAssertEqual(TallyRingsService.monthKey(key(2027, 1, 3)), 202701)
    }

    func testBalanceRingNeverClaimsAccountBalances() {
        let ring = TallyRingsService.balance(input(checkIns: [checkIn(202612)]), config: TallyRingsConfig())
        XCTAssertTrue(ring.explanation.contains("doesn't store balances per account"))
        XCTAssertFalse(ring.explanation.lowercased().contains("current bank balance"))
    }

    // MARK: Snapshot

    func testEmptyDatabaseHasNoMeasuredRing() {
        let s = TallyRingsService.snapshot(input())
        XCTAssertEqual(s.rings.map(\.kind), TallyRingKind.allCases)
        XCTAssertTrue(s.rings.allSatisfy { !$0.availability.isMeasured && !$0.isComplete && $0.ringFraction == nil })
    }

    func testProgressStaysInBounds() {
        var rng = SeededRingGenerator(seed: 42)
        for _ in 0..<300 {
            let today = key(2026, 12, 6).adding(days: Int(rng.next() % 7))
            var states: [DayKey: DailyDayState] = [:]
            let all: [DailyDayState] = [.notReviewed, .inProgress, .reviewed(.allRecorded), .reviewed(.noActivity), .needsAnotherReview(.allRecorded, .changed)]
            for i in 0..<7 { states[key(2026, 12, 6).adding(days: i)] = all[Int(rng.next() % UInt64(all.count))] }
            let statements = (0..<Int(rng.next() % 4)).map { _ in
                statement(lines: Int(rng.next() % 5), open: Int(rng.next() % 2), confirmed: Int(rng.next() % 3), missing: Int(rng.next() % 2),
                          verdict: [.verified, .differences, .notEnoughInformation][Int(rng.next() % 3)])
            }
            let goal: Int? = rng.next() % 2 == 0 ? nil : Int(rng.next() % 7) + 1
            let s = TallyRingsService.snapshot(input(today: today, goal: goal, start: key(2026, 12, 6).adding(days: Int(rng.next() % 7)),
                                                     states: states, statements: statements, checkIns: rng.next() % 2 == 0 ? [checkIn(202612)] : []))
            for r in s.rings {
                XCTAssertGreaterThanOrEqual(r.completed, 0)
                XCTAssertLessThanOrEqual(r.completed, max(r.total, 0))
                if let f = r.ringFraction { XCTAssertTrue((0...1).contains(f)) }
                if let f = r.coverageFraction { XCTAssertTrue((0...1).contains(f)) }
                if r.total == 0 { XCTAssertFalse(r.isComplete) }
            }
        }
    }

    func testMilestonesOnlyOnTransitionsWithinADay() {
        let incomplete = TallyRingsService.snapshot(input(start: key(2026, 12, 6), states: reviewed([key(2026, 12, 6)])))
        let complete = TallyRingsService.snapshot(input(start: key(2026, 12, 10), states: reviewed([thursday])))
        XCTAssertEqual(TallyRingsService.newlyCompleted(from: incomplete, to: complete), [.dailyReview])
        XCTAssertEqual(TallyRingsService.newlyCompleted(from: complete, to: complete), [], "a redraw never repeats it")
        XCTAssertEqual(TallyRingsService.newlyCompleted(from: complete, to: incomplete), [], "reopening takes nothing away and isn't a milestone")
        XCTAssertEqual(TallyRingsService.newlyCompleted(from: nil, to: complete), [], "not on first load")
        let tomorrow = TallyRingsService.snapshot(input(today: key(2026, 12, 11), start: key(2026, 12, 11), states: reviewed([key(2026, 12, 11)])))
        XCTAssertEqual(TallyRingsService.newlyCompleted(from: incomplete, to: tomorrow), [])
    }

    func testPrivacySafeSummaryHoldsCountsOnly() throws {
        let s = TallyRingsService.snapshot(input(start: key(2026, 12, 6), states: reviewed([thursday]), statements: [statement()], checkIns: [checkIn(202612)]))
        let json = String(data: try JSONEncoder().encode(s.privacySafeSummary), encoding: .utf8)!
        XCTAssertFalse(json.contains("Synthetic"), "no account names")
        XCTAssertFalse(json.contains("USD"), "no currencies or amounts")
        let decoded = try JSONDecoder().decode(TallyRingSummary.self, from: Data(json.utf8))
        XCTAssertEqual(decoded.rings.count, 3)
        XCTAssertEqual(decoded.rings.first?.completed, 1)
        let empty = TallyRingsService.snapshot(input()).privacySafeSummary
        XCTAssertTrue(empty.rings.allSatisfy { $0.completed == nil && $0.total == nil })
    }

    // MARK: Wording and accessibility

    func testWordingIsCalmAndHonest() {
        let s = TallyRingsService.snapshot(input(start: key(2026, 12, 1), states: [key(2026, 12, 9): .needsAnotherReview(.allRecorded, .changed)],
                                                 statements: [statement(open: 1)], checkIns: [checkIn(202611)]))
        var texts = TallyRingKind.allCases.flatMap { [$0.title, $0.completionMessage] }
        for r in s.rings {
            texts += [r.summary, r.explanation] + r.evidence.map(\.value)
            texts += [r.recommendation?.title, r.recommendation?.detail, r.availability.reason].compactMap { $0 }
        }
        for t in texts {
            XCTAssertFalse(DailyTallyLanguage.containsShame(t), t)
            XCTAssertFalse(t.lowercased().contains("credit score"), t)
            XCTAssertFalse(t.lowercased().contains("streak"), t)
            XCTAssertFalse(t.lowercased().contains("guarantee"), t)
        }
    }

    func testAccessibilityValuesDescribeProgressWithoutColour() {
        let s = TallyRingsService.snapshot(input(goal: 3, start: key(2026, 12, 6), states: reviewed([key(2026, 12, 6), key(2026, 12, 7), key(2026, 12, 8)])))
        let daily = s.ring(.dailyReview)!
        XCTAssertTrue(daily.accessibilityValue.contains("3 of 5"))
        XCTAssertTrue(daily.accessibilityValue.contains("goal of 3 days reached"))
        XCTAssertTrue(daily.accessibilityValue.contains("Complete"))
        XCTAssertEqual(s.ring(.statementReconciliation)?.accessibilityValue, "Not applicable — no statements imported.")
        for r in s.rings {
            for colour in ["teal", "purple", "lavender", "gold", "green", "red"] { XCTAssertFalse(r.accessibilityValue.lowercased().contains(colour)) }
        }
        XCTAssertEqual(Set(TallyRingKind.allCases.map(\.systemImage)).count, 3, "each ring has its own icon")
    }

    // MARK: Preferences

    func testWeeklyGoalPreference() {
        let defaults = UserDefaults(suiteName: "TallyRingsTests-\(UUID().uuidString)")!
        XCTAssertEqual(TallyRingsPreferences.weeklyGoal(defaults), 5, "default goal")
        defaults.set(0, forKey: TallyRingsPreferences.weeklyGoalKey)
        XCTAssertNil(TallyRingsPreferences.weeklyGoal(defaults))
        defaults.set(3, forKey: TallyRingsPreferences.weeklyGoalKey)
        XCTAssertEqual(TallyRingsPreferences.weeklyGoal(defaults), 3)
        defaults.set(12, forKey: TallyRingsPreferences.weeklyGoalKey)
        XCTAssertEqual(TallyRingsPreferences.weeklyGoal(defaults), 5)
        XCTAssertEqual(TallyRingsPreferences.weeklyGoalKey, "tallyRings.weeklyGoal", "stored key never changes")
    }

    func testPersistentKeysForPhases3And4AreStable() {
        XCTAssertEqual([DailyReminderSettings.enabledKey, DailyReminderSettings.minuteOfDayKey, DailyReminderSettings.weekdaysKey,
                        DailyReminderSettings.pausedUntilKey, DailyReminderPlanner.idPrefix],
                       ["dailyTally.reminders.enabled", "dailyTally.reminders.minuteOfDay", "dailyTally.reminders.weekdays",
                        "dailyTally.reminders.pausedUntil", "daily-tally."])
    }
}

/// Deterministic numbers for the bounds test.
struct SeededRingGenerator {
    private var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return state >> 33
    }
}
