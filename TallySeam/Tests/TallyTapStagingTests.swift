import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Tally Tap background capture (Option A of the Phase 10 proposal, built in Momentum Phase 19): the action's
/// write-only staging files, their checks when read inside the app lock, adoption into the queue, one draft per
/// capture even after a crash, and removal. Synthetic data only. File protection classes can't be observed in the
/// simulator; device behaviour while locked is on the device checklist.
@MainActor
final class TallyTapStagingTests: XCTestCase {
    private var folders: [URL] = []
    private var suites: [String] = []
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    override func tearDown() async throws {
        for f in folders { try? FileManager.default.removeItem(at: f) }
        folders = []
        for name in suites { UserDefaults(suiteName: name)?.removePersistentDomain(forName: name) }
        suites = []
    }

    private func staging() -> TallyTapStaging {
        let folder = FileManager.default.temporaryDirectory.appending(path: "TallyTapStaging-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        return TallyTapStaging(folder: folder)
    }

    private func settings() -> TallyTapSettings {
        let name = "TallyTapStagingTests-\(UUID().uuidString)"
        suites.append(name)
        let s = TallyTapSettings(defaults: UserDefaults(suiteName: name)!)
        s.setEnabled(true)
        return s
    }

    private var coffee: PaymentCaptureInput { PaymentCaptureInput(amountText: "$5.49", merchant: "Synthetic Coffee", cardLabel: "Synthetic Visa") }

    private func files(_ s: TallyTapStaging) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: s.folder, includingPropertiesForKeys: nil)) ?? []).filter { $0.pathExtension == "json" }
    }

    private func env() -> PaymentCaptureEnvironment {
        PaymentCaptureEnvironment(defaultCurrency: "USD", methods: [], mappings: [], categories: [], categorySuggestion: { _, _ in nil })
    }

    // MARK: Staging

    func testTheActionWritesOneFileOfWhatItWasSent() throws {
        let s = staging()
        let id = UUID()
        try s.stage(coffee, id: id, capturedAt: now)
        XCTAssertEqual(files(s).map { $0.lastPathComponent }, ["\(id.uuidString).json"])
        XCTAssertThrowsError(try s.stage(coffee, id: id, capturedAt: now), "an existing file is never overwritten")
        let pending = s.pending(now: now.addingTimeInterval(60))
        XCTAssertEqual(pending.count, 1)
        XCTAssertEqual(pending.first?.id, id)
        XCTAssertEqual(pending.first?.input, coffee)
        let values = try s.folder.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
    }

    func testStagingIsBoundedAndFieldsAreClipped() throws {
        let s = staging()
        for _ in 0..<TallyTapStaging.maximumFiles { try s.stage(coffee, id: UUID(), capturedAt: now) }
        XCTAssertThrowsError(try s.stage(coffee, id: UUID(), capturedAt: now)) { XCTAssertEqual($0 as? TallyTapStagingError, .full) }
        let other = staging()
        try other.stage(PaymentCaptureInput(amountText: "5", merchant: String(repeating: "m", count: 5_000)), id: UUID(), capturedAt: now)
        XCTAssertEqual(other.pending(now: now).first?.merchant?.count, TallyTapStaging.maximumFieldLength)
    }

    func testUntrustedFilesAreDeletedUnused() throws {
        let s = staging()
        let good = UUID()
        try s.stage(coffee, id: good, capturedAt: now)
        try s.stage(coffee, id: UUID(), capturedAt: now.addingTimeInterval(-8 * 24 * 60 * 60))   // too old
        try s.stage(coffee, id: UUID(), capturedAt: now.addingTimeInterval(10 * 60))             // dated ahead
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        var misnamed = StagedPaymentCapture(id: UUID(), capturedAt: now, amountText: "1")
        try encoder.encode(misnamed).write(to: s.folder.appending(path: "\(UUID().uuidString).json"))
        misnamed.version = 2
        try encoder.encode(misnamed).write(to: s.folder.appending(path: "\(misnamed.id.uuidString).json"))
        try Data("not json".utf8).write(to: s.folder.appending(path: "\(UUID().uuidString).json"))
        try Data(count: TallyTapStaging.maximumFileBytes + 1).write(to: s.folder.appending(path: "\(UUID().uuidString).json"))
        XCTAssertEqual(s.pending(now: now).map(\.id), [good])
        XCTAssertEqual(files(s).count, 1, "everything else was deleted")
    }

    // MARK: Adoption and saving

    func testStagedCapturesSurviveARestartAndBecomeOneDraftEach() throws {
        let s = staging()
        let p = try PersistenceService(inMemory: true)
        let drafts = InboxDraftRepository(context: p.context)

        // The action ran, then TallySeam was closed before it was unlocked: the in-memory queue is gone.
        let before = PaymentCaptureCenter(staging: s)
        let id = UUID()
        XCTAssertEqual(before.receive(coffee, settings: settings(), now: now, id: id), .queued)
        try s.stage(coffee, id: id, capturedAt: now)

        // A new launch, unlocked.
        let after = PaymentCaptureCenter(staging: s)
        XCTAssertTrue(after.waiting.isEmpty)
        let staged = s.pending(now: now.addingTimeInterval(3_600))
        XCTAssertTrue(after.adopt(staged).isEmpty)
        XCTAssertEqual(after.waiting.map(\.id), [id])
        let result = after.processWaiting(in: env(), drafts: drafts)
        XCTAssertEqual(result.saved, [id], "the capture's id is the draft's id")
        let draft = try XCTUnwrap(try drafts.draft(id: id))
        XCTAssertEqual(draft.source, .shortcutsPayment)
        XCTAssertEqual(draft.amountMinorUnits, 549)
        XCTAssertEqual(try p.context.fetchCount(FetchDescriptor<MoneyTransaction>()), 0, "never recorded without the user")

        // TallySeam ended before the file was deleted: the next launch makes no second draft.
        let third = PaymentCaptureCenter(staging: s)
        XCTAssertTrue(third.adopt(s.pending(now: now.addingTimeInterval(7_200))).isEmpty)
        _ = third.processWaiting(in: env(), drafts: drafts)
        XCTAssertEqual(try drafts.count(), 1)
    }

    func testAdoptionSkipsWhatsAlreadyQueuedSavedOrInvalid() throws {
        let s = staging()
        let center = PaymentCaptureCenter(staging: s)
        let queued = UUID()
        XCTAssertEqual(center.receive(coffee, settings: settings(), now: now, id: queued), .queued)
        let invalid = StagedPaymentCapture(id: UUID(), capturedAt: now, amountText: nil, merchant: nil)
        let fine = StagedPaymentCapture(id: UUID(), capturedAt: now, amountText: "2.50", merchant: "Synthetic Bakery")
        let done = center.adopt([StagedPaymentCapture(id: queued, capturedAt: now, amountText: "5.49", merchant: "Synthetic Coffee"), invalid, fine])
        XCTAssertEqual(done, [invalid.id], "an invalid staged capture is dropped; one already waiting is left alone")
        XCTAssertEqual(Set(center.waiting.map(\.id)), [queued, fine.id])
    }

    func testRemovingAndResetting() throws {
        let s = staging()
        let center = PaymentCaptureCenter(staging: s)
        let id = UUID()
        XCTAssertEqual(center.receive(coffee, settings: settings(), now: now, id: id), .queued)
        try s.stage(coffee, id: id, capturedAt: now)
        try s.stage(coffee, id: UUID(), capturedAt: now)
        center.removeWaiting(id)
        XCTAssertEqual(files(s).count, 1, "the user removed it: its file goes too")
        center.reset()
        XCTAssertTrue(files(s).isEmpty, "Delete All removes every staged capture")
    }

    func testTheRepositoryNeverMakesASecondDraftForOneId() throws {
        let p = try PersistenceService(inMemory: true)
        let drafts = InboxDraftRepository(context: p.context)
        var d = TransactionDraft(currencyCode: "USD", date: now)
        d.amountText = "5.49"
        d.title = "Synthetic Coffee"
        let id = UUID()
        let first = try drafts.saveNewDraft(d, id: id, source: .shortcutsPayment, now: now)
        d.amountText = "9.99"
        let second = try drafts.saveNewDraft(d, id: id, source: .shortcutsPayment, now: now)
        XCTAssertEqual(first, second)
        XCTAssertEqual(try drafts.count(), 1)
        XCTAssertEqual(try drafts.draft(id: id)?.amountMinorUnits, 549)
    }
}
