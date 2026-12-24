import Foundation
import XCTest
@testable import TallySeam

/// Secure Family Sharing (Momentum Phase 18): what a snapshot holds and never holds, sealing and opening with the
/// backup cryptography under its own format, refusing tampered or foreign files, passphrases, and keeping received
/// snapshots. Synthetic data only. Low iterations keep the tests quick; the app uses the backup default.
final class FamilySharingTests: XCTestCase {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private let fast = 100_000
    private var folders: [URL] = []

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        folders = []
        super.tearDown()
    }

    private func at(_ month: Int, _ day: Int, _ hour: Int = 12, year: Int = 2027) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private var now: Date { at(3, 10, 15) }
    private let groceries = UUID()
    private let travel = UUID()

    private func record(_ amount: Int64, _ date: Date, _ type: TransactionType = .expense, category: UUID? = nil, currency: String = "USD",
                        refund: Bool = false) -> TransactionRecord {
        TransactionRecord(transactionDate: date, amountMinorUnits: amount, currencyCode: currency, merchant: "Synthetic Secret Shop",
                          title: "Synthetic private title", notes: "Synthetic private note", transactionType: type, categoryId: category,
                          isRefund: refund)
    }

    private func input() -> FamilyShareInput {
        let goal = SavingsGoalRecord(title: "Synthetic trip", targetMinorUnits: 100_000, currencyCode: "USD", targetDate: nil, symbol: "airplane",
                                     createdAt: at(1, 1))
        let archived = SavingsGoalRecord(title: "Old", targetMinorUnits: 5_000, currencyCode: "USD", targetDate: nil, symbol: "airplane",
                                         createdAt: at(1, 1), archivedAt: at(2, 1))
        let contributions = [GoalContributionRecord(goalId: goal.id, amountMinorUnits: 25_000, date: at(2, 1), note: "", createdAt: at(2, 1))]
        return FamilyShareInput(
            records: [record(10_000, at(3, 2), category: groceries), record(2_000, at(3, 3), category: groceries, refund: true),
                      record(30_000, at(3, 4), category: travel), record(5_000, at(3, 5)), record(400_000, at(3, 1), .income),
                      record(9_999, at(3, 6), .transfer), record(7_777, at(3, 7), currency: "EUR"), record(1_234, at(2, 27))],
            categoryNames: [groceries: "Groceries", travel: "Travel"],
            budgets: [FamilyBudgetInput(categoryId: nil, amountMinorUnits: 100_000, currencyCode: "USD", effectiveStartMonth: at(1, 1, 0), isActive: true),
                      FamilyBudgetInput(categoryId: groceries, amountMinorUnits: 20_000, currencyCode: "USD", effectiveStartMonth: at(1, 1, 0), isActive: true),
                      FamilyBudgetInput(categoryId: groceries, amountMinorUnits: 25_000, currencyCode: "USD", effectiveStartMonth: at(3, 1, 0), isActive: true),
                      FamilyBudgetInput(categoryId: groceries, amountMinorUnits: 99_000, currencyCode: "USD", effectiveStartMonth: at(4, 1, 0), isActive: true),
                      FamilyBudgetInput(categoryId: travel, amountMinorUnits: 1, currencyCode: "USD", effectiveStartMonth: at(1, 1, 0), isActive: false)],
            bills: [FamilyBillInput(title: "Synthetic rent", dueDate: at(3, 30), amountMinorUnits: 150_000, currencyCode: "USD", isActive: true),
                    FamilyBillInput(title: "Synthetic far", dueDate: at(5, 1), amountMinorUnits: 1, currencyCode: "USD", isActive: true),
                    FamilyBillInput(title: "Synthetic past", dueDate: at(3, 1), amountMinorUnits: 1, currencyCode: "USD", isActive: true),
                    FamilyBillInput(title: "Synthetic paused", dueDate: at(3, 20), amountMinorUnits: 1, currencyCode: "USD", isActive: false)],
            goals: [goal, archived].map { SavingsPlanService.progress($0, contributions: contributions, now: now, calendar: calendar) },
            currencyCode: "USD", month: now, now: now, calendar: calendar)
    }

    private var everything: FamilyShareOptions {
        FamilyShareOptions(includeTotals: true, includeCategories: true, includeBudgets: true, includeBills: true, includeGoals: true,
                           senderName: "  Synthetic\nParent ", message: "Synthetic message")
    }

    // MARK: Contents

    func testASnapshotHoldsOnlyWhatWasChosen() throws {
        let s = try FamilySharingService.make(everything, input: input())
        XCTAssertEqual(s.monthStart, at(3, 1, 0))
        XCTAssertEqual(s.senderName, "Synthetic Parent", "one line, trimmed")
        XCTAssertEqual(s.totals, .init(incomeMinorUnits: 400_000, spendingMinorUnits: 43_000), "refunds subtract; transfers, EUR and February are out")
        XCTAssertEqual(s.categories?.map(\.name), ["Travel", "Groceries", "Uncategorised"])
        XCTAssertEqual(s.categories?.map(\.spentMinorUnits), [30_000, 8_000, 5_000])
        XCTAssertEqual(s.budgets, [.init(name: "Overall", limitMinorUnits: 100_000, spentMinorUnits: 43_000),
                                   .init(name: "Groceries", limitMinorUnits: 25_000, spentMinorUnits: 8_000)],
                       "the budget in effect that month; inactive budgets are left out")
        XCTAssertEqual(s.bills?.map(\.title), ["Synthetic rent"], "active bills due in the next 30 days")
        XCTAssertEqual(s.goals, [.init(title: "Synthetic trip", savedMinorUnits: 25_000, targetMinorUnits: 100_000, currencyCode: "USD")])

        let minimal = try FamilySharingService.make(FamilyShareOptions(includeTotals: true, includeCategories: false), input: input())
        XCTAssertNotNil(minimal.totals)
        XCTAssertNil(minimal.categories)
        XCTAssertNil(minimal.budgets)
        XCTAssertNil(minimal.bills)
        XCTAssertNil(minimal.goals)
        XCTAssertThrowsError(try FamilySharingService.make(FamilyShareOptions(includeTotals: false, includeCategories: false), input: input())) {
            XCTAssertEqual($0 as? FamilySharingError, .nothingChosen)
        }
    }

    func testPrivateDetailsAreNeverInTheFile() throws {
        let s = try FamilySharingService.make(everything, input: input())
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let json = String(decoding: try encoder.encode(s), as: UTF8.self)
        for secret in ["Synthetic Secret Shop", "Synthetic private title", "Synthetic private note"] {
            XCTAssertFalse(json.contains(secret), secret)
        }
    }

    // MARK: Sealing

    func testSealedSnapshotsOpenOnlyWithThePassphrase() throws {
        let s = try FamilySharingService.make(everything, input: input())
        let file = try FamilySharingService.seal(s, passphrase: "SYNTHETIC-PASS-1", iterations: fast)
        XCTAssertEqual(try FamilySharingService.open(file, passphrase: "SYNTHETIC-PASS-1"), s)
        XCTAssertThrowsError(try FamilySharingService.open(file, passphrase: "SYNTHETIC-PASS-2")) {
            XCTAssertEqual($0 as? FamilySharingError, .wrongPassphraseOrDamaged)
        }
        XCTAssertFalse(String(decoding: file, as: UTF8.self).contains("Synthetic"), "nothing readable in the file")
        var tampered = file
        tampered[tampered.count - 5] ^= 0x01
        XCTAssertThrowsError(try FamilySharingService.open(tampered, passphrase: "SYNTHETIC-PASS-1")) {
            XCTAssertEqual($0 as? FamilySharingError, .wrongPassphraseOrDamaged)
        }
        XCTAssertThrowsError(try FamilySharingService.seal(s, passphrase: "short", iterations: fast)) {
            XCTAssertEqual($0 as? FamilySharingError, .weakPassphrase)
        }
    }

    func testABackupAndASnapshotCanNeverBeOpenedAsEachOther() throws {
        let s = try FamilySharingService.make(everything, input: input())
        let snapshotFile = try FamilySharingService.seal(s, passphrase: "SYNTHETIC-PASS-1", iterations: fast)
        XCTAssertThrowsError(try BackupCrypto.decrypt(snapshotFile, password: "SYNTHETIC-PASS-1")) {
            XCTAssertEqual($0 as? BackupError, .notABackup)
        }
        let backupFile = try BackupCrypto.encrypt(Data("{}".utf8), password: "SYNTHETIC-PASS-1", iterations: fast)
        XCTAssertThrowsError(try FamilySharingService.open(backupFile, passphrase: "SYNTHETIC-PASS-1")) {
            XCTAssertEqual($0 as? FamilySharingError, .backupChosen)
        }
        XCTAssertThrowsError(try FamilySharingService.open(Data("not a file".utf8), passphrase: "SYNTHETIC-PASS-1")) {
            XCTAssertEqual($0 as? FamilySharingError, .notASnapshot)
        }
    }

    func testSnapshotsThatTallySeamWouldNeverWriteAreRefused() throws {
        let good = try FamilySharingService.make(everything, input: input())
        var newer = good; newer.version = 2
        var badCode = good; badCode.currencyCode = "usd"
        var longName = good; longName.senderName = String(repeating: "x", count: 41)
        var badAmount = good; badAmount.totals = .init(incomeMinorUnits: CurrencyMath.maximumMinorUnits + 1, spendingMinorUnits: 0)
        var negativeLimit = good; negativeLimit.budgets = [.init(name: "Overall", limitMinorUnits: -1, spentMinorUnits: 0)]
        var tooMany = good; tooMany.categories = Array(repeating: .init(name: "x", spentMinorUnits: 1), count: 201)
        var newline = good; newline.goals = [.init(title: "a\nb", savedMinorUnits: 0, targetMinorUnits: 1, currencyCode: "USD")]
        XCTAssertThrowsError(try FamilySharingService.validate(newer)) { XCTAssertEqual($0 as? FamilySharingError, .newerVersion) }
        for bad in [badCode, longName, badAmount, negativeLimit, tooMany, newline] {
            XCTAssertThrowsError(try FamilySharingService.validate(bad)) { XCTAssertEqual($0 as? FamilySharingError, .invalidContents) }
            XCTAssertThrowsError(try FamilySharingService.seal(bad, passphrase: "SYNTHETIC-PASS-1", iterations: fast))
        }
    }

    // MARK: The file

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FamilySharingTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        folders.append(folder)
        return folder
    }

    private func reading(_ url: URL, fails expected: FamilySharingError, _ note: String = "", line: UInt = #line) {
        XCTAssertThrowsError(try FamilySharingService.readFile(at: url), note, line: line) {
            XCTAssertEqual($0 as? FamilySharingError, expected, note, line: line)
        }
    }

    /// The whole way on one iPhone, with every part turned on: made, sealed, written, saved to Files, chosen, opened, kept.
    func testMySnapshotOpensAgainOnTheSameIPhone() throws {
        let made = try FamilySharingService.make(everything, input: input())
        for part in [made.totals != nil, made.categories?.isEmpty == false, made.budgets?.isEmpty == false, made.bills?.isEmpty == false,
                     made.goals?.isEmpty == false] { XCTAssertTrue(part, "every part is in it") }
        let passphrase = FamilySharingService.generatePassphrase()
        let sealed = try FamilySharingService.seal(made, passphrase: passphrase, iterations: fast)
        let shared = try FamilySharingService.writeFile(sealed, named: FamilySharingService.fileName(for: made, calendar: calendar), in: try temporaryFolder())
        let inFiles = try temporaryFolder().appending(path: shared.lastPathComponent)
        try FileManager.default.copyItem(at: shared, to: inFiles)
        FamilySharingService.discardFile(shared)
        XCTAssertFalse(FileManager.default.fileExists(atPath: shared.deletingLastPathComponent().path), "the temporary copy goes with its folder")

        let chosen = try FamilySharingService.readFile(at: inFiles)
        XCTAssertEqual(chosen, sealed)
        let opened = try FamilySharingService.open(chosen, passphrase: passphrase)
        XCTAssertEqual(opened, made)
        let store = FamilySnapshotStore(folder: try temporaryFolder())
        try store.save(opened)
        try store.save(opened)
        XCTAssertEqual(store.all(), [made], "kept once, however often it is opened")
    }

    /// The fullest snapshot of ordinary names is well under the limit, so nothing TallySeam makes is refused for its size.
    func testTheFullestSnapshotFitsAndOneThatWouldNotIsNeverMade() throws {
        func full(_ name: String) throws -> FamilySnapshot {
            var s = try FamilySharingService.make(everything, input: input())
            s.categories = Array(repeating: .init(name: name, spentMinorUnits: 123_456), count: FamilySnapshot.maximumLines)
            s.budgets = Array(repeating: .init(name: name, limitMinorUnits: 123_456, spentMinorUnits: 123_456), count: FamilySnapshot.maximumLines)
            s.bills = Array(repeating: .init(title: name, dueDate: now, amountMinorUnits: 123_456), count: FamilySnapshot.maximumLines)
            s.goals = Array(repeating: .init(title: name, savedMinorUnits: 1, targetMinorUnits: 123_456, currencyCode: "USD"), count: FamilySnapshot.maximumLines)
            return s
        }
        let large = try full(String(repeating: "x", count: FamilySnapshot.maximumTextLength))
        let sealed = try FamilySharingService.seal(large, passphrase: "SYNTHETIC-PASS-1", iterations: fast)
        XCTAssertLessThan(sealed.count, FamilySharingService.maximumFileBytes / 2)
        XCTAssertEqual(try FamilySharingService.open(sealed, passphrase: "SYNTHETIC-PASS-1"), large)
        // Only names made of long emoji can go past it, and then no file is made.
        let tooLarge = try full(String(repeating: "👨‍👩‍👧‍👦", count: FamilySnapshot.maximumTextLength))
        XCTAssertThrowsError(try FamilySharingService.seal(tooLarge, passphrase: "SYNTHETIC-PASS-1", iterations: fast)) {
            XCTAssertEqual($0 as? FamilySharingError, .snapshotTooLarge)
        }
    }

    /// What was reported as "too large": a backup or another large file chosen by mistake. It is named for what it is.
    func testTheWrongFileIsNamedForWhatItIsWhateverItsSize() throws {
        let folder = try temporaryFolder()
        let limit = FamilySharingService.maximumFileBytes
        func file(_ name: String, _ data: Data) throws -> URL {
            let url = folder.appending(path: name)
            try data.write(to: url)
            return url
        }
        reading(try file("large.tallyfamily", Data(count: limit * 4)), fails: .notASnapshot, "a large file of another kind")
        reading(try file("photo.jpg", Data([0xFF, 0xD8, 0xFF, 0xE0])), fails: .notASnapshot)
        reading(try file("empty.tallyfamily", Data()), fails: .notASnapshot)
        reading(folder, fails: .readFailed, "a folder")
        for (name, size, old) in [("small", 10, false), ("large", limit * 2, false), ("old", 10, true), ("old large", limit * 2, true)] {
            let backup = try BackupCrypto.encrypt(Data(count: size), password: "SYNTHETIC-PASS-1", iterations: fast, legacyEnvelope: old)
            reading(try file("TallySeam-Backup \(name)", backup), fails: .backupChosen, "a \(name) backup")
        }

        let sealed = try FamilySharingService.seal(try FamilySharingService.make(everything, input: input()), passphrase: "SYNTHETIC-PASS-1", iterations: fast)
        reading(try file("grown.tallyfamily", sealed + Data(count: limit)), fails: .tooLarge, "a snapshot with something added")
        XCTAssertEqual(try FamilySharingService.readFile(at: try file("renamed.bin", sealed)), sealed, "a snapshot is known by its contents, not its name")
        reading(folder.appending(path: "gone.tallyfamily"), fails: .fileUnavailable)
    }

    func testANewerSnapshotIsNamedBeforeAndAfterThePassphrase() throws {
        let sealed = try FamilySharingService.seal(try FamilySharingService.make(everything, input: input()), passphrase: "SYNTHETIC-PASS-1", iterations: fast)
        let label = Data("\"version\":2".utf8)
        var newerFile = sealed
        newerFile.replaceSubrange(try XCTUnwrap(newerFile.range(of: label)), with: Data("\"version\":3".utf8))
        XCTAssertThrowsError(try FamilySharingService.check(newerFile)) { XCTAssertEqual($0 as? FamilySharingError, .newerVersion) }

        // Its contents may have changed too much to be read; the version still is.
        let newerContents = try BackupCrypto.encrypt(Data("{\"version\":2,\"somethingNew\":true}".utf8), password: "SYNTHETIC-PASS-1", iterations: fast,
                                                     format: FamilySharingService.format)
        XCTAssertThrowsError(try FamilySharingService.open(newerContents, passphrase: "SYNTHETIC-PASS-1")) {
            XCTAssertEqual($0 as? FamilySharingError, .newerVersion)
        }
    }

    func testADamagedOrCutShortSnapshotSaysSo() throws {
        let sealed = try FamilySharingService.seal(try FamilySharingService.make(everything, input: input()), passphrase: "SYNTHETIC-PASS-1", iterations: fast)
        for damaged in [sealed.prefix(sealed.count / 2), sealed.prefix(sealed.count - 1), sealed.prefix(160)] {
            XCTAssertThrowsError(try FamilySharingService.open(Data(damaged), passphrase: "SYNTHETIC-PASS-1")) {
                XCTAssertEqual($0 as? FamilySharingError, .wrongPassphraseOrDamaged)
            }
        }
    }

    func testAFileThatCannotBeWrittenIsNotCalledTooLarge() throws {
        // A file where the folder should be.
        let blocked = try temporaryFolder().appending(path: "blocked")
        try Data("x".utf8).write(to: blocked)
        XCTAssertThrowsError(try FamilySharingService.writeFile(Data("x".utf8), named: "x.tallyfamily", in: blocked)) {
            XCTAssertEqual($0 as? FamilySharingError, .creationFailed)
        }
    }

    func testReadingErrorsSayWhatHappened() {
        func code(_ domain: String, _ code: Int, under cause: NSError? = nil) -> FamilySharingError {
            FamilySharingService.readingError(NSError(domain: domain, code: code, userInfo: cause.map { [NSUnderlyingErrorKey: $0] } ?? [:]))
        }
        XCTAssertEqual(code(NSCocoaErrorDomain, CocoaError.Code.fileReadNoSuchFile.rawValue), .fileUnavailable)
        XCTAssertEqual(code(NSCocoaErrorDomain, CocoaError.Code.ubiquitousFileUnavailable.rawValue), .fileUnavailable, "in iCloud, out of reach")
        XCTAssertEqual(code("NSFileProviderErrorDomain", -1004), .fileUnavailable, "another cloud folder, out of reach")
        XCTAssertEqual(code(NSCocoaErrorDomain, CocoaError.Code.fileReadUnknown.rawValue, under: NSError(domain: NSURLErrorDomain, code: -1009)), .fileUnavailable)
        XCTAssertEqual(code(NSCocoaErrorDomain, CocoaError.Code.fileReadNoPermission.rawValue), .readFailed)
        XCTAssertEqual(FamilySharingService.readingError(FamilySharingError.tooLarge), .tooLarge)
    }

    func testEveryMessageIsItsOwn() {
        let all: [FamilySharingError] = [.nothingChosen, .weakPassphrase, .snapshotTooLarge, .creationFailed, .notASnapshot, .backupChosen, .tooLarge,
                                         .fileUnavailable, .readFailed, .wrongPassphraseOrDamaged, .newerVersion, .invalidContents, .notKept]
        XCTAssertEqual(Set(all.compactMap(\.errorDescription)).count, all.count)
    }

    // MARK: Interrupted

    /// Closing the screen while the file is being opened keeps nothing; opening it again works as if nothing had happened.
    func testAnInterruptedOpeningKeepsNothing() async throws {
        let made = try FamilySharingService.make(everything, input: input())
        let sealed = try FamilySharingService.seal(made, passphrase: "SYNTHETIC-PASS-1", iterations: fast)
        let store = FamilySnapshotStore(folder: try temporaryFolder())
        let opening = Task { () -> FamilySnapshot in
            while !Task.isCancelled { await Task.yield() }
            return try await FamilySharingService.openAndKeep(sealed, passphrase: "SYNTHETIC-PASS-1", in: store)
        }
        opening.cancel()
        do {
            _ = try await opening.value
            XCTFail("It was closed.")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertTrue(store.all().isEmpty)
        let opened = try await FamilySharingService.openAndKeep(sealed, passphrase: "SYNTHETIC-PASS-1", in: store)
        XCTAssertEqual(opened, made)
        XCTAssertEqual(store.all(), [made])
    }

    /// A file that doesn't open, whatever is wrong with it, leaves the snapshots kept before as they are.
    func testAFileThatDoesNotOpenLeavesTheKeptOnesAlone() async throws {
        let kept = try FamilySharingService.make(everything, input: input())
        let store = FamilySnapshotStore(folder: try temporaryFolder())
        try store.save(kept)
        var other = try FamilySharingService.make(everything, input: input())
        other.message = "Synthetic other"
        let sealed = try FamilySharingService.seal(other, passphrase: "SYNTHETIC-PASS-1", iterations: fast)
        let newer = try BackupCrypto.encrypt(Data("{\"version\":2}".utf8), password: "SYNTHETIC-PASS-1", iterations: fast, format: FamilySharingService.format)
        let changed = try BackupCrypto.encrypt(Data("{\"version\":1}".utf8), password: "SYNTHETIC-PASS-1", iterations: fast, format: FamilySharingService.format)
        let cases: [(Data, String, FamilySharingError)] = [
            (sealed, "SYNTHETIC-PASS-2", .wrongPassphraseOrDamaged), (sealed.dropLast(20), "SYNTHETIC-PASS-1", .wrongPassphraseOrDamaged),
            (sealed + Data(count: FamilySharingService.maximumFileBytes), "SYNTHETIC-PASS-1", .tooLarge), (newer, "SYNTHETIC-PASS-1", .newerVersion),
            (changed, "SYNTHETIC-PASS-1", .invalidContents), (Data("x".utf8), "SYNTHETIC-PASS-1", .notASnapshot),
        ]
        for (file, passphrase, expected) in cases {
            do {
                _ = try await FamilySharingService.openAndKeep(Data(file), passphrase: passphrase, in: store)
                XCTFail("\(expected)")
            } catch { XCTAssertEqual(error as? FamilySharingError, expected) }
            XCTAssertEqual(store.all(), [kept], "\(expected)")
        }
        // Opened, but with no room to keep it: a file where the folder should be.
        let blocked = try temporaryFolder().appending(path: "blocked")
        try Data("x".utf8).write(to: blocked)
        do {
            _ = try await FamilySharingService.openAndKeep(sealed, passphrase: "SYNTHETIC-PASS-1", in: FamilySnapshotStore(folder: blocked))
            XCTFail("It can't be kept.")
        } catch { XCTAssertEqual(error as? FamilySharingError, .notKept) }
    }

    /// TallySeam was closed while writing or sharing: half a file is never shown, and what waited to be shared is removed.
    func testWhatAnInterruptionLeavesBehindIsNeverShown() throws {
        let folder = try temporaryFolder()
        let store = FamilySnapshotStore(folder: folder)
        let made = try FamilySharingService.make(everything, input: input())
        try store.save(made)
        let whole = try Data(contentsOf: folder.appending(path: "\(made.id.uuidString).json"))
        try whole.prefix(whole.count / 2).write(to: folder.appending(path: "\(UUID().uuidString).json"))
        try whole.write(to: folder.appending(path: ".dat.nosync.\(UUID().uuidString)"))
        XCTAssertEqual(store.all(), [made])

        let waiting = try FamilySharingService.writeFile(Data("synthetic".utf8), named: "synthetic.tallyfamily")
        XCTAssertTrue(FileManager.default.fileExists(atPath: waiting.path))
        FamilySharingService.removeTemporaryFiles()
        XCTAssertFalse(FileManager.default.fileExists(atPath: waiting.path))
        FamilySharingService.removeTemporaryFiles()
    }

    // MARK: Passphrases

    /// Copied out of a message it can bring a space or a line break along, or have small letters and long dashes.
    func testAPassphraseFromAMessageStillOpensTheFile() throws {
        let made = try FamilySharingService.make(everything, input: input())
        let generated = "ABCD-EFGH-JKMN-PQRS-TUVW"
        let file = try FamilySharingService.seal(made, passphrase: generated, iterations: fast)
        for typed in [generated, " \(generated)", "\(generated)\n", "abcd-efgh-jkmn-pqrs-tuvw", "ABCDEFGHJKMNPQRSTUVW", "abcd efgh jkmn pqrs tuvw",
                      "ABCD\u{2013}EFGH\u{2013}JKMN\u{2013}PQRS\u{2013}TUVW "] {
            XCTAssertEqual(try FamilySharingService.open(file, passphrase: typed), made, typed)
            XCTAssertLessThanOrEqual(FamilySharingService.passphraseForms(typed).count, 2, "at most one more try")
        }
        XCTAssertEqual(FamilySharingService.passphraseForms(generated), [generated])
        // One wrong or missing letter is a wrong passphrase.
        for wrong in ["ABCD-EFGH-JKMN-PQRS-TUVX", "ABCD-EFGH-JKMN-PQRS-TUV", "ABCD-EFGH-JKMN-PQRS-TUVWX", "ABCD-EFGH-JKMN-PQRS", " ", ""] {
            XCTAssertThrowsError(try FamilySharingService.open(file, passphrase: wrong), wrong) {
                XCTAssertEqual($0 as? FamilySharingError, .wrongPassphraseOrDamaged, wrong)
            }
        }
    }

    /// One the sender made up is matched letter for letter; only what is around it may differ.
    func testAnOwnPassphraseIsMatchedExactly() throws {
        let made = try FamilySharingService.make(everything, input: input())
        let own = "Synthetic pass - one"
        let file = try FamilySharingService.seal(made, passphrase: own, iterations: fast)
        for typed in [own, "\(own) ", "\n\(own)"] { XCTAssertEqual(try FamilySharingService.open(file, passphrase: typed), made, typed) }
        for wrong in ["synthetic pass - one", "Synthetic pass one", "Synthetic  pass - one", "Synthetic pass \u{2013} one"] {
            XCTAssertThrowsError(try FamilySharingService.open(file, passphrase: wrong), wrong) {
                XCTAssertEqual($0 as? FamilySharingError, .wrongPassphraseOrDamaged, wrong)
            }
        }
        // Spaces the sender typed around it are part of it, and still work.
        let spaced = try FamilySharingService.seal(made, passphrase: " Synthetic pass ", iterations: fast)
        XCTAssertEqual(try FamilySharingService.open(spaced, passphrase: " Synthetic pass "), made)
    }

    /// The passphrase travels separately: it is in neither the file nor its name, and no message repeats it.
    func testThePassphraseIsNeverPartOfWhatIsShared() throws {
        let passphrase = FamilySharingService.generatePassphrase()
        let made = try FamilySharingService.make(everything, input: input())
        let url = try FamilySharingService.writeFile(try FamilySharingService.seal(made, passphrase: passphrase, iterations: fast),
                                                     named: FamilySharingService.fileName(for: made, calendar: calendar), in: try temporaryFolder())
        let text = String(decoding: try Data(contentsOf: url), as: UTF8.self)
        XCTAssertFalse(text.contains(passphrase))
        for part in passphrase.split(separator: "-") { XCTAssertFalse(url.lastPathComponent.contains(part)) }
        XCTAssertThrowsError(try FamilySharingService.open(try Data(contentsOf: url), passphrase: "SYNTHETIC-WRONG")) {
            XCTAssertFalse("\($0) \(($0 as? FamilySharingError)?.errorDescription ?? "")".contains("SYNTHETIC-WRONG"))
        }
    }

    func testGeneratedPassphrasesAreLongAndUnambiguous() {
        let p = FamilySharingService.generatePassphrase()
        XCTAssertEqual(p.count, 24)
        XCTAssertEqual(p.split(separator: "-").count, 5)
        XCTAssertTrue(p.replacingOccurrences(of: "-", with: "").allSatisfy { "ABCDEFGHJKMNPQRSTUVWXYZ23456789".contains($0) })
        XCTAssertTrue(BackupCrypto.isAcceptable(password: p))
        XCTAssertEqual(Set((0..<50).map { _ in FamilySharingService.generatePassphrase() }).count, 50)
    }

    func testCopiedIsShownOnlyForThePassphraseThatWasCopied() {
        var feedback = FamilySharingService.CopyFeedback()
        XCTAssertFalse(feedback.isShown)
        feedback.copied()
        XCTAssertTrue(feedback.isShown)
        feedback.clear()   // the passphrase was regenerated or edited, or two seconds passed
        XCTAssertFalse(feedback.isShown)
        XCTAssertEqual(feedback.copies, 1)
        feedback.copied()
        feedback.copied()
        XCTAssertEqual(feedback.copies, 3, "each copy starts the two seconds again")
        XCTAssertEqual(FamilySharingService.CopyFeedback.duration, .seconds(2))
    }

    func testTheFileNameNamesTheMonth() throws {
        let s = try FamilySharingService.make(everything, input: input())
        let name = FamilySharingService.fileName(for: s, calendar: calendar)
        XCTAssertTrue(name.hasPrefix("TallySeam Family "))
        XCTAssertTrue(name.hasSuffix(".tallyfamily"))
        XCTAssertFalse(name.contains("/"))
    }

    // MARK: Keeping

    /// The name travels inside the sealed part only, and one without a name says nothing about who made it.
    func testANameIsSealedInsideAndOnlyWhenItWasIncluded() throws {
        let long = "María-José O’Shaughnessy de la Cruz y Fernández"
        for (typed, kept) in [("Aravind", "Aravind"), (long, String(long.prefix(FamilySnapshot.maximumNameLength)).trimmingCharacters(in: .whitespaces)), ("李小龍", "李小龍"), ("  ", "")] {
            var options = FamilyShareOptions()
            options.senderName = typed
            let made = try FamilySharingService.make(options, input: input())
            XCTAssertEqual(made.senderName, kept)
            let sealed = try FamilySharingService.seal(made, passphrase: "SYNTHETIC-PASSPHRASE-42", iterations: fast)
            let opened = try FamilySharingService.open(sealed, passphrase: "SYNTHETIC-PASSPHRASE-42")
            XCTAssertEqual(opened.senderName, kept)
            guard !kept.isEmpty else { continue }
            XCTAssertNil(sealed.range(of: Data(kept.utf8)), "not readable in the file")
            XCTAssertFalse(FamilySharingService.fileName(for: made, calendar: calendar).contains(kept), "not in the file's name")
        }
    }

    func testTwoPeoplesSnapshotsOfOneMonthAreBothKept() throws {
        let store = FamilySnapshotStore(folder: try temporaryFolder())
        for name in ["Aravind", "Sam"] {
            var options = FamilyShareOptions()
            options.senderName = name
            try store.save(try FamilySharingService.make(options, input: input()))
        }
        XCTAssertEqual(Set(store.all().map(\.senderName)), ["Aravind", "Sam"])
        XCTAssertEqual(Set(store.all().map(\.monthStart)).count, 1)
    }

    func testReceivedSnapshotsAreKeptReplacedAndDeleted() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FamilySnapshots-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        let store = FamilySnapshotStore(folder: folder)
        XCTAssertTrue(store.all().isEmpty)
        var s = try FamilySharingService.make(everything, input: input())
        try store.save(s)
        s.message = "Synthetic update"
        try store.save(s)
        XCTAssertEqual(store.all(), [s], "opening the same snapshot again replaces it")
        let other = try FamilySharingService.make(everything, input: input())
        try store.save(other)
        XCTAssertEqual(store.all().count, 2)
        // A file changed on disk into something invalid is ignored.
        try Data("{\"version\":1}".utf8).write(to: folder.appending(path: "\(UUID().uuidString).json"))
        XCTAssertEqual(store.all().count, 2)
        try store.delete(id: s.id)
        XCTAssertEqual(store.all().map(\.id), [other.id])
        try store.deleteAll()
        XCTAssertTrue(store.all().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.path), "the invalid file went too")
    }

    /// What isn't there any more counts as removed.
    func testRemovingWhatIsAlreadyGoneSucceeds() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "FamilySnapshots-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        let store = FamilySnapshotStore(folder: folder)
        XCTAssertNoThrow(try store.deleteAll(), "no folder yet")
        let s = try FamilySharingService.make(everything, input: input())
        try store.save(s)
        try store.delete(id: s.id)
        XCTAssertNoThrow(try store.delete(id: s.id))
        XCTAssertNoThrow(try store.delete(id: UUID()))
        try store.deleteAll()
        XCTAssertNoThrow(try store.deleteAll())
    }

    /// A file that stays is always reported, and trying again finishes the work.
    func testASnapshotThatCannotBeRemovedIsReportedAndCanBeTriedAgain() throws {
        final class Files: @unchecked Sendable { var stuck: Set<String> = [] }
        let files = Files()
        let folder = FileManager.default.temporaryDirectory.appending(path: "FamilySnapshots-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(folder)
        let store = FamilySnapshotStore(folder: folder) { url in
            let isStuck = url.lastPathComponent == folder.lastPathComponent ? !files.stuck.isEmpty : files.stuck.contains(url.lastPathComponent)
            if isStuck { throw CocoaError(.fileWriteNoPermission) }
            try FileManager.default.removeItem(at: url)
        }
        let first = try FamilySharingService.make(everything, input: input()), second = try FamilySharingService.make(everything, input: input())
        try store.save(first)
        try store.save(second)
        files.stuck = ["\(first.id.uuidString).json"]
        XCTAssertThrowsError(try store.delete(id: first.id)) { XCTAssertEqual($0 as? FamilySnapshotStore.NotRemoved, .init(files: 1)) }
        XCTAssertEqual(Set(store.all().map(\.id)), [first.id, second.id], "it is still listed")
        XCTAssertThrowsError(try store.deleteAll()) { XCTAssertEqual($0 as? FamilySnapshotStore.NotRemoved, .init(files: 1)) }
        XCTAssertEqual(store.all().map(\.id), [first.id], "as little as possible is left")
        files.stuck = []
        XCTAssertNoThrow(try store.deleteAll())
        XCTAssertTrue(store.all().isEmpty)
    }

    func testDeleteAllDataNeverClaimsSuccessWhileSnapshotsRemain() {
        var result = DeleteAllDataResult(remainingImageFiles: 0)
        let clean = result.message
        XCTAssertTrue(result.isComplete)
        result.remainingFamilyFiles = 2
        XCTAssertFalse(result.isComplete)
        XCTAssertNotEqual(result.message, clean)
        XCTAssertTrue(result.message.contains("2"), result.message)
    }
}
