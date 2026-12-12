import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 7 (Tally Achievements and Flexible Streaks): the pure rules. The catalog, every
/// metric and its earned date, recorded facts and their keys, the weekly goal, comebacks, changed
/// days, statements, check-ins, backups, the combination, restore validation, streaks, and the
/// celebration queue with an in-memory store. Synthetic data only.
@MainActor
final class TallyAchievementsTests: XCTestCase {
    private let utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    private var suites: [String] = []

    override func tearDown() async throws {
        for s in suites { UserDefaults(suiteName: s)?.removePersistentDomain(forName: s) }
        suites = []
    }

    private func key(_ m: Int, _ d: Int, year: Int = 2026) -> DayKey { DayKey(year: year, month: m, day: d)! }
    private func at(_ m: Int, _ d: Int, _ h: Int = 12, year: Int = 2026) -> Date {
        utc.date(from: DateComponents(year: year, month: m, day: d, hour: h))!
    }
    /// Thursday 10 December 2026.
    private var today: DayKey { key(12, 10) }
    private var now: Date { at(12, 10, 20) }

    /// A day confirmed at noon on `confirmedOn` (the day itself unless given).
    private func reviewed(_ day: DayKey, confirmedOn: DayKey? = nil) -> AchievementReviewFact {
        let on = confirmedOn ?? day
        let when = at(on.month, on.day, 12, year: on.year)
        return AchievementReviewFact(day: day, firstConfirmedAt: when, firstConfirmedOn: on, lastConfirmedOn: on)
    }

    private func started(_ day: DayKey) -> AchievementReviewFact {
        AchievementReviewFact(day: day, firstConfirmedAt: nil, firstConfirmedOn: nil, lastConfirmedOn: nil)
    }

    private func days(_ first: DayKey, count: Int) -> [DayKey] { (0..<count).map { first.adding(days: $0) } }

    private func input(reviews: [AchievementReviewFact] = [], checkIns: [RingCheckInInput] = [], reconciled: [AchievementStatementFact] = [],
                       hasStatements: Bool = false, facts: [TallyAchievementFact] = [], canRecord: Bool = true, goal: Int? = 5,
                       changedDay: DayKey? = nil) -> TallyAchievementInput {
        TallyAchievementInput(today: today, reviews: reviews, checkIns: checkIns, reconciledNow: reconciled, hasStatements: hasStatements,
                              facts: facts, canRecordFacts: canRecord, weeklyGoal: goal, dayNeedingAnotherLook: changedDay)
    }

    private func evaluate(_ i: TallyAchievementInput) -> TallyAchievementSnapshot { TallyAchievementService.evaluate(i) }

    private func weekFact(_ start: DayKey, goal: Int = 5, at date: Date? = nil) -> TallyAchievementFact {
        TallyAchievementFact(key: TallyAchievementKeys.week(start), kind: .qualifyingWeek, occurredAt: date ?? at(start.month, start.day, 20, year: start.year),
                             evidenceDay: start, evidenceCount: goal)
    }

    private func earned(_ id: TallyAchievementID, at date: Date, origin: TallyAchievementOrigin = .live, celebrated: Date? = nil) -> TallyAchievementFact {
        TallyAchievementFact(key: TallyAchievementKeys.earned(id), kind: .earned, achievementId: id.rawValue, occurredAt: date,
                             celebratedAt: celebrated, origin: origin)
    }

    private func checkIn(_ month: Int, _ currency: String = "USD", at date: Date) -> RingCheckInInput {
        RingCheckInInput(month: month, currencyCode: currency, recordedAt: date)
    }

    // MARK: Catalog

    func testCatalogHasEighteenUniqueAchievementsInFiveCategories() {
        let catalog = TallyAchievementService.catalog
        XCTAssertEqual(catalog.count, 18)
        XCTAssertEqual(catalog.map(\.id), TallyAchievementID.allCases, "catalog order is the id order")
        XCTAssertEqual(Set(catalog.map(\.name)).count, 18)
        XCTAssertEqual(Set(catalog.map(\.artwork.id)).count, 18, "every medal has its own artwork")
        XCTAssertEqual(Set(catalog.map(\.category)), Set(TallyAchievementCategory.allCases))
        XCTAssertEqual(catalog.filter { $0.category == .consistency }.count, 10)
        XCTAssertEqual(catalog.filter { $0.category == .recovery }.map(\.id), [.theComeback, .backOnTrack])
        XCTAssertEqual(catalog.filter { $0.category == .accuracy }.map(\.id), [.perfectMatch, .reconciliationPro])
        XCTAssertEqual(catalog.filter { $0.category == .protection }.map(\.id), [.dataGuardian])
        XCTAssertEqual(catalog.filter { $0.category == .awareness }.map(\.id), [.financialClarity, .monthlyMomentum, .fullTally])
    }

    func testEveryDefinitionIsCompleteAndTargetsArePositive() {
        for d in TallyAchievementService.catalog {
            XCTAssertGreaterThanOrEqual(d.target, 1, d.name)
            XCTAssertFalse(d.summary.isEmpty, d.name)
            XCTAssertFalse(d.requirement.isEmpty, d.name)
            XCTAssertFalse(d.evidenceNote.isEmpty, d.name)
            XCTAssertEqual(d.ruleVersion, TallyAchievementService.ruleVersion, d.name)
            XCTAssertTrue(d.artwork.symbol != nil || d.artwork.glyph != nil, "\(d.name) draws something")
            XCTAssertLessThanOrEqual(d.artwork.glyph?.count ?? 0, 3, d.name)
        }
        let dayTargets = TallyAchievementService.catalog.filter { $0.metric == .reviewedDays }.map(\.target)
        XCTAssertEqual(dayTargets, [1, 3, 7, 30, 100, 180, 365])
        let weekTargets = TallyAchievementService.catalog.filter { $0.metric == .qualifyingWeeks }.map(\.target)
        XCTAssertEqual(weekTargets, [1, 4, 12])
        XCTAssertEqual(TallyAchievementService.definition(.reconciliationPro).target, 10)
        XCTAssertEqual(TallyAchievementService.definition(.monthlyMomentum).target, 6)
    }

