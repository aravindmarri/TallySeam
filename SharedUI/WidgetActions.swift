import SwiftUI
import WidgetKit

// The buttons on TallySeam's widgets. Each opens one screen of TallySeam, behind its app lock. Nothing is recorded by a tap.

/// One button. On iPhone it is a link of its own, so a medium or large widget can have several. A small widget is one
/// button as a whole and draws this only as a picture.
struct WidgetActionButton: View {
    enum Style { case bar, tile }

    let title: String
    let symbol: String
    let link: WidgetLink
    let palette: WidgetPalette
    var style = Style.bar
    var isPrimary = false

    init(_ action: WidgetAction, palette: WidgetPalette, style: Style = .bar, isPrimary: Bool = false) {
        self.init(title: action.title, symbol: action.symbol, link: action.link, palette: palette, style: style, isPrimary: isPrimary)
    }

    init(title: String, symbol: String, link: WidgetLink, palette: WidgetPalette, style: Style = .bar, isPrimary: Bool = false) {
        self.title = title
        self.symbol = symbol
        self.link = link
        self.palette = palette
        self.style = style
        self.isPrimary = isPrimary
    }

    var body: some View {
        #if os(watchOS)
        label
        #else
        Link(destination: link.url) { label }.accessibilityLabel(title)
        #endif
    }

    @ViewBuilder
    private var label: some View {
        switch style {
        case .bar:
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.footnote.weight(.bold)).widgetAccentable()
                Text(title).font(.footnote.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(isPrimary ? palette.onBrand : palette.text)
            .padding(.horizontal, 8)
            // As high as a finger needs.
            .frame(maxWidth: .infinity, minHeight: 44)
            .background(isPrimary ? palette.brandFill : palette.panel, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        case .tile:
            VStack(spacing: 6) {
                WidgetEmblem(symbol: symbol, palette: palette, size: 42)
                Text(title).font(.caption.weight(.semibold)).foregroundStyle(palette.text).multilineTextAlignment(.center)
                    .lineLimit(2).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// The Quick Actions widget: one action in the small size, four in the medium one. It looks the same at every privacy level.
struct QuickActionsGlanceView: View {
    let action: WidgetAction
    let layout: GlanceLayout
    let palette: WidgetPalette

    static let title = "Quick Actions"

    var body: some View {
        switch layout {
        case .medium, .large:
            HStack(spacing: 6) {
                ForEach(WidgetAction.four, id: \.self) { WidgetActionButton($0, palette: palette, style: .tile) }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        default: small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top) {
                WidgetEmblem(symbol: action.symbol, palette: palette, size: 52)
                Spacer(minLength: 0)
                TallyMark(cloth: palette.brand).frame(width: 18, height: 18)
            }
            Spacer(minLength: 6)
            ViewThatFits(in: .vertical) {
                words(showsHint: true)
                words(showsHint: false)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(action.title)
        .accessibilityHint(action.hint)
    }

    private func words(showsHint: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(action.title).font(.headline).foregroundStyle(palette.text).fixedSize(horizontal: false, vertical: true)
            if showsHint { Text(action.hint).font(.caption2).foregroundStyle(palette.secondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

/// One action on the Lock Screen or a watch face: a symbol, or a few words. Never anything about the person.
struct LockScreenActionView: View {
    let action: WidgetAction
    let layout: GlanceLayout
    let palette: WidgetPalette

    var body: some View {
        shape
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("TallySeam. \(action.sentence)")
    }

    @ViewBuilder
    private var shape: some View {
        switch layout {
        case .inline: Label(action.sentence, systemImage: action.symbol)
        case .rectangular:
            HStack(spacing: 8) {
                symbol.font(.title2.weight(.semibold)).frame(width: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(action.sentence).font(.headline).lineLimit(2).minimumScaleFactor(0.7)
                    if action != .openApp { Text("TallySeam").font(.caption2).foregroundStyle(palette.secondary) }
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(palette.text)
        case .corner:
            symbol.font(.title3)
                #if os(watchOS)
                .widgetLabel { Text(action.title) }
                #endif
        default:
            ZStack {
                AccessoryWidgetBackground()
                symbol.font(.title2.weight(.semibold)).foregroundStyle(palette.text)
            }
        }
    }

    @ViewBuilder
    private var symbol: some View {
        if action == .openApp { TallyMark(cloth: palette.brand).frame(width: 26, height: 26) } else { Image(systemName: action.symbol).widgetAccentable() }
    }
}

/// The T of TallySeam's icon with its stitches, which are cut out so that it works on any background.
struct TallyMark: View {
    let cloth: Color

    var body: some View {
        GeometryReader { proxy in
            // The icon's T is as wide as it is high; its measures are parts of that.
            let side = min(proxy.size.width, proxy.size.height)
            let bar = side * 0.26, stitch = side * 0.045
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: side * 0.07, style: .continuous).fill(cloth).frame(width: side, height: bar)
                RoundedRectangle(cornerRadius: side * 0.07, style: .continuous).fill(cloth).frame(width: bar, height: side)
                Path { p in
                    p.move(to: CGPoint(x: side * 0.08, y: bar / 2))
                    p.addLine(to: CGPoint(x: side * 0.94, y: bar / 2))
                    p.move(to: CGPoint(x: side / 2, y: side * 0.32))
                    p.addLine(to: CGPoint(x: side / 2, y: side * 0.94))
                }
                .stroke(.black, style: StrokeStyle(lineWidth: stitch, lineCap: .round, dash: [side * 0.09, side * 0.09]))
                .blendMode(.destinationOut)
            }
            .frame(width: side, height: side)
            .compositingGroup()
        }
        .widgetAccentable()
        .accessibilityHidden(true)
    }
}
