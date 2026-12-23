import Foundation

/// Where an account stands with its latest or next statement.
enum StatementFollowUpStatus: String, CaseIterable, Sendable {
    case upcoming, expected, waitingForImport, fileReceived, imported, reviewPending, reconciliationPending, completed, snoozed, skipped

    var title: String {
        switch self {
        case .upcoming: "Upcoming"
        case .expected: "Expected"
        case .waitingForImport: "Waiting for Import"
        case .fileReceived: "File Received"
        case .imported: "Imported"
        case .reviewPending: "Review Pending"
        case .reconciliationPending: "Reconciliation Pending"
        case .completed: "Completed"
        case .snoozed: "Snoozed"
        case .skipped: "Skipped"
        }
    }

    /// The next statement isn't here yet.
    var asksForImport: Bool { self == .expected || self == .waitingForImport }
    var isReview: Bool { self == .reviewPending || self == .reconciliationPending }
}

struct StatementFollowUp: Equatable, Sendable, Identifiable {
    var accountId: UUID
    var accountName: String
    var status: StatementFollowUpStatus
    /// The next statement's day, and whether TallySeam worked it out or the person chose it.
    var expected: StatementDate?
    /// The day of the one reminder for it.
    var remindOn: DayKey?
    /// The latest statement, when it is the subject.
    var statementId: UUID?
    var openLines = 0
    /// The shared file that is waiting.
    var sharedFileId: UUID?

    var id: UUID { accountId }

    /// Stands for this account and this statement, without saying which, for not asking twice.
    var topic: String? { expected.map { "statement-" + EngagementToken.make(accountId.uuidString) + "-" + $0.day.string } }
}

/// One saved statement, as the follow-up needs it.
struct StatementFollowUpItem: Equatable, Sendable {
    var history: StatementHistoryItem
    var importedAt: Date
    var openLines = 0
    var lineCount = 0
    var isReconciled = false
}

struct StatementFollowUpAccount: Equatable, Sendable {
    var id: UUID
    var name: String
    var schedule = StatementSchedule()
    var statements: [StatementFollowUpItem] = []

    var history: [StatementHistoryItem] { statements.map(\.history) }
    var latest: StatementFollowUpItem? { statements.max { ($0.history.day ?? .first, $0.importedAt) < ($1.history.day ?? .first, $1.importedAt) } }
}

/// A statement that was shared with TallySeam and isn't imported yet. Which account it belongs to isn't known before it is
/// read, so it counts for each account that is waiting.
struct StatementWaitingFile: Equatable, Sendable {
    var id: UUID
    var sharedOn: DayKey
}

/// The rules. Pure: the day, the schedule and what is saved are passed in.
enum StatementFollowUpRules {
    /// The Home card is there this many days ahead.
    static let cardLeadDays = 3
    /// "Later" on the card.
    static let snoozeDays = 2
    /// After this many statements that never came, an account isn't followed any more.
    static let missedCyclesBeforeQuiet = 3
    /// A chosen day counts as answered by a statement from around then.
    static let chosenDayWindow = 15

    /// The day the next statement is expected: the most recent one that is due and missing, or else the coming one.
    static func expectation(_ account: StatementFollowUpAccount, today: DayKey) -> StatementDate? {
        let last = account.latest?.history.day
        let skipped = account.schedule.skipped
        if let chosen = account.schedule.chosenDay, chosen != skipped, chosen.days(to: today) <= 30,
           last.map({ $0.days(to: chosen) > chosenDayWindow }) ?? true {
            return StatementDate(day: chosen, source: .entered)
        }
        guard let last, let cycle = cycle(account) else { return nil }
        var day = StatementPredictor.next(after: last, cycle)
        var missed = 0
        while true {
            let following = StatementPredictor.next(after: day, cycle)
            guard following > day else { return nil }
            if following <= today || skipped.map({ day <= $0 }) ?? false { day = following; missed += 1 } else { break }
            // Someone who stopped using an account isn't asked about it for ever. Skipping is an answer, so it doesn't count.
            if missed >= missedCyclesBeforeQuiet, skipped.map({ last.days(to: $0) <= 0 }) ?? true { return nil }
            if missed > 60 { return nil }
        }
        return StatementDate(day: day, source: .estimated)
    }

    static func cycle(_ account: StatementFollowUpAccount) -> StatementPrediction.Cycle? {
        if let cycle = StatementPredictor.predict(account.history)?.cycle { return cycle }
        // Agreed to by the person, and only until there is enough to go on.
        guard account.schedule.assumesMonthly, let last = account.latest?.history.day, account.history.compactMap(\.day).count < StatementPredictor.minimumStatements
        else { return nil }
        return .months(1, day: last.day)
    }

