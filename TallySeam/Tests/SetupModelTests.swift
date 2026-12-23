import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Getting Started from the first page to what is saved, on an in-memory store with private preferences.
@MainActor
final class SetupModelTests: XCTestCase {
    private struct Owner: DeviceAuthenticating {
        var succeeds: Bool
        func canAuthenticate() -> Bool { true }
        func authenticate(reason: String) async -> Bool { succeeds }
        var biometryName: String { "Face ID" }
    }

    private actor Scheduler: NotificationScheduling {
        private var status: ReminderAuthorization
        private let grants: Bool
        private(set) var asked = 0
        init(_ status: ReminderAuthorization, grants: Bool) { self.status = status; self.grants = grants }
        func authorization() async -> ReminderAuthorization { status }
        func requestAuthorization() async -> Bool { asked += 1; status = grants ? .allowed : .denied; return grants }
        func pendingIdentifiers() async -> [String] { [] }
        func removePending(_ identifiers: [String]) async {}
        func deliveredIdentifiers() async -> [String] { [] }
        func removeDelivered(_ identifiers: [String]) async {}
        func add(_ reminder: PlannedReminder, calendar: Calendar) async throws {}
    }

    private var suite = ""
    private var defaults: UserDefaults!
    private var scheduler: Scheduler!
    /// Kept for as long as the model that belongs to it.
    private var app: AppContainer!

    override func setUp() async throws {
        suite = "SetupModelTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        app = nil
    }

