#if DEBUG
import Foundation
import SwiftData

/// Debug-only states of the widgets for their pictures and UI tests, on top of the demo data (ScreenshotDemo.swift).
/// `--tallyseam-widgets=<state>` picks one. The widgets on the simulator's Home Screen then show the demo's figures: they
/// read the same small file as always, written by the same code.
enum DemoWidgets: String, CaseIterable {
    /// Without amounts, as TallySeam comes.
    case states
    /// "Show Amounts in Widgets" is on.
    case amounts
    /// It is on, and amounts are hidden in the app as well.
    case hidden
    /// The app lock is on.
    case locked
    /// There is no overall budget yet.
    case noBudget

    static let argumentPrefix = "--tallyseam-widgets="

    static var requested: DemoWidgets? {
        ProcessInfo.processInfo.arguments.first { $0.hasPrefix(argumentPrefix) }.flatMap { DemoWidgets(rawValue: String($0.dropFirst(argumentPrefix.count))) }
    }

    /// Unlocks by itself after a moment, so the state in the app can be looked at too.
    var authenticator: (any DeviceAuthenticating)? { self == .locked ? DemoAuthenticator() : nil }

    /// The choices of this state. Every demo launch starts from the defaults.
    static func choose(_ state: DemoWidgets?, defaults: UserDefaults = .standard) {
        let preferences = WidgetPreferences(defaults: defaults)
        preferences.reset()
        guard let state else { return }
        preferences.setShowAmounts(state == .amounts || state == .hidden || state == .locked)
        if state == .hidden { defaults.set(true, forKey: DisplayPrivacy.hideNetWorthKey) }
    }

    @MainActor
    func changeRecords(in app: AppContainer) throws {
        guard self == .noBudget else { return }
        let context = app.persistence.context
        for budget in try context.fetch(FetchDescriptor<Budget>()) where budget.categoryId == nil { context.delete(budget) }
        try context.save()
    }
}
#endif
