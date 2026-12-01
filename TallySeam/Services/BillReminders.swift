import Foundation
import SwiftData
import UserNotifications

/// Reminder choices, kept in UserDefaults like the app's other preferences. Off by default.
/// The Settings screen reads and writes the same keys with `@AppStorage`, using the same defaults.
struct BillReminderSettings: Equatable, Sendable {
    static let enabledKey = "reminders.enabled"
    static let daysBeforeKey = "reminders.daysBefore"
    static let minuteOfDayKey = "reminders.minuteOfDay"
    static let showDetailsKey = "reminders.showDetails"
    /// On the due date, 1, 2 or 3 days before, or a week before.
    static let dayChoices = [0, 1, 2, 3, 7]
    static let defaultDaysBefore = 1
    static let defaultMinuteOfDay = 9 * 60

    var isEnabled = false
    var daysBefore = defaultDaysBefore
    /// Minutes after midnight, local time.
    var minuteOfDay = defaultMinuteOfDay
    /// Off: a reminder says only that a bill is due, so no name or amount shows on the Lock Screen.
    var showDetails = false

    static func load(_ defaults: UserDefaults = .standard) -> BillReminderSettings {
        var s = BillReminderSettings()
        s.isEnabled = defaults.bool(forKey: enabledKey)
        let days = defaults.object(forKey: daysBeforeKey) as? Int ?? defaultDaysBefore
        s.daysBefore = dayChoices.contains(days) ? days : defaultDaysBefore
        let minute = defaults.object(forKey: minuteOfDayKey) as? Int ?? defaultMinuteOfDay
        s.minuteOfDay = (0..<(24 * 60)).contains(minute) ? minute : defaultMinuteOfDay
        s.showDetails = defaults.bool(forKey: showDetailsKey)
        return s
    }

    static func daysBeforeLabel(_ days: Int) -> String {
        switch days {
        case 0: "On the due date"
        case 1: "1 day before"
        case 7: "1 week before"
        default: "\(days) days before"
        }
    }
}

/// What the planner needs from a bill, copied so planning is pure and testable.
struct BillReminderInput: Equatable, Sendable {
    var id: UUID
    var title: String
    var amountMinorUnits: Int64?
    var currencyCode: String
    var rule: RecurrenceRule
    var customIntervalDays: Int?
    var nextDueDate: Date
    var isActive: Bool
}

extension BillReminderInput {
    init(_ bill: RecurringBill) {
        self.init(id: bill.id, title: bill.title, amountMinorUnits: bill.expectedAmountMinorUnits, currencyCode: bill.currencyCode,
                  rule: bill.recurrenceRule, customIntervalDays: bill.customIntervalDays, nextDueDate: bill.nextDueDate,
                  isActive: bill.isActive)
    }
}

/// One local notification to schedule.
struct PlannedReminder: Equatable, Sendable {
    var id: String
    var fireDate: Date
    var title: String
    var body: String
}

/// Pure rules: which reminders to schedule, when, and what they say.
enum BillReminderPlanner {
    static let idPrefix = "bill-reminder."
    /// iOS keeps at most 64 pending notifications per app; stay below that.
    static let maxPending = 60
    static let occurrencesPerBill = 3
    static let horizonDays = 120

    static func plan(_ bills: [BillReminderInput], settings: BillReminderSettings, now: Date, calendar: Calendar) -> [PlannedReminder] {
        guard settings.isEnabled,
              let horizon = calendar.date(byAdding: .day, value: horizonDays, to: now) else { return [] }
        var items: [(bill: BillReminderInput, due: Date, fire: Date)] = []
        for bill in bills where bill.isActive {
            var due = bill.nextDueDate
            var scheduled = 0
            var steps = 0
            // An overdue bill keeps its old date until it is paid, so later dates are walked forward
            // (bounded, in case a weekly bill was left unpaid for years).
            while scheduled < occurrencesPerBill, due <= horizon, steps < 1_000 {
                steps += 1
                if let fire = fireDate(due: due, settings: settings, calendar: calendar), fire > now {
                    items.append((bill: bill, due: due, fire: fire))
                    scheduled += 1
                }
                guard let next = BillSchedule.nextDueDate(after: due, rule: bill.rule, customIntervalDays: bill.customIntervalDays,
                                                          calendar: calendar), next > due else { break }
                due = next
            }
        }
        let reminders: [PlannedReminder]
        if settings.showDetails {
            reminders = items.map { detailed($0.bill, due: $0.due, fire: $0.fire, settings: settings, calendar: calendar) }
        } else {
            // Without details, bills due on the same day share one reminder ("2 bills are due tomorrow").
            let byFire = Dictionary(grouping: items, by: { $0.fire })
            reminders = byFire.map { fire, group in
                PlannedReminder(id: idPrefix + "day." + dayKey(fire, calendar: calendar), fireDate: fire, title: "Bill Reminder",
                                body: privateBody(count: group.count, daysBefore: settings.daysBefore))
            }
        }
        return Array(reminders.sorted { ($0.fireDate, $0.id) < ($1.fireDate, $1.id) }.prefix(maxPending))
    }

