import Foundation

// Tally Catch-Up (Momentum Phase 6): helps someone who fell behind get back to reviewing their days.
//
// Everything in this file is pure and deterministic: no SwiftData, no clock, no notifications.
// Catch-up only points at work that already exists: days not reviewed in Tally Daily, items waiting
// in the Financial Inbox, statements with open lines, and a missing monthly check-in. It never
// creates a transaction, never marks a day reviewed by itself, never estimates missing spending,
// and never reads an empty day as a day without spending. A day without a review is not evidence
// that anything is missing.

// MARK: Configuration

struct TallyCatchUpConfig: Equatable, Sendable {
    /// Home looks back this many days (ending yesterday) when deciding whether to suggest catching up.
    var suggestionWindowDays = 30
    /// Open past days needed before Home suggests catching up. A single open day is already covered
    /// by Daily Tally's "Yesterday is still open".
    var suggestionThreshold = 2
    /// This many open days in a row are suggested as one stretch to review together.
    var stretchDays = 3
    /// At most this many suggested next steps.
    var maximumRecommendations = 5
    /// The longest range one session can cover.
    static let maximumRangeDays = 365
    /// The quick ranges offered: this many days before today.
    static let presets = [3, 7, 14, 30]
}

// MARK: Tracking start

/// Where catch-up starts counting from.
enum CatchUpStartSource: String, Codable, Sendable {
    /// The first day reviewed (or started) in Tally Daily.
    case firstReview
    /// The day the first transaction was entered in TallySeam: its creation time, not its date, so
    /// older records imported later never create a backlog of historical days.
    case firstRecord
    /// A day the user chose, including "Start fresh today".
    case chosen
}

struct CatchUpTrackingStart: Equatable, Sendable {
    var day: DayKey
    var source: CatchUpStartSource

    var explanation: String {
        switch source {
        case .firstReview: "Counting from the first day you reviewed in Daily Tally."
        case .firstRecord: "Counting from the day you started recording in TallySeam."
        case .chosen: "Counting from the day you chose. Earlier days are still there to review whenever you like."
        }
    }
}

// MARK: Ranges

/// A run of calendar days, first through last, at most `TallyCatchUpConfig.maximumRangeDays`.
struct CatchUpRange: Hashable, Codable, Sendable {
    let first: DayKey
    let last: DayKey

    init?(first: DayKey, last: DayKey) {
        guard first <= last, first.days(to: last) < TallyCatchUpConfig.maximumRangeDays else { return nil }
        self.first = first
        self.last = last
    }

    var dayCount: Int { first.days(to: last) + 1 }
    var days: [DayKey] { (0..<dayCount).map { first.adding(days: $0) } }
    func contains(_ day: DayKey) -> Bool { day >= first && day <= last }
    var isWellFormed: Bool { first <= last && first.days(to: last) < TallyCatchUpConfig.maximumRangeDays }
}

/// A quick range: "Previous N days", possibly shortened to the tracking start.
struct CatchUpPreset: Hashable, Sendable, Identifiable {
    var days: Int
    var range: CatchUpRange
    var id: Int { days }
    var isShortened: Bool { range.dayCount < days }
}

// MARK: Days

/// One day as catch-up sees it: Tally Daily's own state, how many records it has, and when it was
/// last confirmed. Amounts aren't needed.
struct CatchUpDay: Equatable, Sendable, Identifiable {
    var day: DayKey
    var state: DailyDayState
    var recordCount: Int
    /// When the day was last confirmed (nil when never, or only started).
    var reviewedAt: Date?
    var id: DayKey { day }

    /// Not reviewed or only started. Changed days are counted apart.
    var isToReview: Bool {
        switch state {
        case .notReviewed, .inProgress: true
        default: false
        }
    }
}

/// Open days in a row (not reviewed or started), suggested as one stretch.
struct CatchUpStretch: Equatable, Sendable {
    var range: CatchUpRange
    var count: Int { range.dayCount }
}

// MARK: Inputs

/// What the Financial Inbox holds, counted once per item (Phase 5 rules). A statement counts once
/// however many of its lines are open; the lines are reported as part of it.
struct CatchUpInboxCounts: Equatable, Sendable {
    var receipts = 0
    var drafts = 0
    var files = 0
    var duplicates = 0
    var statements = 0
    var openStatementLines = 0
    /// Waiting items by the day the payment happened (only when that date is known).
    var byDay: [DayKey: Int] = [:]
    /// Waiting items with no known payment date: never assigned to a day.
    var undated = 0

