import SwiftUI
import SwiftData

/// Keeps the statement follow-ups in step with the records: after an import, a review, a deletion or a restored backup, when
/// a file is shared with TallySeam or opened, and when a new day starts.
private struct StatementFollowUpRefresh: ViewModifier {
    @Environment(AppContainer.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    @Query private var accounts: [FinancialAccount]
    @Query private var statements: [ImportedStatement]
    @Query private var lines: [StatementTransaction]

    private var fingerprint: Int {
        var h = Hasher()
        for a in accounts { h.combine(a.id); h.combine(a.nickname) }
        for s in statements { h.combine(s.id); h.combine(s.accountId); h.combine(s.periodEnd); h.combine(s.reconciliationStatus) }
        for l in lines { h.combine(l.id); h.combine(l.status) }
        for f in app.sharedItems.waiting { h.combine(f.id) }
        return h.finalize()
    }

    func body(content: Content) -> some View {
        content
            .task(id: fingerprint) { refresh() }
            .onChange(of: scenePhase) { _, phase in if phase == .active { refresh() } }
            .onPossibleNewDay { refresh() }
    }

    private func refresh() {
        let before = app.statementFollowUps.version
        app.statementFollowUps.refresh()
        if app.statementFollowUps.version != before { app.dailyReminders.refresh() }
    }
}

extension View {
    func statementFollowUpRefresh() -> some View { modifier(StatementFollowUpRefresh()) }
}
