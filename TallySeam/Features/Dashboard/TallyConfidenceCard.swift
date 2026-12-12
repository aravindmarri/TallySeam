import SwiftUI
import SwiftData

/// Home's Tally Confidence card. Owns the cached report and recalculates it only when the data,
/// period, currency or day changes (see `TallyConfidenceModel`). Shown inside the app lock like the
/// rest of Home, and it shows counts and percentages only: amounts appear on the detail screen.
///
/// The report is built from a fresh fetch of the main context rather than from Home's query
/// results, so it never reads an object that a save has just deleted.
struct TallyConfidenceSection: View {
    @Environment(AppContainer.self) private var app
    /// Home's query counts, so an insert or delete refreshes even before the save notification arrives.
    let transactionCount: Int
    let statementLineCount: Int
    let period: DateRange
    let periodTitle: String
    let currencyCode: String
    @State private var model = TallyConfidenceModel()

    private var key: TallyConfidenceModel.Key {
        TallyConfidenceModel.Key(generation: model.generation, periodStart: period.start, currencyCode: currencyCode,
                                 day: app.finance.calendar.startOfDay(for: .now), transactionCount: transactionCount,
                                 lineCount: statementLineCount)
    }

    var body: some View {
        TallyConfidenceCard(report: model.report, periodTitle: periodTitle)
            .task(id: key) { refresh(key) }
            // Any save (edit, import, review, delete, backup restore) invalidates the cached report.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in model.generation &+= 1 }
            // A "Not a duplicate" decision in the Financial Inbox changes the outstanding count.
            .onReceive(NotificationCenter.default.publisher(for: FinancialInboxDismissals.didChange)) { _ in model.generation &+= 1 }
    }

    private func refresh(_ key: TallyConfidenceModel.Key) {
        let context = app.persistence.context
        let calendar = app.finance.calendar
        let dismissed = app.inboxDismissals.all
        model.refresh(key: key) {
            try? TallyConfidenceLoader.input(context: context, period: period, today: .now, calendar: calendar, currencyCode: currencyCode,
                                             dismissedDuplicatePairs: dismissed)
        }
    }
}

