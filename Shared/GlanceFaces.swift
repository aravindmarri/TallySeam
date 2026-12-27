import Foundation

// What the widgets say, in words and numbers, without how it looks. Foundation only, shared by the app (previews), the
// iPhone widget extension and the Apple Watch, and tested without a widget.
//
// A figure that must not be seen is never put into a face at all, so it can't reach the picture, a blurred copy of it or
// what VoiceOver reads.

/// What a widget may show at a certain moment.
enum GlanceState: Equatable, Sendable {
    /// This build has no App Group, so TallySeam can't pass anything to its widgets.
    case unavailable
    /// TallySeam hasn't written anything yet, or everything was deleted.
    case notReady
    /// Actions only: the app lock is on and nothing else was chosen for that time, TallySeam can't tell whether it is, or
    /// the person wants it so. There is nothing here to hide any more, so a widget offers its action instead of a lock.
    case actionsOnly
    /// What was written is about other days.
    case outOfDate
    /// The glance for that very day.
    case ready(TallyGlance)

    var isReady: Bool { if case .ready = self { true } else { false } }

    static func at(_ date: Date, glance: TallyGlance?, isAvailable: Bool, calendar: Calendar) -> GlanceState {
        guard isAvailable else { return .unavailable }
        guard let glance = glance?.applyingPrivacyRules(), !glance.day.isEmpty else { return .notReady }
        if glance.level == .maximum { return .actionsOnly }
        return glance.on(TallyGlance.dayString(for: date, calendar: calendar)).map(GlanceState.ready) ?? .outOfDate
    }
}

/// When a widget changes by itself: at each midnight in the time zone it is in, until its figures run out.
struct GlanceTimeline: Equatable, Sendable {
    struct Moment: Equatable, Sendable {
        var date: Date
        var state: GlanceState
    }

    var moments: [Moment]
    /// When iOS should ask again: the next midnight, so a widget follows a new time zone within the day even if nothing
    /// else reloads it.
    var askAgain: Date

    /// `followsTheDay`: also at noon and at six, for the widget whose words follow the time of day.
    static func plan(glance: TallyGlance?, isAvailable: Bool, now: Date, calendar: Calendar, followsTheDay: Bool = false) -> GlanceTimeline {
        var moments = [Moment(date: now, state: .at(now, glance: glance, isAvailable: isAvailable, calendar: calendar))]
        var midnight = nextMidnight(after: now, calendar: calendar)
        let askAgain = midnight
        // A day more than the glance holds, for the moment its figures run out.
        for _ in 0...TallyGlance.upcomingDays {
            guard case .ready = moments[moments.count - 1].state else { break }
            moments.append(Moment(date: midnight, state: .at(midnight, glance: glance, isAvailable: isAvailable, calendar: calendar)))
            midnight = nextMidnight(after: midnight, calendar: calendar)
        }
        if followsTheDay {
            let between = moments.filter(\.state.isReady).flatMap { moment in
                [DayPart.afternoon, .evening].compactMap { part -> Moment? in
                    guard let start = part.start(on: moment.date, calendar: calendar), start > moment.date else { return nil }
                    return Moment(date: start, state: moment.state)
                }
            }
            moments = (moments + between).sorted { $0.date < $1.date }
        }
        return GlanceTimeline(moments: moments, askAgain: askAgain)
    }

    /// The first moment of the next day. Where the clocks change at midnight that is 1:00, not a time that doesn't exist.
    static func nextMidnight(after date: Date, calendar: Calendar) -> Date {
        let today = calendar.startOfDay(for: date)
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) else { return date.addingTimeInterval(86_400) }
        return calendar.startOfDay(for: tomorrow)
    }
}

/// The part of the day a widget speaks to.
enum DayPart: Int, CaseIterable, Sendable {
    case morning = 0, afternoon = 12, evening = 18

    init(_ date: Date, calendar: Calendar) {
        let hour = calendar.component(.hour, from: date)
        self = hour >= Self.evening.rawValue ? .evening : (hour >= Self.afternoon.rawValue ? .afternoon : .morning)
    }

    /// nil on a day that has no such hour.
    func start(on date: Date, calendar: Calendar) -> Date? {
        calendar.date(bySettingHour: rawValue, minute: 0, second: 0, of: calendar.startOfDay(for: date))
    }
}