    /// Screenshots picked this session and still waiting for review (Phase 8). Memory only.
    var screenshots = 0
    /// Files shared from another app and not opened yet. They wait for up to 7 days.
    var sharedFiles = 0

    var total: Int { receipts + drafts + files + duplicates + statements + screenshots + sharedFiles }
    /// Everything except statements, which catch-up lists as reconciliation work.
    var itemsOtherThanStatements: Int { receipts + drafts + files + duplicates + screenshots + sharedFiles }

    init() {}

    init(_ snapshot: FinancialInboxSnapshot) {
        for item in snapshot.items where item.isActionable {
            switch item.source {
            case .receipt: receipts += 1
            case .draft: drafts += 1
            case .importedFile: files += 1
            case .possibleDuplicate: duplicates += 1
            case .statement: statements += 1; openStatementLines += item.openParts
            case .screenshot: screenshots += 1
            case .sharedFile: sharedFiles += 1
            }
        }
        let index = FinancialInboxCatchUpIndex(snapshot)
        byDay = index.byDay.mapValues(\.count)
        undated = index.undated.count
    }
}

/// A saved statement as catch-up needs it: its period, and whether it still has work.
struct CatchUpStatementInput: Equatable, Sendable, Identifiable {
    var id: UUID
    var displayName: String
    var periodStart: DayKey?
    var periodEnd: DayKey?
    /// It is an actionable Financial Inbox item (open lines, a deleted match, unread lines or a
    /// balance that doesn't add up).
    var hasOpenWork: Bool
    var openLineCount: Int

    /// True only when both period ends are known and the period touches the range. A statement
    /// without a period is never assumed to cover any day.
    func overlaps(_ range: CatchUpRange) -> Bool {
        guard let s = periodStart, let e = periodEnd else { return false }
        return s <= range.last && e >= range.first
    }
}

struct CatchUpInput: Sendable {
    var today: DayKey
    var trackingStart: CatchUpTrackingStart?
    var hasReviewHistory: Bool
    /// The days being looked at: Home's suggestion window, or a session's range.
    var range: CatchUpRange?
    /// Tally Daily's state for each day of the range.
    var days: [CatchUpDay]
    var inbox: CatchUpInboxCounts
    var statements: [CatchUpStatementInput]
    /// Set when this month's balance check-in is still due for someone who already uses check-ins
    /// (Tally Rings' rule); the text says which currencies.
    var checkInDue: String?
}

// MARK: Tasks and next steps

enum CatchUpTaskKind: String, CaseIterable, Sendable {
    case daysToReview, daysToLookAgain, receipts, drafts, statements, files, sharedFiles, duplicates, balanceCheckIn
}

/// One kind of waiting work with its count. Each piece of work is counted in exactly one task.
struct CatchUpTask: Equatable, Sendable, Identifiable {
    var kind: CatchUpTaskKind
    var count: Int
    var title: String
    var detail: String
    var systemImage: String
    var id: CatchUpTaskKind { kind }
}

enum CatchUpAction: Equatable, Sendable {
    /// Review these days one by one (a session over the range).
    case reviewDays(CatchUpRange)
    case openInbox(FinancialInboxService.Filter)
    case openStatement(UUID)
    /// Pick a statement file. Offered as an option, never as a claim that one exists.
    case importStatement
    case recordCheckIn
}

/// A deterministic suggestion with the reason it appears.
struct CatchUpRecommendation: Equatable, Sendable, Identifiable {
    var id: String
    var title: String
    var reason: String
    var systemImage: String
    var action: CatchUpAction
}

// MARK: Snapshot

struct CatchUpSnapshot: Equatable, Sendable {
    var today: DayKey
    var trackingStart: CatchUpTrackingStart?
    var range: CatchUpRange?
    /// The range's days, oldest first.
    var days: [CatchUpDay]
    /// Not reviewed, or started and set aside.
    var toReviewDays: Int
    var startedDays: Int
    /// Reviewed earlier, and the records changed since.
    var lookAgainDays: Int
    var reviewedDays: Int
    var stretches: [CatchUpStretch]
    var tasks: [CatchUpTask]
    var recommendations: [CatchUpRecommendation]
    var inbox: CatchUpInboxCounts

