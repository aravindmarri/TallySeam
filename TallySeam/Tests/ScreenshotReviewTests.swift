import Foundation
import XCTest
@testable import TallySeam

/// Momentum Phase 8: the review of one screenshot. Only a completed, eligible payment with every
/// high-impact field settled can be recorded; failed payments and requests are never recorded or kept;
/// pending ones stay in the session list until the user says they went through (Phase 9 follow-up:
/// nothing in a draft's notes is read as a status); a card payment is a transfer; rows of a list are
/// never added together; possible duplicates block until compared, and different known accounts never
/// match. Also the inbox items and Catch-Up counts built from the session list. Synthetic data only.
final class ScreenshotReviewTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private var now: Date { cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12))! }
    private func at(_ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }

    private func shot(_ texts: [String], hero: Int?) -> [ScreenshotTextLine] {
        texts.enumerated().map { i, t in
            ScreenshotTextLine(text: t, midY: (Double(i) + 0.5) / Double(max(texts.count, 1)), height: i == hero ? 0.05 : 0.02)
        }
    }

    private func review(_ texts: [String], hero: Int? = nil, currency: String = "USD") -> CaptureReview {
        let x = ScreenshotExtractor.extract(lines: shot(texts, hero: hero), defaultCurrency: currency, now: now, calendar: cal)
        return CaptureReview.make(x, defaultCurrency: currency, now: now, calendar: cal)
    }

    private var zelle: CaptureReview {
        review(["Zelle", "You sent", "$125.00", "to Maya Patel", "Dec 9, 2026", "Completed", "Confirmation # ZL7Q2K9M"], hero: 2)
    }

    private func method(_ name: String, _ type: PaymentMethodType, _ lastFour: String?) -> CapturePaymentMethod {
        CapturePaymentMethod(id: UUID(), name: name, type: type, lastFour: lastFour, isActive: true)
    }

    private func record(_ amount: Int64, on date: Date, merchant: String = "Maya Patel", method: UUID? = nil,
                        type: TransactionType = .expense) -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: "USD", merchant: merchant, title: merchant,
                          transactionType: type, paymentMethodId: method)
    }

    // MARK: Recording

    func testAPaymentToSomeoneWaitsForTheUserToChooseHowToRecordIt() {
        var r = zelle
        XCTAssertEqual(r.event, .externalTransfer)
        XCTAssertTrue(r.blockers.contains(.chooseType), "P2P is never automatically an expense or a transfer between own accounts")
        XCTAssertTrue(r.blockers.contains(.unsettled(.currency)), "a bare $ is confirmed")
        XCTAssertFalse(r.canRecord)
        r.setEvent(.expense)
        r.confirmCurrency()
        XCTAssertEqual(r.blockers, [])
        XCTAssertTrue(r.canRecord)
        let d = r.recordingDraft
        XCTAssertEqual(d.type, .expense)
        XCTAssertEqual(d.amountMinorUnits, 12_500)
        XCTAssertEqual(d.source, .screenshot)
        XCTAssertNil(d.editingId, "always a new transaction")
        XCTAssertEqual(d.resolvedTitle, "Maya Patel")
    }

    func testFailedDeclinedCancelledAndReversedPaymentsAreNeverRecordedOrKept() {
        for (status, text) in [(CapturePaymentStatus.failed, "Payment Failed"), (.declined, "Card declined"), (.cancelled, "Payment cancelled"),
                               (.reversed, "Transaction reversed")] {
            var r = review([text, "$20.00", "To Metro Electricity Board", "Dec 9, 2026"], hero: 1)
            XCTAssertEqual(r.status, status)
            r.setEvent(.expense)
            r.confirmCurrency()
            XCTAssertEqual(r.blockers, [.neverRecorded(status)], "\(status)")
            XCTAssertEqual(r.inboxBlocker, .neverRecorded)
            XCTAssertFalse(r.editorBlockers.isEmpty, "not through the full editor either")
            XCTAssertEqual(r.classification, status == .failed || status == .declined ? .failed : .cancelled)
        }
    }

    func testAPendingPaymentIsNeitherRecordedNorSavedUntilItWentThrough() {
        var r = review(["Remitly", "Your transfer is on the way", "Amount sent", "$300.00", "Transfer fee $3.99", "Total $303.99",
                        "Recipient receives ₹24,880.00", "Dec 10, 2026"], hero: 3)
        XCTAssertEqual(r.status, .pending)
        XCTAssertEqual(r.classification, .pending)
        r.setEvent(.expense)
        r.confirmCurrency()
        XCTAssertTrue(r.blockers.contains(.notCompleted(.pending)))
        XCTAssertEqual(r.inboxBlocker, .notCompleted, "a draft can't hold a status, so pending stays in the session list")
        XCTAssertEqual(r.editorBlockers, [.notCompleted(.pending)], "the full editor can't skip the check either")
        for waiting in [CapturePaymentStatus.processing, .scheduled] {
            r.setStatus(waiting)
            XCTAssertEqual(r.inboxBlocker, .notCompleted)
        }
        XCTAssertTrue(r.inboxDraft.notes.isEmpty, "no status is ever written into notes")
        r.setStatus(.completed)
        XCTAssertFalse(r.blockers.contains(.notCompleted(.pending)), "the user confirmed it went through")
        XCTAssertNil(r.inboxBlocker)
        XCTAssertEqual(r.extraction.counterparty.state, .notFound, "\"Recipient receives\" is wording, not a name")
        XCTAssertFalse(r.canRecord, "a name is still needed")
        r.draft.title = "Synthetic Recipient"
        XCTAssertTrue(r.canRecord)
    }

    func testAnUnknownStatusIsNeverTreatedAsCompleted() {
        var r = review(["Blue Bottle", "$6.75", "Dec 9, 2026", "Visa •••• 1234"], hero: 1)
        XCTAssertEqual(r.status, .unknown)
        r.setEvent(.expense)
        r.confirmCurrency()
        XCTAssertEqual(r.blockers, [.notCompleted(.unknown)])
        XCTAssertEqual(r.inboxBlocker, .statusUnconfirmed, "an unclear status never waits as if it completed")
        r.setStatus(.completed)
        XCTAssertTrue(r.canRecord)
        XCTAssertNil(r.inboxBlocker)
    }

    func testARequestIsNotAPayment() {
        var r = review(["Venmo", "Alex Kim requests $25.00", "Dinner"])
        XCTAssertEqual(r.blockers, [.paymentRequest])
        XCTAssertEqual(r.inboxBlocker, .paymentRequest)
        r.setEvent(.expense)
        XCTAssertEqual(r.blockers, [.paymentRequest], "still a request until the status says otherwise")
    }

    func testACardPaymentIsATransferWithTheCardSuggested() {
        var r = review(["Capital One", "Payment received", "Thank you for your payment", "$450.00", "Posted Dec 9, 2026", "From checking ••••3311",
                        "Card ••••4417"], hero: 3)
        XCTAssertEqual(r.event, .cardRepayment)
        let checking = method("Synthetic Checking", .bankTransfer, "3311")
        let card = method("Synthetic Card", .creditCard, "4417")
        r.suggestPaymentMethods([checking, card])
        XCTAssertEqual(r.draft.transferDestinationPaymentMethodId, card.id)
        XCTAssertTrue(r.paymentMethodNote?.contains("4417") == true, "the reason is shown")
        XCTAssertEqual(r.recordingDraft.type, .transfer, "a card payment isn't an expense")
        XCTAssertEqual(r.recordingDraft.resolvedTitle, "Credit card payment")
        XCTAssertEqual(r.inboxBlocker, .transfer, "transfers can't wait in the inbox")
        XCTAssertEqual(r.knownAccountId, card.id)
    }

    func testATransferBetweenOwnAccountsSuggestsBothAccounts() {
        var r = review(["Wells Fargo", "Transfer complete", "$1,000.00", "From Everyday Checking ...6612", "To Way2Save Savings ...0457",
                        "Dec 8, 2026"], hero: 2)
        XCTAssertEqual(r.event, .internalTransfer)
        XCTAssertEqual(r.extraction.event.state, .needsConfirmation, "only the user knows both accounts are theirs")
        let from = method("Synthetic Checking", .bankTransfer, "6612")
        let to = method("Synthetic Savings", .bankTransfer, "0457")
        r.suggestPaymentMethods([from, to])
        XCTAssertEqual(r.draft.paymentMethodId, from.id)
        XCTAssertEqual(r.draft.transferDestinationPaymentMethodId, to.id)
        XCTAssertTrue(r.blockers.contains(.unsettled(.event)))
        r.setEvent(.internalTransfer)
        r.confirmCurrency()
        XCTAssertTrue(r.canRecord)
        XCTAssertEqual(r.recordingDraft.type, .transfer)
    }

    func testTwoMethodsWithTheSameLastFourAreNotGuessed() {
        var r = review(["Wallet", "Blue Bottle Coffee", "$6.75", "Card Purchase with Apple Pay", "Visa •••• 1234", "Dec 10, 2026", "Completed"], hero: 2)
        r.suggestPaymentMethods([method("Synthetic Visa", .creditCard, "1234"), method("Synthetic Debit", .debitCard, "1234")])
        XCTAssertNil(r.draft.paymentMethodId)
        XCTAssertTrue(r.paymentMethodNote?.contains("More than one") == true)
    }

    func testAmbiguousAmountsWaitForTheUsersChoice() throws {
        var r = review(["Payment complete", "Amount $45.00", "Total $52.00"])
        XCTAssertFalse(r.isSettled(.amount))
        XCTAssertTrue(r.blockers.contains(.unsettled(.amount)))
        let total = try XCTUnwrap(r.amountField.options.first { $0.minorUnits == 5_200 })
        r.chooseAmount(total)
        XCTAssertTrue(r.isSettled(.amount))
        XCTAssertEqual(r.draft.amountMinorUnits, 5_200)
        r.typeAmount("51.00")
        XCTAssertTrue(r.amountTypedByUser)
        XCTAssertEqual(r.draft.amountMinorUnits, 5_100)
        XCTAssertTrue(r.isSettled(.amount), "typing is the user's decision")
    }

    func testCorrectingTheCurrencyReadsTheDigitsAgainWithoutConverting() {
        var r = review(["Payment complete", "1,250.00", "Amount 1,250.00"])
        XCTAssertEqual(r.draft.amountMinorUnits, 125_000)
        r.setCurrency("KWD")
        XCTAssertEqual(r.draft.currencyCode, "KWD")
        XCTAssertEqual(r.draft.amountMinorUnits, 1_250_000, "1,250.000 KWD: the printed digits, nothing converted")
        r.setCurrency("JPY")
        XCTAssertNil(r.draft.amountMinorUnits, "decimals JPY doesn't have: left for the user, never rounded")
        XCTAssertFalse(r.isSettled(.amount))
        r.typeAmount("100")
        r.setCurrency("USD")
        XCTAssertEqual(r.draft.amountText, "100", "an amount the user typed is never rewritten")
    }

    func testAmbiguousDatesWaitForTheUser() throws {
        var r = review(["Payment successful", "€1.234,56", "To Atelier Lumière", "08.12.2026"], hero: 1)
        XCTAssertFalse(r.isSettled(.date))
        XCTAssertTrue(r.blockers.contains(.unsettled(.date)))
        let december = try XCTUnwrap(r.extraction.date.options.last)
        r.setDate(december)
        XCTAssertTrue(r.isSettled(.date))
        XCTAssertEqual(cal.component(.month, from: r.draft.date), 12)
    }

    func testRowsOfAListAreReviewedOneAtATimeAndNeverSummed() throws {
        var r = review(["Recent activity", "Blue Bottle Coffee  -$6.75", "Payroll Deposit  +$2,100.00", "City Parking  -$12.00",
                        "Grocery Mart  -$54.31"])
        XCTAssertTrue(r.extraction.isMultiTransaction)
        XCTAssertNil(r.draft.amountMinorUnits, "nothing is chosen for a list, and nothing is added together")
        let grocery = try XCTUnwrap(r.extraction.rows.first { $0.name == "Grocery Mart" })
        r.selectRow(grocery)
        XCTAssertEqual(r.draft.amountMinorUnits, 5_431)
        XCTAssertEqual(r.draft.merchant, "Grocery Mart")
        XCTAssertTrue(r.isSettled(.amount))
        XCTAssertTrue(r.finishSelectedRow(), "three rows are still open")
        XCTAssertEqual(r.openRows.count, 3)
        XCTAssertNil(r.selectedRow)
        XCTAssertNil(r.draft.amountMinorUnits, "the next row starts empty")
        XCTAssertFalse(r.openRows.contains { $0.name == "Grocery Mart" })
        for row in r.openRows {
            r.selectRow(row)
            _ = r.finishSelectedRow()
        }
        XCTAssertTrue(r.openRows.isEmpty)
    }

    func testPossibleDuplicatesBlockUntilCompared() {
        var r = zelle
        r.setEvent(.expense)
        r.confirmCurrency()
        r.duplicates.transactionMatches = [FinancialInboxMatch(transactionId: UUID(), strength: .exact, score: 95, reasons: ["Same amount"],
                                                               amountDifferenceMinorUnits: 0, dateDifferenceDays: 0)]
        XCTAssertEqual(r.blockers, [.possibleDuplicate])
        XCTAssertEqual(r.editorBlockers, [.possibleDuplicate], "the full editor waits too")
        r.markDifferentPayment()
        XCTAssertTrue(r.canRecord, "a legitimate repeat payment is never suppressed")
    }

    func testTheFullEditorOnlyNeedsAPaymentThatWentThrough() {
        var r = zelle
        XCTAssertEqual(r.editorBlockers, [], "type and currency can be set in the editor")
        r.setStatus(.pending)
        XCTAssertEqual(r.editorBlockers, [.notCompleted(.pending)])
    }

    func testOnlyExpensesRefundsAndIncomeCanWaitInTheInbox() {
        var r = zelle
        XCTAssertEqual(r.inboxBlocker, .chooseType)
        r.setEvent(.internalTransfer)
        XCTAssertEqual(r.inboxBlocker, .transfer)
        r.setEvent(.refund)
        XCTAssertNil(r.inboxBlocker)
        XCTAssertTrue(r.inboxDraft.isRefund)
        r.setEvent(.income)
        XCTAssertNil(r.inboxBlocker)
        r.typeAmount("12.3.4")
        XCTAssertEqual(r.inboxBlocker, .invalidAmount)
        r.typeAmount("")
        r.draft.merchant = ""
        r.draft.title = ""
        XCTAssertEqual(r.inboxBlocker, .nothingToSave)
    }

    func testTheKeptImageIsOffUnlessChosen() {
        XCTAssertFalse(zelle.keepImage)
    }

    // MARK: Duplicates

    func testDifferentKnownAccountsNeverMatchAndUnknownAccountsLowerConfidence() {
        var r = zelle
        r.setEvent(.expense)
        let mine = UUID(), other = UUID()
        let same = record(12_500, on: at(12, 9), method: mine)
        let elsewhere = record(12_500, on: at(12, 9), method: other)
        let unknown = record(12_500, on: at(12, 9))
        r.draft.paymentMethodId = mine
        let matches = CaptureDuplicateFinder.transactionMatches(for: r, amount: 12_500, currency: "USD", date: at(12, 9),
                                                                   candidates: [same, elsewhere, unknown], calendar: cal)
        XCTAssertTrue(matches.contains { $0.transactionId == same.id })
        XCTAssertFalse(matches.contains { $0.transactionId == elsewhere.id }, "two different known accounts are two payments")
        XCTAssertTrue(matches.contains { $0.transactionId == unknown.id }, "an unknown account doesn't exclude")
        let sameScore = matches.first { $0.transactionId == same.id }?.score ?? 0
        let unknownScore = matches.first { $0.transactionId == unknown.id }?.score ?? 0
        XCTAssertGreaterThan(sameScore, unknownScore, "but it lowers confidence")
        XCTAssertTrue(matches.first { $0.transactionId == unknown.id }?.reasons.contains("The account isn't known on both, so that can't be compared") == true)
    }

    func testOtherCurrenciesTypesAndRefundsNeverMatch() {
        var r = zelle
        r.setEvent(.expense)
        var euro = record(12_500, on: at(12, 9))
        euro.currencyCode = "EUR"
        let income = record(12_500, on: at(12, 9), type: .income)
        var refund = record(12_500, on: at(12, 9))
        refund.isRefund = true
        let matches = CaptureDuplicateFinder.transactionMatches(for: r, amount: 12_500, currency: "USD", date: at(12, 9),
                                                                   candidates: [euro, income, refund], calendar: cal)
        XCTAssertTrue(matches.isEmpty)
    }

    func testExactRepeatsAndSimilarImagesAreSuggestionsOnly() {
        let r = zelle
        let me = UUID(), first = UUID(), similar = UUID(), different = UUID()
        let base: UInt64 = 0xF0F0_F0F0_F0F0_F0F0
        let session = [
            ScreenshotSessionEvidence(id: first, fileHash: "hash-a", fingerprint: ImageFingerprint.string(base), amountMinorUnits: nil,
                                      currencyCode: nil, date: nil),
            ScreenshotSessionEvidence(id: similar, fileHash: "hash-b", fingerprint: ImageFingerprint.string(base ^ 0b11), amountMinorUnits: 12_500,
                                      currencyCode: "USD", date: at(12, 9)),
            ScreenshotSessionEvidence(id: different, fileHash: "hash-c", fingerprint: ImageFingerprint.string(~base), amountMinorUnits: 999,
                                      currencyCode: "USD", date: at(12, 9)),
        ]
        let report = CaptureDuplicateFinder.report(for: r, itemId: me, fileHash: "hash-a", fingerprint: ImageFingerprint.string(base),
                                                      seenFiles: ["hash-a": first], session: session,
                                                      receipts: [ReceiptFingerprintEntry(id: UUID(), fingerprint: ImageFingerprint.string(base ^ 0b1))],
                                                      transactions: [], drafts: [], calendar: cal)
        XCTAssertEqual(report.sameFileAs, first, "the exact same file")
        XCTAssertEqual(report.similarSessionItems, [similar], "cropped or saved again")
        XCTAssertEqual(report.similarReceipts.count, 1)
        XCTAssertEqual(report.sessionMatches, [similar], "same amount, currency and day")
        XCTAssertTrue(report.needsDecision)
        XCTAssertFalse(report.summaries.isEmpty)
        var reviewed = r
        reviewed.duplicates = report
        reviewed.markDifferentPayment()
        XCTAssertFalse(reviewed.hasUnreviewedDuplicate, "the user decides; nothing is merged or removed")
    }

    func testUnfinishedDraftsWithTheSameAmountAndDayAreFlagged() {
        let r = zelle
        let draft = InboxDraftRecord(createdAt: at(12, 9), updatedAt: at(12, 9), type: .expense, amountMinorUnits: 12_500, currencyCode: "USD",
                                     title: "Synthetic", merchant: "", notes: "", date: at(12, 9, 18), categoryId: nil, paymentMethodId: nil,
                                     isRefund: false, source: .quickCapture)
        let report = CaptureDuplicateFinder.report(for: r, itemId: UUID(), fileHash: nil, fingerprint: nil, seenFiles: [:], session: [],
                                                      receipts: [], transactions: [], drafts: [draft], calendar: cal)
        XCTAssertEqual(report.draftMatches, [draft.id])
    }

    // MARK: Inbox and Catch-Up

    private func input(_ state: InboxScreenshotInput.State, status: CapturePaymentStatus? = .completed, needs: Bool = false,
                       matches: Int = 0, retry: Bool = false) -> InboxScreenshotInput {
        InboxScreenshotInput(id: UUID(), addedAt: at(12, 10), position: 1, state: state, title: "Synthetic Coffee", amountMinorUnits: 675,
                             currencyCode: "USD", reliableDate: at(12, 10), classification: .expense, status: status, needsConfirmation: needs,
                             possibleMatches: matches, canRetry: retry)
    }

    func testScreenshotsShowInTheInboxWithTheRightState() {
        let s = { (i: InboxScreenshotInput) in FinancialInboxService.screenshotItem(i, calendar: self.cal) }
        XCTAssertEqual(s(input(.waiting)).status, .captured)
        XCTAssertEqual(s(input(.reading)).status, .processing)
        XCTAssertEqual(s(input(.failed("No text was found"), retry: true)).status, .processingFailed)
        XCTAssertEqual(s(input(.failed("No text was found"), retry: true)).actions, [.readScreenshotAgain, .removeScreenshot])
        XCTAssertEqual(s(input(.failed("Too large"))).actions, [.removeScreenshot])
        XCTAssertEqual(s(input(.ready)).status, .readyForReview)
        XCTAssertTrue(s(input(.ready)).detail.contains("extraction completed"))
        XCTAssertEqual(s(input(.ready, needs: true)).status, .needsConfirmation)
        XCTAssertEqual(s(input(.ready, matches: 2)).status, .possibleMatch)
        XCTAssertEqual(s(input(.ready, status: .pending)).status, .paymentPending)
        XCTAssertEqual(s(input(.ready, status: .failed)).status, .needsConfirmation)
        XCTAssertTrue(s(input(.ready, status: .failed)).detail.contains("nothing to record"))
        XCTAssertEqual(s(input(.recorded)).status, .recorded)
        let ready = s(input(.ready))
        XCTAssertTrue(ready.isSessionOnly)
        XCTAssertTrue(ready.fromScreenshot)
        XCTAssertEqual(ready.source, .screenshot)
        XCTAssertEqual(ready.actions, [.reviewScreenshot, .removeScreenshot])
        XCTAssertTrue(FinancialInboxStatus.needsConfirmation.isActionable)
        XCTAssertTrue(FinancialInboxStatus.paymentPending.isActionable)
    }

    func testScreenshotItemsAreFilteredCountedAndNeverTotalled() {
        var i = FinancialInboxInput(now: now, calendar: cal)
        i.screenshots = [input(.ready), input(.ready, status: .pending), input(.recorded)]
        let snap = FinancialInboxService.snapshot(i)
        XCTAssertEqual(FinancialInboxService.filter(snap.items, filter: .screenshots, search: "").count, 2, "a recorded one isn't waiting")
        XCTAssertTrue(FinancialInboxService.applicableFilters(snap.items).contains(.screenshots))
        let counts = CatchUpInboxCounts(snap)
        XCTAssertEqual(counts.screenshots, 2, "only those still waiting")
        XCTAssertEqual(counts.total, 2)
        XCTAssertEqual(counts.itemsOtherThanStatements, 2)
        XCTAssertTrue(snap.items.allSatisfy { FinancialInboxBatch.isEligible($0, for: .removeScreenshots) })
        XCTAssertEqual(snap.summary.actionable, 2)
    }

    func testDraftsFromScreenshotsAreLabelledInTheInbox() {
        let draft = InboxDraftRecord(createdAt: at(12, 9), updatedAt: at(12, 9), type: .expense, amountMinorUnits: 675, currencyCode: "USD",
                                     title: "Synthetic Coffee", merchant: "", notes: "", date: at(12, 9), categoryId: nil, paymentMethodId: nil,
                                     isRefund: false, source: .screenshot)
        let item = FinancialInboxService.draftItem(InboxDraftInput(draft), calendar: cal)
        XCTAssertTrue(item.fromScreenshot)
        XCTAssertEqual(item.source, .draft, "still an unfinished entry, finished in Quick Add")
        XCTAssertEqual(item.status, .readyForReview)
    }

    func testDraftNotesAreNeverReadAsAPaymentStatus() {
        func record(notes: String, source: InboxDraftSource) -> InboxDraftRecord {
            InboxDraftRecord(createdAt: at(12, 9), updatedAt: at(12, 9), type: .expense, amountMinorUnits: 30_399, currencyCode: "USD",
                             title: "Remittance", merchant: "", notes: notes, date: at(12, 9), categoryId: nil, paymentMethodId: nil,
                             isRefund: false, source: source)
        }
        // Text that looks like a status, typed by the user or carried in a restored backup, changes nothing:
        // only a payment known to have gone through ever reaches the inbox.
        let lookalikes = ["Pending when captured from a screenshot. Check that it went through before finishing.",
                          "Status: completed", "Payment failed", ""]
        for notes in lookalikes {
            for source in [InboxDraftSource.screenshot, .quickCapture] {
                let item = FinancialInboxService.draftItem(InboxDraftInput(record(notes: notes, source: source)), calendar: cal)
                XCTAssertEqual(item.status, .readyForReview, "\(source): \(notes)")
                XCTAssertEqual(item.actions, [.finishDraft, .discardDraft])
            }
        }
    }
}
