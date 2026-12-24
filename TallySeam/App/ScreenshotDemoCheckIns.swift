#if DEBUG
import Foundation

/// Debug-only states of Smart Check-Ins for the screenshots and UI tests, on top of the demo data (ScreenshotDemo.swift).
/// `--tallyseam-engagement=<state>` picks one. Without it the demo never shows a check-in, so other tests and the App Store
/// screenshots aren't interrupted. The clock of what is shown is fixed, so a picture looks the same at any hour.
enum DemoEngagement: String, CaseIterable {
    // A check-in on Home.
    case dailyEmpty, dailySome, evening, inbox, changed, welcomeBack, weekly, monthly, balances, smartTime
    /// The app lock is on: the check-in comes only after unlocking.
    case locked
    /// Several things are waiting at once; only the monthly review is offered.
    case everything
    // Settings, with nothing shown on Home.
    case fixed, smart, paused
    /// The real iOS notifications, at a fixed time eight minutes from now, off until the test turns them on.
    case notification

    static let argumentPrefix = "--tallyseam-engagement="

    static var requested: DemoEngagement? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(argumentPrefix) }.flatMap { DemoEngagement(rawValue: String($0.dropFirst(argumentPrefix.count))) }
    }

    private var hour: Int { self == .evening ? 19 : 14 }
    private var isAboutSettings: Bool { [.fixed, .smart, .paused, .notification].contains(self) }

    /// What time it is for the check-in: 2:30 PM or 7:30 PM today.
    func shownAt(_ now: Date, calendar: Calendar) -> Date { calendar.date(bySettingHour: hour, minute: 30, second: 0, of: now) ?? now }

    private var topics: Set<CheckInTopic> {
        switch self {
        case .dailyEmpty, .dailySome, .evening, .changed, .locked: [.daily]
        case .inbox: [.inbox]
        case .welcomeBack: [.catchUp]
        case .weekly: [.weekly]
        case .monthly: [.monthly]
        case .balances: [.balances]
        case .smartTime: []
        case .everything, .fixed, .smart, .paused, .notification: Set(CheckInTopic.allCases)
        }
    }

    // MARK: What the demo data leaves out or adds

    var leavesTodayEmpty: Bool { self == .dailyEmpty || self == .locked }
    var addsLunchToday: Bool { self == .dailySome || self == .evening || self == .everything }
    var addsInboxDrafts: Bool { self == .inbox || self == .everything }
    /// Days before today that are reviewed. The story of last month also has a run of them in that month.
    func reviewedDaysAgo(_ now: Date, calendar: Calendar) -> [Int] {
        guard self == .monthly else { return self == .welcomeBack ? [9, 10, 11, 12] : [1, 2, 3, 5, 6] }
        let day = calendar.component(.day, from: now)
        return Array(Set([1, 2, 3, 5, 6] + (day + 4...day + 21))).sorted()
    }
    var skipsThisMonthsBalances: Bool { self == .balances }
    /// So that yesterday was the last day of a week.
    func firstDayOfWeek(_ now: Date, calendar: Calendar) -> Int? { self == .weekly ? calendar.component(.weekday, from: now) : nil }

    var scheduler: any NotificationScheduling { self == .notification ? SystemNotificationScheduler() : SilentNotificationScheduler(isAllowed: true) }
    var authenticator: any DeviceAuthenticating { self == .locked ? DemoAuthenticator() : LocalDeviceAuthenticator() }

    // MARK: Choices and history

    /// A private set of preferences, started afresh at every launch.
    static func defaults(for state: DemoEngagement?, now: Date, calendar: Calendar) -> UserDefaults {
        let name = "TallySeamScreenshotsReminders"
        guard let defaults = UserDefaults(suiteName: name) else { return .standard }
        defaults.removePersistentDomain(forName: name)
        let today = DayKey(now, calendar: calendar)
        var settings = EngagementSettings()
        var history = EngagementHistory()
        var routine = LearnedRoutine()
        if let state {
            settings.topicsOff = Set(CheckInTopic.allCases).subtracting(state.topics)
            settings.daily.minuteOfDay = 19 * 60 + 30
            switch state {
            case .fixed: settings.daily.isEnabled = true; settings.frequency = .selectedDays; settings.daily.weekdays = [2, 3, 4, 5, 6]
            case .paused: settings.daily.isEnabled = true; settings.daily.pausedThrough = today.adding(days: 6)
            case .smart:
                settings.daily.isEnabled = true
                settings.usesSmartTiming = true
                settings.learnsRoutine = true
                routine.smartTime = SmartTimeState(times: ReminderTimes(weekday: 12 * 60, weekend: 17 * 60), movedOn: today)
            case .smartTime:
                // "Later" at noon on three days points to noon.
                for daysAgo in [8, 6, 4] { history.record(.snoozed, kind: .nothingYet, minute: 12 * 60, on: today.adding(days: -daysAgo)) }
            // Long enough for a busy simulator to open the app, reach the settings and answer iOS before it is due.
            case .notification: settings.daily.minuteOfDay = RoutineClock.minute(of: now.addingTimeInterval(480), calendar: calendar)
            default: break
            }
        }
        // Today's one check-in has been, so none appears.
        if state?.isAboutSettings ?? true { history.record(.presented, kind: .nothingYet, on: today) }
        settings.save(defaults)
        EngagementStore(defaults: defaults).history = history
        EngagementStore(defaults: defaults).routine = routine
        return defaults
    }

    /// Records that need the finished container.
    @MainActor
    func addRecords(to app: AppContainer, now: Date, calendar: Calendar) throws {
        let yesterday = calendar.date(byAdding: .day, value: -1, to: now) ?? now
        if addsInboxDrafts {
            for (merchant, amount) in [("Corner Cafe", "12.40"), ("Fresh Mart", "36.15")] {
                var draft = TransactionDraft(currencyCode: "USD", date: yesterday)
                draft.type = .expense
                draft.merchant = merchant
                draft.amountText = amount
                _ = try app.inboxDrafts.saveDraft(draft, replacing: nil, now: yesterday)
            }
        }
        if self == .monthly {
            let earnedAt = calendar.date(byAdding: .day, value: -5, to: calendar.monthRange(containing: now).start) ?? now
            _ = try app.achievements.store.insert([TallyAchievementID.weeklyRhythm, .momentum].map {
                TallyAchievementFact(key: TallyAchievementKeys.earned($0), kind: .earned, achievementId: $0.rawValue, occurredAt: earnedAt, celebratedAt: earnedAt)
            })
        }
        if self == .changed {
            try app.transactions.insertImported([TransactionRecord(transactionDate: yesterday, createdAt: now, updatedAt: now, amountMinorUnits: 1_850,
                                                                   currencyCode: "USD", merchant: "Noodle House", title: "Lunch", transactionType: .expense)])
        }
    }
}

/// Stands in for Face ID in the demo: it takes a moment and then succeeds.
struct DemoAuthenticator: DeviceAuthenticating {
    func canAuthenticate() -> Bool { true }
    func authenticate(reason: String) async -> Bool {
        try? await Task.sleep(for: .seconds(4))
        return true
    }
    var biometryName: String { "Face ID" }
}
#endif
