import SwiftUI
import SwiftData

/// How each Tally Confidence indicator was worked out, with every numerator and denominator.
struct TallyConfidenceDetailView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let report: TallyConfidenceReport
    let periodTitle: String
    @State private var showInfo = false

    var body: some View {
        BrandList {
            overviewSection
            nextStepsSection
            ForEach(report.indicators) { indicatorSection($0) }
            recordsSection
            statementsSection
            balancesSection
            // Shown apart from the indicators above and never part of the overall figure.
            DailyReviewConfidenceSection(period: report.period)
            FinancialInboxConfidenceSection()
            limitsSection
        }
        .brandScreen()
        .navigationTitle("Tally Confidence")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { showInfo = true } label: { Label("How Tally Confidence Works", systemImage: "info.circle") }
                    .accessibilityLabel("How Tally Confidence works")
            }
        }
        .sheet(isPresented: $showInfo) { TallyConfidenceInfoSheet() }
    }

    /// What to look at next, most important first (on Home's card until Phase 19).
    @ViewBuilder
    private var nextStepsSection: some View {
        if report.state == .allReviewed {
            Section {
                Label("Every record this period has its details, and nothing is waiting for review.", systemImage: "checkmark.circle.fill")
                    .font(.subheadline).foregroundStyle(Theme.income)
            }
        } else if !report.recommendations.isEmpty {
            Section {
                ForEach(report.recommendations) { ConfidenceRecommendationLink(recommendation: $0) }
            } header: {
                Text("Next steps")
            } footer: {
                if report.outstandingCount > 0 {
                    Text(report.outstandingCount == 1 ? "1 item to look at in all." : "\(report.outstandingCount) items to look at in all.")
                }
            }
        }
    }

    private var overviewSection: some View {
        Section {
            if let a = report.aggregate {
                // Beside the ring there is no room for the word at the largest text sizes: it broke into "Over" and "all".
                let layout = dynamicTypeSize.isAccessibilitySize
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12)) : AnyLayout(HStackLayout(spacing: 16))
                layout {
                    ConfidenceRing(aggregate: a).accessibilityHidden(true)
                    AdaptiveRow {
                        Text("Overall")
                    } trailing: {
                        Text("\(a.percent)%").foregroundStyle(Theme.textSecondary)
                    }
                    .font(.headline)
                    .accessibilityElement(children: .combine)
                }
                Text("The average of the \(a.basedOn.count) of \(a.possibleCount) indicators that could be measured for \(periodTitle), rounded down. Indicators that don't apply, or don't have enough records yet, are left out instead of counting as zero or as complete.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            } else {
                Text("There isn't enough recorded for \(periodTitle) to give an overall figure. Nothing is shown rather than a number that would mean little.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        } header: {
            Text(periodTitle)
        }
    }

    private func indicatorSection(_ i: ConfidenceIndicator) -> some View {
        Section {
            switch i.measure {
            case let .measured(n, d):
                LabeledContent(i.title, value: i.measure.percent.map { "\($0)%" } ?? "")
                LabeledContent("Counted", value: "\(n)")
                Text(Self.sentence(i.numeratorLabel)).font(.caption).foregroundStyle(Theme.textSecondary)
                LabeledContent("Out of", value: "\(d)")
                Text(Self.sentence(i.denominatorLabel)).font(.caption).foregroundStyle(Theme.textSecondary)
            case .insufficient(let why):
                LabeledContent(i.title, value: "Not enough yet")
                Text(why).font(.footnote).foregroundStyle(Theme.textSecondary)
            case .notApplicable(let why):
                LabeledContent(i.title, value: "Doesn't apply")
                Text(why).font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        } header: {
            Label(i.title, systemImage: i.systemImage)
        } footer: {
            Text(i.explanation)
        }
    }

    private var recordsSection: some View {
        let r = report.records
        return Section {
            LabeledContent("Transactions this period", value: "\(r.totalRecords)")
            LabeledContent("Confirmed by a statement", value: "\(r.statementSupported)")
            LabeledContent("Not confirmed by a statement", value: "\(r.notStatementSupported)")
            if r.missingCategory > 0 { LabeledContent("Missing a category", value: "\(r.missingCategory)") }
            if r.withoutAccount > 0 { LabeledContent("No account chosen (optional)", value: "\(r.withoutAccount)") }
            if r.invalidAmount > 0 { LabeledContent("Amount needs checking", value: "\(r.invalidAmount)") }
            if r.pendingReceipts > 0 { LabeledContent("Receipts waiting for review", value: "\(r.pendingReceipts)") }
            if r.possibleDuplicates > 0 { LabeledContent("Possible duplicates", value: "\(r.possibleDuplicates)") }
        } header: {
            Text("Your records")
        } footer: {
            Text("Cash and hand-entered transactions usually aren't on a statement, and that's fine. Being confirmed by a statement means a line on your own imported statement matches it; TallySeam never contacts a bank.")
        }
    }

    @ViewBuilder
    private var statementsSection: some View {
        let s = report.statements
        if s.hasAnyStatements {
            Section {
                LabeledContent("Lines matched (confirmed or added)", value: "\(s.confirmedLines)")
                LabeledContent("Lines skipped (reviewed, not matched)", value: "\(s.skippedLines)")
                LabeledContent("Lines still open", value: "\(s.openLines)")
                if s.brokenLinks > 0 { LabeledContent("Matched to a deleted transaction", value: "\(s.brokenLinks)") }
                if s.pendingLinesExcluded > 0 { LabeledContent("Pending lines (not counted)", value: "\(s.pendingLinesExcluded)") }
                if s.statementsInPeriod > 0 {
                    LabeledContent("Statement balances that add up", value: "\(s.balanceVerified) of \(s.statementsInPeriod)")
                    if s.balanceDifferences > 0 { LabeledContent("With differences", value: "\(s.balanceDifferences)") }
                    if s.balanceUnproven > 0 { LabeledContent("Not enough to prove", value: "\(s.balanceUnproven)") }
                }
                if let p = s.spendingPercent {
                    LabeledContent("Recorded spending matched", value: "\(p)%")
                    LabeledContent("Matched", value: CurrencyMath.format(s.spending.verifiedMinorUnits, currencyCode: report.currencyCode))
                    LabeledContent("Not matched", value: CurrencyMath.format(s.spending.unverifiedMinorUnits, currencyCode: report.currencyCode))
                }
                if s.otherCurrencyExpenses > 0 {
                    Text("\(s.otherCurrencyExpenses) expenses in other currencies aren't included in the \(report.currencyCode) figures.")
                        .font(.caption).foregroundStyle(Theme.textSecondary)
                }
                NavigationLink("Open Reconciliation") { ReconciliationOverviewView() }
            } header: {
                Text("Statements")
            } footer: {
                Text("A matched line shows a transaction appears on your statement. A statement whose balance adds up shows nothing was missed when it was read. They're counted separately. \"Recorded spending matched\" is a share of the spending you've recorded, not of everything you actually spent.")
            }
        }
    }

    private var balancesSection: some View {
        let b = report.balances
        return Section {
            if b.accounts.isEmpty {
                Text("No bank or card accounts added.").foregroundStyle(Theme.textSecondary)
            }
            ForEach(b.accounts) { a in
                LabeledContent(a.name, value: Self.stateText(a.state))
            }
            if let last = b.latestConfirmedDate {
                LabeledContent("Latest statement that adds up", value: last.formatted(date: .abbreviated, time: .omitted))
            }
            if let checkIn = b.latestCheckIn {
                LabeledContent("Latest monthly check-in", value: checkIn.formatted(date: .abbreviated, time: .omitted))
            }
        } header: {
            Text("Latest statement per account")
        } footer: {
            Text("Each account's most recent imported statement, checked today for age. A statement that adds up shows nothing was missed when it was read; it isn't your current balance, because later activity may not be imported. The monthly check-in records your balances together, so it isn't matched to individual accounts.")
        }
    }

    private var limitsSection: some View {
        Section {
            Text("Tally Confidence is about your records, not your finances. It isn't a credit score or a rating, and it doesn't look at how much you earn, spend, owe or save.")
            Text("It can only see what's in TallySeam. It can't know about transactions that were never recorded or imported.")
            Text("It's worked out on this iPhone from your records each time, and nothing about it is stored or sent anywhere.")
        } header: {
            Text("What this is and isn't")
        }
        .font(.footnote)
    }

    /// "transactions in this period" → "Transactions in this period".
    static func sentence(_ s: String) -> String { s.prefix(1).uppercased() + String(s.dropFirst()) }

    static func stateText(_ s: AccountBalanceState) -> String {
        switch s {
        case .confirmed(let d): "Adds up · \(d.formatted(date: .abbreviated, time: .omitted))"
        case .needsReview(let d, let v): "\(v == .differences ? "Differences" : "Not proven") · \(d.formatted(date: .abbreviated, time: .omitted))"
        case .stale(let d): "Older statement · \(d.formatted(date: .abbreviated, time: .omitted))"
        case .noStatement: "No statement yet"
        }
    }
}

/// The explanation behind the info button.
struct TallyConfidenceInfoSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    Text("Tally Confidence shows how much of what you've recorded has been reviewed and reconciled, and what you could look at next.")
                    item("list.bullet.clipboard", "Records complete",
                         "Transactions in this period with a valid amount and, for income and expenses, a category.")
                    item("doc.text.magnifyingglass", "Statement lines reviewed",
                         "Lines on your imported statements that you've decided on: confirmed, added or skipped. Skipped lines count as reviewed, never as matched.")
                    item("building.columns", "Recent statements add up",
                         "Accounts whose latest statement adds up exactly to the balance printed on it and is recent. It checks the statement, not your balance today.")
                    Text("The overall figure is the average of the indicators that apply to you. If you don't import statements, those indicators are simply left out. With too few records, no figure is shown.")
                    Text("It isn't a credit score or a judgement of your finances, and it can't know about anything you haven't recorded. It's worked out on this iPhone and never leaves it.")
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding()
            }
            .readableWidth()
            .brandScreen()
            .navigationTitle("About Tally Confidence")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func item(_ symbol: String, _ title: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(Theme.brand).frame(minWidth: 24).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(text).foregroundStyle(Theme.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The Financial Inbox from Tally Confidence (Phase 5). Information and a way in only: the inbox is
/// never part of any indicator or the overall figure, and unfinished entries are never records.
struct FinancialInboxConfidenceSection: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var inbox = FinancialInboxModel()

    var body: some View {
        Section {
            if let s = inbox.snapshot?.summary {
                NavigationLink { FinancialInboxView() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.headline)
                        if let detail = s.detail { Text(detail).font(.caption).foregroundStyle(Theme.textSecondary) }
                    }
                }
            } else {
                ProgressView()
            }
        } header: {
            Text("Financial Inbox")
        } footer: {
            Text("Receipts waiting and possible duplicates also appear under Your records as things to look at; they don't change any percentage. Files picked this session and unfinished entries aren't records, so they never change a figure here.")
        }
        .task(id: inbox.key(app)) { inbox.refresh(app: app) }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in inbox.generation &+= 1 }
    }
}
