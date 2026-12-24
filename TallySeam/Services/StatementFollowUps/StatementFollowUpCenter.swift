import Foundation
import Observation
import SwiftData

/// Keeps the dates that aren't part of a statement's record, works out what each account is waiting for, and does what the
/// person answers. It reads the statements that are saved and never changes one, and it never touches a transaction.
@MainActor
@Observable
final class StatementFollowUpCenter {
    /// One for each account that has a statement or a reminder, by name.
    private(set) var followUps: [StatementFollowUp] = []
    /// Goes up with every change, so screens and reminders follow.
    private(set) var version = 0
    private(set) var isAsking = false

    @ObservationIgnored private let store: StatementFollowUpStore
    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let reminders: DailyReminderService
    @ObservationIgnored private let calendar: () -> Calendar
    @ObservationIgnored private let settings: () -> EngagementSettings
    /// Statements waiting to be opened from "Shared with TallySeam".
    @ObservationIgnored var waitingFiles: () -> [StatementWaitingFile] = { [] }

    init(context: ModelContext, reminders: DailyReminderService, defaults: UserDefaults = .standard, calendar: @escaping () -> Calendar = { .current }) {
        self.context = context
        self.reminders = reminders
        self.calendar = calendar
        store = StatementFollowUpStore(defaults: defaults)
        settings = { EngagementSettings.load(defaults) }
    }

    private func today(_ now: Date) -> DayKey { DayKey(now, calendar: calendar()) }

    private func change(now: Date, _ edit: (inout StatementFollowUpState) -> Void) {
        var state = store.state
        edit(&state)
        if state != store.state { store.state = state }
        refresh(now: now)
        reminders.refresh(now: now)
    }

    private func changeSchedule(_ account: UUID, now: Date, _ edit: (inout StatementSchedule) -> Void) {
        change(now: now) { state in
            var schedule = state.schedules[account] ?? StatementSchedule()
            edit(&schedule)
            state.schedules[account] = schedule
        }
    }

    // MARK: Reading

    /// Statement reminders were chosen in Getting Started.
    var isWanted: Bool { store.state.isWanted }
    func schedule(_ account: UUID) -> StatementSchedule { store.state.schedules[account] ?? StatementSchedule() }
    func times(_ statement: UUID) -> StatementTimes? { store.state.statements.first { $0.statementId == statement } }

    /// The accounts as they are now. nil when something couldn't be read: then nothing is said and nothing is forgotten.
    func accounts() -> [StatementFollowUpAccount]? { load(store.state).map { $0.filter { !$0.statements.isEmpty || $0.schedule.isOn } } }

    func account(_ id: UUID) -> StatementFollowUpAccount? { accounts()?.first { $0.id == id } }

    private func load(_ state: StatementFollowUpState) -> [StatementFollowUpAccount]? {
        guard let accounts = try? context.fetch(FetchDescriptor<FinancialAccount>()),
              let statements = try? context.fetch(FetchDescriptor<ImportedStatement>()) else { return nil }
        guard !accounts.isEmpty else { return [] }
        guard let lines = statements.isEmpty ? [] : try? context.fetch(FetchDescriptor<StatementTransaction>()) else { return nil }
        let cal = calendar()
        let times = Dictionary(state.statements.map { ($0.statementId, $0) }, uniquingKeysWith: { a, _ in a })
        let byStatement = Dictionary(grouping: lines, by: \.statementId)
        let byAccount = Dictionary(grouping: statements, by: \.accountId)
        return accounts.map { account in
            StatementFollowUpAccount(id: account.id, name: account.nickname, schedule: state.schedules[account.id] ?? StatementSchedule(),
                                     statements: (byAccount[account.id] ?? []).map { s in
                let own = byStatement[s.id] ?? [], known = times[s.id]
                // A day of issue that was only guessed isn't a fact to learn from.
                let issued = known?.issued.flatMap { $0.source == .estimated ? nil : $0.day }
                return StatementFollowUpItem(
                    history: StatementHistoryItem(id: s.id, issued: issued, closed: s.periodEnd.map { DayKey($0, calendar: cal) },
                                                  // Not seen by TallySeam: restored from a backup, or from before there were follow-ups.
                                                  imported: known.map { DayKey($0.importedAt, calendar: cal) },
                                                  sharedOn: known?.sharedAt.map { DayKey($0, calendar: cal) }),
                    importedAt: s.importedAt, openLines: own.filter { $0.status == .unmatched || $0.status == .suggested }.count,
                    lineCount: own.count, isReconciled: s.reconciliationStatus == .reconciled)
            })
        }.sorted { ($0.name.lowercased(), $0.id.uuidString) < ($1.name.lowercased(), $1.id.uuidString) }
    }