enum GlanceMoney {
    /// An amount without its sign, written exactly as the app writes it.
    static func text(_ magnitude: UInt64, _ code: String) -> String {
        var value = Decimal(magnitude)
        for _ in 0..<CurrencyDecimals.count(for: code) { value /= 10 }
        return value.formatted(.currency(code: code))
    }
}

/// The messages both widgets share.
enum GlanceMessage {
    static let allowanceUnavailable = "Can't be worked out now"
    static let openToTryAgain = "Open TallySeam to try again."
    static let staysInside = "What you record stays inside TallySeam."
    static let openToUpdate = "Open TallySeam to update"
    static let openToStart = "Open TallySeam to start"
    static let unavailable = "Not available in this version"
    static let whileLocked = "Hidden while locked"
}

// MARK: Daily Allowance

struct AllowanceFace: Equatable, Sendable {
    enum Tone: Sendable { case quiet, onTrack, overToday, budgetUsedUp }

    static let title = "Daily Allowance"
    static let symbol = "calendar.day.timeline.left"

    var tone = Tone.quiet
    /// Shown beside or instead of the words, so a state never depends on its colour.
    var stateSymbol: String
    /// Today's amount. nil unless amounts are shown.
    var amount: String?
    var headline: String
    /// A few words, for a line on the Lock Screen.
    var short: String
    var detail: String?
    /// "$42.00 a day". nil unless amounts are shown.
    var perDay: String?
    /// Days left in the month, today included. nil when there is nothing to say about the month.
    var daysLeft: Int?
    /// The part of today's allowance already spent, 0...1. nil unless amounts are shown.
    var spentShare: Double?
    /// The same in whole tenths, when amounts aren't shown: a bar that doesn't give the amount away.
    var spentTenths: Int?
    /// This month's budget, for the sizes that have room for it.
    var budget: BudgetFace?
    /// What VoiceOver reads. It has an amount only when `amount` has.
    var spoken: String

    /// How much of a bar is filled.
    var barShare: Double? { spentShare ?? spentTenths.map { Double($0) / 10 } }
    /// What VoiceOver reads where the budget is drawn too.
    var spokenWithBudget: String { [spoken, budget?.spoken].compactMap { $0 }.joined(separator: ". ") }

    /// `isCovered`: iOS is showing the widget to someone who hasn't unlocked the iPhone, and the person chose to hide
    /// what is sensitive then.
    init(_ state: GlanceState, isCovered: Bool = false) {
        func message(_ symbol: String, _ headline: String, _ short: String? = nil, _ detail: String? = nil) -> AllowanceFace {
            AllowanceFace(stateSymbol: symbol, headline: headline, short: short ?? headline, detail: detail,
                          spoken: [Self.title, headline, detail].compactMap { $0 }.joined(separator: ". "))
        }
        switch state {
        case .unavailable: self = message("exclamationmark.circle", GlanceMessage.unavailable)
        case .notReady: self = message("arrow.up.forward.app", GlanceMessage.openToStart)
        case .actionsOnly: self = message(Self.symbol, "Open Daily Allowance", nil, GlanceMessage.staysInside)
        case .outOfDate: self = message("arrow.clockwise", GlanceMessage.openToUpdate)
        case .ready where isCovered: self = message("eye.slash", GlanceMessage.whileLocked)
        case .ready(let glance) where !glance.showsStatus:
            self = message(Self.symbol, "See today's allowance", "Open Daily Allowance", glance.daysLeftInMonth.map(Self.daysText))
            daysLeft = glance.daysLeftInMonth
        case .ready(let glance) where glance.allowanceUnavailable == true:
            self = message("exclamationmark.arrow.triangle.2.circlepath", GlanceMessage.allowanceUnavailable, "Not available now",
                           GlanceMessage.openToTryAgain)
        case .ready(let glance):
            guard let allowance = glance.allowance else {
                self = message("plus.circle", "Set an overall budget", "Set a budget", "Then TallySeam works out a daily allowance.")
                return
            }
            self = Self.measured(allowance, amountsShown: glance.amountsShown)
            budget = glance.budget.map { BudgetFace($0, amountsShown: glance.amountsShown) }
        }
    }

    private init(tone: Tone = .quiet, stateSymbol: String, amount: String? = nil, headline: String, short: String, detail: String? = nil,
                 perDay: String? = nil, daysLeft: Int? = nil, spentShare: Double? = nil, spentTenths: Int? = nil, spoken: String) {
        self.spentTenths = spentTenths
        self.daysLeft = daysLeft
        self.tone = tone
        self.stateSymbol = stateSymbol
        self.amount = amount
        self.headline = headline
        self.short = short
        self.detail = detail
        self.perDay = perDay
        self.spentShare = spentShare
        self.spoken = spoken
    }