    func testWordingNeverRewardsMoney() {
        let banned = ["$", "€", "spend more", "save more", "earn more", "richer", "wealth", "points", "score", "rank", "leaderboard", "lose your streak"]
        for d in TallyAchievementService.catalog {
            let text = [d.name, d.summary, d.requirement, d.evidenceNote].joined(separator: " ").lowercased()
            for word in banned { XCTAssertFalse(text.contains(word), "\(d.name) mentions \(word)") }
        }
    }

    // MARK: Reviewed days

    func testNewUserHasNothingEarnedAndAnEmptyCollection() {
        let snap = evaluate(input())
        XCTAssertEqual(snap.earnedCount, 0)
        XCTAssertEqual(snap.total, 18)
        XCTAssertTrue(snap.isEmpty)
        XCTAssertTrue(snap.recent.isEmpty)
        XCTAssertTrue(snap.unrecordedEarned.isEmpty)
        XCTAssertEqual(snap.progress(.firstStitch)?.progressText, "0 of 1 day")
        XCTAssertEqual(snap.progress(.firstStitch)?.action, .reviewToday)
    }

    func testFirstReviewEarnsFirstStitchDatedByTheReview() {
        let snap = evaluate(input(reviews: [reviewed(key(12, 9))]))
        let p = snap.progress(.firstStitch)
        XCTAssertEqual(p?.isEarned, true)
        XCTAssertEqual(p?.earnedAt, at(12, 9, 12))
        XCTAssertNil(p?.action, "nothing left to do")
        XCTAssertEqual(snap.unrecordedEarned.map(\.id), [.firstStitch])
        XCTAssertEqual(snap.progress(.gettingStarted)?.count, 1)
        XCTAssertFalse(snap.progress(.gettingStarted)?.isEarned ?? true)
    }

    func testStartedDaysAreNotReviewedDays() {
        let snap = evaluate(input(reviews: [started(key(12, 8)), started(key(12, 9))]))
        XCTAssertEqual(snap.progress(.firstStitch)?.count, 0)
        XCTAssertEqual(snap.earnedCount, 0, "opening a day without confirming it earns nothing")
    }

    func testDayMilestonesAreDatedByTheNthReview() {
        let list = days(key(12, 1), count: 7).map { reviewed($0) }
        let snap = evaluate(input(reviews: list.reversed()))
        XCTAssertEqual(snap.progress(.gettingStarted)?.earnedAt, at(12, 3, 12))
        XCTAssertEqual(snap.progress(.momentum)?.earnedAt, at(12, 7, 12))
        XCTAssertEqual(snap.progress(.steadySteps)?.count, 7)
        XCTAssertEqual(snap.progress(.steadySteps)?.remaining, 23)
        XCTAssertEqual(snap.progress(.steadySteps)?.progressText, "7 of 30 days")
    }

    func testCatchUpDaysCountAsReviewedDays() {
        // Twenty days confirmed on one evening (a catch-up session).
        let list = days(key(11, 20), count: 20).map { reviewed($0, confirmedOn: key(12, 10)) }
        let snap = evaluate(input(reviews: list))
        XCTAssertEqual(snap.progress(.momentum)?.isEarned, true)
        XCTAssertEqual(snap.progress(.steadySteps)?.count, 20)
        XCTAssertEqual(snap.progress(.momentum)?.earnedAt, at(12, 10, 12))
    }

    func testEarnedFactKeepsAnAchievementWhenRecordsGoAway() {
        let fact = earned(.momentum, at: at(11, 30))
        let snap = evaluate(input(reviews: [], facts: [fact]))
        XCTAssertEqual(snap.progress(.momentum)?.isEarned, true)
        XCTAssertEqual(snap.progress(.momentum)?.earnedAt, at(11, 30))
        XCTAssertEqual(snap.progress(.momentum)?.count, 7, "an earned medal shows as complete")
        XCTAssertFalse(snap.progress(.firstStitch)?.isEarned ?? true, "other milestones still follow the records")
        XCTAssertTrue(snap.unrecordedEarned.isEmpty)
    }

    func testUnknownEarnedIdsAreIgnoredAndTheEarliestFactWins() {
        var unknown = earned(.firstStitch, at: at(12, 1))
        unknown.achievementId = "future-medal"
        unknown.key = "earned.future-medal"
        let later = earned(.firstStitch, at: at(12, 5))
        var earlier = earned(.firstStitch, at: at(12, 2))
        earlier.id = UUID()
        let map = TallyAchievementService.earnedFactsById([unknown, later, earlier])
        XCTAssertEqual(map.count, 1)
        XCTAssertEqual(map[.firstStitch]?.occurredAt, at(12, 2))
        XCTAssertEqual(evaluate(input(facts: [unknown])).earnedCount, 0)
    }

    // MARK: Weekly goal

    func testWeeklyAchievementsNeedRecordedHistory() {
        let snap = evaluate(input(facts: [weekFact(key(12, 6))], canRecord: false))
        let p = snap.progress(.weeklyRhythm)
        XCTAssertFalse(p?.isEarned ?? true, "without durable history a week can't be kept, so it isn't awarded")
        if case .comingLater = p?.availability {} else { XCTFail("weekly achievements are coming later") }
        XCTAssertEqual(p?.progressText, "Coming later")
        XCTAssertNil(p?.action)
        XCTAssertFalse(snap.upcoming.contains { $0.id == .weeklyRhythm })
    }

    func testWeeklyAchievementsNeedAGoal() {
        let p = evaluate(input(goal: nil)).progress(.weeklyRhythm)
        XCTAssertEqual(p?.availability, .needsSetup("Choose a weekly goal in Tally Rings to work toward this."))
        XCTAssertEqual(p?.action, .setWeeklyGoal)
    }

