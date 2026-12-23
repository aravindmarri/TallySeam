import SwiftData
import SwiftUI
import UIKit
import XCTest
@testable import TallySeam

/// Copying a family snapshot's passphrase, the layout of its buttons, and that opening your own snapshot leaves your
/// records alone. Synthetic data only. The clipboard here is a private one, never the simulator's own.
@MainActor
final class FamilyPassphraseTests: XCTestCase {
    private var clipboard: UIPasteboard!

    override func setUp() {
        super.setUp()
        clipboard = UIPasteboard.withUniqueName()
    }

    override func tearDown() {
        UIPasteboard.remove(withName: clipboard.name)
        clipboard = nil
        super.tearDown()
    }

    func testTheWholePassphraseIsCopied() {
        let generated = FamilySharingService.generatePassphrase()
        PassphraseClipboard.copy(generated, to: clipboard)
        XCTAssertEqual(clipboard.string, generated)
        XCTAssertEqual(clipboard.numberOfItems, 1)
    }

    func testAnEditedPassphraseIsCopiedAsTyped() {
        PassphraseClipboard.copy("Synthetic pass 1 é-", to: clipboard)
        XCTAssertEqual(clipboard.string, "Synthetic pass 1 é-")
    }

    func testRegeneratingDoesNotCopyUntilAskedAgain() {
        let first = FamilySharingService.generatePassphrase()
        PassphraseClipboard.copy(first, to: clipboard)
        let second = FamilySharingService.generatePassphrase()
        XCTAssertNotEqual(first, second)
        XCTAssertEqual(clipboard.string, first, "nothing is copied without a tap")
        PassphraseClipboard.copy(second, to: clipboard)
        XCTAssertEqual(clipboard.string, second)
        XCTAssertEqual(clipboard.numberOfItems, 1, "the first one is gone")
    }

    func testACopyStaysOnThisIPhoneForAMinute() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let options = PassphraseClipboard.options(now: now)
        XCTAssertEqual(options[.localOnly] as? Bool, true)
        XCTAssertEqual(options[.expirationDate] as? Date, now.addingTimeInterval(60))
    }

    /// The section keeps inside a small iPhone's card at every text size, and grows instead of cutting anything off.
    func testTheSectionFitsASmallIPhoneAtEveryTextSize() {
        var last: CGFloat = 0
        for size in [DynamicTypeSize.large, .xxxLarge, .accessibility5] {
            let host = UIHostingController(rootView: VStack { FamilyPassphraseSection(passphrase: .constant("ABCD-EFGH-JKMN-PQRS-TUVW")) }
                .environment(\.dynamicTypeSize, size))
            let fit = host.sizeThatFits(in: CGSize(width: 300, height: CGFloat.greatestFiniteMagnitude))
            XCTAssertLessThanOrEqual(fit.width, 300.5, "\(size)")
            XCTAssertGreaterThan(fit.height, last, "\(size)")
            last = fit.height
        }
    }

    /// Opening your own snapshot shows a copy. Nothing you recorded is added, changed or removed.
    func testOpeningMyOwnSnapshotLeavesMyRecordsAlone() throws {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        for (amount, type) in [(1_250, TransactionType.expense), (400_000, .income)] {
            p.context.insert(MoneyTransaction(record: TransactionRecord(transactionDate: .now, amountMinorUnits: Int64(amount), currencyCode: "USD",
                                                                        title: "Synthetic", transactionType: type)))
        }
        try p.context.save()
        func records() throws -> [TransactionRecord] {
            try p.context.fetch(FetchDescriptor<MoneyTransaction>()).map(\.record).sorted { $0.id.uuidString < $1.id.uuidString }
        }
        let before = try records()
        let folder = FileManager.default.temporaryDirectory.appending(path: "FamilyPassphraseTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }

        let snapshot = try FamilySharingService.make(FamilyShareOptions(), input: FamilyShareInput(
            records: before, categoryNames: [:], budgets: [], bills: [], goals: [], currencyCode: "USD", month: .now, now: .now, calendar: .current))
        let url = try FamilySharingService.writeFile(try FamilySharingService.seal(snapshot, passphrase: "SYNTHETIC-PASS-1", iterations: 100_000),
                                                     named: "synthetic.tallyfamily", in: folder)
        let opened = try FamilySharingService.open(try FamilySharingService.readFile(at: url), passphrase: "SYNTHETIC-PASS-1")
        try FamilySnapshotStore(folder: folder.appending(path: "kept")).save(opened)

        XCTAssertEqual(opened.totals, .init(incomeMinorUnits: 400_000, spendingMinorUnits: 1_250))
        XCTAssertEqual(try records(), before)
        XCTAssertFalse(p.context.hasChanges)
    }
}
