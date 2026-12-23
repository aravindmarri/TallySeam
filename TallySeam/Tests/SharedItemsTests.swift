import CoreGraphics
import Foundation
import SwiftData
import XCTest
@testable import TallySeam

private struct SharedQuietScheduler: NotificationScheduling {
    func authorization() async -> ReminderAuthorization { .notDetermined }
    func requestAuthorization() async -> Bool { false }
    func pendingIdentifiers() async -> [String] { [] }
    func removePending(_ identifiers: [String]) async {}
    func deliveredIdentifiers() async -> [String] { [] }
    func removeDelivered(_ identifiers: [String]) async {}
    func add(_ reminder: PlannedReminder, calendar: Calendar) async throws {}
}

private struct SharedFakeRecognizer: ScreenshotTextRecognizing {
    func recognizeFragments(in image: CGImage) async throws -> [OCRFragment] { throw ReceiptOCRError.noTextFound }
}

/// "Share > TallySeam" inside the app, on the real store with synthetic files: each file opens in the import that was there
/// before, leaves the hand-over only when it is safe or removed, and closing TallySeam in between neither loses nor doubles it.
@MainActor
final class SharedItemsTests: XCTestCase {
    private var fixtures: [ShareFixture] = []
    private var folders: [URL] = []
    private var suites: [String] = []

    override func tearDown() {
        for f in fixtures { f.remove() }
        for url in folders { try? FileManager.default.removeItem(at: url) }
        for name in suites { UserDefaults().removePersistentDomain(forName: name) }
        fixtures = []
        folders = []
        suites = []
        super.tearDown()
    }

    private func makeFixture() throws -> ShareFixture {
        let f = try ShareFixture()
        fixtures.append(f)
        return f
    }

    private func defaults() throws -> UserDefaults {
        let name = "shared-items-\(UUID().uuidString)"
        suites.append(name)
        return try XCTUnwrap(UserDefaults(suiteName: name))
    }

    /// `persistence`: the same store again, as after closing and opening TallySeam.
    private func makeApp(_ f: ShareFixture, persistence: PersistenceService? = nil) throws -> AppContainer {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("SharedReceipts-\(UUID().uuidString)", isDirectory: true)
        folders.append(folder)
        let store = try persistence ?? PersistenceService(inMemory: true)
        if persistence == nil { try store.seedDefaultsIfNeeded() }
        return AppContainer(persistence: store, receiptStorage: ReceiptStorageService(rootURL: folder), onboardingStore: OnboardingStore(defaults: try defaults()),
                            notificationScheduler: SharedQuietScheduler(), reminderDefaults: try defaults(),
                            inboxDismissals: FinancialInboxDismissals(defaults: try defaults()), catchUpPreferences: CatchUpPreferences(defaults: try defaults()),
                            achievementPreferences: TallyAchievementPreferences(defaults: try defaults()), screenshotRecognizer: SharedFakeRecognizer(),
                            paymentCaptures: PaymentCaptureCenter(), shareHandover: f.store)
    }

    private func inbox(_ app: AppContainer, now: Date) throws -> FinancialInboxSnapshot {
        FinancialInboxService.snapshot(try FinancialInboxLoader.input(
            context: app.persistence.context, documents: app.importCenter.documents, readingMessage: nil, dismissed: [], statementRepository: app.statements,
            now: now, calendar: app.finance.calendar, screenshots: app.screenshots.items, shared: app.sharedItems.waiting))
    }

    private func transactions(_ app: AppContainer) throws -> Int { try app.persistence.context.fetchCount(FetchDescriptor<MoneyTransaction>()) }

    private func isOnDisk(_ id: UUID, _ f: ShareFixture) -> Bool { f.onDisk.contains { $0.hasPrefix(id.uuidString) } }

    private static let statement = Data(["Northwind Everyday Checking", "Account number ending in 5678", "Statement period 11/01/2026 - 11/30/2026",
                                         "Beginning balance $1,000.00", "Ending balance $3,409.51", "Transaction history", "Deposits",
                                         "11/02 EXAMPLE PAYROLL DIRECT DEP 2,500.00", "Withdrawals", "11/05 FRESH MART 85.49", "11/30 MONTHLY SERVICE FEE 5.00"]
        .joined(separator: "\n").utf8)

    // MARK: Following the folder