    // MARK: Following

    /// Reads everything again: after a save, when a day starts, and when TallySeam comes back.
    func refresh(now: Date = .now) {
        var state = store.state
        guard let loaded = load(state) else { return }
        note(loaded, in: &state, now: now)
        if state != store.state { store.state = state }
        let files = waitingFiles(), today = today(now)
        let next = loaded.filter { !$0.statements.isEmpty || $0.schedule.isOn }.compactMap { StatementFollowUpRules.followUp($0, waiting: files, today: today) }
        guard next != followUps else { return }
        followUps = next
        version += 1
    }

    /// Writes down when a review and a reconciliation were finished, and forgets what no longer exists.
    private func note(_ accounts: [StatementFollowUpAccount], in state: inout StatementFollowUpState, now: Date) {
        let items = Dictionary(accounts.flatMap(\.statements).map { ($0.history.id, $0) }, uniquingKeysWith: { a, _ in a })
        state.statements = state.statements.compactMap { times in
            guard let item = items[times.statementId] else { return nil }
            var times = times
            times.reviewedAt = item.openLines == 0 ? times.reviewedAt ?? now : nil
            times.reconciledAt = item.isReconciled ? times.reconciledAt ?? now : nil
            return times
        }
        let known = Set(accounts.map(\.id))
        state.schedules = state.schedules.filter { known.contains($0.key) }
        for (id, schedule) in state.schedules {
            guard let account = accounts.first(where: { $0.id == id }) else { continue }
            var schedule = schedule
            // The chosen day did its work once a statement from around then is here.
            if let chosen = schedule.chosenDay, let last = account.latest?.history.day, last.days(to: chosen) <= StatementFollowUpRules.chosenDayWindow { schedule.chosenDay = nil }
            if let until = schedule.snoozedUntil, until <= today(now) { schedule.snoozedUntil = nil }
            state.schedules[id] = schedule
        }
    }

    /// A statement was just saved. `sharedAt` comes from the share sheet's file, which is deleted after this.
    func statementSaved(_ statement: ImportedStatement, issueDate: Date?, issueSource: StatementDateSource = .extracted, periodEndSource: StatementDateSource?,
                        sharedAt: Date?, now: Date = .now) {
        let cal = calendar()
        let times = StatementTimes(statementId: statement.id, accountId: statement.accountId,
                                   issued: issueDate.map { StatementDate(day: DayKey($0, calendar: cal), source: issueSource) }
                                       ?? statement.periodEnd.map { StatementDate(day: DayKey($0, calendar: cal), source: .estimated) },
                                   periodEndSource: statement.periodEnd == nil ? nil : periodEndSource ?? .extracted, sharedAt: sharedAt, importedAt: now)
        change(now: now) { state in
            state.statements.removeAll { $0.statementId == times.statementId }
            state.statements.append(times)
            // What was put off or skipped was about a statement before this one.
            state.schedules[times.accountId]?.snoozedUntil = nil
        }
    }

    // MARK: The question after an import

    /// What to ask about this account: the day the next statement may be ready. nil when there is nothing to ask.
    struct Question: Equatable {
        var accountId: UUID
        var accountName: String
        /// Chosen in Getting Started: only the day is confirmed.
        var isWanted: Bool
        var suggestion: StatementDate?
        /// How the suggestion came about.
        var isFromHistory: Bool
    }

