import SwiftUI
import WidgetKit

// Momentum Phases 12 and 16: TallySeam's widgets, shared by the iPhone widget extension (Home Screen and Lock Screen),
// the Apple Watch widget extension (complications) and the previews in Settings > Widgets. SwiftUI and WidgetKit only.
//
// They read only `TallyGlance` (Shared/TallyGlance.swift) from the App Group container of their own device, and apply
// its privacy rules again on reading. They never open the database, never see a transaction, merchant or account, and
// show "Locked" while TallySeam's app lock is on. Amounts appear only when the user has turned them on in TallySeam,
// and are marked privacy-sensitive so the system can hide them on a locked device.
//
// What they say is decided in Shared/GlanceFaces.swift. How it looks is in AllowanceGlanceView and RingsGlanceView, which
// take everything as a value, so a preview draws exactly what the widget draws.

// MARK: Timeline

struct GlanceEntry: TimelineEntry {
    let date: Date
    let state: GlanceState
}

struct GlanceProvider: TimelineProvider {
    func placeholder(in context: Context) -> GlanceEntry { Self.sample }

    /// The widget gallery shows an example until there is something of the person's own to show.
    func getSnapshot(in context: Context, completion: @escaping (GlanceEntry) -> Void) {
        let now = Date.now
        let store = TallyGlanceStore()
        let state = GlanceState.at(now, glance: store.read(), isAvailable: store.isAvailable, calendar: .current)
        completion(context.isPreview && !state.isReady ? Self.sample : GlanceEntry(date: now, state: state))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GlanceEntry>) -> Void) {
        let store = TallyGlanceStore()
        let plan = GlanceTimeline.plan(glance: store.read(), isAvailable: store.isAvailable, now: .now, calendar: .current)
        completion(Timeline(entries: plan.moments.map { GlanceEntry(date: $0.date, state: $0.state) }, policy: .after(plan.askAgain)))
    }

    private static var sample: GlanceEntry { GlanceEntry(date: .now, state: .ready(.sample(now: .now, calendar: .current))) }
}

// MARK: Widgets

struct DailyAllowanceWidget: Widget {
    static let kind = "TallySeamDailyAllowance"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: GlanceProvider()) { entry in
            DailyAllowanceWidgetView(entry: entry)
                .glanceBackground()
                .opens(.allowance)
        }
        .configurationDisplayName("Daily Allowance")
        .description("What's left to spend today within your monthly budget.")
        #if os(watchOS)
        .supportedFamilies([.accessoryRectangular, .accessoryCircular, .accessoryInline, .accessoryCorner])
        #else
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular, .accessoryInline])
        #endif
    }
}

struct TallyRingsWidget: Widget {
    static let kind = "TallySeamRings"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: GlanceProvider()) { entry in
            TallyRingsWidgetView(entry: entry)
                .glanceBackground()
                .opens(.rings)
        }
        .configurationDisplayName("Tally Rings")
        .description("This week's reviewed days, statements and balance check-ins.")
        #if os(watchOS)
        .supportedFamilies([.accessoryCircular, .accessoryRectangular, .accessoryInline, .accessoryCorner])
        #else
        .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular, .accessoryInline])
        #endif
    }
}

struct DailyAllowanceWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redaction
    let entry: GlanceEntry

    var body: some View {
        SystemPalette { palette in
            AllowanceGlanceView(face: AllowanceFace(entry.state, isCovered: redaction.contains(.privacy)), layout: GlanceLayout(family), palette: palette,
                                isPlaceholder: redaction.contains(.placeholder))
        }
    }
}

struct TallyRingsWidgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redaction
    let entry: GlanceEntry

    var body: some View {
        SystemPalette { palette in
            RingsGlanceView(face: RingsFace(entry.state), layout: GlanceLayout(family), palette: palette, isPlaceholder: redaction.contains(.placeholder))
        }
    }
}

/// The colours for where the widget is right now.
private struct SystemPalette<Content: View>: View {
    @Environment(\.widgetRenderingMode) private var mode
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ViewBuilder let content: (WidgetPalette) -> Content

    var body: some View {
        content(WidgetPalette(isDark: scheme == .dark, isHighContrast: contrast == .increased, isFullColor: mode == .fullColor))
    }
}

private struct GlanceBackground: ViewModifier {
    @Environment(\.colorScheme) private var scheme

    func body(content: Content) -> some View {
        #if os(watchOS)
        content.containerBackground(.fill.tertiary, for: .widget)
        #else
        content.containerBackground(WidgetPalette(isDark: scheme == .dark).background, for: .widget)
        #endif
    }
}

private extension View {
    func glanceBackground() -> some View { modifier(GlanceBackground()) }

    /// On iPhone a tap opens the widget's own screen. A complication opens the watch app.
    @ViewBuilder
    func opens(_ link: WidgetLink) -> some View {
        #if os(watchOS)
        self
        #else
        widgetURL(link.url)
        #endif
    }
}

// MARK: Shared pieces

