import Foundation

/// Everything Home's Net Worth card and the Net Worth screen show, worked out once and in one place, so the two can
/// never disagree. It adds nothing of its own to the maths: the amounts come from `NetWorth` (the latest check-in with
/// today's holdings) and `NetWorthStatement` (loans, money borrowed and money owed to the person). One currency; others
/// are left out and named, never converted.
struct NetWorthOverview: Equatable, Sendable {
    /// What is in the total and where its number comes from.
    enum Component: String, CaseIterable, Identifiable, Sendable {
        case cash, bank, investments, owedToYou
        case cards, loans, borrowed

        var id: String { rawValue }
        var isAsset: Bool { [.cash, .bank, .investments, .owedToYou].contains(self) }

        var title: String {
            switch self {
            case .cash: "Cash"
            case .bank: "Bank accounts"
            case .investments: "Investments"
            case .owedToYou: "Owed to you"
            case .cards: "Credit cards"
            case .loans: "Loans"
            case .borrowed: "Borrowed from people"
            }
        }

        var symbol: String {
            switch self {
            case .cash: "banknote.fill"
            case .bank: "building.columns.fill"
            case .investments: "chart.line.uptrend.xyaxis"
            case .owedToYou: "person.2.fill"
            case .cards: "creditcard.fill"
            case .loans: "doc.text.fill"
            case .borrowed: "arrow.down.left.circle.fill"
            }
        }
    }

    struct Line: Equatable, Sendable, Identifiable {
        var component: Component
        /// nil when the person hasn't given it yet. It is never shown as a confirmed zero.
        var minorUnits: Int64?
        var id: String { component.rawValue }
    }

    /// One month's check-in: the figures reported then, unchanged by anything recorded later.
    struct Month: Equatable, Sendable, Identifiable {
        var month: Int
        var date: Date
        var netWorthMinorUnits: Int64
        var assetsMinorUnits: Int64
        var liabilitiesMinorUnits: Int64
        var id: Int { month }
    }

    var currencyCode: String
    var statement: NetWorthStatement
    /// When cash, bank and card balances were last reported.
    var lastCheckIn: Date?
    /// Investments come from today's holdings instead of the check-in.
    var usesLiveHoldings: Bool
    /// The oldest price among those holdings.
    var oldestPriceDate: Date?
    /// Open loans exist, even when none of them has a balance in this currency.
    var hasLoans: Bool
    /// Loans and debts there is a record of. A part outside it is "not added", never a zero.
    var recorded: Set<Component>
    var isCheckInDue: Bool
    /// Oldest first.
    var history: [Month]
    /// Money moved on a loan or between people after the last check-in, so cash and bank balances don't show it yet.
    var movedSinceCheckIn = false

    var netWorthMinorUnits: Int64 { statement.netWorthMinorUnits }
    var assetsMinorUnits: Int64 { statement.assetsMinorUnits }
    var liabilitiesMinorUnits: Int64 { statement.liabilitiesMinorUnits }
    /// Check-in cards, or card loans when no check-in reports card debt. Never both.
    var cardDebtMinorUnits: Int64 { statement.base.creditCardDebtMinorUnits.addingClamped(statement.cardLoansMinorUnits) }

    /// Nothing has been added at all, so there is no net worth to state.
    var isEmpty: Bool { lastCheckIn == nil && !usesLiveHoldings && !statement.includesLiabilities && !hasLoans }

    /// Assets in the order they are listed. What was never given is nil.
    var assets: [Line] {
        let known = lastCheckIn != nil
        return [Line(component: .cash, minorUnits: known ? statement.base.cashMinorUnits : nil),
                Line(component: .bank, minorUnits: known ? statement.base.bankMinorUnits : nil),
                Line(component: .investments, minorUnits: known || usesLiveHoldings ? statement.base.investmentsMinorUnits : nil),
                Line(component: .owedToYou, minorUnits: ifRecorded(.owedToYou, statement.receivablesMinorUnits))]
    }

    var liabilities: [Line] {
        [Line(component: .cards, minorUnits: lastCheckIn != nil || statement.cardLoansMinorUnits > 0 ? cardDebtMinorUnits : nil),
         Line(component: .loans, minorUnits: ifRecorded(.loans, statement.loansMinorUnits)),
         Line(component: .borrowed, minorUnits: ifRecorded(.borrowed, statement.borrowedMinorUnits))]
    }

