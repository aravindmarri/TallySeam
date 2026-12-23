import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 6 (Tally Catch-Up): the pure rules. Tracking start, ranges, day counting, stretches,
/// tasks counted once, recommendations with reasons, Home's suggestion, sessions (start, skip, next,
/// progress, validation), the completion summary and Phase 7 events, wording and accessibility.
/// Synthetic data only.
final class TallyCatchUpTests: XCTestCase {
    private func key(_ m: Int, _ d: Int, _ y: Int = 2026) -> DayKey { DayKey(year: y, month: m, day: d)! }
    private var today: DayKey { key(12, 10) }
    private let start = Date(timeIntervalSince1970: 1_796_000_000)

    private func day(_ k: DayKey, _ state: DailyDayState, records: Int = 0, reviewedAt: Date? = nil) -> CatchUpDay {
        CatchUpDay(day: k, state: state, recordCount: records, reviewedAt: reviewedAt)
    }

    /// Days first...last (inclusive), all with `state` unless overridden.
    private func days(_ first: DayKey, _ last: DayKey, _ state: DailyDayState = .notReviewed,
                      overrides: [DayKey: DailyDayState] = [:]) -> [CatchUpDay] {
        guard let range = CatchUpRange(first: first, last: last) else { return [] }
        return range.days.map { day($0, overrides[$0] ?? state) }
    }

    private func input(range: CatchUpRange?, days: [CatchUpDay], inbox: CatchUpInboxCounts = CatchUpInboxCounts(),
                       statements: [CatchUpStatementInput] = [], checkIn: String? = nil, history: Bool = true) -> CatchUpInput {
        CatchUpInput(today: today, trackingStart: range.map { CatchUpTrackingStart(day: $0.first, source: .firstReview) }, hasReviewHistory: history,
                     range: range, days: days, inbox: inbox, statements: statements, checkInDue: checkIn)
    }

    private func range(_ a: DayKey, _ b: DayKey) -> CatchUpRange { CatchUpRange(first: a, last: b)! }

    private func item(_ source: FinancialInboxSource, day: DayKey? = nil, openParts: Int = 0, status: FinancialInboxStatus = .readyForReview,
                      reference: FinancialInboxReference? = nil) -> FinancialInboxItem {
        var i = FinancialInboxItem(id: "\(source.rawValue):\(UUID().uuidString)", source: source, status: status, title: "Synthetic", detail: "",
                                   captureDate: nil, transactionDay: day, reference: reference ?? .processing)
        i.openParts = openParts
        return i
    }

    // MARK: Tracking start

    func testTrackingStartPolicy() {
        XCTAssertNil(TallyCatchUpService.trackingStart(firstReviewDay: nil, firstRecordDay: nil, chosenStartDay: nil, today: today),
                     "nothing recorded or reviewed: nothing to catch up on")
        XCTAssertEqual(TallyCatchUpService.trackingStart(firstReviewDay: key(11, 20), firstRecordDay: nil, chosenStartDay: nil, today: today),
                       CatchUpTrackingStart(day: key(11, 20), source: .firstReview))
        XCTAssertEqual(TallyCatchUpService.trackingStart(firstReviewDay: nil, firstRecordDay: key(11, 2), chosenStartDay: nil, today: today),
                       CatchUpTrackingStart(day: key(11, 2), source: .firstRecord))
        XCTAssertEqual(TallyCatchUpService.trackingStart(firstReviewDay: key(11, 20), firstRecordDay: key(11, 2), chosenStartDay: nil, today: today)?.source,
                       .firstRecord, "the earlier of the two")
        XCTAssertEqual(TallyCatchUpService.trackingStart(firstReviewDay: key(11, 20), firstRecordDay: key(11, 2), chosenStartDay: key(12, 1), today: today),
                       CatchUpTrackingStart(day: key(12, 1), source: .chosen), "a chosen day wins")
        XCTAssertEqual(TallyCatchUpService.trackingStart(firstReviewDay: nil, firstRecordDay: key(12, 20), chosenStartDay: nil, today: today)?.day,
                       today, "never later than today")
        XCTAssertFalse(CatchUpTrackingStart(day: today, source: .chosen).explanation.isEmpty)
    }