    static func daysText(_ days: Int) -> String { days == 1 ? "Last day of the month" : "\(days) days left this month" }

    /// Said once most of today's allowance is spent, and once all of it is. The rest of the day is still within it.
    static let gettingClose = "Getting close to today's limit", reached = "Today's allowance has been reached"
    static let closeTenths = 8

    private static func measured(_ a: TallyGlance.Allowance, amountsShown: Bool) -> AllowanceFace {
        let days = daysText(a.daysLeft)
        let tone: Tone = switch a.status {
        case "overToday": .overToday
        case "budgetUsedUp": .budgetUsedUp
        default: .onTrack
        }
        let left = amountsShown ? a.leftTodayMinorUnits : nil
        let daily = amountsShown ? a.dailyAllowanceMinorUnits : nil
        // With the budget used up nothing is left, whatever today's spending was.
        let amount = left.map { GlanceMoney.text(tone == .budgetUsedUp ? 0 : $0.magnitude, a.currencyCode) }
        let words: (headline: String, short: String, symbol: String) = switch tone {
        case .overToday: ("Over today's allowance", amount.map { "\($0) over today" } ?? "Over today's allowance", "exclamationmark.circle.fill")
        case .budgetUsedUp: ("Budget used up", "Budget used up", "exclamationmark.triangle.fill")
        default: switch (amount, a.spentTenths ?? 0) {
            case (let amount?, _): ("Left to spend today", "\(amount) left today", "checkmark.circle.fill")
            case (nil, 10...): (reached, "Today's limit reached", "equal.circle.fill")
            case (nil, closeTenths...): (gettingClose, "Close to today's limit", "exclamationmark.circle")
            default: ("On track today", "On track today", "checkmark.circle.fill")
            }
        }
        let perDay = tone == .budgetUsedUp ? nil : daily.map { "\(GlanceMoney.text($0.magnitude, a.currencyCode)) a day" }
        var share: Double?
        if let left, let daily, daily > 0, tone != .budgetUsedUp {
            share = min(1, max(0, 1 - Double(left) / Double(daily)))
        }
        let spokenAmount = tone == .budgetUsedUp ? nil : amount
        return AllowanceFace(tone: tone, stateSymbol: words.symbol, amount: amount, headline: words.headline, short: words.short, detail: days,
                             perDay: perDay, daysLeft: a.daysLeft, spentShare: share,
                             spentTenths: amount == nil && tone != .budgetUsedUp ? a.spentTenths.map { min(10, max(0, $0)) } : nil,
                             spoken: [title, [spokenAmount, words.headline.lowercasedFirst(if: spokenAmount != nil)].compactMap { $0 }.joined(separator: " "),
                                      perDay, days].compactMap { $0 }.joined(separator: ". "))
    }

    /// For the widget gallery before TallySeam has anything to show: no amount, as widgets are until the person turns
    /// amounts on.
    static let sampleAllowance = TallyGlance.Allowance(currencyCode: "USD", status: "onTrack", daysLeft: 12, leftTodayMinorUnits: nil,
                                                       dailyAllowanceMinorUnits: nil, spentTenths: 4)
}

/// This month's overall budget in words, with its amount only when amounts are shown.
struct BudgetFace: Equatable, Sendable {
    static let title = "This month's budget"

    var headline: String
    /// Beside the words, so it never depends on a colour.
    var symbol: String
    /// nil unless amounts are shown.
    var amount: String?
    /// 0...10
    var tenths: Int
    var needsAttention: Bool
    var spoken: String

    init(_ budget: TallyGlance.BudgetState, amountsShown: Bool) {
        tenths = min(10, max(0, budget.spentTenths))
        needsAttention = budget.isOver
        amount = amountsShown ? budget.leftMinorUnits.map { GlanceMoney.text($0.magnitude, budget.currencyCode) } : nil
        if budget.isOver {
            headline = amount == nil ? "Your budget needs attention" : "over this month's budget"
            symbol = "exclamationmark.triangle.fill"
        } else {
            headline = amount == nil ? (tenths >= 9 ? "Most of this month's budget is used" : "Within this month's budget") : "left in this month's budget"
            symbol = "calendar"
        }
        spoken = [amount, headline].compactMap { $0 }.joined(separator: " ")
    }
}

