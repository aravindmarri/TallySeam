import SwiftUI
import Charts

extension View {
    /// A chart's height. At the accessibility text sizes it is taller and its scale has fewer amounts, so they don't run
    /// into each other.
    func chartFrame(height: CGFloat) -> some View { modifier(ChartFrame(height: height)) }

    /// Months under a chart. At the accessibility text sizes "Dec" was cut to "D…", so there the first and the last month are
    /// written under it in full.
    func chartMonths<Axis: AxisContent>(_ months: [Date], @AxisContentBuilder axis: @escaping () -> Axis) -> some View {
        modifier(ChartMonths(months: months, axis: axis))
    }
}

private struct ChartMonths<Axis: AxisContent>: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let months: [Date]
    let axis: () -> Axis

    func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                content.chartXAxis(.hidden)
                if let first = months.min(), let last = months.max() {
                    Text(ChartMonthWords.range(first, last)).font(.caption).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        } else {
            content.chartXAxis(content: axis)
        }
    }
}

private struct ChartFrame: ViewModifier {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let height: CGFloat

    func body(content: Content) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            content
                .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) }
                .frame(height: height * 1.7)
        } else {
            content.frame(height: height)
        }
    }
}

/// Side-by-side income and expense bars per month.
struct MonthlyCashFlowChart: View {
    let flows: [MonthlyFlow]
    let currencyCode: String
    /// Leaves out everything income can be read from: its bars, the scale they set, the net and the table's column.
    var hidesIncome = false
    /// Months that haven't started and have nothing recorded: their place stays empty, with no bar and no zero.
    var notYet: Set<Date> = []
    @State private var selectedMonth: Date?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiatesWithoutColor

    private struct Bar: Identifiable {
        let month: Date
        let series: String
        let minorUnits: Int64
        var id: String { "\(month.timeIntervalSince1970)-\(series)" }
    }

    private var bars: [Bar] {
        flows.filter { !notYet.contains($0.monthStart) }.flatMap {
            hidesIncome ? [Bar(month: $0.monthStart, series: "Expenses", minorUnits: $0.expenseMinorUnits)] :
            [Bar(month: $0.monthStart, series: "Income", minorUnits: $0.incomeMinorUnits),
             Bar(month: $0.monthStart, series: "Expenses", minorUnits: $0.expenseMinorUnits)]
        }
    }

    private var selectedFlow: MonthlyFlow? {
        guard let selectedMonth else { return nil }
        let cal = Calendar.current
        return flows.first { cal.isDate($0.monthStart, equalTo: selectedMonth, toGranularity: .month) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart(bars) { b in
                if differentiatesWithoutColor && !hidesIncome {
                    // The green and the red are equally dark, so each bar has its sign too.
                    bar(b).annotation(position: .top, spacing: 1) {
                        Text(b.series == "Income" ? "+" : "−").font(.caption2.weight(.bold)).foregroundStyle(Theme.textPrimary)
                            .dynamicTypeSize(...DynamicTypeSize.large)
                            .accessibilityHidden(true)
                    }
                } else {
                    bar(b)
                }
            }
            .chartForegroundStyleScale(domain: hidesIncome ? ["Expenses"] : ["Income", "Expenses"],
                                       range: hidesIncome ? [Theme.expense] : [Theme.income, Theme.expense])
            // Every month keeps its place, also one without a bar.
            .chartXScale(domain: domain)
            .chartXAxis {
                if dynamicTypeSize.isAccessibilitySize && flows.count > 6 {
                    // A year of letters doesn't fit at the largest text sizes: every third month, under its own bars.
                    AxisMarks(values: everyThirdMonth) { _ in
                        AxisValueLabel(format: .dateTime.month(.narrow), anchor: .top)
                    }
                } else {
                    AxisMarks(values: .stride(by: .month)) { _ in
                        AxisValueLabel(format: .dateTime.month(.narrow), centered: true)
                    }
                }
            }
            .chartXSelection(value: $selectedMonth)
            .chartFrame(height: 200)
            // Over the chart, not above it: the bars stay under the finger and nothing on the screen moves.
            .overlay(alignment: .top) { selection }

            ChartDataTable(rows: Self.tableRows(flows, currencyCode: currencyCode, hidesIncome: hidesIncome, notYet: notYet))
        }
    }

