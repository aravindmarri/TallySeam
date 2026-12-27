import Foundation
import Observation

/// What the rules need to know, read from the store (`EngagementLoader`), or made up in a test.
@MainActor
protocol EngagementFacts: AnyObject {
    /// Everything `EngagementDecisionEngine` looks at. `authorization` isn't known here.
    func context(settings: EngagementSettings, history: EngagementHistory, routine: LearnedRoutine, now: Date, calendar: Calendar) -> EngagementContext
    /// The time that suits now, or nil while it isn't clear.
    func suggestedTimes(settings: EngagementSettings, history: EngagementHistory, routine: LearnedRoutine, now: Date, calendar: Calendar) -> ReminderTimes?
}

/// Where an answer leads. Opened after the check-in has left the screen, so two sheets never meet.
enum CheckInFollowUp: Equatable, Sendable {
    case addExpense
    case review(DayKey?)
    case inbox
    case catchUp(resume: Bool)
    case importStatement
    case monthlyReview, weeklyReview
    case balances
    case chooseTime
}

/// Runs Smart Check-Ins: asks the rules once at the start of a session, shows at most one check-in, and does what the
/// answer says. Also the one place where its settings change.
///
/// It lives in `AppContainer`, not in a view, because the app lock takes the views away. It decides nothing about money and
/// changes no record: answers only open existing screens.
@MainActor
@Observable
final class EngagementCoordinator {
    /// The check-in to show. `RootTabView` presents it inside the app lock.
    private(set) var presented: CheckIn?
    /// From showing until the sheet has gone, so nothing else opens in between.
    private(set) var isOnScreen = false
    private(set) var isAsking = false
    /// Said in the check-in after an answer that couldn't be followed, such as notifications being off.
    private(set) var notice: String?
    /// Goes up with every change to a choice, so screens that show them read them again.
    private(set) var version = 0

    @ObservationIgnored private(set) var session = EngagementSession()
    @ObservationIgnored private var followUp: CheckInFollowUp?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let reminders: DailyReminderService
    @ObservationIgnored private let calendar: () -> Calendar
    /// Held weakly: the facts come from the container that owns this.
    @ObservationIgnored weak var facts: (any EngagementFacts)?
    /// The clock of what is shown. Only the debug demo sets one, to look the same at any hour.
    @ObservationIgnored var clock: () -> Date = { .now }

    init(defaults: UserDefaults = .standard, reminders: DailyReminderService, calendar: @escaping () -> Calendar = { .current }) {
        self.defaults = defaults
        self.reminders = reminders
        self.calendar = calendar
    }

    private var store: EngagementStore { EngagementStore(defaults: defaults) }
    var settings: EngagementSettings { EngagementSettings.load(defaults) }
    var routine: LearnedRoutine { store.routine }
    /// What was asked about and what became of it, for the widgets: they don't offer a review that was opened or put away.
    var history: EngagementHistory { store.history }
    private func today(_ now: Date) -> DayKey { DayKey(now, calendar: calendar()) }

    private func remember(_ change: (inout EngagementHistory) -> Void) {
        var history = store.history
        change(&history)
        store.history = history
    }

    // MARK: The session

    func opened(now: Date) { session.opened(now: now) }

    /// In the background. When TallySeam locks, an unanswered check-in goes away: whatever opens it next comes first.
    func left(now: Date, isLocked: Bool) {
        session.left(now: now)
        guard isLocked else { return }
        presented = nil
        isOnScreen = false
        followUp = nil
        notice = nil
    }

    func becameUsable(now: Date) { session.becameUsable(now: now) }
    func startedSomething() { session.startedSomething() }

    /// A tapped reminder or a shortcut opens a screen. Only a tap on a reminder about the day or a review says that these
    /// reminders help; bill reminders are a separate thing.
    func openedOnRequest(reminder: Bool, now: Date) {
        session.openedOnRequest()
        guard reminder else { return }
        remember {
            $0.record(.reminderOpened, on: today(now))
            // "Remind Me Later" has been kept, so the question doesn't also come back inside the app.
            if let snooze = $0.snooze, snooze.day == today(now), snooze.minute <= RoutineClock.minute(of: now, calendar: calendar()) { $0.clearSnooze() }
        }
    }