    func testWaitingFilesAppearOnceAndAreRemembered() throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        XCTAssertTrue(app.sharedItems.items.isEmpty)
        let file = try f.share("IMG_0142.png", ShareFixture.png())
        app.refreshSharedItems(now: f.now)
        XCTAssertEqual(app.sharedItems.unseen.map(\.id), [file.id])
        let version = app.sharedItems.version
        app.refreshSharedItems(now: f.now)
        XCTAssertEqual(app.sharedItems.version, version, "nothing changed, so nothing is redrawn")

        app.sharedItems.markShown(now: f.now)
        XCTAssertTrue(app.sharedItems.unseen.isEmpty)
        XCTAssertEqual(app.sharedItems.waiting.count, 1, "seen isn't handled")
        let again = try makeApp(f, persistence: app.persistence)
        again.refreshSharedItems(now: f.now)
        XCTAssertTrue(again.sharedItems.unseen.isEmpty, "the sheet doesn't open by itself for it at every start")
        XCTAssertEqual(again.sharedItems.waiting.map(\.id), [file.id])
        XCTAssertEqual(try transactions(again), 0)
    }

    func testTheKindCanBeChangedAndIsKept() throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let image = try f.share("IMG_0142.png", ShareFixture.png(), as: .undecided)
        let csv = try f.share("a.csv", ShareFixture.csv)
        app.refreshSharedItems(now: f.now)
        app.sharedItems.choose(.receipt, for: image.id)
        app.sharedItems.choose(.receipt, for: csv.id)
        XCTAssertEqual(app.sharedItems.item(image.id)?.file.kind, .receipt)
        XCTAssertEqual(app.sharedItems.item(csv.id)?.file.kind, .statement, "a CSV file can't be a receipt")
        XCTAssertEqual(f.store.pending(now: f.now).first { $0.id == image.id }?.kind, .receipt)
    }

    func testExpiredFilesLeaveAndLaunchCleansUp() throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        try f.share("a.csv", ShareFixture.csv)
        app.refreshSharedItems(now: f.now)
        XCTAssertEqual(app.sharedItems.items.count, 1)
        app.sharedItems.cleanUp(now: f.now.addingTimeInterval(ShareLimits.maximumAge))
        app.refreshSharedItems(now: f.now.addingTimeInterval(ShareLimits.maximumAge))
        XCTAssertTrue(app.sharedItems.items.isEmpty)
        XCTAssertEqual(f.onDisk, [])
    }

    func testWithoutTheAppGroupNothingHappens() async throws {
        let app = AppContainer.preview()
        app.refreshSharedItems()
        app.sharedItems.cleanUp(now: .now)
        app.sharedItems.erase()
        XCTAssertTrue(app.sharedItems.items.isEmpty)
        XCTAssertEqual(app.openSharedScreenshots([UUID()], currency: "USD"), 0)
        let opened = await app.openSharedDocument(UUID(), currency: "USD")
        XCTAssertNil(opened)
    }

    // MARK: Receipts

    /// The receipt import saves a pending receipt before the file leaves, with the same id.
    func testAReceiptLeavesOnceItIsStoredAndIsNeverStoredTwice() async throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let file = try f.share("Receipt.jpg", ShareFixture.jpeg())
        app.refreshSharedItems(now: f.now)
        let data = await app.sharedItems.open(file.id)
        XCTAssertEqual(data, ShareFixture.jpeg())
        XCTAssertEqual(app.sharedItems.item(file.id)?.isOpening, false)
        XCTAssertTrue(isOnDisk(file.id, f), "still handed over while it is being read")

        let receipt = ReceiptImport(jpegData: Data("jpeg".utf8), fingerprint: nil, recognizedText: "FRESH MART", parsed: nil)
        let stored = try app.receipts.savePending(receipt, id: file.id)
        XCTAssertEqual(stored, file.id)
        // TallySeam is closed right here, before the file left the hand-over.
        let again = try makeApp(f, persistence: app.persistence)
        again.refreshSharedItems(now: f.now)
        XCTAssertTrue(again.sharedItems.items.isEmpty, "it is in the Financial Inbox as a receipt already")
        XCTAssertFalse(isOnDisk(file.id, f))
        XCTAssertEqual(try again.receipts.savePending(receipt, id: file.id), file.id)
        XCTAssertEqual(try again.persistence.context.fetchCount(FetchDescriptor<Receipt>()), 1)
        XCTAssertEqual(try transactions(again), 0, "nothing is recorded by sharing")
    }

    // MARK: Screenshots

    func testScreenshotsStayHandedOverUntilTheyAreDecided() async throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let recorded = try f.share("1.png", ShareFixture.png("one"), at: f.now)
        let removed = try f.share("2.png", ShareFixture.png("two"), at: f.now.addingTimeInterval(1))
        let open = try f.share("3.png", ShareFixture.png("three"), at: f.now.addingTimeInterval(2))
        let receipt = try f.share("4.jpg", ShareFixture.jpeg(), at: f.now.addingTimeInterval(3))
        let now = f.now.addingTimeInterval(10)
        app.refreshSharedItems(now: now)
        XCTAssertEqual(app.openSharedScreenshots([recorded.id, removed.id, open.id, receipt.id], currency: "USD", now: now), 3, "only the screenshots")
        XCTAssertEqual(app.openSharedScreenshots([open.id], currency: "USD", now: now), 0, "not a second time")
        XCTAssertEqual(app.screenshots.items.count, 3)
        XCTAssertEqual(app.sharedItems.waiting.map(\.id), [receipt.id], "the others show in the screenshot list")

        app.refreshSharedItems(now: now)
        for file in [recorded, removed, open] { XCTAssertTrue(isOnDisk(file.id, f), "the screenshot list is in memory only") }

        app.screenshots.markRecorded(app.screenshots.items[0].id, transactionId: UUID())
        app.screenshots.remove(app.screenshots.items[1].id)
        app.refreshSharedItems(now: now)
        XCTAssertFalse(isOnDisk(recorded.id, f))
        XCTAssertFalse(isOnDisk(removed.id, f))
        XCTAssertTrue(isOnDisk(open.id, f))

        // Closed in the middle: the open one simply waits again.
        let again = try makeApp(f, persistence: app.persistence)
        again.refreshSharedItems(now: now)
        XCTAssertEqual(again.sharedItems.waiting.map(\.id), [open.id, receipt.id])
        XCTAssertTrue(again.screenshots.items.isEmpty)
    }

    func testTheScreenshotListGetsTheExactFile() async throws {
        let f = try makeFixture()
        let file = try f.share("1.png", ShareFixture.png("one"))
        let source = SharedScreenshotSource(store: f.store, file: file)
        let data = await source.loadData()
        XCTAssertEqual(data, ShareFixture.png("one"))
        f.store.remove(file.id)
        let gone = await source.loadData()
        XCTAssertNil(gone)
    }

    // MARK: Statements and CSV files

    func testAStatementOpensInTheStatementImportAndLeavesOnceSaved() async throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let method = PaymentMethod(name: "Northwind Checking", type: .debitCard, lastFourDigits: "5678")
        app.persistence.context.insert(method)
        try app.persistence.context.save()
        let file = try f.share("November.txt", Self.statement, at: .now)
        app.refreshSharedItems()
        let opened = await app.openSharedDocument(file.id, currency: "USD")
        let id = try XCTUnwrap(opened)
        XCTAssertEqual(app.openedDocument(for: file.id), id)
        let document = try XCTUnwrap(app.importCenter.documents.first { $0.id == id })
        XCTAssertEqual(document.fingerprint, file.sha256)
        XCTAssertEqual(document.filename, "November.txt")
        guard case .statement(let preview) = document.content else { return XCTFail("read as a statement") }
        XCTAssertEqual(preview.parse.lines.count, 3)
        app.refreshSharedItems()
        XCTAssertTrue(isOnDisk(file.id, f), "not saved yet")
        XCTAssertEqual(try inbox(app, now: .now).items.filter { $0.source == .sharedFile || $0.source == .importedFile }.count, 1, "shown once")

        _ = try app.statements.saveStatement(preview, filename: document.filename, fingerprint: document.fingerprint, paymentMethodId: method.id,
                                             config: ReconciliationConfig(), now: .now)
        app.refreshSharedItems()
        XCTAssertFalse(isOnDisk(file.id, f))
        XCTAssertTrue(app.sharedItems.items.isEmpty)
        XCTAssertEqual(try transactions(app), 0)
    }

    /// Shared again after it was saved: the statement import says so, as for a picked file, and the person removes it.
    func testAStatementSavedBeforeIsShownAsKnownNotSwallowed() async throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let method = PaymentMethod(name: "Northwind Checking", type: .debitCard)
        app.persistence.context.insert(method)
        try app.persistence.context.save()
        let preview = StatementImportService.preview(text: DocumentText(pages: [DocumentPage(index: 0, lines: String(decoding: Self.statement, as: UTF8.self).components(separatedBy: "\n"), source: .plainText)]),
                                                     format: .text, defaultCurrency: "USD", calendar: .current)
        _ = try app.statements.saveStatement(preview, filename: "November.txt", fingerprint: DocumentFingerprint.sha256(Self.statement), paymentMethodId: method.id,
                                             config: ReconciliationConfig(), now: f.now.addingTimeInterval(-3_600))
        let file = try f.share("November.txt", Self.statement)
        app.refreshSharedItems(now: f.now)
        XCTAssertEqual(app.sharedItems.waiting.map(\.id), [file.id])
        let opened = await app.openSharedDocument(file.id, currency: "USD")
        XCTAssertNotNil(opened)
        XCTAssertNotNil(try app.statements.duplicate(fingerprint: file.sha256), "what the statement screen warns with")
    }

    func testACSVFileLeavesWhenItsRowsWereAddedOrItIsRemoved() async throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let file = try f.share("Export.csv", ShareFixture.csv)
        app.refreshSharedItems(now: f.now)
        let opened = await app.openSharedDocument(file.id, currency: "USD")
        let id = try XCTUnwrap(opened)
        guard case .csv(let table) = app.importCenter.documents.first(where: { $0.id == id })?.content else { return XCTFail("read as CSV") }
        XCTAssertEqual(table.rows.count, 3)
        app.refreshSharedItems(now: f.now)
        XCTAssertTrue(isOnDisk(file.id, f))
        // What the CSV import does once the rows are in.
        app.importCenter.remove(id)
        app.refreshSharedItems(now: f.now)
        XCTAssertFalse(isOnDisk(file.id, f))
    }

    func testTheSameFilePickedByHandIsNotListedTwice() async throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let picked = try f.file("Export.csv", ShareFixture.csv)
        await app.importCenter.importFiles([picked], service: StatementImportService(recognizer: app.textRecognizer), currency: "USD")
        let file = try f.share("Export copy.csv", ShareFixture.csv)
        app.refreshSharedItems(now: f.now)
        let opened = await app.openSharedDocument(file.id, currency: "USD")
        XCTAssertEqual(opened, app.importCenter.documents.first?.id)
        XCTAssertEqual(app.importCenter.documents.count, 1)
    }

    func testAFileThatCantBeReadSaysSoAndWaits() async throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let broken = try f.share("Broken.pdf", Data("%PDF-1.7 nothing that can be opened".utf8))
        let changed = try f.share("Export.csv", ShareFixture.csv)
        try Data(repeating: 0x41, count: ShareFixture.csv.count).write(to: f.store.location(of: changed))
        app.refreshSharedItems(now: f.now)
        for file in [broken, changed] {
            let opened = await app.openSharedDocument(file.id, currency: "USD")
            XCTAssertNil(opened)
            let item = try XCTUnwrap(app.sharedItems.item(file.id))
            XCTAssertFalse(try XCTUnwrap(item.problem).isEmpty)
            XCTAssertTrue(item.isWaiting)
            XCTAssertFalse(item.isOpening)
        }
        XCTAssertTrue(app.importCenter.documents.isEmpty, "not listed as an imported file")
        XCTAssertFalse(app.importCenter.isReading)
        let failed = try inbox(app, now: f.now).items.filter { $0.status == .processingFailed }
        XCTAssertEqual(failed.count, 2, "the inbox says it too")
        app.sharedItems.remove(broken.id)
        app.refreshSharedItems(now: f.now)
        XCTAssertEqual(app.sharedItems.items.map(\.id), [changed.id])
    }

    #if canImport(PDFKit) && canImport(Darwin)
    /// A protected PDF waits for its password in the existing screen, and stays handed over until the statement is saved.
    func testAProtectedPDFAsksForItsPassword() async throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let file = try f.share("Protected.pdf", StatementFixtures.searchablePDF(pages: [StatementFixtures.bankLines], password: "synthetic"))
        app.refreshSharedItems(now: f.now)
        let opened = await app.openSharedDocument(file.id, currency: "USD")
        let id = try XCTUnwrap(opened)
        guard case .needsPassword = app.importCenter.documents.first?.content else { return XCTFail("asks for the password") }
        let service = StatementImportService(recognizer: app.textRecognizer)
        let wrong = await app.importCenter.unlock(id, password: "wrong", service: service, currency: "USD")
        XCTAssertFalse(wrong)
        app.refreshSharedItems(now: f.now)
        XCTAssertTrue(isOnDisk(file.id, f))
        let right = await app.importCenter.unlock(id, password: "synthetic", service: service, currency: "USD")
        XCTAssertTrue(right)
        app.refreshSharedItems(now: f.now)
        XCTAssertTrue(isOnDisk(file.id, f), "opened is not saved")
        XCTAssertNotNil(app.openedDocument(for: file.id), "found again although unlocking made a new document")
    }
    #endif

    // MARK: Financial Inbox and Catch-Up

    func testWaitingFilesAreInTheInboxAndCatchUp() throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        let receipt = try f.share("Receipt.jpg", ShareFixture.jpeg())
        let unsorted = try f.share("IMG_0142.png", ShareFixture.png(), as: .undecided)
        let screenshot = try f.share("IMG_0143.png", ShareFixture.png("b"))
        let csv = try f.share("Export.csv", ShareFixture.csv)
        app.refreshSharedItems(now: f.now)
        let snapshot = try inbox(app, now: f.now)
        XCTAssertEqual(snapshot.summary.actionable, 4)
        XCTAssertFalse(snapshot.summary.isCaughtUp)
        func item(_ file: SharedFile) throws -> FinancialInboxItem { try XCTUnwrap(snapshot.item(id: "shared:\(file.id.uuidString)")) }
        XCTAssertEqual(try item(receipt).status, .readyForReview)
        XCTAssertEqual(try item(unsorted).status, .needsConfirmation)
        XCTAssertEqual(try item(csv).reference, .sharedFile(csv.id))
        XCTAssertFalse(try item(csv).isSessionOnly, "it is still there after closing TallySeam")
        XCTAssertNil(try item(csv).transactionDay, "nothing was read, so no day is claimed")
        for (filter, file) in [(FinancialInboxService.Filter.receipts, receipt), (.screenshots, screenshot), (.statements, csv), (.needsAttention, unsorted)] {
            XCTAssertEqual(snapshot.items.filter(filter.includes).map(\.reference), [.sharedFile(file.id)], filter.title)
        }
        XCTAssertTrue(FinancialInboxBatch.isEligible(try item(csv), for: .removeSharedFiles))
        XCTAssertFalse(FinancialInboxBatch.isEligible(try item(csv), for: .removeFiles))

        let counts = CatchUpInboxCounts(snapshot)
        XCTAssertEqual(counts.sharedFiles, 4)
        XCTAssertEqual(counts.total, 4)
        XCTAssertEqual(counts.itemsOtherThanStatements, 4)
    }

    func testSharingIsOfferedWithTruthfulWords() {
        XCTAssertTrue(FinancialInboxCaptureMethod.shareSheet.isAvailable)
        XCTAssertEqual(FinancialInboxCaptureMethod.shareSheet.title, "Share from Photos or Files")
    }

    // MARK: Erasing

    func testDeleteAllDataForgetsSharedFiles() throws {
        let f = try makeFixture()
        let app = try makeApp(f)
        try f.share("a.csv", ShareFixture.csv)
        app.refreshSharedItems(now: f.now)
        // The step Settings > Backup & Data runs with the others.
        app.sharedItems.erase()
        XCTAssertTrue(app.sharedItems.items.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.store.folder.path))
        app.refreshSharedItems(now: f.now)
        XCTAssertTrue(app.sharedItems.items.isEmpty)
    }

    #if DEBUG
    // MARK: The states behind the screenshots

    func testEveryDemoStateHasItsFiles() async throws {
        let now = Date.now
        let expected: [DemoShare: [SharedFileKind]] = [
            .several: [.receipt, .screenshot, .statement, .undecided], .seen: [.receipt, .screenshot, .statement, .undecided], .receipt: [.receipt],
            .screenshot: [.screenshot], .statement: [.statement], .csv: [.statement], .protected: [.statement], .damaged: [.statement],
        ]
        XCTAssertEqual(Set(expected.keys), Set(DemoShare.allCases))
        for state in DemoShare.allCases {
            let app = try ScreenshotDemo.makeContainer(now: now, engagement: nil, share: state)
            app.refreshSharedItems(now: now)
            XCTAssertEqual(app.sharedItems.items.map(\.file.kind), expected[state], "\(state)")
            XCTAssertEqual(app.sharedItems.unseen.isEmpty, state == .seen, "\(state)")
            if state == .csv {
                let opened = await app.openSharedDocument(try XCTUnwrap(app.sharedItems.items.first).id, currency: "USD")
                XCTAssertNotNil(opened)
            }
            app.sharedItems.erase()
        }
        let plain = try ScreenshotDemo.makeContainer(now: now, engagement: nil, share: nil)
        plain.refreshSharedItems(now: now)
        XCTAssertTrue(plain.sharedItems.items.isEmpty, "other pictures aren't interrupted")
    }
    #endif
}
