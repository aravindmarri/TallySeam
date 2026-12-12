import SwiftUI
import WidgetKit

// Momentum Phases 12 and 16: TallySeam's widgets, shared by the iPhone widget extension (Home Screen and Lock Screen)
// and the Apple Watch widget extension (complications). SwiftUI and WidgetKit only.
//
// They read only `TallyGlance` (Shared/TallyGlance.swift) from the App Group container of their own device, and apply
// its privacy rules again on reading. They never open the database, never see a transaction, merchant or account, and
// show "Locked" while TallySeam's app lock is on. Amounts appear only when the user has turned them on in TallySeam,
// and are marked privacy-sensitive so the system can hide them on a locked device.

// MARK: Timeline

struct GlanceEntry: TimelineEntry {
    let date: Date
    let glance: TallyGlance
    /// The glance is from an earlier day, so its figures are out of date.
    let isStale: Bool
}

struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry {
        GlanceEntry(date: .now, glance: .placeholder(now: .now), isStale: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        completion(entry(now: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let now = Date.now
        // At midnight yesterday's figures become out of date; the app writes a new glance when it's next used.
        let midnight = Calendar.current.nextDate(after: now, matching: DateComponents(hour: 0, minute: 0), matchingPolicy: .nextTime)
            ?? now.addingTimeInterval(3_600)
        completion(Timeline(entries: [entry(now: now), entry(now: midnight)], policy: .after(midnight)))
    }

    private func entry(now: Date) -> GlanceEntry {
        let glance = TallyGlanceStore().read() ?? .placeholder(now: now)
        let today = TallyGlance.dayString(for: now, calendar: .current)
        return GlanceEntry(date: now, glance: glance, isStale: !glance.day.isEmpty && glance.isStale(today: today))
    }
}

// MARK: Shared pieces

enum WidgetStyle {
    static let brand = Color(red: 15 / 255, green: 118 / 255, blue: 110 / 255)
    static let income = Color(red: 12 / 255, green: 122 / 255, blue: 84 / 255)
    static let warning = Color(red: 160 / 255, green: 80 / 255, blue: 0)
    static let expense = Color(red: 196 / 255, green: 52 / 255, blue: 46 / 255)

    /// Small complication and Lock Screen shapes, where only a symbol fits.
    static func isCompact(_ family: WidgetFamily) -> Bool {
        #if os(watchOS)
        family == .accessoryCircular || family == .accessoryCorner
        #else
        family == .accessoryCircular
        #endif
    }

    /// An amount without its sign, in the currency's own number of decimals.
    static func money(magnitude: UInt64, _ code: String) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = code
        var value = Decimal(magnitude)
        for _ in 0..<f.maximumFractionDigits { value /= 10 }
        return f.string(from: value as NSDecimalNumber) ?? code
    }
}

struct LockedMessage: View {
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: "lock.fill").font(.title3).foregroundStyle(WidgetStyle.brand)
            Text("Locked").font(.headline)
            Text("Open TallySeam to see today.").font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Daily Allowance widget

struct DailyAllowanceWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TallySeamDailyAllowance", provider: GlanceProvider()) { entry in
            DailyAllowanceWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Daily Allowance")
        .description("What's left to spend today within your monthly budget.")
        #if os(watchOS)
        .supportedFamilies([.accessoryRectangular, .accessoryInline, .accessoryCorner])
        #else
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryInline])
        #endif
    }
}