    func testQualifyingWeeksCountEachWeekOnce() {
        let weeks = [key(11, 8), key(11, 15), key(11, 22)].map { weekFact($0) } + [weekFact(key(11, 22)), weekFact(key(11, 29))]
        let snap = evaluate(input(facts: weeks))
        XCTAssertEqual(snap.progress(.weeklyRhythm)?.earnedAt, at(11, 8, 20))
        XCTAssertEqual(snap.progress(.inTheGroove)?.isEarned, true)
        XCTAssertEqual(snap.progress(.inTheGroove)?.earnedAt, at(11, 29, 20), "the fourth different week")
        XCTAssertEqual(snap.progress(.unstoppable)?.count, 4)
    }

    func testAWeekIsRecordedOnlyWhenTheGoalIsReached() {
        func ring(goal: Int?, reviewed n: Int, start: DayKey = key(12, 7)) -> TallyRingProgress {
            let states = Dictionary(uniqueKeysWithValues: days(key(12, 6), count: 5).prefix(n).map { ($0, DailyDayState.reviewed(.allRecorded)) })
            return TallyRingsService.dailyReview(TallyRingsInput(today: today, firstWeekday: 1, weeklyGoal: goal, trackingStart: start,
                                                                 weekStates: states, statements: [], checkIns: [], preferredCurrency: "USD"))
        }
        XCTAssertNil(TallyAchievementService.weekFact(ring: ring(goal: 5, reviewed: 3), now: now), "3 of 5 isn't the goal")
        XCTAssertNil(TallyAchievementService.weekFact(ring: ring(goal: nil, reviewed: 5), now: now), "no goal, no qualifying week")
        let awaiting = TallyRingsService.dailyReview(TallyRingsInput(today: today, firstWeekday: 1, weeklyGoal: 5, trackingStart: nil, weekStates: [:],
                                                                     statements: [], checkIns: [], preferredCurrency: "USD"))
        XCTAssertNil(TallyAchievementService.weekFact(ring: awaiting, now: now))
        let fact = TallyAchievementService.weekFact(ring: ring(goal: 3, reviewed: 3, start: key(12, 1)), now: now)
        XCTAssertEqual(fact?.key, "week.2026-12-06")
        XCTAssertEqual(fact?.evidenceDay, key(12, 6))
        XCTAssertEqual(fact?.evidenceCount, 3, "the goal in force is kept with the week")
        XCTAssertEqual(fact?.kind, .qualifyingWeek)
        XCTAssertEqual(fact?.occurredAt, now)
    }

    func testChangingTheGoalNeverRescoresEarlierWeeks() {
        let weeks = [weekFact(key(11, 15), goal: 2), weekFact(key(11, 22), goal: 3)]
        let strict = evaluate(input(facts: weeks, goal: 7))
        let easy = evaluate(input(facts: weeks, goal: 1))
        XCTAssertEqual(strict.progress(.inTheGroove)?.count, 2)
        XCTAssertEqual(easy.progress(.inTheGroove)?.count, 2, "a lower goal today adds no past weeks")
        XCTAssertEqual(strict.progress(.weeklyRhythm)?.isEarned, true, "a higher goal today takes nothing away")
    }

    // MARK: Recovery

    func testComebackNeedsAFinishedSessionWithThreeDaysReviewed() {
        let session = UUID()
        XCTAssertNil(TallyAchievementService.comebackFact(sessionId: session, events: [.catchUpSessionFinished(daysReviewed: 2)], now: now))
        XCTAssertNil(TallyAchievementService.comebackFact(sessionId: session, events: [.returnedAfterBreak(daysAway: 30), .reviewedSevenDays], now: now),
                     "an unfinished session isn't a comeback")
        XCTAssertNil(TallyAchievementService.comebackFact(sessionId: session, events: [.inboxBacklogCleared], now: now), "clearing the inbox isn't one either")
        let fact = TallyAchievementService.comebackFact(sessionId: session, events: [.catchUpSessionFinished(daysReviewed: 3)], now: now)
        XCTAssertEqual(fact?.key, "comeback.\(session.uuidString.lowercased())")
        XCTAssertEqual(fact?.evidenceId, session)
        XCTAssertEqual(fact?.evidenceCount, 3)
        let again = TallyAchievementService.comebackFact(sessionId: session, events: [.catchUpSessionFinished(daysReviewed: 9)], now: now)
        XCTAssertEqual(again?.key, fact?.key, "the same session has the same key, so it can't count twice")
    }

    func testBackOnTrackOnlyForADayThatNeededAnotherLook() throws {
        let day = key(12, 8)
        XCTAssertNil(TallyAchievementService.recheckFact(day: day, previous: .reviewed(.allRecorded), now: now), "confirming an unchanged day again")
        XCTAssertNil(TallyAchievementService.recheckFact(day: day, previous: .notReviewed, now: now))
        XCTAssertNil(TallyAchievementService.recheckFact(day: day, previous: nil, now: now))
        let fact = TallyAchievementService.recheckFact(day: day, previous: .needsAnotherReview(.allRecorded, .added(1)), now: now)
        XCTAssertEqual(fact?.key, "recheck.2026-12-08")
        let snap = evaluate(input(facts: [try XCTUnwrap(fact)], changedDay: key(12, 9)))
        XCTAssertEqual(snap.progress(.backOnTrack)?.isEarned, true)
        XCTAssertEqual(evaluate(input(changedDay: key(12, 9))).progress(.backOnTrack)?.action, .reviewDay(key(12, 9)))
        XCTAssertEqual(evaluate(input()).progress(.backOnTrack)?.action, .openReviewHistory)
    }

    // MARK: Statements

    func testReconciledStatementsAreLiveWithoutHistory() {
        let s = AchievementStatementFact(statementId: UUID(), fingerprint: "ab12")
        let snap = evaluate(input(reconciled: [s], hasStatements: true, canRecord: false))
        XCTAssertEqual(snap.progress(.perfectMatch)?.isEarned, true)
        XCTAssertNil(snap.progress(.perfectMatch)?.earnedAt, "the moment it was first reconciled isn't known")
        XCTAssertEqual(snap.progress(.reconciliationPro)?.count, 1)
    }

