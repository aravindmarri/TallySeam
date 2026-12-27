import Foundation

// What the Today, Upcoming, Financial Inbox and Quick Action widgets say. Foundation only and without a clock of its own,
// like GlanceFaces.swift: the same records at the same time always give the same words. Nothing here is written by a model
// or guessed; a sentence appears only when the figure behind it is known.

/// What a tap does, and what the button says. It says nothing about the person, so it looks the same at every level.
enum WidgetAction: String, CaseIterable, Sendable {
    case addExpense, addIncome, scanReceipt, reviewToday, openInbox, openAllowance, openRings, openApp

    /// The four on the medium Quick Actions widget.
    static let four: [WidgetAction] = [.addExpense, .addIncome, .scanReceipt, .reviewToday]
    /// What a Quick Action widget can be set to.
    static let choices: [WidgetAction] = [.addExpense, .addIncome, .scanReceipt, .reviewToday, .openInbox, .openAllowance, .openRings]
    static let standard = WidgetAction.addExpense

    /// The one chosen in Settings > Widgets, for a widget that follows it. At every level, also before TallySeam has written
    /// anything.
    static func chosen(in glance: TallyGlance?) -> WidgetAction {
        glance?.quickAction.flatMap(WidgetAction.init(rawValue:)).flatMap { choices.contains($0) ? $0 : nil } ?? standard
    }

    var title: String {
        switch self {
        case .addExpense: "Add Expense"
        case .addIncome: "Add Income"
        case .scanReceipt: "Scan Receipt"
        case .reviewToday: "Review Today"
        case .openInbox: "Open Inbox"
        case .openAllowance: "Open Allowance"
        case .openRings: "Open Rings"
        case .openApp: "Open TallySeam"
        }
    }

    /// For the Lock Screen, where it stands alone.
    var sentence: String {
        switch self {
        case .addExpense: "Add an expense"
        case .addIncome: "Add income"
        case .scanReceipt: "Scan a receipt"
        case .reviewToday: "Review today"
        case .openInbox: "Open your inbox"
        case .openAllowance: "Open Daily Allowance"
        case .openRings: "Open Tally Rings"
        case .openApp: "Open TallySeam"
        }
    }

    /// Only what happens. Nothing is saved until it is saved in TallySeam.
    var hint: String {
        switch self {
        case .addExpense, .addIncome: "Saved only when you save it"
        case .scanReceipt: "Opens the camera in TallySeam"
        case .reviewToday: "Opens today's Daily Tally"
        case .openInbox: "Opens the Financial Inbox"
        case .openAllowance: "Opens the Daily Allowance"
        case .openRings: "Opens your Tally Rings"
        case .openApp: "Opens TallySeam"
        }
    }

    var symbol: String {
        switch self {
        case .addExpense: "minus"
        case .addIncome: "plus"
        case .scanReceipt: "camera.fill"
        case .reviewToday: "checkmark"
        case .openInbox: "tray.fill"
        case .openAllowance: "calendar.day.timeline.left"
        case .openRings: "circle.circle"
        case .openApp: "t.square.fill"
        }
    }

    var link: WidgetLink {
        switch self {
        case .addExpense: .addExpense
        case .addIncome: .addIncome
        case .scanReceipt: .scanReceipt
        case .reviewToday: .reviewToday
        case .openInbox: .inbox
        case .openAllowance: .allowance
        case .openRings: .rings
        case .openApp: .app
        }
    }
}

/// One thing to say and one thing to do.
struct ActionFace: Equatable, Sendable {
    enum Tone: Sendable { case quiet, good, attention }

    var title: String
    var titleSymbol: String
    var stateSymbol: String
    var headline: String
    var detail: String?
    /// Further lines, for the larger sizes. Each with its symbol.
    var lines: [Line] = []
    /// A few words, for a line on a watch face.
    var short: String
    var tone = Tone.quiet
    /// Where a tap leads.
    var link: WidgetLink
    /// The button of the larger sizes.
    var action: String

    struct Line: Equatable, Sendable, Identifiable {
        var symbol: String
        var text: String
        var id: String { text }
    }

    var spoken: String { ([title, headline, detail] + lines.map(\.text)).compactMap { $0 }.joined(separator: ". ") }
}

// MARK: Today

extension ActionFace {
    static let todayTitle = "Today", todaySymbol = "sun.horizon.fill"

