import SwiftUI
import UIKit

/// The app's look: deep forest green, warm cream and ivory, with a little coral, and the dashed "seam" stitch from
/// the icon. Screens are mostly neutral; green marks what can be acted on, and coral is kept for small moments.
///
/// Every colour is a role, not a shade: views ask for `textSecondary` or `surface`, never for a number. Each has a
/// light and a dark value, and the text and line colours get stronger with Increase Contrast. The pairs used for text
/// are at least 4.5:1, and 3:1 for shapes (`DesignSystemTests` measures them).
enum Theme {
    static let spacing = Space.m
    static let cornerRadius = Radius.card
    /// The smallest side of anything that can be tapped.
    static let minTapTarget = ControlHeight.minTap

    // MARK: Brand

    /// Forest green: filled buttons, links and selected controls. Soft emerald in dark mode so it stays readable.
    static let brand = dynamic(light: (23, 78, 67), dark: (135, 221, 194), lightHigh: (12, 58, 49), darkHigh: (166, 238, 214))
    /// Label colour on a filled brand or warning button: white in light mode, near-black on the bright dark-mode fill.
    static let onBrand = dynamic(light: (255, 255, 255), dark: (10, 28, 23))
    /// Green for text on a pale brand tint, such as a disabled Save button.
    static let brandText = dynamic(light: (23, 78, 67), dark: (135, 221, 194), lightHigh: (12, 58, 49), darkHigh: (166, 238, 214))
    /// The hero panel's far end.
    static let brandDeep = dynamic(light: (14, 54, 46), dark: (18, 54, 47))
    /// Coral, the small accent: the seam on green panels, streaks and achievements. Never for body text on a light
    /// surface, where it is only 2.7:1.
    static let coral = dynamic(light: (231, 127, 91), dark: (255, 158, 128))
    /// Warm cream, for text and shapes on a green panel.
    static let cream = Color(red: 250 / 255, green: 246 / 255, blue: 237 / 255)

    // MARK: Surfaces

    /// Screen background: warm cream; near-black green in dark mode.
    static let background = dynamic(light: (250, 246, 237), dark: (13, 25, 22))
    /// Cards and form rows.
    static let surface = dynamic(light: (255, 253, 250), dark: (22, 43, 38))
    /// Something resting on a card or over the screen: a panel, a bar, a field.
    static let elevated = dynamic(light: (255, 255, 255), dark: (30, 54, 48))
    /// A chosen row, chip or control that isn't filled, and quiet secondary buttons.
    static let surfaceSelected = dynamic(light: (226, 236, 228), dark: (35, 66, 58))

    // MARK: Actions

    /// The fill of the main button, and of the quieter ones beside it.
    static let primaryAction = brand
    static let secondaryAction = surfaceSelected

    // MARK: Text

    static let textPrimary = dynamic(light: (28, 51, 46), dark: (246, 242, 232), lightHigh: (10, 26, 22), darkHigh: (255, 255, 255))
    static let textSecondary = dynamic(light: (80, 102, 95), dark: (193, 206, 199), lightHigh: (52, 72, 66), darkHigh: (222, 232, 227))
    static let textDisabled = dynamic(light: (107, 124, 118), dark: (140, 158, 150), lightHigh: (80, 98, 92), darkHigh: (176, 192, 185))

    // MARK: Money

    static let income = dynamic(light: (23, 107, 73), dark: (105, 213, 162), lightHigh: (12, 80, 52), darkHigh: (140, 232, 186))
    static let expense = dynamic(light: (163, 60, 38), dark: (255, 148, 125), lightHigh: (128, 40, 22), darkHigh: (255, 180, 162))
    static let net = brand
    static let positiveBalance = income
    static let negativeBalance = expense

    // MARK: States

    /// Warning text and fills: a deep amber in light mode, a soft one in dark mode.
    static let warning = dynamic(light: (138, 84, 0), dark: (240, 184, 96), lightHigh: (106, 62, 0), darkHigh: (255, 208, 134))
    static let success = income
    /// Text and symbols of something that removes or failed.
    static let destructive = expense
    /// The fill behind a white label, such as the Delete swipe action.
    static let destructiveFill = dynamic(light: (163, 60, 38), dark: (176, 66, 46))

    // MARK: Lines and controls

    /// The hairline around cards and between rows.
    static let divider = dynamic(light: (28, 51, 46, 0.12), dark: (246, 242, 232, 0.14), lightHigh: (28, 51, 46, 0.6), darkHigh: (246, 242, 232, 0.65))
    /// The outline of a chip or a field that can be tapped.
    static let controlBorder = dynamic(light: (118, 134, 127, 0.55), dark: (150, 172, 163, 0.5), lightHigh: (80, 98, 92, 1), darkHigh: (190, 206, 199, 1))
    /// The seam on a card that keeps one.
    static let stitch = dynamic(light: (23, 78, 67, 0.28), dark: (135, 221, 194, 0.3), lightHigh: (23, 78, 67, 0.7), darkHigh: (135, 221, 194, 0.7))
    /// A switch that is on. Darker than `brand` in dark mode, so the white knob stands out.
    static let switchOn = dynamic(light: (23, 107, 85), dark: (54, 142, 118))

    // MARK: Tally Rings

