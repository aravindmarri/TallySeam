import SwiftUI
import WidgetKit

/// The Today, Upcoming and Financial Inbox widgets in every shape: one thing to say and one thing to do.
struct ActionGlanceView: View {
    let face: ActionFace
    let layout: GlanceLayout
    let palette: WidgetPalette
    var isPlaceholder = false

    private var spoken: String { isPlaceholder ? face.title : face.spoken }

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

    private var tint: Color {
        switch face.tone {
        case .quiet: palette.brand
        case .good: palette.income
        case .attention: palette.warning
        }
    }

    // MARK: Home Screen

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            WidgetTitle(title: face.title, symbol: face.titleSymbol, palette: palette)
            Spacer(minLength: 4)
            // With large text the less important lines make room.
            ViewThatFits(in: .vertical) {
                words(showsDetail: true, lines: 1)
                words(showsDetail: true, lines: 0)
                words(showsDetail: false, lines: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func words(showsDetail: Bool, lines: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Image(systemName: face.stateSymbol).font(.title2).foregroundStyle(tint).widgetAccentable()
            Text(face.headline).font(.headline).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            if showsDetail, let detail = face.detail {
                Text(detail).font(.caption).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(face.lines.prefix(lines)) { line($0, .caption) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ line: ActionFace.Line, _ font: Font) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: line.symbol).foregroundStyle(palette.brand).frame(width: 16)
            Text(line.text).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
        }
        .font(font)
        .privacySensitive()
    }

    /// The words on the left. On the right what else there is to say, or a stitched patch, and the button.
    private var medium: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 0) {
                WidgetTitle(title: face.title, symbol: face.titleSymbol, palette: palette)
                Spacer(minLength: 4)
                ViewThatFits(in: .vertical) {
                    words(showsDetail: true, lines: 0)
                    words(showsDetail: false, lines: 0)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .modifier(OneElement(spoken: spoken))
            VStack(alignment: .leading, spacing: 8) {
                Spacer(minLength: 0)
                Group {
                    if face.lines.isEmpty {
                        WidgetEmblem(symbol: face.titleSymbol, palette: palette, size: 52).frame(maxWidth: .infinity)
                    } else {
                        ViewThatFits(in: .vertical) {
                            column(3)
                            column(2)
                            column(1)
                        }
                    }
                }
                .accessibilityHidden(true)
                Spacer(minLength: 0)
                WidgetActionButton(title: face.action, symbol: "arrow.up.forward", link: face.link, palette: palette, isPrimary: true)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func column(_ count: Int) -> some View {
        VStack(alignment: .leading, spacing: 5) { ForEach(face.lines.prefix(count)) { line($0, .caption.weight(.medium)) } }
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Lock Screen and Apple Watch

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 1) {
            WidgetTitle(title: face.title, symbol: face.titleSymbol, palette: palette)
            Text(face.headline).font(.headline).lineLimit(2).minimumScaleFactor(0.7).foregroundStyle(palette.text)
            if let detail = face.detail { Text(detail).font(.caption2).foregroundStyle(palette.secondary).lineLimit(1).minimumScaleFactor(0.7) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            Image(systemName: face.stateSymbol).font(.title2).foregroundStyle(palette.text).widgetAccentable()
        }
    }

    private var corner: some View {
        Image(systemName: face.stateSymbol).font(.title3).foregroundStyle(palette.brand).widgetAccentable()
            #if os(watchOS)
            .widgetLabel { Text(face.short) }
            #endif
    }
}
