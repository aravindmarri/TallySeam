import SwiftUI
import WidgetKit

// TallySeam's complications for Apple Watch faces and the Smart Stack. Their views are the same as on iPhone (SharedUI) and
// read the glance the watch app keeps in the watch's own App Group container, with the same privacy rules applied again on
// reading. What they may show is chosen for the watch alone, in Settings > Apple Watch on the iPhone. Embedded in the watch
// app (docs/WATCH_SETUP.md).

@main
struct TallySeamWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        QuickExpenseWidget()
        QuickIncomeWidget()
        TodayWatchWidget()
        WatchDailyAllowanceWidget()
        WatchTallyRingsWidget()
    }
}

struct WatchGlanceProvider: TimelineProvider {
    var action: WidgetAction?
    var followsTheDay = false

    func placeholder(in context: Context) -> GlanceEntry { .sample(action: action) }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        let entry = timeline().entries.first ?? .sample(action: action)
        completion(context.isPreview && entry.state.message != nil ? .sample(action: action) : entry)
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) { completion(timeline()) }

    /// A watch face is the watch's own screen, not a Lock Screen: it shows what was chosen for the watch.
    private func timeline() -> Timeline<GlanceEntry> {
        let store = TallyGlanceStore()
        return GlanceEntry.timeline(store.read(), isAvailable: store.isAvailable, onLockScreen: false, action: action, followsTheDay: followsTheDay)
    }
}

/// Opens the keypad for an expense. Shows nothing about the person.
struct QuickExpenseWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TallySeamQuickExpense", provider: WatchGlanceProvider(action: .addExpense)) { entry in
            GlanceWidgetView(entry: entry) { s in LockScreenActionView(action: s.action, layout: s.layout, palette: s.palette) }
                .widgetURL(WidgetLink.addExpense.url)
        }
        .configurationDisplayName("Quick Expense")
        .description("Notes an expense for your iPhone's Financial Inbox.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

/// Opens the keypad for income.
struct QuickIncomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TallySeamQuickIncome", provider: WatchGlanceProvider(action: .addIncome)) { entry in
            GlanceWidgetView(entry: entry) { s in LockScreenActionView(action: s.action, layout: s.layout, palette: s.palette) }
                .widgetURL(WidgetLink.addIncome.url)
        }
        .configurationDisplayName("Quick Income")
        .description("Notes income for your iPhone's Financial Inbox.")
        .supportedFamilies([.accessoryCircular, .accessoryCorner, .accessoryRectangular, .accessoryInline])
    }
}

/// Today's review and what waits. The review itself is done on the iPhone, so a tap opens the watch app.
struct TodayWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TallySeamToday", provider: WatchGlanceProvider(followsTheDay: true)) { entry in
            GlanceWidgetView(entry: entry) { s in
                ActionGlanceView(face: .today(s.state, at: s.date, calendar: .current, isCovered: s.isCovered), layout: s.layout, palette: s.palette,
                                 isPlaceholder: s.isPlaceholder)
            }
        }
        .configurationDisplayName("Today")
        .description("Today's review, and what is worth a look now.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryCorner, .accessoryInline])
    }
}

struct WatchDailyAllowanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TallySeamDailyAllowance", provider: WatchGlanceProvider()) { entry in
            GlanceWidgetView(entry: entry) { s in
                AllowanceGlanceView(face: AllowanceFace(s.state, isCovered: s.isCovered), layout: s.layout, palette: s.palette, isPlaceholder: s.isPlaceholder)
            }
        }
        .configurationDisplayName("Daily Allowance")
        .description("How today is going within your monthly budget. Amounts only if you choose them.")
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .accessoryCorner])
    }
}

struct WatchTallyRingsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TallySeamRings", provider: WatchGlanceProvider()) { entry in
            GlanceWidgetView(entry: entry) { s in
                RingsGlanceView(face: RingsFace(s.state, isCovered: s.isCovered), layout: s.layout, palette: s.palette, isPlaceholder: s.isPlaceholder)
            }
        }
        .configurationDisplayName("Tally Rings")
        .description("This week's reviewed days, statements and balance check-ins.")
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
    }
}