struct DailyAllowanceWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    private var headline: String {
        guard let a = entry.glance.allowance else { return "Set an overall budget" }
        switch a.status {
        case "overToday": return "Over today's allowance"
        case "budgetUsedUp": return "Budget used up"
        default: return "Left to spend today"
        }
    }

    private var amount: String? {
        guard let a = entry.glance.allowance, let left = a.leftTodayMinorUnits, !entry.isStale else { return nil }
        return WidgetStyle.money(magnitude: left.magnitude, a.currencyCode)
    }

    private var color: Color {
        switch entry.glance.allowance?.status {
        case "overToday": WidgetStyle.warning
        case "budgetUsedUp": WidgetStyle.expense
        default: WidgetStyle.income
        }
    }

    var body: some View {
        if entry.glance.appLockOn {
            if family == .accessoryInline {
                Text("TallySeam is locked")
            } else if WidgetStyle.isCompact(family) {
                Image(systemName: "lock.fill").accessibilityLabel("TallySeam is locked")
            } else {
                LockedMessage()
            }
        } else {
            switch family {
            #if os(watchOS)
            case .accessoryCorner:
                Image(systemName: "calendar.day.timeline.left")
                    .widgetLabel { Text(amount ?? headline).privacySensitive() }
                    .accessibilityLabel("Daily Allowance: \(amount ?? headline)")
            #endif
            case .accessoryInline:
                Text(amount.map { "\($0) · \(headline)" } ?? headline).privacySensitive()
            case .accessoryRectangular:
                VStack(alignment: .leading, spacing: 2) {
                    Text("Daily Allowance").font(.caption2).foregroundStyle(.secondary)
                    Text(amount ?? headline).font(.headline).privacySensitive()
                    if amount != nil { Text(headline).font(.caption2) }
                }
            default:
                VStack(alignment: .leading, spacing: 6) {
                    Label("Daily Allowance", systemImage: "calendar.day.timeline.left")
                        .font(.caption.weight(.semibold)).foregroundStyle(WidgetStyle.brand)
                    Spacer(minLength: 0)
                    if let amount {
                        Text(amount).font(.title2.weight(.bold)).monospacedDigit().foregroundStyle(color)
                            .minimumScaleFactor(0.6).privacySensitive()
                    }
                    Text(headline).font(.footnote).foregroundStyle(amount == nil ? .primary : .secondary)
                    if entry.isStale {
                        Text("Open TallySeam to update").font(.caption2).foregroundStyle(.secondary)
                    } else if let a = entry.glance.allowance {
                        Text(a.daysLeft == 1 ? "Last day of the month" : "\(a.daysLeft) days left").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }
}

// MARK: Tally Rings widget

struct TallyRingsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "TallySeamRings", provider: GlanceProvider()) { entry in
            TallyRingsWidgetView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Tally Rings")
        .description("This week's reviewed days, statements and balance check-ins.")
        #if os(watchOS)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryCorner])
        #else
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
        #endif
    }
}

struct TallyRingsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    let entry: GlanceEntry

    var body: some View {
        if entry.glance.appLockOn {
            if WidgetStyle.isCompact(family) { Image(systemName: "lock.fill").accessibilityLabel("TallySeam is locked") } else { LockedMessage() }
        } else if entry.glance.rings.isEmpty {
            if WidgetStyle.isCompact(family) {
                Image(systemName: "circle.dashed").accessibilityLabel("Tally Rings not started")
            } else {
                Text("Open TallySeam to start your rings.").font(.caption).multilineTextAlignment(.center)
            }
        } else {
            switch family {
            #if os(watchOS)
            case .accessoryCorner:
                NestedRings(rings: Array(entry.glance.rings.prefix(1)), lineWidth: 3)
                    .widgetLabel { Text(doneText) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(summary)
            #endif
            case .accessoryCircular:
                NestedRings(rings: entry.glance.rings, lineWidth: 4)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(summary)
            case .accessoryRectangular:
                HStack(spacing: 8) {
                    NestedRings(rings: entry.glance.rings, lineWidth: 3).frame(width: 40, height: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(entry.glance.rings) { ring in
                            Text("\(ring.title): \(countText(ring))").font(.caption2).lineLimit(1)
                        }
                    }
                }
                .accessibilityElement(children: .combine)
            default:
                VStack(spacing: 8) {
                    NestedRings(rings: entry.glance.rings, lineWidth: 8).frame(width: 84, height: 84)
                    Text(entry.isStale ? "Open TallySeam to update" : "Tally Rings").font(.caption.weight(.semibold))
                        .foregroundStyle(WidgetStyle.brand)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary)
            }
        }
    }

    private var doneText: String {
        let done = entry.glance.rings.filter(\.isComplete).count
        return "\(done) of \(entry.glance.rings.count) rings"
    }

    private func countText(_ ring: TallyGlance.Ring) -> String {
        guard let completed = ring.completed, let total = ring.total else { return "not started" }
        return ring.isComplete ? "done" : "\(completed) of \(total)"
    }

    private var summary: String {
        entry.glance.rings.map { "\($0.title), \(countText($0))" }.joined(separator: "; ")
    }
}

/// Up to three nested rings; a ring that isn't measured yet shows only its track.
struct NestedRings: View {
    let rings: [TallyGlance.Ring]
    let lineWidth: CGFloat

    var body: some View {
        ZStack {
            ForEach(Array(rings.prefix(3).enumerated()), id: \.element.id) { index, ring in
                let inset = CGFloat(index) * (lineWidth + 2)
                ZStack {
                    Circle().stroke(WidgetStyle.brand.opacity(0.18), lineWidth: lineWidth)
                    Circle()
                        .trim(from: 0, to: ring.fraction ?? 0)
                        .stroke(WidgetStyle.brand.opacity(1 - Double(index) * 0.25), style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .padding(inset)
            }
        }
    }
}