    func testSuggestionRangeNeverIncludesTodayOrDaysBeforeTheStart() {
        let recent = TallyCatchUpService.suggestionRange(start: CatchUpTrackingStart(day: key(12, 7), source: .firstReview), today: today)
        XCTAssertEqual(recent, range(key(12, 7), key(12, 9)), "today belongs to the normal daily review")
        let old = TallyCatchUpService.suggestionRange(start: CatchUpTrackingStart(day: key(1, 1), source: .firstRecord), today: today)
        XCTAssertEqual(old?.first, key(11, 10), "only the last 30 days are suggested")
        XCTAssertEqual(old?.dayCount, 30)
        XCTAssertNil(TallyCatchUpService.suggestionRange(start: CatchUpTrackingStart(day: today, source: .chosen), today: today),
                     "starting today leaves nothing behind")
        XCTAssertEqual(TallyCatchUpService.suggestionRange(start: CatchUpTrackingStart(day: key(12, 9), source: .firstReview), today: today)?.dayCount, 1)
        XCTAssertNil(TallyCatchUpService.suggestionRange(start: nil, today: today))
    }

    func testPresetAndCustomRanges() {
        for n in TallyCatchUpConfig.presets {
            let r = TallyCatchUpService.presetRange(days: n, today: today)
            XCTAssertEqual(r?.dayCount, n)
            XCTAssertEqual(r?.last, key(12, 9), "presets end yesterday")
        }
        XCTAssertEqual(TallyCatchUpService.presetRange(days: 400, today: today)?.dayCount, TallyCatchUpConfig.maximumRangeDays)
        XCTAssertNil(TallyCatchUpService.presetRange(days: 0, today: today))
        XCTAssertEqual(TallyCatchUpService.presetRange(days: 30, today: today, start: key(11, 20)), range(key(11, 20), key(12, 9)),
                       "a quick range never reaches back before the tracking start")
        XCTAssertNil(TallyCatchUpService.presetRange(days: 7, today: today, start: today), "nothing to offer for someone who started today")
        let offered = TallyCatchUpService.presetRanges(today: today, start: key(11, 20))
        XCTAssertEqual(offered.map(\.days), [3, 7, 14, 30])
        XCTAssertEqual(offered.last?.range, range(key(11, 20), key(12, 9)), "30 days shortened to the 20 since the start")
        XCTAssertEqual(TallyCatchUpService.presetRanges(today: today, start: key(12, 5)).map(\.days), [3, 7],
                       "14 and 30 days would repeat the same 5 days, so they're left out")
        XCTAssertEqual(TallyCatchUpService.presetRanges(today: today, start: nil).map(\.range.dayCount), [3, 7, 14, 30])
        XCTAssertEqual(TallyCatchUpService.customRange(from: key(12, 5), through: key(12, 1), today: today), range(key(12, 1), key(12, 5)),
                       "either order")
        XCTAssertEqual(TallyCatchUpService.customRange(from: key(12, 8), through: key(12, 20), today: today)?.last, today, "never past today")
        XCTAssertNil(TallyCatchUpService.customRange(from: key(12, 11), through: key(12, 20), today: today), "all in the future")
        let long = TallyCatchUpService.customRange(from: key(1, 1, 2024), through: key(12, 9), today: today)
        XCTAssertEqual(long?.dayCount, TallyCatchUpConfig.maximumRangeDays, "a long range keeps the most recent year")
        XCTAssertEqual(long?.last, key(12, 9))
        XCTAssertNil(CatchUpRange(first: key(12, 9), last: key(12, 1)))
        XCTAssertNil(CatchUpRange(first: key(12, 9, 2025), last: key(12, 9)), "366 days is one too many")
        XCTAssertNotNil(CatchUpRange(first: key(12, 10, 2025), last: key(12, 9)))
    }

    func testRangesCrossMonthYearAndDaylightSavingAsCalendarDays() {
        let dst = range(key(3, 6), key(3, 10))
        XCTAssertEqual(dst.dayCount, 5, "the US clock change on 8 March is still one calendar day")
        XCTAssertEqual(dst.days, [key(3, 6), key(3, 7), key(3, 8), key(3, 9), key(3, 10)])
        let year = range(key(12, 30, 2025), key(1, 2))
        XCTAssertEqual(year.days, [key(12, 30, 2025), key(12, 31, 2025), key(1, 1), key(1, 2)])
        XCTAssertEqual(TallyCatchUpService.presetRange(days: 3, today: key(1, 1))?.first, key(12, 29, 2025))
    }

