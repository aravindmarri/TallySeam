import AppIntents
import Foundation
import Observation
import UserNotifications

// Momentum Phase 12 (Apple ecosystem): Siri phrases, Spotlight, the Shortcuts app and the Action button.
//
// Every action here only opens TallySeam at a screen. None of them reads, speaks, shows or writes a figure, so nothing
// financial is exposed on a locked iPhone, through Siri or in the Shortcuts app. The screen opens once TallySeam is
// in the foreground and its own app lock (if on) is unlocked, and Quick Capture saves nothing until the user saves.
// "Add an Entry" also takes down one sentence, which waits in memory for at most five minutes and opens as a review.
// They live in the app target, so they need no extension, App Group, entitlement or new bundle identifier.

/// A screen an App Shortcut or a tapped reminder asked TallySeam to open.
enum AppShortcutDestination: Sendable, Hashable, CaseIterable {
    case addExpense, addIncome, dailyTally, inbox, allowance
    /// The camera for a receipt, and the Tally Rings (Control Center, a widget or a shortcut).
    case scanReceipt, rings
    /// Recurring Bills, opened by a bill reminder: at the bill it names, or at the list when it names none.
    case bills(UUID?)
    /// Opened by a reminder that is about more than the day: a review that is ready, days to catch up on, or a day whose
    /// records changed.
    case monthlyReview, weeklyReview, catchUp, changedDay
    /// The Import tab, opened by a reminder about an expected statement.
    case importStatement
    /// Tally Voice, at the review of what was given to Siri or a shortcut. nil opens it to speak or type.
    case entry(SiriEntryRequest?)

    /// It holds the user's own words, so it isn't kept a moment longer than it can be used.
    var holdsWords: Bool { if case .entry(.some) = self { true } else { false } }

    static let allCases: [AppShortcutDestination] = [.addExpense, .addIncome, .dailyTally, .inbox, .allowance, .scanReceipt, .rings, .bills(nil), .monthlyReview,
                                                     .weeklyReview, .catchUp, .changedDay, .importStatement, .entry(nil)]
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
    /// The request came from a tap on a reminder about the day or a review, not from a shortcut or a bill reminder.
    private(set) var isFromDailyReminder = false
    private var expiry: Task<Void, Never>?

    init() {}

    /// The newest request replaces any earlier one.
    func request(_ destination: AppShortcutDestination, fromDailyReminder: Bool = false, now: Date) {
        pending = destination
        requestedAt = now
        isFromDailyReminder = fromDailyReminder
        expiry?.cancel()
        expiry = nil
        guard destination.holdsWords else { return }
        // TallySeam may stay locked: the words are forgotten after five minutes even if nobody asks for them.
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(Self.freshness))
            guard !Task.isCancelled else { return }
            self?.forgetOldWords(now: .now)
        }
    }

    /// Drops a request holding the user's words once it is too old to open.
    func forgetOldWords(now: Date) {
        guard pending?.holdsWords == true, let requestedAt, now.timeIntervalSince(requestedAt) >= Self.freshness - 1 else { return }
        reset()
    }

    /// The screen to open now, handed out once. nil when there's none or it's too old (or dated in the future, as
    /// after a clock change).
    func take(now: Date) -> AppShortcutDestination? {
        let destination = pending
        let at = requestedAt
        reset()
        guard let destination, let at else { return nil }
        let age = now.timeIntervalSince(at)
        guard age >= -60, age <= Self.freshness else { return nil }
        return destination
    }

    func reset() {
        pending = nil
        requestedAt = nil
        expiry?.cancel()
        expiry = nil
    }
}

