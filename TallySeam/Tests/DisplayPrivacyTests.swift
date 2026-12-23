import SwiftUI
import XCTest
@testable import TallySeam

/// Hidden amounts: the two choices are apart, remembered, and leave nothing to work the amount out from.
@MainActor
final class DisplayPrivacyTests: XCTestCase {
    private var suite = ""
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        suite = "DisplayPrivacyTests.\(UUID().uuidString)"
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
    }

    override func tearDownWithError() throws { defaults.removePersistentDomain(forName: suite) }

    func testAmountsAreShownUntilTheyAreHidden() {
        let p = DisplayPrivacy(defaults: defaults)
        XCTAssertFalse(p.hidesIncome)
        XCTAssertFalse(p.hidesNetWorth)
        XCTAssertFalse(p.hidesInBackground)
    }

    func testIncomeAndNetWorthAreHiddenApartAndRemembered() throws {
        defaults.set(true, forKey: DisplayPrivacy.hideIncomeKey)
        let next = DisplayPrivacy(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        XCTAssertTrue(next.hidesIncome)
        XCTAssertFalse(next.hidesNetWorth)
    }

    func testLeavingTheAppHidesBothOnlyWhenAskedTo() {
        let p = DisplayPrivacy(defaults: defaults)
        p.appDidEnterBackground()
        XCTAssertFalse(p.hidesIncome || p.hidesNetWorth)
        defaults.set(true, forKey: DisplayPrivacy.hideInBackgroundKey)
        p.appDidEnterBackground()
        XCTAssertTrue(p.hidesIncome && p.hidesNetWorth)
        p.reset()
        XCTAssertFalse(p.hidesIncome || p.hidesNetWorth || p.hidesInBackground)
    }

    /// iOS says so while TallySeam still runs, whatever the views are doing.
    func testTheBackgroundNotificationHidesAmountsOnItsOwn() {
        let center = NotificationCenter()
        let p = DisplayPrivacy(defaults: defaults)
        PrivacyShield.hideAmountsInBackground(center, privacy: p)
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertFalse(p.hidesIncome || p.hidesNetWorth, "only for someone who chose it")
        defaults.set(true, forKey: DisplayPrivacy.hideInBackgroundKey)
        center.post(name: UIApplication.willResignActiveNotification, object: nil)
        XCTAssertFalse(p.hidesIncome || p.hidesNetWorth, "a glance at Control Center isn't leaving")
        center.post(name: UIApplication.didEnterBackgroundNotification, object: nil)
        XCTAssertTrue(p.hidesIncome && p.hidesNetWorth)
    }

    func testTheMaskSaysNothingAboutTheAmount() {
        XCTAssertEqual(DisplayPrivacy.text("$1.00", hidden: true), DisplayPrivacy.text("-€1,234,567.00", hidden: true))
        XCTAssertNil(DisplayPrivacy.mask.rangeOfCharacter(from: .decimalDigits))
        XCTAssertEqual(DisplayPrivacy.text("$1.00", hidden: false), "$1.00")
        func fail() -> String { XCTFail("A hidden amount isn't even worked out."); return "" }
        XCTAssertEqual(DisplayPrivacy.text(fail(), hidden: true), DisplayPrivacy.mask)
        XCTAssertEqual(DisplayPrivacy.spoken(fail(), hidden: true), "hidden")
    }

    func testTheEyeSaysWhatItDoes() {
        XCTAssertEqual(PrivacyEyeButton.label("Income", isHidden: true), "Income, hidden. Show income.")
        XCTAssertEqual(PrivacyEyeButton.label("Net worth", isHidden: true), "Net worth, hidden. Show net worth.")
        XCTAssertEqual(PrivacyEyeButton.label("Income", isHidden: false), "Hide income")
    }

    // MARK: What income could be worked out from

    func testTheCashFlowTableLeavesIncomeOut() {
        let flow = MonthlyFlow(monthStart: Date(timeIntervalSince1970: 1_760_000_000), incomeMinorUnits: 512_345, expenseMinorUnits: 98_765)
        let shown = MonthlyCashFlowChart.tableRows([flow], currencyCode: "USD", hidesIncome: false)
        let hidden = MonthlyCashFlowChart.tableRows([flow], currencyCode: "USD", hidesIncome: true)
        XCTAssertTrue(shown[0].value.contains(CurrencyMath.format(512_345, currencyCode: "USD")))
        XCTAssertFalse(hidden[0].value.contains(CurrencyMath.format(512_345, currencyCode: "USD")))
        XCTAssertFalse(hidden[0].value.contains("+"))
        XCTAssertTrue(hidden[0].value.contains(CurrencyMath.format(98_765, currencyCode: "USD")), "Expenses stay visible.")
    }

    // MARK: Net worth

    private var overview: NetWorthOverview {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let snapshots = [
            SnapshotBalances(month: 202610, currencyCode: "USD", cashMinorUnits: 10_000, bankMinorUnits: 200_000, investmentsMinorUnits: 50_000,
                             creditCardDebtMinorUnits: 30_000, recordedAt: calendar.date(from: DateComponents(year: 2026, month: 10, day: 5))!),
            SnapshotBalances(month: 202611, currencyCode: "USD", cashMinorUnits: 12_345, bankMinorUnits: 234_567, investmentsMinorUnits: 60_000,
                             creditCardDebtMinorUnits: 45_678, recordedAt: calendar.date(from: DateComponents(year: 2026, month: 11, day: 5))!),
        ]
        return NetWorthOverview.make(snapshots: snapshots, holdings: [], ledger: .empty, currencyCode: "USD",
                                     now: calendar.date(from: DateComponents(year: 2026, month: 11, day: 20))!, calendar: calendar)
    }

    func testTheNetWorthCardUsesTheOverviewsOwnFigures() {
        let o = overview
        let text = NetWorthText(overview: o, isHidden: false)
        XCTAssertEqual(o.assets.compactMap(\.minorUnits).reduce(0, +), o.assetsMinorUnits, "The parts add up to the assets.")
        XCTAssertEqual(o.liabilities.compactMap(\.minorUnits).reduce(0, +), o.liabilitiesMinorUnits, "The parts add up to the liabilities.")
        XCTAssertEqual(o.assetsMinorUnits - o.liabilitiesMinorUnits, o.netWorthMinorUnits)
        XCTAssertEqual(text.money(o.netWorthMinorUnits), CurrencyMath.format(261_234, currencyCode: "USD"))
        XCTAssertEqual(text.signed(o.latestChange?.minorUnits ?? 0), "+" + CurrencyMath.format(31_234, currencyCode: "USD"))
    }

    func testAPartNeverGivenIsNotAZero() throws {
        let text = NetWorthText(overview: overview, isHidden: false)
        let loans = try XCTUnwrap(overview.liabilities.first { $0.component == .loans })
        XCTAssertNil(loans.minorUnits)
        XCTAssertEqual(text.amount(loans), "None added")
    }

    func testHiddenNetWorthLeavesNoFigureOrSign() {
        let o = overview
        let text = NetWorthText(overview: o, isHidden: true)
        var said = [text.money(o.netWorthMinorUnits), text.money(-5), text.signed(-31_234), text.signed(31_234)]
        said += (o.assets + o.liabilities).map(text.amount)
        said += [text.spoken(o.netWorthMinorUnits), text.spokenSigned(-31_234)] + (o.assets + o.liabilities).map(text.spokenAmount)
        for line in said {
            XCTAssertNil(line.rangeOfCharacter(from: CharacterSet.decimalDigits.union(CharacterSet(charactersIn: "$+-−"))), line)
        }
        XCTAssertEqual(text.signed(-31_234), text.signed(31_234))
    }
}
