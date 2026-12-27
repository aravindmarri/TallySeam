import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// A payment noted on Apple Watch, from the watch's outbox to exactly one unfinished draft: repeats, restarts, writes cut
/// short, a full inbox, Delete All Data and what the watch says meanwhile. Synthetic data only. The watch app shares the
/// rules (`Shared/`); its screens and WatchConnectivity itself need the watch.
@MainActor
final class WatchDeliveryTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day: TimeInterval = 24 * 60 * 60

    private func capture(_ amount: String = "12.50", note: String = "Synthetic lunch", at date: Date? = nil) -> WatchCapture {
        WatchCapture(createdAt: date ?? now.addingTimeInterval(-60), isIncome: false, amountText: amount, currencyCode: "USD", note: note)
    }

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "WatchDeliveryTests-\(UUID().uuidString)")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func files(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path(percentEncoded: false))) ?? []).sorted()
    }

    private func message(_ c: WatchCapture) throws -> [String: Any] { [WatchLinkKeys.capture: try WatchLinkCoding.encode(c)] }

    /// The stores a test has opened. A repository works only while its store is open, and doesn't keep it open.
    private var stores: [PersistenceService] = []

    override func tearDown() async throws {
        stores = []
        try await super.tearDown()
    }

    private func inbox() throws -> (PersistenceService, InboxDraftRepository) {
        let p = try PersistenceService(inMemory: true)
        stores.append(p)
        return (p, InboxDraftRepository(context: p.context))
    }

    /// As TallySeam starts, what waits becomes drafts before the connection to the watch is ready. The answers go out later.
    func testAnswersGivenBeforeTheConnectionIsReadyAreKept() {
        let bridge = WatchBridge()
        let a = UUID(), b = UUID()
        bridge.confirm([])
        XCTAssertTrue(bridge.unsent.isEmpty)
        bridge.confirm([WatchReceipt(id: a, outcome: .received), WatchReceipt(id: b, outcome: .refused)])
        bridge.confirm([WatchReceipt(id: a, outcome: .inInbox)])
        XCTAssertEqual(bridge.unsent, [WatchReceipt(id: b, outcome: .refused), WatchReceipt(id: a, outcome: .inInbox)], "one answer for each, the newest")
    }

    // MARK: The whole way

    func testACaptureIsOneDraftHoweverOftenItIsSentAndTheWatchLearnsIt() throws {
        let (p, drafts) = try inbox()
        let folder = folder()
        var outbox = WatchOutbox()
        let c = capture()
        XCTAssertTrue(outbox.add(c, now: now))
        XCTAssertEqual(outbox.toSend(underway: [], now: now), [c])

        // It arrives twice (directly and through the queue), TallySeam still closed.
        for _ in 0..<2 {
            let receipt = try XCTUnwrap(WatchCaptureCenter.receipt(for: try message(c), staging: WatchCaptureStaging(folder: folder), eraseBefore: nil, now: now))
            for r in WatchLinkCoding.receipts(from: WatchLinkCoding.message(for: [receipt])) { outbox.apply(r, now: now) }
        }
        XCTAssertEqual(outbox[c.id]?.state, .received)
        XCTAssertEqual(try drafts.count(), 0)

        // iOS ended TallySeam. A new start finds it.
        let center = WatchCaptureCenter(staging: WatchCaptureStaging(folder: folder))
        XCTAssertEqual(center.waitingCount, 1)
        let result = center.process(into: drafts, now: now)
        for r in result.receipts { outbox.apply(r, now: now) }
        XCTAssertEqual(outbox[c.id]?.state, .inInbox)
        XCTAssertEqual(outbox[c.id]?.capture.amountText, "", "its wording is no longer kept on the watch")
        XCTAssertEqual(outbox[c.id]?.capture.note, "")
        XCTAssertTrue(outbox.toSend(underway: [], now: now.addingTimeInterval(day), retryingNow: true).isEmpty)

        // A late repeat, after another restart: answered, not added.
        let again = WatchCaptureCenter(staging: WatchCaptureStaging(folder: folder))
        XCTAssertEqual(WatchCaptureCenter.receipt(for: try message(c), staging: again.staging, eraseBefore: nil, now: now.addingTimeInterval(day))?.outcome, .inInbox)
        XCTAssertEqual(again.process(into: drafts, now: now.addingTimeInterval(day)).saved, 0)
        XCTAssertEqual(try drafts.count(), 1)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "never a transaction")
    }

    func testADraftThatWasDiscardedDoesNotComeBack() throws {
        let (_, drafts) = try inbox()
        let center = WatchCaptureCenter(staging: WatchCaptureStaging(folder: folder()))
        let c = capture()
        XCTAssertEqual(center.staging.receive(c, now: now), .received)
        XCTAssertEqual(center.process(into: drafts, now: now).saved, 1)
        try drafts.discard(id: c.id)
        XCTAssertEqual(center.staging.receive(c, now: now.addingTimeInterval(6 * day)), .inInbox)
        XCTAssertEqual(center.process(into: drafts, now: now.addingTimeInterval(6 * day)).saved, 0)
        XCTAssertEqual(try drafts.count(), 0)
    }

    func testStoppedBetweenTheDraftAndTheListItIsStillOneDraft() throws {
        let (_, drafts) = try inbox()
        let staging = WatchCaptureStaging(folder: folder())
        let c = capture()
        XCTAssertEqual(staging.receive(c, now: now), .received)
        // The draft was saved, then TallySeam ended before the capture was marked as handled.
        _ = try drafts.saveNewDraft(WatchCaptureCenter.draft(from: c), id: c.id, source: .watch, now: now)
        let result = WatchCaptureCenter(staging: staging).process(into: drafts, now: now)
        XCTAssertEqual(result.receipts, [WatchReceipt(id: c.id, outcome: .inInbox)])
        XCTAssertEqual(try drafts.count(), 1)
        XCTAssertEqual(staging.waitingCount, 0)
    }

    func testStoppedBetweenTheListAndTheFileItIsStillOneDraft() throws {
        let (_, drafts) = try inbox()
        let folder = folder()
        let staging = WatchCaptureStaging(folder: folder)
        let c = capture()
        XCTAssertEqual(staging.receive(c, now: now), .received)
        let file = folder.appending(path: "\(c.id.uuidString).json")
        let data = try Data(contentsOf: file)
        XCTAssertEqual(WatchCaptureCenter(staging: staging).process(into: drafts, now: now).saved, 1)
        try drafts.discard(id: c.id)
        try data.write(to: file)
        let result = WatchCaptureCenter(staging: staging).process(into: drafts, now: now)
        XCTAssertEqual(result.saved, 0)
        XCTAssertEqual(result.receipts, [WatchReceipt(id: c.id, outcome: .inInbox)])
        XCTAssertEqual(try drafts.count(), 0)
        XCTAssertEqual(staging.waitingCount, 0)
    }

    // MARK: What is kept on the iPhone

    func testOnlyWholeCheckedFilesAreUsed() throws {
        let folder = folder()
        let staging = WatchCaptureStaging(folder: folder)
        let good = capture()
        XCTAssertEqual(staging.receive(good, now: now), .received)
        XCTAssertEqual(files(in: folder), ["\(good.id.uuidString).json"], "no half-written file is left")

        let misnamed = UUID(), broken = UUID(), large = UUID()
        try WatchLinkCoding.encode(capture()).write(to: folder.appending(path: "\(misnamed.uuidString).json"))
        try Data("broken".utf8).write(to: folder.appending(path: "\(broken.uuidString).json"))
        try Data(count: WatchCapture.maximumBytes + 1).write(to: folder.appending(path: "\(large.uuidString).json"))
        let part = folder.appending(path: "\(UUID().uuidString)-x.part")
        try Data("broken".utf8).write(to: part)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-3_600)], ofItemAtPath: part.path(percentEncoded: false))

        let pending = staging.pending(now: now)
        XCTAssertEqual(pending.captures, [good])
        XCTAssertEqual(Set(pending.dropped), [misnamed, broken, large])
        XCTAssertEqual(files(in: folder), ["\(good.id.uuidString).json"])
    }

    func testAFileThatCannotBeUsedIsToldToTheWatch() throws {
        let (_, drafts) = try inbox()
        let folder = folder()
        let c = capture()
        let staging = WatchCaptureStaging(folder: folder)
        XCTAssertEqual(staging.receive(c, now: now), .received)
        try Data("broken".utf8).write(to: folder.appending(path: "\(c.id.uuidString).json"))
        let result = WatchCaptureCenter(staging: staging).process(into: drafts, now: now)
        XCTAssertEqual(result.receipts, [WatchReceipt(id: c.id, outcome: .refused)])
        XCTAssertEqual(try drafts.count(), 0)
    }

    func testOnceOnTheIPhoneItWaitsAMonthForTallySeamToBeOpened() throws {
        let staging = WatchCaptureStaging(folder: folder())
        let c = capture()
        XCTAssertEqual(staging.receive(c, now: now), .received)
        XCTAssertEqual(staging.pending(now: now.addingTimeInterval(29 * day)).captures, [c])
        XCTAssertEqual(staging.pending(now: now.addingTimeInterval(31 * day)).dropped, [c.id])
        XCTAssertEqual(staging.waitingCount, 0)
    }

    func testWhenTheInboxIsFullTheCaptureWaits() throws {
        @MainActor final class Full: WatchCaptureDraftStore {
            func saveNewDraft(_ draft: TransactionDraft, id: UUID, source: InboxDraftSource, now: Date) throws -> InboxDraftRecord {
                throw InboxDraftError.limitReached
            }
        }
        let center = WatchCaptureCenter(staging: WatchCaptureStaging(folder: folder()))
        let c = capture()
        XCTAssertEqual(center.staging.receive(c, now: now), .received)
        let result = center.process(into: Full(), now: now)
        XCTAssertEqual(result, .init(saved: 0, failed: 1, receipts: []), "the watch isn't told that it's in the inbox")
        XCTAssertEqual(center.waitingCount, 1)
        let (_, drafts) = try inbox()
        XCTAssertEqual(center.process(into: drafts, now: now).saved, 1)
    }

    func testWhenTheFolderCannotBeUsedTheWatchKeepsItsCopy() throws {
        // A file where the folder should be: nothing can be written.
        let place = folder()
        try Data("x".utf8).write(to: place)
        var outbox = WatchOutbox()
        let c = capture()
        XCTAssertTrue(outbox.add(c, now: now))
        let outcome = WatchCaptureStaging(folder: place).receive(c, now: now)
        XCTAssertEqual(outcome, .full)
        outbox.apply(WatchReceipt(id: c.id, outcome: outcome), now: now)
        XCTAssertEqual(outbox[c.id]?.state, .waiting)
        XCTAssertEqual(outbox.toSend(underway: [], now: now), [c], "it's sent again")
    }

    func testTheListOfHandledCapturesStaysSmall() throws {
        let staging = WatchCaptureStaging(folder: folder())
        let first = UUID()
        try staging.finish(first, now: now)
        XCTAssertTrue(staging.wasHandled(first, now: now.addingTimeInterval(13 * day)))
        XCTAssertFalse(staging.wasHandled(first, now: now.addingTimeInterval(15 * day)))
        for i in 1...WatchCaptureStaging.maximumHandled { try staging.finish(UUID(), now: now.addingTimeInterval(Double(i))) }
        XCTAssertFalse(staging.wasHandled(first, now: now), "the oldest leaves first")
        let last = UUID()
        try staging.finish(last, now: now.addingTimeInterval(1_000))
        XCTAssertTrue(staging.wasHandled(last, now: now.addingTimeInterval(1_000)))
        let size = try Data(contentsOf: staging.folder.appending(path: "Handled.list")).count
        XCTAssertLessThanOrEqual(size, WatchCaptureStaging.maximumHandledBytes)
    }

    // MARK: Delete All Data

    func testDeleteAllDataRemovesWhatWaitsAndRefusesWhatWasNotedBefore() throws {
        let suite = "WatchDeliveryTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = WatchPreferences(defaults: defaults)
        prefs.setShowAmounts(true)
        prefs.setLastSent(now)
        let place = folder()
        let center = WatchCaptureCenter(staging: WatchCaptureStaging(folder: place))
        XCTAssertEqual(center.staging.receive(capture(), now: now), .received)
        try center.staging.finish(UUID(), now: now)

        prefs.eraseEverything(now: now)
        center.reset()
        XCTAssertFalse(FileManager.default.fileExists(atPath: place.path(percentEncoded: false)))
        XCTAssertFalse(prefs.showAmounts)
        XCTAssertNil(prefs.lastSent)
        XCTAssertEqual(prefs.eraseBefore, now)

        // One still on its way from a watch that hasn't heard of it.
        let late = capture()
        XCTAssertEqual(WatchCaptureCenter.receipt(for: try message(late), staging: center.staging, eraseBefore: prefs.eraseBefore, now: now)?.outcome, .refused)
        XCTAssertEqual(center.staging.waitingCount, 0)
        let after = capture(at: now.addingTimeInterval(5))
        XCTAssertEqual(WatchCaptureCenter.receipt(for: try message(after), staging: center.staging, eraseBefore: prefs.eraseBefore, now: now.addingTimeInterval(9))?.outcome, .received)

        // The watch learns of it with whatever it's sent next, also a new glance.
        let glance = TallyGlance.placeholder(now: now)
        for context in [WatchBridge.context(glance: nil, currencyCode: "USD", preferences: prefs), WatchBridge.context(glance: glance, currencyCode: "USD", preferences: prefs)] {
            var outbox = WatchOutbox()
            XCTAssertTrue(outbox.add(late, now: now))
            XCTAssertTrue(outbox.add(after, now: now))
            outbox.forget(before: try XCTUnwrap(WatchLinkCoding.eraseBefore(in: context)))
            XCTAssertEqual(outbox.items.map(\.id), [after.id])
        }
    }

    // MARK: What the watch is sent

    func testTheContextFollowsTheChoices() throws {
        let suite = "WatchDeliveryTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let prefs = WatchPreferences(defaults: defaults)
        let glance = TallyGlance.placeholder(now: now)
        let shared = WatchBridge.context(glance: glance, currencyCode: "EUR", preferences: prefs)
        XCTAssertNotNil(WatchLinkCoding.glance(from: shared))
        XCTAssertEqual(WatchLinkCoding.currency(in: shared), "EUR")
        XCTAssertNil(shared[WatchLinkKeys.erase])
        XCTAssertNil(WatchLinkCoding.eraseBefore(in: shared))
        prefs.setPaused(true)
        let paused = WatchBridge.context(glance: glance, currencyCode: "EUR", preferences: prefs)
        XCTAssertEqual(paused[WatchLinkKeys.erase] as? Bool, true)
        XCTAssertEqual(paused.count, 1, "nothing but the word to forget")
        XCTAssertNil(WatchLinkCoding.currency(in: [WatchLinkKeys.currency: "euro"]))
        XCTAssertNil(WatchLinkCoding.currency(in: [WatchLinkKeys.currency: 3]))
        XCTAssertNil(WatchLinkCoding.eraseBefore(in: [WatchLinkKeys.eraseBefore: Double.nan]))
    }

    func testReceiptsAreSmallAndChecked() throws {
        let many = (0..<60).map { _ in WatchReceipt(id: UUID(), outcome: .received) }
        let message = WatchLinkCoding.message(for: many)
        XCTAssertLessThanOrEqual((message[WatchLinkKeys.receipts] as? Data)?.count ?? .max, WatchReceipt.maximumBytes)
        XCTAssertEqual(WatchLinkCoding.receipts(from: message), Array(many.prefix(WatchReceipt.maximumPerMessage)))
        XCTAssertTrue(WatchLinkCoding.receipts(from: [:]).isEmpty)
        XCTAssertTrue(WatchLinkCoding.receipts(from: [WatchLinkKeys.receipts: Data("[1]".utf8)]).isEmpty)
        XCTAssertTrue(WatchLinkCoding.receipts(from: [WatchLinkKeys.receipts: Data(count: WatchReceipt.maximumBytes + 1)]).isEmpty)

        let staging = WatchCaptureStaging(folder: folder())
        XCTAssertNil(WatchCaptureCenter.receipt(for: [:], staging: staging, eraseBefore: nil, now: now))
        XCTAssertNil(WatchCaptureCenter.receipt(for: [WatchLinkKeys.capture: Data("{}".utf8)], staging: staging, eraseBefore: nil, now: now))
        let old = capture(at: now.addingTimeInterval(-8 * day))
        XCTAssertEqual(WatchCaptureCenter.receipt(for: try self.message(old), staging: staging, eraseBefore: nil, now: now),
                       WatchReceipt(id: old.id, outcome: .refused))
    }

    // MARK: The connection

    func testTheConnectionStatusSaysWhatIsMissing() {
        func status(_ supported: Bool = true, _ activated: Bool = true, _ paired: Bool = true, _ installed: Bool = true, paused: Bool = false) -> WatchConnectionStatus {
            .current(isSupported: supported, isActivated: activated, isPaired: paired, isAppInstalled: installed, isPaused: paused, lastSent: now)
        }
        XCTAssertEqual(status(false), .unsupported)
        XCTAssertEqual(status(true, false), .checking, "never 'no watch' before iOS has answered")
        XCTAssertEqual(status(true, true, false), .notPaired)
        XCTAssertEqual(status(true, true, true, false), .appNotInstalled)
        XCTAssertEqual(status(paused: true), .paused)
        XCTAssertEqual(status(), .connected(lastSent: now))
    }

    // MARK: The watch's outbox

    func testTheOutboxNeverSaysMoreThanIsKnown() {
        var o = WatchOutbox()
        let c = capture()
        XCTAssertTrue(o.add(c, now: now))
        XCTAssertFalse(o.add(c, now: now), "the same capture is kept once")
        XCTAssertEqual(o[c.id]?.state, .waiting)
        o.handedOver(c.id, succeeded: false, now: now)
        XCTAssertEqual(o[c.id]?.state, .waiting)
        XCTAssertEqual(o[c.id]?.lastTryFailed, true)
        XCTAssertEqual(o[c.id]?.offersRetry(now: now), true)
        XCTAssertEqual(o.toSend(underway: [], now: now), [c])
        XCTAssertTrue(o.toSend(underway: [c.id], now: now).isEmpty, "the system is still delivering it")

        o.handedOver(c.id, succeeded: true, now: now)
        XCTAssertEqual(o[c.id]?.state, .sent, "handed over isn't confirmed")
        XCTAssertEqual(o.unsettled.count, 1)
        XCTAssertEqual(o[c.id]?.offersRetry(now: now.addingTimeInterval(5)), false, "the answer takes a moment")
        XCTAssertEqual(o[c.id]?.offersRetry(now: now.addingTimeInterval(30)), true)
        XCTAssertTrue(o.toSend(underway: [], now: now.addingTimeInterval(60)).isEmpty, "the answer is still to come")
        XCTAssertEqual(o.toSend(underway: [], now: now.addingTimeInterval(60), retryingNow: true), [c])
        XCTAssertEqual(o.toSend(underway: [], now: now.addingTimeInterval(WatchOutbox.answerTime)), [c], "no answer: sent again")

        o.apply(WatchReceipt(id: c.id, outcome: .received), now: now)
        XCTAssertEqual(o[c.id]?.state, .received)
        XCTAssertFalse(o[c.id]!.capture.amountText.isEmpty)
        o.handedOver(c.id, succeeded: false, now: now)
        XCTAssertEqual(o[c.id]?.state, .received, "the queued copy failing later changes nothing")
        o.apply(WatchReceipt(id: c.id, outcome: .inInbox), now: now)
        o.apply(WatchReceipt(id: c.id, outcome: .received), now: now)
        XCTAssertEqual(o[c.id]?.state, .inInbox, "a late answer never takes it back")
        o.apply(WatchReceipt(id: UUID(), outcome: .refused), now: now)
        XCTAssertEqual(o.items.count, 1)
    }

    func testTheOutboxIsBoundedAndTidiesUp() {
        var o = WatchOutbox()
        for i in 0..<WatchOutbox.limit { XCTAssertTrue(o.add(capture(at: now.addingTimeInterval(Double(i) - 100)), now: now)) }
        XCTAssertFalse(o.add(capture(), now: now), "more would mean the iPhone was never reached")
        XCTAssertEqual(o.toSend(underway: [], now: now).map(\.createdAt), o.items.map(\.capture.createdAt).sorted(), "oldest first")
        let ids = o.items.map(\.id)
        o.apply(WatchReceipt(id: ids[0], outcome: .inInbox), now: now)
        o.apply(WatchReceipt(id: ids[1], outcome: .received), now: now)
        o.apply(WatchReceipt(id: ids[2], outcome: .refused), now: now)
        XCTAssertTrue(o.add(capture(), now: now), "settled ones don't count")

        o.tidy(now: now.addingTimeInterval(13 * 60 * 60))
        XCTAssertNil(o[ids[0]], "in the inbox: gone after half a day")
        XCTAssertNotNil(o[ids[1]])
        XCTAssertNotNil(o[ids[2]], "a refused one stays to be seen")
        o.tidy(now: now.addingTimeInterval(8 * day))
        XCTAssertNil(o[ids[2]])
        XCTAssertEqual(o[ids[3]]?.state, .refused, "waited too long to be sent")
        XCTAssertTrue(o.unsettled.isEmpty)
        XCTAssertEqual(o[ids[1]]?.state, .received, "the iPhone keeps it for longer")
        o.tidy(now: now.addingTimeInterval(40 * day))
        XCTAssertTrue(o.items.isEmpty)
    }

    func testTheOutboxSurvivesARestart() throws {
        let store = WatchOutboxStore(folder: folder())
        XCTAssertEqual(try store.read(), WatchOutbox())
        var o = WatchOutbox()
        let c = capture()
        XCTAssertTrue(o.add(c, now: now))
        o.handedOver(c.id, succeeded: true, now: now)
        try store.write(o)
        XCTAssertEqual(try WatchOutboxStore(folder: store.folder).read(), o)
        var full = WatchOutbox()
        for _ in 0..<WatchOutbox.limit { XCTAssertTrue(full.add(capture("1234567890123.999", note: String(repeating: "é", count: 60)), now: now)) }
        try store.write(full)
        XCTAssertEqual(try store.read().items.count, WatchOutbox.limit, "a full outbox fits")
        try Data("{}".utf8).write(to: store.folder.appending(path: WatchOutboxStore.fileName))
        XCTAssertEqual(try store.read(), WatchOutbox(), "a damaged file starts over")
        store.delete()
        XCTAssertTrue(files(in: store.folder).isEmpty)
    }

    func testOneThatWaitsOnTheIPhoneIsAskedAboutOnceADay() throws {
        let staging = WatchCaptureStaging(folder: folder())
        var o = WatchOutbox()
        let c = capture()
        XCTAssertTrue(o.add(c, now: now))
        o.apply(WatchReceipt(id: c.id, outcome: staging.receive(c, now: now)), now: now)
        XCTAssertTrue(o.toSend(underway: [], now: now.addingTimeInterval(3_600), retryingNow: true).isEmpty)
        // Eight days on it is too old to arrive, but it did arrive.
        let later = now.addingTimeInterval(8 * day)
        XCTAssertEqual(o.toSend(underway: [], now: later), [c])
        let receipt = try XCTUnwrap(WatchCaptureCenter.receipt(for: try message(c), staging: staging, eraseBefore: nil, now: later))
        XCTAssertEqual(receipt.outcome, .received)
        o.apply(receipt, now: later)
        o.tidy(now: later)
        XCTAssertEqual(o[c.id]?.state, .received)
        XCTAssertTrue(o.toSend(underway: [], now: later.addingTimeInterval(3_600)).isEmpty)
    }

    // MARK: What the watch says

    func testTheFirstScreenShowsOnlyWhatItMay() {
        var g = TallyGlance.placeholder(now: now)
        XCTAssertEqual(WatchHome.current(nil, today: "2027-01-15"), .empty)
        XCTAssertEqual(WatchHome.current(g, today: "2027-01-15"), .empty)
        g.day = "2027-01-15"
        g.inboxCount = 2
        XCTAssertEqual(WatchHome.current(g, today: "2027-01-15"), .today(g))
        XCTAssertEqual(WatchHome.current(g, today: "2027-01-16"), .outOfDate, "no figures from another day")
        g.upcoming = [TallyGlance.Day(day: "2027-01-16", allowance: nil, rings: [])]
        guard case .today(let next) = WatchHome.current(g, today: "2027-01-16") else { return XCTFail("the next day came with it") }
        XCTAssertEqual(next.day, "2027-01-16")
        XCTAssertEqual(next.inboxCount, 2)
        XCTAssertEqual(WatchHome.current(g, today: "2027-01-17"), .outOfDate)
        g.appLockOn = true
        XCTAssertEqual(WatchHome.current(g, today: "2027-01-15"), .actionsOnly)
        XCTAssertEqual(WatchHome.current(g, today: "2027-01-16"), .actionsOnly)
    }

    func testTheAllowanceIsSpokenWithoutAHiddenAmount() {
        var a = TallyGlance.Allowance(currencyCode: "USD", status: "onTrack", daysLeft: 12, leftTodayMinorUnits: 3_140, dailyAllowanceMinorUnits: 4_200)
        XCTAssertTrue(WatchAllowanceWords(a).amount?.contains("31.40") ?? false)
        XCTAssertTrue(WatchAllowanceWords(a).spoken.contains("left to spend today. 12 days left this month"))
        a.status = "overToday"
        a.leftTodayMinorUnits = -860
        XCTAssertTrue(WatchAllowanceWords(a).amount?.contains("8.60") ?? false)
        XCTAssertFalse(WatchAllowanceWords(a).amount?.contains("-") ?? true, "the words say which way it goes")
        a.status = "budgetUsedUp"
        XCTAssertNil(WatchAllowanceWords(a).amount)
        a.leftTodayMinorUnits = nil
        for status in ["onTrack", "overToday", "budgetUsedUp", "something newer"] {
            a.status = status
            let words = WatchAllowanceWords(a)
            XCTAssertNil(words.amount)
            XCTAssertFalse(words.spoken.contains("$"), words.spoken)
            XCTAssertEqual(words.spoken.filter(\.isNumber), "12", "only the days: \(words.spoken)")
        }
        a.daysLeft = 1
        XCTAssertEqual(WatchAllowanceWords(a).detail, "Last day of the month")
        for code in ["USD", "JPY", "KWD", "IQD", "EUR"] {
            XCTAssertEqual(CurrencyDecimals.count(for: code), CurrencyMath.exponent(for: code), code)
            XCTAssertEqual(WatchAllowanceWords.money(31_400, code), CurrencyMath.decimal(fromMinorUnits: 31_400, currencyCode: code).formatted(.currency(code: code)), code)
        }
    }

    func testAPaymentsNameFollowsThePrivacyChoices() {
        let c = capture()
        var g = TallyGlance.placeholder(now: now)
        XCTAssertEqual(WatchDeliveryWords.name(of: c, glance: nil), "Expense: Synthetic lunch", "no amount unless amounts are shown")
        XCTAssertEqual(WatchDeliveryWords.name(of: c, glance: g), "Expense: Synthetic lunch")
        g.amountsShown = true
        XCTAssertEqual(WatchDeliveryWords.name(of: c, glance: g), "Expense: 12.50 USD, Synthetic lunch")
        g.appLockOn = true
        XCTAssertEqual(WatchDeliveryWords.name(of: c, glance: g), "Expense")
        XCTAssertEqual(WatchDeliveryWords.name(of: WatchCapture(createdAt: now, isIncome: true, amountText: "5", currencyCode: "USD", note: ""), glance: nil), "Income")
    }

    func testEveryStateHasItsOwnTruthfulWords() {
        var o = WatchOutbox()
        let c = capture()
        XCTAssertTrue(o.add(c, now: now))
        var titles: [String] = []
        func note() { titles.append(WatchDeliveryWords(o[c.id]!).title) }
        note()
        XCTAssertEqual(WatchDeliveryWords.summary(o), "1 not on your iPhone yet")
        o.handedOver(c.id, succeeded: false, now: now); note()
        o.handedOver(c.id, succeeded: true, now: now); note()
        XCTAssertEqual(WatchDeliveryWords.summary(o), "1 not on your iPhone yet", "sent isn't delivered")
        o.apply(WatchReceipt(id: c.id, outcome: .received), now: now); note()
        XCTAssertNil(WatchDeliveryWords.summary(o))
        o.apply(WatchReceipt(id: c.id, outcome: .inInbox), now: now); note()
        XCTAssertEqual(titles, ["Waiting for your iPhone", "Not sent yet", "Sent", "On your iPhone", "In your Financial Inbox"])
        let old = capture()
        XCTAssertTrue(o.add(old, now: now))
        o.apply(WatchReceipt(id: old.id, outcome: .refused), now: now)
        XCTAssertEqual(WatchDeliveryWords(o[old.id]!).title, "Couldn't be sent")
        XCTAssertEqual(WatchDeliveryWords.summary(o), "1 couldn't be sent")
    }

    func testTheKeypadFollowsTheCurrency() {
        var yen = WatchAmountEntry(fractionDigits: 0)
        for k in "15.00" { yen.type(k) }
        XCTAssertEqual(yen.text, "1500", "no point where the currency has no decimals")
        var dollars = WatchAmountEntry(fractionDigits: 2)
        for k in "12.509" { dollars.type(k) }
        XCTAssertEqual(dollars.amountText, "12.50")
    }
}
