import SwiftUI
import SwiftData

/// Daily review coverage on the Tally Confidence detail screen: a separate, user-declared indicator.
/// It is never part of the overall Tally Confidence figure (the Phase 1 formula is unchanged), and
/// a reviewed day never makes a transaction bank-verified.
struct DailyReviewConfidenceSection: View {
    @Environment(AppContainer.self) private var app
    let period: DateRange
    @State private var coverage: DailyReviewCoverage?

    var body: some View {
        Section {
            if let c = coverage {
                switch c.measure {
                case .measured:
                    LabeledContent("Days reviewed", value: "\(c.reviewedDays) of \(c.eligibleDays)")
                    if c.noActivityDays > 0 { LabeledContent("No activity declared", value: "\(c.noActivityDays)") }
                    if c.noSpendingDays > 0 { LabeledContent("No spending declared", value: "\(c.noSpendingDays)") }
                    if c.needsAnotherReviewDays > 0 { LabeledContent("Changed after review", value: "\(c.needsAnotherReviewDays)") }
                case .insufficient(let why), .notApplicable(let why):
                    Text(why).foregroundStyle(Theme.textSecondary)
                }
            } else {
                ProgressView()
            }
        } header: {
            Text("Your daily reviews")
        } footer: {
            Text("Days you closed with Daily Tally. This is your own confirmation, not evidence from a bank: it's shown separately and doesn't change the overall figure above. Record details, statement lines and statement balances are measured on their own.")
        }
        .task(id: period) { load() }
    }

    private func load() {
        let calendar = app.finance.calendar
        let today = DayKey(.now, calendar: calendar)
        let first = DayKey(period.start, calendar: calendar)
        let last = min(DayKey(period.end.addingTimeInterval(-1), calendar: calendar), today)
        guard first <= last else {
            coverage = DailyReviewCoverage(states: [])
            return
        }
        let summaries = (try? app.dailyReviews.summaries(from: first, through: last, today: today, calendar: calendar)) ?? [:]
        coverage = DailyReviewCoverage(states: summaries.values.map(\.state))
    }
}
