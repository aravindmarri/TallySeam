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

    // MARK: How do you usually pay?

    private func selection(cash: Bool = false, debit: [String]? = nil, credit: [String]? = nil) -> OnboardingPaymentSelection {
        var s = OnboardingPaymentSelection()
        if cash { s.toggle(.cash) }
        for (type, names) in [(PaymentMethodType.debitCard, debit), (.creditCard, credit)] {
            guard let names else { continue }
            for name in names { if let id = s.addCard(type) { s.rename(id, to: name) } }
        }
        return s
    }

    private func names(_ p: PersistenceService, _ type: PaymentMethodType) throws -> [String] {
        try methods(p).filter { $0.type == type }.map(\.name).sorted()
    }

    func testSeveralNamedCardsOfEachKindAreAdded() throws {
        let p = try seededStore()
        let repo = ReferenceDataRepository(context: p.context)
        let s = selection(cash: true, debit: ["Synthetic Debit", "  Everyday Checking "], credit: ["Synthetic Gold", "Synthetic Travel", "Synthetic Store"])
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(s), 6)
        XCTAssertEqual(try names(p, .cash), ["Cash"])
        XCTAssertEqual(try names(p, .debitCard), ["Everyday Checking", "Synthetic Debit"], "spaces around a name are dropped")
        XCTAssertEqual(try names(p, .creditCard), ["Synthetic Gold", "Synthetic Store", "Synthetic Travel"])
        XCTAssertTrue(try methods(p).allSatisfy { $0.isActive && $0.lastFourDigits == nil && $0.underlyingPaymentMethodId == nil })
        XCTAssertFalse(p.context.hasChanges, "saved at once, so every screen can use them")
    }

    func testCardsWithoutANameGetAPlainOne() throws {
        let p = try seededStore()
        let repo = ReferenceDataRepository(context: p.context)
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(selection(debit: [""], credit: ["", "Synthetic Gold", "  "])), 4)
        XCTAssertEqual(try names(p, .debitCard), ["Debit Card"])
        XCTAssertEqual(try names(p, .creditCard), ["Credit Card", "Credit Card 2", "Synthetic Gold"])
    }

    func testAPlainNameIsNeverOneThatWasTyped() throws {
        let p = try seededStore()
        let repo = ReferenceDataRepository(context: p.context)
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(selection(debit: ["", "debit card"])), 2)
        XCTAssertEqual(Set(try names(p, .debitCard)), ["Debit Card 2", "debit card"])
    }

    func testTheSameNameIsAddedOnce() throws {
        let p = try seededStore()
        let repo = ReferenceDataRepository(context: p.context)
        let s = selection(debit: ["Synthetic One", " synthetic ONE"], credit: ["Synthetic One", "Synthetic Two"])
        XCTAssertEqual(s.outcomes(existing: []).map(\.outcome),
                       [.add("Synthetic One"), .alreadyAdded("synthetic ONE"), .alreadyAdded("Synthetic One"), .add("Synthetic Two")],
                       "the screen says which ones are taken")
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(s), 2)
        XCTAssertEqual(try methods(p).map(\.name).sorted(), ["Synthetic One", "Synthetic Two"])
    }

    func testOpeningTheGuideAgainNeverDuplicates() throws {
        let p = try seededStore()
        let repo = ReferenceDataRepository(context: p.context)
        let first = selection(cash: true, debit: ["Synthetic Debit"], credit: ["", ""])
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(first), 4)
        // Tapping twice, choosing the same again, or finishing with nothing chosen adds nothing.
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(first), 0)
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(OnboardingPaymentSelection()), 0)
        // A card left empty beside saved ones needs a name first.
        let empty = selection(debit: [""])
        XCTAssertEqual(empty.outcomes(existing: try methods(p).map(\.onboardingValue)).map(\.outcome), [.needsName])
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(empty), 0)
        XCTAssertEqual(try methods(p).count, 4)
        // One more card with its own name is added to the ones already there.
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(selection(debit: ["Synthetic Second"])), 1)
        XCTAssertEqual(try names(p, .debitCard), ["Synthetic Debit", "Synthetic Second"])
    }

    func testInactiveMethodsAreTurnedBackOnInsteadOfDoubled() throws {
        let p = try seededStore()
        p.context.insert(PaymentMethod(name: "Old Wallet", type: .cash, isActive: false))
        p.context.insert(PaymentMethod(name: "Synthetic Gold", type: .creditCard, lastFourDigits: "1111", isActive: false))
        try p.context.save()
        let repo = ReferenceDataRepository(context: p.context)
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(selection(cash: true, credit: ["synthetic gold"])), 2)
        let all = try methods(p)
        XCTAssertEqual(all.map(\.name).sorted(), ["Old Wallet", "Synthetic Gold"])
        XCTAssertTrue(all.allSatisfy(\.isActive))
        XCTAssertEqual(all.first { $0.type == .creditCard }?.lastFourDigits, "1111")
    }

    func testApplePayIsNotAChoiceAndExistingApplePayIsUntouched() throws {
        XCTAssertEqual(OnboardingPaymentChoices.types, [.cash, .debitCard, .creditCard])
        XCTAssertTrue(PaymentMethodType.allCases.contains(.applePay), "still a type, for records, backups and Settings")
        var s = OnboardingPaymentSelection()
        s.toggle(.applePay)
        s.addCard(.applePay)
        XCTAssertEqual(s, OnboardingPaymentSelection())

        let p = try seededStore()
        let card = PaymentMethod(name: "Synthetic Gold", type: .creditCard)
        let wallet = PaymentMethod(name: "Apple Pay", type: .applePay, underlyingPaymentMethodId: card.id)
        let old = PaymentMethod(name: "Old Apple Pay", type: .applePay, isActive: false)
        let purchase = MoneyTransaction(record: TransactionRecord(transactionDate: .now, amountMinorUnits: 1_250, currencyCode: "USD", title: "Lunch",
                                                                  transactionType: .expense, paymentMethodId: wallet.id))
        [card, wallet, old].forEach { p.context.insert($0) }
        p.context.insert(purchase)
        try p.context.save()
        let repo = ReferenceDataRepository(context: p.context)
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(selection(cash: true, debit: ["Synthetic Debit", "Apple Pay"])), 2)
        let applePay = try methods(p).filter { $0.type == .applePay }
        XCTAssertEqual(applePay.map(\.name).sorted(), ["Apple Pay", "Old Apple Pay"])
        XCTAssertEqual(applePay.first { $0.id == wallet.id }?.underlyingPaymentMethodId, card.id)
        XCTAssertEqual(applePay.first { $0.id == wallet.id }?.isActive, true)
        XCTAssertEqual(applePay.first { $0.id == old.id }?.isActive, false)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<MoneyTransaction>()).first?.paymentMethodId, wallet.id)
    }

    func testNamesStayWhileMovingAroundTheGuide() throws {
        var s = OnboardingPaymentSelection()
        s.toggle(.debitCard)
        let first = try XCTUnwrap(s.cards(.debitCard).first, "choosing a card shows one name to fill in")
        s.rename(first.id, to: "Synthetic Debit")
        let second = try XCTUnwrap(s.addCard(.debitCard))
        s.rename(second, to: "Synthetic Second")
        // Not choosing debit cards hides them; choosing them again brings the names back.
        s.toggle(.debitCard)
        XCTAssertTrue(s.cards(.debitCard).isEmpty)
        XCTAssertTrue(s.outcomes(existing: []).isEmpty, "hidden cards are not added")
        s.toggle(.debitCard)
        XCTAssertEqual(s.cards(.debitCard).map(\.name), ["Synthetic Debit", "Synthetic Second"])
        // A card can be taken away before anything is saved; the last one takes the choice with it.
        s.removeCard(first.id)
        XCTAssertEqual(s.cards(.debitCard).map(\.name), ["Synthetic Second"])
        s.removeCard(second)
        XCTAssertFalse(s.chosen.contains(.debitCard))
        s.toggle(.debitCard)
        XCTAssertEqual(s.cards(.debitCard).map(\.name), [""])
    }

    /// Correcting a name or taking a card out of the middle changes only that card, and nothing is saved before finishing.
    func testCardsAreEditedAndRemovedBeforeAnythingIsSaved() throws {
        let p = try seededStore()
        let repo = ReferenceDataRepository(context: p.context)
        var s = selection(debit: ["Synthetic Debit", "Synthetic Typo", "Synthetic Joint"], credit: ["Synthetic Gold", "Synthetic Travel"])
        let debit = s.cards(.debitCard), credit = s.cards(.creditCard)
        s.rename(debit[1].id, to: "Synthetic Second")
        s.removeCard(credit[0].id)
        XCTAssertEqual(s.cards(.debitCard).map(\.name), ["Synthetic Debit", "Synthetic Second", "Synthetic Joint"])
        XCTAssertEqual(s.cards(.debitCard).map(\.id), debit.map(\.id), "still the same cards, in the same order")
        s.removeCard(debit[0].id)
        XCTAssertEqual(s.outcomes(existing: []).map(\.outcome), [.add("Synthetic Second"), .add("Synthetic Joint"), .add("Synthetic Travel")])
        // A card that isn't there, or was removed already, changes nothing.
        let before = s
        s.removeCard(debit[0].id)
        s.rename(UUID(), to: "Synthetic Nobody")
        XCTAssertEqual(s, before)
        XCTAssertTrue(try methods(p).isEmpty, "nothing is saved while choosing")

        // Changing a name to one that is taken says so, and changing it back takes the card up again.
        s.rename(debit[1].id, to: "synthetic joint ")
        XCTAssertEqual(s.outcomes(existing: []).map(\.outcome), [.add("synthetic joint"), .alreadyAdded("Synthetic Joint"), .add("Synthetic Travel")])
        s.rename(debit[1].id, to: "Synthetic Second")
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(s), 3)
        XCTAssertEqual(try names(p, .debitCard), ["Synthetic Joint", "Synthetic Second"])
        XCTAssertEqual(try names(p, .creditCard), ["Synthetic Travel"])
    }

    /// Setting up cards is optional: finishing without choosing, or unchoosing everything, adds nothing.
    func testSkippingThePaymentStepAddsNothing() throws {
        let p = try seededStore()
        let repo = ReferenceDataRepository(context: p.context)
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(OnboardingPaymentSelection()), 0)
        var s = selection(cash: true, debit: ["Synthetic Debit"], credit: [""])
        for type in OnboardingPaymentChoices.types { s.toggle(type) }
        XCTAssertTrue(s.chosen.isEmpty)
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(s), 0)
        XCTAssertTrue(try methods(p).isEmpty)
        XCTAssertFalse(p.context.hasChanges)
        let store = OnboardingStore(defaults: defaults)
        store.markCompleted()
        XCTAssertFalse(OnboardingDecision.shouldShowAtLaunch(context: p.context, store: store), "no payment method is needed to go on")
    }

    /// Opening the guide again on an app in use: methods keep their identity, so everything that points at one still does.
    func testReferencesStayWhenTheGuideIsOpenedAgain() throws {
        let p = try seededStore()
        let bank = PaymentMethod(name: "Synthetic Debit", type: .debitCard, accountNickname: "Joint", lastFourDigits: "1111")
        let card = PaymentMethod(name: "Synthetic Gold", type: .creditCard, isActive: false)
        let other = PaymentMethod(name: "Gift Card", type: .other)
        [bank, card, other].forEach { p.context.insert($0) }
        let purchase = TransactionRecord(transactionDate: .now, amountMinorUnits: 1_250, currencyCode: "USD", title: "Lunch", transactionType: .expense,
                                         paymentMethodId: card.id)
        let payment = TransactionRecord(transactionDate: .now, amountMinorUnits: 5_000, currencyCode: "USD", title: "Card payment", transactionType: .transfer,
                                        paymentMethodId: bank.id, transferDestinationPaymentMethodId: card.id)
        [purchase, payment].forEach { p.context.insert(MoneyTransaction(record: $0)) }
        let bill = RecurringBill(title: "Synthetic Internet", expectedAmountMinorUnits: 6_000, recurrenceRule: .monthly, nextDueDate: .now)
        bill.paymentMethodId = bank.id
        p.context.insert(bill)
        try p.context.save()
        let repo = ReferenceDataRepository(context: p.context)
        let usedBefore = try [bank.id, card.id, other.id].map(repo.usage(ofPaymentMethod:))

        let again = selection(debit: ["synthetic debit", "Synthetic Second"], credit: ["Synthetic Gold", "gift card"])
        XCTAssertEqual(again.outcomes(existing: try methods(p).map(\.onboardingValue)).map(\.outcome),
                       [.alreadyAdded("synthetic debit"), .add("Synthetic Second"), .turnOn(id: card.id, name: "Synthetic Gold"), .alreadyAdded("gift card")])
        XCTAssertEqual(try repo.addOnboardingPaymentMethods(again), 2)

        let all = try methods(p)
        XCTAssertEqual(all.count, 4)
        let kept = try XCTUnwrap(all.first { $0.id == bank.id })
        XCTAssertEqual([kept.name, kept.accountNickname, kept.lastFourDigits], ["Synthetic Debit", "Joint", "1111"], "what was set up stays as it was")
        XCTAssertEqual(all.first { $0.id == card.id }?.isActive, true)
        XCTAssertEqual(try [bank.id, card.id, other.id].map(repo.usage(ofPaymentMethod:)), usedBefore)
        let records = try p.context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record)
        XCTAssertEqual(records.first { $0.id == purchase.id }?.paymentMethodId, card.id)
        XCTAssertEqual(records.first { $0.id == payment.id }?.paymentMethodId, bank.id)
        XCTAssertEqual(records.first { $0.id == payment.id }?.transferDestinationPaymentMethodId, card.id)
        XCTAssertEqual(try p.context.fetch(FetchDescriptor<RecurringBill>()).first?.paymentMethodId, bank.id)
    }

    /// The same name with other capitals, spaces around it, or an accent typed another way is the same name.
    func testTheSameNameWrittenAnotherWayIsStillTheSame() {
        let s = selection(debit: ["Caf\u{E9} Card", " CAFE\u{301} CARD ", "\tCaf\u{E9} Card\n", "Cafe Card"])
        XCTAssertEqual(s.outcomes(existing: []).map(\.outcome), [.add("Caf\u{E9} Card"), .alreadyAdded("CAFE\u{301} CARD"), .alreadyAdded("Caf\u{E9} Card"), .add("Cafe Card")])
    }
}
