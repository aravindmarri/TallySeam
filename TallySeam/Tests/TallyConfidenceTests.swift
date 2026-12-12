import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 1: Tally Confidence calculations. Pure, deterministic, synthetic data only.
final class TallyConfidenceTests: XCTestCase {
    private let service = TallyConfidenceService()
    private let food = UUID(), salaryCategory = UUID()
    private let cardMethod = UUID(), bankMethod = UUID(), cashMethod = UUID()
    private let cardAccount = UUID(), bankAccount = UUID()

    private func calendar(_ zone: String = "America/Denver") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, hour: Int = 12, cal: Calendar? = nil) -> Date {
        (cal ?? calendar()).date(from: DateComponents(year: y, month: m, day: d, hour: hour))!
    }

    private var march: DateRange { calendar().monthRange(containing: date(2026, 3, 15)) }

    private func expense(_ amount: Int64, day: Int, merchant: String = "Synthetic Grocer", currency: String = "USD",
                         category: UUID?? = nil, method: UUID?? = nil, refund: Bool = false, id: UUID = UUID()) -> TransactionRecord {
        TransactionRecord(id: id, transactionDate: date(2026, 3, day), amountMinorUnits: amount, currencyCode: currency, merchant: merchant,
                          title: merchant, transactionType: .expense, categoryId: category ?? food, paymentMethodId: method ?? cardMethod,
                          isRefund: refund)
    }

    private func card(_ ids: Set<UUID>? = nil) -> ConfidenceAccount {
        ConfidenceAccount(paymentMethodId: cardMethod, name: "Synthetic Card", type: .creditCard, financialAccountIds: ids ?? [cardAccount])
    }

    private func statement(_ id: UUID = UUID(), account: UUID? = nil, end: Date? = nil, verdict: BalanceVerdict = .verified,
                           name: String = "Synthetic Card") -> ConfidenceStatement {
        ConfidenceStatement(id: id, accountId: account ?? cardAccount, periodStart: date(2026, 3, 1), periodEnd: end ?? date(2026, 3, 31),
                            importedAt: date(2026, 4, 3), balanceVerdict: verdict, displayName: name)
    }

    private func line(_ statementId: UUID, day: Int, status: StatementLineStatus, matched: UUID? = nil, pending: Bool = false) -> ConfidenceStatementLine {
        ConfidenceStatementLine(id: UUID(), statementId: statementId, transactionDate: date(2026, 3, day), status: status,
                                matchedTransactionId: matched, isPending: pending)
    }

    private func input(_ records: [TransactionRecord] = [], lines: [ConfidenceStatementLine] = [], statements: [ConfidenceStatement] = [],
                       accounts: [ConfidenceAccount] = [], hasPaymentMethods: Bool = true, receipts: Int = 0,
                       today: Date? = nil, period: DateRange? = nil, cal: Calendar? = nil, currency: String = "USD") -> TallyConfidenceInput {
        TallyConfidenceInput(period: period ?? march, today: today ?? date(2026, 4, 5), calendar: cal ?? calendar(), currencyCode: currency,
                             transactions: records, statementLines: lines, statements: statements, accounts: accounts,
                             hasPaymentMethods: hasPaymentMethods, pendingReceiptCount: receipts, latestCheckIn: nil)
    }

    // MARK: - Empty and insufficient

    func testEmptyDatabaseIsANewUserWithNoScore() {
        let r = service.evaluate(input())
        XCTAssertEqual(r.state, .newUser)
        XCTAssertNil(r.aggregate, "No records must never produce a score, least of all 100%.")
        XCTAssertTrue(r.indicators.allSatisfy { !$0.measure.isMeasured })
        XCTAssertEqual(r.recommendations, [])
        XCTAssertEqual(r.outstandingCount, 0)
    }

    func testTooFewRecordsIsInsufficientNotAScore() {
        let r = service.evaluate(input([expense(1_000, day: 3), expense(2_000, day: 4)], hasPaymentMethods: true))
        guard case .insufficient = r.indicator(.recordDetails)?.measure else { return XCTFail("expected insufficient") }
        XCTAssertNil(r.aggregate)
        XCTAssertEqual(r.state, .notEnoughData)
    }

    func testHistoryWithNothingInThePeriodIsNotApplicable() {
        let old = TransactionRecord(transactionDate: date(2025, 12, 5), amountMinorUnits: 500, title: "Synthetic", transactionType: .expense, categoryId: food)
        let r = service.evaluate(input([old], hasPaymentMethods: false))
        guard case .notApplicable = r.indicator(.recordDetails)?.measure else { return XCTFail("expected not applicable") }
        XCTAssertNil(r.aggregate)
    }

    // MARK: - Statements

    func testNoImportedStatementsLeavesThoseIndicatorsOut() {
        let records = (1...5).map { expense(1_000, day: $0, merchant: "Shop \($0)") }
        let r = service.evaluate(input(records, accounts: [card()]))
        guard case .notApplicable = r.indicator(.statementReconciliation)?.measure else { return XCTFail() }
        guard case .notApplicable = r.indicator(.accountBalances)?.measure else { return XCTFail() }
        XCTAssertEqual(r.aggregate, ConfidenceAggregate(percent: 100, basedOn: [.recordDetails], possibleCount: 3))
        XCTAssertEqual(r.state, .allReviewed, "Not importing statements is a choice, never a penalty.")
        XCTAssertEqual(r.recommendations.map(\.kind), [.importFirstStatement])
    }

    func testFullyReconciledStatement() {
        let s = statement()
        let records = (1...4).map { expense(1_000, day: $0, merchant: "Shop \($0)") }
        let lines = records.enumerated().map { line(s.id, day: $0.offset + 1, status: .matched, matched: $0.element.id) }
        let r = service.evaluate(input(records, lines: lines, statements: [s], accounts: [card()]))
        XCTAssertEqual(r.indicator(.statementReconciliation)?.measure, .measured(numerator: 4, denominator: 4))
        XCTAssertEqual(r.indicator(.accountBalances)?.measure, .measured(numerator: 1, denominator: 1))
        XCTAssertEqual(r.records.statementSupported, 4)
        XCTAssertEqual(r.statements.spendingPercent, 100)
        XCTAssertEqual(r.statements.balanceVerified, 1)
        XCTAssertEqual(r.aggregate?.percent, 100)
        XCTAssertEqual(r.state, .allReviewed)
        XCTAssertEqual(r.recommendations, [])
    }

    func testPartiallyReconciledStatementRoundsDown() {
        let s = statement()
        let records = (1...3).map { expense(1_000, day: $0, merchant: "Shop \($0)") }
        let lines = [line(s.id, day: 1, status: .matched, matched: records[0].id),
                     line(s.id, day: 2, status: .skipped),
                     line(s.id, day: 3, status: .suggested),
                     line(s.id, day: 4, status: .unmatched, pending: true)]
        let r = service.evaluate(input(records, lines: lines, statements: [s], accounts: [card()]))
        XCTAssertEqual(r.indicator(.statementReconciliation)?.measure, .measured(numerator: 2, denominator: 3))
        XCTAssertEqual(r.indicator(.statementReconciliation)?.measure.percent, 66, "2 of 3 is 66%, never rounded up to 67%.")
        XCTAssertEqual(r.statements.pendingLinesExcluded, 1)
        XCTAssertEqual(r.statements.spendingPercent, 33)
        XCTAssertEqual(r.state, .attentionNeeded)
        let review = r.recommendations.first { $0.kind == .reviewStatementLines }
        XCTAssertEqual(review?.title, "Review 1 statement line")
        XCTAssertEqual(review?.destination, .statement(s.id))
    }

    func testFailedBalanceValidationIsSeparateFromMatching() {
        let s = statement(verdict: .differences)
        let records = (1...3).map { expense(1_000, day: $0, merchant: "Shop \($0)") }
        let lines = records.enumerated().map { line(s.id, day: $0.offset + 1, status: .matched, matched: $0.element.id) }
        let r = service.evaluate(input(records, lines: lines, statements: [s], accounts: [card()]))
        // Every line matched, yet the balance doesn't add up: both facts are reported, neither hides the other.
        XCTAssertEqual(r.indicator(.statementReconciliation)?.measure.percent, 100)
        XCTAssertEqual(r.indicator(.accountBalances)?.measure, .measured(numerator: 0, denominator: 1))
        XCTAssertEqual(r.balances.accounts.first?.state, .needsReview(s.balanceDate, .differences))
        XCTAssertEqual(r.statements.balanceDifferences, 1)
        XCTAssertEqual(r.state, .attentionNeeded)
        XCTAssertEqual(r.recommendations.first?.kind, .resolveBalanceDifference)
        XCTAssertEqual(r.recommendations.first?.destination, .statement(s.id))
    }

    func testUnmatchedTransactionsAreNotPenalisedAsIncomplete() {
        let s = statement()
        let records = (1...4).map { expense(1_000, day: $0, merchant: "Shop \($0)") }
        let lines = [line(s.id, day: 1, status: .matched, matched: records[0].id)]
        let r = service.evaluate(input(records, lines: lines, statements: [s], accounts: [card()]))
        XCTAssertEqual(r.records.statementSupported, 1)
        XCTAssertEqual(r.records.notStatementSupported, 3)
        XCTAssertEqual(r.indicator(.recordDetails)?.measure.percent, 100, "Cash or unmatched spending is still a complete record.")
    }

    func testDeletedTransactionReopensItsStatementLine() {
        let s = statement()
        let records = (1...3).map { expense(1_000, day: $0, merchant: "Shop \($0)") }
        let deletedId = UUID()
        let lines = [line(s.id, day: 1, status: .matched, matched: records[0].id),
                     line(s.id, day: 2, status: .matched, matched: deletedId),
                     line(s.id, day: 3, status: .created, matched: nil)]
        let r = service.evaluate(input(records, lines: lines, statements: [s], accounts: [card()]))
        XCTAssertEqual(r.statements.confirmedLines, 1)
        XCTAssertEqual(r.statements.brokenLinks, 2)
        XCTAssertEqual(r.indicator(.statementReconciliation)?.measure, .measured(numerator: 1, denominator: 3))
        XCTAssertEqual(r.records.statementSupported, 1, "A line pointing at a deleted transaction supports nothing.")
        XCTAssertEqual(r.recommendations.first?.kind, .recheckDeletedMatches)
        XCTAssertEqual(r.recommendations.first?.title, "Re-check 2 statement lines")
    }

    // MARK: - Duplicates

    func testPossibleDuplicatesReuseTheExistingRule() {
        let a = expense(4_250, day: 9, merchant: "Synthetic Cafe")
        let b = expense(4_250, day: 9, merchant: "SYNTHETIC CAFE #12")
        let otherDay = expense(4_250, day: 10, merchant: "Synthetic Cafe")
        let otherCurrency = expense(4_250, day: 9, merchant: "Synthetic Cafe", currency: "EUR")
        let otherName = expense(4_250, day: 9, merchant: "Hardware Store")
        let flagged = TallyConfidenceService.possibleDuplicates([a, b, otherDay, otherCurrency, otherName], supportedIds: [], calendar: calendar())
        XCTAssertEqual(flagged, [a.id, b.id])
    }

    func testTwoStatementConfirmedPurchasesAreNotDuplicates() {
        let a = expense(4_250, day: 9, merchant: "Synthetic Cafe"), b = expense(4_250, day: 9, merchant: "Synthetic Cafe")
        XCTAssertEqual(TallyConfidenceService.possibleDuplicates([a, b], supportedIds: [a.id, b.id], calendar: calendar()), [])
        XCTAssertEqual(TallyConfidenceService.possibleDuplicates([a, b], supportedIds: [a.id], calendar: calendar()), [a.id, b.id])
    }

    func testDuplicateRecommendationIsGentleAndLast() {
        let records = [expense(4_250, day: 9, merchant: "Synthetic Cafe"), expense(4_250, day: 9, merchant: "Synthetic Cafe"),
                       expense(100, day: 2, merchant: "Shop")]
        let r = service.evaluate(input(records, accounts: [card()]))
        XCTAssertEqual(r.records.possibleDuplicates, 2)
        let rec = r.recommendations.first { $0.kind == .checkPossibleDuplicates }
        XCTAssertEqual(rec?.title, "Check 2 possible duplicates")
        XCTAssertTrue(rec?.detail.contains("may both be right") ?? false)
    }

    // MARK: - Amounts and currencies

    func testRefundsSubtractAndTransfersAreNotSpending() {
        let s = statement()
        let purchase = expense(10_000, day: 3), refund = expense(2_500, day: 5, refund: true)
        let transfer = TransactionRecord(transactionDate: date(2026, 3, 6), amountMinorUnits: 50_000, title: "Card payment",
                                         transactionType: .transfer, paymentMethodId: bankMethod, transferDestinationPaymentMethodId: cardMethod)
        let lines = [line(s.id, day: 3, status: .matched, matched: purchase.id), line(s.id, day: 6, status: .matched, matched: transfer.id)]
        let r = service.evaluate(input([purchase, refund, transfer], lines: lines, statements: [s], accounts: [card()]))
        XCTAssertEqual(r.statements.spending.verifiedMinorUnits, 10_000)
        XCTAssertEqual(r.statements.spending.unverifiedMinorUnits, -2_500)
        XCTAssertEqual(r.statements.spending.totalMinorUnits, 7_500, "Transfers never count as spending.")
        XCTAssertEqual(r.records.completeRecords, 3)
    }

    func testTransfersAndAdjustmentsNeverNeedACategory() {
        let transfer = TransactionRecord(transactionDate: date(2026, 3, 6), amountMinorUnits: 50_000, title: "Move", transactionType: .transfer,
                                         paymentMethodId: bankMethod)
        let adjustment = TransactionRecord(transactionDate: date(2026, 3, 6), amountMinorUnits: 300, title: "Fix", transactionType: .adjustment)
        XCTAssertEqual(TallyConfidenceService.missingDetails(transfer), [])
        XCTAssertEqual(TallyConfidenceService.missingDetails(adjustment), [])
        // Refunds follow the expense rule: they need a category, like any expense.
        XCTAssertEqual(TallyConfidenceService.missingDetails(expense(500, day: 6, category: .some(nil), refund: true)), [.category])
        // A transfer with one account is shown as "no account chosen", never as incomplete.
        XCTAssertTrue(TallyConfidenceService.lacksAccount(transfer, hasPaymentMethods: true))
        XCTAssertFalse(TallyConfidenceService.lacksAccount(transfer, hasPaymentMethods: false))
    }

    func testOtherCurrenciesAreNeverAddedToTheReportingCurrency() {
        let s = statement()
        let usd = expense(10_000, day: 3), eur = expense(9_000, day: 4, currency: "EUR"), inr = expense(500_000, day: 5, currency: "INR")
        let lines = [line(s.id, day: 4, status: .matched, matched: eur.id)]
        let r = service.evaluate(input([usd, eur, inr], lines: lines, statements: [s], accounts: [card()]))
        XCTAssertEqual(r.statements.spending.totalMinorUnits, 10_000)
        XCTAssertEqual(r.statements.spending.verifiedMinorUnits, 0, "The matched EUR expense is not counted as USD.")
        XCTAssertEqual(r.statements.otherCurrencyExpenses, 2)
        XCTAssertEqual(r.records.totalRecords, 3, "Counts are per record and need no conversion.")
    }

    func testInvalidValuesNeedChecking() {
        var zero = expense(0, day: 3)
        zero.amountMinorUnits = 0
        let badCurrency = expense(1_000, day: 4, currency: "US")
        let tooLarge = expense(CurrencyMath.maximumMinorUnits + 1, day: 5)
        XCTAssertEqual(TallyConfidenceService.missingDetails(zero), [.amount])
        XCTAssertEqual(TallyConfidenceService.missingDetails(badCurrency), [.amount])
        XCTAssertEqual(TallyConfidenceService.missingDetails(tooLarge), [.amount])
        let r = service.evaluate(input([zero, badCurrency, tooLarge, expense(100, day: 6)]))
        XCTAssertEqual(r.records.invalidAmount, 3)
        XCTAssertEqual(r.indicator(.recordDetails)?.measure, .measured(numerator: 1, denominator: 4))
    }

    func testMissingCategoryCountsButAMissingAccountIsOptional() {
        let noCategory = expense(1_000, day: 3, category: .some(nil))
        let noAccount = expense(1_000, day: 4, method: .some(nil))
        XCTAssertEqual(TallyConfidenceService.missingDetails(noCategory), [.category])
        XCTAssertEqual(TallyConfidenceService.missingDetails(noAccount), [],
                       "The editor allows \"Not specified\", so a missing account never makes a record incomplete.")
        let r = service.evaluate(input([noCategory, noAccount, expense(1, day: 5)]))
        XCTAssertEqual(r.indicator(.recordDetails)?.measure, .measured(numerator: 2, denominator: 3))
        XCTAssertEqual(r.records.withoutAccount, 1)
        let rec = r.recommendations.first { $0.kind == .completeRecordDetails }
        XCTAssertEqual(rec?.title, "Add details to 1 transaction")
        XCTAssertEqual(rec?.detail, "Missing a category.")
        XCTAssertEqual(rec?.destination, .transactions)
    }

    func testSkippedLinesAreReviewedButNeverMatched() {
        let s = statement()
        let records = (1...3).map { expense(1_000, day: $0, merchant: "Shop \($0)") }
        let lines = records.map { line(s.id, day: 1, status: .skipped, matched: $0.id) }
        let r = service.evaluate(input(records, lines: lines, statements: [s], accounts: [card()]))
        XCTAssertEqual(r.statements.skippedLines, 3)
        XCTAssertEqual(r.statements.confirmedLines, 0)
        XCTAssertEqual(r.records.statementSupported, 0, "A skipped line supports no transaction.")
        XCTAssertEqual(r.statements.spending.verifiedMinorUnits, 0)
    }

    func testBalanceWordingDescribesTheStatementNotTheCurrentBalance() {
        let i = service.evaluate(input()).indicator(.accountBalances)
        XCTAssertEqual(i?.title, "Recent statements add up")
        XCTAssertTrue(i?.explanation.contains("not your current balance") ?? false)
    }

    // MARK: - Account balances

    func testAccountsWithoutStatementsAreListedButNotCounted() {
        let s = statement()
        let bank = ConfidenceAccount(paymentMethodId: bankMethod, name: "Synthetic Bank", type: .debitCard, financialAccountIds: [])
        let r = service.evaluate(input((1...3).map { expense(100, day: $0, merchant: "S\($0)") }, statements: [s], accounts: [card(), bank]))
        XCTAssertEqual(r.balances.accounts.count, 2)
        XCTAssertEqual(r.balances.accounts.first { $0.paymentMethodId == bankMethod }?.state, .noStatement)
        XCTAssertEqual(r.indicator(.accountBalances)?.measure, .measured(numerator: 1, denominator: 1))
        XCTAssertFalse(r.recommendations.contains { $0.kind == .updateAccountBalance })
    }

    func testBalanceFreshnessBoundary() {
        let end = date(2026, 3, 31)
        let s = statement(end: end)
        let records = (1...3).map { expense(100, day: $0, merchant: "S\($0)") }
        let day45 = calendar().date(byAdding: .day, value: 45, to: end)!
        let day46 = calendar().date(byAdding: .day, value: 46, to: end)!
        let fresh = service.evaluate(input(records, statements: [s], accounts: [card()], today: day45))
        XCTAssertEqual(fresh.balances.accounts.first?.state, .confirmed(end))
        let stale = service.evaluate(input(records, statements: [s], accounts: [card()], today: day46))
        XCTAssertEqual(stale.balances.accounts.first?.state, .stale(end))
        XCTAssertEqual(stale.indicator(.accountBalances)?.measure, .measured(numerator: 0, denominator: 1))
        let rec = stale.recommendations.first { $0.kind == .updateAccountBalance }
        XCTAssertEqual(rec?.title, "Import a recent statement for Synthetic Card")
        XCTAssertEqual(rec?.destination, .importStatements)
    }

    func testLatestStatementDecidesTheAccountState() {
        let older = statement(end: date(2026, 2, 28), verdict: .differences)
        let newer = statement(end: date(2026, 3, 31), verdict: .verified)
        let r = service.evaluate(input([], statements: [newer, older], accounts: [card()]))
        XCTAssertEqual(r.balances.accounts.first?.state, .confirmed(date(2026, 3, 31)))
        XCTAssertEqual(r.balances.latestConfirmedDate, date(2026, 3, 31))
    }

    func testStaleAccountWithOpenLinesAsksToReviewNotToImport() {
        let s = statement(end: date(2026, 1, 31))
        let lines = [line(s.id, day: 2, status: .unmatched)]
        let r = service.evaluate(input((1...3).map { expense(100, day: $0, merchant: "S\($0)") }, lines: lines, statements: [s], accounts: [card()]))
        XCTAssertTrue(r.recommendations.contains { $0.kind == .reviewStatementLines })
        XCTAssertFalse(r.recommendations.contains { $0.kind == .updateAccountBalance },
                       "Never ask for a newer statement while the current one still has lines to review.")
    }

    // MARK: - Periods and time zones

    func testReportingPeriodBoundaries() {
        let cal = calendar()
        let atStart = TransactionRecord(transactionDate: march.start, amountMinorUnits: 100, title: "A", transactionType: .expense, categoryId: food)
        let atEnd = TransactionRecord(transactionDate: march.end, amountMinorUnits: 100, title: "B", transactionType: .expense, categoryId: food)
        let justBefore = TransactionRecord(transactionDate: march.end.addingTimeInterval(-1), amountMinorUnits: 100, title: "C",
                                           transactionType: .expense, categoryId: food)
        // Paid in February, counted in March.
        let moved = TransactionRecord(transactionDate: date(2026, 2, 27), amountMinorUnits: 100, title: "D", transactionType: .income,
                                      categoryId: salaryCategory, countedMonth: CountedMonth.key(year: 2026, month: 3))
        let r = service.evaluate(input([atStart, atEnd, justBefore, moved], hasPaymentMethods: false, cal: cal))
        XCTAssertEqual(r.records.totalRecords, 3, "Start-inclusive, end-exclusive, on the reporting date.")
    }

    func testTimeZoneChangesFollowTheGivenCalendar() {
        // 11 PM on March 31 in Denver is April 1 in Kolkata.
        let denver = calendar("America/Denver"), kolkata = calendar("Asia/Kolkata")
        let instant = date(2026, 3, 31, hour: 23, cal: denver)
        let records = (0..<3).map { _ in TransactionRecord(transactionDate: instant, amountMinorUnits: 100, title: "Late", transactionType: .adjustment) }
        let inDenver = service.evaluate(input(records, hasPaymentMethods: false, period: denver.monthRange(containing: instant), cal: denver))
        let inKolkata = service.evaluate(input(records, hasPaymentMethods: false,
                                               period: kolkata.monthRange(containing: date(2026, 3, 15, cal: kolkata)), cal: kolkata))
        XCTAssertEqual(inDenver.records.totalRecords, 3)
        XCTAssertEqual(inKolkata.records.totalRecords, 0)
    }

    // MARK: - Recommendations

    func testRecommendationsAreOrderedUniqueAndCapped() {
        let s = statement(verdict: .differences)
        let records = [expense(1_000, day: 1, category: .some(nil)), expense(500, day: 2), expense(500, day: 2), expense(9, day: 3)]
        let lines = [line(s.id, day: 1, status: .unmatched), line(s.id, day: 2, status: .unmatched), line(s.id, day: 3, status: .matched, matched: UUID())]
        let r = service.evaluate(input(records, lines: lines, statements: [s], accounts: [card()], receipts: 1))
        XCTAssertEqual(r.recommendations.map(\.kind), [.resolveBalanceDifference, .recheckDeletedMatches, .reviewStatementLines])
        XCTAssertEqual(Set(r.recommendations.map(\.kind)).count, r.recommendations.count)
        XCTAssertLessThanOrEqual(r.recommendations.count, 3)
    }

    func testRecommendationsDisappearOnceDone() {
        let s = statement()
        let records = (1...3).map { expense(1_000, day: $0, merchant: "Shop \($0)") }
        let open = service.evaluate(input(records, lines: [line(s.id, day: 1, status: .unmatched)], statements: [s], accounts: [card()]))
        XCTAssertTrue(open.recommendations.contains { $0.kind == .reviewStatementLines })
        let done = service.evaluate(input(records, lines: [line(s.id, day: 1, status: .matched, matched: records[0].id)], statements: [s], accounts: [card()]))
        XCTAssertFalse(done.recommendations.contains { $0.kind == .reviewStatementLines })
        XCTAssertEqual(done.recommendations, [])
    }

    func testRecommendationsSpanStatementsButPointToOneWhenOnlyOne() {
        let a = statement(name: "Synthetic Card"), b = statement(account: bankAccount, name: "Synthetic Bank")
        let lines = [line(a.id, day: 1, status: .unmatched), line(b.id, day: 2, status: .suggested)]
        let r = service.evaluate(input([], lines: lines, statements: [a, b]))
        let rec = r.recommendations.first { $0.kind == .reviewStatementLines }
        XCTAssertEqual(rec?.title, "Review 2 statement lines")
        XCTAssertEqual(rec?.destination, .reconciliationOverview)
    }

    func testLanguageStaysNeutral() {
        let s = statement(verdict: .differences)
        let records = [expense(1_000, day: 1, category: .some(nil)), expense(500, day: 2), expense(500, day: 2)]
        let r = service.evaluate(input(records, lines: [line(s.id, day: 1, status: .unmatched)], statements: [s], accounts: [card()], receipts: 2))
        let text = (r.recommendations.flatMap { [$0.title, $0.detail] } + r.indicators.flatMap { [$0.title, $0.explanation] }).joined(separator: " ").lowercased()
        for word in ["bad", "poor", "fail", "credit score", "overspend", "warning", "should save", "invest"] {
            XCTAssertFalse(text.contains(word), "Found \"\(word)\"")
        }
    }

    // MARK: - Aggregate

    func testAggregateIsTheFlooredAverageOfMeasuredIndicators() {
        let i = { (k: ConfidenceIndicatorKind, m: ConfidenceMeasure) in
            ConfidenceIndicator(kind: k, title: "", systemImage: "", measure: m, numeratorLabel: "", denominatorLabel: "", explanation: "")
        }
        let a = TallyConfidenceService.aggregate([i(.recordDetails, .measured(numerator: 1, denominator: 3)),
                                                  i(.statementReconciliation, .measured(numerator: 2, denominator: 3)),
                                                  i(.accountBalances, .notApplicable("x"))])
        XCTAssertEqual(a, ConfidenceAggregate(percent: 49, basedOn: [.recordDetails, .statementReconciliation], possibleCount: 3),
                       "3,333 + 6,666 basis points average to 4,999: 49%, never overstated.")
        XCTAssertEqual(TallyConfidenceService.aggregate([i(.recordDetails, .measured(numerator: 999, denominator: 1_000))])?.percent, 99)
        XCTAssertNil(TallyConfidenceService.aggregate([i(.recordDetails, .insufficient("x")), i(.accountBalances, .notApplicable("y"))]))
    }

    func testMeasureNeverExceedsOneHundredOrDividesByZero() {
        XCTAssertEqual(ConfidenceMeasure.measured(numerator: 5, denominator: 3).percent, 100)
        XCTAssertEqual(ConfidenceMeasure.measured(numerator: -1, denominator: 3).percent, 0)
        XCTAssertNil(ConfidenceMeasure.measured(numerator: 0, denominator: 0).percent)
        XCTAssertNil(ConfidenceMeasure.insufficient("x").percent)
    }

    func testResultDoesNotDependOnInputOrder() {
        let a = statement(name: "A"), b = statement(account: bankAccount, verdict: .differences, name: "B")
        let records = (1...20).map { expense(Int64($0 * 10), day: ($0 % 28) + 1, merchant: "Shop \($0 % 4)", category: $0 % 5 == 0 ? .some(nil) : nil) }
        let lines = records.prefix(10).enumerated().map { line($0.offset % 2 == 0 ? a.id : b.id, day: 1, status: $0.offset % 3 == 0 ? .unmatched : .matched, matched: $0.element.id) }
        let bank = ConfidenceAccount(paymentMethodId: bankMethod, name: "Synthetic Bank", type: .debitCard, financialAccountIds: [bankAccount])
        let one = service.evaluate(input(records, lines: Array(lines), statements: [a, b], accounts: [card(), bank], receipts: 1))
        let two = service.evaluate(input(records.reversed(), lines: lines.reversed(), statements: [b, a], accounts: [bank, card()], receipts: 1))
        XCTAssertEqual(one, two)
    }

    // MARK: - Accessibility text

    func testIndicatorValuesReadAsPlainText() {
        XCTAssertEqual(ConfidenceIndicatorRow.valueText(.measured(numerator: 12, denominator: 15)), "12 of 15")
        XCTAssertEqual(ConfidenceIndicatorRow.valueText(.insufficient("x")), "Not enough yet")
        XCTAssertEqual(ConfidenceIndicatorRow.valueText(.notApplicable("x")), "Doesn't apply")
        let r = service.evaluate(input())
        for i in r.indicators {
            XCTAssertFalse(i.title.isEmpty)
            XCTAssertFalse(i.explanation.isEmpty, "Every indicator explains itself for VoiceOver and the info screen.")
            XCTAssertNotNil(i.measure.reason)
        }
    }
}
