import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 5 (Tally Financial Inbox): the pure rules. States and transitions, receipt
/// matching with evidence, duplicate pairs, statements counted once, session files, drafts, filters,
/// search, sorting, Review Next, batch outcomes, the Catch-Up index, the dismissals store and draft
/// validation. Synthetic data only.
final class FinancialInboxTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
    private var now: Date { at(12, 10, 21) }

    private func expense(_ amount: Int64, _ m: Int, _ d: Int, merchant: String? = "Synthetic Cafe", currency: String = "USD",
                         method: UUID? = nil, refund: Bool = false, receipt: UUID? = nil, type: TransactionType = .expense,
                         created: Date? = nil) -> TransactionRecord {
        TransactionRecord(transactionDate: at(m, d), createdAt: created ?? at(m, d), amountMinorUnits: amount, currencyCode: currency,
                          merchant: merchant, title: merchant ?? "Synthetic", transactionType: type, paymentMethodId: method,
                          receiptId: receipt, isRefund: refund)
    }

    private func receipt(merchant: String? = "Synthetic Cafe", date: Date? = nil, total: Int64? = 549, currency: String? = "USD",
                         text: Bool = true) -> InboxReceiptInput {
        InboxReceiptInput(id: UUID(), importedAt: at(12, 9), merchant: merchant, date: date, totalMinorUnits: total, currencyCode: currency,
                          hasText: text)
    }

    private func statementCounts(open: Int = 0, confirmed: Int = 3, skipped: Int = 0, missing: Int = 0, verdict: BalanceVerdict = .verified,
                                 balances: Bool = true, unread: Int = 0) -> RingStatementInput {
        RingStatementInput(id: UUID(), displayName: "Synthetic Checking", balanceDay: DayKey(year: 2026, month: 11, day: 30)!,
                           lineCount: open + confirmed + skipped, openLineCount: open, confirmedLineCount: confirmed, skippedLineCount: skipped,
                           missingTransactionCount: missing, balanceVerdict: verdict, hasOpeningAndClosingBalance: balances, unreadLineCount: unread)
    }

    private func statement(_ counts: RingStatementInput, suggested: Int = 0) -> InboxStatementInput {
        InboxStatementInput(counts: counts, filename: "synthetic-november.pdf", periodStart: at(11, 1), periodEnd: at(11, 30),
                            importedAt: at(12, 2), suggestedLineCount: suggested, pageCount: 3)
    }

    private func draftRecord(amount: Int64? = 549, type: TransactionType = .expense, title: String = "Synthetic Cafe",
                             date: Date? = nil) -> InboxDraftRecord {
        InboxDraftRecord(createdAt: at(12, 9), updatedAt: at(12, 9), type: type, amountMinorUnits: amount, currencyCode: "USD", title: title,
                         merchant: "", notes: "", date: date ?? at(12, 9), categoryId: nil, paymentMethodId: nil, isRefund: false,
                         source: .quickCapture)
    }

    // MARK: States and transitions

    func testRecordedNeedsAVerifiedTransaction() {
        let id = UUID()
        XCTAssertFalse(FinancialInboxTransitions.isAllowed(from: .readyForReview, to: .recorded, evidence: .none))
        XCTAssertFalse(FinancialInboxTransitions.isAllowed(from: .readyForReview, to: .recorded, evidence: .dismissedByUser))
        XCTAssertTrue(FinancialInboxTransitions.isAllowed(from: .readyForReview, to: .recorded, evidence: .transactionVerified(id)))
        XCTAssertTrue(FinancialInboxTransitions.isAllowed(from: .possibleMatch, to: .recorded, evidence: .transactionVerified(id)))
        XCTAssertFalse(FinancialInboxTransitions.isAllowed(from: .processing, to: .recorded, evidence: .transactionVerified(id)),
                       "nothing is recorded while it is still being read")
        XCTAssertFalse(FinancialInboxTransitions.isAllowed(from: .passwordRequired, to: .recorded, evidence: .transactionVerified(id)))
    }

    func testDismissalAndFailureTransitions() {
        XCTAssertTrue(FinancialInboxTransitions.isAllowed(from: .possibleMatch, to: .dismissed, evidence: .dismissedByUser))
        XCTAssertFalse(FinancialInboxTransitions.isAllowed(from: .possibleMatch, to: .dismissed, evidence: .none))
        XCTAssertFalse(FinancialInboxTransitions.isAllowed(from: .recorded, to: .dismissed, evidence: .dismissedByUser))
        XCTAssertTrue(FinancialInboxTransitions.isAllowed(from: .processing, to: .processingFailed, evidence: .none))
        XCTAssertTrue(FinancialInboxTransitions.isAllowed(from: .processingFailed, to: .processing, evidence: .none), "a failure can be retried")
        XCTAssertFalse(FinancialInboxTransitions.isAllowed(from: .readyForReview, to: .processingFailed, evidence: .none))
        XCTAssertTrue(FinancialInboxTransitions.isAllowed(from: .needsReconciliation, to: .reviewed, evidence: .allPartsDecided))
        XCTAssertFalse(FinancialInboxTransitions.isAllowed(from: .needsReconciliation, to: .reviewed, evidence: .none))
        XCTAssertTrue(FinancialInboxTransitions.isAllowed(from: .recorded, to: .readyForReview, evidence: .none),
                      "a deleted transaction brings its receipt back")
    }

    func testOnlyWaitingStatesCount() {
        let actionable = FinancialInboxStatus.allCases.filter(\.isActionable)
        // Phase 8 added Needs confirmation and Payment pending (screenshots); both wait for the user.
        XCTAssertEqual(Set(actionable), [.captured, .readyForReview, .missingInformation, .possibleMatch, .needsReconciliation,
                                         .passwordRequired, .processingFailed, .needsConfirmation, .paymentPending])
        XCTAssertFalse(FinancialInboxStatus.processing.isActionable)
        XCTAssertEqual(FinancialInboxStatus.allCases.map(\.priority).sorted(), Array(0...12), "every state has its own priority")
        for s in FinancialInboxStatus.allCases { XCTAssertFalse(s.title.isEmpty); XCTAssertFalse(s.systemImage.isEmpty) }
    }

    func testOnlyWorkingCaptureMethodsAreOffered() {
        // Phase 8 made "Import Financial Screenshot" real, Phase 9 Tally Voice and Phase 10 Tally Tap's setup; "Add from
        // Apple Watch", "Add with Siri or Shortcuts" and "Share from Photos or Files" say how to do it there. Now every
        // way works, and each is offered.
        XCTAssertEqual(FinancialInboxCaptureMethod.available,
                       [.camera, .photoLibrary, .files, .quickCaptureDraft, .bankingScreenshot, .voice, .shortcutsPayment, .appIntent, .watch,
                        .shareSheet])
        XCTAssertEqual(FinancialInboxCaptureMethod.bankingScreenshot.title, "Import Financial Screenshot")
        XCTAssertEqual(FinancialInboxCaptureMethod.voice.title, "Speak or Type an Entry")
        XCTAssertEqual(FinancialInboxCaptureMethod.shortcutsPayment.title, "Set Up Tally Tap Payment Capture")
        XCTAssertEqual(FinancialInboxCaptureMethod.watch.title, "Add from Apple Watch")
        XCTAssertEqual(FinancialInboxCaptureMethod.appIntent.title, "Add with Siri or Shortcuts")
        XCTAssertEqual(FinancialInboxCaptureMethod.shareSheet.title, "Share from Photos or Files")
    }

    // MARK: Receipts

    func testReceiptStates() {
        XCTAssertEqual(FinancialInboxService.receiptItem(receipt(text: false), calendar: cal).status, .captured)
        let missing = FinancialInboxService.receiptItem(receipt(date: nil, total: nil), calendar: cal)
        XCTAssertEqual(missing.status, .missingInformation)
        XCTAssertTrue(missing.notes.contains("No total or date was found on the receipt."))
        let ready = FinancialInboxService.receiptItem(receipt(date: at(12, 9)), calendar: cal)
        XCTAssertEqual(ready.status, .readyForReview)
        XCTAssertEqual(ready.transactionDay, DayKey(year: 2026, month: 12, day: 9))
        XCTAssertEqual(ready.actions, [.reviewReceipt, .leaveForLater, .discardReceipt])
        XCTAssertTrue(ready.notes.contains { $0.contains("can be wrong") }, "OCR values are never presented as facts")
        var deleted = receipt(date: at(12, 9))
        deleted.transactionWasDeleted = true
        XCTAssertTrue(FinancialInboxService.receiptItem(deleted, calendar: cal).notes.contains { $0.contains("since been deleted") })
    }

    func testReceiptMatchRequiresSameCurrencyAndAnExpenseWithoutAReceipt() {
        let r = receipt(date: at(12, 9)).evidence
        let same = expense(549, 12, 9)
        let euro = expense(549, 12, 9, currency: "EUR")
        let refund = expense(549, 12, 9, refund: true)
        let income = expense(549, 12, 9, type: .income)
        let hasReceipt = expense(549, 12, 9, receipt: UUID())
        let matches = FinancialInboxMatcher.matches(for: r, candidates: [euro, refund, income, hasReceipt, same], calendar: cal)
        XCTAssertEqual(matches.map(\.transactionId), [same.id], "no cross-currency, refund, income or second-receipt match")
        XCTAssertEqual(matches.first?.strength, .exact)
        XCTAssertTrue(matches.first?.reasons.contains { $0.contains("doesn't show which card") } ?? false,
                      "an unknown account is explained, not assumed")
    }

    func testReceiptMatchIsASuggestionWithEvidenceAndNeverWeak() {
        let r = receipt(date: at(12, 9)).evidence
        let tip = expense(620, 12, 10, merchant: "Synthetic Cafe Downtown")
        let far = expense(549, 11, 20)
        let unrelated = expense(9_999, 12, 9, merchant: "Hardware Store")
        let matches = FinancialInboxMatcher.matches(for: r, candidates: [tip, far, unrelated], calendar: cal)
        XCTAssertFalse(matches.contains { $0.transactionId == far.id }, "outside the date window")
        XCTAssertFalse(matches.contains { $0.transactionId == unrelated.id }, "amounts too far apart")
        if let m = matches.first(where: { $0.transactionId == tip.id }) {
            XCTAssertNotEqual(m.strength, .exact, "a different amount is never an exact match")
            XCTAssertFalse(m.reasons.isEmpty)
        }
    }

    func testReceiptWithoutAmountOrDateIsNeverMatched() {
        XCTAssertTrue(FinancialInboxMatcher.matches(for: receipt(date: nil).evidence, candidates: [expense(549, 12, 9)], calendar: cal).isEmpty)
        XCTAssertTrue(FinancialInboxMatcher.matches(for: receipt(date: at(12, 9), total: nil).evidence, candidates: [expense(549, 12, 9)],
                                                    calendar: cal).isEmpty)
        XCTAssertTrue(FinancialInboxMatcher.matches(for: receipt(date: at(12, 9), currency: nil).evidence, candidates: [expense(549, 12, 9)],
                                                    calendar: cal).isEmpty)
    }

    func testAtMostThreeSuggestions() {
        let r = receipt(date: at(12, 9)).evidence
        let many = (0..<6).map { _ in expense(549, 12, 9) }
        XCTAssertEqual(FinancialInboxMatcher.matches(for: r, candidates: many, calendar: cal).count, FinancialInboxMatcher.maximumSuggestions)
    }

    // MARK: Duplicates

    func testDuplicatePairsRespectTheSafeguards() {
        let a = expense(1_250, 12, 8), b = expense(1_250, 12, 8, merchant: "SYNTHETIC CAFE #2")
        XCTAssertEqual(DuplicatePairFinder.pairs([a, b], supportedIds: [], calendar: cal).count, 1)
        XCTAssertTrue(DuplicatePairFinder.pairs([a, expense(1_250, 12, 8, refund: true)], supportedIds: [], calendar: cal).isEmpty,
                      "a refund never pairs with a purchase")
        XCTAssertTrue(DuplicatePairFinder.pairs([expense(1_250, 12, 8, method: UUID()), expense(1_250, 12, 8, method: UUID())],
                                                supportedIds: [], calendar: cal).isEmpty, "two known cards are two payments")
        XCTAssertTrue(DuplicatePairFinder.pairs([a, expense(1_250, 12, 8, currency: "EUR")], supportedIds: [], calendar: cal).isEmpty)
        XCTAssertTrue(DuplicatePairFinder.pairs([a, b], supportedIds: [a.id, b.id], calendar: cal).isEmpty,
                      "each confirmed by its own statement line")
        XCTAssertTrue(DuplicatePairFinder.pairs([a, expense(1_250, 12, 9)], supportedIds: [], calendar: cal).isEmpty, "different days")
        XCTAssertTrue(DuplicatePairFinder.pairs([expense(1_250, 12, 8, type: .income), expense(1_250, 12, 8, type: .income)],
                                                supportedIds: [], calendar: cal).isEmpty, "expenses only")
    }

    func testDuplicateKeyIsOrderIndependentAndDismissalHidesIt() {
        let a = expense(1_250, 12, 8), b = expense(1_250, 12, 8)
        XCTAssertEqual(InboxDuplicatePair(first: a, second: b).key, InboxDuplicatePair(first: b, second: a).key)
        let pair = InboxDuplicatePair(first: a, second: b)
        XCTAssertTrue(FinancialInboxDismissals.isWellFormed(pair.key))
        var input = FinancialInboxInput(now: now, calendar: cal)
        input.duplicates = [pair]
        XCTAssertEqual(FinancialInboxService.snapshot(input).items.map(\.source), [.possibleDuplicate])
        input.dismissed = [pair.key]
        XCTAssertTrue(FinancialInboxService.snapshot(input).items.isEmpty)
        let item = FinancialInboxService.duplicateItem(pair, calendar: cal)
        XCTAssertEqual(item.actions, [.compareDuplicates, .notADuplicate], "never delete or merge from the inbox")
        XCTAssertTrue(item.notes.contains { $0.contains("may both be right") })
    }

    // MARK: Statements

    func testStatementIsOneItemHoweverManyLinesAreOpen() {
        var input = FinancialInboxInput(now: now, calendar: cal)
        input.statements = [statement(statementCounts(open: 40, confirmed: 2))]
        let snap = FinancialInboxService.snapshot(input)
        XCTAssertEqual(snap.items.count, 1)
        XCTAssertEqual(snap.summary.actionable, 1, "lines are parts of the statement, not separate tasks")
        XCTAssertEqual(snap.summary.openStatementLines, 40)
        XCTAssertEqual(snap.items.first?.openParts, 40)
        XCTAssertEqual(snap.items.first?.status, .needsReconciliation)
        XCTAssertEqual(snap.items.first?.detail, "42 transactions read · 2 of 42 reviewed")
    }

    func testStatementStates() {
        XCTAssertEqual(FinancialInboxService.statementItem(statement(statementCounts(open: 2), suggested: 1))?.status, .possibleMatch)
        XCTAssertEqual(FinancialInboxService.statementItem(statement(statementCounts(missing: 1)))?.status, .needsReconciliation)
        XCTAssertEqual(FinancialInboxService.statementItem(statement(statementCounts(verdict: .differences)))?.status, .needsReconciliation)
        XCTAssertEqual(FinancialInboxService.statementItem(statement(statementCounts(verdict: .notEnoughInformation, unread: 2)))?.status,
                       .missingInformation, "unread lines are never hidden")
        XCTAssertNil(FinancialInboxService.statementItem(statement(statementCounts())), "reconciled: nothing to do")
        XCTAssertNil(FinancialInboxService.statementItem(statement(statementCounts(verdict: .notEnoughInformation, balances: false))),
                     "a balance the document can't prove is not a task the user can finish")
        XCTAssertNil(FinancialInboxService.statementItem(statement(statementCounts(confirmed: 0, skipped: 3))))
        let item = FinancialInboxService.statementItem(statement(statementCounts(open: 1)))
        XCTAssertTrue(item?.notes.contains { $0.contains("separate steps") } ?? false, "read, reviewed and reconciled are distinguished")
    }

    // MARK: Session files

    func testSessionFileStates() {
        func file(_ s: InboxFileInput.State) -> FinancialInboxItem {
            FinancialInboxService.fileItem(InboxFileInput(id: UUID(), filename: "synthetic.pdf", format: .pdf, addedAt: at(12, 10), state: s))
        }
        XCTAssertEqual(file(.passwordRequired).status, .passwordRequired)
        XCTAssertTrue(file(.passwordRequired).detail.contains("never saved"), "PDF passwords are never kept")
        XCTAssertEqual(file(.failed("Unreadable")).status, .processingFailed)
        XCTAssertEqual(file(.failed("Unreadable")).actions, [.retry, .removeFromList])
        XCTAssertEqual(file(.statementRead(transactions: 12, toCheck: 2, kind: "Bank statement")).actions, [.resumeImport, .removeFromList])
        XCTAssertEqual(file(.csvRead(rows: 30)).actions, [.mapColumns, .removeFromList])
        XCTAssertEqual(file(.imageRead).actions, [.readAsReceipt, .removeFromList])
        XCTAssertTrue(file(.imageRead).isSessionOnly)
    }

    func testProcessingIsShownButNotCounted() {
        var input = FinancialInboxInput(now: now, calendar: cal)
        input.processingMessage = "Reading 1 of 2: synthetic.pdf"
        let snap = FinancialInboxService.snapshot(input)
        XCTAssertEqual(snap.items.first?.status, .processing)
        XCTAssertEqual(snap.summary.actionable, 0)
        XCTAssertFalse(snap.summary.isCaughtUp)
        XCTAssertEqual(snap.summary.headline, "Reading your files…")
    }

    // MARK: Drafts

    func testDraftStates() {
        let ready = FinancialInboxService.draftItem(InboxDraftInput(draftRecord()), calendar: cal)
        XCTAssertEqual(ready.status, .readyForReview)
        XCTAssertEqual(ready.actions, [.finishDraft, .discardDraft])
        XCTAssertTrue(ready.notes.contains { $0.contains("isn't in any total") })
        let noAmount = FinancialInboxService.draftItem(InboxDraftInput(draftRecord(amount: nil)), calendar: cal)
        XCTAssertEqual(noAmount.status, .missingInformation)
        XCTAssertEqual(noAmount.amountMinorUnits, nil)
        XCTAssertEqual(InboxDraftInput(draftRecord(title: "  ")).title, "Unfinished expense")
    }

    func testDraftRules() throws {
        XCTAssertNoThrow(try InboxDraftRules.validate(draftRecord()))
        XCTAssertNoThrow(try InboxDraftRules.validate(draftRecord(amount: nil)), "an amount can be added later")
        XCTAssertThrowsError(try InboxDraftRules.validate(draftRecord(amount: nil, title: ""))) { XCTAssertEqual($0 as? InboxDraftError, .nothingToSave) }
        XCTAssertThrowsError(try InboxDraftRules.validate(draftRecord(type: .transfer))) { XCTAssertEqual($0 as? InboxDraftError, .typeNotAllowed) }
        XCTAssertThrowsError(try InboxDraftRules.validate(draftRecord(amount: 0))) { XCTAssertEqual($0 as? InboxDraftError, .invalidAmount) }
        XCTAssertThrowsError(try InboxDraftRules.validate(draftRecord(amount: CurrencyMath.maximumMinorUnits + 1)))
        var badCurrency = draftRecord()
        badCurrency.currencyCode = "usd"
        XCTAssertThrowsError(try InboxDraftRules.validate(badCurrency)) { XCTAssertEqual($0 as? InboxDraftError, .invalidCurrency) }
        var long = draftRecord()
        long.notes = String(repeating: "x", count: BackupPayload.maximumTextLength + 1)
        XCTAssertThrowsError(try InboxDraftRules.validate(long)) { XCTAssertEqual($0 as? InboxDraftError, .textTooLong) }

        var form = TransactionDraft(currencyCode: "USD", date: at(12, 9))
        form.amountText = "5.49"
        form.merchant = " Synthetic Cafe "
        let r = try InboxDraftRules.record(from: form, id: UUID(), createdAt: now, now: now)
        XCTAssertEqual(r.amountMinorUnits, 549)
        XCTAssertEqual(r.merchant, "Synthetic Cafe")
        form.amountText = "abc"
        XCTAssertThrowsError(try InboxDraftRules.record(from: form, id: UUID(), createdAt: now, now: now))
        form.amountText = ""
        XCTAssertNil(try InboxDraftRules.record(from: form, id: UUID(), createdAt: now, now: now).amountMinorUnits)
    }

    func testDraftRoundTripsThroughTheEditorDraftAndJSON() throws {
        var r = draftRecord()
        r.isRefund = true
        r.categoryId = UUID()
        let d = r.transactionDraft(now: now)
        XCTAssertEqual(d.amountMinorUnits, 549)
        XCTAssertTrue(d.isRefund)
        XCTAssertEqual(d.categoryId, r.categoryId)
        XCTAssertNil(d.editingId, "finishing a draft always creates a new transaction")
        let decoded = try JSONDecoder().decode(InboxDraftRecord.self, from: try JSONEncoder().encode(r))
        XCTAssertEqual(decoded, r)
        // A source written by a newer version reads as Quick Capture instead of refusing the backup.
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: try JSONEncoder().encode(r)) as? [String: Any])
        object["source"] = "somethingNew"
        let newer = try JSONDecoder().decode(InboxDraftRecord.self, from: try JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(newer.source, .quickCapture)
    }

    // MARK: Snapshot, filters and order

    private func mixedInput() -> FinancialInboxInput {
        var input = FinancialInboxInput(now: now, calendar: cal)
        input.receipts = [receipt(date: at(12, 9)), receipt(merchant: "Synthetic Grocer", date: nil, total: nil)]
        input.statements = [statement(statementCounts(open: 3))]
        input.files = [InboxFileInput(id: UUID(), filename: "locked.pdf", format: .pdf, addedAt: now, state: .passwordRequired)]
        input.drafts = [InboxDraftInput(draftRecord())]
        input.duplicates = [InboxDuplicatePair(first: expense(1_250, 12, 8), second: expense(1_250, 12, 8))]
        return input
    }

    func testSummaryCountsEachItemOnce() {
        let snap = FinancialInboxService.snapshot(mixedInput())
        XCTAssertEqual(snap.items.count, 6)
        XCTAssertEqual(snap.summary.actionable, 6)
        XCTAssertEqual(snap.summary.ready, 2)
        XCTAssertEqual(snap.summary.possibleMatches, 1)
        XCTAssertEqual(snap.summary.needsAttention, 3)
        XCTAssertEqual(snap.summary.headline, "6 items waiting")
        XCTAssertEqual(snap.items.first?.status, .passwordRequired, "sorted by review priority")
        XCTAssertEqual(Set(snap.items.map(\.id)).count, snap.items.count, "ids are unique")
    }

    func testEmptyInboxIsCalmAndClaimsNothingElse() {
        let snap = FinancialInboxService.snapshot(FinancialInboxInput(now: now, calendar: cal))
        XCTAssertTrue(snap.summary.isCaughtUp)
        XCTAssertEqual(snap.summary.headline, "You're all caught up.")
        XCTAssertNil(snap.summary.detail)
        XCTAssertFalse(snap.summary.headline.localizedCaseInsensitiveContains("complete"))
    }

    func testFiltersSearchAndSort() {
        let items = FinancialInboxService.snapshot(mixedInput()).items
        // No screenshots in this input, so the Screenshots filter (Phase 8) isn't offered.
        XCTAssertEqual(FinancialInboxService.applicableFilters(items), FinancialInboxService.Filter.allCases.filter { $0 != .screenshots })
        XCTAssertEqual(FinancialInboxService.filter(items, filter: .receipts, search: "").count, 2)
        XCTAssertEqual(FinancialInboxService.filter(items, filter: .statements, search: "").count, 2, "the statement and the session PDF")
        XCTAssertEqual(FinancialInboxService.filter(items, filter: .drafts, search: "").count, 1)
        XCTAssertEqual(FinancialInboxService.filter(items, filter: .all, search: "grocer").count, 1)
        XCTAssertEqual(FinancialInboxService.filter(items, filter: .all, search: "november").count, 1, "file names are searchable")
        let receiptsOnly = items.filter { $0.source == .receipt }
        XCTAssertEqual(FinancialInboxService.applicableFilters(receiptsOnly).contains(.statements), false, "only filters that show something")
        let newest = FinancialInboxService.sort(items, by: .newest)
        XCTAssertEqual(newest.map { $0.captureDate ?? .distantPast }, newest.map { $0.captureDate ?? .distantPast }.sorted(by: >))
    }

    func testRecentAndOlderAndReviewNext() {
        var old = receipt(date: at(11, 1))
        old.importedAt = at(11, 1)
        var input = FinancialInboxInput(now: now, calendar: cal)
        input.receipts = [old, receipt(date: at(12, 9))]
        let items = FinancialInboxService.snapshot(input).items
        let groups = FinancialInboxService.recentAndOlder(items, now: now, calendar: cal)
        XCTAssertEqual(groups.recent.count, 1)
        XCTAssertEqual(groups.older.count, 1)
        XCTAssertEqual(FinancialInboxService.next(after: items[0].id, in: items)?.id, items[1].id)
        XCTAssertNil(FinancialInboxService.next(after: items[1].id, in: items))
        XCTAssertEqual(FinancialInboxService.next(after: "gone", in: items)?.id, items[0].id)
    }

    func testItemsForADayLeaveUndatedOnesOut() {
        var input = mixedInput()
        input.receipts.append(receipt(date: at(12, 9)))
        let snap = FinancialInboxService.snapshot(input)
        let day = DayKey(year: 2026, month: 12, day: 9)!
        XCTAssertEqual(snap.items(on: day).count, 3, "two receipts and the draft dated that day")
        let index = FinancialInboxCatchUpIndex(snap)
        XCTAssertEqual(index.byDay[day]?.count, 3)
        XCTAssertEqual(index.byDay[DayKey(year: 2026, month: 12, day: 8)!]?.count, 1)
        XCTAssertTrue(index.undated.count >= 3, "the statement, the file and the undated receipt are never given a day")
        XCTAssertEqual(index.days, index.days.sorted())
    }

    // MARK: Batch

    @MainActor
    func testBatchReportsEachItemAndRefusesIneligibleOnes() {
        let items = FinancialInboxService.snapshot(mixedInput()).items
        struct InboxBatchFailure: Error, LocalizedError { var errorDescription: String? { "Synthetic failure" } }
        var calls = 0
        let result = FinancialInboxBatch.run(items, operation: .discardReceipts) { _ in
            calls += 1
            if calls == 2 { throw InboxBatchFailure() }
        }
        XCTAssertEqual(calls, 2, "only the two receipts are attempted")
        XCTAssertEqual(result.succeeded.count, 1)
        XCTAssertEqual(result.failed.values.filter { $0 == "Synthetic failure" }.count, 1)
        XCTAssertEqual(result.failed.values.filter { $0 == "Not available for this item." }.count, 4)
        XCTAssertEqual(result.message, "1 done, 5 couldn't be done.")
        XCTAssertFalse(FinancialInboxBatch.isEligible(items.first { $0.source == .statement }!, for: .discardReceipts))
        XCTAssertTrue(FinancialInboxBatch.isEligible(items.first { $0.source == .draft }!, for: .discardDrafts))
    }

    // MARK: Dismissals store

    func testDismissalsStoreOnlyWellFormedPairKeysAndAreCapped() throws {
        let suite = "FinancialInboxTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = FinancialInboxDismissals(defaults: defaults)
        let key = InboxDuplicatePair(first: expense(1, 12, 1), second: expense(1, 12, 1)).key
        store.dismiss(key)
        store.dismiss("duplicate:not-a-uuid:x")
        store.dismiss("anything")
        XCTAssertEqual(store.all, [key])
        defaults.set([key, "junk", "duplicate:\(UUID().uuidString)"], forKey: FinancialInboxDismissals.key)
        XCTAssertEqual(store.all, [key], "damaged values are ignored")
        for _ in 0..<(FinancialInboxDismissals.maximumStored + 20) {
            store.dismiss(InboxDuplicatePair(first: expense(1, 12, 1), second: expense(1, 12, 1)).key)
        }
        XCTAssertEqual(store.all.count, FinancialInboxDismissals.maximumStored)
        XCTAssertFalse(store.all.contains(key), "the oldest decision is forgotten first")
        store.removeAll()
        XCTAssertTrue(store.all.isEmpty)
        let stored = defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix("financialInbox") }
        XCTAssertEqual(stored.count, 0)
    }

    // MARK: Repayments, oversized files, cancelled reading, accessibility

    func testCardRepaymentsTransfersAndAdjustmentsAreNeverMatchedOrPaired() {
        let r = receipt(date: at(12, 9)).evidence
        let repayment = expense(549, 12, 9, merchant: "Synthetic Card Payment", type: .transfer)
        let adjustment = expense(549, 12, 9, type: .adjustment)
        XCTAssertTrue(FinancialInboxMatcher.matches(for: r, candidates: [repayment, adjustment], calendar: cal).isEmpty,
                      "a card repayment or an adjustment is never the purchase on a receipt")
        let card = UUID()
        let repayments = [expense(5_000, 12, 8, merchant: "Synthetic Card Payment", method: card, type: .transfer),
                          expense(5_000, 12, 8, merchant: "Synthetic Card Payment", method: card, type: .transfer)]
        XCTAssertTrue(DuplicatePairFinder.pairs(repayments, supportedIds: [], calendar: cal).isEmpty,
                      "repayments are not flagged as duplicate purchases")
        XCTAssertTrue(DuplicatePairFinder.pairs([expense(5_000, 12, 8, method: card), repayments[0]], supportedIds: [], calendar: cal).isEmpty,
                      "a purchase and a repayment of the same amount are two different things")
    }

    func testOversizedFileStaysVisibleAndRecoverable() {
        let reason = DocumentReadError.tooLarge.localizedDescription
        let item = FinancialInboxService.fileItem(InboxFileInput(id: UUID(), filename: "synthetic-huge.pdf", format: .pdf,
                                                                 addedAt: at(12, 10), state: .failed(reason)))
        XCTAssertEqual(item.status, .processingFailed)
        XCTAssertEqual(item.detail, reason, "the reason is shown, not hidden")
        XCTAssertEqual(item.actions, [.retry, .removeFromList])
        XCTAssertTrue(item.isActionable)
        var input = FinancialInboxInput(now: now, calendar: cal)
        input.files = [InboxFileInput(id: UUID(), filename: "synthetic-huge.pdf", format: .pdf, addedAt: at(12, 10), state: .failed(reason))]
        let snap = FinancialInboxService.snapshot(input)
        XCTAssertEqual(snap.summary.actionable, 1)
        XCTAssertEqual(snap.summary.needsAttention, 1)
        XCTAssertFalse(snap.summary.isCaughtUp, "a failed file is never silently dropped")
    }

    func testCancelledReadingLeavesNothingBehind() {
        var reading = FinancialInboxInput(now: now, calendar: cal)
        reading.processingMessage = "Reading 1 of 1: synthetic.pdf"
        XCTAssertFalse(FinancialInboxService.snapshot(reading).summary.isCaughtUp)
        let cancelled = FinancialInboxInput(now: now, calendar: cal)
        let snap = FinancialInboxService.snapshot(cancelled)
        XCTAssertTrue(snap.items.isEmpty, "a cancelled pick adds no item and no record")
        XCTAssertTrue(snap.summary.isCaughtUp)
    }

    func testStatusesAndSourcesAreNeverColourOnly() {
        for status in FinancialInboxStatus.allCases {
            XCTAssertFalse(status.title.isEmpty, "\(status) needs words")
            XCTAssertFalse(status.systemImage.isEmpty, "\(status) needs an icon")
        }
        XCTAssertEqual(Set(FinancialInboxStatus.allCases.map(\.title)).count, FinancialInboxStatus.allCases.count)
        for source in FinancialInboxSource.allCases {
            XCTAssertFalse(source.title.isEmpty)
            XCTAssertFalse(source.systemImage.isEmpty)
        }
        XCTAssertEqual(Set(FinancialInboxSource.allCases.map(\.systemImage)).count, FinancialInboxSource.allCases.count,
                       "each source has its own icon")
        for action in FinancialInboxAction.allCases { XCTAssertFalse(action.title.isEmpty) }
    }
}