    // MARK: Days

    func testEmptyDatabaseHasNothingToCatchUp() {
        let snap = TallyCatchUpService.snapshot(input(range: nil, days: [], history: false))
        XCTAssertFalse(snap.hasWork)
        XCTAssertEqual(snap.openDays, 0)
        XCTAssertTrue(snap.recommendations.isEmpty)
        XCTAssertTrue(snap.message.contains("doesn't mean every payment is recorded"), "an empty state never claims records are complete")
        XCTAssertNil(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: false, postponedUntil: nil, session: nil))
    }

    func testNewUserWithoutReviewHistoryIsNotNudged() {
        let r = range(key(12, 1), key(12, 9))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 1), key(12, 9)), history: false))
        XCTAssertEqual(snap.toReviewDays, 9, "Catch Up itself still lists the days")
        XCTAssertNil(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: false, postponedUntil: nil, session: nil),
                     "Home doesn't nudge someone who never used daily reviews")
    }

    func testNoMissedDays() {
        let r = range(key(12, 1), key(12, 9))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 1), key(12, 9), .reviewed(.allRecorded))))
        XCTAssertEqual(snap.openDays, 0)
        XCTAssertEqual(snap.reviewedDays, 9)
        XCTAssertFalse(snap.tasks.contains { $0.kind == .daysToReview || $0.kind == .daysToLookAgain })
        XCTAssertNil(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: nil, session: nil))
    }

    func testOneMissedDayIsLeftToDailyTally() {
        let r = range(key(12, 1), key(12, 9))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 1), key(12, 9), .reviewed(.allRecorded),
                                                                          overrides: [key(12, 9): .notReviewed])))
        XCTAssertEqual(snap.toReviewDays, 1)
        XCTAssertNil(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: nil, session: nil),
                     "\"Yesterday is still open\" already covers a single day")
    }

    func testSeveralMissedDaysSuggestCatchingUp() {
        let r = range(key(12, 1), key(12, 9))
        let three = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 1), key(12, 9), .reviewed(.allRecorded),
                                                                           overrides: [key(12, 7): .notReviewed, key(12, 8): .notReviewed, key(12, 9): .inProgress])))
        let s3 = TallyCatchUpService.homeSuggestion(three, hasReviewHistory: true, postponedUntil: nil, session: nil)
        XCTAssertEqual(s3?.title, "A few days could use a review.")
        XCTAssertEqual(s3?.detail, "3 days to look at")
        XCTAssertEqual(s3?.actionTitle, "Catch Up")
        let many = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 1), key(12, 9))))
        XCTAssertEqual(TallyCatchUpService.homeSuggestion(many, hasReviewHistory: true, postponedUntil: nil, session: nil)?.title, "Ready to catch up?")
    }

    func testFutureDaysAreNeverCounted() {
        let r = range(key(12, 8), key(12, 12))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 8), key(12, 12), overrides: [key(12, 11): .future, key(12, 12): .future])))
        XCTAssertEqual(snap.toReviewDays, 3)
        XCTAssertFalse(snap.openDayKeys.contains(key(12, 11)))
    }

    func testDeclarationsCountAsReviewedAndStartedDaysStayOpen() {
        let r = range(key(12, 1), key(12, 4))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: [
            day(key(12, 1), .reviewed(.noSpending)), day(key(12, 2), .reviewed(.noActivity)), day(key(12, 3), .inProgress), day(key(12, 4), .notReviewed),
        ]))
        XCTAssertEqual(snap.reviewedDays, 2)
        XCTAssertEqual(snap.toReviewDays, 2)
        XCTAssertEqual(snap.startedDays, 1)
        XCTAssertTrue(snap.tasks.first { $0.kind == .daysToReview }?.detail.contains("1 of them was started earlier") ?? false)
    }

    func testReopenedDaysAreCountedApartAndComeFirst() {
        let r = range(key(12, 1), key(12, 5))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: [
            day(key(12, 1), .needsAnotherReview(.allRecorded, .added(1))), day(key(12, 2), .reviewed(.allRecorded)),
            day(key(12, 3), .needsAnotherReview(.noSpending, .spendingAfterNoSpending)), day(key(12, 4), .reviewed(.allRecorded)),
            day(key(12, 5), .reviewed(.allRecorded)),
        ]))
        XCTAssertEqual(snap.lookAgainDays, 2)
        XCTAssertEqual(snap.toReviewDays, 0)
        XCTAssertEqual(snap.tasks.first?.kind, .daysToLookAgain)
        let first = try? XCTUnwrap(snap.recommendations.first)
        XCTAssertEqual(first?.id, "lookAgain")
        XCTAssertEqual(first?.action, .reviewDays(range(key(12, 1), key(12, 3))))
        XCTAssertTrue(first?.reason.contains("earlier reviews are kept") ?? false)
    }

    func testLongGapsBecomeOneStretchToReviewTogether() {
        let r = range(key(11, 20), key(12, 9))
        var overrides: [DayKey: DailyDayState] = [:]
        for d in range(key(11, 20), key(11, 29)).days { overrides[d] = .notReviewed }
        overrides[key(12, 5)] = .notReviewed
        overrides[key(12, 6)] = .notReviewed
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(11, 20), key(12, 9), .reviewed(.allRecorded), overrides: overrides)))
        XCTAssertEqual(snap.stretches.map(\.count), [10], "two days in a row aren't a stretch")
        let stretch = snap.recommendations.first { $0.id == "stretch" }
        XCTAssertEqual(stretch?.action, .reviewDays(range(key(11, 20), key(11, 29))))
        XCTAssertEqual(stretch?.title, "Review 10 days in a row together")
        XCTAssertTrue(stretch?.reason.contains("10 days in a row") ?? false)
    }

    func testStretchesSplitAtReviewedDaysAndGapsInTheList() {
        let list = [day(key(12, 1), .notReviewed), day(key(12, 2), .notReviewed), day(key(12, 3), .notReviewed),
                    day(key(12, 4), .reviewed(.allRecorded)),
                    day(key(12, 6), .notReviewed), day(key(12, 7), .inProgress), day(key(12, 8), .notReviewed)]
        let found = TallyCatchUpService.stretches(list, minimum: 3)
        XCTAssertEqual(found.map(\.range), [range(key(12, 1), key(12, 3)), range(key(12, 6), key(12, 8))])
        XCTAssertTrue(TallyCatchUpService.stretches([day(key(12, 1), .needsAnotherReview(.allRecorded, .changed))], minimum: 1).isEmpty,
                      "changed days are looked at again, not a stretch")
    }

    // MARK: Inbox, statements and tasks

    func testInboxItemsAreCountedOnceAndUndatedOnesStayApart() {
        let items = [item(.receipt, day: key(12, 3)), item(.receipt), item(.draft, day: key(12, 3)), item(.importedFile),
                     item(.possibleDuplicate, day: key(12, 2), status: .possibleMatch),
                     item(.statement, openParts: 3, status: .needsReconciliation), item(.receipt, status: .recorded)]
        let counts = CatchUpInboxCounts(FinancialInboxSnapshot(items: items, summary: FinancialInboxSummary()))
        XCTAssertEqual(counts.receipts, 2, "a recorded receipt isn't waiting")
        XCTAssertEqual(counts.drafts, 1)
        XCTAssertEqual(counts.files, 1)
        XCTAssertEqual(counts.duplicates, 1)
        XCTAssertEqual(counts.statements, 1, "a statement counts once")
        XCTAssertEqual(counts.openStatementLines, 3, "its lines are reported as part of it")
        XCTAssertEqual(counts.total, 6)
        XCTAssertEqual(counts.itemsOtherThanStatements, 5)
        XCTAssertEqual(counts.byDay[key(12, 3)], 2)
        XCTAssertEqual(counts.byDay[key(12, 2)], 1)
        XCTAssertEqual(counts.undated, 3, "a dateless receipt, a file and the statement are never put on a day")
    }

    func testTasksCountEachKindOfWorkOnce() {
        var inbox = CatchUpInboxCounts()
        inbox.receipts = 2; inbox.drafts = 1; inbox.files = 1; inbox.duplicates = 1; inbox.statements = 1; inbox.openStatementLines = 4
        let r = range(key(12, 8), key(12, 9))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 8), key(12, 9)), inbox: inbox, checkIn: "USD isn't checked in for this month yet."))
        XCTAssertEqual(snap.tasks.map(\.kind), [.daysToReview, .receipts, .drafts, .statements, .files, .duplicates, .balanceCheckIn])
        XCTAssertEqual(snap.tasks.first { $0.kind == .statements }?.title, "1 statement to reconcile")
        XCTAssertEqual(snap.tasks.first { $0.kind == .statements }?.detail, "4 lines on it still to decide.")
        XCTAssertEqual(snap.tasks.first { $0.kind == .drafts }?.detail, "Not counted in any total until you finish them.")
        XCTAssertEqual(Set(snap.tasks.map(\.kind)).count, snap.tasks.count)
    }

    func testHomeSuggestionCarriesInboxCountsOnceAndCanBePostponed() {
        var inbox = CatchUpInboxCounts()
        inbox.receipts = 1; inbox.drafts = 1; inbox.statements = 1
        let r = range(key(12, 6), key(12, 9))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 6), key(12, 9)), inbox: inbox))
        let s = TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: nil, session: nil)
        XCTAssertEqual(s?.detail, "4 days to look at · 2 inbox items · 1 statement to reconcile")
        XCTAssertNil(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: key(12, 11), session: nil), "not now")
        XCTAssertNotNil(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: today, session: nil),
                        "back once the postponed day comes")
    }

    func testImportIsOfferedOnlyAsAnOptionWhenNoSavedStatementCoversTheDays() throws {
        let r = range(key(12, 1), key(12, 9))
        let open = days(key(12, 1), key(12, 9))
        let plain = TallyCatchUpService.snapshot(input(range: r, days: open))
        let offer = try XCTUnwrap(plain.recommendations.first { $0.action == .importStatement })
        XCTAssertTrue(offer.reason.hasPrefix("If you have"), "never claims a statement exists")
        XCTAssertTrue(offer.reason.contains("one account"))

        let covering = CatchUpStatementInput(id: UUID(), displayName: "Synthetic Checking", periodStart: key(11, 25), periodEnd: key(12, 5),
                                             hasOpenWork: true, openLineCount: 2)
        let withStatement = TallyCatchUpService.snapshot(input(range: r, days: open, statements: [covering]))
        XCTAssertFalse(withStatement.recommendations.contains { $0.action == .importStatement }, "never suggests importing what is already there")
        let reconcile = try XCTUnwrap(withStatement.recommendations.first { $0.action == .openStatement(covering.id) })
        XCTAssertEqual(reconcile.title, "Reconcile Synthetic Checking")
        XCTAssertTrue(reconcile.reason.contains("2 lines"))

        let undated = CatchUpStatementInput(id: UUID(), displayName: "Synthetic Card", periodStart: nil, periodEnd: nil, hasOpenWork: false, openLineCount: 0)
        XCTAssertFalse(undated.overlaps(r), "a statement without a period is never assumed to cover a day")
        let finished = CatchUpStatementInput(id: UUID(), displayName: "Synthetic Savings", periodStart: key(12, 1), periodEnd: key(12, 9),
                                             hasOpenWork: false, openLineCount: 0)
        let done = TallyCatchUpService.snapshot(input(range: r, days: open, statements: [finished]))
        XCTAssertFalse(done.recommendations.contains { $0.action == .openStatement(finished.id) }, "a reconciled statement isn't suggested")
    }

    func testRecommendationsExplainThemselvesAndNeverEstimateMoney() {
        var inbox = CatchUpInboxCounts()
        inbox.receipts = 3; inbox.drafts = 2; inbox.duplicates = 1
        let r = range(key(11, 20), key(12, 9))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(11, 20), key(12, 9), overrides: [key(12, 1): .needsAnotherReview(.allRecorded, .changed)]),
                                                     inbox: inbox, checkIn: "USD isn't checked in for this month yet."))
        XCTAssertLessThanOrEqual(snap.recommendations.count, TallyCatchUpConfig().maximumRecommendations)
        for rec in snap.recommendations {
            XCTAssertFalse(rec.reason.isEmpty, rec.id)
            XCTAssertFalse(rec.title.isEmpty, rec.id)
            XCTAssertFalse(rec.reason.contains("$") || rec.title.contains("$"), "no estimated amounts")
            XCTAssertFalse(rec.reason.lowercased().contains("estimate"), rec.id)
        }
        XCTAssertEqual(snap.recommendations.first { $0.id == "drafts" }?.action, .openInbox(.drafts))
        XCTAssertEqual(snap.recommendations.first { $0.id == "receipts" }?.action, .openInbox(.receipts))
    }

    func testCheckInIsSuggestedOnlyWhenDue() {
        let r = range(key(12, 8), key(12, 9))
        XCTAssertFalse(TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 8), key(12, 9), .reviewed(.allRecorded))))
            .tasks.contains { $0.kind == .balanceCheckIn })
        let due = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 8), key(12, 9), .reviewed(.allRecorded)), checkIn: "USD isn't checked in for this month yet."))
        XCTAssertEqual(due.recommendations.first { $0.action == .recordCheckIn }?.reason, "USD isn't checked in for this month yet.")
    }

    // MARK: Sessions

    func testSessionStartsAtTheFirstOpenDayAndMarksNothingReviewed() {
        let r = range(key(12, 1), key(12, 5))
        let list = days(key(12, 1), key(12, 5), overrides: [key(12, 1): .reviewed(.allRecorded)])
        let s = TallyCatchUpService.startSession(range: r, days: list, now: start)
        XCTAssertEqual(s.currentDay, key(12, 2))
        XCTAssertTrue(s.skipped.isEmpty)
        let p = TallyCatchUpService.progress(s, days: list)
        XCTAssertEqual(p.selectedDays, 5)
        XCTAssertEqual(p.reviewedEarlier, 1)
        XCTAssertEqual(p.reviewedThisSession, 0)
        XCTAssertEqual(p.remaining, 4)
        XCTAssertFalse(p.isFinished)
    }

    func testProgressSeparatesThisSessionFromEarlierAndPartialCompletion() {
        let r = range(key(12, 1), key(12, 4))
        let s = CatchUpSession(range: r, currentDay: key(12, 2), startedAt: start)
        let list = [day(key(12, 1), .reviewed(.allRecorded), reviewedAt: start.addingTimeInterval(-60)),
                    day(key(12, 2), .reviewed(.noSpending), records: 1, reviewedAt: start.addingTimeInterval(60)),
                    day(key(12, 3), .needsAnotherReview(.allRecorded, .added(1)), reviewedAt: start.addingTimeInterval(120)),
                    day(key(12, 4), .notReviewed)]
        let p = TallyCatchUpService.progress(s, days: list)
        XCTAssertEqual(p.reviewedEarlier, 1)
        XCTAssertEqual(p.reviewedThisSession, 1)
        XCTAssertEqual(p.remaining, 2, "a day changed after its review is open again")
        XCTAssertEqual(p.summary, "1 reviewed · 2 to go")
        XCTAssertEqual(p.fractionReviewed, 0.5, accuracy: 0.0001)
    }

    func testSkippingKeepsTheDayOpenAndMovesOn() {
        let r = range(key(12, 1), key(12, 4))
        let list = days(key(12, 1), key(12, 4))
        var s = TallyCatchUpService.startSession(range: r, days: list, now: start)
        s = TallyCatchUpService.skipping(key(12, 1), in: s, days: list)
        XCTAssertEqual(s.skipped, [key(12, 1)])
        XCTAssertEqual(s.currentDay, key(12, 2))
        let p = TallyCatchUpService.progress(s, days: list)
        XCTAssertEqual(p.skipped, 1)
        XCTAssertEqual(p.remaining, 3)
        XCTAssertEqual(p.stillOpen, 4, "skipping never marks a day reviewed")
        XCTAssertEqual(TallyCatchUpService.openDays(s, days: list), [key(12, 2), key(12, 3), key(12, 4)])
        s = TallyCatchUpService.clearingSkipped(s, days: list)
        XCTAssertTrue(s.skipped.isEmpty)
        XCTAssertEqual(s.currentDay, key(12, 1))
        XCTAssertEqual(TallyCatchUpService.skipping(key(11, 1), in: s, days: list), s, "days outside the range are ignored")
    }

    func testNextDayWrapsAroundAndNeverReturnsTheCurrentDay() {
        let r = range(key(12, 1), key(12, 5))
        let list = days(key(12, 1), key(12, 5), overrides: [key(12, 2): .reviewed(.allRecorded)])
        let s = CatchUpSession(range: r, currentDay: key(12, 4), startedAt: start)
        XCTAssertEqual(TallyCatchUpService.nextDay(after: key(12, 4), session: s, days: list), key(12, 5))
        XCTAssertEqual(TallyCatchUpService.nextDay(after: key(12, 5), session: s, days: list), key(12, 1), "wraps to the oldest open day")
        XCTAssertEqual(TallyCatchUpService.nextDay(after: key(12, 1), session: s, days: list), key(12, 3), "reviewed days are passed over")
        let last = days(key(12, 1), key(12, 5), .reviewed(.allRecorded), overrides: [key(12, 3): .notReviewed])
        XCTAssertNil(TallyCatchUpService.nextDay(after: key(12, 3), session: s, days: last), "nothing else is open")
        XCTAssertEqual(TallyCatchUpService.selecting(key(12, 2), in: s).currentDay, key(12, 2))
        XCTAssertEqual(TallyCatchUpService.selecting(key(11, 30), in: s).currentDay, key(12, 4), "outside the range: unchanged")
    }

    func testStoredSessionIsValidatedBeforeUse() throws {
        let r = range(key(12, 1), key(12, 5))
        let s = CatchUpSession(range: r, currentDay: key(12, 3), skipped: [key(12, 2)], startedAt: start, pausedAt: start.addingTimeInterval(30))
        let decoded = try JSONDecoder().decode(CatchUpSession.self, from: try JSONEncoder().encode(s))
        XCTAssertEqual(decoded, s)
        let now = start.addingTimeInterval(3_600)
        XCTAssertEqual(decoded.validated(today: today, now: now), s)
        var odd = s
        odd.skipped = [key(11, 1), key(12, 2), key(12, 2)]
        odd.currentDay = key(1, 1)
        let cleaned = odd.validated(today: today, now: now)
        XCTAssertEqual(cleaned?.skipped, [key(12, 2)])
        XCTAssertNil(cleaned?.currentDay)
        XCTAssertNil(CatchUpSession(range: range(key(12, 20), key(12, 25)), currentDay: nil, startedAt: start).validated(today: today, now: now),
                     "a range in the future is refused")
        XCTAssertNil(CatchUpSession(range: r, currentDay: nil, startedAt: now.addingTimeInterval(10 * 86_400)).validated(today: today, now: now))
        let backwards = Data("{\"id\":\"\(UUID().uuidString)\",\"range\":{\"first\":\"2026-12-05\",\"last\":\"2026-12-01\"},\"skipped\":[],\"startedAt\":0}".utf8)
        let hostile = try JSONDecoder().decode(CatchUpSession.self, from: backwards)
        XCTAssertNil(hostile.validated(today: today, now: now), "a range the app couldn't have written is dropped")
    }

    // MARK: Completion and Phase 7

    func testCompletionShowsOnlyAttributableWorkAndClaimsNothingMore() {
        let r = range(key(12, 1), key(12, 3))
        let s = CatchUpSession(range: r, currentDay: nil, startedAt: start)
        let list = [day(key(12, 1), .reviewed(.allRecorded), records: 3, reviewedAt: start.addingTimeInterval(10)),
                    day(key(12, 2), .reviewed(.noActivity), records: 0, reviewedAt: start.addingTimeInterval(20)),
                    day(key(12, 3), .reviewed(.allRecorded), records: 5, reviewedAt: start.addingTimeInterval(-10))]
        let tasks = [CatchUpTask(kind: .daysToReview, count: 2, title: "2 days awaiting review", detail: "", systemImage: "calendar"),
                     CatchUpTask(kind: .receipts, count: 1, title: "1 receipt waiting", detail: "", systemImage: "receipt")]
        let c = TallyCatchUpService.completion(session: s, days: list, recordsAdded: 2, attribution: nil, remainingTasks: tasks)
        XCTAssertEqual(c.daysReviewed, 2)
        XCTAssertEqual(c.recordsLookedOver, 3, "only days confirmed during the session")
        XCTAssertEqual(c.recordsAdded, 2)
        XCTAssertNil(c.attribution, "unknown after a restart, so not shown")
        XCTAssertTrue(c.isFullyReviewed)
        XCTAssertEqual(c.headline, "You're back on track.")
        XCTAssertTrue(c.message.contains("doesn't mean every payment is recorded"))
        XCTAssertEqual(c.optionalTasks.map(\.kind), [.receipts], "remaining work is optional; days aren't repeated")

        var partial = s
        partial.skipped = [key(12, 3)]
        let open = [list[0], list[1], day(key(12, 3), .notReviewed, records: 5)]
        let p = TallyCatchUpService.completion(session: partial, days: open, recordsAdded: 0,
                                               attribution: CatchUpAttribution(receiptsRecorded: 1, draftsFinished: 0, statementLinesResolved: 4),
                                               remainingTasks: [])
        XCTAssertFalse(p.isFullyReviewed)
        XCTAssertEqual(p.skippedDays, 1)
        XCTAssertTrue(p.message.contains("1 day is still there whenever you want to look at it."))
        XCTAssertEqual(p.attribution?.statementLinesResolved, 4)
    }

    func testCompletionEventsForLaterAchievements() {
        func completion(days: Int, remaining: Int = 0) -> CatchUpCompletion {
            CatchUpCompletion(daysReviewed: days, recordsLookedOver: 100, recordsAdded: 50, attribution: nil, skippedDays: 0,
                              remainingDays: remaining, optionalTasks: [])
        }
        XCTAssertEqual(TallyCatchUpService.completionEvents(completion(days: 7), daysAway: 12, inboxBefore: 4, inboxAfter: 0),
                       [.catchUpSessionFinished(daysReviewed: 7), .returnedAfterBreak(daysAway: 12), .reviewedSevenDays, .inboxBacklogCleared])
        XCTAssertEqual(TallyCatchUpService.completionEvents(completion(days: 2, remaining: 1), daysAway: 3, inboxBefore: 0, inboxAfter: 0), [],
                       "an unfinished, short session after a short break isn't a milestone")
        XCTAssertEqual(TallyCatchUpService.completionEvents(completion(days: 0), daysAway: 40, inboxBefore: nil, inboxAfter: 0), [],
                       "doing nothing is never rewarded")
        let roundTrip = try? JSONDecoder().decode([MomentumCompletionEvent].self, from: JSONEncoder().encode([MomentumCompletionEvent.reviewedSevenDays]))
        XCTAssertEqual(roundTrip, [.reviewedSevenDays])
    }

    // MARK: Wording and accessibility

    func testWordingIsCalmAndNeverShames() {
        var inbox = CatchUpInboxCounts()
        inbox.receipts = 1; inbox.drafts = 1; inbox.files = 1; inbox.duplicates = 1; inbox.statements = 1
        let r = range(key(11, 1), key(12, 9))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(11, 1), key(12, 9), overrides: [key(12, 1): .needsAnotherReview(.allRecorded, .changed)]),
                                                     inbox: inbox, checkIn: "USD isn't checked in for this month yet."))
        let progress = CatchUpSessionProgress(selectedDays: 5, reviewedThisSession: 1, reviewedEarlier: 0, skipped: 1, remaining: 3)
        var texts = [snap.headline, snap.message] + snap.tasks.flatMap { [$0.title, $0.detail] } + snap.recommendations.flatMap { [$0.title, $0.reason] }
        for s in [TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: nil, session: nil),
                  TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: nil, session: progress)].compactMap({ $0 }) {
            texts += [s.title, s.detail, s.actionTitle]
        }
        for word in ["missed", "fail", "behind", "streak", "overdue", "urgent", "should have", "lazy"] {
            XCTAssertFalse(texts.contains { $0.lowercased().contains(word) }, "\"\(word)\" in catch-up wording")
        }
        XCTAssertEqual(TallyCatchUpService.homeSuggestion(snap, hasReviewHistory: true, postponedUntil: nil, session: progress)?.title,
                       "Pick up where you left off.")
    }

    func testEveryTaskAndStepHasWordsAndAnIcon() {
        var inbox = CatchUpInboxCounts()
        inbox.receipts = 1; inbox.drafts = 1; inbox.files = 1; inbox.duplicates = 1; inbox.statements = 1; inbox.sharedFiles = 1
        let r = range(key(12, 1), key(12, 9))
        let snap = TallyCatchUpService.snapshot(input(range: r, days: days(key(12, 1), key(12, 9), overrides: [key(12, 2): .needsAnotherReview(.allRecorded, .changed)]),
                                                     inbox: inbox, checkIn: "Due."))
        XCTAssertEqual(Set(snap.tasks.map(\.kind)), Set(CatchUpTaskKind.allCases))
        for t in snap.tasks { XCTAssertFalse(t.title.isEmpty); XCTAssertFalse(t.systemImage.isEmpty) }
        for rec in snap.recommendations { XCTAssertFalse(rec.systemImage.isEmpty) }
    }
}
