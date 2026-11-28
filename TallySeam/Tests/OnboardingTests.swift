import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// When the getting-started guide opens by itself, and its payment step. Synthetic data only.
@MainActor
final class OnboardingTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suite = "OnboardingTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
        super.tearDown()
    }

    private func seededStore() throws -> PersistenceService {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        return p
    }

    private func methods(_ p: PersistenceService) throws -> [PaymentMethod] {
        try p.context.fetch(FetchDescriptor<PaymentMethod>(sortBy: [SortDescriptor(\.createdAt)]))
    }

    func testFreshInstallWithSeededDefaultsShowsTheGuide() throws {
        let p = try seededStore()
        try p.seedDefaultsIfNeeded()   // a second launch before finishing seeds nothing new
        XCTAssertGreaterThan(try p.context.fetchCount(FetchDescriptor<SpendingCategory>()), 0)
        XCTAssertGreaterThan(try p.context.fetchCount(FetchDescriptor<SubscriptionType>()), 0)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<AppSettings>()), 1)

        let store = OnboardingStore(defaults: defaults)
        XCTAssertFalse(OnboardingDecision.hasUserData(p.context))
        XCTAssertTrue(OnboardingDecision.shouldShowAtLaunch(context: p.context, store: store))
        // Closing the app before finishing shows the guide again next time.
        XCTAssertFalse(store.isCompleted)
        XCTAssertTrue(OnboardingDecision.shouldShowAtLaunch(context: p.context, store: store))
    }

    func testUpgradeWithExistingTransactionSkipsTheGuideAndRemembers() throws {
        let p = try seededStore()
        p.context.insert(MoneyTransaction(record: TransactionRecord(
            transactionDate: .now, amountMinorUnits: 1_250, currencyCode: "USD", title: "Lunch", transactionType: .expense)))
        try p.context.save()

        let store = OnboardingStore(defaults: defaults)
        XCTAssertFalse(store.isCompleted, "versions before the guide never set the flag")
        XCTAssertFalse(OnboardingDecision.shouldShowAtLaunch(context: p.context, store: store))
        XCTAssertTrue(store.isCompleted, "an existing user is remembered as done")
    }

    func testOtherUserDataAlsoCountsAsAnExistingUser() throws {
        let cases: [(String, (ModelContext) -> Void)] = [
            ("payment method", { $0.insert(PaymentMethod(name: "Cash", type: .cash)) }),
            ("own category", { $0.insert(SpendingCategory(name: "Pets", symbol: "pawprint", colorIdentifier: "teal",
                                                          kind: .expense, isSystemCategory: false, displayOrder: 99)) }),
            ("Face ID lock", { ctx in (try? ctx.fetch(FetchDescriptor<AppSettings>()).first)?.requireBiometricUnlock = true }),
        ]
        for (name, add) in cases {
            let p = try seededStore()
            add(p.context)
            try p.context.save()
            XCTAssertTrue(OnboardingDecision.hasUserData(p.context), name)
        }
    }

    func testSkipIsRemembered() throws {
        let p = try seededStore()
        let store = OnboardingStore(defaults: defaults)
        XCTAssertTrue(OnboardingDecision.shouldShowAtLaunch(context: p.context, store: store))
        store.markCompleted()   // what "Skip for now" and both finishing buttons do
        // A later launch, still with no data of the user's own, doesn't show it again.
        XCTAssertFalse(OnboardingDecision.shouldShowAtLaunch(context: p.context, store: OnboardingStore(defaults: defaults)))
        XCTAssertTrue(defaults.bool(forKey: OnboardingStore.completedKey))
    }

    func testPaymentStepAddsEachChoiceOnceAndNeverDuplicates() throws {
        let p = try seededStore()
        let repo = ReferenceDataRepository(context: p.context)
        XCTAssertEqual(try repo.addOnboardingPaymentMethods([.cash, .creditCard]), 2)
        XCTAssertEqual(try methods(p).map(\.name).sorted(), ["Cash", "Credit Card"])
        // Tapping twice, or reopening the guide and choosing the same again, adds nothing.
        XCTAssertEqual(try repo.addOnboardingPaymentMethods([.cash, .creditCard]), 0)
        XCTAssertEqual(try methods(p).count, 2)
        // Nothing chosen: nothing added.
        XCTAssertEqual(try repo.addOnboardingPaymentMethods([]), 0)
        XCTAssertTrue(try methods(p).allSatisfy { $0.lastFourDigits == nil && $0.isActive })
    }

    func testPaymentStepReusesExistingMethods() throws {
        let p = try seededStore()
        p.context.insert(PaymentMethod(name: "Wells Fargo Debit", type: .debitCard, lastFourDigits: "1111"))
        p.context.insert(PaymentMethod(name: "Old Wallet", type: .cash, isActive: false))
        p.context.insert(PaymentMethod(name: "Apple Pay", type: .other))
        try p.context.save()
        let repo = ReferenceDataRepository(context: p.context)

        // Debit is already there; the inactive cash method is turned back on; "Apple Pay" exists by name,
        // so no second one is made.
        XCTAssertEqual(try repo.addOnboardingPaymentMethods([.debitCard, .cash, .applePay]), 1)
        let all = try methods(p)
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all.filter { $0.type == .debitCard }.map(\.name), ["Wells Fargo Debit"])
        XCTAssertEqual(all.first { $0.name == "Old Wallet" }?.isActive, true)
    }
}