    var openDays: Int { toReviewDays + lookAgainDays }
    var hasWork: Bool { !tasks.isEmpty }
    /// Open days, oldest first.
    var openDayKeys: [DayKey] { days.filter { $0.state.isOutstanding }.map(\.day) }

    var headline: String { hasWork ? "Welcome back!" : "Nothing is waiting" }

    /// Calm and specific. Never says records are complete, never mentions what was missed as a failure.
    var message: String {
        if openDays > 0 {
            let days = openDays == 1 ? "1 day that could use a review" : "\(openDays) days that could use a review"
            return "You have \(days). Let's make catching up simple."
        }
        if hasWork { return "A few things are waiting. Let's make catching up simple." }
        return "No days or items are waiting for review. That doesn't mean every payment is recorded, only that nothing known is waiting."
    }
}

// MARK: Home

struct CatchUpHomeSuggestion: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case start, resume }
    var kind: Kind
    var title: String
    var detail: String
    var actionTitle: String
}

// MARK: Sessions

/// A catch-up session: which days were chosen, where the user is, and which days they skipped.
/// Only navigation is stored; what is still open is always worked out from Tally Daily's records,
/// so a change made anywhere shows up here. It never authorizes changing or deleting a record.
struct CatchUpSession: Codable, Equatable, Sendable {
    var id: UUID
    var range: CatchUpRange
    var currentDay: DayKey?
    /// Days set aside with "Skip for now", sorted.
    var skipped: [DayKey]
    var startedAt: Date
    /// Set while paused.
    var pausedAt: Date?

    init(id: UUID = UUID(), range: CatchUpRange, currentDay: DayKey?, skipped: [DayKey] = [], startedAt: Date, pausedAt: Date? = nil) {
        self.id = id
        self.range = range
        self.currentDay = currentDay
        self.skipped = skipped
        self.startedAt = startedAt
        self.pausedAt = pausedAt
    }

    /// A stored session checked before use. Anything the app couldn't have written is dropped, never
    /// trusted; skipped days and the current day outside the range are forgotten.
    func validated(today: DayKey, now: Date) -> CatchUpSession? {
        guard range.isWellFormed, range.last <= today.adding(days: 2), startedAt <= now.addingTimeInterval(2 * 86_400),
              pausedAt.map({ $0 >= startedAt.addingTimeInterval(-1) }) ?? true else { return nil }
        var s = self
        s.skipped = Array(Set(skipped.filter { range.contains($0) })).sorted()
        if let c = currentDay, !range.contains(c) { s.currentDay = nil }
        return s
    }

    func isSkipped(_ day: DayKey) -> Bool { skipped.contains(day) }
}

/// Progress through a session, from current day states.
struct CatchUpSessionProgress: Equatable, Sendable {
    /// Days in the range that have started (future days are never counted).
    var selectedDays = 0
    /// Confirmed during this session and unchanged since.
    var reviewedThisSession = 0
    /// Already reviewed before the session began, and unchanged since.
    var reviewedEarlier = 0
    /// Open days set aside with "Skip for now".
    var skipped = 0
    /// Open days not skipped.
    var remaining = 0

    var stillOpen: Int { remaining + skipped }
    var isFinished: Bool { remaining == 0 }
    var reviewed: Int { reviewedThisSession + reviewedEarlier }
    var fractionReviewed: Double { selectedDays == 0 ? 0 : Double(reviewed) / Double(selectedDays) }

    var summary: String {
        var parts = ["\(reviewedThisSession) reviewed"]
        if skipped > 0 { parts.append("\(skipped) skipped") }
        parts.append(remaining == 1 ? "1 to go" : "\(remaining) to go")
        return parts.joined(separator: " · ")
    }
}

/// What can be attributed to the session from the store and from what was waiting when it began.
struct CatchUpAttribution: Equatable, Sendable {
    /// Receipts that were waiting when the session began and are now on a transaction.
    var receiptsRecorded = 0
    /// Unfinished entries that were waiting and were finished (not discarded) during the session.
    var draftsFinished = 0
    /// Statement lines in the range that were open and are now confirmed, added or skipped.
    var statementLinesResolved = 0
}

/// The end-of-session summary. Only counts that can be attributed to the session are shown.
struct CatchUpCompletion: Equatable, Sendable {
    var daysReviewed: Int
    /// Records on the days confirmed during the session (the user looked at each day's list).
    var recordsLookedOver: Int
    /// Transactions entered during the session and dated inside its range.
    var recordsAdded: Int
    /// nil when it can't be attributed (TallySeam closed since the session began).
    var attribution: CatchUpAttribution?
    var skippedDays: Int
    var remainingDays: Int
    /// Work still waiting, all optional.
    var optionalTasks: [CatchUpTask]

