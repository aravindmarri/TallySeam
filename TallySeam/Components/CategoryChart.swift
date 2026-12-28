import SwiftUI
import Charts

/// One labeled value in a breakdown chart (category, payment method, merchant).
struct ChartSlice: Identifiable, Hashable {
    var id: String
    var label: String
    var colorIdentifier: String
    var minorUnits: Int64
}

/// Donut chart of spending share with a legend that doubles as the text alternative.
struct CategoryChart: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .subheadline) private var dot: CGFloat = 10
    let slices: [ChartSlice]
    let currencyCode: String
    var maxSlices = 6

    /// Largest slices, with the rest merged into "Everything else" so the chart stays readable.
    private var displayed: [ChartSlice] {
        guard slices.count > maxSlices else { return slices }
        let head = Array(slices.prefix(maxSlices - 1))
        let rest = slices.dropFirst(maxSlices - 1).map(\.minorUnits).clampedSum()
        return head + [ChartSlice(id: "rest", label: "Everything else", colorIdentifier: "gray", minorUnits: rest)]
    }

    private var total: Int64 { slices.map(\.minorUnits).clampedSum() }

    /// Label in the centre of the donut, over the sum of the slices.
    static let centerTitle = "Spending by category"

    var body: some View {
        let items = displayed
        // At the accessibility text sizes the total doesn't fit in the ring, so it goes above it.
        let totalInside = !dynamicTypeSize.isAccessibilitySize
        VStack(alignment: .leading, spacing: 16) {
            if !totalInside { totalLabel.frame(maxWidth: .infinity) }
            Chart(items) { s in
                SectorMark(angle: .value("Amount", CurrencyMath.plotValue(s.minorUnits, currencyCode: currencyCode)),
                           innerRadius: .ratio(0.62), angularInset: 1.5)
                    .cornerRadius(4)
                    .foregroundStyle(Theme.color(s.colorIdentifier))
                    .accessibilityLabel(s.label)
                    .accessibilityValue("\(CurrencyMath.format(s.minorUnits, currencyCode: currencyCode)), \(percent(s.minorUnits))")
            }
            .chartBackground { _ in
                if totalInside { totalLabel.padding(.horizontal, 40) }
            }
            .frame(height: 220)

            VStack(spacing: 8) {
                ForEach(items) { s in
                    AdaptiveRow {
                        HStack(spacing: 12) {
                            Circle().fill(Theme.color(s.colorIdentifier)).frame(width: dot, height: dot).accessibilityHidden(true)
                            Text(s.label).lineLimit(2)
                        }
                    } trailing: {
                        HStack(spacing: 12) {
                            Text(percent(s.minorUnits)).foregroundStyle(Theme.textSecondary).monospacedDigit()
                            Text(CurrencyMath.format(s.minorUnits, currencyCode: currencyCode)).monospacedDigit().amountLine()
                        }
                    }
                    .font(.subheadline)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private var totalLabel: some View {
        VStack(spacing: 2) {
            // Not "Total": categories whose refunds exceed spending aren't slices, so this
            // can differ from the period's Expenses figure.
            Text(Self.centerTitle).font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            Text(CurrencyMath.format(total, currencyCode: currencyCode))
                .font(.headline.monospacedDigit()).minimumScaleFactor(0.6).lineLimit(1)
        }
    }

    private func percent(_ v: Int64) -> String {
        guard total > 0 else { return "—" }
        return (Decimal(v) / Decimal(total)).formatted(.percent.precision(.fractionLength(0)))
    }
}

/// Horizontal bar chart for ranked breakdowns (payment methods, merchants).
struct RankedBarChart: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var barHeight: CGFloat = 17
    let slices: [ChartSlice]
    let currencyCode: String

    var body: some View {
        if dynamicTypeSize.isAccessibilitySize { rows } else { chart }
    }

    /// Names and amounts don't fit beside bars at the accessibility text sizes: each has its own lines, with its bar under it.
    private var rows: some View {
        VStack(alignment: .leading, spacing: 16) {
            ForEach(slices) { s in
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.label)
                    Text(CurrencyMath.format(s.minorUnits, currencyCode: currencyCode)).monospacedDigit().foregroundStyle(Theme.textSecondary).amountLine()
                    Capsule().fill(Theme.color(s.colorIdentifier).gradient)
                        .frame(height: 10)
                        .scaleEffect(x: Self.share(of: s.minorUnits, in: slices), anchor: .leading)
                        .accessibilityHidden(true)
                }
                .font(.subheadline)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
            }
        }
    }

    /// Drawn without Swift Charts: where a chart puts the names of its bars depends on the iOS SDK the app is built with, and
    /// with iOS 27's they sit on the lines between the bars.
    private var chart: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(slices) { s in
                Divider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(s.label).font(.caption).foregroundStyle(Theme.textSecondary).lineLimit(1).padding(.leading, 4)
                    bar(s)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(s.label)
                .accessibilityValue(amount(s))
            }
            Divider()
        }
    }

    /// The bar with its amount after it. Every row keeps room for the widest amount, so the bars share one scale.
    private func bar(_ s: ChartSlice) -> some View {
        HStack(spacing: 8) {
            GeometryReader { space in
                HStack(spacing: 8) {
                    UnevenRoundedRectangle(bottomTrailingRadius: 5, topTrailingRadius: 5)
                        .fill(Theme.color(s.colorIdentifier).gradient)
                        .frame(width: space.size.width * Self.share(of: s.minorUnits, in: slices))
                    amountText(s)
                }
                .frame(height: space.size.height)
            }
            ZStack { ForEach(slices) { amountText($0) } }.hidden()
        }
        .frame(height: barHeight)
    }

    private func amountText(_ s: ChartSlice) -> some View {
        Text(amount(s)).font(.caption.monospacedDigit()).foregroundStyle(Theme.textSecondary).fixedSize()
    }

    private func amount(_ s: ChartSlice) -> String { CurrencyMath.format(s.minorUnits, currencyCode: currencyCode) }

    /// Length of a bar, from 0 to 1. The largest amount has the full length, and no bar is too short to see.
    nonisolated static func share(of minorUnits: Int64, in slices: [ChartSlice]) -> CGFloat {
        let largest = max(1, slices.map(\.minorUnits).max() ?? 1)
        return max(0.02, CGFloat(Double(max(0, minorUnits)) / Double(largest)))
    }
}

/// Collapsible table of the exact values behind a chart (readable alternative for VoiceOver and precise reading).
struct ChartDataTable: View {
    let rows: [(label: String, value: String)]
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ExpandableSection("Show data", isExpanded: $expanded) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    AmountRow(label: row.label, amount: row.value).font(.footnote)
                }
            }
        }
        .font(.footnote)
    }
}
