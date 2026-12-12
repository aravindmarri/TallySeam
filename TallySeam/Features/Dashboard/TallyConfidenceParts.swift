import SwiftUI
import SwiftData

// Tally Confidence's parts. Since Momentum Phase 19, Home shows Confidence as one line in the Today card
// (`HomeTodayCard`); the ring, indicators and next steps below appear on `TallyConfidenceDetailView`.

/// A next step, opening the place where it can be done.
struct ConfidenceRecommendationLink: View {
    @Environment(AppContainer.self) private var app
    let recommendation: ConfidenceRecommendation

    var body: some View {
        switch recommendation.destination {
        case .statement(let id):
            NavigationLink { StatementDetailView(statementId: id) } label: { label }
                .buttonStyle(.plain)
        case .reconciliationOverview:
            NavigationLink { ReconciliationOverviewView() } label: { label }
                .buttonStyle(.plain)
        case .importStatements, .receiptScanner:
            Button { app.selectedTab = .scan } label: { label }
                .buttonStyle(.plain)
        case .transactions:
            Button { app.selectedTab = .transactions } label: { label }
                .buttonStyle(.plain)
        case .financialInbox:
            Button { app.presentInbox() } label: { label }
                .buttonStyle(.plain)
        }
    }

    private var label: ConfidenceRecommendationLabel { ConfidenceRecommendationLabel(recommendation: recommendation) }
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
