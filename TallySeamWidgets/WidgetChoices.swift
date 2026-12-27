import AppIntents
import SwiftUI
import WidgetKit

// What can be set for one widget with "Edit Widget". It can only be stricter than Settings > Widgets, and it is applied to
// what the widget reads, so a widget set to actions only never holds anything else.

/// How much this one widget shows.
enum WidgetShowing: String, AppEnum, CaseIterable {
    case followSettings, progressOnly, actionsOnly

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Privacy"
    static let caseDisplayRepresentations: [WidgetShowing: DisplayRepresentation] = [
        .followSettings: "As in TallySeam's Settings",
        .progressOnly: "At most Private Progress",
        .actionsOnly: "Actions only",
    ]

    var cap: WidgetPrivacyLevel {
        switch self {
        case .followSettings: .amounts
        case .progressOnly: .progress
        case .actionsOnly: .maximum
        }
    }
}

/// What a Quick Action widget does.
enum WidgetActionChoice: String, AppEnum, CaseIterable {
    case followSettings, addExpense, addIncome, scanReceipt, reviewToday, openInbox, openAllowance, openRings, openApp

    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Action"
    static let caseDisplayRepresentations: [WidgetActionChoice: DisplayRepresentation] = [
        .followSettings: "As in TallySeam's Settings",
        .addExpense: "Add Expense",
        .addIncome: "Add Income",
        .scanReceipt: "Scan Receipt",
        .reviewToday: "Review Today",
        .openInbox: "Open Inbox",
        .openAllowance: "Open Allowance",
        .openRings: "Open Rings",
        .openApp: "Open TallySeam",
    ]

    /// nil follows Settings.
    var action: WidgetAction? { WidgetAction(rawValue: rawValue) }
}

/// What every one of TallySeam's widgets can be asked.
protocol GlanceWidgetIntent: WidgetConfigurationIntent {
    var cap: WidgetPrivacyLevel { get }
    var action: WidgetAction? { get }
}

struct WidgetPrivacyIntent: WidgetConfigurationIntent, GlanceWidgetIntent {
    static let title: LocalizedStringResource = "Widget Privacy"
    static let description = IntentDescription("Shows less in this widget than TallySeam's Settings allow. It can never show more.")

    @Parameter(title: "Privacy", default: .followSettings)
    var showing: WidgetShowing

    init() {}

    var cap: WidgetPrivacyLevel { showing.cap }
    var action: WidgetAction? { nil }
}

struct QuickActionIntent: WidgetConfigurationIntent, GlanceWidgetIntent {
    static let title: LocalizedStringResource = "Quick Action"
    static let description = IntentDescription("Chooses what the widget opens in TallySeam.")

    @Parameter(title: "Action", default: .followSettings)
    var choice: WidgetActionChoice

    init() {}

    /// It says nothing about the person, so there is nothing to limit.
    var cap: WidgetPrivacyLevel { .maximum }
    var action: WidgetAction? { choice.action }
}

/// Reads the one small file and gives a widget only what may be shown where it is.
struct GlanceChoiceProvider<Choice: GlanceWidgetIntent>: AppIntentTimelineProvider {
    /// The Today widget's words follow the time of day.
    var followsTheDay = false

    func placeholder(in context: Context) -> GlanceEntry { .sample() }

    func snapshot(for configuration: Choice, in context: Context) async -> GlanceEntry {
        let entry = timeline(configuration, context).entries.first ?? .sample(action: configuration.action)
        // The gallery shows an example until there is something of the person's own. Actions only is their own choice.
        return context.isPreview && entry.state.message != nil ? .sample(action: configuration.action) : entry
    }

    func timeline(for configuration: Choice, in context: Context) async -> Timeline<GlanceEntry> { timeline(configuration, context) }

    private func timeline(_ configuration: Choice, _ context: Context) -> Timeline<GlanceEntry> {
        let store = TallyGlanceStore()
        return GlanceEntry.timeline(store.read(), isAvailable: store.isAvailable, limitedTo: configuration.cap,
                                    onLockScreen: GlanceLayout(context.family).isAccessory, action: configuration.action, followsTheDay: followsTheDay)
    }
}
