import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Features that were stored, calculated or tested before a screen used them: each is followed here from the call the
/// screen makes to what is kept. In-memory stores and synthetic data only.
@MainActor
final class FeatureConnectionTests: XCTestCase {
    private var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }()
    private var folders: [URL] = []
    private var suites: [String] = []
    private var now: Date { at(7, 20) }

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        folders = []; suites = []
        super.tearDown()
    }

    private func at(_ month: Int, _ day: Int) -> Date { cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: 12))! }

    private func defaults() throws -> UserDefaults {
        let name = "FeatureConnection-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    private struct Store {
        let persistence: PersistenceService
        let storage: ReceiptStorageService
        let transactions: TransactionRepository
        let liabilities: LiabilityRepository
        let statements: StatementRepository
        let receipts: ReceiptRepository
        let checking: PaymentMethod, card: PaymentMethod
        @MainActor var context: ModelContext { persistence.context }
    }

    /// Keep the returned store for the whole test: a context traps once its container is released.
    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let folder = FileManager.default.temporaryDirectory.appending(path: "Connections-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        let storage = ReceiptStorageService(rootURL: folder)
        let checking = PaymentMethod(name: "Everyday Checking", type: .debitCard, lastFourDigits: "2222")
        let card = PaymentMethod(name: "Travel Card", type: .creditCard, lastFourDigits: "4821")
        p.context.insert(checking); p.context.insert(card)
        try p.context.save()
        return Store(persistence: p, storage: storage, transactions: TransactionRepository(context: p.context),
                     liabilities: LiabilityRepository(context: p.context, calendar: cal), statements: StatementRepository(context: p.context),
                     receipts: ReceiptRepository(context: p.context, storage: storage), checking: checking, card: card)
    }

    private func makeApp() throws -> AppContainer {
        let persistence = try PersistenceService(inMemory: true)
        let folder = FileManager.default.temporaryDirectory.appending(path: "Connections-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        let app = AppContainer(persistence: persistence, receiptStorage: ReceiptStorageService(rootURL: folder), authenticator: ConnectionAuthenticator(),
                               onboardingStore: OnboardingStore(defaults: try defaults()), notificationScheduler: ConnectionScheduler(),
                               reminderDefaults: try defaults(), inboxDismissals: FinancialInboxDismissals(defaults: try defaults()),
                               catchUpPreferences: CatchUpPreferences(defaults: try defaults()),
                               achievementPreferences: TallyAchievementPreferences(defaults: try defaults()), paymentCaptures: PaymentCaptureCenter())
        try persistence.seedDefaultsIfNeeded()
        return app
    }

    private func draft(_ amount: String = "25", _ type: TransactionType = .expense, merchant: String = "", title: String = "") -> TransactionDraft {
        var d = TransactionDraft(currencyCode: "USD", date: at(7, 8))
        d.type = type
        d.amountText = amount
        d.merchant = merchant
        d.title = title
        return d
    }

    private func category(_ name: String, in s: Store) throws -> UUID {
        try XCTUnwrap(try s.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.name == name }?.id)
    }

    private func kinds(_ s: Store) throws -> [UUID: CategoryKind] { try ReferenceDataRepository(context: s.context).categoryKinds() }

    // MARK: Week Starts On (Settings > Preferences)

    func testWeekStartNamesOrdersAndGuardsTheDay() {
        XCTAssertEqual(WeekStart.order(from: 2), [2, 3, 4, 5, 6, 7, 1])
        XCTAssertEqual(WeekStart.order(from: 1), [1, 2, 3, 4, 5, 6, 7])
        XCTAssertEqual(WeekStart.order(from: 99).first, 1, "a damaged value still gives seven days")
        XCTAssertEqual(WeekStart.valid(0, or: 2), 2)
        XCTAssertEqual(WeekStart.valid(7, or: 2), 7)
        var english = cal
        english.locale = Locale(identifier: "en_US")
        XCTAssertEqual(WeekStart.choices.map { WeekStart.name($0, calendar: english) },
                       ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"])
    }

    func testTheChosenWeekStartReachesTheWeekCalendar() throws {
        let s = try makeStore()
        let settings = try XCTUnwrap(WrappedLoader.appSettings(s.context))
        settings.firstDayOfWeek = 2
        try s.context.save()
        XCTAssertEqual(WrappedLoader.weekCalendar(cal, settings: WrappedLoader.appSettings(s.context)).firstWeekday, 2)
        settings.firstDayOfWeek = 0
        XCTAssertEqual(WrappedLoader.weekCalendar(cal, settings: settings).firstWeekday, cal.firstWeekday)
        XCTAssertEqual(WrappedLoader.weekCalendar(cal, settings: nil).firstWeekday, cal.firstWeekday)
    }

    /// A reviewed Sunday belongs to this week only when weeks start on Sunday. The widgets' copy has to agree with Home.
    func testTheWidgetsRingUsesTheChosenWeekStart() throws {
        let app = try makeApp()
        let calendar = app.finance.calendar
        let wednesday = try XCTUnwrap(calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 12)))
        let today = DayKey(wednesday, calendar: calendar)
        let settings = try XCTUnwrap(WrappedLoader.appSettings(app.persistence.context))
        try app.dailyReviews.confirm(.noActivity, day: today.adding(days: -3), today: today, calendar: calendar, now: wednesday)
        func reviewed(from day: Int) throws -> Int? {
            settings.firstDayOfWeek = day
            try app.persistence.context.save()
            return TallyGlanceWriter.current(app: app, amountsShown: false, now: wednesday).rings
                .first { $0.id == TallyRingKind.dailyReview.rawValue }?.completed
        }
        XCTAssertEqual(try reviewed(from: 1), 1)
        XCTAssertEqual(try reviewed(from: 2) ?? 0, 0)
    }

    // MARK: Titles for entries without a description

    func testAnUntitledCardRepaymentFromTheEditorIsNamed() throws {
        let s = try makeStore()
        var d = draft("300", .transfer)
        d.paymentMethodId = s.checking.id
        d.transferDestinationPaymentMethodId = s.card.id
        XCTAssertEqual(try s.transactions.save(d, categoryKinds: [:], now: now).title, "Card payment", "the same as Quick Add")
        d.paymentMethodId = s.card.id
        d.transferDestinationPaymentMethodId = s.checking.id
        XCTAssertEqual(try s.transactions.save(d, categoryKinds: [:], now: now).title, "Transfer")
        d.title = "Rent share"
        XCTAssertEqual(try s.transactions.save(d, categoryKinds: [:], now: now).title, "Rent share", "what was typed always wins")
    }

    func testAnUntitledEntryIsNamedAfterItsPurpose() throws {
        let s = try makeStore()
        // An entry carried to the full editor, or finished from the inbox, brings its purpose but no title of its own.
        func save(_ carried: CarriedPurpose, _ d: TransactionDraft) throws -> TransactionRecord {
            let record = try d.makeRecord(categoryKinds: [:], now: now)
            return try s.liabilities.recordMovement(carried.plan(for: d, record: record), categoryKinds: [:], now: now).transaction
        }
        let lent = try save(CarriedPurpose(purpose: .moneyLent, counterparty: "Sam"), draft("40"))
        XCTAssertEqual(lent.title, "Lent to Sam")
        XCTAssertNil(lent.merchant, "a merchant is never made up")
        let debt = try XCTUnwrap(try s.liabilities.ledger().debts.first)
        let back = try save(CarriedPurpose(purpose: .loanRepaymentReceived, personalDebtId: debt.id), draft("15", .income))
        XCTAssertEqual(back.title, "Repayment from Sam")
        XCTAssertEqual(try save(CarriedPurpose(purpose: .familySupport), draft("60")).title, "Family support")
        XCTAssertEqual(try save(CarriedPurpose(purpose: .familySupport), draft("60", title: "School fees")).title, "School fees")
    }

    func testClearingATitleKeepsWhatTheEntryWasFor() throws {
        let s = try makeStore()
        let loan = try s.liabilities.createLoan(LoanRecord(name: "Car loan", kind: .auto, currencyCode: "USD", createdAt: at(6, 1), updatedAt: at(6, 1)),
                                                balanceMinorUnits: 1_000_000, asOf: at(6, 1), now: at(6, 1))
        var payment = LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 20_000, date: at(7, 1))
        payment.title = "July car"
        let recorded = try s.liabilities.recordPayment(payment, now: now).transaction
        XCTAssertEqual(recorded.title, "July car")
        var edit = TransactionDraft(editing: recorded)
        edit.title = ""; edit.merchant = ""
        XCTAssertEqual(try s.transactions.save(edit, categoryKinds: [:], now: now).title, "Car loan payment")

        // Without a purpose the category names it, as before.
        var groceries = draft()
        groceries.categoryId = try category("Groceries", in: s)
        XCTAssertEqual(try s.transactions.save(groceries, categoryKinds: try kinds(s), now: now).title, "Groceries")
    }

    // MARK: Learned names (Import > Saved Statements > Learned Names)

    private func cardStatement(_ s: Store, _ lines: [String], balance: String) throws -> ImportedStatement {
        let text = ["Chase", "Card ending in 4821", "Opening/Closing Date 07/01/2026 - 07/31/2026", "Previous Balance $0.00",
                    "New Balance \(balance)", "Purchases"] + lines
        let preview = StatementImportService.preview(text: DocumentText(pages: [DocumentPage(index: 0, lines: text, source: .plainText)]),
                                                     format: .text, defaultCurrency: "USD", calendar: cal, now: at(8, 1))
        return try s.statements.saveStatement(preview, filename: "card.txt", fingerprint: UUID().uuidString, paymentMethodId: s.card.id,
                                              config: ReconciliationConfig(), calendar: cal)
    }

    private func confirmOnlyLine(_ s: Store, of statement: ImportedStatement, as id: UUID) throws {
        let line = try XCTUnwrap(try s.statements.fetchLines(statementId: statement.id).first)
        try s.statements.confirm(lineId: line.id, transactionId: id)
    }

    func testAFilledInTitleIsNeverLearnedAsAMerchant() throws {
        let s = try makeStore()
        var d = draft("30")
        d.categoryId = try category("Groceries", in: s)
        d.paymentMethodId = s.card.id
        let groceries = try s.transactions.save(d, categoryKinds: try kinds(s), now: now)
        XCTAssertEqual(groceries.title, "Groceries")
        try confirmOnlyLine(s, of: try cardStatement(s, ["07/08 ACME HOLDINGS 30.00"], balance: "$30.00"), as: groceries.id)
        XCTAssertEqual(try s.statements.learnedAliases(), [:], "ACME HOLDINGS isn't a shop called Groceries")

        var named = draft("45", title: "Corner Gym")
        named.paymentMethodId = s.card.id
        let gym = try s.transactions.save(named, categoryKinds: [:], now: now)
        try confirmOnlyLine(s, of: try cardStatement(s, ["07/08 ACME FITNESS 45.00"], balance: "$45.00"), as: gym.id)
        XCTAssertEqual(try s.statements.learnedAliases(), ["acme fitness": "corner gym"], "a typed name is still learned")
    }

    func testLearnedNamesCanBeSeenAndForgotten() throws {
        let s = try makeStore()
        try s.statements.learnAlias(statementDescription: "WXYZ FOODS 11", merchant: "Harbor Bakery")
        try s.statements.learnAlias(statementDescription: "ACME HOLDINGS 4411", merchant: "Corner Gym")
        try s.statements.learnAlias(statementDescription: "ACME HOLDINGS 9", merchant: "Corner Gym")
        let names = try s.statements.learnedNames()
        XCTAssertEqual(names.map(\.statementName), ["Acme Holdings", "Wxyz Foods"])
        XCTAssertEqual(names.map(\.merchant), ["Corner Gym", "Harbor Bakery"])
        XCTAssertEqual(names.map(\.detail), ["Confirmed 2 times", "Confirmed once"])
        try s.statements.forgetLearnedNames([names[0].id])
        XCTAssertEqual(try s.statements.learnedAliases(), ["wxyz foods": "harbor bakery"])
        try s.statements.forgetLearnedNames(Set(names.map(\.id)))
        XCTAssertEqual(try s.statements.learnedNames(), [])
        XCTAssertFalse(s.context.hasChanges)
    }

    func testForgettingANameKeepsAConfirmedMatch() throws {
        let s = try makeStore()
        var d = draft("30", merchant: "Corner Gym")
        d.paymentMethodId = s.card.id
        let gym = try s.transactions.save(d, categoryKinds: [:], now: now)
        let statement = try cardStatement(s, ["07/08 ACME HOLDINGS 30.00"], balance: "$30.00")
        try confirmOnlyLine(s, of: statement, as: gym.id)
        try s.statements.forgetLearnedNames(Set(try s.statements.learnedNames().map(\.id)))
        XCTAssertEqual(try s.statements.learnedAliases(), [:])
        XCTAssertEqual(try s.statements.fetchLines(statementId: statement.id).first?.matchedTransactionId, gym.id)
        XCTAssertEqual(try s.statements.fetchStatement(id: statement.id)?.reconciliationStatus, .reconciled)
        XCTAssertEqual(try s.transactions.fetch(id: gym.id)?.record, gym)
    }

    // MARK: Monthly check-ins (Net Worth > a month)

    func testAPastCheckInCanBeCorrectedAndDeleted() throws {
        let s = try makeStore()
        let investments = InvestmentRepository(context: s.context)
        for (month, bank) in [(202605, Int64(100_000)), (202606, 999_999_999), (202607, 120_000)] {
            try investments.recordSnapshot(month: month, currencyCode: "USD", cash: 0, bank: bank, investments: 0, creditCardDebt: 0, now: now)
        }
        try investments.recordSnapshot(month: 202606, currencyCode: "EUR", cash: 0, bank: 5_000, investments: 0, creditCardDebt: 0, now: now)
        func months() throws -> [NetWorthOverview.Month] {
            NetWorthOverview.make(snapshots: try s.context.fetch(FetchDescriptor<MonthlySnapshot>()).map(\.balances), holdings: [],
                                  ledger: try s.liabilities.ledger(), currencyCode: "USD", now: now, calendar: cal).history
        }
        try investments.recordSnapshot(month: 202606, currencyCode: "USD", cash: 0, bank: 110_000, investments: 0, creditCardDebt: 0, now: now)
        XCTAssertEqual(try months().map(\.netWorthMinorUnits), [100_000, 110_000, 120_000], "corrected, not added again")
        try investments.deleteSnapshot(month: 202606, currencyCode: "USD")
        XCTAssertEqual(try months().map(\.month), [202605, 202607])
        XCTAssertEqual(try s.context.fetch(FetchDescriptor<MonthlySnapshot>()).filter { $0.currencyCode == "EUR" }.count, 1, "another currency's stays")
        try investments.deleteSnapshot(month: 202601, currencyCode: "USD")
        XCTAssertEqual(try months().count, 2, "deleting a month without one changes nothing")
    }

    // MARK: Loan payment kind (Loan > a payment)

    func testAPaymentsKindAndBreakdownAreSavedTogether() throws {
        let s = try makeStore()
        let due = at(7, 1)
        var record = LoanRecord(name: "Car loan", kind: .auto, currencyCode: "USD", createdAt: at(6, 1), updatedAt: at(6, 1))
        record.nextPaymentDate = due
        let loan = try s.liabilities.createLoan(record, balanceMinorUnits: 1_000_000, asOf: at(6, 1), now: at(6, 1))
        let payment = try s.liabilities.recordPayment(LoanPaymentDraft(loanId: loan.id, amountMinorUnits: 20_000, date: due), now: now).payment
        let next = try s.liabilities.loan(id: loan.id)?.nextPaymentDate
        func stored() throws -> LoanPaymentRecord? { try s.liabilities.ledger().payments.first { $0.id == payment.id }?.payment }
        try s.liabilities.inOneSave {
            try s.liabilities.setAllocation(LoanAllocation(principalMinorUnits: 20_000), paymentId: payment.id, now: now)
            try s.liabilities.setPaymentKind(.extra, paymentId: payment.id, now: now)
        }
        XCTAssertEqual(try stored()?.kind, .extra)
        XCTAssertEqual(try stored()?.allocation?.principalMinorUnits, 20_000)
        XCTAssertEqual(try s.liabilities.loan(id: loan.id)?.nextPaymentDate, next, "the kind never moves the due date")
        // A breakdown that doesn't add up keeps the kind too.
        XCTAssertThrowsError(try s.liabilities.inOneSave {
            try s.liabilities.setAllocation(LoanAllocation(principalMinorUnits: 1), paymentId: payment.id, now: now)
            try s.liabilities.setPaymentKind(.regular, paymentId: payment.id, now: now)
        })
        XCTAssertEqual(try stored()?.kind, .extra)
        XCTAssertFalse(s.context.hasChanges)
    }

    // MARK: Financial Inbox actions follow the transition rules

    private func inboxItems(_ s: Store, dismissed: Set<String> = []) throws -> [FinancialInboxItem] {
        FinancialInboxService.snapshot(try FinancialInboxLoader.input(context: s.context, documents: [], readingMessage: nil, dismissed: dismissed,
                                                                     statementRepository: s.statements, now: at(7, 10), calendar: cal)).items
    }

    func testAttachingFromTheInboxRecordsOnceAndRefusesAStaleItem() throws {
        let s = try makeStore()
        let operations = FinancialInboxOperations(receipts: s.receipts, dismissals: FinancialInboxDismissals(defaults: try defaults()))
        let cafe = try s.transactions.save(draft("5.49", merchant: "Synthetic Cafe"), categoryKinds: [:], now: now)
        let parsed = ParsedReceipt(merchant: ParsedValue(value: "Synthetic Cafe", confidence: .high), date: ParsedValue(value: at(7, 8), confidence: .high),
                                   total: ParsedValue(value: 549, confidence: .high), currencyCode: ParsedValue(value: "USD", confidence: .high))
        let receipt = try s.receipts.savePending(ReceiptImport(jpegData: Data([0xFF, 0xD8, 0xFF, 0xE0]), fingerprint: nil,
                                                               recognizedText: "SYNTHETIC CAFE\nTOTAL 5.49", parsed: parsed), now: at(7, 9))
        let item = try XCTUnwrap(try inboxItems(s).first { $0.reference == .receipt(receipt) })
        XCTAssertEqual(item.matches.first?.transactionId, cafe.id)

        var reading = item
        reading.status = .processing
        XCTAssertThrowsError(try operations.attach(reading, toTransaction: cafe.id)) {
            XCTAssertEqual($0 as? FinancialInboxOperationError, .changedSinceShown)
        }
        XCTAssertNil(try s.receipts.transactionId(carrying: receipt), "refused before anything was saved")

        try operations.attach(item, toTransaction: cafe.id, now: now)
        XCTAssertEqual(try s.receipts.transactionId(carrying: receipt), cafe.id)
        XCTAssertFalse(try inboxItems(s).contains { $0.reference == .receipt(receipt) }, "settled")
        var settled = item
        settled.status = .recorded
        XCTAssertThrowsError(try operations.attach(settled, toTransaction: cafe.id))
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1, "attaching never adds a transaction")
    }

    func testAPairIsSetAsideAndCanBeSuggestedAgain() throws {
        let s = try makeStore()
        let store = FinancialInboxDismissals(defaults: try defaults())
        let operations = FinancialInboxOperations(receipts: s.receipts, dismissals: store)
        for _ in 0..<2 { try s.transactions.save(draft("5.49", merchant: "Synthetic Cafe"), categoryKinds: [:], now: now) }
        func pair() throws -> FinancialInboxItem? {
            try inboxItems(s, dismissed: store.all).first { if case .duplicatePair = $0.reference { true } else { false } }
        }
        let item = try XCTUnwrap(try pair())
        try operations.setAside(item)
        XCTAssertEqual(store.all, [item.id])
        XCTAssertNil(try pair())
        var done = item
        done.status = .dismissed
        XCTAssertThrowsError(try operations.setAside(done))
        // Inbox > Sort and select > Suggest Set-Aside Duplicates Again.
        store.removeAll()
        XCTAssertEqual(try pair()?.id, item.id)
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 2)
    }

    // MARK: Payment method suggestions in the receipt review

    func testAReceiptOffersTheCardItShowsThenTheUsualOne() {
        let everyday = CapturePaymentMethod(id: UUID(), name: "Everyday Checking", type: .debitCard, lastFour: "2222", isActive: true)
        let travel = CapturePaymentMethod(id: UUID(), name: "Travel Card", type: .creditCard, lastFour: "4821", isActive: true)
        let cash = CapturePaymentMethod(id: UUID(), name: "Wallet", type: .cash, lastFour: nil, isActive: true)
        let methods = [everyday, travel, cash]
        func hint(_ text: String?, usual: UUID? = nil, methods m: [CapturePaymentMethod]? = nil, chosen: UUID? = nil) -> ReceiptPaymentHint? {
            ReceiptPaymentHint.make(recognizedText: text, usual: usual, methods: m ?? methods, chosen: chosen)
        }
        XCTAssertEqual(hint("SYNTHETIC CAFE\nTOTAL 5.49\nVISA ************4821", usual: everyday.id)?.methodId, travel.id, "the receipt comes first")
        XCTAssertEqual(hint("TOTAL 5.49", usual: everyday.id), ReceiptPaymentHint(methodId: everyday.id, text: "Usually paid with Everyday Checking. Use it?"))
        XCTAssertNil(hint("VISA ****9999", usual: everyday.id), "another card paid, so the usual one isn't offered")
        XCTAssertEqual(hint("VISA ****9999", usual: cash.id)?.methodId, cash.id)
        XCTAssertNil(hint("TOTAL 5.49"))
        XCTAssertNil(hint("VISA ****4821", chosen: travel.id), "already chosen")
        var twin = travel, closed = travel
        twin.id = UUID(); closed.isActive = false
        XCTAssertNil(hint("VISA ****4821", methods: [travel, twin]), "two cards end the same way")
        XCTAssertNil(hint("VISA ****4821", methods: [closed]))
    }

    // MARK: Delete All Data

    func testRememberedColumnLayoutsAreForgotten() throws {
        let store = CSVMappingStore(defaults: try defaults())
        let source = CSVImportSource(table: try CSVParser.parse("Posted,Details,Value\n2026-10-01,Coffee,4.50"), hasHeaderRow: true)
        var mapping = CSVColumnMapping()
        mapping.date = 0; mapping.description = 1; mapping.amount = 2
        store.save(mapping, for: source)
        XCTAssertNotNil(store.mapping(for: source))
        store.removeAll()
        XCTAssertNil(store.mapping(for: source))
        XCTAssertNil(store.defaults.object(forKey: CSVMappingStore.key))
    }
}

private struct ConnectionAuthenticator: DeviceAuthenticating {
    func canAuthenticate() -> Bool { true }
    func authenticate(reason: String) async -> Bool { false }
    var biometryName: String { "Face ID" }
}

private actor ConnectionScheduler: NotificationScheduling {
    func authorization() -> ReminderAuthorization { .notDetermined }
    func requestAuthorization() -> Bool { false }
    func pendingIdentifiers() -> [String] { [] }
    func removePending(_ identifiers: [String]) {}
    func deliveredIdentifiers() -> [String] { [] }
    func removeDelivered(_ identifiers: [String]) {}
    func add(_ reminder: PlannedReminder, calendar: Calendar) throws {}
}
