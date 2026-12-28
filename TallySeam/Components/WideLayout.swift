import SwiftUI

// How a screen uses a wide window: the inner display of iPhone Duo, whole or shared with another app. Everything follows
// the width there is, never the device, so it also holds while the phone opens, closes and turns. On every other iPhone the
// width stays below these limits and nothing changes.

enum WideLayout {
    /// The widest a list, a form or a column of text gets. Longer lines are hard to follow from a name to its amount.
    static let readableWidth: CGFloat = 680
    /// The narrowest a column of cards may be: about what the smallest iPhone gives them.
    static let minColumnWidth: CGFloat = 330

    /// The space on each side of a scrolling screen, or nil for the system's own.
    nonisolated static func sideMargin(width: CGFloat) -> CGFloat? {
        let side = ((width - readableWidth) / 2).rounded(.down)
        return side > Space.l ? side : nil
    }

    /// Whether cards go side by side. Not at the accessibility text sizes, where an amount needs the whole width.
    nonisolated static func hasColumns(width: CGFloat, textSize: DynamicTypeSize) -> Bool {
        !textSize.isAccessibilitySize && width >= minColumnWidth * 2 + Space.m
    }

    /// Where the two columns are. They leave out the fold while the phone is partly folded, as long as both stay wide enough
    /// to read; otherwise they are equally wide.
    nonisolated static func columns(width: CGFloat, spacing: CGFloat, fold: FoldGap?) -> [ClosedRange<CGFloat>] {
        if let fold, fold.start >= minFoldedColumn, width - fold.end >= minFoldedColumn { return [0...fold.start, fold.end...width] }
        let each = max(0, (width - spacing) / 2)
        return [0...each, (width - each)...max(width, width - each)]
    }

    /// Beside the fold a column may be a little narrower: the side with the bars has less room.
    private static let minFoldedColumn: CGFloat = 300

    /// Puts cards, in their order, into the column that is shorter so far; the first one on a tie. A card across both columns
    /// starts below everything before it. Returns the top and the column of each card (nil: across both), and the height.
    nonisolated static func place(_ cards: [(spans: Bool, heights: [CGFloat])], spacing: CGFloat) -> (cards: [(y: CGFloat, column: Int?)], height: CGFloat) {
        var bottoms: [CGFloat] = [0, 0]
        var placed: [(y: CGFloat, column: Int?)] = []
        func top(_ bottom: CGFloat) -> CGFloat { bottom > 0 ? bottom + spacing : 0 }
        for card in cards {
            if card.spans {
                let y = top(max(bottoms[0], bottoms[1]))
                placed.append((y, nil))
                bottoms = [y + card.heights[0], y + card.heights[0]]
            } else {
                let column = bottoms[1] < bottoms[0] ? 1 : 0
                let y = top(bottoms[column])
                placed.append((y, column))
                bottoms[column] = y + card.heights[column]
            }
        }
        return (placed, max(bottoms[0], bottoms[1]))
    }
}

/// The part of a view's width that the fold takes while iPhone Duo is held like a book.
struct FoldGap: Equatable, Sendable {
    var start: CGFloat
    var end: CGFloat
}

/// The cards of a scrolling screen: one under the other, or in two columns where there is room. The cards stay the same views
/// when the phone opens or closes, so what is open or typed in them stays.
struct CardStack<Content: View>: View {
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var width: CGFloat = 0
    @State private var fold: FoldGap?
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        let layout = WideLayout.hasColumns(width: width, textSize: textSize)
            ? AnyLayout(CardColumns(spacing: Theme.spacing, fold: fold)) : AnyLayout(VStackLayout(spacing: Theme.spacing))
        layout { content }
            .frame(maxWidth: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .modifier(FoldReader(fold: $fold))
    }
}

/// Two columns of cards. VoiceOver reads the cards in their order, as in one column.
struct CardColumns: Layout {
    let spacing: CGFloat
    let fold: FoldGap?

    private func arrange(_ subviews: Subviews, width: CGFloat) -> (columns: [ClosedRange<CGFloat>], cards: [(y: CGFloat, column: Int?)], height: CGFloat) {
        let columns = WideLayout.columns(width: width, spacing: spacing, fold: fold)
        func height(_ view: LayoutSubview, _ width: CGFloat) -> CGFloat { view.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
        let cards = subviews.map { view -> (spans: Bool, heights: [CGFloat]) in
            view[SpansColumns.self] ? (true, [height(view, width)]) : (false, columns.map { height(view, $0.upperBound - $0.lowerBound) })
        }
        let placed = WideLayout.place(cards, spacing: spacing)
        return (columns, placed.cards, placed.height)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let ideal = WideLayout.minColumnWidth * 2 + spacing
        let width = proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? ideal
        return CGSize(width: width, height: arrange(subviews, width: width).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let arranged = arrange(subviews, width: bounds.width)
        for (view, card) in zip(subviews, arranged.cards) {
            let range = card.column.map { arranged.columns[$0] } ?? 0...bounds.width
            view.place(at: CGPoint(x: bounds.minX + range.lowerBound, y: bounds.minY + card.y), anchor: .topLeading,
                       proposal: ProposedViewSize(width: range.upperBound - range.lowerBound, height: nil))
        }
    }
}

private struct SpansColumns: LayoutValueKey {
    static let defaultValue = false
}

/// Where the fold is, while the phone is partly folded and the fold runs from top to bottom. Without the iOS 27.1 SDK, on an
/// earlier iOS and on every other iPhone there is none.
private struct FoldReader: ViewModifier {
    @Binding var fold: FoldGap?

    func body(content: Content) -> some View {
        #if compiler(>=6.4)
        if #available(iOS 27.1, *) {
            content.onGeometryChange(for: FoldGap?.self) { proxy in
                proxy.reservedRegions(kind: .division).map(\.frame).first { $0.height > $0.width }.map { FoldGap(start: $0.minX, end: $0.maxX) }
            } action: { fold = $0 }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

private struct ReadableWidth: ViewModifier {
    @State private var margin: CGFloat?

    func body(content: Content) -> some View {
        content
            .contentMargins(.horizontal, margin, for: .scrollContent)
            .onGeometryChange(for: CGFloat?.self) { WideLayout.sideMargin(width: $0.size.width) } action: { margin = $0 }
    }
}

extension View {
    /// Keeps what scrolls at a comfortable width in the middle of a wide window. Lists and forms of the app have it already.
    func readableWidth() -> some View { modifier(ReadableWidth()) }

    /// For a row that scrolls sideways inside such a screen: it starts at its own edge, without the screen's margins.
    func ownScrollMargins() -> some View { contentMargins(.horizontal, 0, for: .scrollContent) }

    /// In a `CardStack` with two columns: across both of them.
    func spansColumns() -> some View { layoutValue(key: SpansColumns.self, value: true) }
}