    private func open(_ mode: OnboardingMode = .firstLaunch, owner: Bool = true, notifications: ReminderAuthorization = .notDetermined, grants: Bool = true,
                      locale: String = "en_US", prepare: (AppContainer) throws -> Void = { _ in }) throws -> SetupModel {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        scheduler = Scheduler(notifications, grants: grants)
        app = AppContainer(persistence: persistence, receiptStorage: ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appending(path: suite)),
                           authenticator: Owner(succeeds: owner), onboardingStore: OnboardingStore(defaults: defaults), notificationScheduler: scheduler,
                           reminderDefaults: defaults)
        try prepare(app)
        return again(mode, locale: locale)
    }

    private func again(_ mode: OnboardingMode = .reopened, locale: String = "en_US") -> SetupModel {
        SetupModel(mode: mode, app: app, defaults: defaults, locale: Locale(identifier: locale))
    }

    private var settings: AppSettings { get throws { try app.persistence.settings() } }
    private func budgets() throws -> [BudgetRecord] { try app.budgets.all().filter(\.isActive) }
    private func methods() throws -> [PaymentMethod] { try app.persistence.context.fetch(FetchDescriptor<PaymentMethod>()) }

    private func walk(to section: SetupSection, _ m: SetupModel) {
        for _ in 0..<12 where m.step != .section(section) { m.next() }
        XCTAssertEqual(m.step, .section(section))
    }

    // MARK: Walking through

    func testOnlyTheChosenPartsHaveAPageAndBackKeepsWhatWasTyped() throws {
        let m = try open()
        XCTAssertEqual(m.chosen, SetupSection.quick)
        XCTAssertNil(m.progress)
        m.chosen = [.personal, .appearance]
        XCTAssertEqual(m.steps, [.welcome, .choose, .section(.personal), .section(.appearance), .finish])
        m.next(); m.next()
        XCTAssertEqual(m.progress?.text, "Step 2 of 4")
        m.draft.name = "Sam"
        m.next()
        // The back button of the navigation bar.
        m.path.removeLast()
        XCTAssertEqual(m.step, .section(.personal))
        XCTAssertEqual(m.draft.name, "Sam")
        m.next(); m.next()
        XCTAssertEqual(m.step, .finish)
        m.next()
        XCTAssertEqual(m.step, .finish, "there is nothing after the last page")
    }

    func testSkippingEverythingChangesNothing() async throws {
        let m = try open(locale: "en_GB")
        let before = try settings.preferredCurrencyCode
        for _ in 0..<12 where m.step != .finish { if case .section = m.step { m.skipSection() } else { m.next() } }
        XCTAssertTrue(m.finish())
        XCTAssertTrue(try budgets().isEmpty)
        XCTAssertTrue(try methods().isEmpty)
        XCTAssertEqual(UserProfile(defaults: defaults).displayName, "")
        XCTAssertEqual(PersonalizationStore(defaults: defaults).goals, [])
        XCTAssertEqual(IntelligenceFeature.on(defaults), [])
        XCTAssertFalse(try settings.requireBiometricUnlock)
        let asked = await scheduler.asked
        XCTAssertEqual(asked, 0, "iOS is never asked for a permission nobody needs")
        // The region's currency is the one thing someone new gets without choosing.
        XCTAssertEqual(try settings.preferredCurrencyCode, "GBP")
        XCTAssertNotEqual(before, "GBP")
    }

    func testClosingTheGuideHalfwayLeavesEverythingAsItWas() throws {
        let m = try open()
        m.draft.name = "Sam"
        m.draft.goals = [.saveMore]
        m.draft.budget.toggleMonthly(currency: m.draft.currency)
        m.draft.budget.monthlyText = "2500"
        // TallySeam is closed here. The next launch starts from what is saved.
        XCTAssertFalse(app.persistence.context.hasChanges)
        let next = again(.firstLaunch)
        XCTAssertEqual(next.draft.name, "")
        XCTAssertTrue(try budgets().isEmpty)
        XCTAssertEqual(PersonalizationStore(defaults: defaults).guidance, .notStarted)
    }

    func testAPartThatWasTakenOffTheListIsntSaved() throws {
        let m = try open()
        m.draft.goals = [.saveMore]
        m.draft.name = "Sam"
        m.toggle(.goals)
        XCTAssertTrue(m.finish())
        XCTAssertEqual(PersonalizationStore(defaults: defaults).goals, [])
        XCTAssertEqual(UserProfile(defaults: defaults).displayName, "Sam")
    }

    func testEditingFromTheSummaryLeadsBackToIt() throws {
        let m = try open()
        for _ in 0..<12 where m.step != .finish { m.next() }
        m.edit(.goals)
        XCTAssertEqual(m.step, .section(.goals))
        m.draft.goals = [.netWorth]
        m.next()
        XCTAssertEqual(m.step, .finish)
        XCTAssertEqual(m.summary(existingMethods: []).first { $0.section == .goals }?.value, "1 chosen")
        m.edit(.goals)
        m.skipSection()
        XCTAssertEqual(m.step, .finish)
        XCTAssertEqual(m.draft.goals, [])
    }

    // MARK: Saving

    func testEverythingIsSavedOnceHoweverOftenItIsTapped() async throws {
        let m = try open()
        m.chooseEverything()
        m.draft.name = "  Sam Rivera "
        m.draft.includesName = true
        m.draft.setCurrency("EUR")
        m.draft.firstWeekday = 2
        m.draft.goals = [.monthlyBudget, .payOffDebt]
        m.draft.payment.toggle(.cash)
        for name in ["Travel Card", "Store Card"] {
            let id = try XCTUnwrap(m.draft.payment.addCard(.creditCard))
            m.draft.payment.rename(id, to: name)
        }
        let food = try XCTUnwrap(try app.persistence.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.kind == .expense }).id
        m.draft.budget.toggleMonthly(currency: "EUR")
        m.draft.budget.monthlyText = "2500"
        m.draft.budget.toggleCategories(currency: "EUR")
        m.draft.budget.categoryTexts[food] = "400"
        m.draft.intelligence = [.insights]
        m.draft.appearance = .dark
        await m.setRequiresUnlock(true)
        m.draft.privacy.hidesIncome = true
        await m.changeReminders { $0.choose(.evening); $0.bills.isEnabled = true; $0.set(.statements, on: true) }

        XCTAssertTrue(m.finish())
        XCTAssertFalse(m.finish(), "a second tap does nothing")
        let profile = UserProfile(defaults: defaults)
        XCTAssertEqual(profile.sharingName, "Sam Rivera")
        XCTAssertEqual(try settings.preferredCurrencyCode, "EUR")
        XCTAssertEqual(try settings.firstDayOfWeek, 2)
        XCTAssertEqual(try settings.preferredAppearance, .dark)
        XCTAssertTrue(try settings.requireBiometricUnlock)
        XCTAssertEqual(Set(try methods().map(\.name)), ["Cash", "Travel Card", "Store Card"])
        XCTAssertEqual(try budgets().map(\.amountMinorUnits).sorted(), [40_000, 250_000])
        XCTAssertEqual(Set(try budgets().map(\.currencyCode)), ["EUR"])
        XCTAssertEqual(IntelligenceFeature.on(defaults), [.insights])
        XCTAssertTrue(DisplayPrivacy(defaults: defaults).hidesIncome)
        XCTAssertEqual(app.engagement.settings.timing, .fixed)
        XCTAssertTrue(BillReminderSettings.load(defaults).isEnabled)
        XCTAssertTrue(app.statementFollowUps.isWanted)
        XCTAssertEqual(PersonalizationStore(defaults: defaults).guidance, .shown)

        // Opened again, everything is there, and going through it without a change adds nothing.
        let second = again()
        XCTAssertEqual(second.draft.name, "Sam Rivera")
        XCTAssertEqual(second.draft.goals, [.monthlyBudget, .payOffDebt])
        second.chooseEverything()
        second.draft.budget.toggleMonthly(currency: "EUR")
        XCTAssertEqual(second.draft.budget.monthlyAmount(currency: "EUR"), 250_000)
        second.draft.payment.toggle(.cash)
        XCTAssertTrue(second.finish())
        XCTAssertEqual(try budgets().count, 2)
        XCTAssertEqual(try methods().count, 3)

        // A new amount replaces the old one.
        let third = again()
        third.chosen = [.budget]
        third.draft.budget.toggleMonthly(currency: "EUR")
        third.draft.budget.monthlyText = "1800"
        XCTAssertTrue(third.finish())
        XCTAssertEqual(try budgets().map(\.amountMinorUnits).sorted(), [40_000, 180_000])
        XCTAssertEqual(try budgets().filter { $0.categoryId == nil }.count, 1)
    }

    func testAnAmountThatCantBeReadKeepsThePageAndSavesNothing() throws {
        let m = try open()
        walk(to: .budget, m)
        m.draft.budget.toggleMonthly(currency: m.draft.currency)
        m.draft.budget.monthlyText = "12.345"
        XCTAssertNotNil(m.problem)
        m.next()
        XCTAssertEqual(m.step, .section(.budget))
        XCTAssertFalse(m.finish())
        XCTAssertNotNil(m.errorMessage)
        XCTAssertTrue(try budgets().isEmpty)
        XCTAssertEqual(PersonalizationStore(defaults: defaults).guidance, .notStarted)
        m.skipSection()
        XCTAssertNil(m.problem)
        XCTAssertTrue(m.finish())
    }

    func testSomeoneWhoUpdatesKeepsWhatTheyHave() throws {
        let m = try open(.reopened, locale: "de_DE") { app in
            app.persistence.context.insert(PaymentMethod(name: "Everyday Card", type: .debitCard))
            let settings = try app.persistence.settings()
            settings.preferredCurrencyCode = "USD"
            settings.requireBiometricUnlock = true
            self.defaults.set(true, forKey: DisplayPrivacy.hideNetWorthKey)
            try app.persistence.context.save()
        }
        XCTAssertEqual(m.chosen, [], "nothing is chosen for them")
        XCTAssertEqual(m.draft.currency, "USD", "their region doesn't change their currency")
        XCTAssertTrue(m.draft.privacy.requiresUnlock)
        XCTAssertTrue(m.draft.privacy.hidesNetWorth)
        m.chooseEverything()
        XCTAssertTrue(m.finish())
        XCTAssertTrue(try settings.requireBiometricUnlock)
        XCTAssertTrue(DisplayPrivacy(defaults: defaults).hidesNetWorth)
        XCTAssertEqual(try methods().count, 1)
        XCTAssertEqual(try settings.preferredCurrencyCode, "USD")
    }

    // MARK: Asking iOS

    func testTheAppLockChangesOnlyAfterTheOwnerConfirmed() async throws {
        let m = try open(owner: false)
        await m.setRequiresUnlock(true)
        XCTAssertFalse(m.draft.privacy.requiresUnlock)
        XCTAssertNotNil(m.errorMessage)
        let other = try open(owner: true)
        await other.setRequiresUnlock(true)
        XCTAssertTrue(other.draft.privacy.requiresUnlock)
        XCTAssertFalse(try settings.requireBiometricUnlock, "saved with the rest, not before")
    }

    func testPermissionIsAskedOnceAndANoIsRespected() async throws {
        let m = try open(grants: false)
        await m.changeReminders { $0.set(.weekly, on: false) }
        var asked = await scheduler.asked
        XCTAssertEqual(asked, 0, "a check-in inside TallySeam needs no permission")
        await m.changeReminders { $0.choose(.morning) }
        XCTAssertEqual(m.draft.reminders.timing, .off)
        XCTAssertTrue(m.notificationsDenied)
        await m.changeReminders { $0.bills.isEnabled = true }
        XCTAssertFalse(m.draft.reminders.bills.isEnabled)
        asked = await scheduler.asked
        XCTAssertEqual(asked, 1)
        m.chooseEverything()
        XCTAssertTrue(m.finish())
        XCTAssertFalse(BillReminderSettings.load(defaults).isEnabled)
    }

    #if DEBUG
    /// The states the screen tests start from.
    func testEveryDemoStateOpensWhereItSays() async throws {
        for state in DemoSetup.allCases {
            _ = try open()
            try state.show(in: app, now: .now)
            switch state {
            case .home: XCTAssertNil(app.onboarding)
            case .statementSoon, .statementLate:
                for _ in 0..<200 where app.statementFollowUps.followUps.first?.expected == nil { await Task.yield() }
                let f = try XCTUnwrap(app.statementFollowUps.followUps.first)
                XCTAssertTrue(StatementFollowUpRules.showsCard(f, today: DayKey(.now, calendar: app.finance.calendar)), state.rawValue)
            default:
                XCTAssertEqual(app.onboarding, .reopened)
                XCTAssertEqual(app.setup.map { "\($0.step)" }?.contains(state.rawValue), true, state.rawValue)
            }
        }
        DemoSetup.forgetEarlierLaunches()
        XCTAssertEqual(UserProfile().displayName, "")
    }
    #endif

    func testTheContainerKeepsTheGuideWhileTheLockCoversIt() throws {
        _ = try open()
        app.onboarding = .reopened
        let m = app.setupModel(.reopened)
        m.draft.name = "Sam"
        XCTAssertIdentical(app.setupModel(.reopened), m)
        app.closeSetup()
        XCTAssertNil(app.onboarding)
        XCTAssertFalse(app.setupModel(.reopened) === m)
    }
}
