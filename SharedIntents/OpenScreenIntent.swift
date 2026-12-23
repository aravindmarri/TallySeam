import AppIntents
import Foundation

// The one action behind TallySeam's Control Center buttons, and "Open Screen" in the Shortcuts app.
//
// iOS opens an app from a control only for an `OpenIntent` that belongs to both the app and the widget extension, so this
// folder is compiled into both. The extension only names the screen; iOS brings TallySeam to the front and runs the action
// there. Nothing is read, shown or recorded by it.

/// A screen of TallySeam that a control can open.
enum TallySeamScreen: String, AppEnum, CaseIterable {
    case addExpense, addIncome, scanReceipt, reviewToday, inbox, allowance, rings

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "TallySeam Screen"
    static let caseDisplayRepresentations: [TallySeamScreen: DisplayRepresentation] = [
        .addExpense: "Add Expense",
        .addIncome: "Add Income",
        .scanReceipt: "Scan Receipt",
        .reviewToday: "Review Today",
        .inbox: "Financial Inbox",
        .allowance: "Daily Allowance",
        .rings: "Tally Rings",
    ]
}

extension TallySeamScreen {
    /// The six Control Center buttons, in the order Settings > Widgets shows them.
    static let controls: [TallySeamScreen] = [.addExpense, .addIncome, .scanReceipt, .reviewToday, .inbox, .allowance]

    /// What a button says. Only ever its name: Control Center is given no amount, count or state.
    var title: String {
        switch self {
        case .addExpense: "Add Expense"
        case .addIncome: "Add Income"
        case .scanReceipt: "Scan Receipt"
        case .reviewToday: "Review Today"
        case .inbox: "Financial Inbox"
        case .allowance: "Daily Allowance"
        case .rings: "Tally Rings"
        }
    }

    var symbol: String {
        switch self {
        case .addExpense: "minus.circle"
        case .addIncome: "plus.circle"
        case .scanReceipt: "doc.text.viewfinder"
        case .reviewToday: "checkmark.seal"
        case .inbox: "tray"
        case .allowance: "calendar.day.timeline.left"
        case .rings: "circle.circle"
        }
    }
}

struct OpenScreenIntent: OpenIntent {
    static let title: LocalizedStringResource = "Open Screen"
    static let description = IntentDescription("Opens TallySeam at a screen you choose. Amounts are shown only inside the app.")

    @Parameter(title: "Screen")
    var target: TallySeamScreen

    init() {}

    init(_ screen: TallySeamScreen) { target = screen }

    @MainActor
    func perform() async throws -> some IntentResult {
        ScreenHandOff.open(target)
        return .result()
    }
}

/// Passes the screen on to the app. TallySeam sets `handler` as it starts; in the widget extension it stays nil and the
/// action never runs there.
@MainActor
enum ScreenHandOff {
    static var handler: ((TallySeamScreen) -> Void)? {
        didSet {
            guard let handler, let screen = waiting else { return }
            waiting = nil
            handler(screen)
        }
    }
    /// Asked for before the app was ready to take it. Only the newest.
    private(set) static var waiting: TallySeamScreen?

    static func open(_ screen: TallySeamScreen) {
        if let handler { handler(screen) } else { waiting = screen }
    }
}