struct TallyConfidenceCard: View {
    @Environment(AppContainer.self) private var app
    let report: TallyConfidenceReport?
    let periodTitle: String
    @State private var showInfo = false
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            if let report {
                content(report)
                    .transition(.opacity)
            } else {
                ProgressView().frame(maxWidth: .infinity)
                    .accessibilityLabel("Working out Tally Confidence")
            }
        }
        .animation(.default, value: report)
        .card()
        .sheet(isPresented: $showInfo) { TallyConfidenceInfoSheet() }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Label("Tally Confidence", systemImage: "checkmark.seal").font(.headline)
                Text(periodTitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            Button { showInfo = true } label: {
                Image(systemName: "info.circle")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("How Tally Confidence works")
        }
    }

    @ViewBuilder
    private func content(_ r: TallyConfidenceReport) -> some View {
        if r.state == .newUser {
            Text("Add a transaction or import a statement. Tally Confidence then shows how much of what you've recorded is reviewed and reconciled.")
                .font(.subheadline).foregroundStyle(.secondary)
        } else {
            summary(r)
            if r.state == .allReviewed {
                Label("Every record this period has its details, and nothing is waiting for review.", systemImage: "checkmark.circle.fill")
                    .font(.subheadline).foregroundStyle(Theme.income)
            } else if r.outstandingCount > 0 {
                Text(r.outstandingCount == 1 ? "1 item to look at" : "\(r.outstandingCount) items to look at")
                    .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            }
            if !r.recommendations.isEmpty {
                VStack(spacing: 8) {
                    ForEach(r.recommendations) { recommendationRow($0) }
                }
            }
            NavigationLink { TallyConfidenceDetailView(report: r, periodTitle: periodTitle) } label: {
                HStack {
                    Text("How it's calculated").font(.subheadline)
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    @ViewBuilder
    private func summary(_ r: TallyConfidenceReport) -> some View {
        let indicators = VStack(alignment: .leading, spacing: 10) {
            ForEach(r.indicators) { ConfidenceIndicatorRow(indicator: $0) }
        }
        if let a = r.aggregate {
            // Side by side normally; stacked at accessibility text sizes so nothing is truncated.
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 12) {
                    ConfidenceRing(aggregate: a)
                    indicators
                }
            } else {
                HStack(alignment: .center, spacing: 16) {
                    ConfidenceRing(aggregate: a)
                    indicators
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text("Not enough recorded yet for an overall figure.")
                    .font(.subheadline).foregroundStyle(.secondary)
                indicators
            }
        }
    }

    @ViewBuilder
    private func recommendationRow(_ r: ConfidenceRecommendation) -> some View {
        switch r.destination {
        case .statement(let id):
            NavigationLink { StatementDetailView(statementId: id) } label: { ConfidenceRecommendationLabel(recommendation: r) }
                .buttonStyle(.plain)
        case .reconciliationOverview:
            NavigationLink { ReconciliationOverviewView() } label: { ConfidenceRecommendationLabel(recommendation: r) }
                .buttonStyle(.plain)
        case .importStatements, .receiptScanner:
            Button { app.selectedTab = .scan } label: { ConfidenceRecommendationLabel(recommendation: r) }
                .buttonStyle(.plain)
        case .transactions:
            Button { app.selectedTab = .transactions } label: { ConfidenceRecommendationLabel(recommendation: r) }
                .buttonStyle(.plain)
        case .financialInbox:
            Button { app.presentInbox() } label: { ConfidenceRecommendationLabel(recommendation: r) }
                .buttonStyle(.plain)
        }
    }
}

/// The overall figure as a ring. Animates up to its value once; with Reduce Motion it appears at its value.
struct ConfidenceRing: View {
    let aggregate: ConfidenceAggregate
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0
    @ScaledMetric(relativeTo: .title3) private var size: CGFloat = 78

    var body: some View {
        ZStack {
            Circle().stroke(Theme.brand.opacity(0.15), lineWidth: 8)
            Circle()
                .trim(from: 0, to: shown)
                .stroke(Theme.brand, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(aggregate.percent)%").font(.title3.weight(.semibold).monospacedDigit())
                Text("\(aggregate.basedOn.count) of \(aggregate.possibleCount)").font(.caption2).foregroundStyle(.secondary)
            }
            .minimumScaleFactor(0.6)
            .padding(10)
        }
        .frame(width: size, height: size)
        .onAppear { update() }
        .onChange(of: aggregate.percent) { _, _ in update() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tally Confidence \(aggregate.percent) percent")
        .accessibilityValue("Average of \(aggregate.basedOn.count) of \(aggregate.possibleCount) indicators")
    }

    private func update() {
        let target = Double(aggregate.percent) / 100
        if reduceMotion {
            shown = target
        } else {
            withAnimation(.easeOut(duration: 0.7)) { shown = target }
        }
    }
}

struct ConfidenceIndicatorRow: View {
    let indicator: ConfidenceIndicator

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: indicator.systemImage)
                .foregroundStyle(Theme.brand)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(indicator.title).font(.subheadline)
                Text(Self.valueText(indicator.measure)).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let p = indicator.measure.percent {
                Text("\(p)%").font(.subheadline.weight(.semibold).monospacedDigit())
            }
        }
        .accessibilityElement(children: .combine)
    }

    nonisolated static func valueText(_ m: ConfidenceMeasure) -> String {
        switch m {
        case let .measured(n, d): "\(n) of \(d)"
        case .insufficient: "Not enough yet"
        case .notApplicable: "Doesn't apply"
        }
    }
}

struct ConfidenceRecommendationLabel: View {
    let recommendation: ConfidenceRecommendation

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: recommendation.systemImage)
                .font(.body.weight(.medium))
                .foregroundStyle(Theme.brand)
                .frame(width: 28)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(recommendation.title).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                Text(recommendation.detail).font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 12)
        .frame(minHeight: 44)
        .background(Theme.brand.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