    var isFullyReviewed: Bool { remainingDays == 0 && skippedDays == 0 }

    var headline: String { daysReviewed > 0 ? "You're back on track." : "Session finished" }

    var message: String {
        var lines: [String] = []
        if isFullyReviewed {
            lines.append("Every day in this session is reviewed.")
        } else {
            let open = skippedDays + remainingDays
            lines.append(open == 1 ? "1 day is still there whenever you want to look at it." : "\(open) days are still there whenever you want to look at them.")
        }
        lines.append("A review is your own confirmation. It isn't checked against a bank, and it doesn't mean every payment is recorded.")
        return lines.joined(separator: " ")
    }
}

/// Facts a later phase (achievements) can read. Deterministic, never stored, never shown as a
/// reward here, and never based on how much was spent or how many records exist.
enum MomentumCompletionEvent: Hashable, Codable, Sendable {
    case catchUpSessionFinished(daysReviewed: Int)
    case returnedAfterBreak(daysAway: Int)
    case reviewedSevenDays
    case inboxBacklogCleared
}

// MARK: Service

enum TallyCatchUpService {
    // MARK: Tracking start and ranges

    /// The tracking-start policy. A chosen day wins (it may be "today" after "Start fresh today").
    /// Otherwise the earlier of the first reviewed day and the day the first record was entered.
    /// With neither, there is nothing to catch up on. Never later than today.
    static func trackingStart(firstReviewDay: DayKey?, firstRecordDay: DayKey?, chosenStartDay: DayKey?, today: DayKey) -> CatchUpTrackingStart? {
        if let chosen = chosenStartDay { return CatchUpTrackingStart(day: min(chosen, today), source: .chosen) }
        switch (firstReviewDay, firstRecordDay) {
        case let (review?, record?):
            return review <= record ? CatchUpTrackingStart(day: min(review, today), source: .firstReview)
                : CatchUpTrackingStart(day: min(record, today), source: .firstRecord)
        case let (review?, nil): return CatchUpTrackingStart(day: min(review, today), source: .firstReview)
        case let (nil, record?): return CatchUpTrackingStart(day: min(record, today), source: .firstRecord)
        case (nil, nil): return nil
        }
    }

    /// The days Home looks at: from the tracking start (or the window's start, whichever is later)
    /// through yesterday. Today belongs to the normal daily review. nil when there are no such days.
    static func suggestionRange(start: CatchUpTrackingStart?, today: DayKey, config: TallyCatchUpConfig = TallyCatchUpConfig()) -> CatchUpRange? {
        guard let start else { return nil }
        let first = max(start.day, today.adding(days: -max(config.suggestionWindowDays, 1)))
        return CatchUpRange(first: first, last: today.adding(days: -1))
    }

    /// "Previous N days": the N days before today. With `start`, never earlier than the tracking
    /// start, so a quick range doesn't pull in days from before the user began (a custom range can).
    static func presetRange(days n: Int, today: DayKey, start: DayKey? = nil) -> CatchUpRange? {
        guard n > 0 else { return nil }
        let count = min(n, TallyCatchUpConfig.maximumRangeDays)
        var first = today.adding(days: -count)
        if let start { first = max(first, start) }
        return CatchUpRange(first: first, last: today.adding(days: -1))
    }

    /// The quick ranges to offer: one per preset, shortened to the tracking start, without repeats.
    static func presetRanges(today: DayKey, start: DayKey?) -> [CatchUpPreset] {
        var seen = Set<CatchUpRange>()
        return TallyCatchUpConfig.presets.compactMap { n in
            guard let r = presetRange(days: n, today: today, start: start), seen.insert(r).inserted else { return nil }
            return CatchUpPreset(days: n, range: r)
        }
    }

    /// A custom range: in either order, never past today, and shortened to the most recent
    /// `maximumRangeDays` days. nil when every day is in the future.
    static func customRange(from a: DayKey, through b: DayKey, today: DayKey) -> CatchUpRange? {
        let last = min(max(a, b), today)
        var first = min(a, b)
        guard first <= last else { return nil }
        if first.days(to: last) >= TallyCatchUpConfig.maximumRangeDays {
            first = last.adding(days: -(TallyCatchUpConfig.maximumRangeDays - 1))
        }
        return CatchUpRange(first: first, last: last)
    }

