import SwiftUI

/// The outline of a TallySeam panel, or of anything set inside it. The panel's own edge and the stitch use this one
/// shape, so they can't drift apart: with an inset the rectangle gets smaller by the inset on every side and the corner
/// radius by the same amount, once. The two corners then share a centre and the gap between them is the same all the way
/// round.
struct SeamShape: Shape {
    /// The radius of the panel's own corner.
    var cornerRadius: CGFloat
    /// How far inside the panel's edge the outline runs.
    var inset: CGFloat = 0

    /// The corner radius of an outline `inset` points inside a corner of `outer` points.
    nonisolated static func innerRadius(outer: CGFloat, inset: CGFloat) -> CGFloat { max(0, outer - inset) }

    func path(in rect: CGRect) -> Path {
        let inner = rect.insetBy(dx: min(inset, rect.width / 2), dy: min(inset, rect.height / 2))
        return Path(roundedRect: inner, cornerRadius: Self.innerRadius(outer: cornerRadius, inset: inset), style: .continuous)
    }
}

/// Where the stitches of a closed outline fall.
struct StitchPattern: Equatable {
    var dash: CGFloat
    var gap: CGFloat
    /// How far into the pattern the outline starts.
    var phase: CGFloat

    /// The nearest pattern that ends where it began. An even number of stitches goes round, and one of them is centred on
    /// `centre` (the middle of the top edge), so the left side mirrors the right and the bottom mirrors the top: every
    /// corner gets the same stitches. The stitch keeps its length; only the gaps give, by a fraction of a point.
    static func fitted(length: CGFloat, centre: CGFloat = 0, dash: CGFloat, gap: CGFloat) -> StitchPattern {
        let period = dash + gap
        guard length.isFinite, period > 0, length >= period * 4 else { return StitchPattern(dash: dash, gap: gap, phase: 0) }
        let count = max(2, (length / period / 2).rounded() * 2)
        let fitted = length / count
        let phase = (dash / 2 - centre).truncatingRemainder(dividingBy: fitted)
        return StitchPattern(dash: dash, gap: fitted - dash, phase: phase < 0 ? phase + fitted : phase)
    }
}

/// The length of a path, and how far along it the middle of its top edge is.
struct SeamMeasure: Equatable {
    var length: CGFloat = 0
    var topCentre: CGFloat = 0

    init(_ path: Path) {
        var start = CGPoint.zero, last = CGPoint.zero, nearest = CGFloat.infinity
        let box = path.boundingRect
        let target = CGPoint(x: box.midX, y: box.minY)
        var length: CGFloat = 0, topCentre: CGFloat = 0
        func line(to end: CGPoint) {
            let step = hypot(end.x - last.x, end.y - last.y)
            if step > 0 {
                // The point of this piece that is nearest to the middle of the top edge.
                let along = min(1, max(0, ((target.x - last.x) * (end.x - last.x) + (target.y - last.y) * (end.y - last.y)) / (step * step)))
                let distance = hypot(last.x + (end.x - last.x) * along - target.x, last.y + (end.y - last.y) * along - target.y)
                if distance < nearest { nearest = distance; topCentre = length + step * along }
            }
            length += step
            last = end
        }
        func between(_ a: CGPoint, _ b: CGPoint, _ t: CGFloat) -> CGPoint { CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t) }
        /// A curve as 16 short lines, each point found by going part of the way between its control points (de Casteljau).
        func curve(_ points: [CGPoint]) {
            for i in 1...16 {
                let t = CGFloat(i) / 16
                var level = points
                while level.count > 1 { level = zip(level, level.dropFirst()).map { between($0, $1, t) } }
                line(to: level[0])
            }
        }
        path.forEach { element in
            switch element {
            case .move(let p): start = p; last = p
            case .line(let p): line(to: p)
            case .quadCurve(let p, let c): curve([last, c, p])
            case .curve(let p, let a, let b): curve([last, a, b, p])
            case .closeSubpath: line(to: start)
            }
        }
        self.length = length
        self.topCentre = topCentre
    }
}

/// The dashed stitch just inside a panel, like the seam on the icon's T. Decoration only: it is never spoken and never
/// takes a tap.
struct SeamStitch: View {
    /// Round ends add half the line's width to both ends of a stitch, so on screen a stitch is about 6 points and a gap 4.
    static let standardLineWidth: CGFloat = 1.25
    static let standardDash: CGFloat = 5
    static let standardGap: CGFloat = 5
    static let standardInset: CGFloat = 6

    let color: Color
    /// The radius of the panel the stitch belongs to, not of the stitch.
    let cornerRadius: CGFloat
    var inset = Self.standardInset
    // Only a picture drawn larger than the app's panels changes these.
    var lineWidth = Self.standardLineWidth
    var dash = Self.standardDash
    var gap = Self.standardGap

    var body: some View {
        GeometryReader { proxy in
            let path = SeamShape(cornerRadius: cornerRadius, inset: inset).path(in: CGRect(origin: .zero, size: proxy.size))
            let measure = SeamMeasure(path)
            let pattern = StitchPattern.fitted(length: measure.length, centre: measure.topCentre, dash: dash, gap: gap)
            path.stroke(color, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round, lineJoin: .round,
                                                  dash: [pattern.dash, pattern.gap], dashPhase: pattern.phase))
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
