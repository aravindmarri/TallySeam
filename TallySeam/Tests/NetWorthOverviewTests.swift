import Foundation
import Testing
@testable import TallySeam

/// The one source of Home's net worth and the Net Worth screen (2.2). Synthetic data only.
struct NetWorthOverviewTests {
    private let calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/New_York")!
        return c
    }()

    private func at(_ y: Int, _ m: Int, _ d: Int) -> Date { calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    private var now: Date { at(2026, 12, 21) }

    private func snapshot(_ month: Int, cash: Int64 = 0, bank: Int64 = 0, investments: Int64 = 0, cards: Int64 = 0, currency: String = "USD") -> SnapshotBalances {
        SnapshotBalances(month: month, currencyCode: currency, cashMinorUnits: cash, bankMinorUnits: bank, investmentsMinorUnits: investments,
                         creditCardDebtMinorUnits: cards, recordedAt: at(month / 100, month % 100, 1))
    }

    private func holding(_ price: Int64, currency: String = "USD") -> InvestmentHolding {
        InvestmentHolding(id: UUID(), ticker: "TST", name: "Test Fund", kind: .etf, shareMicros: 10_000_000, purchasePriceMinorUnits: price,
                          currentPriceMinorUnits: price, currencyCode: currency, priceUpdatedAt: at(2026, 12, 10))
    }

    private func ledger(card: Int64? = nil, loan: Int64? = nil, lent: Int64? = nil, borrowed: Int64? = nil, currency: String = "USD") -> LiabilityLedger {
        var l = LiabilityLedger()
        func add(_ kind: LoanKind, _ balance: Int64) {
            let r = LoanRecord(name: "Loan", kind: kind, currencyCode: currency, createdAt: now)
            l.loans.append(r)
            l.events.append(LoanBalanceEventRecord(loanId: r.id, date: at(2026, 12, 1), kind: .reportedBalance, amountMinorUnits: balance, createdAt: now))
        }
        if let card { add(.creditCard, card) }
        if let loan { add(.auto, loan) }
        if let lent { l.debts.append(PersonalDebtRecord(direction: .lent, counterparty: "Sam", originalMinorUnits: lent, currencyCode: currency, date: now, createdAt: now)) }
        if let borrowed { l.debts.append(PersonalDebtRecord(direction: .borrowed, counterparty: "Lee", originalMinorUnits: borrowed, currencyCode: currency, date: now, createdAt: now)) }
        return l
    }

    private func make(_ s: [SnapshotBalances] = [], _ h: [InvestmentHolding] = [], _ l: LiabilityLedger = LiabilityLedger(), currency: String = "USD") -> NetWorthOverview {
        NetWorthOverview.make(snapshots: s, holdings: h, ledger: l, currencyCode: currency, now: now, calendar: calendar)
    }

    @Test func theTotalIsTheSumOfItsLines() {
        let o = make([snapshot(202612, cash: 5_000, bank: 200_000, investments: 1, cards: 30_000)], [holding(1_000)], ledger(loan: 90_000, lent: 7_000, borrowed: 2_000))
        #expect(o.assets.compactMap(\.minorUnits).reduce(0, +) == o.assetsMinorUnits)
        #expect(o.liabilities.compactMap(\.minorUnits).reduce(0, +) == o.liabilitiesMinorUnits)
        #expect(o.netWorthMinorUnits == 5_000 + 200_000 + 10_000 + 7_000 - 30_000 - 90_000 - 2_000)
        #expect(o.netWorthMinorUnits == o.assetsMinorUnits - o.liabilitiesMinorUnits)
        #expect(o.usesLiveHoldings, "Holdings replace the investments a check-in reported, they aren't added to them")
        #expect(o.gaps.count == 1, "Money lent and borrowed after the check-in isn't in its cash yet")
        #expect(!o.isCheckInDue)
    }

    /// Lending 500.00 after a check-in adds what is owed while the bank balance is still the old one.
    @Test func moneyMovedAfterTheCheckInIsPointedOut() {
        let after = make([snapshot(202612, cash: 0, bank: 1_000_000)], [], ledger(lent: 50_000))
        #expect(after.netWorthMinorUnits == 1_050_000)
        #expect(after.movedSinceCheckIn && after.gaps.count == 1)
        var before = ledger(lent: 50_000)
        before.debts[0].date = at(2026, 11, 1)
        #expect(make([snapshot(202612, cash: 0, bank: 1_000_000)], [], before).gaps.isEmpty)
        #expect(make([snapshot(202612, cash: 0, bank: 1_000_000)], [], ledger(loan: 90_000)).gaps.isEmpty)
    }

    @Test func whatWasNeverGivenIsNotZero() {
        let nothing = make()
        #expect(nothing.isEmpty)
        #expect(nothing.gaps.isEmpty)
        #expect(nothing.assets.first?.minorUnits == nil)
        let onlyHoldings = make([], [holding(1_000)])
        #expect(!onlyHoldings.isEmpty)
        #expect(onlyHoldings.assets.map(\.minorUnits) == [nil, nil, 10_000, nil])
        #expect(onlyHoldings.liabilities.map(\.minorUnits) == [nil, nil, nil], "No loan or debt was recorded, which isn't the same as owing zero")
        #expect(onlyHoldings.liabilities.first?.minorUnits == nil)
        #expect(onlyHoldings.gaps == ["Cash, bank and card balances haven't been added yet."])
        #expect(onlyHoldings.isCheckInDue)
        let zero = make([snapshot(202612)])
        #expect(!zero.isEmpty, "A check-in of zero is an answer")
        #expect(zero.netWorthMinorUnits == 0)
        #expect(zero.assets.first?.minorUnits == 0)
        #expect(make([], [], ledger(loan: 0)).liabilities.map(\.minorUnits) == [nil, 0, nil], "A loan paid down to zero is an answer")
    }

    @Test func debtCanMakeItNegative() {
        let o = make([snapshot(202611, bank: 10_000, cards: 50_000)])
        #expect(o.netWorthMinorUnits == -40_000)
        #expect(o.isCheckInDue)
    }

    @Test func cardDebtIsCountedOnce() {
        let reported = make([snapshot(202612, cards: 30_000)], [], ledger(card: 30_000))
        #expect(reported.liabilitiesMinorUnits == 30_000)
        #expect(reported.gaps.count == 1)
        let tracked = make([], [], ledger(card: 30_000))
        #expect(tracked.liabilities.first?.minorUnits == 30_000)
        #expect(tracked.netWorthMinorUnits == -30_000)
    }

    @Test func currenciesNeverMix() {
        let s = [snapshot(202612, bank: 10_000), snapshot(202612, bank: 99_999, currency: "EUR")]
        let usd = make(s, [holding(1_000, currency: "EUR")], ledger(loan: 5_000, currency: "EUR"))
        #expect(usd.netWorthMinorUnits == 10_000)
        #expect(!usd.usesLiveHoldings)
        #expect(usd.gaps.contains { $0.contains("EUR") })
        #expect(make(s, currency: "EUR").netWorthMinorUnits == 99_999)
        #expect(make(s, currency: "JPY").isEmpty)
    }

    @Test func pastMonthsStayAsTheyWereReported() {
        let s = [snapshot(202612, bank: 30_000, investments: 500), snapshot(202610, bank: 10_000), snapshot(202611, bank: 25_000, cards: 1_000)]
        let o = make(s, [holding(9_000)], ledger(loan: 70_000))
        #expect(o.history.map(\.month) == [202610, 202611, 202612])
        #expect(o.history.map(\.netWorthMinorUnits) == [10_000, 24_000, 30_500], "Today's prices and loans never rewrite a month")
        #expect(o.latestChange?.minorUnits == 6_500)
        #expect(make([s[0]]).latestChange == nil)
    }
}