private extension String {
    func lowercasedFirst(if condition: Bool) -> String { condition ? prefix(1).lowercased() + dropFirst() : self }
}

// MARK: Tally Rings

struct RingsFace: Equatable, Sendable {
    struct Row: Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        var symbol: String
        /// "3 of 4", "Done" or "Not started".
        var count: String
        var isComplete: Bool
    }

    static let title = "Tally Rings"
    static let symbol = "circle.circle"

    var stateSymbol: String
    var rings: [TallyGlance.Ring] = []
    var rows: [Row] = []
    /// "2 of 3 done", or what to do.
    var headline: String
    var short: String
    var detail: String?
    var spoken: String

    init(_ state: GlanceState, isCovered: Bool = false) {
        func message(_ symbol: String, _ headline: String, _ short: String? = nil, _ detail: String? = nil) -> RingsFace {
            RingsFace(stateSymbol: symbol, headline: headline, short: short ?? headline, detail: detail,
                      spoken: [Self.title, headline, detail].compactMap { $0 }.joined(separator: ". "))
        }
        switch state {
        case .unavailable: self = message("exclamationmark.circle", GlanceMessage.unavailable)
        case .notReady: self = message("circle.dashed", GlanceMessage.openToStart)
        case .actionsOnly: self = message(Self.symbol, "Open Tally Rings", nil, GlanceMessage.staysInside)
        case .outOfDate: self = message("arrow.clockwise", GlanceMessage.openToUpdate)
        case .ready where isCovered: self = message("eye.slash", GlanceMessage.whileLocked)
        case .ready(let glance) where glance.hides(.progress): self = message(Self.symbol, "Open Tally Rings", nil, GlanceMessage.staysInside)
        case .ready(let glance):
            let rings = Array(glance.rings.prefix(3))
            guard rings.contains(where: { $0.total != nil }) else {
                self = message("circle.dashed", "Not started yet", "Rings not started", "They fill as you review.")
                return
            }
            let rows = rings.map { Row(id: $0.id, title: $0.title, symbol: $0.symbol, count: Self.count($0), isComplete: $0.isComplete) }
            let done = rings.filter(\.isComplete).count
            let headline = done == rings.count ? "All done" : "\(done) of \(rings.count) done"
            self = RingsFace(stateSymbol: Self.symbol, rings: rings, rows: rows, headline: headline, short: "Rings: \(headline.lowercased())",
                             spoken: ([Self.title, headline] + rows.map { "\($0.title), \($0.count.lowercased())" }).joined(separator: ". "))
        }
    }

    private init(stateSymbol: String, rings: [TallyGlance.Ring] = [], rows: [Row] = [], headline: String, short: String, detail: String? = nil,
                 spoken: String) {
        self.stateSymbol = stateSymbol
        self.rings = rings
        self.rows = rows
        self.headline = headline
        self.short = short
        self.detail = detail
        self.spoken = spoken
    }

    static func count(_ ring: TallyGlance.Ring) -> String {
        guard let completed = ring.completed, let total = ring.total else { return "Not started" }
        return ring.isComplete ? "Done" : "\(completed) of \(total)"
    }

    static let sampleRings = [
        TallyGlance.Ring(id: "dailyReview", title: "Daily Review", symbol: "sun.horizon.fill", completed: 4, total: 5, isComplete: false),
        TallyGlance.Ring(id: "statementReconciliation", title: "Statements", symbol: "doc.text.magnifyingglass", completed: 2, total: 2, isComplete: true),
        TallyGlance.Ring(id: "balanceReview", title: "Balance Check-In", symbol: "scalemass.fill", completed: 1, total: 1, isComplete: true),
    ]
}

extension TallyGlance {
    /// An example for the widget gallery. Made up, without an amount.
    static func sample(now: Date, calendar: Calendar) -> TallyGlance {
        TallyGlance(generatedAt: now, day: dayString(for: now, calendar: calendar), appLockOn: false, amountsShown: false,
                    allowance: AllowanceFace.sampleAllowance, rings: RingsFace.sampleRings, inboxCount: 3,
                    review: Review(state: .open, streak: 4), outlook: Outlook(billsDue: 2, billsLate: 0, nextDueInDays: 3, renewals: 1, statementExpected: false),
                    budget: BudgetState(spentTenths: 5, isOver: false, currencyCode: "USD"))
    }
}
