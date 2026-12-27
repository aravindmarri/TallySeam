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
        switch layout {
        case .small: small.modifier(OneElement(spoken: spoken))
        case .medium: medium
        case .large: large
        case .rectangular: rectangular.modifier(OneElement(spoken: spoken))
        case .circular: circular.modifier(OneElement(spoken: spoken))
        case .inline:
            Label(face.short, systemImage: face.tone == .quiet ? face.stateSymbol : AllowanceFace.symbol).privacySensitive(face.amount != nil)
                .accessibilityLabel(spoken)
        case .corner: corner.modifier(OneElement(spoken: spoken))
        }
    }

    private var spoken: String { isPlaceholder ? AllowanceFace.title : face.spoken }

    /// The figures are read as one sentence. The buttons beside them stay buttons.
    private struct OneElement: ViewModifier {
        let spoken: String
        func body(content: Content) -> some View { content.accessibilityElement(children: .ignore).accessibilityLabel(spoken) }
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
            if showsBar, let share = face.barShare { WidgetBar(share: share, color: palette.color(face.tone)).padding(.vertical, 2) }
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

    /// Today on the left, the two things to do about it on the right.
    private var medium: some View {
        HStack(spacing: 14) {
            small.modifier(OneElement(spoken: spoken))
            VStack(spacing: 8) {
                if let perDay = face.perDay {
                    Text(perDay).font(.caption.weight(.semibold).monospacedDigit()).foregroundStyle(palette.secondary)
                        .lineLimit(1).minimumScaleFactor(0.6).privacySensitive().accessibilityHidden(true)
                }
                WidgetActionButton(.addExpense, palette: palette, isPrimary: true)
                WidgetActionButton(.reviewToday, palette: palette)
            }
            .frame(maxWidth: .infinity)
        }
    }

    /// Today, the month's budget where that may be shown, and the four actions.
    private var large: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 10) {
                small
                if let budget = face.budget {
                    WidgetSeam(color: palette.coral)
                    month(budget)
                }
            }
            .modifier(OneElement(spoken: isPlaceholder ? AllowanceFace.title : face.spokenWithBudget))
            let columns = [[WidgetAction.addExpense, .addIncome], [.scanReceipt, .reviewToday]]
            VStack(spacing: 8) {
                ForEach(columns, id: \.self) { row in
                    HStack(spacing: 8) {
                        ForEach(row, id: \.self) { WidgetActionButton($0, palette: palette, isPrimary: $0 == .addExpense) }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func month(_ budget: BudgetFace) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(BudgetFace.title).font(.caption.weight(.semibold)).foregroundStyle(palette.brand)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: budget.symbol).foregroundStyle(budget.needsAttention ? palette.warning : palette.brand)
                if let amount = budget.amount { Text(amount).fontWeight(.semibold).monospacedDigit().privacySensitive() }
                Text(budget.headline)
            }
            .font(.footnote).foregroundStyle(palette.text).lineLimit(2).minimumScaleFactor(0.7)
            WidgetBar(share: Double(budget.tenths) / 10, color: budget.needsAttention ? palette.warning : palette.brand)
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

    /// The state as a symbol. The ring around it is what is left of today's allowance.
    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            if let share = face.barShare {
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