/// What an open request does to the app's routes. Pure, so it can be tested without a scene.
enum AppShortcutRouting {
    /// The screen asked for is the one that is open, as after a second tap on the same widget. The request is done then:
    /// kept, it would bring the screen back as soon as it is closed. What was said to Siri is always something new.
    @MainActor
    static func isShowing(_ destination: AppShortcutDestination, in app: AppContainer, now: Date = .now) -> Bool {
        switch destination {
        case .addExpense: app.quickCapture == .new(.expense)
        case .addIncome: app.quickCapture == .new(.income)
        case .dailyTally: app.dailyReview?.day == DayKey(now, calendar: app.finance.calendar)
        case .inbox: app.inbox != nil
        case .allowance: app.allowanceRoute != nil
        case .scanReceipt: app.receiptScan != nil
        case .rings: app.ringsRoute != nil
        case .monthlyReview: app.storyRoute?.period == .month
        case .weeklyReview: app.storyRoute?.period == .week
        case .catchUp: app.catchUpRoute != nil
        case .changedDay: app.dailyReview != nil && app.dailyReview?.day == app.latestChangedDay(now: now) ?? DayKey(now, calendar: app.finance.calendar)
        case .importStatement: app.selectedTab == .scan
        case .bills(let id): app.billsRoute.map { id == nil || $0.billId == id } ?? false
        case .entry(let request): request == nil && app.siriEntryRoute != nil
        }
    }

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
        case .scanReceipt:
            app.selectedTab = .scan
            app.receiptScan = ReceiptScanRoute()
        case .rings:
            app.selectedTab = .home
            app.ringsRoute = TallyRingsRoute()
        case .monthlyReview: app.presentStory(.month)
        case .weeklyReview: app.presentStory(.week)
        case .catchUp: app.presentCatchUp()
        // Reviewed since the reminder was sent: today instead.
        case .changedDay: app.presentDailyReview(app.latestChangedDay(now: .now))
        case .importStatement: app.selectedTab = .scan
        case .bills(let id):
            // A bill deleted since the reminder was sent opens the list, never an empty screen.
            app.billsRoute = BillsRoute(billId: id.flatMap { (try? app.bills.fetch(id: $0))?.id })
        case .entry(let request):
            app.siriEntryRoute = SiriEntryRoute(request: request)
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
            let isDaily = response.notification.request.identifier.hasPrefix(DailyReminderPlanner.idPrefix)
            Task { @MainActor in AppShortcutRouter.shared.request(destination, fromDailyReminder: isDaily, now: .now) }
        }
        completionHandler()
    }

    /// The screen for a reminder, from the identifier it was scheduled with. nil for anything else.
    static func destination(for identifier: String) -> AppShortcutDestination? {
        if identifier.hasPrefix(DailyReminderPlanner.idPrefix) {
            return switch DailyReminderPlanner.kind(in: identifier) {
            case .monthlyReview: .monthlyReview
            case .weeklyReview: .weeklyReview
            case .catchUp: .catchUp
            case .inbox: .inbox
            case .changedActivity: .changedDay
            case .statement: .importStatement
            default: .dailyTally
            }
        }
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

struct ScanReceiptIntent: AppIntent {
    static let title: LocalizedStringResource = "Scan Receipt"
    static let description = IntentDescription("Opens the camera in TallySeam to photograph a receipt. Nothing is recorded until you review it.")
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.request(.scanReceipt, now: .now)
        return .result()
    }
}

struct OpenTallyRingsIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Tally Rings"
    static let description = IntentDescription("Opens your Tally Rings in TallySeam: the reviews of this week and month.")
    static var openAppWhenRun: Bool { true }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult {
        AppShortcutRouter.shared.request(.rings, now: .now)
        return .result()
    }
}