    private func ifRecorded(_ part: Component, _ minor: Int64) -> Int64? { minor != 0 || recorded.contains(part) ? minor : nil }

    /// What the total is missing, in plain words. Empty when everything it needs was given.
    var gaps: [String] {
        guard !isEmpty else { return [] }
        var out: [String] = []
        if lastCheckIn == nil {
            out.append(usesLiveHoldings ? "Cash, bank and card balances haven't been added yet." : "Cash, bank, investment and card balances haven't been added yet.")
        }
        if movedSinceCheckIn {
            out.append("Loans or money between people changed after your last check-in. Cash and bank balances don't include that yet, so check in again to bring them in line.")
        }
        return out + statement.warnings
    }

    /// The change between the two latest check-ins, like for like: cash, bank, investments and cards as reported.
    var latestChange: (minorUnits: Int64, from: Month, to: Month)? {
        guard history.count >= 2 else { return nil }
        let from = history[history.count - 2], to = history[history.count - 1]
        return (to.netWorthMinorUnits.subtractingClamped(from.netWorthMinorUnits), from, to)
    }

    static func make(snapshots: [SnapshotBalances], holdings: [InvestmentHolding], ledger: LiabilityLedger, currencyCode: String, now: Date,
                     calendar: Calendar) -> NetWorthOverview {
        let mine = snapshots.filter { $0.currencyCode == currencyCode }.sorted { $0.month < $1.month }
        let held = holdings.filter { $0.currencyCode == currencyCode }
        let live = held.isEmpty ? nil : InvestmentMath.portfolio(held, currencyCode: currencyCode).currentValueMinorUnits
        let base = NetWorth.current(latest: mine.last, holdingsValueMinorUnits: live)
        var recorded: Set<Component> = []
        if ledger.debts.contains(where: { $0.direction == .lent && $0.currencyCode == currencyCode }) { recorded.insert(.owedToYou) }
        if ledger.debts.contains(where: { $0.direction == .borrowed && $0.currencyCode == currencyCode }) { recorded.insert(.borrowed) }
        if ledger.loans.contains(where: { $0.currencyCode == currencyCode && $0.kind != .creditCard && ledger.balance(of: $0, asOf: now, calendar: calendar) != nil }) {
            recorded.insert(.loans)
        }
        let lastCheckIn = mine.last?.recordedAt
        var moved = false
        if let last = lastCheckIn {
            let debts = Set(ledger.debts.filter { $0.currencyCode == currencyCode }.map(\.id)), loans = Set(ledger.loans.filter { $0.currencyCode == currencyCode }.map(\.id))
            moved = ledger.debts.contains { debts.contains($0.id) && $0.date > last && $0.date <= now }
                || ledger.debtEntries.contains { debts.contains($0.debtId) && $0.date > last && $0.date <= now }
                || ledger.payments.contains { loans.contains($0.payment.loanId) && $0.date > last && $0.date <= now }
        }
        return NetWorthOverview(
            currencyCode: currencyCode,
            statement: NetWorthStatement.make(base: base, currencyCode: currencyCode, ledger: ledger, now: now, calendar: calendar),
            lastCheckIn: lastCheckIn, usesLiveHoldings: live != nil, oldestPriceDate: held.map(\.priceUpdatedAt).min(),
            hasLoans: ledger.loans.contains { $0.status.isOpen && $0.currencyCode == currencyCode },
            recorded: recorded,
            isCheckInDue: SnapshotMonth.isCheckInDue(today: now, recordedMonths: Set(mine.map(\.month)), calendar: calendar),
            history: mine.compactMap { s in
                guard let date = SnapshotMonth.date(for: s.month, calendar: calendar) else { return nil }
                let n = NetWorth(s)
                return Month(month: s.month, date: date, netWorthMinorUnits: n.netWorthMinorUnits, assetsMinorUnits: n.assetsMinorUnits,
                             liabilitiesMinorUnits: n.liabilitiesMinorUnits)
            }, movedSinceCheckIn: moved)
    }
}
