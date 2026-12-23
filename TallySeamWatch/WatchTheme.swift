import SwiftUI

/// TallySeam's colours on the watch: the dark values of `Theme` on the iPhone, since the watch is always on black.
enum WatchTheme {
    static let background = Color.black
    static let surface = rgb(22, 43, 38)
    static let key = rgb(35, 66, 58)
    static let keyPressed = rgb(58, 104, 92)
    static let heroStart = rgb(26, 74, 64)
    static let heroEnd = rgb(18, 54, 47)
    static let text = rgb(250, 246, 237)
    static let secondary = rgb(193, 206, 199)
    static let brand = rgb(135, 221, 194)
    static let income = rgb(105, 213, 162)
    static let expense = rgb(255, 148, 125)
    static let warning = rgb(240, 184, 96)
    static let coral = rgb(255, 158, 128)
    /// Text on the brand colour.
    static let onBrand = rgb(10, 34, 29)

    static func color(_ tone: WatchAllowanceWords.Tone) -> Color {
        switch tone {
        case .onTrack: income
        case .overToday: warning
        case .budgetUsedUp: expense
        }
    }

    /// Green, lavender and gold, as on the iPhone. The counts beside the rings say the same in words.
    static func ring(_ id: String) -> Color {
        switch id {
        case "statementReconciliation": rgb(190, 170, 236)
        case "balanceReview": rgb(238, 196, 100)
        default: brand
        }
    }

    /// Every panel and button on the watch. As round as the iPhone's full-size buttons.
    static let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
    /// The smallest side of anything that can be tapped.
    static let minTap: CGFloat = 44

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color { Color(red: r / 255, green: g / 255, blue: b / 255) }
}

/// The dashed line from TallySeam's icon.
struct WatchSeam: View {
    var body: some View {
        WatchSeamLine()
            .stroke(WatchTheme.coral, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, dash: [5, 4]))
            .frame(height: 2)
            .accessibilityHidden(true)
    }
}

private struct WatchSeamLine: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: rect.midY))
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        return p
    }
}

/// A rounded panel. With the wrist down only its outline stays, so the always-on screen is mostly black.
private struct WatchCard: ViewModifier {
    @Environment(\.isLuminanceReduced) private var isDimmed
    let isHero: Bool

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                let shape = WatchTheme.shape
                if isDimmed {
                    shape.stroke(WatchTheme.key, lineWidth: 1)
                } else if isHero {
                    shape.fill(LinearGradient(colors: [WatchTheme.heroStart, WatchTheme.heroEnd], startPoint: .topLeading, endPoint: .bottomTrailing))
                } else {
                    shape.fill(WatchTheme.surface)
                }
            }
    }
}

extension View {
    func watchCard(isHero: Bool = false) -> some View { modifier(WatchCard(isHero: isHero)) }
}

/// A full-width button, at least 44 points high.
struct WatchActionStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    var isPrimary = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .multilineTextAlignment(.center)
            .foregroundStyle(isPrimary ? WatchTheme.onBrand : WatchTheme.text)
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: WatchTheme.minTap)
            .background(isPrimary ? WatchTheme.brand : WatchTheme.key, in: WatchTheme.shape)
            .opacity(isEnabled ? (configuration.isPressed ? 0.7 : 1) : 0.4)
            .contentShape(WatchTheme.shape)
    }
}

/// Up to three nested rings, the first outside; one that isn't measured yet shows only its track.
struct WatchRings: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let rings: [TallyGlance.Ring]
    var lineWidth: CGFloat = 6

    var body: some View {
        ZStack {
            ForEach(Array(rings.prefix(3).enumerated()), id: \.element.id) { index, ring in
                let color = WatchTheme.ring(ring.id)
                ZStack {
                    Circle().stroke(color.opacity(0.25), lineWidth: lineWidth)
                    Circle()
                        .trim(from: 0, to: ring.fraction ?? 0)
                        .stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .animation(reduceMotion ? nil : .easeOut(duration: 0.5), value: ring.fraction)
                }
                .padding(lineWidth / 2 + CGFloat(index) * (lineWidth + 2))
            }
        }
        .accessibilityHidden(true)
    }
}
