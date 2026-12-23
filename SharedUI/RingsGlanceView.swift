import SwiftUI
import WidgetKit

/// The Tally Rings in every shape. Counts of reviews only: no amount is part of them.
struct RingsGlanceView: View {
    let face: RingsFace
    let layout: GlanceLayout
    let palette: WidgetPalette
    var isPlaceholder = false

    var body: some View {
        shape
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isPlaceholder ? RingsFace.title : face.spoken)
    }

    @ViewBuilder
    private var shape: some View {
        switch layout {
        case .small, .medium: small
        case .rectangular: rectangular
        case .circular: circular
        case .inline: Label(face.short, systemImage: face.stateSymbol)
        case .corner: corner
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
