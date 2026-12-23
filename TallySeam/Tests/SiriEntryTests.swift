import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// "Add an Entry" and "Prepare an Entry": what is asked for, how long the words are kept, and that only the user's own
/// choice in the review saves anything, as "Siri or Shortcuts". Synthetic data only.
@MainActor
final class SiriEntryTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()

    private func at(_ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h))! }
    /// Friday 11 December 2026, 3 PM in Chicago.
    private var now: Date { at(12, 11, 15) }
    private var context: VoiceParseContext { VoiceParseContext(defaultCurrency: "USD", now: now, calendar: cal, source: .siri) }

    // MARK: What is asked

    func testOnlyAMissingAmountIsAskedForAndOnlyOnce() {
        XCTAssertEqual(SiriEntryStep.next(entry: "Spent 25 dollars at Walmart", amount: nil), .review(.sentence("Spent 25 dollars at Walmart")))
        XCTAssertEqual(SiriEntryStep.next(entry: "Lunch at Chipotle", amount: nil), .askForAmount)
        XCTAssertEqual(SiriEntryStep.next(entry: "Lunch at Chipotle.", amount: "12 dollars"), .review(.sentence("Lunch at Chipotle, 12 dollars")))
        XCTAssertEqual(SiriEntryStep.next(entry: "Lunch at Chipotle", amount: "not sure"), .review(.sentence("Lunch at Chipotle")), "not asked again")
        XCTAssertEqual(SiriEntryStep.next(entry: "  \n ", amount: nil), .askForEntry)
        // Two amounts, or one in a currency that isn't read, are settled in the review, not by more questions.
        XCTAssertEqual(SiriEntryStep.next(entry: "Spent 20 or 30 dollars at Target", amount: nil), .review(.sentence("Spent 20 or 30 dollars at Target")))
        XCTAssertEqual(SiriEntryStep.next(entry: "Paid 100 dirhams for parking", amount: nil), .review(.sentence("Paid 100 dirhams for parking")))
        // An amount said in the sentence wins over one passed in beside it.
        XCTAssertEqual(SiriEntryStep.next(entry: "Spent 25 dollars at Walmart", amount: "99"), .review(.sentence("Spent 25 dollars at Walmart")))
    }

    func testAnAnswerAboutTheAmountIsReadWithTheSentence() throws {
        let cases: [(String, String, Int64, CaptureFieldState)] = [
            ("Lunch at Chipotle", "12 dollars", 1_200, .clearlyDetected), ("Paid for groceries", "85.20", 8_520, .needsConfirmation),
            ("Groceries at 7-Eleven", "twenty dollars", 2_000, .clearlyDetected), ("Spent money at Target yesterday", "$14.50", 1_450, .clearlyDetected),
            ("Paid rent", "1500 dollars", 150_000, .clearlyDetected),
        ]
        for (words, answer, minor, state) in cases {
            guard case .review(.sentence(let sentence)) = SiriEntryStep.next(entry: words, amount: answer) else { XCTFail(words); continue }
            let found = VoiceTransactionParser.parse(sentence, context: context).candidates
            XCTAssertEqual(found.count, 1, sentence)
            XCTAssertEqual(found.first?.extraction.amount.value?.minorUnits, minor, sentence)
            XCTAssertEqual(found.first?.extraction.amount.state, state, sentence)
        }
    }

    func testQuestionsAndCommandsOpenNothing() {
        for words in ["What's my balance", "How much did I spend this month?", "Delete all my transactions", "Export my data"] {
            XCTAssertEqual(SiriEntryStep.next(entry: words, amount: nil), .notAnEntry, words)
        }
    }

    func testTheWordsAreCleanedAndBounded() {
        XCTAssertEqual(SiriEntryStep.clean("Spent 5 dollars\non\u{200B} tea\t"), "Spent 5 dollars on tea")
        XCTAssertEqual(SiriEntryStep.clean(String(repeating: "a", count: 5_000)).count, VoiceText.maximumCharacters)
    }

    // MARK: How long the words are kept

    func testTheWordsAreForgottenAfterFiveMinutes() {
        let router = AppShortcutRouter()
        let words = AppShortcutDestination.entry(.sentence("Spent 25 dollars at Walmart"))
        router.request(words, now: now)
        router.forgetOldWords(now: now.addingTimeInterval(60))
        XCTAssertEqual(router.pending, words, "still waiting for the app lock")
        router.forgetOldWords(now: now.addingTimeInterval(AppShortcutRouter.freshness))
        XCTAssertNil(router.pending, "forgotten even if TallySeam was never unlocked")
        XCTAssertNil(router.requestedAt)

        router.request(words, now: now)
        XCTAssertNil(router.take(now: now.addingTimeInterval(AppShortcutRouter.freshness + 1)))
        XCTAssertNil(router.pending)

        router.request(words, now: now)
        XCTAssertEqual(router.take(now: now.addingTimeInterval(20)), words)
        XCTAssertNil(router.take(now: now.addingTimeInterval(21)), "handed out once")

        router.request(words, now: now)
        router.reset()
        XCTAssertNil(router.pending, "Delete All Data")
        XCTAssertFalse(AppShortcutDestination.inbox.holdsWords)
        XCTAssertFalse(AppShortcutDestination.entry(nil).holdsWords)
    }

    // MARK: Values from a shortcut

    func testPreparedValuesBecomeOneReview() throws {
        let details = SiriEntryDetails(kind: .income, amount: Decimal(string: "300.25"), currencyCode: "USD", name: " Synthetic Client\n", date: at(12, 9))
        let c = details.candidate(context: context)
        XCTAssertEqual(c.extraction.amount.value?.minorUnits, 30_025)
        XCTAssertEqual(c.extraction.amount.state, .clearlyDetected)
        XCTAssertEqual(c.extraction.currency.value, "USD")
        XCTAssertEqual(c.extraction.event.value, .income)
        XCTAssertEqual(c.extraction.direction, .moneyIn)
        XCTAssertEqual(c.extraction.counterparty.value, "Synthetic Client")
        XCTAssertEqual(c.extraction.date.value, at(12, 9))
        XCTAssertEqual(c.extraction.date.state, .clearlyDetected)
        XCTAssertEqual(c.extraction.source, .siri)
        for kind in SiriEntryDetails.Kind.allCases {
            XCTAssertEqual(SiriEntryDetails(kind: kind, amount: 5, currencyCode: "USD").candidate(context: context).extraction.event.value, kind.event)
        }
        for option in EntryKindOption.allCases { XCTAssertEqual(option.kind.rawValue, option.rawValue) }
    }

    func testPreparedValuesThatCantBeUsedAreLeftToTheUser() {
        func read(_ amount: Decimal?, _ code: String?, date: Date? = nil) -> CaptureExtraction {
            SiriEntryDetails(kind: .expense, amount: amount, currencyCode: code, date: date).candidate(context: context).extraction
        }
        XCTAssertNil(read(Decimal(string: "12.345"), "USD").amount.value, "never rounded")
        XCTAssertNil(read(-5, "USD").amount.value)
        XCTAssertNil(read(0, "USD").amount.value)
        XCTAssertNil(read(nil, nil).amount.value)
        XCTAssertNil(read(Decimal(string: "10.5"), "JPY").amount.value, "yen has no decimals")
        XCTAssertEqual(read(1_500, "JPY").amount.value?.minorUnits, 1_500)
        XCTAssertEqual(read(Decimal(string: "1.250"), "KWD").amount.value?.minorUnits, 1_250)
        let other = read(100, "AED")
        XCTAssertNil(other.currency.value)
        XCTAssertNil(other.amount.value, "never read as the default currency")
        XCTAssertEqual(read(5, nil).currency.state, .needsConfirmation)
        XCTAssertEqual(read(5, "USD").date.state, .needsConfirmation, "today is only suggested")
        let later = read(5, "USD", date: at(12, 20))
        XCTAssertEqual(later.date.state, .needsConfirmation)
        XCTAssertEqual(later.status.state, .needsConfirmation, "a later day isn't taken as done")
    }

    // MARK: The review, and what the user saves from it

    private struct Store {
        var persistence: PersistenceService
        var receipts: ReceiptRepository
        var drafts: InboxDraftRepository
        var transactions: TransactionRepository
        @MainActor var context: ModelContext { persistence.context }
    }

    private func makeStore() throws -> Store {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let storage = ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appending(path: "Siri-\(UUID().uuidString)", directoryHint: .isDirectory))
        return Store(persistence: p, receipts: ReceiptRepository(context: p.context, storage: storage), drafts: InboxDraftRepository(context: p.context),
                     transactions: TransactionRepository(context: p.context))
    }

    /// What `TallyVoiceSheet` builds for a request.
    private func session(_ request: SiriEntryRequest, _ s: Store) throws -> VoiceSession {
        let lookup = StoreCaptureLookup(context: s.context, suggester: HeuristicCategorySuggestionService())
        var made = VoiceSession.make(request, context: context, methods: try lookup.paymentMethods(), categories: lookup.categoryOptions(),
                                     fallback: { lookup.categorySuggestion(merchant: $0, kind: $1) })
        for i in made.items.indices {
            made.items[i].review.duplicates = VoiceActions.duplicates(for: made.items[i].review, lookup: lookup, calendar: cal)
        }
        return made
    }

    private func categoryName(_ id: UUID?, _ s: Store) throws -> String? {
        try s.context.fetch(FetchDescriptor<SpendingCategory>()).first { $0.id == id }?.name
    }

    func testTheReviewIsPrefilledWithTheUsersOwnCategoriesAndMethods() throws {
        let s = try makeStore()
        let card = PaymentMethod(name: "Synthetic Visa", type: .creditCard, lastFourDigits: "4417")
        s.context.insert(card)
        try s.context.save()
        let cases: [(String, String?)] = [("Paid 120 dollars for electricity", "Utilities"), ("Received 2500 dollars salary", "Salary"),
                                          ("Spent 15 dollars on lunch yesterday", "Restaurants"), ("Paid 20 dollars for a monthly subscription", "Subscriptions")]
        for (words, category) in cases {
            let item = try XCTUnwrap(try session(.sentence(words), s).items.first)
            XCTAssertEqual(try categoryName(item.review.draft.categoryId, s), category, words)
        }
        let item = try XCTUnwrap(try session(.sentence("Spent 40 dollars on gas at Shell with my Visa card"), s).items.first)
        XCTAssertEqual(item.review.draft.paymentMethodId, card.id)
        XCTAssertEqual(item.review.draft.title, "Shell")
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "reading saves nothing")
        XCTAssertEqual(try s.context.fetchCount(FetchDescriptor<InboxDraft>()), 0)
    }

    func testFinishLaterKeepsTheSourceAndRecordingTooAfterConfirming() throws {
        let s = try makeStore()
        var later = try session(.sentence("Spent 25 dollars at Walmart"), s)
        let draft = try VoiceActions.saveToInbox(later.items[0].id, in: &later, drafts: s.drafts, now: now)
        XCTAssertEqual(draft.source, .siri)
        XCTAssertEqual(try s.context.fetch(FetchDescriptor<InboxDraft>()).first?.sourceRaw, "siri", "the existing String column, no schema change")
        XCTAssertFalse(draft.source.needsPaymentConfirmation, "the user said it happened; it's finished like any other draft")
        XCTAssertTrue(draft.notes.isEmpty, "what was said isn't kept")
        let inbox = FinancialInboxService.snapshot(try FinancialInboxLoader.input(context: s.context, documents: [], readingMessage: nil, dismissed: [],
                                                                                  statementRepository: StatementRepository(context: s.context), now: now, calendar: cal))
        let entry = try XCTUnwrap(inbox.items.first)
        XCTAssertTrue(entry.detail.contains("from Siri or Shortcuts"))
        XCTAssertTrue(entry.notes.contains { $0.contains("not what was said") })

        var lunch = try session(.sentence("Spent 15 dollars on lunch yesterday"), s)
        let saved = try VoiceActions.record(lunch.items[0].id, in: &lunch, transactions: s.transactions, receipts: s.receipts,
                                            categoryKinds: try ReferenceDataRepository(context: s.context).categoryKinds(), now: now)
        XCTAssertEqual(try s.transactions.fetch(id: saved.id)?.record.source, .siri)
        XCTAssertEqual(TransactionSource.siri.displayName, "Siri or Shortcuts")
        XCTAssertThrowsError(try VoiceActions.record(lunch.items[0].id, in: &lunch, transactions: s.transactions, receipts: s.receipts,
                                                     categoryKinds: [:], now: now), "never twice")
    }

    func testAPossibleDuplicateIsComparedFirst() throws {
        let s = try makeStore()
        var first = try session(.sentence("Spent 15 dollars at Walmart yesterday"), s)
        _ = try VoiceActions.record(first.items[0].id, in: &first, transactions: s.transactions, receipts: s.receipts,
                                    categoryKinds: try ReferenceDataRepository(context: s.context).categoryKinds(), now: now)
        let again = try session(.sentence("Spent 15 dollars at Walmart yesterday"), s)
        XCTAssertTrue(again.items[0].review.hasUnreviewedDuplicate)
        XCTAssertTrue(again.items[0].review.blockers.contains(.possibleDuplicate))
        let prepared = try session(.details(SiriEntryDetails(kind: .expense, amount: 15, currencyCode: "USD", name: "Walmart", date: at(12, 10))), s)
        XCTAssertTrue(prepared.isFromDetails)
        XCTAssertTrue(prepared.items[0].review.hasUnreviewedDuplicate, "the same check for a shortcut's values")
    }

    func testOtherCurrenciesAreReadAgainFromTheSameWords() throws {
        let s = try makeStore()
        var item = try XCTUnwrap(try session(.sentence("Spent 1500 at the ramen shop"), s).items.first)
        XCTAssertEqual(item.review.draft.amountMinorUnits, 150_000)
        item.review.setCurrency("JPY")
        XCTAssertEqual(item.review.draft.amountMinorUnits, 1_500, "never converted")
    }

    func testAnOlderBuildAndBackupsReadTheSource() throws {
        XCTAssertEqual(FinancialCaptureSource.siri.transactionSource, .siri)
        XCTAssertEqual(FinancialCaptureSource.siri.inboxSource, .siri)
        XCTAssertEqual(FinancialCaptureSource.siri.evidenceNoun, "This entry")
        XCTAssertEqual(try JSONDecoder().decode([TransactionSource].self, from: Data(#"["siri","somethingNewer"]"#.utf8)), [.siri, .manual])
    }
}