/// The shapes a glance is drawn in.
enum GlanceLayout: Sendable {
    case small, medium, rectangular, circular, inline, corner

    init(_ family: WidgetFamily) {
        switch family {
        case .accessoryInline: self = .inline
        case .accessoryRectangular: self = .rectangular
        case .accessoryCircular: self = .circular
        #if os(watchOS)
        case .accessoryCorner: self = .corner
        #else
        case .systemMedium: self = .medium
        #endif
        default: self = .small
        }
    }
}

/// TallySeam's colours in a widget, the same values as `Theme` in the app. On the Lock Screen and on a tinted or clear
/// Home Screen iOS chooses the colours, so there everything is the system's primary or secondary and the parts that carry
/// the meaning take the tint (`widgetAccentable`).
struct WidgetPalette: Equatable, Sendable {
    var isDark: Bool
    var isHighContrast = false
    var isFullColor = true

    /// On the watch everything is on black.
    static let watch = WidgetPalette(isDark: true)

    private typealias RGB = (Double, Double, Double)

    private func pick(_ light: RGB, _ dark: RGB, _ lightHigh: RGB? = nil, _ darkHigh: RGB? = nil) -> Color {
        let c = isDark ? (isHighContrast ? darkHigh ?? dark : dark) : (isHighContrast ? lightHigh ?? light : light)
        return Color(red: c.0 / 255, green: c.1 / 255, blue: c.2 / 255)
    }

    var background: Color { pick((250, 246, 237), (22, 43, 38)) }
    /// A panel resting on the background.
    var panel: Color { isFullColor ? pick((226, 236, 228), (35, 66, 58)) : .primary.opacity(0.12) }
    var text: Color { isFullColor ? pick((28, 51, 46), (246, 242, 232), (10, 26, 22), (255, 255, 255)) : .primary }
    var secondary: Color { isFullColor ? pick((80, 102, 95), (193, 206, 199), (52, 72, 66), (222, 232, 227)) : .secondary }
    var brand: Color { isFullColor ? pick((23, 78, 67), (135, 221, 194), (12, 58, 49), (166, 238, 214)) : .primary }
    var income: Color { isFullColor ? pick((23, 107, 73), (105, 213, 162), (12, 80, 52), (140, 232, 186)) : .primary }
    var warning: Color { isFullColor ? pick((138, 84, 0), (240, 184, 96), (106, 62, 0), (255, 208, 134)) : .primary }
    var expense: Color { isFullColor ? pick((163, 60, 38), (255, 148, 125), (128, 40, 22), (255, 180, 162)) : .primary }
    /// The seam: decoration only.
    var coral: Color { isFullColor ? pick((231, 127, 91), (255, 158, 128)) : .secondary }

    func color(_ tone: AllowanceFace.Tone) -> Color {
        switch tone {
        case .quiet: brand
        case .onTrack: income
        case .overToday: warning
        case .budgetUsedUp: expense
        }
    }

    /// Green, lavender and gold, as in the app. The symbols and counts beside the rings say the same.
    func ring(_ id: String) -> Color {
        guard isFullColor else { return .primary }
        return switch id {
        case "statementReconciliation": pick((108, 84, 160), (190, 170, 236))
        case "balanceReview": pick((154, 108, 14), (238, 196, 100))
        default: brand
        }
    }
}

/// Fixed names for the few places that aren't a widget (the watch app).
enum WidgetStyle {
    static let brand = Color(red: 23 / 255, green: 78 / 255, blue: 67 / 255)
    static let income = Color(red: 23 / 255, green: 107 / 255, blue: 73 / 255)
    static let warning = Color(red: 138 / 255, green: 84 / 255, blue: 0)
    static let expense = Color(red: 163 / 255, green: 60 / 255, blue: 38 / 255)

    /// An amount without its sign, in the currency's own number of decimals.
    static func money(magnitude: UInt64, _ code: String) -> String { GlanceMoney.text(magnitude, code) }
}

/// The dashed line from TallySeam's icon.
struct WidgetSeam: View {
    let color: Color

    var body: some View {
        Line().stroke(color, style: StrokeStyle(lineWidth: 1.4, lineCap: .round, dash: [5, 4])).frame(height: 1.4).accessibilityHidden(true)
    }

    private struct Line: Shape {
        func path(in rect: CGRect) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
            return p
        }
    }
}

/// The widget's name with its symbol.
struct WidgetTitle: View {
    let title: String
    let symbol: String
    let palette: WidgetPalette

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
            Text(title).lineLimit(1).minimumScaleFactor(0.7)
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(palette.brand)
        .widgetAccentable()
    }
}

/// A state without figures: locked, out of date, nothing yet.
struct WidgetMessage: View {
    let symbol: String
    let headline: String
    let detail: String?
    let palette: WidgetPalette

    var body: some View {
        ViewThatFits(in: .vertical) {
            words(detail)
            words(nil)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func words(_ detail: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: symbol).font(.title2).foregroundStyle(palette.brand).widgetAccentable()
            Text(headline).font(.headline).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            if let detail { Text(detail).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}
