import SwiftUI
import WidgetKit

// Momentum Phases 12 and 16: what TallySeam's widgets are made of, shared by the iPhone widget extension (Home Screen and
// Lock Screen), the Apple Watch widget extension (complications) and the previews in Settings. SwiftUI and WidgetKit only.
// Which widgets there are is in TallySeamWidgets/ and TallySeamWatchWidgets/.
//
// They read only `TallyGlance` (Shared/TallyGlance.swift) from the App Group container of their own device, and apply
// its privacy rules again on reading. They never open the database and never see a transaction, merchant or account. A
// glance holds only what its privacy level allows, so a widget has nothing to hide: without permission it offers its action.
// Amounts are also marked privacy-sensitive, so the system can cover them on a locked device.
//
// What they say is decided in Shared/GlanceFaces.swift and Shared/ActionFaces.swift. How it looks is in the views beside this
// file, which take everything as a value, so a preview draws exactly what the widget draws.

// MARK: One moment of a widget

struct GlanceEntry: TimelineEntry {
    let date: Date
    let state: GlanceState
    /// The same with what the Lock Screen may show, for StandBy: a Home Screen widget is seen there on a locked iPhone.
    let lockedState: GlanceState
    /// What a Quick Action widget does.
    let action: WidgetAction

    /// Every moment of a widget, with only what may be shown in its place.
    static func timeline(_ glance: TallyGlance?, isAvailable: Bool, limitedTo cap: WidgetPrivacyLevel = .amounts, onLockScreen: Bool,
                         action: WidgetAction? = nil, followsTheDay: Bool = false, now: Date = .now, calendar: Calendar = .current) -> Timeline<GlanceEntry> {
        let shown = glance?.forWidget(limitedTo: cap, onLockScreen: onLockScreen), locked = glance?.forWidget(limitedTo: cap, onLockScreen: true)
        let plan = GlanceTimeline.plan(glance: shown, isAvailable: isAvailable, now: now, calendar: calendar, followsTheDay: followsTheDay)
        let entries = plan.moments.map { moment in
            GlanceEntry(date: moment.date, state: moment.state, lockedState: .at(moment.date, glance: locked, isAvailable: isAvailable, calendar: calendar),
                        action: action ?? .chosen(in: glance))
        }
        return Timeline(entries: entries, policy: .after(plan.askAgain))
    }

    /// For the widget gallery before there is something of the person's own to show, and while a widget loads.
    static func sample(action: WidgetAction? = nil) -> GlanceEntry {
        let state = GlanceState.ready(.sample(now: .now, calendar: .current))
        return GlanceEntry(date: .now, state: state, lockedState: .actionsOnly, action: action ?? .standard)
    }
}

/// Draws one entry: chooses the colours, the shape and, in StandBy, the state for a locked iPhone.
struct GlanceWidgetView<Content: View>: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redaction
    #if !os(watchOS)
    @Environment(\.showsWidgetContainerBackground) private var showsBackground
    @Environment(\.widgetRenderingMode) private var mode
    #endif
    let entry: GlanceEntry
    @ViewBuilder let content: (GlanceSurface) -> Content

    var body: some View {
        SystemPalette { palette in
            content(GlanceSurface(state: state, date: entry.date, action: entry.action, layout: GlanceLayout(family), palette: palette,
                                  isCovered: redaction.contains(.privacy), isPlaceholder: redaction.contains(.placeholder)))
        }
        .glanceBackground()
    }

    private var state: GlanceState {
        #if os(watchOS)
        entry.state
        #else
        // Without its background a widget is in StandBy, or on a tinted or clear Home Screen, where it is accented.
        !GlanceLayout(family).isAccessory && !showsBackground && mode != .accented ? entry.lockedState : entry.state
        #endif
    }
}

/// Everything a widget's view is told.
struct GlanceSurface {
    var state: GlanceState
    var date: Date
    var action: WidgetAction
    var layout: GlanceLayout
    var palette: WidgetPalette
    var isCovered = false
    var isPlaceholder = false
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
}

// MARK: Shared pieces

/// The shapes a glance is drawn in.
enum GlanceLayout: Sendable {
    case small, medium, large, rectangular, circular, inline, corner

    /// On the Lock Screen or a watch face.
    var isAccessory: Bool {
        switch self {
        case .small, .medium, .large: false
        case .rectangular, .circular, .inline, .corner: true
        }
    }

    init(_ family: WidgetFamily) {
        switch family {
        case .accessoryInline: self = .inline
        case .accessoryRectangular: self = .rectangular
        case .accessoryCircular: self = .circular
        #if os(watchOS)
        case .accessoryCorner: self = .corner
        #else
        case .systemMedium: self = .medium
        case .systemLarge: self = .large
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
    /// A filled button and what is written on it.
    var brandFill: Color { isFullColor ? pick((23, 78, 67), (135, 221, 194), (12, 58, 49), (166, 238, 214)) : .primary.opacity(0.2) }
    var onBrand: Color { isFullColor ? pick((255, 255, 255), (10, 34, 29)) : .primary }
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

/// A symbol on a small patch of cloth with a stitched edge, for what stands without figures.
struct WidgetEmblem: View {
    let symbol: String
    let palette: WidgetPalette
    var size: CGFloat = 38

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: size * 0.45, weight: .semibold))
            .foregroundStyle(palette.brand)
            .widgetAccentable()
            .frame(width: size, height: size)
            .background(palette.panel, in: Circle())
            .overlay {
                Circle().inset(by: 3).stroke(palette.coral, style: StrokeStyle(lineWidth: 1.2, lineCap: .round, dash: [3.5, 3.5]))
            }
            .accessibilityHidden(true)
    }
}

/// A state without figures: an action, out of date, nothing yet.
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
        VStack(alignment: .leading, spacing: 5) {
            WidgetEmblem(symbol: symbol, palette: palette)
            Text(headline).font(.headline).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            if let detail { Text(detail).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// How far something has come. Always beside words that say the same.
struct WidgetBar: View {
    let share: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(color.opacity(0.2))
                if share > 0 { Capsule().fill(color).frame(width: max(6, proxy.size.width * share)).widgetAccentable() }
            }
        }
        .frame(height: 6)
        .privacySensitive()
        .accessibilityHidden(true)
    }
}
