import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// TallySeam on Apple Watch (Momentum Phase 16), iPhone side and the shared link: what the watch may send, how it's
/// checked, the watch keypad, the glance the watch gets, and how captures become inbox drafts only when processed.
/// Synthetic data only. The watch app itself is compiled in CI; it can't run in these iPhone tests.
@MainActor
final class WatchLinkTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func capture(_ amount: String = "12.50", currency: String = "USD", note: String = "Synthetic lunch", income: Bool = false,
                         at date: Date? = nil, version: Int = WatchCapture.currentVersion) -> WatchCapture {
        var c = WatchCapture(createdAt: date ?? now.addingTimeInterval(-60), isIncome: income, amountText: amount, currencyCode: currency,
                             note: note)
        c.version = version
        return c
    }

    // MARK: Checking what the watch sends

    func testAValidCaptureIsKeptWithItsTextCleaned() throws {
        let c = try XCTUnwrap(WatchCaptureRules.validated(capture(" 12.50 ", note: "  Synthetic\n\tlunch  "), now: now))
        XCTAssertEqual(c.amountText, "12.50")
        XCTAssertEqual(c.note, "Synthetic lunch")
        XCTAssertNotNil(WatchCaptureRules.validated(capture("", note: "Coffee"), now: now), "a note alone is enough")
        XCTAssertNotNil(WatchCaptureRules.validated(capture("7", note: ""), now: now), "an amount alone is enough")
    }

    func testCapturesThatCouldNotComeFromTheWatchAppAreRefused() {
        let bad: [WatchCapture] = [
            capture(version: 2), capture(currency: "usd"), capture(currency: "US"), capture(currency: "US1"),
            capture("1,50"), capture("-5"), capture("1e3"), capture("12.3456"), capture("12345678901234"), capture(".5"), capture("5."),
            capture("", note: "   "), capture(note: String(repeating: "x", count: 61)),
            capture(at: now.addingTimeInterval(6 * 60)), capture(at: now.addingTimeInterval(-8 * 24 * 60 * 60)),
        ]
        for c in bad { XCTAssertNil(WatchCaptureRules.validated(c, now: now), "\(c)") }
        XCTAssertNotNil(WatchCaptureRules.validated(capture(at: now.addingTimeInterval(4 * 60)), now: now), "a small clock difference is fine")
    }

    func testAmountTextIsPlainDigitsAndOnePoint() {
        for good in ["0", "1", "12.5", "12.50", "0.125", "1234567890123", "1234567890123.999"] {
            XCTAssertTrue(WatchCaptureRules.isAmountText(good), good)
        }
        for bad in ["", ".", "1.", ".1", "1..2", "1.2.3", "1.2345", "12345678901234", " 1", "١٢", "1 000", "+1"] {
            XCTAssertFalse(WatchCaptureRules.isAmountText(bad), bad)
        }
    }

    // MARK: The keypad

    func testTheKeypadBuildsAPlainAmount() {
        var e = WatchAmountEntry()
        for k in "0012.5" { e.type(k) }
        XCTAssertEqual(e.text, "12.5")
        e.type("."); e.type("0"); e.type("9"); e.type("9")
        XCTAssertEqual(e.text, "12.509", "one point, at most three decimals")
        e.deleteLast(); e.deleteLast(); e.deleteLast(); e.deleteLast()
        XCTAssertEqual(e.text, "12")
        XCTAssertEqual(e.amountText, "12")
        e.type(".")
        XCTAssertEqual(e.amountText, "12", "a trailing point isn't sent")
        e.clear()
        e.type(".")
        XCTAssertEqual(e.text, "0.")
        e.type("0"); e.type("0")
        XCTAssertEqual(e.amountText, "", "zero is no amount")
        e.clear()
        for _ in 0..<20 { e.type("9") }
        XCTAssertEqual(e.text.count, 13, "at most 13 digits before the point")
        e.clear()
        e.type("x")
        e.type("٣")
        XCTAssertEqual(e.text, "")
        e.type("0"); e.deleteLast()
        XCTAssertEqual(e.text, "")
    }

    // MARK: Coding

    func testACaptureTravelsAsSmallCheckedData() throws {
        let c = capture()
        let data = try WatchLinkCoding.encode(c)
        XCTAssertLessThanOrEqual(data.count, WatchCapture.maximumBytes)
        XCTAssertEqual(WatchLinkCoding.capture(from: [WatchLinkKeys.capture: data], now: now), c)
        XCTAssertNil(WatchLinkCoding.capture(from: [:], now: now))
        XCTAssertNil(WatchLinkCoding.capture(from: [WatchLinkKeys.capture: "not data"], now: now))
        XCTAssertNil(WatchLinkCoding.capture(from: [WatchLinkKeys.capture: Data(repeating: 32, count: WatchCapture.maximumBytes + 1)], now: now))
        XCTAssertNil(WatchLinkCoding.capture(from: [WatchLinkKeys.capture: try WatchLinkCoding.encode(capture(currency: "xx"))], now: now))
    }

    func testTheWatchAppliesThePrivacyRulesToWhatArrives() throws {
        let leaky = TallyGlance(generatedAt: now, day: "2027-01-15", appLockOn: true, amountsShown: true,
                                allowance: .init(currencyCode: "USD", status: "onTrack", daysLeft: 9, leftTodayMinorUnits: 4_200,
                                                 dailyAllowanceMinorUnits: 5_000),
                                rings: [.init(id: "review", title: "Review", symbol: "checkmark", completed: 2, total: 5, isComplete: false)],
                                inboxCount: 3)
        let locked = try XCTUnwrap(WatchLinkCoding.glance(from: [WatchLinkKeys.glance: try WatchLinkCoding.encode(leaky)]))
        XCTAssertNil(locked.allowance)
        XCTAssertTrue(locked.rings.isEmpty)
        XCTAssertNil(locked.inboxCount)

        var hidden = leaky
        hidden.appLockOn = false
        hidden.amountsShown = false
        let shown = try XCTUnwrap(WatchLinkCoding.glance(from: [WatchLinkKeys.glance: try WatchLinkCoding.encode(hidden)]))
        XCTAssertNil(shown.allowance?.leftTodayMinorUnits, "amounts only when the user turned them on")
        XCTAssertEqual(shown.allowance?.status, "onTrack")
        XCTAssertEqual(shown.inboxCount, 3)

        var future = hidden
        future.version = TallyGlance.currentVersion + 1
        XCTAssertNil(WatchLinkCoding.glance(from: [WatchLinkKeys.glance: try WatchLinkCoding.encode(future)]))
        XCTAssertNil(WatchLinkCoding.glance(from: [WatchLinkKeys.erase: true]))
    }

    func testTheDayStringMatchesTheAppsDayKey() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Kolkata")!
        XCTAssertEqual(TallyGlance.dayString(for: now, calendar: calendar), DayKey(now, calendar: calendar).string)
    }

    // MARK: From capture to draft

    func testACaptureBecomesAnUnfinishedDraftWithAnExactAmount() {
        let d = WatchCaptureCenter.draft(from: capture())
        XCTAssertEqual(d.type, .expense)
        XCTAssertEqual(d.amountMinorUnits, 1_250)
        XCTAssertEqual(d.currencyCode, "USD")
        XCTAssertEqual(d.title, "Synthetic lunch")
        XCTAssertEqual(d.date, now.addingTimeInterval(-60))
        XCTAssertNil(d.editingId)

        XCTAssertEqual(WatchCaptureCenter.draft(from: capture("1500", currency: "JPY")).amountMinorUnits, 1_500)
        XCTAssertEqual(WatchCaptureCenter.draft(from: capture("1.125", currency: "KWD")).amountMinorUnits, 1_125)
        XCTAssertEqual(WatchCaptureCenter.draft(from: capture(income: true)).type, .income)

        let tooPrecise = WatchCaptureCenter.draft(from: capture("12.345"))
        XCTAssertTrue(tooPrecise.amountText.isEmpty, "never rounded")
        XCTAssertTrue(tooPrecise.notes.contains("12.345 USD"))
        let yenDecimals = WatchCaptureCenter.draft(from: capture("10.5", currency: "JPY"))
        XCTAssertTrue(yenDecimals.amountText.isEmpty)
        XCTAssertNil(WatchCaptureCenter.minorUnits("99999999999999", currencyCode: "USD"))
    }

    @MainActor
    private final class FakeDrafts: WatchCaptureDraftStore {
        var saved: [(TransactionDraft, UUID, InboxDraftSource)] = []
        var failNext = false

        func saveNewDraft(_ draft: TransactionDraft, id: UUID, source: InboxDraftSource, now: Date) throws -> InboxDraftRecord {
            if failNext { failNext = false; throw InboxDraftError.limitReached }
            saved.append((draft, id, source))
            return try InboxDraftRules.record(from: draft, id: id, createdAt: now, now: now, source: source)
        }
    }

    private func center() -> WatchCaptureCenter {
        let folder = FileManager.default.temporaryDirectory.appending(path: "WatchLinkTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return WatchCaptureCenter(staging: WatchCaptureStaging(folder: folder))
    }

    /// What WatchConnectivity calls when a capture arrives.
    private func arrive(_ c: WatchCapture, at center: WatchCaptureCenter, now: Date) throws -> WatchReceipt.Outcome? {
        WatchCaptureCenter.receipt(for: [WatchLinkKeys.capture: try WatchLinkCoding.encode(c)], staging: center.staging, eraseBefore: nil,
                                   now: now)?.outcome
    }

    func testCapturesWaitUntilProcessedAndAreNeverTakenTwice() throws {
        let center = center()
        let first = capture()
        XCTAssertEqual(try arrive(first, at: center, now: now), .received)
        XCTAssertEqual(try arrive(first, at: center, now: now.addingTimeInterval(60)), .received, "a repeat is answered, not added")
        for _ in 1..<WatchCaptureStaging.maximumFiles { XCTAssertEqual(try arrive(capture(), at: center, now: now), .received) }
        XCTAssertEqual(try arrive(capture(), at: center, now: now), .full, "at most \(WatchCaptureStaging.maximumFiles) wait")
        center.noteArrival()
        XCTAssertEqual(center.waitingCount, WatchCaptureStaging.maximumFiles)

        let store = FakeDrafts()
        store.failNext = true
        let result = center.process(into: store, now: now)
        XCTAssertEqual(result.saved, WatchCaptureStaging.maximumFiles - 1)
        XCTAssertEqual(result.failed, 1)
        XCTAssertEqual(center.waitingCount, 1, "a capture that couldn't be saved stays waiting")
        XCTAssertTrue(store.saved.allSatisfy { $0.2 == .watch })
        XCTAssertEqual(center.process(into: store, now: now).saved, 1)
        XCTAssertEqual(center.waitingCount, 0)
        XCTAssertEqual(Set(store.saved.map(\.1)).count, WatchCaptureStaging.maximumFiles, "each capture's id is its draft's id")
        XCTAssertEqual(try arrive(first, at: center, now: now.addingTimeInterval(23 * 60 * 60)), .inInbox)
        XCTAssertEqual(try arrive(first, at: center, now: now.addingTimeInterval(6 * 24 * 60 * 60)), .inInbox,
                       "remembered for as long as a watch can send it")
        XCTAssertEqual(try arrive(first, at: center, now: now.addingTimeInterval(8 * 24 * 60 * 60)), .inInbox, "even when it is too old by then")
        XCTAssertEqual(try arrive(first, at: center, now: now.addingTimeInterval(15 * 24 * 60 * 60)), .refused, "then its age refuses it")
        XCTAssertEqual(center.process(into: store, now: now).saved, 0)

        XCTAssertEqual(try arrive(capture(), at: center, now: now), .received)
        center.reset()
        XCTAssertEqual(center.waitingCount, 0)
        XCTAssertEqual(center.process(into: store, now: now), WatchCaptureCenter.ProcessingResult())
    }

    func testAProcessedCaptureIsAnInboxDraftNotATransaction() throws {
        let p = try PersistenceService(inMemory: true)
        let drafts = InboxDraftRepository(context: p.context)
        let center = center()
        let sent = capture()
        XCTAssertEqual(try arrive(sent, at: center, now: now), .received)
        XCTAssertEqual(try drafts.count(), 0, "no draft is written when a capture arrives")
        XCTAssertEqual(center.process(into: drafts, now: now).saved, 1)
        let saved = try XCTUnwrap(try drafts.drafts().first)
        XCTAssertEqual(saved.id, sent.id)
        XCTAssertEqual(saved.source, .watch)
        XCTAssertEqual(saved.amountMinorUnits, 1_250)
        XCTAssertEqual(saved.title, "Synthetic lunch")
        XCTAssertFalse(saved.source.needsPaymentConfirmation, "an ordinary draft the user finishes")
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0)
        let item = FinancialInboxService.draftItem(InboxDraftInput(saved), calendar: .current)
        XCTAssertTrue(item.detail.contains("from Apple Watch"))
    }

    func testAnOlderBuildReadsAWatchDraftAsAnOrdinaryDraft() throws {
        XCTAssertEqual(InboxDraftSource(rawValue: "watch"), .watch)
        XCTAssertNil(InboxDraftSource(rawValue: "watchOS"))
    }

    // MARK: Preferences

    func testWatchChoicesStartOffAndAreReset() throws {
        let suite = "WatchLinkTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = WatchPreferences(defaults: defaults)
        XCTAssertFalse(prefs.showAmounts)
        XCTAssertFalse(prefs.isPaused)
        prefs.setShowAmounts(true)
        prefs.setPaused(true)
        XCTAssertTrue(prefs.showAmounts)
        XCTAssertTrue(prefs.isPaused)
        prefs.reset()
        XCTAssertFalse(prefs.showAmounts)
        XCTAssertFalse(prefs.isPaused)
    }

    func testWithoutAWatchAppNothingIsSent() {
        let bridge = WatchBridge()
        XCTAssertFalse(bridge.canSend)
        let suite = "WatchLinkTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = WatchPreferences(defaults: defaults)
        bridge.send(TallyGlance.placeholder(now: now), preferences: prefs)
        bridge.confirm([WatchReceipt(id: UUID(), outcome: .inInbox)])
        bridge.erase(preferences: prefs)
        XCTAssertNil(prefs.lastSent, "nothing went out, so nothing says it did")
    }
}
