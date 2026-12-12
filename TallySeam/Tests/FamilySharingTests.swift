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
            XCTAssertEqual($0 as? FamilySharingError, .notASnapshot)
        }
        XCTAssertThrowsError(try FamilySharingService.open(Data("not a file".utf8), passphrase: "SYNTHETIC-PASS-1")) {
            XCTAssertEqual($0 as? FamilySharingError, .notASnapshot)
        }
        XCTAssertThrowsError(try FamilySharingService.open(Data(count: FamilySharingService.maximumFileBytes + 1), passphrase: "x")) {
            XCTAssertEqual($0 as? FamilySharingError, .tooLarge)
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

    func testGeneratedPassphrasesAreLongAndUnambiguous() {
        let p = FamilySharingService.generatePassphrase()
        XCTAssertEqual(p.count, 24)
        XCTAssertEqual(p.split(separator: "-").count, 5)
        XCTAssertTrue(p.replacingOccurrences(of: "-", with: "").allSatisfy { "ABCDEFGHJKMNPQRSTUVWXYZ23456789".contains($0) })
        XCTAssertTrue(BackupCrypto.isAcceptable(password: p))
        XCTAssertEqual(Set((0..<50).map { _ in FamilySharingService.generatePassphrase() }).count, 50)
    }

    func testTheFileNameNamesTheMonth() throws {
        let s = try FamilySharingService.make(everything, input: input())
        let name = FamilySharingService.fileName(for: s, calendar: calendar)
        XCTAssertTrue(name.hasPrefix("TallySeam Family "))
        XCTAssertTrue(name.hasSuffix(".tallyfamily"))
        XCTAssertFalse(name.contains("/"))
    }

    // MARK: Keeping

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
        store.delete(id: s.id)
        XCTAssertEqual(store.all().map(\.id), [other.id])
        store.deleteAll()
        XCTAssertTrue(store.all().isEmpty)
    }
}
