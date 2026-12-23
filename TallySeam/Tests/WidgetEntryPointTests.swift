import AppIntents
import Foundation
import XCTest
@testable import TallySeam

/// A tap on a widget and a Control Center button: each asks for one screen through the same door as App Shortcuts, and
/// nothing else gets through it.
@MainActor
final class WidgetEntryPointTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 820_000_000)

    // MARK: Widgets

    func testEachWidgetOpensItsOwnScreen() {
        for (link, destination) in [(WidgetLink.allowance, AppShortcutDestination.allowance), (.rings, .rings)] {
            let router = AppShortcutRouter()
            XCTAssertTrue(ScreenEntryPoints.open(link.url, router: router, now: now))
            XCTAssertEqual(router.pending, destination)
            XCTAssertFalse(router.isFromDailyReminder)
            XCTAssertEqual(WidgetLink(link.url), link)
        }
        XCTAssertEqual(Set(WidgetLink.allCases.map(\.url)).count, WidgetLink.allCases.count)
    }

    func testAnyOtherAddressIsIgnored() throws {
        let scheme = WidgetLink.scheme
        let router = AppShortcutRouter()
        for text in ["\(scheme)://open/", "\(scheme)://open/inbox", "\(scheme)://open/allowance/", "\(scheme)://open/allowance?amount=5",
                     "\(scheme)://open/allowance#x", "\(scheme)://open//allowance", "\(scheme)://OPEN/allowance", "\(scheme)://open/Allowance",
                     "\(scheme)://user@open/allowance", "\(scheme)://open:80/allowance", "\(scheme)://open/%61llowance", "\(scheme):open/allowance",
                     "TALLYSEAM-WIDGET://open/allowance", "tallyseam://open/allowance", "file:///open/allowance", "\(scheme)://open/allowance/../rings"] {
            let url = try XCTUnwrap(URL(string: text), text)
            XCTAssertFalse(ScreenEntryPoints.open(url, router: router, now: now), text)
        }
        XCTAssertNil(router.pending)
    }

    func testARequestFromAWidgetWaitsLikeAnyOther() {
        let router = AppShortcutRouter()
        ScreenEntryPoints.open(WidgetLink.rings.url, router: router, now: now)
        XCTAssertEqual(router.pending, .rings, "kept while TallySeam is locked")
        XCTAssertNil(router.take(now: now.addingTimeInterval(AppShortcutRouter.freshness + 1)), "but not for ever")
    }

    // MARK: Control Center

    func testEachButtonOpensItsScreen() async throws {
        let screens: [(TallySeamScreen, AppShortcutDestination)] = [
            (.addExpense, .addExpense), (.addIncome, .addIncome), (.scanReceipt, .scanReceipt), (.reviewToday, .dailyTally), (.inbox, .inbox),
            (.allowance, .allowance), (.rings, .rings),
        ]
        XCTAssertEqual(Set(screens.map(\.0)), Set(TallySeamScreen.allCases), "every screen is covered")
        XCTAssertEqual(Set(TallySeamScreen.caseDisplayRepresentations.keys), Set(TallySeamScreen.allCases), "every screen has a name")
        let router = AppShortcutRouter()
        ScreenEntryPoints.install(router: router)
        defer { ScreenHandOff.handler = nil }
        for (screen, destination) in screens {
            _ = try await OpenScreenIntent(screen).perform()
            XCTAssertEqual(router.pending, destination)
        }
    }

    func testAButtonPressedBeforeTallySeamIsReadyIsNotLost() {
        ScreenHandOff.handler = nil
        ScreenHandOff.open(.addIncome)
        ScreenHandOff.open(.inbox)
        XCTAssertEqual(ScreenHandOff.waiting, .inbox, "only the newest")
        let router = AppShortcutRouter()
        ScreenEntryPoints.install(router: router)
        defer { ScreenHandOff.handler = nil }
        XCTAssertEqual(router.pending, .inbox)
        XCTAssertNil(ScreenHandOff.waiting)
    }

    /// The names in the preview are the names in Control Center, and there is nothing else to see in either.
    func testTheButtonsHaveNoFigures() {
        XCTAssertEqual(TallySeamScreen.controls.map(\.title),
                       ["Add Expense", "Add Income", "Scan Receipt", "Review Today", "Financial Inbox", "Daily Allowance"])
        XCTAssertEqual(Set(TallySeamScreen.allCases.map(\.symbol)).count, TallySeamScreen.allCases.count, "told apart without reading")
    }
}
