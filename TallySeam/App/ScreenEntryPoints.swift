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
    init(_ link: WidgetLink) {
        self = switch link {
        case .allowance: .allowance
        case .rings: .rings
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
        router.request(AppShortcutDestination(link), now: now)
        return true
    }
}