    func testStatementsCountOncePerDocument() {
        let id = UUID()
        let recorded = TallyAchievementFact(key: TallyAchievementKeys.statement("AB12"), kind: .reconciledStatement, occurredAt: at(12, 1), evidenceId: id)
        let snap = evaluate(input(reconciled: [AchievementStatementFact(statementId: UUID(), fingerprint: "ab12"),
                                               AchievementStatementFact(statementId: UUID(), fingerprint: "cd34")],
                                  hasStatements: true, facts: [recorded, recorded]))
        XCTAssertEqual(snap.progress(.reconciliationPro)?.count, 2, "the re-imported document counts once")
        XCTAssertEqual(snap.progress(.perfectMatch)?.earnedAt, at(12, 1))
        let facts = TallyAchievementService.statementFacts([AchievementStatementFact(statementId: id, fingerprint: "ef56"),
                                                            AchievementStatementFact(statementId: UUID(), fingerprint: "EF56"),
                                                            AchievementStatementFact(statementId: UUID(), fingerprint: "")], now: now)
        XCTAssertEqual(facts.map(\.key), ["statement.ef56"])
    }

    func testStatementsAreOptional() {
        let p = evaluate(input(hasStatements: false)).progress(.perfectMatch)
        XCTAssertEqual(p?.availability, .needsSetup("Import a statement to work toward this. Statements are optional."))
        XCTAssertEqual(p?.action, .importStatement)
        XCTAssertEqual(evaluate(input(hasStatements: true)).progress(.perfectMatch)?.action, .reconciliationOverview)
    }

    // MARK: Check-ins

    func testCheckInsCountDifferentMonthsNotCurrencies() {
        var list = [checkIn(202607, at: at(7, 31)), checkIn(202607, "EUR", at: at(7, 30))]
        list += [202608, 202609, 202610, 202611].map { m in checkIn(m, at: at(m % 100, 28)) }
        list.append(checkIn(202613, at: at(12, 1)))  // impossible month: ignored
        var snap = evaluate(input(checkIns: list))
        XCTAssertEqual(snap.progress(.financialClarity)?.earnedAt, at(7, 30), "the first check-in")
        XCTAssertEqual(snap.progress(.monthlyMomentum)?.count, 5)
        list.append(checkIn(202612, at: at(12, 9)))
        snap = evaluate(input(checkIns: list))
        XCTAssertEqual(snap.progress(.monthlyMomentum)?.isEarned, true)
        XCTAssertEqual(snap.progress(.monthlyMomentum)?.earnedAt, at(12, 9))
    }

    // MARK: Backups and the combination

    func testDataGuardianComesOnlyFromASavedBackup() {
        XCTAssertFalse(evaluate(input()).progress(.dataGuardian)?.isEarned ?? true)
        let fact = TallyAchievementService.backupFact(day: today, now: now)
        XCTAssertEqual(fact.key, "backup.2026-12-10")
        let p = evaluate(input(facts: [fact])).progress(.dataGuardian)
        XCTAssertEqual(p?.isEarned, true)
        XCTAssertEqual(p?.earnedAt, now)
        XCTAssertFalse(evaluate(input(facts: [fact], canRecord: false)).progress(.dataGuardian)?.isEarned ?? true)
    }

    func testTheFullTallyNeedsAllFourRhythms() {
        let base = input(reviews: [reviewed(key(12, 1))], checkIns: [checkIn(202612, at: at(12, 3))],
                         facts: [weekFact(key(11, 29), at: at(12, 4))])
        var snap = evaluate(base)
        XCTAssertEqual(snap.progress(.fullTally)?.count, 3)
        XCTAssertFalse(snap.progress(.fullTally)?.isEarned ?? true)
        XCTAssertEqual(snap.progress(.fullTally)?.action, .exportBackup, "the next missing part's step")
        var withBackup = base
        withBackup.facts.append(TallyAchievementService.backupFact(day: key(12, 8), now: at(12, 8)))
        snap = evaluate(withBackup)
        XCTAssertEqual(snap.progress(.fullTally)?.isEarned, true)
        XCTAssertEqual(snap.progress(.fullTally)?.earnedAt, at(12, 8), "the latest of the four")
        XCTAssertEqual(snap.progress(.fullTally)?.evidence.map(\.value), ["Earned", "Earned", "Earned", "Earned"])
        XCTAssertFalse(snap.progress(.perfectMatch)?.isEarned ?? true, "statements aren't part of it")
        if case .comingLater = evaluate(input(canRecord: false)).progress(.fullTally)?.availability {} else { XCTFail("coming later without history") }
    }

    // MARK: Snapshot

    func testRecentAndUpcomingOrdering() {
        let snap = evaluate(input(reviews: days(key(12, 1), count: 5).map { reviewed($0) }, checkIns: [checkIn(202612, at: at(12, 9))]))
        XCTAssertEqual(snap.recent.map(\.id), [.financialClarity, .gettingStarted, .firstStitch])
        XCTAssertEqual(snap.upcoming.first?.id, .momentum, "5 of 7 is the closest")
        XCTAssertLessThanOrEqual(snap.upcoming.count, 3)
        XCTAssertFalse(snap.upcoming.contains { $0.isEarned })
        XCTAssertEqual(snap.filtered(.accuracy).map(\.id), [.perfectMatch, .reconciliationPro])
        XCTAssertEqual(snap.filtered(nil).count, 18)
    }

    func testAccessibilityValuesAreWords() {
        let snap = evaluate(input(reviews: [reviewed(key(12, 9))], canRecord: false))
        XCTAssertEqual(snap.progress(.firstStitch)?.accessibilityValue, "Earned. You reviewed your first day.")
        XCTAssertEqual(snap.progress(.momentum)?.accessibilityValue, "Locked. 1 of 7 days. Review 7 different days with Daily Tally.")
        XCTAssertTrue(snap.progress(.dataGuardian)?.accessibilityValue.hasPrefix("Not available yet.") ?? false)
    }

    // MARK: Earned facts

