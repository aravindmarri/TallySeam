import SwiftUI
import UIKit

/// How a medal looks right now.
enum TallyMedalState: Equatable {
    case earned
    case locked
    /// Needs history this build can't keep yet.
    case comingLater
}

extension TallyMedalTone {
    /// Two stops for the medal's face. Light and dark mode use the same metal so a medal is recognisable.
    var colors: (top: Color, bottom: Color) {
        switch self {
        case .bronze: (top: Self.rgb(205, 140, 90), bottom: Self.rgb(146, 88, 48))
        case .silver: (top: Self.rgb(214, 220, 226), bottom: Self.rgb(140, 149, 160))
        case .gold: (top: Self.rgb(246, 200, 82), bottom: Self.rgb(184, 128, 8))
        case .teal: (top: Self.rgb(42, 128, 108), bottom: Self.rgb(14, 64, 54))
        case .lavender: (top: Self.rgb(166, 140, 236), bottom: Self.rgb(96, 66, 176))
        }
    }

    /// Ink for the symbol and label: dark on the light metals, white on the deep ones (at least 4.5:1).
    var ink: Color {
        switch self {
        case .silver: Self.rgb(32, 40, 48)
        case .gold: Self.rgb(58, 40, 0)
        case .bronze, .teal, .lavender: .white
        }
    }

    var rim: Color {
        switch self {
        case .bronze: Self.rgb(112, 64, 32)
        case .silver: Self.rgb(98, 106, 116)
        case .gold: Self.rgb(140, 96, 0)
        case .teal: Self.rgb(8, 44, 37)
        case .lavender: Self.rgb(70, 46, 140)
        }
    }

    /// Spoken with the medal, so the tier never depends on colour.
    var name: String { rawValue.capitalized }

    private static func rgb(_ r: Double, _ g: Double, _ b: Double) -> Color {
        Color(red: r / 255, green: g / 255, blue: b / 255)
    }
}

/// The outline of a medal.
struct TallyMedalOutline: Shape {
    var shape: TallyMedalShape

    func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        let r = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        switch shape {
        case .round:
            return Path(ellipseIn: r)
        case .hexagon:
            return Self.roundedPolygon(Self.regular(sides: 6, in: r, start: -.pi / 2), radius: side * 0.10)
        case .diamond:
            let pts = [CGPoint(x: r.midX, y: r.minY), CGPoint(x: r.maxX, y: r.midY), CGPoint(x: r.midX, y: r.maxY), CGPoint(x: r.minX, y: r.midY)]
            return Self.roundedPolygon(pts, radius: side * 0.12)
        case .rosette:
            return Self.rosette(in: r, scallops: 14)
        case .shield:
            var p = Path()
            let w = r.width, h = r.height, x = r.minX, y = r.minY
            p.move(to: CGPoint(x: x + 0.5 * w, y: y))
            p.addQuadCurve(to: CGPoint(x: x + 0.96 * w, y: y + 0.16 * h), control: CGPoint(x: x + 0.76 * w, y: y + 0.12 * h))
            p.addLine(to: CGPoint(x: x + 0.96 * w, y: y + 0.50 * h))
            p.addCurve(to: CGPoint(x: x + 0.5 * w, y: y + h), control1: CGPoint(x: x + 0.96 * w, y: y + 0.78 * h),
                       control2: CGPoint(x: x + 0.72 * w, y: y + 0.92 * h))
            p.addCurve(to: CGPoint(x: x + 0.04 * w, y: y + 0.50 * h), control1: CGPoint(x: x + 0.28 * w, y: y + 0.92 * h),
                       control2: CGPoint(x: x + 0.04 * w, y: y + 0.78 * h))
            p.addLine(to: CGPoint(x: x + 0.04 * w, y: y + 0.16 * h))
            p.addQuadCurve(to: CGPoint(x: x + 0.5 * w, y: y), control: CGPoint(x: x + 0.24 * w, y: y + 0.12 * h))
            p.closeSubpath()
            return p
        }
    }

    private static func regular(sides: Int, in r: CGRect, start: Double) -> [CGPoint] {
        (0..<sides).map { i in
            let a = start + Double(i) * 2 * .pi / Double(sides)
            return CGPoint(x: r.midX + r.width / 2 * cos(a), y: r.midY + r.height / 2 * sin(a))
        }
    }

    private static func roundedPolygon(_ pts: [CGPoint], radius: CGFloat) -> Path {
        var p = Path()
        guard let last = pts.last, let first = pts.first else { return p }
        p.move(to: CGPoint(x: (last.x + first.x) / 2, y: (last.y + first.y) / 2))
        for i in pts.indices {
            p.addArc(tangent1End: pts[i], tangent2End: pts[(i + 1) % pts.count], radius: radius)
        }
        p.closeSubpath()
        return p
    }

    /// A scalloped edge, like a rosette ribbon seen from the front.
    private static func rosette(in r: CGRect, scallops: Int) -> Path {
        let outer = r.width / 2, inner = outer * 0.88
        let count = scallops * 2
        let pts: [CGPoint] = (0..<count).map { i in
            let a = -Double.pi / 2 + Double(i) * .pi / Double(scallops)
            let radius = i.isMultiple(of: 2) ? outer : inner
            return CGPoint(x: r.midX + radius * cos(a), y: r.midY + radius * sin(a))
        }
        var p = Path()
        func mid(_ a: CGPoint, _ b: CGPoint) -> CGPoint { CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2) }
        p.move(to: mid(pts[count - 1], pts[0]))
        for i in 0..<count { p.addQuadCurve(to: mid(pts[i], pts[(i + 1) % count]), control: pts[i]) }
        p.closeSubpath()
        return p
    }
}