    /// A check-in makes way for a tapped reminder. It says nothing about whether it was wanted.
    func stepAside() {
        presented = nil
        followUp = nil
    }

    /// After twenty seconds of use. Kept only while Learn My Routine is on.
    func noteVisit(now: Date) {
        guard session.noteVisit(now: now), settings.learnsRoutine else { return }
        var routine = store.routine
        routine.add(RoutineObservation(now, kind: .opened, calendar: calendar()))
        store.routine = routine
    }

    // MARK: Showing one

    /// The one look of this session. `isClear` is asked again right before showing, because finding out takes a moment.
    func look(now: Date, isClear: () -> Bool) async {
        guard session.mayLook(now: now), isClear(), let facts else { return }
        session.looked()
        let shownAt = clock()
        let cal = calendar()
        let settings = settings
        var context = facts.context(settings: settings, history: store.history, routine: store.routine, now: shownAt, calendar: cal)
        if context.hasReminderToday { context.hasReminderToday = await reminders.authorization() == .allowed }
        guard let checkIn = EngagementDecisionEngine.decide(context).checkIn, !session.isQuiet, isClear() else { return }
        show(checkIn, now: shownAt)
    }

    private func show(_ checkIn: CheckIn, now: Date) {
        notice = nil
        followUp = nil
        remember { $0.showed(checkIn.kind, topics: checkIn.topics, on: today(now)) }
        presented = checkIn
        isOnScreen = true
        session.startedSomething()
        // One a day: a smart reminder still planned for today is taken back.
        reminders.refresh(now: now)
    }

    // MARK: Answers

    func respond(_ action: CheckInAction) {
        guard let checkIn = presented, !isAsking else { return }
        let now = clock()
        switch action {
        case .addExpense, .addTransaction:
            finish(checkIn, action == .addExpense ? .accepted : .acted, then: .addExpense, now: now)
        case .nothingSoFar:
            // An answer for now, not a statement about the day: the day stays open.
            finish(checkIn, .acted, now: now)
        case .reviewToday: finish(checkIn, .accepted, then: .review(nil), now: now)
        case .reviewChanges: finish(checkIn, .accepted, settles: true, then: .review(checkIn.day), now: now)
        case .reviewInbox: finish(checkIn, .accepted, settles: true, then: .inbox, now: now)
        case .catchUp: finish(checkIn, .accepted, settles: true, then: .catchUp(resume: checkIn.resumesCatchUp), now: now)
        case .importStatement: finish(checkIn, .acted, settles: true, then: .importStatement, now: now)
        case .viewMonth: finish(checkIn, .accepted, settles: true, then: .monthlyReview, now: now)
        case .viewWeek: finish(checkIn, .accepted, settles: true, then: .weeklyReview, now: now)
        case .updateBalances: finish(checkIn, .accepted, settles: true, then: .balances, now: now)
        case .chooseTime: finish(checkIn, .acted, settles: true, then: .chooseTime, now: now)
        case .dismiss, .noThanks: finish(checkIn, .dismissed, settles: true, now: now)
        case .later: later(checkIn, notifies: false, now: now)
        case .remindLater: Task { await remindLater(checkIn, now: now) }
        case .enableSmartReminders: Task { await enableSmartReminders(checkIn, now: now) }
        }
    }

    /// Closed without an answer: swiped down, or the close button.
    func closed() {
        guard let checkIn = presented else { return }
        // After a notice the answer was already noted.
        if notice != nil { presented = nil; return }
        finish(checkIn, .dismissed, now: clock())
    }

    /// The sheet has gone. Returns what to open now.
    func didLeaveScreen() -> CheckInFollowUp? {
        defer { followUp = nil; notice = nil }
        presented = nil
        isOnScreen = false
        return followUp
    }