    func testEarnedFactsAreSilentForHistoryRestoresAndWhenCelebrationsAreOff() {
        let snap = evaluate(input(reviews: [reviewed(key(12, 9))]))
        let live = TallyAchievementService.earnedFacts(for: snap, now: now, origin: .live, celebrate: true)
        XCTAssertEqual(live.map(\.key), ["earned.first-stitch"])
        XCTAssertNil(live.first?.celebratedAt, "waiting to be celebrated")
        XCTAssertEqual(live.first?.occurredAt, at(12, 9, 12), "dated when it was reached")
        XCTAssertEqual(TallyAchievementService.earnedFacts(for: snap, now: now, origin: .live, celebrate: false).first?.celebratedAt, now)
        XCTAssertEqual(TallyAchievementService.earnedFacts(for: snap, now: now, origin: .existingHistory, celebrate: true).first?.celebratedAt, now)
        XCTAssertEqual(TallyAchievementService.earnedFacts(for: snap, now: now, origin: .restored, celebrate: true).first?.origin, .restored)
        let future = evaluate(input(reviews: [reviewed(key(12, 12))]))
        XCTAssertEqual(TallyAchievementService.earnedFacts(for: future, now: now, origin: .live, celebrate: true).first?.occurredAt, now,
                       "never dated after now")
    }

    // MARK: Restore validation

    func testFactValidationRefusesAnythingTheAppCouldNotWrite() {
        let exported = now
        let good: [TallyAchievementFact] = [
            earned(.momentum, at: at(12, 1)), weekFact(key(11, 29)),
            TallyAchievementService.comebackFact(sessionId: UUID(), events: [.catchUpSessionFinished(daysReviewed: 4)], now: at(12, 2))!,
            TallyAchievementService.recheckFact(day: key(12, 3), previous: .needsAnotherReview(.noSpending, .spendingAfterNoSpending), now: at(12, 3))!,
            TallyAchievementService.backupFact(day: key(12, 4), now: at(12, 4)),
            TallyAchievementService.statementFacts([AchievementStatementFact(statementId: UUID(), fingerprint: "0f0f")], now: at(12, 5))[0],
        ]
        for f in good { XCTAssertTrue(TallyAchievementService.isWellFormed(f, exportedAt: exported), f.key) }

        var bad: [TallyAchievementFact] = []
        var f = earned(.momentum, at: at(12, 1)); f.key = "earned.other"; bad.append(f)
        f = earned(.momentum, at: Date(timeIntervalSince1970: 0)); bad.append(f)
        f = earned(.momentum, at: exported.addingTimeInterval(3 * 86_400)); bad.append(f)
        f = earned(.momentum, at: at(12, 1)); f.ruleVersion = 0; bad.append(f)
        f = earned(.momentum, at: at(12, 1)); f.ruleVersion = TallyAchievementService.ruleVersion + 1; bad.append(f)
        f = earned(.momentum, at: at(12, 1)); f.key = "earned.momentum with space"; bad.append(f)
        f = weekFact(key(11, 29)); f.evidenceDay = key(11, 22); bad.append(f)
        f = weekFact(key(11, 29)); f.evidenceCount = -1; bad.append(f)
        f = TallyAchievementService.backupFact(day: key(12, 4), now: at(12, 4)); f.evidenceDay = nil; bad.append(f)
        f = earned(.momentum, at: at(12, 1)); f.celebratedAt = Date(timeIntervalSince1970: 0); bad.append(f)
        f = earned(.momentum, at: at(12, 1)); f.key = String(repeating: "x", count: 200); bad.append(f)
        for b in bad { XCTAssertFalse(TallyAchievementService.isWellFormed(b, exportedAt: exported), b.key) }
    }

    // MARK: Streaks

    private func streakInput(_ reviews: [AchievementReviewFact], states: [DayKey: DailyDayState], start: DayKey? = nil,
                             ring: TallyRingProgress? = nil) -> TallyStreakInput {
        TallyStreakInput(today: today, trackingStart: start ?? reviews.map(\.day).min(), reviews: reviews, states: states,
                         monthStates: states, weekRing: ring, qualifyingWeeks: nil, comebacks: nil)
    }

    private func reviewedStates(_ list: [DayKey]) -> [DayKey: DailyDayState] {
        Dictionary(uniqueKeysWithValues: list.map { ($0, DailyDayState.reviewed(.allRecorded)) })
    }

    func testTodayNeverEndsAStreakWhileItIsOpen() {
        let list = days(key(12, 5), count: 5)  // Dec 5–9
        let s = TallyStreakService.summary(streakInput(list.map { reviewed($0) }, states: reviewedStates(list)))
        XCTAssertEqual(s.currentStreak, 5)
        XCTAssertTrue(s.todayStillOpen)
        XCTAssertEqual(s.currentStreakEnd, key(12, 9))
        XCTAssertEqual(s.currentStreakStart, key(12, 5))
        XCTAssertEqual(s.gap, .trackingStart)
        XCTAssertEqual(s.streakMessage, "Today is still open. Reviewing it adds to your streak.")
    }

    func testReviewingTodayAddsToTheStreak() {
        let list = days(key(12, 5), count: 6)  // Dec 5–10
        let s = TallyStreakService.summary(streakInput(list.map { reviewed($0) }, states: reviewedStates(list)))
        XCTAssertEqual(s.currentStreak, 6)
        XCTAssertFalse(s.todayStillOpen)
        XCTAssertEqual(s.currentStreakText, "6-day streak")
    }

    func testAChangedDayIsAGapUntilItIsLookedAtAgain() {
        let list = days(key(12, 3), count: 7)  // Dec 3–9
        var states = reviewedStates(list)
        states[key(12, 6)] = .needsAnotherReview(.allRecorded, .added(1))
        let s = TallyStreakService.summary(streakInput(list.map { reviewed($0) }, states: states))
        XCTAssertEqual(s.currentStreak, 3, "Dec 7–9")
        XCTAssertEqual(s.gap, .needsAnotherLook(key(12, 6)))
        XCTAssertEqual(s.longestStreak, 7, "the longest streak counts days ever confirmed")
        XCTAssertEqual(s.lifetimeReviewedDays, 7, "a changed day still counts toward the total")
    }