    // MARK: Snapshot

    static func snapshot(_ input: CatchUpInput, config: TallyCatchUpConfig = TallyCatchUpConfig()) -> CatchUpSnapshot {
        let days = input.days
            .filter { d in input.range.map { $0.contains(d.day) } ?? false }
            .sorted { $0.day < $1.day }
        var toReview = 0, started = 0, lookAgain = 0, reviewed = 0
        for d in days {
            switch d.state {
            case .notReviewed: toReview += 1
            case .inProgress: toReview += 1; started += 1
            case .needsAnotherReview: lookAgain += 1
            case .reviewed: reviewed += 1
            case .future: break
            }
        }
        let stretches = self.stretches(days, minimum: config.stretchDays)
        let tasks = self.tasks(toReview: toReview, started: started, lookAgain: lookAgain, input: input)
        var snapshot = CatchUpSnapshot(today: input.today, trackingStart: input.trackingStart, range: input.range, days: days,
                                       toReviewDays: toReview, startedDays: started, lookAgainDays: lookAgain, reviewedDays: reviewed,
                                       stretches: stretches, tasks: tasks, recommendations: [], inbox: input.inbox)
        snapshot.recommendations = recommendations(snapshot, statements: input.statements, checkInDue: input.checkInDue, config: config)
        return snapshot
    }

    /// Runs of at least `minimum` consecutive days that are not reviewed or only started.
    static func stretches(_ days: [CatchUpDay], minimum: Int) -> [CatchUpStretch] {
        var result: [CatchUpStretch] = []
        var runStart: DayKey?
        var previous: DayKey?
        func close() {
            if let s = runStart, let e = previous, let range = CatchUpRange(first: s, last: e), range.dayCount >= max(minimum, 1) {
                result.append(CatchUpStretch(range: range))
            }
            runStart = nil
        }
        for d in days.sorted(by: { $0.day < $1.day }) {
            if d.isToReview {
                if let p = previous, runStart != nil, p.adding(days: 1) != d.day { close() }
                if runStart == nil { runStart = d.day }
                previous = d.day
            } else {
                close()
                previous = nil
            }
        }
        close()
        return result
    }

    static func tasks(toReview: Int, started: Int, lookAgain: Int, input: CatchUpInput) -> [CatchUpTask] {
        var t: [CatchUpTask] = []
        let inbox = input.inbox
        if toReview > 0 {
            let detail = started > 0
                ? (started == 1 ? "1 of them was started earlier. A day without a review doesn't mean anything is missing."
                    : "\(started) of them were started earlier. A day without a review doesn't mean anything is missing.")
                : "A day without a review doesn't mean anything is missing."
            t.append(CatchUpTask(kind: .daysToReview, count: toReview,
                                 title: toReview == 1 ? "1 day awaiting review" : "\(toReview) days awaiting review",
                                 detail: detail, systemImage: "calendar"))
        }
        if lookAgain > 0 {
            t.append(CatchUpTask(kind: .daysToLookAgain, count: lookAgain,
                                 title: lookAgain == 1 ? "1 day needs another look" : "\(lookAgain) days need another look",
                                 detail: "Records changed after you reviewed. Your earlier reviews are kept.",
                                 systemImage: "arrow.triangle.2.circlepath"))
        }
        if inbox.receipts > 0 {
            t.append(CatchUpTask(kind: .receipts, count: inbox.receipts,
                                 title: inbox.receipts == 1 ? "1 receipt waiting" : "\(inbox.receipts) receipts waiting",
                                 detail: "In your Financial Inbox. Each becomes a record only when you save or attach it.",
                                 systemImage: FinancialInboxSource.receipt.systemImage))
        }
        if inbox.drafts > 0 {
            t.append(CatchUpTask(kind: .drafts, count: inbox.drafts,
                                 title: inbox.drafts == 1 ? "1 unfinished entry" : "\(inbox.drafts) unfinished entries",
                                 detail: "Not counted in any total until you finish them.",
                                 systemImage: FinancialInboxSource.draft.systemImage))
        }
        if inbox.statements > 0 {
            let lines = inbox.openStatementLines
            let lineText = lines == 1 ? "1 line" : "\(lines) lines"
            let onWhat = inbox.statements == 1 ? "on it" : "on them"
            t.append(CatchUpTask(kind: .statements, count: inbox.statements,
                                 title: inbox.statements == 1 ? "1 statement to reconcile" : "\(inbox.statements) statements to reconcile",
                                 detail: lines > 0 ? "\(lineText) \(onWhat) still to decide." : "A balance or a link still needs a look.",
                                 systemImage: FinancialInboxSource.statement.systemImage))
        }
        if inbox.files > 0 {
            t.append(CatchUpTask(kind: .files, count: inbox.files,
                                 title: inbox.files == 1 ? "1 file picked this session" : "\(inbox.files) files picked this session",
                                 detail: "Not saved yet. Files stay in memory until TallySeam closes.",
                                 systemImage: FinancialInboxSource.importedFile.systemImage))
        }
        if inbox.sharedFiles > 0 {
            t.append(CatchUpTask(kind: .sharedFiles, count: inbox.sharedFiles,
                                 title: inbox.sharedFiles == 1 ? "1 shared file waiting" : "\(inbox.sharedFiles) shared files waiting",
                                 detail: "Shared from another app and not opened yet. Each waits for up to 7 days.",
                                 systemImage: FinancialInboxSource.sharedFile.systemImage))
        }
        if inbox.duplicates > 0 {
            t.append(CatchUpTask(kind: .duplicates, count: inbox.duplicates,
                                 title: inbox.duplicates == 1 ? "1 possible duplicate" : "\(inbox.duplicates) possible duplicates",
                                 detail: "Two records that may be the same purchase. Nothing is merged or deleted for you.",
                                 systemImage: FinancialInboxSource.possibleDuplicate.systemImage))
        }
        if let due = input.checkInDue {
            t.append(CatchUpTask(kind: .balanceCheckIn, count: 1, title: "Monthly check-in", detail: due, systemImage: "scalemass"))
        }
        return t
    }