    private func finish(_ checkIn: CheckIn, _ outcome: EngagementEvent.Outcome, settles: Bool = false, then next: CheckInFollowUp? = nil, now: Date) {
        remember {
            $0.record(outcome, kind: checkIn.kind, on: today(now))
            if settles { $0.settle(checkIn.topics, on: today(now)) }
        }
        followUp = next
        presented = nil
    }

    /// A question about today comes back today, inside the app; something that waits comes back another day.
    private func later(_ checkIn: CheckIn, notifies: Bool, now: Date) {
        let minute = RoutineClock.minute(of: now, calendar: calendar())
        let target = checkIn.kind.isOrdinaryDaily ? EngagementDecisionEngine.snoozeMinute(from: minute, quietHours: settings.quietHours) : nil
        remember {
            if let target {
                $0.snooze(until: target, notifies: notifies, kind: checkIn.kind, on: today(now))
            } else {
                $0.record(.snoozed, kind: checkIn.kind, on: today(now))
            }
        }
        presented = nil
    }

    /// Asked to be reminded, so this is the moment to ask for permission if that hasn't happened yet. Without it the
    /// check-in still comes back inside the app.
    private func remindLater(_ checkIn: CheckIn, now: Date) async {
        isAsking = true
        let mayNotify = settings.frequency == .inAppOnly ? false : await allowed()
        isAsking = false
        guard presented == checkIn else { return }
        later(checkIn, notifies: mayNotify, now: now)
        reminders.refresh(now: now)
    }

    private func enableSmartReminders(_ checkIn: CheckIn, now: Date) async {
        isAsking = true
        let isAllowed = await allowed()
        isAsking = false
        guard presented == checkIn else { return }
        remember {
            $0.record(isAllowed ? .accepted : .acted, kind: checkIn.kind, on: today(now))
            $0.settle(checkIn.topics, on: today(now))
        }
        guard isAllowed else {
            notice = Self.notificationsOff
            return
        }
        change(now: now) { s in
            s.daily.isEnabled = true
            s.usesSmartTiming = true
            s.learnsRoutine = true
        }
        if let times = checkIn.suggestedTimes { setSmartTime(times, now: now) }
        presented = nil
    }

    static let notificationsOff = "Notifications are turned off for TallySeam. You can turn them on in the iPhone Settings app. Check-ins inside TallySeam work without them."

    /// Asks only when it was never asked. A "no" is respected.
    private func allowed() async -> Bool {
        switch await reminders.authorization() {
        case .allowed: true
        case .denied: false
        case .notDetermined: await reminders.requestAuthorization()
        }
    }

    // MARK: What happened elsewhere

    /// A day was reviewed, from anywhere: earlier dismissals no longer count, and today doesn't need to come back.
    func didCompleteReview(of day: DayKey, now: Date) {
        remember {
            $0.record(.reviewCompleted, on: today(now))
            if day == today(now) { $0.clearSnooze() }
        }
    }

    /// A month or a week was looked back on, from an invitation, a reminder or Reports: it isn't offered again.
    func didOpenStory(_ period: WrappedPeriod, start: DayKey, now: Date) {
        let facts = ReviewPeriodFacts(start: start, isMeaningful: true)
        switch period {
        case .month: remember { $0.settle([facts.monthTopic], on: today(now)) }
        case .week: remember { $0.settle([facts.weekTopic], on: today(now)) }
        case .year: break
        }
    }

    // MARK: Reminders

    /// Lets the smart time follow a changed routine, a small step at a time, then plans the reminders again.
    func refreshReminders(now: Date = .now) {
        adaptSmartTime(now: now)
        reminders.refresh(now: now)
    }

    private func adaptSmartTime(now: Date) {
        let settings = settings
        guard settings.timing == .smart, let facts else { return }
        var routine = store.routine
        let target = facts.suggestedTimes(settings: settings, history: store.history, routine: routine, now: now, calendar: calendar())
        // The first time comes straight from what suits; until then the chosen one is used.
        let next = routine.smartTime?.adapted(to: target, today: today(now)) ?? target.map { SmartTimeState(times: $0, movedOn: today(now)) }
        guard next != routine.smartTime else { return }
        routine.smartTime = next
        store.routine = routine
        version += 1
    }