    /// Today in one sentence. `date` and `calendar` give the time of day and the weekday.
    static func today(_ state: GlanceState, at date: Date, calendar: Calendar, isCovered: Bool = false) -> ActionFace {
        func face(_ symbol: String, _ headline: String, _ detail: String?, short: String? = nil, tone: Tone = .quiet, link: WidgetLink = .reviewToday,
                  action: String = "Review Today") -> ActionFace {
            ActionFace(title: todayTitle, titleSymbol: todaySymbol, stateSymbol: symbol, headline: headline, detail: detail, short: short ?? headline,
                       tone: tone, link: link, action: action)
        }
        guard case .ready(let glance) = state, !isCovered else {
            return face(state.messageSymbol ?? "checkmark.seal", state.message ?? "Review today", state.message == nil ? "Take a moment for your Daily Tally." : nil,
                        link: state.message == nil ? .reviewToday : .app, action: state.message == nil ? "Review Today" : "Open TallySeam")
        }
        let waiting = glance.inboxCount.flatMap { $0 > 0 ? inboxText($0) : nil }
        let money = moneyLine(glance)
        let streak = glance.review.flatMap { $0.streak > 1 ? Line(symbol: "flame.fill", text: "\($0.streak) days reviewed in a row") : nil }
        let inbox = waiting.map { Line(symbol: "tray.full.fill", text: $0) }
        var result: ActionFace
        switch (glance.review?.state, glance.review?.ready) {
        case (.changed, _):
            result = face("arrow.triangle.2.circlepath", "Today changed since your review", "Take another look when you like.", short: "Today changed", tone: .attention)
        case (_, .month):
            result = face("calendar", "Your monthly review is ready", "See how last month went.", short: "Monthly review ready", link: .monthlyReview, action: "Open Review")
        case (_, .week):
            result = face("calendar", "Your weekly review is ready", "See how last week went.", short: "Weekly review ready", link: .weeklyReview, action: "Open Review")
        case (.reviewed, _):
            // "All caught up" only when the inbox is known to be empty as well.
            result = face("checkmark.seal.fill", "Today's review is complete", waiting ?? (glance.inboxCount == 0 ? "All caught up." : nil),
                          short: "Today is reviewed", tone: .good)
        default:
            let words = openWords(glance, at: date, calendar: calendar)
            result = face(words.symbol, words.headline, words.detail, short: "Review today")
        }
        result.lines = [money, streak, inbox].compactMap { $0 }.filter { $0.text != result.detail && $0.text != result.headline }
        return result
    }

    /// While the day is still open. The time of day, the weekend and the end of the month change the words, never the facts.
    private static func openWords(_ glance: TallyGlance, at date: Date, calendar: Calendar) -> (symbol: String, headline: String, detail: String?) {
        let plain = ("checkmark.seal", "Review today", "Whenever you're ready.")
        guard !glance.hides(.messages) else { return ("checkmark.seal", "Review today", nil) }
        let part = DayPart(date, calendar: calendar)
        if let left = glance.daysLeftInMonth, left <= 3, part != .evening {
            return ("calendar", left == 1 ? "Last day of the month" : "\(left) days left this month", "A good time to add what's missing.")
        }
        switch part {
        case .morning:
            return calendar.isDateInWeekend(date) ? ("sun.max.fill", "Enjoy your weekend", "Add things as you go.")
                : ("sun.horizon.fill", "Good morning", "Add things as you go.")
        case .afternoon: return ("sun.max.fill", "Anything to add so far?", "It takes a few seconds.")
        case .evening: return glance.review == nil ? plain : ("moon.stars.fill", "Ready to review today?", "A minute is enough.")
        }
    }

    /// How today is going, from the status level up. An amount only with amounts.
    private static func moneyLine(_ glance: TallyGlance) -> Line? {
        guard glance.allowance != nil else { return nil }
        let face = AllowanceFace(.ready(glance))
        let text = switch face.tone {
        case .onTrack where face.amount == nil && face.headline == "On track today": "You're on track today"
        case .budgetUsedUp: "Your budget needs attention"
        default: face.amount == nil ? face.headline : face.short
        }
        return Line(symbol: face.stateSymbol, text: text)
    }
}

// MARK: Upcoming

extension ActionFace {
    static let upcomingTitle = "Upcoming", upcomingSymbol = "calendar.badge.clock"