/// An original stitched medal drawn with SwiftUI vectors: a shaped face in a metal tone, a dashed
/// stitch inside the rim (TallySeam's seam), an SF Symbol and an optional short label. Locked medals
/// are outlined in grey with a lock, so the state never depends on colour. Decorative by default:
/// the row or screen around it says what it is.
struct TallyMedalView: View {
    let artwork: TallyMedalArtwork
    var state: TallyMedalState = .earned
    var size: CGFloat = 64
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        ZStack {
            face
            stitch
            content
            if state != .earned { badge }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }

    private var outline: TallyMedalOutline { TallyMedalOutline(shape: artwork.shape) }
    private var increased: Bool { contrast == .increased }

    @ViewBuilder
    private var face: some View {
        if state == .earned {
            let c = artwork.tone.colors
            outline
                .fill(LinearGradient(colors: [c.top, c.bottom], startPoint: .top, endPoint: .bottom))
                // A soft highlight across the top, clipped to the medal.
                .overlay { Ellipse().fill(.white.opacity(0.18)).frame(width: size * 0.9, height: size * 0.45).offset(y: -size * 0.24) }
                .clipShape(outline)
                .overlay { outline.stroke(artwork.tone.rim, lineWidth: max(1.5, size * (increased ? 0.05 : 0.03))) }
                .shadow(color: .black.opacity(0.12), radius: size * 0.04, y: size * 0.02)
        } else {
            outline
                .fill(Theme.textSecondary.opacity(increased ? 0.22 : 0.12))
                .overlay { outline.stroke(Theme.textSecondary.opacity(increased ? 0.9 : 0.5), lineWidth: max(1, size * 0.025)) }
        }
    }

    private var stitch: some View {
        let ink: Color = state == .earned ? artwork.tone.ink.opacity(increased ? 0.9 : 0.55) : Theme.textSecondary.opacity(increased ? 0.8 : 0.45)
        return outline
            .stroke(ink, style: StrokeStyle(lineWidth: max(1, size * 0.022), lineCap: .round, dash: [max(2, size * 0.055), max(2, size * 0.04)]))
            .frame(width: size * 0.78, height: size * 0.78)
    }

    @ViewBuilder
    private var content: some View {
        let ink: Color = state == .earned ? artwork.tone.ink : Theme.textSecondary
        VStack(spacing: size * 0.01) {
            if let symbol = artwork.symbol {
                Image(systemName: symbol)
                    .font(.system(size: size * (artwork.glyph == nil ? 0.34 : 0.24), weight: .bold))
            }
            if let glyph = artwork.glyph {
                Text(glyph)
                    .font(.system(size: size * glyphScale(glyph, withSymbol: artwork.symbol != nil), weight: .heavy, design: .rounded))
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }
        }
        .foregroundStyle(ink)
        .frame(width: size * 0.6, height: size * 0.6)
    }

    private func glyphScale(_ glyph: String, withSymbol: Bool) -> CGFloat {
        let base: CGFloat = withSymbol ? 0.20 : 0.40
        return glyph.count >= 3 ? base * 0.75 : base
    }

    private var badge: some View {
        Image(systemName: state == .comingLater ? "clock.fill" : "lock.fill")
            .font(.system(size: max(9, size * 0.16), weight: .bold))
            .foregroundStyle(Theme.onBrand)
            .padding(max(3, size * 0.06))
            .background(Circle().fill(Theme.textSecondary))
            .overlay(Circle().stroke(Theme.surface, lineWidth: max(1, size * 0.03)))
            .offset(x: size * 0.34, y: size * 0.34)
    }
}

extension TallyAchievementProgress {
    var medalState: TallyMedalState {
        if isEarned { return .earned }
        if case .comingLater = availability { return .comingLater }
        return .locked
    }

    /// What VoiceOver says for the medal and its row.
    var accessibilityLabel: String { "\(definition.name), \(definition.artwork.tone.name) medal" }
}
