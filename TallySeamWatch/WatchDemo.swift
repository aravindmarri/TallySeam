#if DEBUG
import Foundation

/// Debug builds only: `--tallyseam-watch-demo=<state>` opens the watch app in one state with made-up figures, for the
/// pictures tools/ci_watch_screens.sh takes. Nothing is read from disk, written, sent or received then.
/// None of this file is in a Release build.
enum WatchDemo: String, CaseIterable {
    case home
    /// Amounts hidden, as the watch starts out.
    case homeHidden = "home-dark-hidden"
    case overToday = "home-over"
    /// Private Progress: nothing about money.
    case homeProgress = "home-progress"
    /// Actions only, as with the app lock on.
    case locked, empty
    case outOfDate = "stale"
    case captureExpense = "capture-expense"
    case captureIncome = "capture-income"
    case keypad
    /// The iPhone confirmed it.
    case sent
    /// The iPhone is out of reach.
    case waiting
    case failed
    case pending
    case complications
    /// The same with actions only.
    case complicationsPrivate = "complications-private"

    static let argument = "--tallyseam-watch-demo="

    static let requested: WatchDemo? = ProcessInfo.processInfo.arguments.first { $0.hasPrefix(argument) }
        .flatMap { WatchDemo(rawValue: String($0.dropFirst(argument.count))) }

    private static let paymentId = UUID(uuidString: "00000000-0000-4000-8000-000000000001") ?? UUID()

    var path: [WatchRoute] {
        switch self {
        case .home, .homeHidden, .homeProgress, .overToday, .locked, .empty, .outOfDate: []
        case .keypad: [.amount(isIncome: false)]
        case .captureExpense: [.amount(isIncome: false), .details(isIncome: false, amountText: "12.50")]
        case .captureIncome: [.amount(isIncome: true), .details(isIncome: true, amountText: "240")]
        case .sent, .waiting, .failed: [.delivery(Self.paymentId)]
        case .pending: [.outbox]
        case .complications, .complicationsPrivate: [.complications]
        }
    }

    /// What is on the keypad already.
    var typed: WatchAmountEntry? {
        let text: String
        switch self {
        case .keypad, .captureExpense: text = "12.50"
        case .captureIncome: text = "240"
        default: return nil
        }
        var entry = WatchAmountEntry(fractionDigits: 2)
        for key in text { entry.type(key) }
        return entry
    }

    var note: String {
        switch self {
        case .captureExpense: "Lunch"
        case .captureIncome: "Bike sold"
        default: ""
        }
    }

    @MainActor
    func makeModel() -> WatchSessionModel {
        WatchSessionModel(demoGlance: glance, outbox: outbox, currency: "USD")
    }

    private var outbox: WatchOutbox {
        let now = Date.now
        func capture(_ id: UUID, _ amount: String, _ note: String, income: Bool = false, minutes: Double) -> WatchCapture {
            WatchCapture(id: id, createdAt: now.addingTimeInterval(-minutes * 60), isIncome: income, amountText: amount, currencyCode: "USD", note: note)
        }
        var o = WatchOutbox()
        switch self {
        case .sent, .waiting, .failed:
            _ = o.add(capture(Self.paymentId, "12.50", "Lunch", minutes: 0), now: now)
            if self == .sent { o.apply(WatchReceipt(id: Self.paymentId, outcome: .inInbox), now: now) }
            if self == .failed { o.handedOver(Self.paymentId, succeeded: false, now: now) }
        case .pending:
            let ids = [UUID(), UUID(), UUID()]
            _ = o.add(capture(ids[0], "4.20", "Coffee", minutes: 95), now: now)
            _ = o.add(capture(ids[1], "240", "Bike sold", income: true, minutes: 40), now: now)
            _ = o.add(capture(ids[2], "12.50", "Lunch", minutes: 2), now: now)
            o.apply(WatchReceipt(id: ids[0], outcome: .inInbox), now: now)
            o.apply(WatchReceipt(id: ids[1], outcome: .received), now: now)
        default: break
        }
        return o
    }

    private var glance: TallyGlance? {
        if self == .empty { return nil }
        var g = Self.sample
        switch self {
        case .homeHidden: g.privacy = .status
        case .homeProgress: g.privacy = .progress
        case .overToday:
            g.allowance?.status = "overToday"
            g.allowance?.leftTodayMinorUnits = -860
        case .locked: g.appLockOn = true
        case .outOfDate: g.day = "2020-01-01"
        default: break
        }
        return g.applyingPrivacyRules()
    }

    /// Made up.
    static var sample: TallyGlance {
        var g = TallyGlance.placeholder(now: .now)
        g.day = TallyGlance.dayString(for: .now, calendar: .current)
        g.amountsShown = true
        g.privacy = .amounts
        g.allowance = TallyGlance.Allowance(currencyCode: "USD", status: "onTrack", daysLeft: 12, leftTodayMinorUnits: 3_140, dailyAllowanceMinorUnits: 4_200)
        g.rings = [
            TallyGlance.Ring(id: "dailyReview", title: "Daily Review", symbol: "sun.horizon.fill", completed: 4, total: 5, isComplete: false),
            TallyGlance.Ring(id: "statementReconciliation", title: "Statements", symbol: "doc.text.magnifyingglass", completed: 1, total: 2, isComplete: false),
            TallyGlance.Ring(id: "balanceReview", title: "Balance Check-In", symbol: "scalemass.fill", completed: 1, total: 1, isComplete: true),
        ]
        g.inboxCount = 3
        g.review = TallyGlance.Review(state: .open, streak: 4)
        return g
    }
}
#endif