    /// How many bills and renewals the next seven days bring. Never a name or an amount.
    static func upcoming(_ state: GlanceState, isCovered: Bool = false) -> ActionFace {
        func face(_ symbol: String, _ headline: String, _ detail: String? = nil, short: String? = nil, tone: Tone = .quiet, link: WidgetLink = .bills,
                  action: String = "Open Bills") -> ActionFace {
            ActionFace(title: upcomingTitle, titleSymbol: upcomingSymbol, stateSymbol: symbol, headline: headline, detail: detail, short: short ?? headline,
                       tone: tone, link: link, action: action)
        }
        if let message = state.message { return face(state.messageSymbol ?? upcomingSymbol, message, link: .app, action: "Open TallySeam") }
        guard case .ready(let glance) = state, !isCovered, let next = glance.outlook else {
            return face("calendar", "See what's coming up", "Bills and subscriptions, in TallySeam.", short: "Open bills")
        }
        func count(_ n: Int, _ one: String, _ many: String) -> String { n == 1 ? "1 \(one)" : "\(n) \(many)" }
        var said: [(line: Line, tone: Tone, link: WidgetLink, action: String)] = []
        if next.billsLate > 0 {
            said.append((Line(symbol: "exclamationmark.circle.fill", text: "\(count(next.billsLate, "bill is", "bills are")) past the due date"), .attention, .bills, "Open Bills"))
        }
        if next.billsDue > 0 {
            said.append((Line(symbol: "clock.fill", text: "\(count(next.billsDue, "bill", "bills")) coming up"), .quiet, .bills, "Open Bills"))
        }
        if next.renewals > 0 {
            said.append((Line(symbol: "repeat.circle.fill", text: "\(count(next.renewals, "subscription renews", "subscriptions renew")) soon"), .quiet, .bills, "Open Bills"))
        }
        if next.statementExpected {
            // TallySeam knows its own dates, not whether the bank has made anything.
            said.append((Line(symbol: "doc.badge.arrow.up", text: "You may have a statement to import"), .quiet, .importStatement, "Import"))
        }
        guard let first = said.first else { return face("checkmark.circle", "Nothing due in the next 7 days", short: "Nothing due soon", tone: .good) }
        let when = first.line.text.hasSuffix("coming up") || first.line.text.contains("renew") ? next.nextDueInDays.map(dueText) : nil
        var result = face(first.line.symbol, first.line.text, when, tone: first.tone, link: first.link, action: first.action)
        result.lines = said.dropFirst().map(\.line)
        return result
    }

    static func dueText(_ days: Int) -> String {
        switch days {
        case ...0: "The next one is due today"
        case 1: "The next one is due tomorrow"
        default: "The next one is due in \(days) days"
        }
    }
}

// MARK: Financial Inbox

extension ActionFace {
    static let inboxTitle = "Financial Inbox", inboxSymbol = "tray.fill"

    static func inboxText(_ count: Int) -> String { count == 1 ? "1 item waiting for review" : "\(count) items waiting for review" }

    /// How many entries wait. Without permission to say so, or when it isn't known, only the way there.
    static func inbox(_ state: GlanceState, isCovered: Bool = false) -> ActionFace {
        func face(_ symbol: String, _ headline: String, _ detail: String?, short: String? = nil, tone: Tone = .quiet, link: WidgetLink = .inbox) -> ActionFace {
            ActionFace(title: inboxTitle, titleSymbol: inboxSymbol, stateSymbol: symbol, headline: headline, detail: detail, short: short ?? headline,
                       tone: tone, link: link, action: link == .inbox ? "Open Inbox" : "Open TallySeam")
        }
        if let message = state.message { return face(state.messageSymbol ?? "tray", message, nil, link: .app) }
        guard case .ready(let glance) = state, !isCovered, let count = glance.inboxCount else {
            return face("tray.and.arrow.down", "Open Inbox", "Finish what you captured.")
        }
        guard count > 0 else { return face("checkmark.circle", "All caught up", "Nothing is waiting.", tone: .good) }
        return face("tray.full", count == 1 ? "1 item waiting" : "\(count) items waiting", "Ready when you are.")
    }
}

extension GlanceState {
    /// What every widget says when it has nothing of its own to say. nil when it has.
    var message: String? {
        switch self {
        case .unavailable: GlanceMessage.unavailable
        case .notReady: GlanceMessage.openToStart
        case .outOfDate: GlanceMessage.openToUpdate
        case .actionsOnly, .ready: nil
        }
    }

    var messageSymbol: String? {
        switch self {
        case .unavailable: "exclamationmark.circle"
        case .notReady: "arrow.up.forward.app"
        case .outOfDate: "arrow.clockwise"
        case .actionsOnly, .ready: nil
        }
    }
}
