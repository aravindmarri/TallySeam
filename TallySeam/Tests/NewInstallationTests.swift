import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// What a new installation starts with, and what a backup finds there: the currency of the region (RA-28) and the Cash
/// that TallySeam made by itself (RA-27). Synthetic data only.
@MainActor
final class NewInstallationTests: XCTestCase {
    private var folders: [URL] = []
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func tearDown() {
        folders.forEach { try? FileManager.default.removeItem(at: $0) }
        folders = []
        super.tearDown()
    }

    private struct Phone {
        let persistence: PersistenceService
        let backup: BackupService
        let accounts: ReferenceDataRepository
        @MainActor var context: ModelContext { persistence.context }
        @MainActor func methods() throws -> [PaymentMethod] { try context.fetch(FetchDescriptor<PaymentMethod>(sortBy: [SortDescriptor(\.name)])) }
        @MainActor func cash() throws -> [PaymentMethod] { try methods().filter { $0.type == .cash } }
        @MainActor func transactions() throws -> [TransactionRecord] {
            try context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record).sorted { $0.amountMinorUnits < $1.amountMinorUnits }
        }
    }

    private func phone(cash: Bool = false) throws -> Phone {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded(locale: Locale(identifier: "en_US"))
        let folder = FileManager.default.temporaryDirectory.appending(path: "NewInstallation-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        let phone = Phone(persistence: p, backup: BackupService(context: p.context, storage: ReceiptStorageService(rootURL: folder)),
                          accounts: ReferenceDataRepository(context: p.context))
        if cash {
            var choice = OnboardingPaymentSelection()
            choice.toggle(.cash)
            try phone.accounts.addOnboardingPaymentMethods(choice)
        }
        return phone
    }

    @discardableResult
    private func spend(_ amount: Int64, from method: UUID, on phone: Phone) throws -> UUID {
        let r = TransactionRecord(transactionDate: now, createdAt: now, updatedAt: now, amountMinorUnits: amount, currencyCode: "USD", title: "Synthetic",
                                  transactionType: .expense, paymentMethodId: method)
        phone.context.insert(MoneyTransaction(record: r))
        try phone.context.save()
        return r.id
    }

    /// An iPhone set up before 2.4.1: its Cash has an id of its own.
    private func olderPhone() throws -> (phone: Phone, cash: PaymentMethod) {
        let p = try phone()
        let cash = PaymentMethod(name: "Cash", type: .cash, createdAt: now)
        p.context.insert(cash)
        try spend(1_000, from: cash.id, on: p)
        return (p, cash)
    }

    // MARK: Currency

    func testTheFirstCurrencyIsTheRegions() throws {
        for (region, code) in [("en_US", "USD"), ("en_IN", "INR"), ("hi_IN", "INR"), ("en_GB", "GBP"), ("en_CA", "CAD"), ("fr_CA", "CAD"), ("de_DE", "EUR"),
                               ("en_AU", "AUD"), ("ja_JP", "JPY"), ("pt_BR", "USD"), ("en", "USD")] {
            let p = try PersistenceService(inMemory: true)
            try p.seedDefaultsIfNeeded(locale: Locale(identifier: region))
            XCTAssertEqual(try p.settings().preferredCurrencyCode, code, region)
        }
    }

    func testTheRegionNeverChangesACurrencyThatIsThere() throws {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded(locale: Locale(identifier: "en_IN"))
        try p.settings().preferredCurrencyCode = "GBP"
        try p.context.save()
        try p.seedDefaultsIfNeeded(locale: Locale(identifier: "en_CA"))
        XCTAssertEqual(try p.settings().preferredCurrencyCode, "GBP", "a trip abroad changes nothing")
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<AppSettings>()), 1)
    }

    func testRecordsWithoutASettingsRowAreNotGivenTheRegionsCurrency() throws {
        let p = try PersistenceService(inMemory: true)
        p.context.insert(PaymentMethod(name: "Everyday Card", type: .debitCard))
        try p.context.save()
        try p.seedDefaultsIfNeeded(locale: Locale(identifier: "en_IN"))
        XCTAssertEqual(try p.settings().preferredCurrencyCode, "USD")
    }

    // MARK: Cash

    func testCashFromTheGuideIsTheSameOnEveryInstallation() throws {
        let a = try phone(cash: true), b = try phone(cash: true)
        XCTAssertEqual(try a.cash().map(\.id), [AutomaticCash.id])
        try spend(1_000, from: AutomaticCash.id, on: a)
        let payload = try a.backup.makePayload(now: now)
        for _ in 0..<3 { try b.backup.restore(payload) }
        XCTAssertEqual(try b.cash().map(\.id), [AutomaticCash.id])
        XCTAssertEqual(try b.transactions().map(\.paymentMethodId), [AutomaticCash.id])
    }

    func testAnOlderBackupReplacesTheUnusedCashOfTheGuide() throws {
        let old = try olderPhone(), new = try phone(cash: true)
        let payload = try old.phone.backup.makePayload(now: now)
        for round in 1...3 {
            let summary = try new.backup.restore(payload)
            XCTAssertEqual(try new.cash().map(\.id), [old.cash.id], "round \(round)")
            XCTAssertEqual(summary.paymentMethodsAdded, round == 1 ? 1 : 0)
        }
        XCTAssertEqual(try new.transactions().map(\.paymentMethodId), [old.cash.id])
        // Opening the guide again finds that Cash.
        var again = OnboardingPaymentSelection()
        again.toggle(.cash)
        XCTAssertEqual(try new.accounts.addOnboardingPaymentMethods(again), 0)
    }

    func testCashThatWasUsedAlreadyGivesItsRecordsToTheRestoredOne() throws {
        let old = try olderPhone(), new = try phone(cash: true)
        try spend(250, from: AutomaticCash.id, on: new)
        let bank = PaymentMethod(name: "Everyday Card", type: .debitCard)
        new.context.insert(bank)
        new.context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: now, createdAt: now, updatedAt: now, amountMinorUnits: 500, currencyCode: "USD",
                                                                      title: "Withdrawal", transactionType: .transfer, paymentMethodId: bank.id,
                                                                      transferDestinationPaymentMethodId: AutomaticCash.id)))
        let bill = RecurringBill(title: "Cleaner", expectedAmountMinorUnits: 4_000, currencyCode: "USD", recurrenceRule: .monthly, nextDueDate: now)
        bill.paymentMethodId = AutomaticCash.id
        new.context.insert(bill)
        try new.context.save()
        try new.backup.restore(try old.phone.backup.makePayload(now: now))
        XCTAssertEqual(try new.cash().map(\.id), [old.cash.id])
        let all = try new.transactions()
        XCTAssertEqual(all.map(\.amountMinorUnits), [250, 500, 1_000], "nothing is lost or changed")
        XCTAssertEqual(all.map(\.paymentMethodId), [old.cash.id, bank.id, old.cash.id])
        XCTAssertEqual(all[1].transferDestinationPaymentMethodId, old.cash.id)
        XCTAssertEqual(bill.paymentMethodId, old.cash.id)
        XCTAssertFalse(new.context.hasChanges)
    }

    func testANewBackupOnAnOlderIPhoneAddsNoSecondCash() throws {
        let new = try phone(cash: true), old = try olderPhone()
        try spend(300, from: AutomaticCash.id, on: new)
        let payload = try new.backup.makePayload(now: now)
        for _ in 0..<2 {
            XCTAssertEqual(try old.phone.backup.restore(payload).paymentMethodsAdded, 0)
            XCTAssertEqual(try old.phone.cash().map(\.id), [old.cash.id])
            XCTAssertEqual(try old.phone.transactions().map(\.paymentMethodId), [old.cash.id, old.cash.id])
        }
    }

    func testACashAccountWithItsOwnNameNeverTakesOverRecords() throws {
        let backup = try phone(), new = try phone(cash: true)
        backup.context.insert(PaymentMethod(name: "Travel cash", type: .cash))
        try backup.context.save()
        let payload = try backup.backup.makePayload(now: now)
        try spend(250, from: AutomaticCash.id, on: new)
        try new.backup.restore(payload)
        XCTAssertEqual(try new.cash().map(\.name), ["Cash", "Travel cash"], "both are needed")
        XCTAssertEqual(try new.transactions().map(\.paymentMethodId), [AutomaticCash.id])
        // Never used, so the one TallySeam made is not needed.
        let unused = try phone(cash: true)
        try unused.backup.restore(payload)
        XCTAssertEqual(try unused.cash().map(\.name), ["Travel cash"])
    }

    func testTwoAccountsMadeByPeopleAreNeverJoined() throws {
        let a = try olderPhone(), b = try olderPhone()
        try b.phone.backup.restore(try a.phone.backup.makePayload(now: now))
        XCTAssertEqual(try b.phone.cash().count, 2, "the same name is not the same account")
        XCTAssertEqual(Set(try b.phone.transactions().map(\.paymentMethodId)), [a.cash.id, b.cash.id])
    }

    func testCashThatWasRenamedBelongsToThePerson() throws {
        let old = try olderPhone(), new = try phone(cash: true)
        try XCTUnwrap(try new.cash().first).name = "Wallet"
        try new.context.save()
        try new.backup.restore(try old.phone.backup.makePayload(now: now))
        XCTAssertEqual(try new.cash().map(\.name), ["Cash", "Wallet"])
    }

    func testARestoreWithoutCashLeavesTheGuidesCash() throws {
        let backup = try phone(), new = try phone(cash: true)
        backup.context.insert(PaymentMethod(name: "Everyday Card", type: .debitCard))
        backup.context.insert(PaymentMethod(name: "Old Cash", type: .cash, isActive: false))
        try backup.context.save()
        try new.backup.restore(try backup.backup.makePayload(now: now))
        XCTAssertEqual(try new.methods().map(\.name), ["Cash", "Everyday Card", "Old Cash"], "an inactive one can't be chosen, so Cash stays")
    }
}