    /// Green (daily review, `brand`), lavender (statement reconciliation) and gold (balance review). Light values keep
    /// 3:1 for the ring strokes; text never relies on these colours alone.
    static let ringStatement = dynamic(light: (108, 84, 160), dark: (190, 170, 236))
    static let ringBalance = dynamic(light: (154, 108, 14), dark: (238, 196, 100))

    // MARK: Hero panel

    /// The hero panel is forest green in both modes, so white text on it stays above 7:1.
    static let heroStart = dynamic(light: (23, 78, 67), dark: (26, 74, 64))
    /// Text on a green panel, and the smaller text beside it.
    static let onPanel = Color.white
    static let onPanelSecondary = Color.white.opacity(0.88)
    /// Text on a cream key that lies on a green panel. The same in both modes, as the panel is.
    static let panelInk = Color(red: 14 / 255, green: 54 / 255, blue: 46 / 255)
    /// The stitch on a green panel.
    static let panelStitch = coral.opacity(0.8)
    static let heroGradient = LinearGradient(colors: [heroStart, brandDeep], startPoint: .topLeading, endPoint: .bottomTrailing)

    // MARK: Categories and charts

    /// The names a category's colour can have. They are saved with the category and in backups, so they never change.
    static let categoryColorNames = ["blue", "green", "orange", "red", "purple", "pink", "teal", "indigo", "yellow", "mint", "cyan", "brown", "gray"]

    /// A category's colour, muted to sit beside the cream and the green. All keep 3:1 on a card.
    static func color(_ identifier: String) -> Color {
        switch identifier {
        case "blue": dynamic(light: (45, 98, 140), dark: (134, 184, 222))
        case "green": dynamic(light: (46, 118, 72), dark: (122, 204, 146))
        case "orange": dynamic(light: (168, 84, 24), dark: (240, 168, 104))
        case "red": dynamic(light: (168, 58, 48), dark: (245, 142, 128))
        case "purple": dynamic(light: (112, 78, 148), dark: (190, 164, 226))
        case "pink": dynamic(light: (166, 66, 104), dark: (238, 156, 184))
        case "teal": brand
        case "indigo": dynamic(light: (72, 82, 150), dark: (158, 168, 232))
        case "yellow": dynamic(light: (142, 108, 16), dark: (230, 200, 104))
        case "mint": dynamic(light: (28, 122, 108), dark: (126, 216, 196))
        case "cyan": dynamic(light: (24, 114, 134), dark: (120, 202, 220))
        case "brown": dynamic(light: (122, 86, 60), dark: (206, 172, 142))
        default: dynamic(light: (98, 108, 104), dark: (164, 174, 169))
        }
    }

    /// The symbol on a filled category circle: white on the deep light-mode colours, near-black on the soft dark ones.
    static let onCategory = onBrand

    // MARK: Making a colour

    private typealias RGBA = (Int, Int, Int, Double)

    private static func dynamic(light: (Int, Int, Int), dark: (Int, Int, Int),
                                lightHigh: (Int, Int, Int)? = nil, darkHigh: (Int, Int, Int)? = nil) -> Color {
        func opaque(_ c: (Int, Int, Int)) -> RGBA { (c.0, c.1, c.2, 1) }
        return dynamic(light: opaque(light), dark: opaque(dark), lightHigh: opaque(lightHigh ?? light), darkHigh: opaque(darkHigh ?? dark))
    }

    private static func dynamic(light: RGBA, dark: RGBA, lightHigh: RGBA, darkHigh: RGBA) -> Color {
        func ui(_ c: RGBA) -> UIColor {
            UIColor(red: CGFloat(c.0) / 255, green: CGFloat(c.1) / 255, blue: CGFloat(c.2) / 255, alpha: c.3)
        }
        return Color(UIColor { traits in
            let high = traits.accessibilityContrast == .high
            return traits.userInterfaceStyle == .dark ? ui(high ? darkHigh : dark) : ui(high ? lightHigh : light)
        })
    }
}

/// A card: an ivory surface with a hairline edge. The seam is kept for the green panels and achievements, so it stays
/// special instead of framing every box.
struct CardBackground: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let shape = RoundedRectangle.tally(Radius.card)
        content
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                shape.fill(Theme.surface)
                    .shadow(color: .black.opacity(colorScheme == .dark ? 0 : 0.04), radius: 6, y: 2)
            }
            .overlay { shape.strokeBorder(Theme.divider, lineWidth: 1).allowsHitTesting(false).accessibilityHidden(true) }
    }
}

/// Forest green panel with a coral stitch, for the top of a screen. The panel and its stitch are the same shape, the stitch
/// a little further in.
struct HeroBackground: ViewModifier {
    func body(content: Content) -> some View {
        content
            // Clear of the stitch by 10 points.
            .padding(Space.m)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(Theme.onPanel)
            .tint(Theme.onPanel)
            .background(Theme.heroGradient, in: SeamShape(cornerRadius: Radius.panel))
            .overlay { SeamStitch(color: Theme.panelStitch, cornerRadius: Radius.panel) }
    }
}

extension View {
    func card() -> some View { modifier(CardBackground()) }
    func hero() -> some View { modifier(HeroBackground()) }

    /// App-wide brand styling: the cream background behind lists, forms and scrolling screens, and the app's
    /// switches and buttons.
    func brandScreen() -> some View {
        self
            .scrollContentBackground(.hidden)
            .background(Theme.background.ignoresSafeArea())
            .toggleStyle(AdaptiveSwitchStyle())
    }
}
