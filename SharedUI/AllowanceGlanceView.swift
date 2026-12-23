import SwiftUI
import WidgetKit

/// The Daily Allowance in every shape. Everything it needs is passed in, so the preview in Settings > Widgets is the
/// widget itself.
struct AllowanceGlanceView: View {
    let face: AllowanceFace
    let layout: GlanceLayout
    let palette: WidgetPalette
    /// iOS is drawing an empty shape while the widget loads. VoiceOver then hears the name only, never the example.
    var isPlaceholder = false

    var body: some View {
        shape
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(isPlaceholder ? AllowanceFace.title : face.spoken)
    }

    @ViewBuilder
    private var shape: some View {
        switch layout {
        case .small: small
        case .medium: medium
        case .rectangular: rectangular
        case .circular: circular
        case .inline: Label(face.short, systemImage: face.tone == .quiet ? face.stateSymbol : AllowanceFace.symbol).privacySensitive(face.amount != nil)
        case .corner: corner
        }
    }

    // MARK: Home Screen

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetTitle(title: AllowanceFace.title, symbol: AllowanceFace.symbol, palette: palette)
            Spacer(minLength: 4)
            if face.tone == .quiet {
                WidgetMessage(symbol: face.stateSymbol, headline: face.headline, detail: face.detail, palette: palette)
            } else {
                today
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    /// Today's figures. With large text the less important lines make room.
    private var today: some View {
        ViewThatFits(in: .vertical) {
            todayColumn(showsBar: true, showsDetail: true)
            todayColumn(showsBar: false, showsDetail: true)
            todayColumn(showsBar: false, showsDetail: false)
        }
    }

    private func todayColumn(showsBar: Bool, showsDetail: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let amount = face.amount {
                Text(amount)
                    .font(.title.weight(.bold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.5)
                    .foregroundStyle(palette.color(face.tone))
                    .privacySensitive()
                    .widgetAccentable()
                state(.footnote)
            } else {
                Image(systemName: face.stateSymbol).font(.title2).foregroundStyle(palette.color(face.tone)).widgetAccentable()
                Text(face.headline).font(.headline).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            }
            if showsBar, let share = face.spentShare { bar(share).padding(.vertical, 2) }
            if showsDetail, let detail = face.detail {
                Text(detail).font(.caption2).foregroundStyle(palette.secondary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The state in words with its own symbol, never by colour alone.
    private func state(_ font: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            if face.tone != .onTrack { Image(systemName: face.stateSymbol).foregroundStyle(palette.color(face.tone)) }
            Text(face.headline).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
        }
        .font(font)
    }

    private func bar(_ share: Double) -> some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(palette.color(face.tone).opacity(0.2))
                Capsule().fill(palette.color(face.tone)).frame(width: max(5, proxy.size.width * share)).widgetAccentable()
            }
        }
        .frame(height: 6)
        .privacySensitive()
    }

    private var medium: some View {
        HStack(spacing: 14) {
            small
            if let days = face.daysLeft {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(days)").font(.title2.weight(.semibold).monospacedDigit()).foregroundStyle(palette.text)
                    Text(days == 1 ? "day left this month" : "days left this month").font(.caption).foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let perDay = face.perDay {
                        WidgetSeam(color: palette.coral).padding(.vertical, 3)
                        Text(perDay).font(.footnote.weight(.semibold).monospacedDigit()).foregroundStyle(palette.text)
                            .lineLimit(1).minimumScaleFactor(0.6).privacySensitive()
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .background(palette.panel, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    // MARK: Lock Screen and Apple Watch

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            WidgetTitle(title: AllowanceFace.title, symbol: AllowanceFace.symbol, palette: palette)
            if let amount = face.amount {
                Text(amount).font(.headline.monospacedDigit()).lineLimit(1).minimumScaleFactor(0.6).privacySensitive()
                Text(face.headline).font(.caption2).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.8)
            } else {
                HStack(spacing: 4) {
                    Image(systemName: face.stateSymbol)
                    Text(face.headline).lineLimit(2).minimumScaleFactor(0.7)
                }
                .font(.headline)
                if let detail = face.detail { Text(detail).font(.caption2).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.7) }
            }
        }
        .foregroundStyle(palette.text)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The state as a symbol. With amounts shown, the ring around it is what is left of today's allowance.
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let share = face.spentShare {
                Circle().stroke(palette.color(face.tone).opacity(0.25), lineWidth: 5).padding(3)
                Circle().trim(from: 0, to: 1 - share)
                    .stroke(palette.color(face.tone), style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .padding(3)
                    .widgetAccentable()
                    .privacySensitive()
            }
            VStack(spacing: 0) {
                Image(systemName: face.stateSymbol).font(.title3)
                if face.tone != .quiet { Text("Today").font(.caption2).minimumScaleFactor(0.7).lineLimit(1) }
            }
            .foregroundStyle(palette.text)
            .padding(10)
        }
    }

    private var corner: some View {
        Image(systemName: face.tone == .quiet ? face.stateSymbol : AllowanceFace.symbol)
            .font(.title3)
            .foregroundStyle(palette.brand)
            .widgetAccentable()
            #if os(watchOS)
            .widgetLabel { Text(face.short).privacySensitive(face.amount != nil) }
            #endif
    }
}
