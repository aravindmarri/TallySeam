import SwiftUI

/// One comparison of a statement with the person's transactions, and how far it is. The work runs away from the main actor,
/// so the screen keeps answering, and Cancel stops it before anything is saved.
@MainActor
@Observable
final class StatementMatchingRun {
    typealias Work = @MainActor (_ progress: @escaping @Sendable (Double) -> Void) async throws -> Void

    /// From 0 to 1, or nil when nothing is running.
    private(set) var progress: Double?
    @ObservationIgnored private var task: Task<Void, Never>?

    var isRunning: Bool { progress != nil }

    /// Does nothing while another run is under way, so tapping twice never starts two. `failed` isn't called for a run that
    /// was cancelled.
    func start(_ work: @escaping Work, failed: @escaping @MainActor (any Error) -> Void) {
        guard !isRunning else { return }
        progress = 0
        let (steps, continuation) = AsyncStream.makeStream(of: Double.self, bufferingPolicy: .bufferingNewest(1))
        let reading = Task { @MainActor [weak self] in
            for await step in steps where self?.progress != nil { self?.progress = max(self?.progress ?? 0, step) }
        }
        task = Task { @MainActor [weak self] in
            var problem: (any Error)?
            do { try await work { continuation.yield($0) } } catch { problem = error }
            continuation.finish()
            reading.cancel()
            self?.progress = nil
            self?.task = nil
            if let problem, !(problem is CancellationError) { failed(problem) }
        }
    }

    func cancel() { task?.cancel() }

    /// For tests: returns when the run is over.
    func finished() async { await task?.value }
}

extension View {
    /// Covers the screen with the progress of a run and a way to stop it. Nothing underneath can be changed meanwhile.
    func matchingProgress(_ run: StatementMatchingRun) -> some View {
        overlay {
            if let progress = run.progress {
                ZStack {
                    Color.black.opacity(0.25).ignoresSafeArea()
                    ScrollView {
                        VStack(spacing: 16) {
                            ProgressView(value: progress) { Text("Comparing with Your Transactions").font(.headline) }
                                .tint(Theme.brand)
                            Text("Nothing is saved until this is done.").font(.subheadline).foregroundStyle(Theme.textSecondary)
                            Button("Cancel", role: .cancel) { run.cancel() }
                                .buttonStyle(.tally(.secondary))
                                .accessibilityIdentifier("matching.cancel")
                        }
                        .card()
                        .padding(Space.m)
                    }
                    .scrollBounceBehavior(.basedOnSize)
                    .defaultScrollAnchor(.center)
                }
                .accessibilityAddTraits(.isModal)
            }
        }
        .onDisappear { run.cancel() }
    }
}