    static func recommendations(_ s: CatchUpSnapshot, statements: [CatchUpStatementInput], checkInDue: String?,
                                config: TallyCatchUpConfig) -> [CatchUpRecommendation] {
        var r: [CatchUpRecommendation] = []
        // The longest open stretch; the earliest one when two are as long.
        let longest = s.stretches.max { ($0.count, $1.range.first) < ($1.count, $0.range.first) }
        let changed = s.days.filter { $0.state.needsAnotherReview }.map(\.day)
        if let first = changed.first, let last = changed.last, let range = CatchUpRange(first: first, last: last) {
            r.append(CatchUpRecommendation(
                id: "lookAgain", title: changed.count == 1 ? "Look again at 1 day that changed" : "Look again at \(changed.count) days that changed",
                reason: "Records were added, removed or changed after you reviewed. Your earlier reviews are kept.",
                systemImage: "arrow.triangle.2.circlepath", action: .reviewDays(range)))
        }
        if let longest {
            r.append(CatchUpRecommendation(
                id: "stretch", title: "Review \(longest.count) days in a row together",
                reason: "\(longest.count) days in a row haven't been reviewed. Looking at them one after another is quicker.",
                systemImage: "calendar", action: .reviewDays(longest.range)))
        } else if s.toReviewDays > 0, let range = s.range {
            r.append(CatchUpRecommendation(
                id: "days", title: s.toReviewDays == 1 ? "Review 1 day" : "Review \(s.toReviewDays) days",
                reason: "These days haven't been reviewed yet. Take them one at a time.", systemImage: "calendar",
                action: .reviewDays(range)))
        }
        if s.inbox.drafts > 0 {
            r.append(CatchUpRecommendation(
                id: "drafts", title: s.inbox.drafts == 1 ? "Finish 1 unfinished entry" : "Finish \(s.inbox.drafts) unfinished entries",
                reason: "They aren't in any total until you finish them.", systemImage: FinancialInboxSource.draft.systemImage,
                action: .openInbox(.drafts)))
        }
        if s.inbox.receipts > 0 {
            r.append(CatchUpRecommendation(
                id: "receipts", title: s.inbox.receipts == 1 ? "Review 1 receipt" : "Review \(s.inbox.receipts) receipts",
                reason: s.inbox.receipts == 1 ? "A receipt is waiting in your Financial Inbox." : "\(s.inbox.receipts) receipts are waiting in your Financial Inbox.",
                systemImage: FinancialInboxSource.receipt.systemImage, action: .openInbox(.receipts)))
        }
        // Statements with work, the ones covering the range first. Only saved statements are named.
        let open = statements.filter(\.hasOpenWork).sorted { a, b in
            let ao = s.range.map(a.overlaps) ?? false, bo = s.range.map(b.overlaps) ?? false
            if ao != bo { return ao }
            // "YYYY-MM-DD" text sorts in date order; newest period first.
            return (a.periodEnd?.string ?? "", a.id.uuidString) > (b.periodEnd?.string ?? "", b.id.uuidString)
        }
        for st in open.prefix(2) {
            r.append(CatchUpRecommendation(
                id: "statement:\(st.id.uuidString)", title: "Reconcile \(st.displayName)",
                reason: st.openLineCount > 0 ? (st.openLineCount == 1 ? "1 line on this imported statement is still to decide."
                                                : "\(st.openLineCount) lines on this imported statement are still to decide.")
                    : "This imported statement still needs a look before it's reconciled.",
                systemImage: FinancialInboxSource.statement.systemImage, action: .openStatement(st.id)))
        }
        // An import is offered only for a real stretch of open days that no saved statement covers,
        // and is worded as an option: TallySeam doesn't know whether a statement exists.
        if let longest, !statements.contains(where: { $0.overlaps(longest.range) }) {
            r.append(CatchUpRecommendation(
                id: "import", title: "Import a statement for these dates",
                reason: "If you have a bank or card statement covering these days, it can show what might be missing. A statement covers one account, so cash and other cards won't be on it.",
                systemImage: "doc.badge.plus", action: .importStatement))
        }
        if let due = checkInDue {
            r.append(CatchUpRecommendation(id: "checkIn", title: "Record this month's check-in", reason: due, systemImage: "scalemass",
                                           action: .recordCheckIn))
        }
        if s.inbox.duplicates > 0 {
            r.append(CatchUpRecommendation(
                id: "duplicates", title: s.inbox.duplicates == 1 ? "Check 1 possible duplicate" : "Check \(s.inbox.duplicates) possible duplicates",
                reason: "Two records look like the same purchase. Both are kept until you decide.",
                systemImage: FinancialInboxSource.possibleDuplicate.systemImage, action: .openInbox(.possibleMatches)))
        }
        return Array(r.prefix(max(config.maximumRecommendations, 1)))
    }

