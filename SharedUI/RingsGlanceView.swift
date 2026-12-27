import SwiftUI
import WidgetKit

/// The Tally Rings in every shape. Counts of reviews only: no amount is part of them.
struct RingsGlanceView: View {
    let face: RingsFace
    let layout: GlanceLayout
    let palette: WidgetPalette
    var isPlaceholder = false

    private var spoken: String { isPlaceholder ? RingsFace.title : face.spoken }

    var body: some View {
        switch layout {
        case .small: small.modifier(OneElement(spoken: spoken))
        case .medium, .large: medium
        case .rectangular: rectangular.modifier(OneElement(spoken: spoken))
        case .circular: circular.modifier(OneElement(spoken: spoken))
        case .inline: Label(face.short, systemImage: face.stateSymbol).accessibilityLabel(spoken)
        case .corner: corner.modifier(OneElement(spoken: spoken))
        }
    }

    private struct OneElement: ViewModifier {
        let spoken: String
        func body(content: Content) -> some View { content.accessibilityElement(children: .ignore).accessibilityLabel(spoken) }
    }

    /// The rings with their names and counts. Without them, a picture of three empty rings and the way to the real ones.
    private var medium: some View {
        HStack(spacing: 16) {
            Group {
                if face.rings.isEmpty { StitchedRings(palette: palette) } else { NestedRings(rings: face.rings, lineWidth: 11, palette: palette) }
            }
            .frame(maxWidth: 118, maxHeight: 118)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                VStack(alignment: .leading, spacing: 6) {
                    WidgetTitle(title: RingsFace.title, symbol: RingsFace.symbol, palette: palette)
                    Text(face.headline).font(.headline).foregroundStyle(palette.text).lineLimit(2).minimumScaleFactor(0.8)
                    if face.rows.isEmpty, let detail = face.detail {
                        Text(detail).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(face.rows) { row in
                        HStack(spacing: 5) {
                            Image(systemName: row.symbol).foregroundStyle(palette.ring(row.id)).frame(width: 18)
                            Text(row.title).foregroundStyle(palette.text)
                            Spacer(minLength: 4)
                            if row.isComplete { Image(systemName: "checkmark").foregroundStyle(palette.income) }
                            Text(row.count).foregroundStyle(palette.secondary)
                        }
                        .font(.caption).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }
                .modifier(OneElement(spoken: spoken))
                if face.rows.isEmpty { WidgetActionButton(.reviewToday, palette: palette, isPrimary: true) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetTitle(title: RingsFace.title, symbol: RingsFace.symbol, palette: palette)
            Spacer(minLength: 4)
            if face.rings.isEmpty {
                WidgetMessage(symbol: face.stateSymbol, headline: face.headline, detail: face.detail, palette: palette)
            } else {
                HStack(spacing: 10) {
                    NestedRings(rings: face.rings, lineWidth: 7, palette: palette).frame(width: 66, height: 66)
                    // Each ring's own symbol, with a mark when it is done, from the outside in.
                    VStack(alignment: .leading, spacing: 5) {
                        ForEach(face.rows) { row in
                            HStack(spacing: 3) {
                                Image(systemName: row.symbol).foregroundStyle(palette.ring(row.id)).frame(width: 16)
                                if row.isComplete { Image(systemName: "checkmark").foregroundStyle(palette.text) }
                            }
                            .font(.caption2.weight(.semibold))
                        }
                    }
                }
                Spacer(minLength: 4)
                Text(face.headline).font(.footnote.weight(.semibold)).foregroundStyle(palette.text).lineLimit(1).minimumScaleFactor(0.7)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var rectangular: some View {
        HStack(spacing: 8) {
            if face.rings.isEmpty {
                Image(systemName: face.stateSymbol).font(.title3)
                VStack(alignment: .leading, spacing: 1) {
                    Text(RingsFace.title).font(.caption.weight(.semibold)).widgetAccentable()
                    Text(face.headline).font(.caption).lineLimit(2).minimumScaleFactor(0.7)
                }
            } else {
                NestedRings(rings: face.rings, lineWidth: 4, palette: palette).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(face.rows) { row in
                        HStack(spacing: 4) {
                            Image(systemName: row.symbol).frame(width: 14)
                            Text(row.count).lineLimit(1).minimumScaleFactor(0.7)
                        }
                        .font(.caption2)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(palette.text)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if face.rings.isEmpty {
                Image(systemName: face.stateSymbol).font(.title3).foregroundStyle(palette.text)
            } else {
                NestedRings(rings: face.rings, lineWidth: 5, palette: palette).padding(4)
            }
        }
    }

    private var corner: some View {
        Group {
            if face.rings.isEmpty {
                Image(systemName: face.stateSymbol).font(.title3)
            } else {
                NestedRings(rings: Array(face.rings.prefix(1)), lineWidth: 4, palette: palette)
            }
        }
        #if os(watchOS)
        .widgetLabel { Text(face.short) }
        #endif
    }
}

/// Three stitched circles, the same for everyone: a picture, not a measurement.
struct StitchedRings: View {
    let palette: WidgetPalette

    var body: some View {
        ZStack {
            ForEach(0..<3, id: \.self) { index in
                let ids = ["dailyReview", "statementReconciliation", "balanceReview"]
                Circle().stroke(palette.ring(ids[index]), style: StrokeStyle(lineWidth: 2.5, lineCap: .round, dash: [6, 7]))
                    .padding(CGFloat(index) * 15 + 4)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Up to three nested rings, the first outside; a ring that isn't measured yet shows only its track.
struct NestedRings: View {
    let rings: [TallyGlance.Ring]
    let lineWidth: CGFloat
    #if os(watchOS)
    var palette = WidgetPalette.watch
    #else
    var palette = WidgetPalette(isDark: false)
    #endif

    var body: some View {
        ZStack {
            ForEach(Array(rings.prefix(3).enumerated()), id: \.element.id) { index, ring in
                let color = palette.ring(ring.id)
                let inset: CGFloat = lineWidth / 2 + CGFloat(index) * (lineWidth + 2)
                ZStack {
                    Circle().stroke(color.opacity(0.22), lineWidth: lineWidth)
                    Circle()
                        .trim(from: 0, to: ring.fraction ?? 0)
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .widgetAccentable()
                }
                .padding(inset)
            }
        }
    }
}