    func testMissingADayOnlyEndsTheCurrentStreak() {
        let early = days(key(11, 1), count: 20)
        let recent = [key(12, 8), key(12, 9)]
        let all = early + recent
        let s = TallyStreakService.summary(streakInput(all.map { reviewed($0) }, states: reviewedStates(all)))
        XCTAssertEqual(s.currentStreak, 2)
        XCTAssertEqual(s.gap, .notReviewed(key(12, 7)))
        XCTAssertEqual(s.longestStreak, 20)
        XCTAssertEqual(s.longestStreakEnd, key(11, 20))
        XCTAssertEqual(s.lifetimeReviewedDays, 22)
        let snap = evaluate(input(reviews: all.map { reviewed($0) }))
        XCTAssertEqual(snap.progress(.momentum)?.isEarned, true, "nothing earned is taken away by a gap")
    }

    func testNoStreakYetIsWordedCalmly() {
        let s = TallyStreakService.summary(streakInput([reviewed(key(12, 1))], states: reviewedStates([key(12, 1)])))
        XCTAssertEqual(s.currentStreak, 0)
        XCTAssertEqual(s.currentStreakText, "No current streak")
        XCTAssertEqual(s.streakMessage, "Review today to start a new streak. Everything you've done before still counts.")
        let none = TallyStreakService.summary(streakInput([], states: [:]))
        XCTAssertFalse(none.hasHistory)
        XCTAssertNil(none.gap)
        XCTAssertEqual(none.streakMessage, "Review a day to start.")
    }

    func testCatchUpCountsOnceAsADayOfUse() {
        let list = days(key(11, 20), count: 20).map { reviewed($0, confirmedOn: key(12, 10)) }
        let s = TallyStreakService.summary(streakInput(list, states: reviewedStates(list.map(\.day))))
        XCTAssertEqual(s.lifetimeReviewedDays, 20)
        XCTAssertEqual(s.reviewActivityDays, 1, "twenty days caught up in one evening is one day of use")
        XCTAssertEqual(s.currentStreak, 20, "caught-up days join the streak once reviewed")
    }

    func testMonthHistoryNeverCountsDaysBeforeTheStart() {
        let list = days(key(10, 15), count: 10)
        let history = TallyStreakService.monthHistory(confirmed: Set(list), trackingStart: key(10, 15), today: today, months: 12)
        XCTAssertEqual(history.map(\.month), [key(10, 1), key(11, 1), key(12, 1)])
        XCTAssertEqual(history[0].trackedDays, 17, "Oct 15–31")
        XCTAssertEqual(history[0].reviewedDays, 10)
        XCTAssertEqual(history[1].trackedDays, 30)
        XCTAssertEqual(history[2].trackedDays, 10, "Dec 1–10, never future days")
        XCTAssertEqual(history[1].fraction, 0)
        XCTAssertTrue(TallyStreakService.monthHistory(confirmed: [], trackingStart: nil, today: today, months: 12).isEmpty)
    }

    func testCandidateRunBoundsWhatTheLoaderReads() {
        let confirmed = Set(days(key(12, 1), count: 9) + days(key(11, 1), count: 3))
        let run = TallyStreakService.candidateRun(confirmed: confirmed, end: key(12, 9))
        XCTAssertEqual(run?.start, key(12, 1))
        XCTAssertEqual(run?.length, 9)
        XCTAssertNil(TallyStreakService.candidateRun(confirmed: confirmed, end: key(12, 10)))
        XCTAssertEqual(TallyStreakService.streakEnd(today: today, todayState: .inProgress), key(12, 9))
        XCTAssertEqual(TallyStreakService.streakEnd(today: today, todayState: .reviewed(.noActivity)), today)
    }

    func testWeekFiguresComeFromTheRing() {
        let list = days(key(12, 6), count: 4)
        let ring = TallyRingsService.dailyReview(TallyRingsInput(today: today, firstWeekday: 1, weeklyGoal: 5, trackingStart: key(12, 1),
                                                                 weekStates: reviewedStates(list), statements: [], checkIns: [], preferredCurrency: "USD"))
        let s = TallyStreakService.summary(streakInput(list.map { reviewed($0) }, states: reviewedStates(list), start: key(12, 1), ring: ring))
        XCTAssertEqual(s.weekReviewed, 4)
        XCTAssertEqual(s.weekEligible, 5)
        XCTAssertEqual(s.weekGoal?.target, 5)
        XCTAssertEqual(s.weekGoal?.remainingNeeded, 1)
        XCTAssertEqual(s.monthCoverage.reviewedDays, 4)
    }

    // MARK: Center

    private func preferences() throws -> TallyAchievementPreferences {
        let name = "TallyAchievements-\(UUID().uuidString)"
        suites.append(name)
        return TallyAchievementPreferences(defaults: try XCTUnwrap(UserDefaults(suiteName: name)))
    }

    private func load(_ i: TallyAchievementInput, ring: TallyRingProgress? = nil) -> TallyAchievementLoad {
        let r = ring ?? TallyRingsService.dailyReview(TallyRingsInput(today: today, firstWeekday: 1, weeklyGoal: nil, trackingStart: nil, weekStates: [:],
                                                                      statements: [], checkIns: [], preferredCurrency: "USD"))
        return TallyAchievementLoad(achievements: i, streaks: streakInput(i.reviews, states: reviewedStates(i.reviews.filter(\.wasConfirmed).map(\.day))),
                                    weekRing: r)
    }

