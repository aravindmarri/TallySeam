import Foundation

/// What a button in a check-in does.
enum CheckInAction: String, Equatable, Sendable, CaseIterable {
    case addExpense, addTransaction, nothingSoFar, remindLater, later
    case reviewToday, reviewChanges, reviewInbox
    case catchUp, importStatement
    case viewMonth, viewWeek
    case updateBalances
    case enableSmartReminders, chooseTime
    /// Not now and not again for this.
    case dismiss, noThanks

    var title: String {
        switch self {
        case .addExpense: "Add an Expense"
        case .addTransaction: "Add Transaction"
        case .nothingSoFar: "Nothing So Far"
        case .remindLater: "Remind Me Later"
        case .later: "Later"
        case .reviewToday: "Review Today"
        case .reviewChanges: "Review Changes"
        case .reviewInbox: "Review Inbox"
        case .catchUp: "Catch Up"
        case .importStatement: "Import Statement"
        case .viewMonth: "View My Monthly Review"
        case .viewWeek: "View Weekly Review"
        case .updateBalances: "Update Balances"
        case .enableSmartReminders: "Enable Smart Reminders"
        case .chooseTime: "Choose Another Time"
        case .dismiss: "Dismiss"
        case .noThanks: "No Thanks"
        }
    }
}

/// The words of a check-in. One headline, one sentence, one main action. Never an amount, a name, a guess about someone's
/// habits, or anything that makes them feel behind.
struct CheckInContent: Equatable, Sendable {
    struct Button: Equatable, Sendable, Identifiable {
        var action: CheckInAction
        /// The label, when it differs from the action's usual one.
        var title: String
        var id: String { action.rawValue }
    }

    var systemImage: String
    var title: String
    var message: String
    /// One more line of fact, such as how much is recorded today.
    var detail: String?
    var primary: Button
    var secondary: [Button]

    /// `showsCounts` is off while amounts are hidden, so nothing about the day's activity shows either.
    init(_ c: CheckIn, calendar: Calendar, locale: Locale = .autoupdatingCurrent, showsCounts: Bool = true) {
        func button(_ a: CheckInAction, _ title: String? = nil) -> Button { Button(action: a, title: title ?? a.title) }
        switch c.kind {
        case .nothingYet:
            systemImage = "sun.max"
            title = "How's your day going?"
            message = "Have you spent anything today?"
            primary = button(.addExpense)
            secondary = [button(.nothingSoFar), button(.remindLater)]
        case .anythingElse:
            systemImage = "checklist"
            title = "Let's check in"
            message = "Anything else to add to today's activity?"
            detail = showsCounts ? DailyTallyWording.recordedToday(c.recordsToday) : nil
            primary = button(.reviewToday, "Review Activity")
            secondary = [button(.addTransaction), button(.later)]
        case .wrapUp:
            systemImage = "moon.stars"
            title = "Ready to wrap up your day?"
            message = "Take a moment to review today's activity."
            detail = showsCounts ? DailyTallyWording.recordedToday(c.recordsToday) : nil
            primary = button(.reviewToday)
            secondary = [button(.addTransaction, "Add Missing Transaction"), button(.later)]
        case .inbox:
            systemImage = c.isAboutStatements ? "doc.text.magnifyingglass" : "tray"
            title = c.isAboutStatements ? "Let's finish your statement" : "A few things are waiting"
            message = c.isAboutStatements ? "There's a statement waiting for review." : "Ready to finish reviewing your entries?"
            primary = button(.reviewInbox)
            secondary = [button(.later)]
        case .statement:
            systemImage = "doc.text.magnifyingglass"
            title = "Statement check-in"
            message = "A statement you were expecting may be ready. When you have it, you can import it here."
            primary = button(.importStatement)
            secondary = [button(.later)]
        case .changedActivity:
            systemImage = "arrow.triangle.2.circlepath"
            title = "One more thing"
            message = "There's new activity to review."
            primary = button(.reviewChanges)
            secondary = [button(.later)]
        case .catchUp:
            systemImage = "hand.wave"
            title = "Welcome back"
            message = "Let's get everything up to date."
            primary = button(.catchUp)
            secondary = [button(.importStatement), button(.later, "Maybe Later")]
        case .monthlyReview:
            systemImage = "sparkles.rectangle.stack"
            title = "Your \(CheckInContent.monthName(c.periodStart, calendar: calendar, locale: locale)) story is ready"
            message = "Take a look at your spending, progress and the moments that shaped your month."
            primary = button(.viewMonth)
            secondary = [button(.later, "Maybe Later"), button(.dismiss)]
        case .weeklyReview:
            systemImage = "calendar"
            title = "Your weekly review is ready"
            message = "See how your week went."
            primary = button(.viewWeek)
            secondary = [button(.later)]
        case .balances:
            systemImage = "scalemass"
            title = "Time for a quick balance check"
            message = "Update your balances to keep your financial picture current."
            primary = button(.updateBalances)
            secondary = [button(.later)]
        case .smartTime:
            systemImage = "bell.badge"
            title = "Make your daily check-in easier"
            message = CheckInContent.suggestion(c.suggestedTimes, calendar: calendar, locale: locale)
            detail = "It can adjust as your routine changes. Personalization stays on this device."
            primary = button(.enableSmartReminders)
            secondary = [button(.chooseTime), button(.noThanks)]
        }
    }

    /// "December". Without a period (which doesn't happen) the sentence still reads well.
    static func monthName(_ day: DayKey?, calendar: Calendar, locale: Locale) -> String {
        guard let day else { return "monthly" }
        return day.noon(in: calendar).formatted(style(calendar, locale).month(.wide))
    }

    static func suggestion(_ times: ReminderTimes?, calendar: Calendar, locale: Locale) -> String {
        guard let times else { return "Would you like a daily reminder?" }
        let weekday = clockTime(times.weekday, calendar: calendar, locale: locale)
        guard let weekend = times.weekend else { return "Would you like a reminder around \(weekday)?" }
        return "Would you like a reminder around \(weekday), and around \(clockTime(weekend, calendar: calendar, locale: locale)) on weekends?"
    }

    /// "12:00 PM", or "12:00" where the clock has 24 hours.
    static func clockTime(_ minute: Int, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        // A day without a clock change, so every time of day exists.
        let day = DayKey(year: 2026, month: 1, day: 15) ?? DayKey(.now, calendar: calendar)
        let date = day.range(in: calendar).start.addingTimeInterval(TimeInterval(minute * 60))
        return date.formatted(style(calendar, locale).hour().minute())
    }

    private static func style(_ calendar: Calendar, _ locale: Locale) -> Date.FormatStyle {
        var style = Date.FormatStyle(locale: locale)
        style.calendar = DailyDayCalendar.gregorian(in: calendar.timeZone)
        style.timeZone = calendar.timeZone
        return style
    }
}

extension DailyTallyWording {
    /// nil when nothing is recorded: then there is nothing to count.
    static func recordedToday(_ n: Int) -> String? { n > 0 ? recordCount(n) + " today" : nil }
}