    private func bar(_ b: Bar) -> some ChartContent {
        BarMark(x: .value("Month", b.month, unit: .month),
                y: .value("Amount", CurrencyMath.plotValue(b.minorUnits, currencyCode: currencyCode)))
            .position(by: .value("Series", b.series))
            .foregroundStyle(by: .value("Series", b.series))
            .cornerRadius(4)
            .opacity(selectedMonth == nil || Calendar.current.isDate(b.month, equalTo: selectedMonth!, toGranularity: .month) ? 1 : 0.35)
            .accessibilityLabel("\(b.month.formatted(.dateTime.month(.wide).year())) \(b.series)")
            .accessibilityValue(CurrencyMath.format(b.minorUnits, currencyCode: currencyCode))
    }

    @ViewBuilder
    private var selection: some View {
        if let f = selectedFlow {
            let shape = RoundedRectangle.tally(Radius.field)
            Text(selectionText(f))
                .font(.subheadline.weight(.medium)).multilineTextAlignment(.center)
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Theme.elevated, in: shape)
                .overlay { shape.strokeBorder(Theme.divider, lineWidth: 1) }
                .allowsHitTesting(false)
        }
    }

    /// From the first month's first day to the last month's end.
    private var domain: ClosedRange<Date> {
        let cal = Calendar.current
        let first = flows.first?.monthStart ?? .now
        return first...max(first, cal.monthRange(containing: flows.last?.monthStart ?? first).end)
    }

    /// The middle of every third month, where a label stands under that month's bars.
    private var everyThirdMonth: [Date] {
        flows.enumerated().filter { $0.offset % 3 == 0 }.map { $0.element.monthStart.addingTimeInterval(15 * 86_400) }
    }

    private func selectionText(_ f: MonthlyFlow) -> String {
        let month = f.monthStart.formatted(.dateTime.month(.wide).year())
        if notYet.contains(f.monthStart) { return "\(month): nothing recorded yet" }
        if hidesIncome { return "\(month): expenses \(CurrencyMath.format(f.expenseMinorUnits, currencyCode: currencyCode))" }
        return "\(month): net \(CurrencyMath.format(f.netMinorUnits, currencyCode: currencyCode))"
    }

    static func tableRows(_ flows: [MonthlyFlow], currencyCode: String, hidesIncome: Bool,
                          notYet: Set<Date> = []) -> [(label: String, value: String)] {
        flows.map { f in
            if notYet.contains(f.monthStart) {
                return (label: f.monthStart.formatted(.dateTime.month(.abbreviated).year()), value: "Nothing yet")
            }
            let expenses = "−\(CurrencyMath.format(f.expenseMinorUnits, currencyCode: currencyCode))"
            let value = hidesIncome ? expenses : "+\(CurrencyMath.format(f.incomeMinorUnits, currencyCode: currencyCode))  \(expenses)"
            return (label: f.monthStart.formatted(.dateTime.month(.abbreviated).year()), value: value)
        }
    }
}

/// Daily spending trend as a line over a soft area.
struct DailySpendingChart: View {
    let days: [DailyTotal]
    let currencyCode: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Chart(days) { d in
                AreaMark(x: .value("Day", d.day, unit: .day),
                         y: .value("Spent", CurrencyMath.plotValue(d.minorUnits, currencyCode: currencyCode)))
                    .foregroundStyle(Theme.expense.opacity(0.15).gradient)
                    .interpolationMethod(.monotone)
                LineMark(x: .value("Day", d.day, unit: .day),
                         y: .value("Spent", CurrencyMath.plotValue(d.minorUnits, currencyCode: currencyCode)))
                    .foregroundStyle(Theme.expense)
                    .interpolationMethod(.monotone)
                    .accessibilityLabel(d.day.formatted(date: .abbreviated, time: .omitted))
                    .accessibilityValue(CurrencyMath.format(d.minorUnits, currencyCode: currencyCode))
            }
            .chartFrame(height: 160)

            ChartDataTable(rows: days.filter { $0.minorUnits != 0 }.map {
                ($0.day.formatted(date: .abbreviated, time: .omitted), CurrencyMath.format($0.minorUnits, currencyCode: currencyCode))
            })
        }
    }
}