    private func setSmartTime(_ times: ReminderTimes, now: Date) {
        var routine = store.routine
        routine.smartTime = SmartTimeState(times: times, movedOn: today(now))
        store.routine = routine
        version += 1
        reminders.refresh(now: now)
    }

    func authorization() async -> ReminderAuthorization { await reminders.authorization() }

    // MARK: Choices

    /// Every choice goes through here, so what belongs together changes together.
    func change(now: Date = .now, _ edit: (inout EngagementSettings) -> Void) {
        let before = settings
        var after = before
        edit(&after)
        if after.usesSmartTiming, !after.learnsRoutine {
            if before.learnsRoutine {
                // Turning learning off leaves the reminder where it is, as a fixed one.
                if let times = store.routine.smartTime?.times {
                    after.daily.minuteOfDay = times.weekday
                    after.weekendMinute = times.weekend
                }
                after.usesSmartTiming = false
            } else {
                after.learnsRoutine = true
            }
        }
        // "In-App Only" and a reminder time contradict each other: whichever was chosen last holds.
        if after.frequency == .inAppOnly, after.daily.isEnabled {
            if before.daily.isEnabled { after.daily.isEnabled = false } else { after.frequency = .adaptive }
        }
        if !after.learnsRoutine, before.learnsRoutine {
            // What was learned goes with it. The day stays, so nothing from before counts if it is turned on again.
            store.routine = LearnedRoutine(since: today(now))
        }
        if before.daily.isEnabled, !after.daily.isEnabled { remember { $0.record(.remindersTurnedOff, on: today(now)) } }
        guard after != before else { return }
        after.save(defaults)
        version += 1
        refreshReminders(now: now)
    }

    /// Off, Fixed Time or Smart Timing. Turning reminders on asks for permission when needed; without it they stay off.
    @discardableResult
    func setTiming(_ timing: ReminderTiming, now: Date = .now) async -> Bool {
        if timing != .off, settings.timing == .off {
            isAsking = true
            let isAllowed = await allowed()
            isAsking = false
            guard isAllowed else { return false }
        }
        change(now: now) { s in
            s.daily.isEnabled = timing != .off
            // A fixed time after a smart one starts from where the reminder was.
            if timing == .fixed, s.timing == .smart, let times = store.routine.smartTime?.times {
                s.daily.minuteOfDay = times.weekday
                s.weekendMinute = times.weekend
            }
            if timing != .off { s.usesSmartTiming = timing == .smart }
        }
        return true
    }

    /// A time picked by hand is kept exactly, so the reminder is a fixed one from then on.
    func setTime(_ minute: Int, weekend: Int?, now: Date = .now) {
        change(now: now) { s in
            s.daily.minuteOfDay = minute
            s.weekendMinute = weekend
            s.usesSmartTiming = false
        }
    }

    func pauseForAWeek(now: Date = .now) { change(now: now) { $0.daily.pausedThrough = today(now).adding(days: 6) } }
    func resume(now: Date = .now) { change(now: now) { $0.daily.pausedThrough = nil } }

    /// Forgets the times learned so far. Learning, if it is on, starts again from today.
    func resetRoutine(now: Date = .now) {
        store.routine = LearnedRoutine(since: today(now))
        version += 1
        reminders.refresh(now: now)
    }

    /// Back to how Smart Check-Ins started. The reminder's own switch, time and days stay.
    func resetPersonalization(now: Date = .now) {
        EngagementSettings.reset(defaults)
        store.removeAll()
        store.routine = LearnedRoutine(since: today(now))
        version += 1
        reminders.refresh(now: now)
    }

    /// Delete All Data.
    func eraseEverything(now: Date = .now) {
        EngagementSettings.reset(defaults)
        store.removeAll()
        presented = nil
        followUp = nil
        notice = nil
        session.startedSomething()
        version += 1
        reminders.refresh(now: now)
    }
}
