import Foundation
import XCTest
@testable import TallySeam

/// What the widgets say and when: hidden amounts never reach the words, the picture or VoiceOver, figures belong to their
/// own day, and midnight, a new month and another time zone are followed. Synthetic data only.
final class WidgetGlanceTests: XCTestCase {
    private func calendar(_ zone: String = "America/Chicago") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0, in zone: String = "America/Chicago") -> Date {
        calendar(zone).date(from: DateComponents(year: 2027, month: month, day: day, hour: hour, minute: minute))!
    }

    private func allowance(_ status: String = "onTrack", daysLeft: Int = 2, left: Int64? = 12_050, daily: Int64? = 24_100) -> TallyGlance.Allowance {
        TallyGlance.Allowance(currencyCode: "USD", status: status, daysLeft: daysLeft, leftTodayMinorUnits: left, dailyAllowanceMinorUnits: daily)
    }

    private let rings = [
        TallyGlance.Ring(id: "dailyReview", title: "Daily Review", symbol: "sun.horizon.fill", completed: 3, total: 4, isComplete: false),
        TallyGlance.Ring(id: "statementReconciliation", title: "Statements", symbol: "doc.text.magnifyingglass", completed: nil, total: nil, isComplete: false),
        TallyGlance.Ring(id: "balanceReview", title: "Balance Check-In", symbol: "scalemass.fill", completed: 1, total: 1, isComplete: true),
    ]

    /// 30 March, with 31 March and 1 April to follow.
    private func glance(amountsShown: Bool = true, lock: Bool = false) -> TallyGlance {
        TallyGlance(generatedAt: date(3, 30, 15), day: "2027-03-30", appLockOn: lock, amountsShown: amountsShown, allowance: allowance(), rings: rings,
                    inboxCount: 2,
                    upcoming: [.init(day: "2027-03-31", allowance: allowance(daysLeft: 1, left: 30_800, daily: 30_800), rings: rings),
                               .init(day: "2027-04-01", allowance: allowance(daysLeft: 30, left: 10_333, daily: 10_333), rings: rings)])
    }

    /// As the iPhone's region writes it, so the tests hold in any.
    private func money(_ minor: UInt64, _ code: String = "USD") -> String { GlanceMoney.text(minor, code) }

    private func state(_ glance: TallyGlance?, at date: Date, zone: String = "America/Chicago", isAvailable: Bool = true) -> GlanceState {
        .at(date, glance: glance, isAvailable: isAvailable, calendar: calendar(zone))
    }

    // MARK: The right day

    func testAtMidnightAWidgetMovesOnByItselfAndInTheEndAsksForTheApp() {
        let plan = GlanceTimeline.plan(glance: glance(), isAvailable: true, now: date(3, 30, 15), calendar: calendar())
        XCTAssertEqual(plan.moments.map(\.date), [date(3, 30, 15), date(3, 31), date(4, 1), date(4, 2)])
        XCTAssertEqual(plan.askAgain, date(3, 31), "asked again every midnight, so a new time zone is noticed within the day")
        let faces = plan.moments.map { AllowanceFace($0.state) }
        XCTAssertEqual(faces.map(\.daysLeft), [2, 1, 30, nil], "the new month brings its own days")
        XCTAssertEqual(faces.map(\.amount), [money(12_050), money(30_800), money(10_333), nil], "and its own amounts")
        XCTAssertEqual(plan.moments.last?.state, .outOfDate)
        XCTAssertEqual(faces.last?.headline, "Open TallySeam to update")
    }

    func testAStaleGlanceSaysNothingAboutMoneyOrRings() {
        let later = state(glance(), at: date(4, 9, 12))
        XCTAssertEqual(later, .outOfDate)
        XCTAssertNil(AllowanceFace(later).amount)
        XCTAssertNil(AllowanceFace(later).spentShare)
        XCTAssertFalse(AllowanceFace(later).spoken.contains("$"))
        XCTAssertTrue(RingsFace(later).rings.isEmpty)
        XCTAssertEqual(state(glance(), at: date(3, 29, 12)), .outOfDate, "nor after the clock was set back")
    }

    func testAnotherTimeZoneIsAnotherDay() {
        // 11:30 PM in Chicago on the 30th is already the 31st in Kolkata.
        let night = date(3, 30, 23, 30)
        XCTAssertEqual(AllowanceFace(state(glance(), at: night)).daysLeft, 2)
        XCTAssertEqual(AllowanceFace(state(glance(), at: night, zone: "Asia/Kolkata")).daysLeft, 1)
        // Written on the 30th just after midnight in Kolkata, read in Chicago where it is still the 29th.
        let early = date(3, 30, 0, 30, in: "Asia/Kolkata")
        XCTAssertEqual(state(glance(), at: early, zone: "Asia/Kolkata").isReady, true)
        XCTAssertEqual(state(glance(), at: early), .outOfDate)
        let plan = GlanceTimeline.plan(glance: glance(), isAvailable: true, now: night, calendar: calendar("Asia/Kolkata"))
        XCTAssertEqual(plan.moments.map(\.date), [night, date(4, 1, in: "Asia/Kolkata"), date(4, 2, in: "Asia/Kolkata")])
    }

    func testAMidnightThatDoesNotExistStillStartsTheDay() {
        // In Havana the clocks go from 0:00 to 1:00 on 14 March 2027.
        let c = calendar("America/Havana")
        let next = GlanceTimeline.nextMidnight(after: date(3, 13, 12, in: "America/Havana"), calendar: c)
        XCTAssertEqual(TallyGlance.dayString(for: next, calendar: c), "2027-03-14")
        XCTAssertEqual(TallyGlance.dayString(for: next.addingTimeInterval(-1), calendar: c), "2027-03-13")
        XCTAssertGreaterThan(next, date(3, 13, 12, in: "America/Havana"))
    }

    func testNothingToFollowMeansOneMoment() {
        let now = date(3, 30, 15)
        for (glance, isAvailable, expected) in [(nil, true, GlanceState.notReady), (glance(), false, .unavailable), (self.glance(lock: true), true, .actionsOnly)] {
            let plan = GlanceTimeline.plan(glance: glance, isAvailable: isAvailable, now: now, calendar: calendar())
            XCTAssertEqual(plan.moments.map(\.state), [expected])
        }
        XCTAssertEqual(state(.placeholder(now: now), at: now), .notReady)
    }

    // MARK: The app lock and hidden amounts

    func testTheAppLockHoldsOnAnyDayAndHidesEverything() {
        let locked = state(glance(lock: true), at: date(6, 1))
        XCTAssertEqual(locked, .actionsOnly)
        let allowance = AllowanceFace(locked), rings = RingsFace(locked)
        XCTAssertEqual(allowance.spoken, "Daily Allowance. Open Daily Allowance. What you record stays inside TallySeam.")
        XCTAssertNil(allowance.amount)
        XCTAssertNil(allowance.daysLeft)
        XCTAssertTrue(rings.rings.isEmpty)
        XCTAssertEqual(rings.spoken, "Tally Rings. Open Tally Rings. What you record stays inside TallySeam.")
    }

    func testAHiddenAmountIsNowhereInTheWidget() {
        // The figures are in the file, as if someone had put them there: the rules still take them out.
        let face = AllowanceFace(state(glance(amountsShown: false), at: date(3, 30, 15)))
        XCTAssertNil(face.amount)
        XCTAssertNil(face.perDay)
        XCTAssertNil(face.spentShare, "a bar would give the amount away as well")
        XCTAssertEqual(face.headline, "On track today")
        XCTAssertEqual(face.spoken, "Daily Allowance. On track today. 2 days left this month")
        for words in [face.spoken, face.short, face.headline, face.detail ?? ""] {
            XCTAssertFalse(words.contains("$") || words.contains("120") || words.contains("241"), words)
        }
        let tomorrow = AllowanceFace(state(glance(amountsShown: false), at: date(3, 31, 8)))
        XCTAssertNil(tomorrow.amount, "the coming days follow the same rule")
        XCTAssertFalse(tomorrow.spoken.contains("$"))
    }

    func testOnALockedIPhoneTheCoveredWidgetSaysNothing() {
        let face = AllowanceFace(state(glance(), at: date(3, 30, 15)), isCovered: true)
        XCTAssertEqual(face.spoken, "Daily Allowance. Hidden while locked")
        XCTAssertNil(face.amount)
        XCTAssertNil(face.daysLeft)
        XCTAssertNil(face.spentShare)
        XCTAssertEqual(face.tone, .quiet, "not even whether today is on track")
    }

    func testTheRulesReachTheComingDays() {
        XCTAssertNil(glance(lock: true).applyingPrivacyRules().upcoming)
        let hidden = glance(amountsShown: false).applyingPrivacyRules().upcoming ?? []
        XCTAssertEqual(hidden.count, 2)
        for day in hidden {
            XCTAssertNil(day.allowance?.leftTodayMinorUnits)
            XCTAssertNil(day.allowance?.dailyAllowanceMinorUnits)
        }
        var long = glance()
        long.upcoming = Array(repeating: long.upcoming![0], count: 40)
        XCTAssertEqual(long.applyingPrivacyRules().upcoming?.count, TallyGlance.upcomingDays)
    }

    func testAmountsNeedTheChoiceAndNothingHiddenInTheApp() {
        func amounts(_ show: Bool, _ income: Bool = false, _ worth: Bool = false, _ background: Bool = false) -> WidgetAmounts {
            WidgetAmounts(showAmounts: show, hidesIncome: income, hidesNetWorth: worth, hidesInBackground: background)
        }
        XCTAssertEqual(amounts(false), .off)
        XCTAssertEqual(amounts(false, true, true, true), .off)
        XCTAssertEqual(amounts(true), .shown)
        XCTAssertEqual(amounts(true, true), .hiddenByPrivacyOptions)
        XCTAssertEqual(amounts(true, false, true), .hiddenByPrivacyOptions)
        XCTAssertEqual(amounts(true, false, false, true), .hiddenByPrivacyOptions)
    }

    // MARK: Words

    func testTheStatesOfTheAllowance() {
        func face(_ a: TallyGlance.Allowance?) -> AllowanceFace {
            var g = glance()
            g.allowance = a
            return AllowanceFace(state(g, at: date(3, 30, 15)))
        }
        let onTrack = face(allowance())
        XCTAssertEqual(onTrack.headline, "Left to spend today")
        XCTAssertEqual(onTrack.perDay, "\(money(24_100)) a day")
        XCTAssertEqual(onTrack.spentShare ?? -1, 0.5, accuracy: 0.001)
        XCTAssertEqual(onTrack.short, "\(money(12_050)) left today")
        XCTAssertEqual(onTrack.spoken, "Daily Allowance. \(money(12_050)) left to spend today. \(money(24_100)) a day. 2 days left this month")

        let over = face(allowance("overToday", left: -1_500))
        XCTAssertEqual(over.amount, money(1_500), "the words say that it is over, not a minus sign")
        XCTAssertEqual(over.headline, "Over today's allowance")
        XCTAssertEqual(over.spentShare, 1)

        let usedUp = face(allowance("budgetUsedUp", daysLeft: 1, left: -9_900, daily: 0))
        XCTAssertEqual(usedUp.amount, money(0), "nothing is left, whatever was spent today")
        XCTAssertNil(usedUp.perDay)
        XCTAssertNil(usedUp.spentShare)
        XCTAssertEqual(usedUp.spoken, "Daily Allowance. Budget used up. Last day of the month")

        let none = face(nil)
        XCTAssertEqual(none.headline, "Set an overall budget")
        XCTAssertNil(none.daysLeft)
        XCTAssertEqual(Set([onTrack, over, usedUp, none].map(\.stateSymbol)).count, 4, "each state has a symbol of its own")
        XCTAssertEqual(face(TallyGlance.Allowance(currencyCode: "JPY", status: "onTrack", daysLeft: 3, leftTodayMinorUnits: 1_200,
                                                  dailyAllowanceMinorUnits: 1_200)).amount?.filter(\.isNumber), "1200", "no decimals where there are none")
    }

    /// The widget and the app never disagree about an amount or where its decimal point is.
    func testAmountsAreWrittenAsInTheApp() {
        for code in ["USD", "EUR", "GBP", "INR", "JPY", "KRW", "ISK", "KWD", "BHD", "IQD", "LYD", "CLP"] {
            for minor: Int64 in [0, 5, 1_200, 1_234_567] {
                XCTAssertEqual(GlanceMoney.text(minor.magnitude, code), CurrencyMath.format(minor, currencyCode: code), code)
            }
        }
    }

    func testTheStatesOfTheRings() {
        let face = RingsFace(state(glance(), at: date(3, 30, 15)))
        XCTAssertEqual(face.headline, "1 of 3 done")
        XCTAssertEqual(face.rows.map(\.count), ["3 of 4", "Not started", "Done"])
        XCTAssertEqual(face.spoken, "Tally Rings. 1 of 3 done. Daily Review, 3 of 4. Statements, not started. Balance Check-In, done")
        var g = glance()
        g.rings = [rings[1]]
        XCTAssertEqual(RingsFace(state(g, at: date(3, 30, 15))).headline, "Not started yet")
        g.rings = []
        XCTAssertEqual(RingsFace(state(g, at: date(3, 30, 15))).headline, "Not started yet")
        g.rings = [rings[2]]
        XCTAssertEqual(RingsFace(state(g, at: date(3, 30, 15))).headline, "All done")
    }

    func testTheGalleryExampleHasNoAmount() {
        let sample = GlanceState.at(date(3, 30), glance: .sample(now: date(3, 30), calendar: calendar()), isAvailable: true, calendar: calendar())
        XCTAssertTrue(sample.isReady)
        XCTAssertNil(AllowanceFace(sample).amount)
    }

    // MARK: What changed

    func testOnlyWhatIsSaidCounts() {
        var later = glance()
        later.generatedAt = date(3, 30, 22)
        XCTAssertTrue(later.saysTheSame(as: glance()))
        later.inboxCount = 3
        XCTAssertFalse(later.saysTheSame(as: glance()))
        XCTAssertFalse(glance().saysTheSame(as: nil))
    }

    func testAGlanceFromAnEarlierVersionIsStillRead() throws {
        let json = #"{"allowance":{"currencyCode":"USD","daysLeft":2,"status":"onTrack"},"amountsShown":false,"appLockOn":false,"day":"2027-03-30","generatedAt":0,"rings":[],"version":1}"#
        let old = try JSONDecoder().decode(TallyGlance.self, from: Data(json.utf8))
        XCTAssertNil(old.upcoming)
        XCTAssertTrue(state(old, at: date(3, 30, 9)).isReady)
        XCTAssertEqual(state(old, at: date(3, 31)), .outOfDate)
    }

    func testAFullGlanceIsSmall() throws {
        XCTAssertLessThan(try JSONEncoder().encode(glance()).count, TallyGlanceStore.maximumBytes / 4)
    }
}
