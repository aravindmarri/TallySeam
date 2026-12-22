import AppIntents
import Foundation
import Observation
import UserNotifications

// Momentum Phase 12 (Apple ecosystem): Siri phrases, Spotlight, the Shortcuts app and the Action button.
//
// Every action here only opens TallySeam at a screen. None of them reads, speaks, shows or writes a figure, so nothing
// financial is exposed on a locked iPhone, through Siri or in the Shortcuts app. The screen opens once TallySeam is
// in the foreground and its own app lock (if on) is unlocked, and Quick Capture saves nothing until the user saves.
// They live in the app target, so they need no extension, App Group, entitlement or new bundle identifier.

/// A screen an App Shortcut or a tapped reminder asked TallySeam to open.
enum AppShortcutDestination: Sendable, Hashable, CaseIterable {
    case addExpense, addIncome, dailyTally, inbox, allowance
    /// Recurring Bills, opened by a bill reminder: at the bill it names, or at the list when it names none.
    case bills(UUID?)

    static let allCases: [AppShortcutDestination] = [.addExpense, .addIncome, .dailyTally, .inbox, .allowance, .bills(nil)]
}

/// Holds the one screen an App Shortcut or a reminder asked for, in memory only, until TallySeam is open, unlocked and idle.
/// A request older than five minutes is dropped, so an old request never opens a screen unexpectedly later.
@MainActor
@Observable
final class AppShortcutRouter {
    static let shared = AppShortcutRouter()
    /// How long a request waits for TallySeam to be unlocked.
    static let freshness: TimeInterval = 300

    private(set) var pending: AppShortcutDestination?
    private(set) var requestedAt: Date?

    init() {}

    /// The newest request replaces any earlier one.
    func request(_ destination: AppShortcutDestination, now: Date) {
        pending = destination
        requestedAt = now
    }

    /// The screen to open now, handed out once. nil when there's none or it's too old (or dated in the future, as
    /// after a clock change).
    func take(now: Date) -> AppShortcutDestination? {
        let destination = pending
        let at = requestedAt
        pending = nil
        requestedAt = nil
        guard let destination, let at else { return nil }
        let age = now.timeIntervalSince(at)
        guard age >= -60, age <= Self.freshness else { return nil }
        return destination
    }

    func reset() {
        pending = nil
        requestedAt = nil
    }
}

/// What an open request does to the app's routes. Pure, so it can be tested without a scene.
enum AppShortcutRouting {
    /// Opens the screen for `destination`. Returns false when it can't be opened now (the getting-started guide is
    /// showing), in which case nothing changes.
    @MainActor
    @discardableResult
    static func open(_ destination: AppShortcutDestination, in app: AppContainer) -> Bool {
        guard app.onboarding == nil else { return false }
        switch destination {
        case .addExpense: app.presentQuickCapture(.new(.expense))
        case .addIncome: app.presentQuickCapture(.new(.income))
        case .dailyTally: app.presentDailyReview()
        case .inbox: app.presentInbox()
        case .allowance:
            app.selectedTab = .home
            app.allowanceRoute = DailyAllowanceRoute()
        case .bills(let id):
            // A bill deleted since the reminder was sent opens the list, never an empty screen.
            app.billsRoute = BillsRoute(billId: id.flatMap { (try? app.bills.fetch(id: $0))?.id })
        }
        return true
    }
}

// MARK: Reminders

/// Opens the right screen when a reminder is tapped. It only asks `AppShortcutRouter`, so the screen waits for the app
/// lock and for anything already open, the same as an App Shortcut. Nothing is recorded, and reminders that arrive
/// while TallySeam is open stay quiet, as before.
final class ReminderTapHandler: NSObject, UNUserNotificationCenterDelegate, Sendable {
    static let shared = ReminderTapHandler()

    /// Set before the app finishes launching, so a tap that starts TallySeam is delivered too.
    static func install() { UNUserNotificationCenter.current().delegate = shared }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
           let destination = Self.destination(for: response.notification.request.identifier) {
            Task { @MainActor in AppShortcutRouter.shared.request(destination, now: .now) }
        }
        completionHandler()
    }

    /// The screen for a reminder, from the identifier it was scheduled with. nil for anything else.
    static func destination(for identifier: String) -> AppShortcutDestination? {
        if identifier.hasPrefix(DailyReminderPlanner.idPrefix) { return .dailyTally }
        guard identifier.hasPrefix(BillReminderPlanner.idPrefix) else { return nil }
        return .bills(BillReminderPlanner.billId(in: identifier))
    }
}

// MARK: Actions

struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Expense"
    static let description = IntentDescription("Opens Quick Capture in TallySeam for a new expense. Nothing is saved until you save it.")
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.request(.addExpense, now: .now)
        return .result()
    }
}

struct AddIncomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Income"
    static let description = IntentDescription("Opens Quick Capture in TallySeam for new income. Nothing is saved until you save it.")
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.request(.addIncome, now: .now)
        return .result()
    }
}

struct OpenDailyTallyIntent: AppIntent {
    static let title: LocalizedStringResource = "Review Today"
    static let description = IntentDescription("Opens today's Daily Tally review in TallySeam.")
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.request(.dailyTally, now: .now)
        return .result()
    }
}

struct OpenFinancialInboxIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Financial Inbox"
    static let description = IntentDescription("Opens the Financial Inbox in TallySeam: drafts, receipts and statements waiting for you.")
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.request(.inbox, now: .now)
        return .result()
    }
}

struct OpenDailyAllowanceIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Daily Allowance"
    static let description = IntentDescription("Opens today's allowance in TallySeam. The amount is shown only inside the app.")
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.request(.allowance, now: .now)
        return .result()
    }
}

/// Phrases for Siri and Spotlight. Each also appears in the Shortcuts app, where it can be assigned to the Action
/// button or added to Control Center through the Shortcuts control.
struct TallySeamShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddExpenseIntent(),
                    phrases: ["Add an expense in \(.applicationName)", "Log spending in \(.applicationName)",
                              "Quick capture in \(.applicationName)"],
                    shortTitle: "Add Expense", systemImageName: "minus.circle")
        AppShortcut(intent: AddIncomeIntent(),
                    phrases: ["Add income in \(.applicationName)", "Log income in \(.applicationName)"],
                    shortTitle: "Add Income", systemImageName: "plus.circle")
        AppShortcut(intent: OpenDailyTallyIntent(),
                    phrases: ["Review my day in \(.applicationName)", "Open Daily Tally in \(.applicationName)"],
                    shortTitle: "Review Today", systemImageName: "checkmark.seal")
        AppShortcut(intent: OpenFinancialInboxIntent(),
                    phrases: ["Open my \(.applicationName) inbox", "Open Financial Inbox in \(.applicationName)"],
                    shortTitle: "Financial Inbox", systemImageName: "tray")
        AppShortcut(intent: OpenDailyAllowanceIntent(),
                    phrases: ["Open my daily allowance in \(.applicationName)", "Open Daily Allowance in \(.applicationName)"],
                    shortTitle: "Daily Allowance", systemImageName: "calendar.day.timeline.left")
    }
}