    func testFirstRunIsHistoryThenNewUnlocksAreQueued() throws {
        let store = InMemoryAchievementRecordStore(isDurable: true)
        let center = TallyAchievementCenter(store: store, preferences: try preferences())
        var i = input(reviews: days(key(12, 1), count: 3).map { reviewed($0) })
        center.apply(load(i), now: now)
        XCTAssertEqual(center.snapshot?.earnedCount, 2)
        XCTAssertTrue(center.pending.isEmpty, "achievements already earned before this version aren't celebrated")
        XCTAssertEqual(store.allFacts().filter { $0.kind == .earned }.map(\.origin), [.existingHistory, .existingHistory])

        i.reviews = days(key(12, 1), count: 7).map { reviewed($0) }
        i.facts = store.allFacts()
        center.apply(load(i), now: now)
        XCTAssertEqual(center.pending, [.momentum])
        XCTAssertEqual(store.allFacts().first { $0.achievement == .momentum }?.origin, .live)
    }

    func testCelebrationsShowOnlyWhenIdleOnceAndAsOneDigest() throws {
        let store = InMemoryAchievementRecordStore(isDurable: true)
        let prefs = try preferences()
        prefs.setBaselineRuleVersion(TallyAchievementService.ruleVersion)
        let center = TallyAchievementCenter(store: store, preferences: prefs)
        center.apply(load(input(reviews: days(key(12, 1), count: 3).map { reviewed($0) })), now: now)
        XCTAssertEqual(center.pending, [.firstStitch, .gettingStarted])
        center.presentIfReady(isIdle: false)
        XCTAssertNil(center.presented, "never over a sheet, the lock or a warning")
        center.presentIfReady(isIdle: true)
        XCTAssertEqual(center.presented?.achievements, [.firstStitch, .gettingStarted])
        XCTAssertEqual(center.presented?.headline, "2 achievements earned")
        center.finishCelebration(now: now)
        XCTAssertNil(center.presented)
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertTrue(store.allFacts().allSatisfy { $0.celebratedAt != nil })
        center.apply(load(input(reviews: days(key(12, 1), count: 3).map { reviewed($0) }, facts: store.allFacts())), now: now)
        center.presentIfReady(isIdle: true)
        XCTAssertNil(center.presented, "shown once")
    }

    func testTurningCelebrationsOffMarksWaitingUnlocksShown() throws {
        let store = InMemoryAchievementRecordStore(isDurable: true)
        let prefs = try preferences()
        prefs.setBaselineRuleVersion(TallyAchievementService.ruleVersion)
        let center = TallyAchievementCenter(store: store, preferences: prefs)
        center.apply(load(input(reviews: [reviewed(key(12, 9))])), now: now)
        XCTAssertEqual(center.pending, [.firstStitch])
        center.setCelebrationsEnabled(false, now: now)
        XCTAssertTrue(center.pending.isEmpty)
        XCTAssertFalse(prefs.celebrationsEnabled)
        center.presentIfReady(isIdle: true)
        XCTAssertNil(center.presented)
        center.apply(load(input(reviews: days(key(12, 1), count: 3).map { reviewed($0) }, facts: store.allFacts())), now: now)
        XCTAssertEqual(center.snapshot?.progress(.gettingStarted)?.isEarned, true, "still earned and listed")
        XCTAssertTrue(center.pending.isEmpty)
        center.setHapticsEnabled(false)
        XCTAssertFalse(prefs.hapticsEnabled)
    }

    func testAStoreThatDoesNotLastNeverRecelebratesAndIgnoresEvents() throws {
        let prefs = try preferences()
        prefs.setBaselineRuleVersion(TallyAchievementService.ruleVersion)
        let reviews = days(key(12, 1), count: 3).map { reviewed($0) }
        let first = TallyAchievementCenter(store: InMemoryAchievementRecordStore(), preferences: prefs)
        first.apply(load(input(reviews: reviews, canRecord: false)), now: now)
        XCTAssertTrue(first.pending.isEmpty, "the first evaluation of a launch is history")
        first.didExportEncryptedBackup(now: now, calendar: utc)
        first.didFinishCatchUp(sessionId: UUID(), events: [.catchUpSessionFinished(daysReviewed: 5)], now: now)
        XCTAssertEqual(first.factGeneration, 0, "nothing recorded where it couldn't be kept")
        // A new launch with the same records.
        let second = TallyAchievementCenter(store: InMemoryAchievementRecordStore(), preferences: prefs)
        second.apply(load(input(reviews: reviews, canRecord: false)), now: now)
        XCTAssertTrue(second.pending.isEmpty)
        second.apply(load(input(reviews: reviews + [reviewed(key(12, 4)), reviewed(key(12, 5)), reviewed(key(12, 6)), reviewed(key(12, 7))],
                                canRecord: false)), now: now)
        XCTAssertEqual(second.pending, [.momentum], "new during the launch is celebrated")
    }

    func testRecordingIsIdempotentAndEventsBumpTheKey() throws {
        let store = InMemoryAchievementRecordStore(isDurable: true)
        let center = TallyAchievementCenter(store: store, preferences: try preferences())
        let session = UUID()
        center.didFinishCatchUp(sessionId: session, events: [.catchUpSessionFinished(daysReviewed: 4)], now: now)
        center.didFinishCatchUp(sessionId: session, events: [.catchUpSessionFinished(daysReviewed: 4)], now: now)
        XCTAssertEqual(center.factGeneration, 1, "the same session is recorded once")
        center.didConfirmReview(DailyConfirmation(day: key(12, 8), previous: .reviewed(.allRecorded)), now: now)
        XCTAssertEqual(center.factGeneration, 1)
        center.didConfirmReview(DailyConfirmation(day: key(12, 8), previous: .needsAnotherReview(.allRecorded, .removed(1))), now: now)
        center.didConfirmReview(DailyConfirmation(day: key(12, 8), previous: .needsAnotherReview(.allRecorded, .changed)), now: now)
        center.didExportEncryptedBackup(now: now, calendar: utc)
        center.didExportEncryptedBackup(now: now.addingTimeInterval(60), calendar: utc)
        XCTAssertEqual(store.allFacts().map(\.kind).sorted { $0.rawValue < $1.rawValue }, [.changedDayReviewed, .comeback, .encryptedBackup])
        XCTAssertEqual(center.factGeneration, 3)
    }