    // MARK: Home

    /// Home's catch-up row, shown only when it helps: a paused session, or at least
    /// `suggestionThreshold` open past days for someone who already reviews days. Hidden while
    /// postponed. Inbox items are counted here instead of in the inbox row, so nothing appears twice.
    static func homeSuggestion(_ s: CatchUpSnapshot, hasReviewHistory: Bool, postponedUntil: DayKey?, session: CatchUpSessionProgress?,
                               config: TallyCatchUpConfig = TallyCatchUpConfig()) -> CatchUpHomeSuggestion? {
        if let until = postponedUntil, until > s.today { return nil }
        var extra: [String] = []
        let items = s.inbox.itemsOtherThanStatements
        if items > 0 { extra.append(items == 1 ? "1 inbox item" : "\(items) inbox items") }
        if s.inbox.statements > 0 { extra.append(s.inbox.statements == 1 ? "1 statement to reconcile" : "\(s.inbox.statements) statements to reconcile") }
        if let p = session, !p.isFinished {
            let days = p.stillOpen == 1 ? "1 day left" : "\(p.stillOpen) days left"
            return CatchUpHomeSuggestion(kind: .resume, title: "Pick up where you left off.", detail: ([days] + extra).joined(separator: " · "),
                                         actionTitle: "Resume")
        }
        guard hasReviewHistory, s.openDays >= max(config.suggestionThreshold, 1) else { return nil }
        let days = s.openDays == 1 ? "1 day to look at" : "\(s.openDays) days to look at"
        return CatchUpHomeSuggestion(kind: .start, title: s.openDays <= 3 ? "A few days could use a review." : "Ready to catch up?",
                                     detail: ([days] + extra).joined(separator: " · "), actionTitle: "Catch Up")
    }

    // MARK: Sessions

    /// A new session over `range`, starting at its first open day.
    static func startSession(range: CatchUpRange, days: [CatchUpDay], now: Date, id: UUID = UUID()) -> CatchUpSession {
        var s = CatchUpSession(id: id, range: range, currentDay: nil, startedAt: now)
        s.currentDay = openDays(s, days: days).first ?? range.first
        return s
    }

