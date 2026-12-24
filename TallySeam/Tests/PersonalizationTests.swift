import Foundation
import XCTest
@testable import TallySeam

/// Names, goals, Home's order and the choices of Getting Started, without a store. Synthetic data only.
final class PersonalizationTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "PersonalizationTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private static let chicago: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date { Self.chicago.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }

    // MARK: Names

    func testNamesFromAroundTheWorldAreKeptAsTyped() {
        for name in ["Aravind", "Siobhán O’Brien", "Jean-Luc", "José María de la Cruz", "李小龍", "محمد علي", "Наталья", "அரவிந்த்", "👨‍👩‍👧 Mum", "D'Arcy"] {
            XCTAssertEqual(PersonName.clean(name), name)
            XCTAssertFalse(PersonName.initials(name).isEmpty, name)
        }
    }

    func testNamesAreOneShortLineWithoutTricks() {
        XCTAssertEqual(PersonName.clean("  Sam \n\t Rivera  "), "Sam Rivera")
        XCTAssertEqual(PersonName.clean(" \n "), "")
        XCTAssertEqual(PersonName.clean("Sam\u{202E}reviR"), "SamreviR", "nothing may turn the text around it")
        XCTAssertEqual(PersonName.clean(String(repeating: "é", count: 60)).count, PersonName.maximumLength)
        // Cut between characters, never inside one.
        XCTAssertEqual(PersonName.clean(String(repeating: "👨‍👩‍👧", count: 50)), String(repeating: "👨‍👩‍👧", count: 40))
    }

    func testInitialsAndTheGreeting() {
        XCTAssertEqual(PersonName.initials("sam de la rivera"), "SR")
        XCTAssertEqual(PersonName.initials("Sam"), "S")
        XCTAssertEqual(PersonName.initials("—"), "")
        XCTAssertEqual(HomeGreeting.text(name: "Sam Rivera", hour: 9), "Good morning, Sam")
        XCTAssertEqual(HomeGreeting.text(name: "Dr. Lee", hour: 14), "Good afternoon, Dr. Lee")
        XCTAssertEqual(HomeGreeting.text(name: "Sam", hour: 19), "Good evening, Sam")
        XCTAssertEqual(HomeGreeting.text(name: "Sam", hour: 2), "Welcome back, Sam")
        XCTAssertNil(HomeGreeting.text(name: "  ", hour: 9), "nobody is greeted without a name")
    }

    func testSharingANameIsOffUntilItIsTurnedOnAndGoesWithTheName() {
        let profile = UserProfile(defaults: defaults)
        profile.setDisplayName(" Sam ")
        XCTAssertEqual(profile.displayName, "Sam")
        XCTAssertNil(profile.sharingName)
        profile.setIncludesNameWhenSharing(true)
        XCTAssertEqual(profile.sharingName, "Sam")
        profile.removeName()
        XCTAssertEqual(profile.displayName, "")
        profile.setDisplayName("Alex")
        XCTAssertNil(profile.sharingName, "a new name isn't shared because the old one was")
        XCTAssertNil(SharingAttribution.sharedBy(nil))
        XCTAssertNil(SharingAttribution.sharedBy("  "))
        XCTAssertEqual(SharingAttribution.sharedBy("Sam"), "Shared by Sam")
    }

    // MARK: Home

    func testHomeHidesNothingAndOnlyTheGoalsMoveIt() {
        XCTAssertEqual(HomeLayout.sections(for: []), [.allowance, .budgets, .netWorth, .bills, .recent, .spending, .cashFlow, .owedToMe])
        for goal in FinancialFocus.allCases {
            XCTAssertEqual(Set(HomeLayout.sections(for: [goal])), Set(HomeSection.allCases), goal.rawValue)
            XCTAssertEqual(HomeLayout.sections(for: [goal]).count, HomeSection.allCases.count)
            XCTAssertEqual(HomeLayout.sections(for: [goal]), HomeLayout.sections(for: [goal]))
        }
        XCTAssertEqual(HomeLayout.sections(for: [.billsAndSubscriptions]).first, .bills)
        XCTAssertEqual(HomeLayout.sections(for: [.netWorth, .understandFinances]).prefix(2), [.netWorth, .cashFlow])
        XCTAssertTrue(HomeLayout.shortcuts(for: []).isEmpty)
        let all = HomeLayout.shortcuts(for: Set(FinancialFocus.allCases))
        XCTAssertEqual(all.count, HomeLayout.maximumShortcuts)
        XCTAssertEqual(Set(all).count, all.count)
    }

    func testGoalsAreRememberedAndUnknownOnesDropped() {
        let store = PersonalizationStore(defaults: defaults)
        store.setGoals([.saveMore, .netWorth])
        XCTAssertEqual(PersonalizationStore(defaults: defaults).goals, [.saveMore, .netWorth])
        XCTAssertEqual(FinancialFocus.decode("saveMore,winTheLottery"), [.saveMore])
    }

    func testTheSetupListEndsWhenItIsDoneDeclinedOrHidden() {
        let store = PersonalizationStore(defaults: defaults)
        XCTAssertEqual(PersonalizationStore.open(guidance: store.guidance, declined: [], done: []), [], "an update doesn't bring a list")
        store.startGuidance()
        store.decline(.billReminders)
        XCTAssertEqual(PersonalizationStore.open(guidance: store.guidance, declined: store.declined, done: [.budget]), [.paymentMethod, .firstStatement])
        store.dismissGuidance()
        store.startGuidance()
        XCTAssertEqual(store.guidance, .dismissed, "opening the guide again doesn't bring it back")
        store.reset()
        XCTAssertEqual(store.guidance, .notStarted)
        XCTAssertEqual(store.declined, [])
    }

    // MARK: Budget

    private let monthlyId = UUID()

    private func saved(_ amount: Int64 = 200_000, _ code: String = "USD", category: UUID? = nil, id: UUID? = nil) -> BudgetRecord {
        BudgetRecord(id: id ?? monthlyId, categoryId: category, amountMinorUnits: amount, currencyCode: code, effectiveStartMonth: date(2026, 1, 1), isActive: true)
    }

    func testThePreviewIsTheAppsOwnAllowance() throws {
        let preview = try XCTUnwrap(SetupBudgetPreview(monthlyMinorUnits: 250_000, currency: "USD", now: date(2026, 12, 23), calendar: Self.chicago))
        XCTAssertEqual(preview.perDayMinorUnits, 8_064)
        XCTAssertEqual(preview.days, 31)
        XCTAssertTrue(preview.explanation(calendar: Self.chicago, locale: Locale(identifier: "en_US")).contains("31 days of December"))
        XCTAssertEqual(SetupBudgetPreview(monthlyMinorUnits: 250_000, currency: "USD", now: date(2028, 2, 10), calendar: Self.chicago)?.days, 29)
        XCTAssertNil(SetupBudgetPreview(monthlyMinorUnits: 0, currency: "USD", now: date(2026, 12, 23), calendar: Self.chicago))
        // Yen have no decimals, dinars three.
        XCTAssertEqual(SetupBudgetPreview(monthlyMinorUnits: 310_000, currency: "JPY", now: date(2026, 12, 23), calendar: Self.chicago)?.perDayMinorUnits, 10_000)
    }

    func testAnAmountHasItsCurrencysDecimals() {
        var b = SetupBudget()
        b.toggleMonthly(currency: "JPY")
        b.monthlyText = "300000"
        XCTAssertEqual(b.monthlyAmount(currency: "JPY"), 300_000)
        b.monthlyText = "300000.5"
        XCTAssertEqual(b.problem(currency: "JPY"), .amount(decimals: 0))
        b.monthlyText = "2500.50"
        XCTAssertEqual(b.monthlyAmount(currency: "USD"), 250_050)
        for wrong in ["0", "-5", "abc", "1.234"] {
            b.monthlyText = wrong
            XCTAssertNotNil(b.problem(currency: "USD"), wrong)
            XCTAssertThrowsError(try b.changes(currency: "USD"), wrong)
        }
        b.monthlyText = "  "
        XCTAssertNil(b.problem(currency: "USD"), "leaving it empty is skipping it")
        XCTAssertEqual(try b.changes(currency: "USD").count, 0)
    }

    func testABudgetThatIsThereIsChangedAndNeverDoubled() throws {
        var b = SetupBudget()
        b.saved = [saved()]
        b.toggleMonthly(currency: "USD")
        XCTAssertEqual(b.monthlyAmount(currency: "USD"), 200_000, "it starts from what is saved")
        XCTAssertEqual(try b.changes(currency: "USD").count, 0, "looking at it changes nothing")
        b.monthlyText = "2500"
        let changes = try b.changes(currency: "USD")
        XCTAssertEqual(changes.map(\.editingId), [monthlyId])
        XCTAssertEqual(changes.map(\.amountMinorUnits), [250_000])
        b.decideLater()
        XCTAssertEqual(try b.changes(currency: "USD").count, 0)
        // In another currency it is another budget.
        b.toggleMonthly(currency: "EUR")
        XCTAssertEqual(try b.changes(currency: "EUR").map(\.editingId), [nil])
    }

    func testAnotherCurrencyTakesTheSavedAmountAwayButNotATypedOne() {
        var d = SetupDraft()
        d.currency = "USD"
        d.budget.saved = [saved()]
        d.budget.toggleMonthly(currency: "USD")
        d.setCurrency("EUR")
        XCTAssertEqual(d.budget.monthlyText, "")
        d.budget.monthlyText = "900"
        d.setCurrency("GBP")
        XCTAssertEqual(d.budget.monthlyText, "900")
    }

    func testCategoryLimitsAboveTheMonthlyOneAreOnlyMentioned() throws {
        let food = UUID(), fun = UUID()
        var b = SetupBudget()
        b.toggleMonthly(currency: "USD")
        b.monthlyText = "100"
        b.toggleCategories(currency: "USD")
        b.categoryTexts = [food: "60", fun: "40"]
        XCTAssertFalse(b.categoriesExceedMonthly(currency: "USD"))
        b.categoryTexts[fun] = "40.01"
        XCTAssertTrue(b.categoriesExceedMonthly(currency: "USD"))
        XCTAssertEqual(try b.changes(currency: "USD").count, 3)
    }

    // MARK: Reminders and steps

    func testTimingChoicesMeanWhatTheySay() {
        var r = SetupReminders()
        XCTAssertEqual(r.timing, .off, "nothing is on before it is chosen")
        XCTAssertFalse(r.notifies)
        for timing in SetupTiming.allCases {
            r.choose(timing)
            XCTAssertEqual(r.timing, timing)
        }
        r.choose(.smart)
        XCTAssertTrue(r.checkIns.learnsRoutine)
        var before = SetupReminders()
        before.checkIns.frequency = .inAppOnly
        var after = before
        after.choose(.morning)
        XCTAssertNotEqual(after.checkIns.frequency, .inAppOnly)
        after.bills.isEnabled = true
        after.set(.statements, on: true)
        after.notificationsRefused(before: before)
        XCTAssertEqual(after.timing, .off)
        XCTAssertFalse(after.bills.isEnabled)
        XCTAssertTrue(after.wantsStatements, "the card on Home needs no notification")
    }

    func testTheFirstStepFollowsTheGoals() {
        XCTAssertEqual(SetupNextAction.recommended(goals: [], hasRecords: false), .addExpense)
        XCTAssertEqual(SetupNextAction.recommended(goals: [.bankStatements], hasRecords: false), .importStatement)
        XCTAssertEqual(SetupNextAction.recommended(goals: [.billsAndSubscriptions], hasRecords: false), .addBill)
        XCTAssertEqual(SetupNextAction.recommended(goals: [.bankStatements], hasRecords: true), .exploreHome)
    }

    func testEveryStateOfTheModelSaysWhatItIs() {
        XCTAssertEqual(OnDeviceModelAvailability.allCases.filter(\.isReady), [.ready])
        XCTAssertEqual(Set(OnDeviceModelAvailability.allCases.map(\.status)).count, OnDeviceModelAvailability.allCases.count)
        XCTAssertEqual(IntelligenceFeature.on(defaults), [], "off until it is turned on")
        defaults.set(true, forKey: InsightExplainer.preferenceKey)
        XCTAssertEqual(IntelligenceFeature.on(defaults), [.insights])
    }
}