    func testWeekAndStatementFactsAreRecordedWhileEvaluating() throws {
        let store = InMemoryAchievementRecordStore(isDurable: true)
        let prefs = try preferences()
        prefs.setBaselineRuleVersion(TallyAchievementService.ruleVersion)
        let center = TallyAchievementCenter(store: store, preferences: prefs)
        let week = days(key(12, 6), count: 5)
        let ring = TallyRingsService.dailyReview(TallyRingsInput(today: today, firstWeekday: 1, weeklyGoal: 5, trackingStart: key(12, 1),
                                                                 weekStates: reviewedStates(week), statements: [], checkIns: [], preferredCurrency: "USD"))
        let i = input(reviews: week.map { reviewed($0) }, reconciled: [AchievementStatementFact(statementId: UUID(), fingerprint: "aa")], hasStatements: true)
        center.apply(load(i, ring: ring), now: now)
        XCTAssertEqual(Set(store.allFacts().filter { $0.kind != .earned }.map(\.key)), ["week.2026-12-06", "statement.aa"])
        XCTAssertEqual(center.snapshot?.progress(.weeklyRhythm)?.isEarned, true)
        XCTAssertEqual(center.snapshot?.progress(.perfectMatch)?.earnedAt, now, "dated when first seen reconciled")
        XCTAssertEqual(center.streaks?.qualifyingWeeks, 1)
        XCTAssertEqual(center.streaks?.comebacks, 0)
        XCTAssertEqual(Set(center.pending), [.firstStitch, .gettingStarted, .weeklyRhythm, .perfectMatch])
    }

    func testRestoreIsSilentAndResetClearsEverything() throws {
        let store = InMemoryAchievementRecordStore(isDurable: true)
        let prefs = try preferences()
        prefs.setBaselineRuleVersion(TallyAchievementService.ruleVersion)
        prefs.setHapticsEnabled(false)
        let center = TallyAchievementCenter(store: store, preferences: prefs)
        center.prepareForRestore()
        center.apply(load(input(reviews: days(key(11, 1), count: 30).map { reviewed($0) })), now: now)
        XCTAssertTrue(center.pending.isEmpty, "restored achievements don't replay")
        XCTAssertTrue(store.allFacts().allSatisfy { $0.origin == .restored && $0.celebratedAt != nil })
        center.reset()
        XCTAssertTrue(store.allFacts().isEmpty)
        XCTAssertNil(center.snapshot)
        XCTAssertNil(center.streaks)
        XCTAssertTrue(center.hapticsEnabled, "preferences are back to their defaults")
        for k in [TallyAchievementPreferences.celebrationsKey, TallyAchievementPreferences.hapticsKey, TallyAchievementPreferences.baselineKey] {
            XCTAssertNil(prefs.defaults.object(forKey: k), k)
        }
    }

    func testRefreshRecalculatesOnlyWhenItsKeyChanges() throws {
        let center = TallyAchievementCenter(store: InMemoryAchievementRecordStore(isDurable: true), preferences: try preferences())
        var loads = 0
        let k = TallyAchievementCenter.Key(saveGeneration: 0, factGeneration: 0, day: today, transactionCount: 3, weeklyGoal: 5, firstWeekday: 1)
        let make: () throws -> TallyAchievementLoad = { loads += 1; return self.load(self.input()) }
        center.refresh(key: k, now: now, load: make)
        center.refresh(key: k, now: now, load: make)
        XCTAssertEqual(loads, 1, "an ordinary redraw reads nothing")
        var changed = k
        changed.saveGeneration = 1
        center.refresh(key: changed, now: now, load: make)
        XCTAssertEqual(loads, 2)
        struct Failure: Error {}
        var other = changed
        other.day = today.adding(days: 1)
        center.refresh(key: other, now: now) { throw Failure() }
        XCTAssertNotNil(center.snapshot, "a failed read keeps what was shown")
        center.refresh(key: other, now: now, load: make)
        XCTAssertEqual(loads, 3, "and tries again")
    }

    func testReplayChangesNothing() throws {
        let store = InMemoryAchievementRecordStore(isDurable: true)
        let prefs = try preferences()
        prefs.setBaselineRuleVersion(TallyAchievementService.ruleVersion)
        let center = TallyAchievementCenter(store: store, preferences: prefs)
        center.apply(load(input(reviews: [reviewed(key(12, 9))])), now: now)
        center.presentIfReady(isIdle: true)
        center.finishCelebration(now: now)
        let before = store.allFacts()
        let replay = TallyCelebrationDigest(achievements: [.firstStitch], isReplay: true)
        XCTAssertEqual(replay.headline, "Achievement earned")
        XCTAssertEqual(replay.message, "First Stitch: You reviewed your first day.")
        XCTAssertEqual(store.allFacts(), before)
        XCTAssertEqual(TallyCelebrationDigest(achievements: [.momentum, .firstStitch, .dataGuardian]).message,
                       "Including Momentum. Small habits, a clearer picture.")
    }

    func testInMemoryStoreCapsFactsButAlwaysKeepsEarnedOnes() {
        let store = InMemoryAchievementRecordStore(isDurable: true)
        let many = (0..<TallyAchievementService.maximumEventFacts).map { i in
            TallyAchievementFact(key: "backup.\(key(1, 1, year: 2000).adding(days: i).string)", kind: .encryptedBackup, occurredAt: now,
                                 evidenceDay: key(1, 1, year: 2000).adding(days: i))
        }
        XCTAssertEqual(store.insert(many), TallyAchievementService.maximumEventFacts)
        XCTAssertEqual(TallyAchievementService.maximumEventFacts + TallyAchievementID.allCases.count, TallyAchievementService.maximumFacts,
                       "room is kept for one earned fact per achievement")
        XCTAssertEqual(store.insert([TallyAchievementService.backupFact(day: today, now: now)]), 0, "facts stop at the cap")
        XCTAssertEqual(store.insert([earned(.dataGuardian, at: now)]), 1, "an earned achievement is always kept")
        XCTAssertEqual(store.insert(many.prefix(3).map { $0 }), 0, "existing keys change nothing")
    }
}