    /// The chosen time, `daysBefore` days before the due day.
    static func fireDate(due: Date, settings: BillReminderSettings, calendar: Calendar) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: -settings.daysBefore, to: calendar.startOfDay(for: due)) else { return nil }
        return calendar.date(bySettingHour: settings.minuteOfDay / 60, minute: settings.minuteOfDay % 60, second: 0, of: day)
    }

    static func privateBody(count: Int, daysBefore: Int) -> String {
        let when = switch daysBefore {
        case 0: "today"
        case 1: "tomorrow"
        default: "in \(daysBefore) days"
        }
        let what = count == 1 ? "A bill is due \(when)." : "\(count) bills are due \(when)."
        return what + " Open TallySeam to see details."
    }

    private static func detailed(_ bill: BillReminderInput, due: Date, fire: Date, settings: BillReminderSettings,
                                 calendar: Calendar) -> PlannedReminder {
        let when: String
        switch settings.daysBefore {
        case 0: when = "Due today"
        case 1: when = "Due tomorrow"
        default:
            var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
            style.calendar = calendar
            style.timeZone = calendar.timeZone
            when = "Due " + due.formatted(style)
        }
        let amount = bill.amountMinorUnits.map { CurrencyMath.format($0, currencyCode: bill.currencyCode) } ?? "Amount varies"
        return PlannedReminder(id: idPrefix + bill.id.uuidString + "." + dayKey(due, calendar: calendar), fireDate: fire,
                               title: bill.title, body: "\(when) · \(amount)")
    }

    private static func dayKey(_ date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return String(format: "%04d%02d%02d%02d%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0, c.hour ?? 0, c.minute ?? 0)
    }
}

enum ReminderAuthorization: Sendable, Equatable {
    case notDetermined, denied, allowed
}

/// The notification calls the app makes, so tests can use a fake. Local notifications only.
protocol NotificationScheduling: Sendable {
    func authorization() async -> ReminderAuthorization
    func requestAuthorization() async -> Bool
    func pendingIdentifiers() async -> [String]
    func removePending(_ identifiers: [String]) async
    func add(_ reminder: PlannedReminder, calendar: Calendar) async throws
}

struct SystemNotificationScheduler: NotificationScheduling {
    func authorization() async -> ReminderAuthorization {
        switch await UNUserNotificationCenter.current().notificationSettings().authorizationStatus {
        case .notDetermined: .notDetermined
        case .denied: .denied
        default: .allowed
        }
    }

    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func pendingIdentifiers() async -> [String] {
        await UNUserNotificationCenter.current().pendingNotificationRequests().map(\.identifier)
    }

    func removePending(_ identifiers: [String]) async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func add(_ reminder: PlannedReminder, calendar: Calendar) async throws {
        let content = UNMutableNotificationContent()
        content.title = reminder.title
        content.body = reminder.body
        content.sound = .default
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: reminder.fireDate)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: reminder.id, content: content, trigger: trigger))
    }
}

/// Keeps the scheduled reminders in step with the bills and the user's choices. Every refresh replaces
/// all of TallySeam's bill reminders, so paid, edited, paused or deleted bills never leave a stale one.
@MainActor
final class BillReminderService {
    private let context: ModelContext
    private let scheduler: any NotificationScheduling
    private let defaults: UserDefaults
    private let calendar: Calendar
    private var current: Task<Void, Never>?

    init(context: ModelContext, scheduler: any NotificationScheduling = SystemNotificationScheduler(),
         defaults: UserDefaults = .standard, calendar: Calendar = .current) {
        self.context = context; self.scheduler = scheduler; self.defaults = defaults; self.calendar = calendar
    }

    func authorization() async -> ReminderAuthorization { await scheduler.authorization() }
    func requestAuthorization() async -> Bool { await scheduler.requestAuthorization() }

    /// Replans from the saved bills. Refreshes run one after another, and a newer one cancels an older one.
    @discardableResult
    func refresh(now: Date = .now) -> Task<Void, Never> {
        let settings = BillReminderSettings.load(defaults)
        let bills = (try? context.fetch(FetchDescriptor<RecurringBill>(predicate: #Predicate { $0.isActive }))) ?? []
        let plan = BillReminderPlanner.plan(bills.map(BillReminderInput.init), settings: settings, now: now, calendar: calendar)
        let previous = current
        previous?.cancel()
        let scheduler = scheduler, calendar = calendar
        let task = Task {
            await previous?.value
            await Self.apply(plan, scheduler: scheduler, calendar: calendar)
        }
        current = task
        return task
    }

    nonisolated static func apply(_ plan: [PlannedReminder], scheduler: any NotificationScheduling, calendar: Calendar) async {
        let old = await scheduler.pendingIdentifiers().filter { $0.hasPrefix(BillReminderPlanner.idPrefix) }
        if !old.isEmpty { await scheduler.removePending(old) }
        guard !plan.isEmpty, !Task.isCancelled, await scheduler.authorization() == .allowed else { return }
        for reminder in plan {
            if Task.isCancelled { return }
            try? await scheduler.add(reminder, calendar: calendar)
        }
    }
}