    /// A first guess for the question after an import: about a month after this statement.
    static func suggestion(_ account: StatementFollowUpAccount, today: DayKey) -> StatementDate? {
        var assumed = account
        assumed.schedule = StatementSchedule(assumesMonthly: true)
        return expectation(assumed, today: today).flatMap { $0.day >= today ? $0 : nil }
    }

    static func delay(_ account: StatementFollowUpAccount) -> Int {
        account.schedule.delay ?? StatementPredictor.usualDelay(account.history) ?? StatementSchedule.defaultDelay
    }

    static func followUp(_ account: StatementFollowUpAccount, waiting files: [StatementWaitingFile], today: DayKey) -> StatementFollowUp? {
        let schedule = account.schedule
        let expected = schedule.isOn ? expectation(account, today: today) : nil
        var result = StatementFollowUp(accountId: account.id, accountName: account.name, status: .completed, expected: expected,
                                       remindOn: expected.map { $0.day.adding(days: delay(account)) })
        if let expected, today >= expected.day {
            if let file = files.filter({ $0.sharedOn >= expected.day.adding(days: -cardLeadDays) }).min(by: { $0.sharedOn < $1.sharedOn }) {
                result.status = .fileReceived
                result.sharedFileId = file.id
                return result
            }
            if let until = schedule.snoozedUntil, until > today {
                result.status = .snoozed
                result.remindOn = until
                return result
            }
            if let remindOn = result.remindOn { result.status = today >= remindOn ? .waitingForImport : .expected }
            return result
        }
        guard let latest = account.latest else {
            guard expected != nil else { return nil }
            result.status = .upcoming
            return result
        }
        result.statementId = latest.history.id
        if latest.openLines > 0 {
            result.status = .reviewPending
            result.openLines = latest.openLines
        } else if !latest.isReconciled {
            result.status = latest.lineCount == 0 ? .imported : .reconciliationPending
        } else if let skipped = schedule.skipped, skipped <= today, skipped.days(to: today) < 14, latest.history.day.map({ $0 < skipped }) ?? true {
            result.status = .skipped
        } else if let expected, today.days(to: expected.day) <= 14 {
            result.status = .upcoming
        }
        return result
    }

    /// Whether Home has a card for it: only for an account whose reminders are on, and only while there is something to do.
    static func showsCard(_ f: StatementFollowUp, today: DayKey) -> Bool {
        switch f.status {
        case .expected, .waitingForImport, .fileReceived, .reviewPending: true
        case .upcoming: f.expected.map { today.days(to: $0.day) <= cardLeadDays } ?? false
        // Every line is decided; what is left is a balance that doesn't add up, which the inbox explains.
        case .reconciliationPending, .imported, .completed, .snoozed, .skipped: false
        }
    }

    /// The day of a reminder that is still to come. One that has passed isn't repeated, unless it was put off.
    static func reminderDay(_ f: StatementFollowUp, today: DayKey) -> DayKey? {
        guard f.status != .fileReceived, f.expected != nil, let day = f.remindOn, day >= today else { return nil }
        return day
    }
}

/// The words. "Expected around" until a statement is really here, and never a hint of a connection to a bank.
enum StatementFollowUpText {
    static func date(_ day: DayKey, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(locale: locale)
        style.calendar = DailyDayCalendar.gregorian(in: calendar.timeZone)
        style.timeZone = calendar.timeZone
        return day.noon(in: calendar).formatted(style.month(.wide).day())
    }

    static func title(_ f: StatementFollowUp) -> String { f.status.isReview ? "Statement Review" : "Statement Check-In" }

    static func detail(_ f: StatementFollowUp, calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        switch f.status {
        case .reviewPending: return f.openLines == 1 ? "1 transaction needs your attention." : "\(f.openLines) transactions need your attention."
        case .reconciliationPending: return "Every line is decided. The balance still needs a look."
        case .fileReceived: return "There's a statement waiting for review."
        case .upcoming, .expected, .waitingForImport, .snoozed:
            guard let expected = f.expected else { return "No date yet" }
            return "Statement expected around \(date(expected.day, calendar: calendar, locale: locale))"
        case .imported, .completed: return "The latest statement is done."
        case .skipped: return "This statement was skipped."
        }
    }
}

extension DayKey {
    static let first = DayKey(year: 1970, month: 1, day: 1)!
}
