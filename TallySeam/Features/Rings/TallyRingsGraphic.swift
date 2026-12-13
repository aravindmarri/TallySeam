import SwiftUI

extension TallyRingKind {
    var tint: Color {
        switch self {
        case .dailyReview: Theme.brand
        case .statementReconciliation: Theme.ringStatement
        case .balanceReview: Theme.ringBalance
        }
    }
}

/// Three concentric rings: teal outside, lavender in the middle, gold inside. A ring that isn't
/// measured shows a dashed track and no progress, never an empty or full ring that could be misread.
/// Progress animates only when a value actually changes (and not at all with Reduce Motion).
struct TallyRingsGraphic: View {
    let snapshot: TallyRingSnapshot?
    var size: CGFloat = 96
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var shown: [TallyRingKind: Double] = [:]

    private var lineWidth: CGFloat { max(7, size * 0.11) }

    var body: some View {
        ZStack {
            ForEach(Array(TallyRingKind.allCases.enumerated()), id: \.element) { index, kind in
                ring(kind, inset: CGFloat(index) * (lineWidth + 3))
            }
        }
        .frame(width: size, height: size)
        .onAppear { update(animated: false) }
        .onChange(of: targets) { _, _ in update(animated: true) }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Tally Rings")
        .accessibilityValue(accessibilitySummary)
    }

    private var targets: [Double] {
        TallyRingKind.allCases.map { snapshot?.ring($0)?.ringFraction ?? -1 }
    }

    private func ring(_ kind: TallyRingKind, inset: CGFloat) -> some View {
        let progress = snapshot?.ring(kind)
        let measured = progress?.availability.isMeasured ?? false
        let trackOpacity = contrast == .increased ? 0.35 : 0.18
        return ZStack {
            if measured {
                Circle().stroke(kind.tint.opacity(trackOpacity), lineWidth: lineWidth)
            } else {
                Circle().stroke(kind.tint.opacity(trackOpacity), style: StrokeStyle(lineWidth: lineWidth * 0.45, dash: [3, 4]))
            }
            Circle()
                .trim(from: 0, to: shown[kind] ?? 0)
                .stroke(kind.tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .padding(inset + lineWidth / 2)
    }

    private func update(animated: Bool) {
        var next: [TallyRingKind: Double] = [:]
        for kind in TallyRingKind.allCases { next[kind] = snapshot?.ring(kind)?.ringFraction ?? 0 }
        if animated && !reduceMotion {
            withAnimation(.easeOut(duration: 0.6)) { shown = next }
        } else {
            shown = next
        }
    }

    private var accessibilitySummary: String {
        guard let snapshot else { return "Loading" }
        return snapshot.rings.map { "\($0.kind.title): \($0.accessibilityValue)" }.joined(separator: ". ")
    }
}

/// A ring's icon, name and progress in words, so nothing depends on colour.
struct TallyRingLegendRow: View {
    let progress: TallyRingProgress
    var showsChevron = false

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: progress.kind.systemImage)
                .font(.subheadline)
                .foregroundStyle(progress.kind.tint)
                .frame(width: 22)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(progress.kind.title).font(.subheadline.weight(.medium))
                Text(progress.availability.reason ?? progress.summary)
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            if progress.isComplete {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(progress.kind.tint).accessibilityHidden(true)
            }
            if showsChevron {
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .frame(minHeight: 36)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(progress.kind.title)
        .accessibilityValue(progress.accessibilityValue)
    }
}

/// One ring on its own, for the ring detail screen.
struct TallySingleRing: View {
    let progress: TallyRingProgress
    var size: CGFloat = 120
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        ZStack {
            if progress.availability.isMeasured {
                Circle().stroke(progress.kind.tint.opacity(0.18), lineWidth: 14)
            } else {
                Circle().stroke(progress.kind.tint.opacity(0.25), style: StrokeStyle(lineWidth: 6, dash: [3, 5]))
            }
            Circle().trim(from: 0, to: shown)
                .stroke(progress.kind.tint, style: StrokeStyle(lineWidth: 14, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Image(systemName: progress.kind.systemImage).foregroundStyle(progress.kind.tint).accessibilityHidden(true)
                if progress.availability.isMeasured {
                    Text("\(progress.completed) of \(progress.total)").font(.headline.monospacedDigit())
                } else {
                    Text("—").font(.headline)
                }
            }
            .minimumScaleFactor(0.6)
        }
        .frame(width: size, height: size)
        .onAppear { shown = progress.ringFraction ?? 0 }
        .onChange(of: progress.ringFraction) { _, value in
            if reduceMotion { shown = value ?? 0 } else { withAnimation(.easeOut(duration: 0.6)) { shown = value ?? 0 } }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(progress.kind.title)
        .accessibilityValue(progress.accessibilityValue)
    }
}
