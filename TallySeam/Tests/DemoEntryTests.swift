#if DEBUG
import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// The states behind the pictures of "Add an Entry", Getting Started and Family Sharing show what they say, with the app's
/// own action, rules and files. Synthetic data only.
@MainActor
final class DemoEntryTests: XCTestCase {
    private var cal: Calendar { .current }
    private var folder: URL { FileManager.default.temporaryDirectory.appending(path: "TallySeamDemoFamily", directoryHint: .isDirectory) }

    override func tearDown() async throws {
        AppShortcutRouter.shared.reset()
        try? FileManager.default.removeItem(at: folder)
        try await super.tearDown()
    }

    /// The request the action leaves, and the review the app makes of it.
    private func review(_ state: DemoEntry) async throws -> VoiceSession {
        let now = Date.now
        let app = try ScreenshotDemo.makeContainer(now: now, engagement: nil, entry: nil)
        try await state.runAction(now: now, calendar: cal)
        guard case .entry(let request?) = AppShortcutRouter.shared.take(now: now) else { throw CocoaError(.coderValueNotFound) }
        let lookup = StoreCaptureLookup(context: app.persistence.context, suggester: app.categorySuggester)
        return VoiceSession.make(request, context: VoiceParseContext(defaultCurrency: "USD", now: now, calendar: cal, source: .siri),
                                 methods: try lookup.paymentMethods(), categories: lookup.categoryOptions(),
                                 fallback: { name, kind in lookup.categorySuggestion(merchant: name, kind: kind) })
    }

    func testTheSentenceIsReadInFull() async throws {
        for state in [DemoEntry.siriSentence, .siriLocked, .siriReturning] {
            let session = try await review(state)
            let item = try XCTUnwrap(session.items.first)
            XCTAssertEqual(session.items.count, 1)
            let e = item.candidate.extraction
            XCTAssertEqual(e.amount.value?.minorUnits, 1_500)
            XCTAssertEqual(e.counterparty.value, "Corner Cafe")
            let day = try XCTUnwrap(e.date.value)
            XCTAssertTrue(cal.isDate(day, inSameDayAs: try XCTUnwrap(cal.date(byAdding: .day, value: -1, to: .now))))
            XCTAssertNotNil(item.review.draft.categoryId)
            XCTAssertNotNil(item.review.draft.paymentMethodId)
        }
    }

    func testUnclearWordsAreLeftToTheUser() async throws {
        let session = try await review(.siriUnclear)
        let e = try XCTUnwrap(session.items.first).candidate.extraction
        XCTAssertNil(e.amount.value, "neither amount is chosen")
        XCTAssertEqual(e.amount.options.map(\.minorUnits).sorted(), [2_000, 2_500])
        XCTAssertEqual(e.currency.state, .needsConfirmation)
    }

    func testTheShortcutsValuesArePrefilled() async throws {
        let session = try await review(.siriDetails)
        let e = try XCTUnwrap(session.items.first).candidate.extraction
        XCTAssertTrue(session.isFromDetails)
        XCTAssertEqual(e.amount.value?.minorUnits, 250_000)
        XCTAssertEqual(e.event.value, .income)
        XCTAssertEqual(e.counterparty.value, "Synthetic Payroll")
    }

    /// The demo is only locked in its locked state, and the action runs by itself after such a launch.
    func testTheDemoRunsTheAction() async throws {
        let app = try ScreenshotDemo.makeContainer(engagement: nil, entry: .siriLocked)
        XCTAssertTrue(try app.persistence.settings().requireBiometricUnlock)
        for _ in 0..<200 where AppShortcutRouter.shared.pending == nil { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(AppShortcutRouter.shared.pending, .entry(.sentence(try XCTUnwrap(DemoEntry.siriLocked.sentence))))
        AppShortcutRouter.shared.reset()
        let plain = try ScreenshotDemo.makeContainer(engagement: nil, entry: nil)
        XCTAssertFalse(try plain.persistence.settings().requireBiometricUnlock)
        XCTAssertNil(AppShortcutRouter.shared.pending)
    }

    func testEachFileIsWhatItSays() throws {
        for state in DemoEntry.allCases {
            let url = try state.familyFile()
            guard state.rawValue.hasPrefix("family") else { XCTAssertNil(url); continue }
            let file = try XCTUnwrap(url)
            let result = Result { try FamilySharingService.open(try FamilySharingService.readFile(at: file), passphrase: DemoEntry.passphrase) }
            let expected: FamilySharingError? = switch state {
            case .familyCutShort: .wrongPassphraseOrDamaged
            case .familyTooLarge: .tooLarge
            case .familyNewer: .newerVersion
            case .familyBackup: .backupChosen
            default: nil
            }
            switch result {
            case .success(let s):
                XCTAssertNil(expected, "\(state)")
                XCTAssertEqual(s.senderName, DemoEntry.senderName)
                XCTAssertEqual(s.totals?.spendingMinorUnits, 157_920)
                XCTAssertTrue([s.categories?.count == 3, s.budgets?.count == 3, s.bills?.count == 1, s.goals?.count == 1].allSatisfy { $0 })
            case .failure(let error): XCTAssertEqual(error as? FamilySharingError, expected, "\(state)")
            }
        }
    }
}
#endif