    func question(for account: UUID, now: Date = .now) -> Question? {
        guard settings().isOn(.statements), !schedule(account).isAnswered, let account = self.account(account) else { return nil }
        let today = today(now)
        let predicted = StatementPredictor.predict(account.history)
        var asked = account
        asked.schedule = StatementSchedule(isOn: true)
        let suggestion = predicted == nil ? StatementFollowUpRules.suggestion(account, today: today) : StatementFollowUpRules.expectation(asked, today: today).flatMap { $0.day >= today ? $0 : nil }
        return Question(accountId: account.id, accountName: account.name, isWanted: isWanted, suggestion: suggestion, isFromHistory: predicted != nil)
    }

    /// "Remind Me" with the suggested day, or "Choose a Date". Asks for notifications when that hasn't happened, unless they
    /// chose to have check-ins only inside TallySeam. Without them Home still has the card. Returns whether one can come.
    @discardableResult
    func turnOn(_ account: UUID, chosenDay: DayKey? = nil, now: Date = .now) async -> Bool {
        guard !isAsking else { return false }
        changeSchedule(account, now: now) {
            $0.isOn = true
            $0.isAnswered = true
            $0.assumesMonthly = true
            $0.snoozedUntil = nil
            $0.skipped = nil
            if let chosenDay { $0.chosenDay = chosenDay }
        }
        guard settings().frequency != .inAppOnly else { return false }
        isAsking = true
        defer { isAsking = false }
        let isAllowed: Bool = switch await reminders.authorization() {
        case .allowed: true
        case .denied: false
        case .notDetermined: await reminders.requestAuthorization()
        }
        if isAllowed { reminders.refresh(now: now) }
        return isAllowed
    }

    /// "Not Now", and the switch in the account's settings.
    func turnOff(_ account: UUID, now: Date = .now) {
        changeSchedule(account, now: now) {
            $0.isOn = false
            $0.isAnswered = true
            $0.chosenDay = nil
            $0.snoozedUntil = nil
        }
    }

    // MARK: Answers

    /// "Later": back in two days, once.
    func snooze(_ account: UUID, now: Date = .now) {
        let until = today(now).adding(days: StatementFollowUpRules.snoozeDays)
        changeSchedule(account, now: now) { $0.snoozedUntil = until }
    }

    /// Nothing more about this statement; the one after it is expected in its turn.
    func skip(_ account: UUID, now: Date = .now) {
        guard let day = followUps.first(where: { $0.accountId == account })?.expected?.day else { return }
        changeSchedule(account, now: now) {
            $0.skipped = day
            $0.snoozedUntil = nil
            if $0.chosenDay == day { $0.chosenDay = nil }
        }
    }

    func setDelay(_ days: Int?, for account: UUID, now: Date = .now) { changeSchedule(account, now: now) { $0.delay = days } }

    func setChosenDay(_ day: DayKey?, for account: UUID, now: Date = .now) {
        changeSchedule(account, now: now) {
            $0.chosenDay = day
            $0.snoozedUntil = nil
            $0.skipped = nil
        }
    }

    func setWanted(_ on: Bool, now: Date = .now) { change(now: now) { $0.isWanted = on } }

    /// Delete All Data.
    func erase() {
        store.removeAll()
        followUps = []
        version += 1
    }

    // MARK: For the reminders and check-ins

    /// The days with a reminder about a statement, and what each is about.
    func reminderDays(now: Date) -> [DayKey: [String]] {
        guard settings().isOn(.statements) else { return [:] }
        let today = today(now)
        var days: [DayKey: [String]] = [:]
        for f in followUps {
            guard let day = StatementFollowUpRules.reminderDay(f, today: today), let topic = f.topic else { continue }
            days[day, default: []].append(topic)
        }
        return days
    }

    /// What a check-in inside TallySeam may ask about today.
    func waitingTopics() -> [String] { followUps.filter { $0.status == .waitingForImport }.compactMap(\.topic) }

    /// Any account whose statement still hasn't come, so a delivered reminder still makes sense.
    var isWaiting: Bool { followUps.contains { $0.status.asksForImport } }
}
