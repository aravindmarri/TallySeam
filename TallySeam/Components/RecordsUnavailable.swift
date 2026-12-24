import SwiftData
import SwiftUI

/// Whether the records behind a screen's figures could all be read. A list that couldn't be read is empty, exactly like one
/// with nothing in it, and a total or an allowance from it would be wrong.
enum RecordsRead {
    static func failed(_ errors: (any Error)?...) -> Bool {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains(simulatesFailureArgument) { return true }
        #endif
        return errors.contains { $0 != nil }
    }

    #if DEBUG
    /// Shows the screens as they are when the store can't be read, for the UI tests.
    static let simulatesFailureArgument = "--tallyseam-unreadable-records"
    #endif
}

private struct ReadAgainKey: EnvironmentKey {
    static let defaultValue: @MainActor @Sendable () -> Void = {}
}

extension EnvironmentValues {
    /// Reads the screen's records again.
    var readAgain: @MainActor @Sendable () -> Void {
        get { self[ReadAgainKey.self] }
        set { self[ReadAgainKey.self] = newValue }
    }
}

/// Lets the screens inside read their records again: a query that failed doesn't try by itself. Only the part shown while the
/// records can't be read asks for it, so nothing that works is ever built anew.
struct ReadsAgain<Content: View>: View {
    @State private var attempt = 0
    private let content: Content

    init(@ViewBuilder content: () -> Content) { self.content = content() }

    var body: some View {
        content
            .id(attempt)
            .environment(\.readAgain) { attempt += 1 }
    }
}

/// Takes the place of every figure that needs records which can't be read. It tries again by itself, when TallySeam comes
/// back and every 15 seconds, and goes as soon as they can be read.
struct RecordsUnavailableCard: View {
    @Environment(\.readAgain) private var readAgain
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NoticeCard(.warning, title: "Your Records Can't Be Read Right Now",
                   text: "Totals and your Daily Allowance are left out, because they would be wrong. Your records weren't changed.") {
            Button { readAgain() } label: { Label("Try Again", systemImage: "arrow.clockwise") }
                .buttonStyle(.tally(.primary))
                .accessibilityIdentifier("records.retry")
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { readAgain() } }
        .task {
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled { readAgain() }
        }
    }
}

extension View {
    /// Shows this screen, or in its place that the records it needs can't be read.
    @ViewBuilder
    func unavailable(when failed: Bool) -> some View {
        if failed {
            ScrollView { RecordsUnavailableCard().padding() }.brandScreen()
        } else {
            self
        }
    }
}
