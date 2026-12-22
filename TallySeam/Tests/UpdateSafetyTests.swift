import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// An update must keep everything a user has. These tests pin the names data is stored under,
/// check that every model keeps every value when the store is closed and opened again, and check
/// that the launch-time seeding after an update from v1.0 to v1.2 adds nothing twice.
/// Synthetic data only.
@MainActor
final class UpdateSafetyTests: XCTestCase {
    private var folders: [URL] = []
    private let day = Date(timeIntervalSince1970: 1_790_000_000)

    override func tearDown() async throws {
        for f in folders { try? FileManager.default.removeItem(at: f) }
        folders = []
    }

    /// A store file in a new temporary folder.
    private func newStoreURL() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "UpdateSafety-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        return folder.appending(path: "TallySeam.store")
    }

    // MARK: Names data is stored under

    func testPersistentIdentifiersAreUnchanged() throws {
        // Renaming any of these after release would reset a preference, lose receipt images or
        // leave old reminders behind. Never change them; add a migration instead.
        let keys: [String] = [
            BillReminderSettings.enabledKey,
            BillReminderSettings.daysBeforeKey,
            BillReminderSettings.minuteOfDayKey,
            BillReminderSettings.showDetailsKey,
            DescriptionAssistantFactory.preferenceKey,
            DiagnosticsSettings.enabledKey,
            DiagnosticsSettings.profileKey,
            DiagnosticsSettings.performanceKey,
            DiagnosticsSettings.crashKey,
            OnboardingStore.completedKey,
            CSVMappingStore.key,
            ReconciliationPreferences.windowKey,
        ]
        let expected: [String] = [
            "reminders.enabled",
            "reminders.daysBefore",
            "reminders.minuteOfDay",
            "reminders.showDetails",
            "assist.useOnDeviceModel",
            "diagnostics.enabled",
            "diagnostics.profile",
            "diagnostics.performance",
            "diagnostics.crash",
            "onboarding.completed",
            "csvColumnMappings.v1",
            "reconciliation.windowDays",
        ]
        XCTAssertEqual(keys, expected)
        XCTAssertEqual(Set(keys).count, 12, "every preference has its own key")
        XCTAssertEqual(OnboardingStore.completedKey, "onboarding.completed")
        XCTAssertEqual(CSVMappingStore.key, "csvColumnMappings.v1")

        XCTAssertEqual(ReceiptStorageService.folderName, "Receipts")
        let id = try XCTUnwrap(UUID(uuidString: "12345678-1234-1234-1234-1234567890AB"))
        XCTAssertEqual(ReceiptStorageService.relativePath(for: id), "Receipts/12345678-1234-1234-1234-1234567890AB.jpg")

        XCTAssertEqual(BillReminderPlanner.idPrefix, "bill-reminder.")

        let store = try PersistenceService.storeURL()
        XCTAssertTrue(store.path.hasSuffix("Store/TallySeam.store"), store.path)
        XCTAssertEqual(store.lastPathComponent, "TallySeam.store")
        XCTAssertEqual(store.deletingLastPathComponent().lastPathComponent, "Store")
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        XCTAssertEqual(store.deletingLastPathComponent().deletingLastPathComponent().resolvingSymlinksInPath().path,
                       support.resolvingSymlinksInPath().path, "the store stays in Application Support")
    }

    // MARK: Every model at the current schema

    func testEveryModelSurvivesReopenAtCurrentSchema() throws {
        let url = try newStoreURL()
        var written: [String: [String: String]] = [:]
        do {
            let first = try PersistenceService(storeURL: url)
            insertOneOfEveryModel(into: first.context)
            try first.context.save()
            written = try storedValues(in: first.context)
        }
        // The first container is gone, as after the app is closed or updated. Open the same file again.
        let reopened = try PersistenceService(storeURL: url)
        let read = try storedValues(in: reopened.context)
        XCTAssertEqual(read, written)

        // Every stored property of every model is compared, and no optional is left unset.
        let schema = Schema(versionedSchema: TallySeamCurrentSchema.self)
        XCTAssertEqual(Set(read.keys), Set(schema.entities.map { $0.name }))
        for entity in schema.entities {
            let values: [String: String] = read[entity.name] ?? [:]
            XCTAssertEqual(Set(values.keys), Set(entity.attributes.map { $0.name }), "\(entity.name): compare every stored property")
            XCTAssertFalse(values.values.contains("nil"), "\(entity.name): set every optional property")
        }
    }

    /// One row of every model, with every property set to a value that isn't its default.
    private func insertOneOfEveryModel(into context: ModelContext) {
        let categoryId = UUID(), methodId = UUID(), cardId = UUID(), receiptId = UUID(), billId = UUID(), transactionId = UUID()
        let sessionId = UUID(), statementId = UUID(), lineId = UUID(), personId = UUID(), typeId = UUID()
        let later = day.addingTimeInterval(86_400)

        let settings = AppSettings()
        settings.preferredCurrencyCode = "EUR"
        settings.firstDayOfWeek = 7
        settings.selectedDashboardPeriodRaw = DashboardPeriod.year.rawValue
        settings.requireBiometricUnlock = true
        settings.preferredAppearanceRaw = AppearancePreference.dark.rawValue
        context.insert(settings)

        context.insert(SpendingCategory(id: categoryId, name: "Synthetic Hobby", symbol: "paintbrush", colorIdentifier: "pink",
                                        kind: .expense, isSystemCategory: false, displayOrder: 42))
        context.insert(PaymentMethod(id: methodId, name: "Synthetic Card", type: .creditCard, accountNickname: "Everyday",
                                     lastFourDigits: "4242", isActive: false, createdAt: day, underlyingPaymentMethodId: cardId))

        let receipt = Receipt(id: receiptId, imageRelativePath: ReceiptStorageService.relativePath(for: receiptId), importedAt: day,
                              imageFingerprint: "dhash:00000000000000ee")
        receipt.extractedText = "SYNTHETIC SHOP 12.34"
        receipt.extractedMerchant = "Synthetic Shop"
        receipt.extractedDate = day
        receipt.extractedTotalMinorUnits = -1_234
        receipt.currencyCode = "EUR"
        receipt.reviewStatusRaw = "reviewed"
        context.insert(receipt)

        let bill = RecurringBill(id: billId, title: "Synthetic Phone", expectedAmountMinorUnits: 5_000, currencyCode: "EUR",
                                 recurrenceRule: .monthly, nextDueDate: later, isActive: false)
        bill.categoryId = categoryId
        bill.paymentMethodId = methodId
        bill.customIntervalDays = 45
        bill.notes = "Synthetic bill"
        context.insert(bill)

        context.insert(MoneyTransaction(record: TransactionRecord(
            id: transactionId, transactionDate: day, createdAt: day, updatedAt: later, amountMinorUnits: 1_234, currencyCode: "EUR",
            merchant: "Synthetic Shop", title: "Synthetic purchase", notes: "Synthetic note", transactionType: .expense,
            categoryId: categoryId, paymentMethodId: methodId, receiptId: receiptId, recurringBillId: billId,
            source: .statementImport, isVerified: false, transferGroupId: UUID(), isRefund: true,
            transferDestinationPaymentMethodId: cardId, countedMonth: 202610)))

        context.insert(Budget(id: UUID(), categoryId: categoryId, amountMinorUnits: 40_000, currencyCode: "EUR",
                              effectiveStartMonth: day, isActive: false))

        let account = FinancialAccount(id: UUID(), institutionName: "Synthetic Bank", nickname: "Card", accountType: .creditCard,
                                       lastFourDigits: "4242", currencyCode: "EUR", linkedPaymentMethodId: methodId, createdAt: day)
        account.isActive = false
        context.insert(account)

        let session = ImportSession(id: sessionId, startedAt: day)
        session.finishedAt = later
        session.statusRaw = ImportSessionStatus.completed.rawValue
        session.documentCount = 2
        session.parseIssueCount = 3
        session.confirmedMatchCount = 4
        session.newTransactionCount = 5
        session.rejectedSuggestionCount = 6
        context.insert(session)

        let statement = ImportedStatement(id: statementId, sessionId: sessionId, accountId: account.id, originalFilename: "synthetic.pdf",
                                          fingerprint: "fp-synthetic-update", documentKind: .unknown, currencyCode: "EUR", importedAt: day)
        statement.documentKindRaw = "creditCardStatement"
        statement.localDocumentPath = "Statements/synthetic.pdf"
        statement.institutionName = "Synthetic Bank"
        statement.lastFourDigits = "4242"
        statement.periodStart = day
        statement.periodEnd = later
        statement.openingBalance = -100
        statement.closingBalance = 1_134
        statement.totalDeposits = 11
        statement.totalWithdrawals = 22
        statement.totalPaymentsAndCredits = 33
        statement.totalPurchases = 1_234
        statement.totalFees = 44
        statement.totalInterest = 55
        statement.paymentDueDate = later
        statement.minimumPayment = 66
        statement.pageCount = 3
        statement.unreadLineCount = 1
        statement.processingStatusRaw = "reviewed"
        statement.reconciliationStatusRaw = "verified"
        context.insert(statement)

        let parsed = ParsedStatementLine(id: lineId, page: 2, line: 7, transactionDate: day, postingDate: later,
                                         description: "SYNTHETIC SHOP", amountMinorUnits: 1_234, direction: .moneyOut,
                                         runningBalance: 1_134, kind: .purchase, isPending: true, confidence: .high,
                                         note: nil, isEdited: true)
        let line = StatementTransaction(id: lineId, statementId: statementId, line: parsed, currencyCode: "EUR")
        line.normalizedMerchant = "synthetic shop"
        line.referenceNumber = "REF-0001"
        line.statusRaw = StatementLineStatus.matched.rawValue
        line.matchedTransactionId = transactionId
        context.insert(line)

        let candidate = MatchCandidate(transactionId: transactionId, score: 91, strength: .weak, reasons: ["Same amount"],
                                       dateDifferenceDays: 2, amountDifferenceMinorUnits: -15, merchantSimilarity: 88)
        let match = ReconciliationMatch(id: UUID(), statementTransactionId: lineId, candidate: candidate, isAmbiguous: true, isPrimary: false)
        match.strengthRaw = "strong"
        match.statusRaw = "confirmed"
        match.confirmedAt = later
        match.previousAmountMinorUnits = 1_200
        context.insert(match)

        let alias = MerchantAlias(id: UUID(), aliasKey: "synthetic shop", merchantKey: "synthetic", createdAt: day)
        alias.confirmations = 3
        context.insert(alias)

        context.insert(Investment(id: UUID(), ticker: "SYNT", name: "Synthetic Index", kind: .etf, shareMicros: 2_500_000,
                                  purchasePriceMinorUnits: 10_000, currentPriceMinorUnits: 12_000, currencyCode: "EUR",
                                  priceUpdatedAt: later, createdAt: day, notes: "Synthetic holding"))
        context.insert(MonthlySnapshot(id: UUID(), month: 202611, currencyCode: "EUR", cashMinorUnits: 1_000, bankMinorUnits: 2_000,
                                       investmentsMinorUnits: 24_000, creditCardDebtMinorUnits: 500, recordedAt: day, notes: "Synthetic month"))

        context.insert(SplitPerson(id: personId, name: "Sam", isActive: false, createdAt: day))
        context.insert(TransactionSplit(id: UUID(), transactionId: transactionId, personId: personId, shareMinorUnits: 600, createdAt: day))
        context.insert(SplitLedgerEntry(id: UUID(), personId: personId, kind: .theyPaidMe, amountMinorUnits: 300, currencyCode: "EUR",
                                        date: later, note: "Synthetic payback", linkedTransactionId: transactionId, createdAt: day))

        context.insert(SubscriptionType(id: typeId, name: "Synthetic Club", symbol: "star", displayOrder: 50, createdAt: day))
        context.insert(SubscriptionLink(id: UUID(), targetId: billId, typeId: typeId, createdAt: day))

        let reviewDay = DayKey(year: 2026, month: 9, day: 21) ?? DayKey(day, calendar: DayKey.arithmetic)
        context.insert(DailyFinancialReview(record: DailyReviewRecord(
            id: UUID(), dayKey: reviewDay, status: .reviewed, declaration: .noSpending, timeZoneIdentifier: "Asia/Tokyo",
            firstReviewedAt: day, reviewedAt: later, updatedAt: later, revision: 3,
            activityFingerprint: DailyActivityFingerprint.make([]), reviewedRecordCount: 2)))

        context.insert(InboxDraft(record: InboxDraftRecord(
            id: UUID(), createdAt: day, updatedAt: later, type: .expense, amountMinorUnits: 549, currencyCode: "EUR",
            title: "Synthetic draft", merchant: "Synthetic Cafe", notes: "Finish later", date: day, categoryId: categoryId,
            paymentMethodId: methodId, isRefund: true, source: .quickCapture)))

        // Every column set, even ones a real week fact leaves empty, so each one is compared after reopening.
        context.insert(TallyAchievementRecord(fact: TallyAchievementFact(
            id: UUID(), key: TallyAchievementKeys.week(reviewDay), kind: .qualifyingWeek, achievementId: "weekly-rhythm",
            occurredAt: day, ruleVersion: 1, celebratedAt: later, origin: .existingHistory, evidenceDay: reviewDay,
            evidenceId: UUID(), evidenceCount: 4)))

        context.insert(SpendingReserve(record: SpendingReserveRecord(
            id: UUID(), title: "Synthetic gift", amountMinorUnits: 12_000, currencyCode: "EUR", monthKey: 202_612, createdAt: day,
            updatedAt: later)))

        let goalId = UUID()
        context.insert(SavingsGoal(record: SavingsGoalRecord(
            id: goalId, title: "Synthetic trip", kind: .emergencyFund, targetMinorUnits: 250_000, currencyCode: "GBP", targetDate: later,
            symbol: "airplane", createdAt: day, updatedAt: later, archivedAt: later)))
        context.insert(GoalContribution(record: GoalContributionRecord(
            id: UUID(), goalId: goalId, amountMinorUnits: -4_500, date: later, note: "Synthetic note", createdAt: day)))

        context.insert(ExchangeRate(record: ExchangeRateRecord(
            id: UUID(), fromCurrency: "USD", toCurrency: "INR", rateText: "83.2512", effectiveDate: day, createdAt: later)))
        context.insert(Remittance(record: RemittanceRecord(
            id: UUID(), date: day, recipient: "Synthetic family", countryCode: "IN", sentMinorUnits: 50_000, sentCurrency: "USD",
            feeMinorUnits: 499, receivedMinorUnits: 4_100_000, receivedCurrency: "INR", transactionId: UUID(), feeTransactionId: UUID(),
            createdAt: later)))

        let loanId = UUID()
        var loan = LoanRecord(id: loanId, name: "Synthetic car loan", kind: .auto, lender: "Synthetic lender", currencyCode: "USD", createdAt: day)
        loan.originalPrincipalMinorUnits = 2_400_000
        loan.originalPrincipalIsEstimate = true
        loan.startDate = day
        loan.maturityDate = later
        loan.interestType = .fixed
        loan.rateMilliPercent = 6_875
        loan.accrual = .perPeriod
        loan.paymentMinorUnits = 66_277
        loan.paymentIsEstimate = true
        loan.frequency = .monthly
        loan.nextPaymentDate = later
        loan.termMonths = 60
        loan.paymentMethodId = UUID()
        loan.cardPaymentMethodId = UUID()
        loan.billId = UUID()
        loan.groupName = "Synthetic group"
        loan.status = .paidOff
        loan.graceEndDate = later
        loan.repaymentStartDate = day
        loan.promoRateMilliPercent = 0
        loan.promoEndDate = later
        loan.assetName = "Synthetic hatchback"
        loan.notes = "Synthetic note"
        loan.updatedAt = later
        loan.closedAt = later
        context.insert(LoanAccount(record: loan))
        context.insert(LoanPayment(record: LoanPaymentRecord(
            id: UUID(), loanId: loanId, transactionId: UUID(), kind: .extra,
            allocation: LoanAllocation(principalMinorUnits: 56_277, interestMinorUnits: 10_000, feesMinorUnits: 100, escrowMinorUnits: 200,
                                       insuranceMinorUnits: 300, otherMinorUnits: 400),
            createdAt: day, updatedAt: later)))
        context.insert(LoanBalanceEvent(record: LoanBalanceEventRecord(
            id: UUID(), loanId: loanId, date: day, kind: .capitalizedInterest, amountMinorUnits: 21_427, note: "Synthetic note",
            linkedTransactionId: UUID(), createdAt: later)))
        context.insert(LoanRateChange(record: LoanRateChangeRecord(
            id: UUID(), loanId: loanId, effectiveDate: day, rateMilliPercent: 7_250, note: "Synthetic note", createdAt: later)))
        let debtId = UUID()
        context.insert(PersonalDebt(record: PersonalDebtRecord(
            id: debtId, direction: .lent, counterparty: "Synthetic friend", originalMinorUnits: 50_000, currencyCode: "USD", date: day,
            dueDate: later, rateMilliPercent: 1_000, notes: "Synthetic note", transactionId: UUID(), createdAt: day, updatedAt: later,
            closedAt: later)))
        context.insert(PersonalDebtEntry(record: PersonalDebtEntryRecord(
            id: UUID(), debtId: debtId, kind: .repayment, amountMinorUnits: 20_000, date: later, note: "Synthetic note",
            transactionId: UUID(), createdAt: day)))
        var purpose = TransactionClassificationRecord(id: UUID(), transactionId: UUID(), purpose: .reimbursement, confirmedAt: day)
        purpose.counterparty = "Synthetic employer"
        purpose.channel = .ach
        purpose.loanId = loanId
        purpose.personalDebtId = debtId
        purpose.linkedTransactionId = UUID()
        purpose.expectedBackMinorUnits = 18_400
        purpose.updatedAt = later
        context.insert(TransactionClassification(record: purpose))
        context.insert(BillTerms(record: BillTermsRecord(billId: UUID(), paysAutomatically: true, remindersOff: true, startedOn: day,
                                                         trialEndsOn: later, cancelledOn: later), updatedAt: later))
        context.insert(InboxDraftPurpose(id: UUID(), draftId: UUID(), payload: Data("{\"purpose\":\"giftGiven\"}".utf8), updatedAt: later))
    }

    /// The text form of a stored value. nil stays "nil", so an unset optional is easy to spot.
    private func text(_ value: Any?) -> String {
        guard let value else { return "nil" }
        return String(describing: value)
    }

    /// The only row of one model.
    private func only<T: PersistentModel>(_ type: T.Type, in context: ModelContext) throws -> T {
        let rows: [T] = try context.fetch(FetchDescriptor<T>())
        XCTAssertEqual(rows.count, 1, "\(T.self)")
        return try XCTUnwrap(rows.first)
    }

    /// Every stored property of every model, by model name and property name.
    private func storedValues(in context: ModelContext) throws -> [String: [String: String]] {
        var all: [String: [String: String]] = [:]

        let s = try only(AppSettings.self, in: context)
        let settings: [String: String] = [
            "preferredCurrencyCode": text(s.preferredCurrencyCode), "firstDayOfWeek": text(s.firstDayOfWeek),
            "selectedDashboardPeriodRaw": text(s.selectedDashboardPeriodRaw), "requireBiometricUnlock": text(s.requireBiometricUnlock),
            "preferredAppearanceRaw": text(s.preferredAppearanceRaw),
        ]
        all["AppSettings"] = settings

        let c = try only(SpendingCategory.self, in: context)
        let category: [String: String] = [
            "id": text(c.id), "name": text(c.name), "symbol": text(c.symbol), "colorIdentifier": text(c.colorIdentifier),
            "kindRaw": text(c.kindRaw), "isSystemCategory": text(c.isSystemCategory), "displayOrder": text(c.displayOrder),
        ]
        all["SpendingCategory"] = category

        let m = try only(PaymentMethod.self, in: context)
        let method: [String: String] = [
            "id": text(m.id), "name": text(m.name), "typeRaw": text(m.typeRaw), "accountNickname": text(m.accountNickname),
            "lastFourDigits": text(m.lastFourDigits), "isActive": text(m.isActive), "createdAt": text(m.createdAt),
            "underlyingPaymentMethodId": text(m.underlyingPaymentMethodId),
        ]
        all["PaymentMethod"] = method

        let r = try only(Receipt.self, in: context)
        let receipt: [String: String] = [
            "id": text(r.id), "imageRelativePath": text(r.imageRelativePath), "importedAt": text(r.importedAt),
            "extractedText": text(r.extractedText), "extractedMerchant": text(r.extractedMerchant), "extractedDate": text(r.extractedDate),
            "extractedTotalMinorUnits": text(r.extractedTotalMinorUnits), "currencyCode": text(r.currencyCode),
            "reviewStatusRaw": text(r.reviewStatusRaw), "imageFingerprint": text(r.imageFingerprint),
        ]
        all["Receipt"] = receipt

        let b = try only(RecurringBill.self, in: context)
        let bill: [String: String] = [
            "id": text(b.id), "title": text(b.title), "expectedAmountMinorUnits": text(b.expectedAmountMinorUnits),
            "currencyCode": text(b.currencyCode), "categoryId": text(b.categoryId), "paymentMethodId": text(b.paymentMethodId),
            "recurrenceRaw": text(b.recurrenceRaw), "customIntervalDays": text(b.customIntervalDays), "nextDueDate": text(b.nextDueDate),
            "isActive": text(b.isActive), "notes": text(b.notes),
        ]
        all["RecurringBill"] = bill

        let t = try only(MoneyTransaction.self, in: context)
        let transaction: [String: String] = [
            "id": text(t.id), "transactionDate": text(t.transactionDate), "createdAt": text(t.createdAt), "updatedAt": text(t.updatedAt),
            "amountMinorUnits": text(t.amountMinorUnits), "currencyCode": text(t.currencyCode), "merchant": text(t.merchant),
            "title": text(t.title), "notes": text(t.notes), "transactionTypeRaw": text(t.transactionTypeRaw),
            "categoryId": text(t.categoryId), "paymentMethodId": text(t.paymentMethodId), "receiptId": text(t.receiptId),
            "recurringBillId": text(t.recurringBillId), "sourceRaw": text(t.sourceRaw), "isVerified": text(t.isVerified),
            "transferGroupId": text(t.transferGroupId), "isRefund": text(t.isRefund),
            "transferDestinationPaymentMethodId": text(t.transferDestinationPaymentMethodId), "countedMonth": text(t.countedMonth),
        ]
        all["MoneyTransaction"] = transaction

        let bu = try only(Budget.self, in: context)
        let budget: [String: String] = [
            "id": text(bu.id), "categoryId": text(bu.categoryId), "amountMinorUnits": text(bu.amountMinorUnits),
            "currencyCode": text(bu.currencyCode), "periodRaw": text(bu.periodRaw), "effectiveStartMonth": text(bu.effectiveStartMonth),
            "isActive": text(bu.isActive),
        ]
        all["Budget"] = budget

        let a = try only(FinancialAccount.self, in: context)
        let account: [String: String] = [
            "id": text(a.id), "institutionName": text(a.institutionName), "nickname": text(a.nickname),
            "accountTypeRaw": text(a.accountTypeRaw), "lastFourDigits": text(a.lastFourDigits), "currencyCode": text(a.currencyCode),
            "isActive": text(a.isActive), "createdAt": text(a.createdAt), "linkedPaymentMethodId": text(a.linkedPaymentMethodId),
        ]
        all["FinancialAccount"] = account

        let se = try only(ImportSession.self, in: context)
        let session: [String: String] = [
            "id": text(se.id), "startedAt": text(se.startedAt), "finishedAt": text(se.finishedAt), "statusRaw": text(se.statusRaw),
            "documentCount": text(se.documentCount), "parseIssueCount": text(se.parseIssueCount),
            "confirmedMatchCount": text(se.confirmedMatchCount), "newTransactionCount": text(se.newTransactionCount),
            "rejectedSuggestionCount": text(se.rejectedSuggestionCount),
        ]
        all["ImportSession"] = session

        let st = try only(ImportedStatement.self, in: context)
        let statement: [String: String] = [
            "id": text(st.id), "sessionId": text(st.sessionId), "accountId": text(st.accountId),
            "originalFilename": text(st.originalFilename), "localDocumentPath": text(st.localDocumentPath),
            "fingerprint": text(st.fingerprint), "documentKindRaw": text(st.documentKindRaw), "institutionName": text(st.institutionName),
            "lastFourDigits": text(st.lastFourDigits), "periodStart": text(st.periodStart), "periodEnd": text(st.periodEnd),
            "openingBalance": text(st.openingBalance), "closingBalance": text(st.closingBalance), "totalDeposits": text(st.totalDeposits),
            "totalWithdrawals": text(st.totalWithdrawals), "totalPaymentsAndCredits": text(st.totalPaymentsAndCredits),
            "totalPurchases": text(st.totalPurchases), "totalFees": text(st.totalFees), "totalInterest": text(st.totalInterest),
            "paymentDueDate": text(st.paymentDueDate), "minimumPayment": text(st.minimumPayment), "currencyCode": text(st.currencyCode),
            "importedAt": text(st.importedAt), "pageCount": text(st.pageCount), "unreadLineCount": text(st.unreadLineCount),
            "processingStatusRaw": text(st.processingStatusRaw), "reconciliationStatusRaw": text(st.reconciliationStatusRaw),
        ]
        all["ImportedStatement"] = statement

        let l = try only(StatementTransaction.self, in: context)
        let line: [String: String] = [
            "id": text(l.id), "statementId": text(l.statementId), "transactionDate": text(l.transactionDate),
            "postingDate": text(l.postingDate), "originalDescription": text(l.originalDescription),
            "normalizedMerchant": text(l.normalizedMerchant), "amountMinorUnits": text(l.amountMinorUnits),
            "currencyCode": text(l.currencyCode), "directionRaw": text(l.directionRaw), "kindRaw": text(l.kindRaw),
            "referenceNumber": text(l.referenceNumber), "sourcePage": text(l.sourcePage), "sourceLine": text(l.sourceLine),
            "confidenceRaw": text(l.confidenceRaw), "isPending": text(l.isPending), "wasEditedByUser": text(l.wasEditedByUser),
            "runningBalance": text(l.runningBalance), "statusRaw": text(l.statusRaw), "matchedTransactionId": text(l.matchedTransactionId),
        ]
        all["StatementTransaction"] = line

        let ma = try only(ReconciliationMatch.self, in: context)
        let match: [String: String] = [
            "id": text(ma.id), "statementTransactionId": text(ma.statementTransactionId), "transactionId": text(ma.transactionId),
            "score": text(ma.score), "strengthRaw": text(ma.strengthRaw), "reasonsText": text(ma.reasonsText),
            "dateDifferenceDays": text(ma.dateDifferenceDays), "amountDifferenceMinorUnits": text(ma.amountDifferenceMinorUnits),
            "merchantSimilarity": text(ma.merchantSimilarity), "isAmbiguous": text(ma.isAmbiguous), "isPrimary": text(ma.isPrimary),
            "statusRaw": text(ma.statusRaw), "confirmedAt": text(ma.confirmedAt), "previousAmountMinorUnits": text(ma.previousAmountMinorUnits),
        ]
        all["ReconciliationMatch"] = match

        let al = try only(MerchantAlias.self, in: context)
        let alias: [String: String] = [
            "id": text(al.id), "aliasKey": text(al.aliasKey), "merchantKey": text(al.merchantKey),
            "confirmations": text(al.confirmations), "createdAt": text(al.createdAt),
        ]
        all["MerchantAlias"] = alias

        let i = try only(Investment.self, in: context)
        let investment: [String: String] = [
            "id": text(i.id), "ticker": text(i.ticker), "name": text(i.name), "kindRaw": text(i.kindRaw), "shareMicros": text(i.shareMicros),
            "purchasePriceMinorUnits": text(i.purchasePriceMinorUnits), "currentPriceMinorUnits": text(i.currentPriceMinorUnits),
            "currencyCode": text(i.currencyCode), "priceUpdatedAt": text(i.priceUpdatedAt), "createdAt": text(i.createdAt),
            "notes": text(i.notes),
        ]
        all["Investment"] = investment

        let sn = try only(MonthlySnapshot.self, in: context)
        let snapshot: [String: String] = [
            "id": text(sn.id), "month": text(sn.month), "currencyCode": text(sn.currencyCode), "cashMinorUnits": text(sn.cashMinorUnits),
            "bankMinorUnits": text(sn.bankMinorUnits), "investmentsMinorUnits": text(sn.investmentsMinorUnits),
            "creditCardDebtMinorUnits": text(sn.creditCardDebtMinorUnits), "recordedAt": text(sn.recordedAt), "notes": text(sn.notes),
        ]
        all["MonthlySnapshot"] = snapshot

        let p = try only(SplitPerson.self, in: context)
        let person: [String: String] = [
            "id": text(p.id), "name": text(p.name), "isActive": text(p.isActive), "createdAt": text(p.createdAt),
        ]
        all["SplitPerson"] = person

        let sh = try only(TransactionSplit.self, in: context)
        let share: [String: String] = [
            "id": text(sh.id), "transactionId": text(sh.transactionId), "personId": text(sh.personId),
            "shareMinorUnits": text(sh.shareMinorUnits), "createdAt": text(sh.createdAt),
        ]
        all["TransactionSplit"] = share

        let e = try only(SplitLedgerEntry.self, in: context)
        let entry: [String: String] = [
            "id": text(e.id), "personId": text(e.personId), "kindRaw": text(e.kindRaw), "amountMinorUnits": text(e.amountMinorUnits),
            "currencyCode": text(e.currencyCode), "date": text(e.date), "note": text(e.note),
            "linkedTransactionId": text(e.linkedTransactionId), "createdAt": text(e.createdAt),
        ]
        all["SplitLedgerEntry"] = entry

        let ty = try only(SubscriptionType.self, in: context)
        let type: [String: String] = [
            "id": text(ty.id), "name": text(ty.name), "symbol": text(ty.symbol), "displayOrder": text(ty.displayOrder),
            "createdAt": text(ty.createdAt),
        ]
        all["SubscriptionType"] = type

        let li = try only(SubscriptionLink.self, in: context)
        let link: [String: String] = [
            "id": text(li.id), "targetId": text(li.targetId), "typeId": text(li.typeId), "createdAt": text(li.createdAt),
        ]
        all["SubscriptionLink"] = link

        let dr = try only(DailyFinancialReview.self, in: context)
        let review: [String: String] = [
            "id": text(dr.id), "dayKey": text(dr.dayKey), "statusRaw": text(dr.statusRaw), "declarationRaw": text(dr.declarationRaw),
            "timeZoneIdentifier": text(dr.timeZoneIdentifier), "firstReviewedAt": text(dr.firstReviewedAt), "reviewedAt": text(dr.reviewedAt),
            "updatedAt": text(dr.updatedAt), "revision": text(dr.revision), "activityFingerprint": text(dr.activityFingerprint),
            "reviewedRecordCount": text(dr.reviewedRecordCount),
        ]
        all["DailyFinancialReview"] = review

        let dd = try only(InboxDraft.self, in: context)
        let draft: [String: String] = [
            "id": text(dd.id), "createdAt": text(dd.createdAt), "updatedAt": text(dd.updatedAt), "typeRaw": text(dd.typeRaw),
            "amountMinorUnits": text(dd.amountMinorUnits), "currencyCode": text(dd.currencyCode), "title": text(dd.title),
            "merchant": text(dd.merchant), "notes": text(dd.notes), "date": text(dd.date), "categoryId": text(dd.categoryId),
            "paymentMethodId": text(dd.paymentMethodId), "isRefund": text(dd.isRefund), "sourceRaw": text(dd.sourceRaw),
        ]
        all["InboxDraft"] = draft

        let ar = try only(TallyAchievementRecord.self, in: context)
        let achievement: [String: String] = [
            "id": text(ar.id), "key": text(ar.key), "kindRaw": text(ar.kindRaw), "achievementId": text(ar.achievementId),
            "occurredAt": text(ar.occurredAt), "ruleVersion": text(ar.ruleVersion), "celebratedAt": text(ar.celebratedAt),
            "originRaw": text(ar.originRaw), "evidenceDay": text(ar.evidenceDay), "evidenceId": text(ar.evidenceId),
            "evidenceCount": text(ar.evidenceCount),
        ]
        all["TallyAchievementRecord"] = achievement

        let sr = try only(SpendingReserve.self, in: context)
        all["SpendingReserve"] = [
            "id": text(sr.id), "title": text(sr.title), "amountMinorUnits": text(sr.amountMinorUnits), "currencyCode": text(sr.currencyCode),
            "monthKey": text(sr.monthKey), "createdAt": text(sr.createdAt), "updatedAt": text(sr.updatedAt),
        ]

        let sg = try only(SavingsGoal.self, in: context)
        all["SavingsGoal"] = [
            "id": text(sg.id), "title": text(sg.title), "kindRaw": text(sg.kindRaw), "targetMinorUnits": text(sg.targetMinorUnits),
            "currencyCode": text(sg.currencyCode), "targetDate": text(sg.targetDate), "symbol": text(sg.symbol), "createdAt": text(sg.createdAt),
            "updatedAt": text(sg.updatedAt), "archivedAt": text(sg.archivedAt),
        ]

        let gc = try only(GoalContribution.self, in: context)
        all["GoalContribution"] = [
            "id": text(gc.id), "goalId": text(gc.goalId), "amountMinorUnits": text(gc.amountMinorUnits), "date": text(gc.date),
            "note": text(gc.note), "createdAt": text(gc.createdAt),
        ]

        let er = try only(ExchangeRate.self, in: context)
        all["ExchangeRate"] = [
            "id": text(er.id), "fromCurrency": text(er.fromCurrency), "toCurrency": text(er.toCurrency), "rateText": text(er.rateText),
            "effectiveDate": text(er.effectiveDate), "createdAt": text(er.createdAt),
        ]

        let rm = try only(Remittance.self, in: context)
        all["Remittance"] = [
            "id": text(rm.id), "date": text(rm.date), "recipient": text(rm.recipient), "countryCode": text(rm.countryCode),
            "sentMinorUnits": text(rm.sentMinorUnits), "sentCurrency": text(rm.sentCurrency), "feeMinorUnits": text(rm.feeMinorUnits),
            "receivedMinorUnits": text(rm.receivedMinorUnits), "receivedCurrency": text(rm.receivedCurrency),
            "transactionId": text(rm.transactionId), "feeTransactionId": text(rm.feeTransactionId), "createdAt": text(rm.createdAt),
        ]

        let be = try only(LoanBalanceEvent.self, in: context)
        all["LoanBalanceEvent"] = [
            "amountMinorUnits": text(be.amountMinorUnits), "createdAt": text(be.createdAt), "date": text(be.date), "id": text(be.id),
            "kindRaw": text(be.kindRaw), "linkedTransactionId": text(be.linkedTransactionId), "loanId": text(be.loanId), "note": text(be.note),
        ]

        let de = try only(PersonalDebtEntry.self, in: context)
        all["PersonalDebtEntry"] = [
            "amountMinorUnits": text(de.amountMinorUnits), "createdAt": text(de.createdAt), "date": text(de.date), "debtId": text(de.debtId),
            "id": text(de.id), "kindRaw": text(de.kindRaw), "note": text(de.note), "transactionId": text(de.transactionId),
        ]

        let pd = try only(PersonalDebt.self, in: context)
        all["PersonalDebt"] = [
            "closedAt": text(pd.closedAt), "counterparty": text(pd.counterparty), "createdAt": text(pd.createdAt), "currencyCode": text(pd.currencyCode),
            "date": text(pd.date), "directionRaw": text(pd.directionRaw), "dueDate": text(pd.dueDate), "id": text(pd.id),
            "notes": text(pd.notes), "originalMinorUnits": text(pd.originalMinorUnits), "rateMilliPercent": text(pd.rateMilliPercent), "transactionId": text(pd.transactionId),
            "updatedAt": text(pd.updatedAt),
        ]

        let la = try only(LoanAccount.self, in: context)
        all["LoanAccount"] = [
            "accrualRaw": text(la.accrualRaw), "assetName": text(la.assetName), "billId": text(la.billId), "cardPaymentMethodId": text(la.cardPaymentMethodId),
            "closedAt": text(la.closedAt), "createdAt": text(la.createdAt), "currencyCode": text(la.currencyCode), "frequencyRaw": text(la.frequencyRaw),
            "graceEndDate": text(la.graceEndDate), "groupName": text(la.groupName), "id": text(la.id), "interestTypeRaw": text(la.interestTypeRaw),
            "kindRaw": text(la.kindRaw), "lender": text(la.lender), "maturityDate": text(la.maturityDate), "name": text(la.name),
            "nextPaymentDate": text(la.nextPaymentDate), "notes": text(la.notes), "originalPrincipalIsEstimate": text(la.originalPrincipalIsEstimate), "originalPrincipalMinorUnits": text(la.originalPrincipalMinorUnits),
            "paymentIsEstimate": text(la.paymentIsEstimate), "paymentMethodId": text(la.paymentMethodId), "paymentMinorUnits": text(la.paymentMinorUnits), "promoEndDate": text(la.promoEndDate),
            "promoRateMilliPercent": text(la.promoRateMilliPercent), "rateMilliPercent": text(la.rateMilliPercent), "repaymentStartDate": text(la.repaymentStartDate), "startDate": text(la.startDate),
            "statusRaw": text(la.statusRaw), "termMonths": text(la.termMonths), "updatedAt": text(la.updatedAt),
        ]

        let tc = try only(TransactionClassification.self, in: context)
        all["TransactionClassification"] = [
            "channelRaw": text(tc.channelRaw), "confirmedAt": text(tc.confirmedAt), "counterparty": text(tc.counterparty), "expectedBackMinorUnits": text(tc.expectedBackMinorUnits),
            "id": text(tc.id), "linkedTransactionId": text(tc.linkedTransactionId), "loanId": text(tc.loanId), "personalDebtId": text(tc.personalDebtId),
            "purposeRaw": text(tc.purposeRaw), "transactionId": text(tc.transactionId), "updatedAt": text(tc.updatedAt),
        ]

        let rc = try only(LoanRateChange.self, in: context)
        all["LoanRateChange"] = [
            "createdAt": text(rc.createdAt), "effectiveDate": text(rc.effectiveDate), "id": text(rc.id), "loanId": text(rc.loanId),
            "note": text(rc.note), "rateMilliPercent": text(rc.rateMilliPercent),
        ]

        let lp = try only(LoanPayment.self, in: context)
        all["LoanPayment"] = [
            "createdAt": text(lp.createdAt), "escrowMinorUnits": text(lp.escrowMinorUnits), "feesMinorUnits": text(lp.feesMinorUnits), "id": text(lp.id),
            "insuranceMinorUnits": text(lp.insuranceMinorUnits), "interestMinorUnits": text(lp.interestMinorUnits), "isAllocated": text(lp.isAllocated), "kindRaw": text(lp.kindRaw),
            "loanId": text(lp.loanId), "otherMinorUnits": text(lp.otherMinorUnits), "principalMinorUnits": text(lp.principalMinorUnits), "transactionId": text(lp.transactionId),
            "updatedAt": text(lp.updatedAt),
        ]

        let dp = try only(InboxDraftPurpose.self, in: context)
        all["InboxDraftPurpose"] = [
            "draftId": text(dp.draftId), "id": text(dp.id), "payload": text(dp.payload.base64EncodedString()), "updatedAt": text(dp.updatedAt),
        ]

        let bt = try only(BillTerms.self, in: context)
        all["BillTerms"] = [
            "billId": text(bt.billId), "cancelledOn": text(bt.cancelledOn), "id": text(bt.id), "paysAutomatically": text(bt.paysAutomatically),
            "remindersOff": text(bt.remindersOff), "startedOn": text(bt.startedOn), "trialEndsOn": text(bt.trialEndsOn), "updatedAt": text(bt.updatedAt),
        ]

        return all
    }

    // MARK: Updates from v1.0 to v1.2 (schemas 5.0.0 and 6.0.0)

    /// Writes a store with an older schema (V5 and V6 use the live model types) and closes it.
    private func writeStore(_ version: any VersionedSchema.Type, insert: (ModelContext) -> Void) throws -> URL {
        let url = try newStoreURL()
        do {
            let schema = Schema(versionedSchema: version)
            let old = try ModelContainer(for: schema, configurations: [ModelConfiguration(schema: schema, url: url, cloudKitDatabase: .none)])
            let context = ModelContext(old)
            insert(context)
            try context.save()
        }
        return url
    }

    func testVersion5And6StoresSeedOnceAfterUpdate() throws {
        let transactionId = UUID(), customId = UUID(), snapshotId = UUID(), personId = UUID(), shareId = UUID(), entryId = UUID()
        let created = day
        // What v1.0 and v1.1 (schema 5.0.0) stored after first launch and some use.
        func addVersion5Data(_ context: ModelContext) {
            DefaultCategories.makeAll().forEach { context.insert($0) }
            context.insert(SpendingCategory(id: customId, name: "Synthetic Hobby", symbol: "paintbrush", colorIdentifier: "pink",
                                            kind: .expense, isSystemCategory: false, displayOrder: 99))
            let settings = AppSettings()
            settings.requireBiometricUnlock = true
            settings.preferredCurrencyCode = "EUR"
            context.insert(settings)
            context.insert(MoneyTransaction(record: TransactionRecord(id: transactionId, transactionDate: created, amountMinorUnits: 4_321,
                                                                      currencyCode: "EUR", title: "Synthetic", transactionType: .expense,
                                                                      categoryId: customId)))
            context.insert(MonthlySnapshot(id: snapshotId, month: 202611, currencyCode: "EUR", cashMinorUnits: 100, bankMinorUnits: 200,
                                           investmentsMinorUnits: 300, creditCardDebtMinorUnits: 50, recordedAt: created))
        }

        let v5 = try PersistenceService(storeURL: try writeStore(TallySeamSchemaV5.self) { addVersion5Data($0) })
        try v5.seedDefaultsIfNeeded()
        try v5.seedDefaultsIfNeeded()
        try assertKeptAndSeededOnce(v5, transactionId: transactionId, customId: customId, snapshotId: snapshotId)

        // v1.2 (schema 6.0.0) added splits.
        let v6 = try PersistenceService(storeURL: try writeStore(TallySeamSchemaV6.self) { context in
            addVersion5Data(context)
            context.insert(SplitPerson(id: personId, name: "Sam", createdAt: created))
            context.insert(TransactionSplit(id: shareId, transactionId: transactionId, personId: personId, shareMinorUnits: 1_000, createdAt: created))
            context.insert(SplitLedgerEntry(id: entryId, personId: personId, kind: .theyPaidMe, amountMinorUnits: 400, currencyCode: "EUR",
                                            date: created, createdAt: created))
        })
        try v6.seedDefaultsIfNeeded()
        try v6.seedDefaultsIfNeeded()
        try assertKeptAndSeededOnce(v6, transactionId: transactionId, customId: customId, snapshotId: snapshotId)
        XCTAssertEqual(try v6.context.fetch(FetchDescriptor<SplitPerson>()).map(\.id), [personId])
        XCTAssertEqual(try v6.context.fetch(FetchDescriptor<TransactionSplit>()).first?.shareMinorUnits, 1_000)
        XCTAssertEqual(try v6.context.fetch(FetchDescriptor<SplitLedgerEntry>()).first?.amountMinorUnits, 400)
        XCTAssertEqual(try v6.context.fetch(FetchDescriptor<SplitLedgerEntry>()).first?.id, entryId)
    }

    private func assertKeptAndSeededOnce(_ p: PersistenceService, transactionId: UUID, customId: UUID, snapshotId: UUID,
                                         file: StaticString = #filePath, line: UInt = #line) throws {
        let defaults = DefaultCategories.makeAll().count
        let categories = try p.context.fetch(FetchDescriptor<SpendingCategory>())
        XCTAssertEqual(categories.count, defaults + 1, "no category is added twice", file: file, line: line)
        XCTAssertEqual(categories.filter(\.isSystemCategory).count, defaults, file: file, line: line)
        XCTAssertEqual(categories.first { $0.id == customId }?.name, "Synthetic Hobby", file: file, line: line)

        let settings = try p.context.fetch(FetchDescriptor<AppSettings>())
        XCTAssertEqual(settings.count, 1, "one settings row", file: file, line: line)
        XCTAssertEqual(settings.first?.requireBiometricUnlock, true, "the app lock stays on", file: file, line: line)
        XCTAssertEqual(settings.first?.preferredCurrencyCode, "EUR", file: file, line: line)

        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<SubscriptionType>()), DefaultSubscriptionTypes.makeAll().count,
                       "the 7.0.0 subscription types are added once", file: file, line: line)

        let transaction = try XCTUnwrap(TransactionRepository(context: p.context).fetch(id: transactionId), file: file, line: line)
        XCTAssertEqual(transaction.amountMinorUnits, 4_321, file: file, line: line)
        XCTAssertEqual(transaction.categoryId, customId, file: file, line: line)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 1, file: file, line: line)

        let snapshot = try XCTUnwrap(p.context.fetch(FetchDescriptor<MonthlySnapshot>()).first, file: file, line: line)
        XCTAssertEqual(snapshot.id, snapshotId, file: file, line: line)
        XCTAssertEqual(snapshot.cashMinorUnits, 100, file: file, line: line)
        XCTAssertEqual(snapshot.creditCardDebtMinorUnits, 50, file: file, line: line)
    }
}