    /// Open days in the session that aren't skipped, oldest first.
    static func openDays(_ session: CatchUpSession, days: [CatchUpDay]) -> [DayKey] {
        days.filter { session.range.contains($0.day) && $0.state.isOutstanding && !session.isSkipped($0.day) }.map(\.day).sorted()
    }

    static func progress(_ session: CatchUpSession, days: [CatchUpDay]) -> CatchUpSessionProgress {
        var p = CatchUpSessionProgress()
        for d in days where session.range.contains(d.day) {
            switch d.state {
            case .future: continue
            case .reviewed:
                p.selectedDays += 1
                if let at = d.reviewedAt, at >= session.startedAt { p.reviewedThisSession += 1 } else { p.reviewedEarlier += 1 }
            case .notReviewed, .inProgress, .needsAnotherReview:
                p.selectedDays += 1
                if session.isSkipped(d.day) { p.skipped += 1 } else { p.remaining += 1 }
            }
        }
        return p
    }

    /// The next open, not-skipped day after `current`, wrapping to the oldest. Never `current`.
    static func nextDay(after current: DayKey?, session: CatchUpSession, days: [CatchUpDay]) -> DayKey? {
        let open = openDays(session, days: days)
        if let current, let next = open.first(where: { $0 > current }) { return next }
        return open.first { $0 != current }
    }

    /// "Skip for now": the day stays open and can be reviewed later. Never marks it reviewed.
    static func skipping(_ day: DayKey, in session: CatchUpSession, days: [CatchUpDay]) -> CatchUpSession {
        guard session.range.contains(day) else { return session }
        var s = session
        if !s.skipped.contains(day) { s.skipped = (s.skipped + [day]).sorted() }
        s.currentDay = nextDay(after: day, session: s, days: days) ?? day
        return s
    }

    /// Back to a chosen day of the range (it stays skipped until it is reviewed).
    static func selecting(_ day: DayKey, in session: CatchUpSession) -> CatchUpSession {
        guard session.range.contains(day) else { return session }
        var s = session
        s.currentDay = day
        return s
    }

    /// Skipped days become open again (from the summary's "Review Skipped Days").
    static func clearingSkipped(_ session: CatchUpSession, days: [CatchUpDay]) -> CatchUpSession {
        var s = session
        s.skipped = []
        s.currentDay = openDays(s, days: days).first ?? s.currentDay
        return s
    }

    // MARK: Completion

    static func completion(session: CatchUpSession, days: [CatchUpDay], recordsAdded: Int, attribution: CatchUpAttribution?,
                           remainingTasks: [CatchUpTask]) -> CatchUpCompletion {
        let p = progress(session, days: days)
        let reviewedHere = days.filter { d in
            guard session.range.contains(d.day), d.state.isReviewed, let at = d.reviewedAt else { return false }
            return at >= session.startedAt
        }
        let optional = remainingTasks.filter { $0.kind != .daysToReview && $0.kind != .daysToLookAgain }
        return CatchUpCompletion(daysReviewed: p.reviewedThisSession, recordsLookedOver: reviewedHere.reduce(0) { $0 + $1.recordCount },
                                 recordsAdded: max(0, recordsAdded), attribution: attribution, skippedDays: p.skipped, remainingDays: p.remaining,
                                 optionalTasks: optional)
    }

    /// Facts for Phase 7. `daysAway`: days between the last review before the session and the
    /// session's start (nil if none). Inbox counts are items, never amounts.
    static func completionEvents(_ c: CatchUpCompletion, daysAway: Int?, inboxBefore: Int?, inboxAfter: Int) -> [MomentumCompletionEvent] {
        var events: [MomentumCompletionEvent] = []
        guard c.daysReviewed > 0 || (inboxBefore ?? 0) > 0 else { return events }
        if c.daysReviewed > 0 && c.remainingDays == 0 { events.append(.catchUpSessionFinished(daysReviewed: c.daysReviewed)) }
        if c.daysReviewed > 0, let away = daysAway, away >= 7 { events.append(.returnedAfterBreak(daysAway: away)) }
        if c.daysReviewed >= 7 { events.append(.reviewedSevenDays) }
        if let before = inboxBefore, before > 0, inboxAfter == 0 { events.append(.inboxBacklogCleared) }
        return events
    }
}
