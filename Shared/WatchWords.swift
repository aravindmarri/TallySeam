import Foundation

// What the watch app says and shows, apart from how it looks. Foundation only, so it's tested with the iPhone app.

/// What TallySeam's first screen on the watch shows.
enum WatchHome: Equatable, Sendable {
    /// Nothing came from the iPhone yet, sharing is off, or everything was deleted.
    case empty
    /// Actions only: TallySeam's app lock is on, or the person wants it so. The watch knows nothing else.
    case actionsOnly
    /// What the watch has doesn't cover today, so its figures aren't shown.
    case outOfDate
    case today(TallyGlance)

    static func current(_ glance: TallyGlance?, today: String) -> WatchHome {
        guard let glance = glance?.applyingPrivacyRules() else { return .empty }
        if glance.appLockOn { return .actionsOnly }
        guard !glance.day.isEmpty else { return .empty }
        if glance.level == .maximum { return .actionsOnly }
        // What the iPhone sent also holds the next two days, so the watch can show them before the iPhone is opened again.
        guard let shown = glance.on(today) else { return .outOfDate }
        return .today(shown)
    }
}

/// Today's allowance in words. An amount only when the iPhone sent one, which it does only with Show Amounts chosen for the watch.
struct WatchAllowanceWords: Equatable, Sendable {
    enum Tone: Sendable { case onTrack, overToday, budgetUsedUp }

    var tone: Tone
    /// Without its sign: the headline says which way it goes.
    var amount: String?
    var headline: String
    var detail: String
    var spoken: String

    init(_ a: TallyGlance.Allowance) {
        let detail = a.daysLeft == 1 ? "Last day of the month" : "\(a.daysLeft) days left this month"
        let amount: String?
        let headline: String
        switch a.status {
        case "overToday":
            tone = .overToday
            amount = a.leftTodayMinorUnits.map { Self.money($0.magnitude, a.currencyCode) }
            headline = amount == nil ? "Over today's allowance" : "over today's allowance"
        case "budgetUsedUp":
            tone = .budgetUsedUp
            amount = nil
            headline = "Budget used up"
        default:
            tone = .onTrack
            amount = a.leftTodayMinorUnits.map { Self.money($0.magnitude, a.currencyCode) }
            headline = if amount != nil { "left to spend today" } else {
                switch a.spentTenths ?? 0 {
                case 10...: AllowanceFace.reached
                case AllowanceFace.closeTenths...: AllowanceFace.gettingClose
                default: "On track today"
                }
            }
        }
        self.amount = amount
        self.headline = headline
        self.detail = detail
        spoken = "Daily Allowance. " + [amount, headline].compactMap { $0 }.joined(separator: " ") + ". " + detail
    }

    /// The symbol beside the headline, so the state never depends on its colour.
    var symbol: String {
        switch tone {
        case .onTrack: switch headline {
            case AllowanceFace.reached: "equal.circle.fill"
            case AllowanceFace.gettingClose: "exclamationmark.circle"
            default: "checkmark.circle.fill"
            }
        case .overToday: "exclamationmark.circle.fill"
        case .budgetUsedUp: "exclamationmark.triangle.fill"
        }
    }

    /// Written exactly as the app writes it.
    static func money(_ magnitude: UInt64, _ code: String) -> String {
        var value = Decimal(magnitude)
        for _ in 0..<CurrencyDecimals.count(for: code) { value /= 10 }
        return value.formatted(.currency(code: code))
    }
}

/// Why there is no allowance: TallySeam couldn't read its records, or there is no budget yet.
struct WatchNoAllowanceWords: Equatable, Sendable {
    var headline: String
    var detail: String
    var spoken: String { "Daily Allowance. \(headline). \(detail)" }

    init(_ glance: TallyGlance) {
        if glance.allowanceUnavailable == true {
            headline = GlanceMessage.allowanceUnavailable
            detail = "Open TallySeam on your iPhone to try again."
        } else {
            headline = "No daily allowance yet"
            detail = "Set an overall monthly budget on your iPhone."
        }
    }
}

enum WatchRingWords {
    static func count(_ ring: TallyGlance.Ring) -> String {
        guard let completed = ring.completed, let total = ring.total else { return "Not started" }
        return ring.isComplete ? "Done" : "\(completed) of \(total)"
    }

    static func spoken(_ rings: [TallyGlance.Ring]) -> String {
        "Tally Rings. " + rings.map { "\($0.title), \(count($0).lowercased())" }.joined(separator: ". ")
    }
}

/// What the watch says about a payment on its way. Never more than the iPhone confirmed.
struct WatchDeliveryWords: Equatable, Sendable {
    var title: String
    var detail: String
    var symbol: String

    init(_ item: WatchOutboxItem) {
        switch item.state {
        case .waiting where item.lastTryFailed:
            title = "Not sent yet"
            detail = "It's kept on your watch. Bring your iPhone near, then try again."
            symbol = "exclamationmark.arrow.circlepath"
        case .waiting:
            title = "Waiting for your iPhone"
            detail = "It goes out when your iPhone is near. You can close TallySeam."
            symbol = "clock"
        case .sent:
            title = "Sent"
            detail = "Your iPhone hasn't confirmed it yet."
            symbol = "arrow.up.circle"
        case .received:
            title = "On your iPhone"
            detail = "It goes into the Financial Inbox when you open TallySeam there."
            symbol = "iphone"
        case .inInbox:
            title = "In your Financial Inbox"
            detail = "Not recorded until you finish it on your iPhone."
            symbol = "tray.and.arrow.down.fill"
        case .refused:
            title = "Couldn't be sent"
            detail = "It waited too long or couldn't be read. Enter it in TallySeam on your iPhone."
            symbol = "xmark.circle"
        }
    }

    /// The line above it: "Expense: Lunch". With TallySeam's app lock on, or with actions only, just the kind; the amount
    /// only when amounts are shown on the watch.
    static func name(of capture: WatchCapture, glance: TallyGlance?) -> String {
        let kind = capture.isIncome ? "Income" : "Expense"
        if let glance, glance.level == .maximum || glance.lockIsOn == true { return kind }
        let amount = glance?.amountsShown == true && !capture.amountText.isEmpty ? "\(capture.amountText) \(capture.currencyCode)" : ""
        let wording = [amount, capture.note].filter { !$0.isEmpty }.joined(separator: ", ")
        return wording.isEmpty ? kind : "\(kind): \(wording)"
    }

    /// "2 on their way", for the first screen. nil when everything is settled.
    static func summary(_ outbox: WatchOutbox) -> String? {
        let waiting = outbox.unsettled.count
        let refused = outbox.items.filter { $0.state == .refused }.count
        if waiting > 0 { return waiting == 1 ? "1 not on your iPhone yet" : "\(waiting) not on your iPhone yet" }
        if refused > 0 { return refused == 1 ? "1 couldn't be sent" : "\(refused) couldn't be sent" }
        return nil
    }
}
