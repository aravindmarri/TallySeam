import AppIntents
import SwiftUI
import WidgetKit

// TallySeam's widgets for the Home Screen and the Lock Screen, and its Control Center buttons. Their views are in SharedUI,
// shared with the Apple Watch complications and with the previews in Settings > Widgets.
//
// This extension reads one small file in the App Group (Shared/TallyGlance.swift) and nothing else. On the Lock Screen every
// widget offers its action only, until "Show Progress on the Lock Screen" is turned on in TallySeam.

@main
struct TallySeamWidgetBundle: WidgetBundle {
    var body: some Widget {
        QuickActionsWidget()
        TodayWidget()
        DailyAllowanceWidget()
        TallyRingsWidget()
        UpcomingWidget()
        FinancialInboxWidget()
        LockScreenActionWidget()
        if #available(iOS 18.0, *) {
            AddExpenseControl()
            AddIncomeControl()
            ScanReceiptControl()
            ReviewTodayControl()
            FinancialInboxControl()
            DailyAllowanceControl()
        }
    }
}

// The kinds of the first two are those of version 2.4, so widgets already on a Home Screen stay where they are.

struct DailyAllowanceWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TallySeamDailyAllowance", intent: WidgetPrivacyIntent.self, provider: GlanceChoiceProvider<WidgetPrivacyIntent>()) { entry in
            GlanceWidgetView(entry: entry) { s in
                AllowanceGlanceView(face: AllowanceFace(s.state, isCovered: s.isCovered), layout: s.layout, palette: s.palette, isPlaceholder: s.isPlaceholder)
            }
            .widgetURL(WidgetLink.allowance.url)
        }
        .configurationDisplayName("Daily Allowance")
        .description("How today is going within your monthly budget. Amounts only if you choose them.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryRectangular, .accessoryCircular, .accessoryInline])
    }
}

struct TallyRingsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TallySeamRings", intent: WidgetPrivacyIntent.self, provider: GlanceChoiceProvider<WidgetPrivacyIntent>()) { entry in
            GlanceWidgetView(entry: entry) { s in
                RingsGlanceView(face: RingsFace(s.state, isCovered: s.isCovered), layout: s.layout, palette: s.palette, isPlaceholder: s.isPlaceholder)
            }
            .widgetURL(WidgetLink.rings.url)
        }
        .configurationDisplayName("Tally Rings")
        .description("This week's reviewed days, statements and balance check-ins.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct QuickActionsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TallySeamQuickActions", intent: QuickActionIntent.self, provider: GlanceChoiceProvider<QuickActionIntent>()) { entry in
            GlanceWidgetView(entry: entry) { s in QuickActionsGlanceView(action: s.action, layout: s.layout, palette: s.palette) }
                .widgetURL(entry.action.link.url)
        }
        .configurationDisplayName("Quick Actions")
        .description("Add an expense or income, scan a receipt or review today. Shows nothing about you.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct TodayWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TallySeamToday", intent: WidgetPrivacyIntent.self,
                               provider: GlanceChoiceProvider<WidgetPrivacyIntent>(followsTheDay: true)) { entry in
            GlanceWidgetView(entry: entry) { s in
                ActionGlanceView(face: .today(s.state, at: s.date, calendar: .current, isCovered: s.isCovered), layout: s.layout, palette: s.palette,
                                 isPlaceholder: s.isPlaceholder)
            }
            .widgetURL(ActionFace.today(entry.state, at: entry.date, calendar: .current).link.url)
        }
        .configurationDisplayName("Today")
        .description("Today's review, and what is worth a look now.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct UpcomingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TallySeamUpcoming", intent: WidgetPrivacyIntent.self, provider: GlanceChoiceProvider<WidgetPrivacyIntent>()) { entry in
            GlanceWidgetView(entry: entry) { s in
                ActionGlanceView(face: .upcoming(s.state, isCovered: s.isCovered), layout: s.layout, palette: s.palette, isPlaceholder: s.isPlaceholder)
            }
            .widgetURL(ActionFace.upcoming(entry.state).link.url)
        }
        .configurationDisplayName("Upcoming")
        .description("How many bills and renewals are coming up. Never which ones or how much.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct FinancialInboxWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TallySeamInbox", intent: WidgetPrivacyIntent.self, provider: GlanceChoiceProvider<WidgetPrivacyIntent>()) { entry in
            GlanceWidgetView(entry: entry) { s in
                ActionGlanceView(face: .inbox(s.state, isCovered: s.isCovered), layout: s.layout, palette: s.palette, isPlaceholder: s.isPlaceholder)
            }
            .widgetURL(ActionFace.inbox(entry.state).link.url)
        }
        .configurationDisplayName("Financial Inbox")
        .description("How many entries wait for you to finish them.")
        .supportedFamilies([.systemSmall])
    }
}

/// One action for the Lock Screen. It never says anything about the person, whatever is chosen in Settings.
struct LockScreenActionWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "TallySeamLockScreenAction", intent: QuickActionIntent.self, provider: GlanceChoiceProvider<QuickActionIntent>()) { entry in
            GlanceWidgetView(entry: entry) { s in LockScreenActionView(action: s.action, layout: s.layout, palette: s.palette) }
                .widgetURL(entry.action.link.url)
        }
        .configurationDisplayName("Quick Action")
        .description("Opens TallySeam where you want it. Shows nothing about you.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}
