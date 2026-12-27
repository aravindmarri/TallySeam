import Foundation

// The ways into a screen from outside the app that aren't an App Shortcut or a reminder: a tap on a widget and a Control
// Center button. Both only ask `AppShortcutRouter`, so a screen waits for the app lock and for anything already open, and
// an old request never opens anything later.

/// The camera for a receipt, asked for from outside.
struct ReceiptScanRoute: Identifiable, Equatable {
    var id = UUID()
}

/// The Tally Rings opened as a sheet.
struct TallyRingsRoute: Identifiable, Equatable {
    var id = UUID()
}

extension AppShortcutDestination {
    /// nil for a widget that only brings TallySeam to the front.
    init?(_ link: WidgetLink) {
        switch link {
        case .allowance: self = .allowance
        case .rings: self = .rings
        case .addExpense: self = .addExpense
        case .addIncome: self = .addIncome
        case .scanReceipt: self = .scanReceipt
        case .reviewToday: self = .dailyTally
        case .inbox: self = .inbox
        case .bills: self = .bills(nil)
        case .importStatement: self = .importStatement
        case .monthlyReview: self = .monthlyReview
        case .weeklyReview: self = .weeklyReview
        case .app: return nil
        }
    }

    init(_ screen: TallySeamScreen) {
        self = switch screen {
        case .addExpense: .addExpense
        case .addIncome: .addIncome
        case .scanReceipt: .scanReceipt
        case .reviewToday: .dailyTally
        case .inbox: .inbox
        case .allowance: .allowance
        case .rings: .rings
        }
    }
}

@MainActor
enum ScreenEntryPoints {
    /// Called as TallySeam starts, before a control's action can run.
    static func install(router: AppShortcutRouter = .shared) {
        ScreenHandOff.handler = { router.request(AppShortcutDestination($0), now: .now) }
    }

    /// A widget's address, or nothing at all: any other URL is ignored.
    @discardableResult
    static func open(_ url: URL, router: AppShortcutRouter = .shared, now: Date = .now) -> Bool {
        guard let link = WidgetLink(url) else { return false }
        if let destination = AppShortcutDestination(link) { router.request(destination, now: now) }
        return true
    }
}