/// "Add an Entry": Siri asks for one sentence, or Shortcuts passes it in. The sentence isn't part of the phrase, because a
/// phrase can hold only a fixed set of choices, never free text (docs/SIRI_SETUP.md). The action checks only whether an
/// amount was said, asks once if not, and opens the review in TallySeam. Its replies are fixed sentences: nothing recorded,
/// no total and nothing that was said is ever spoken or shown back. It is never donated, so what was said isn't suggested later.
struct AddEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Add an Entry"
    static let description = IntentDescription("Takes down one sentence, such as “spent 25 dollars at Walmart”, and opens it in TallySeam for you to check. Nothing is recorded until you do.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Entry", description: "What you spent, received or moved, in your own words.",
               requestValueDialog: "What did you spend or receive?")
    var entry: String

    @Parameter(title: "Amount", description: "Asked for only when the entry has no amount.", requestValueDialog: "How much was it?")
    var amount: String?

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$entry) to TallySeam") }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        switch SiriEntryStep.next(entry: entry, amount: amount) {
        case .askForEntry:
            throw $entry.needsValueError("What did you spend or receive?")
        case .askForAmount:
            throw $amount.needsValueError("How much was it?")
        case .notAnEntry:
            return .result(dialog: "TallySeam only takes down entries here. Open it to see your money.")
        case .review(let request):
            AppShortcutRouter.shared.request(.entry(request), now: .now)
            return .result(dialog: "Check it in TallySeam. Nothing is recorded yet.")
        }
    }
}

/// What the "Prepare an Entry" action can prepare. Transfers and card payments need two accounts, so they are said or
/// entered in TallySeam.
enum EntryKindOption: String, AppEnum {
    case expense, income, refund, familySupport

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Type"
    static let caseDisplayRepresentations: [EntryKindOption: DisplayRepresentation] = [
        .expense: "Expense", .income: "Income", .refund: "Refund", .familySupport: "Family Support",
    ]

    var kind: SiriEntryDetails.Kind {
        switch self {
        case .expense: .expense
        case .income: .income
        case .refund: .refund
        case .familySupport: .familySupport
        }
    }
}

/// "Prepare an Entry": for a shortcut that already has the values (a number asked for in a menu, a line of a file, a
/// calendar event). Tally Tap takes only card payments from an automation and keeps them as unconfirmed captures; this also
/// takes income, refunds, family support and a date, and opens straight at the review.
struct PrepareEntryIntent: AppIntent {
    static let title: LocalizedStringResource = "Prepare an Entry"
    static let description = IntentDescription("Opens an expense, income, refund or family support entry in TallySeam with the values from your shortcut, for you to check. Nothing is recorded until you do.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication
    static var openAppWhenRun: Bool { true }

    @Parameter(title: "Type", default: .expense)
    var kind: EntryKindOption

    @Parameter(title: "Amount", requestValueDialog: "How much was it?")
    var amount: IntentCurrencyAmount

    @Parameter(title: "Merchant or Description", description: "Who it was with, or what it was for.")
    var name: String?

    @Parameter(title: "Date", description: "The day it happened. Without it, today is suggested.")
    var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Prepare \(\.$kind) of \(\.$amount) in TallySeam") {
            \.$name
            \.$date
        }
    }

    init() {}

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let details = SiriEntryDetails(kind: kind.kind, amount: amount.amount, currencyCode: amount.currencyCode, name: name, date: date)
        AppShortcutRouter.shared.request(.entry(.details(details)), now: .now)
        return .result(dialog: "Check it in TallySeam. Nothing is recorded yet.")
    }
}

/// Phrases for Siri and Spotlight. Each also appears in the Shortcuts app, where it can be assigned to the Action
/// button. On iOS 17 that is also the way to have one in Control Center's Shortcuts; from iOS 18 TallySeam has buttons of
/// its own there (TallySeamWidgets/TallySeamControls.swift). iOS allows ten in total.
struct TallySeamShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddEntryIntent(),
                    phrases: ["Add an entry in \(.applicationName)", "Add an entry to \(.applicationName)",
                              "Tell \(.applicationName) what I spent", "Tell \(.applicationName) what I received"],
                    shortTitle: "Add an Entry", systemImageName: "text.bubble")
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
        AppShortcut(intent: ScanReceiptIntent(),
                    phrases: ["Scan a receipt in \(.applicationName)", "Scan a receipt with \(.applicationName)"],
                    shortTitle: "Scan Receipt", systemImageName: "doc.text.viewfinder")
        AppShortcut(intent: OpenTallyRingsIntent(),
                    phrases: ["Open my Tally Rings in \(.applicationName)", "Show my rings in \(.applicationName)"],
                    shortTitle: "Tally Rings", systemImageName: "circle.circle")
    }
}
