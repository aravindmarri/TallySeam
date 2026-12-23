import SwiftUI
import SwiftData

// Momentum Phase 10: where Tally Tap captures become drafts and are shown. This runs from the root view, which is on
// screen only while TallySeam is unlocked, so nothing is written or shown before the app lock is passed.

/// New captures to review.
struct TallyTapRoute: Identifiable, Equatable {
    var id = UUID()
    var draftIds: [UUID]
}

extension View {
    /// Saves waiting Tally Tap captures as unconfirmed drafts while TallySeam is unlocked and active, then shows them
    /// when nothing else is on screen. `isIdle` is asked again after waiting for a screen's own sheet to close, because a
    /// task keeps the value it started with.
    func tallyTapCaptureProcessing(mayPresent: Bool, isIdle: @escaping @MainActor () -> Bool) -> some View {
        modifier(TallyTapCaptureProcessor(mayPresent: mayPresent, isIdle: isIdle))
    }
}

struct TallyTapCaptureProcessor: ViewModifier {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Query private var settings: [AppSettings]
    /// Captures that couldn't be saved and were shown as such. Closing the sheet must not bring it back for the same ones.
    @State private var toldAbout: Set<UUID> = []
    let mayPresent: Bool
    let isIdle: @MainActor () -> Bool

    init(mayPresent: Bool, isIdle: @escaping @MainActor () -> Bool) {
        self.mayPresent = mayPresent
        self.isIdle = isIdle
    }

    func body(content: Content) -> some View {
        content.task(id: token) { await process() }
    }

    private var token: Int {
        var h = Hasher()
        h.combine(app.paymentCaptures.waiting.count)
        h.combine(app.paymentCaptures.toReview)
        h.combine(scenePhase == .active)
        h.combine(app.lock.isLocked)
        h.combine(app.onboarding == nil)
        h.combine(mayPresent)
        return h.finalize()
    }

    private func process() async {
        guard TallyTapGate.mayProcess(sceneIsActive: scenePhase == .active, appIsLocked: app.lock.isLocked,
                                      onboardingShowing: app.onboarding != nil) else { return }
        let captures = app.paymentCaptures
        // Captures the action kept on disk (they survive TallySeam being closed before it was unlocked).
        let staged = captures.staging.pending(now: .now)
        for id in captures.adopt(staged) { captures.staging.remove(id: id) }
        if !captures.waiting.isEmpty {
            let lookup = StoreCaptureLookup(context: app.persistence.context, suggester: app.categorySuggester)
            let tapSettings = TallyTapSettings()
            let env = PaymentCaptureEnvironment(
                defaultCurrency: tapSettings.defaultCurrency ?? settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode,
                methods: (try? lookup.paymentMethods()) ?? [], mappings: tapSettings.cardMappings, categories: lookup.categoryOptions(),
                categorySuggestion: { lookup.categorySuggestion(merchant: $0, kind: $1) })
            captures.processWaiting(in: env, drafts: app.inboxDrafts)
        }
        // Saved (or unreadable and dropped): their files go. One that couldn't be saved keeps its file and waits.
        let stillWaiting = Set(captures.waiting.map(\.id))
        for s in staged where !stillWaiting.contains(s.id) { captures.staging.remove(id: s.id) }
        let failed = Set(captures.waiting.filter { $0.failure != nil }.map(\.id))
        guard mayPresent, !captures.toReview.isEmpty || !failed.isSubset(of: toldAbout), await PresentationProbe.uncovered(), isIdle() else { return }
        toldAbout = failed
        app.tallyTap = TallyTapRoute(draftIds: captures.toReview)
    }
}

/// The captures saved since TallySeam was last opened. One capture opens straight into its review.
struct TallyTapCapturesSheet: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    let route: TallyTapRoute
    @State private var path: [TallyTapReviewRequest] = []
    @State private var generation = 0

    init(route: TallyTapRoute) { self.route = route }

    private struct Row: Identifiable {
        var id: UUID
        var draft: InboxDraftRecord?
    }

    private var rows: [Row] {
        _ = generation
        return route.draftIds.map { Row(id: $0, draft: try? app.inboxDrafts.draft(id: $0)) }
    }

    var body: some View {
        NavigationStack(path: $path) {
            BrandList {
                if !route.draftIds.isEmpty {
                    Section {
                        Label(PaymentCaptureResponse.captured.message, systemImage: "checkmark.circle.fill")
                            .font(.headline)
                            .foregroundStyle(Theme.brand)
                    } footer: {
                        Text("Saved as unconfirmed drafts in the Financial Inbox. Nothing is recorded until you confirm each one.")
                    }
                    Section("To Review") {
                        ForEach(rows) { row in rowView(row) }
                    }
                }
                let failed = app.paymentCaptures.waiting.filter { $0.failure != nil }
                if !failed.isEmpty {
                    Section {
                        ForEach(failed) { item in
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Captured \(item.capture.capturedAt.formatted(date: .omitted, time: .shortened))").font(.subheadline.weight(.semibold))
                                Text(item.failure ?? "").font(.caption).foregroundStyle(Theme.textSecondary)
                                Button("Remove", role: .destructive) { app.paymentCaptures.removeWaiting(item.id) }
                                    .buttonStyle(.quiet)
                            }
                        }
                    } header: {
                        Text("Not Saved Yet")
                    } footer: {
                        Text("These wait only until TallySeam closes. They are tried again the next time TallySeam is unlocked.")
                    }
                }
                if let problem = app.paymentCaptures.lastProblem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
            }
            .brandScreen()
            .navigationTitle("Tally Tap")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .navigationDestination(for: TallyTapReviewRequest.self) { request in
                TallyTapReviewView(draftId: request.draftId, onNext: nextAction(after: request.draftId), showsClose: false)
            }
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in generation &+= 1 }
        }
        .onAppear {
            if route.draftIds.count == 1, let only = route.draftIds.first { path = [TallyTapReviewRequest(draftId: only)] }
        }
    }

    @ViewBuilder
    private func rowView(_ row: Row) -> some View {
        if let d = row.draft {
            let state = TallyTapCaptureState.forDraft(amountMinorUnits: d.amountMinorUnits, hasPaymentMethod: d.paymentMethodId != nil)
            NavigationLink(value: TallyTapReviewRequest(draftId: d.id)) {
                HStack(spacing: 12) {
                    Image(systemName: state.systemImage).foregroundStyle(Theme.brand).accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(d.displayTitle).font(.subheadline.weight(.semibold))
                        Text(state.title).font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    if let amount = d.amountMinorUnits {
                        Text(CurrencyMath.format(amount, currencyCode: d.currencyCode)).monospacedDigit()
                    }
                }
                .accessibilityElement(children: .combine)
            }
        } else {
            Label("Recorded or discarded", systemImage: "checkmark.circle").foregroundStyle(Theme.textSecondary)
        }
    }

    /// The next capture in this list still waiting, if any.
    private func nextAction(after id: UUID) -> (() -> Void)? {
        let open = route.draftIds.filter { $0 != id && (try? app.inboxDrafts.draft(id: $0)) != nil }
        guard let next = open.first else { return nil }
        return { path = [TallyTapReviewRequest(draftId: next)] }
    }
}
