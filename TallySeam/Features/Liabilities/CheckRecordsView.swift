import SwiftUI

// Loans & Debts › Check Records. The screen says what is being checked, what agrees and what doesn't, and opens the
// records a finding is about. It has no button that changes anything, and it never shows an amount.

struct CheckRecordsView: View {
    @Environment(AppContainer.self) private var app
    @State private var model = CheckRecordsModel()
    /// The finding that is open. It belongs to the screen and not to its row, so it stays open when a correction made from
    /// it takes the row away.
    @State private var opened: LoanRecordIssue?

    var body: some View {
        BrandList {
            switch model.phase {
            case .checking: CheckingSection(step: model.step)
            case .failed: failedSection
            case .finished(let report): results(report)
            }
        }
        .motion(.content, value: model.phase)
        .brandScreen()
        .navigationTitle("Check Records")
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $opened) { RecordIssueView(issue: $0, model: model, check: check) }
        // Also when coming back from a record, where something may have been corrected.
        .task { await model.appeared(check) }
        .onChange(of: model.finishedCount) { AccessibilityNotification.Announcement(spokenResult).post() }
    }

    private var check: CheckRecordsModel.Check {
        #if DEBUG
        if let staged = DemoRecords.requested?.stagedCheck { return staged }
        #endif
        let container = app.persistence.container, calendar = app.finance.calendar
        return { onStep in try LoanRecordCheck.run(container: container, calendar: calendar, now: .now, onStep: onStep) }
    }

    private var spokenResult: String {
        guard let r = model.report else { return "Your records couldn't be checked." }
        return "\(CheckRecordsText.headline(r)). \(CheckRecordsText.detail(r))"
    }

    private func runAgainButton(_ title: String) -> some View {
        Button { Task { await model.run(check) } } label: {
            Label(title, systemImage: "arrow.clockwise").frame(maxWidth: .infinity, minHeight: Theme.minTapTarget, alignment: .leading)
        }
        .accessibilityIdentifier("checkRecords.runAgain")
    }

    // MARK: Results

    @ViewBuilder
    private func results(_ r: LoanRecordReport) -> some View {
        let isCalm = r.problems.isEmpty
        Section {
            ResultHeader(symbol: r.isAllGood ? "checkmark.seal.fill" : isCalm ? "eye.fill" : "exclamationmark.triangle.fill",
                         tint: r.isAllGood ? Theme.success : isCalm ? Theme.brand : Theme.warning,
                         title: CheckRecordsText.headline(r), message: CheckRecordsText.detail(r))
            LabeledContent("Last checked", value: r.checkedAt.formatted(date: .abbreviated, time: .shortened))
            runAgainButton("Run Again")
        } footer: {
            Text(CheckRecordsText.readsOnly)
        }
        ForEach(LoanRecordCheckArea.allCases) { area in
            let issues = r.issues(in: area)
            if !issues.isEmpty {
                Section {
                    ForEach(issues) { issue in
                        Button { opened = issue } label: { RecordIssueRow(issue: issue) }
                            .accessibilityIdentifier("checkRecords.issue.\(issue.kind.rawValue)")
                    }
                } header: {
                    Label(area.title, systemImage: area.symbol)
                }
            }
        }
        if !r.checked.isEmpty || !r.isAllGood { areasSection(r) }
        if r.fromNewerVersion > 0 {
            Section { Label(CheckRecordsText.newerVersion(r.fromNewerVersion), systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.textSecondary) }
        }
    }

    /// The parts with nothing to report, so it is clear what was looked at.
    @ViewBuilder
    private func areasSection(_ r: LoanRecordReport) -> some View {
        let agreeing = LoanRecordCheckArea.allCases.filter { r.issues(in: $0).isEmpty }
        if !agreeing.isEmpty {
            Section(r.isAllGood ? "What Was Checked" : "What Agrees") {
                ForEach(agreeing) { area in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(area.title)
                            Text(area.promise).font(.footnote).foregroundStyle(Theme.textSecondary)
                        }
                    } icon: {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.success)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityValue("Agrees")
                }
            }
        }
    }

    private var failedSection: some View {
        Section {
            ResultHeader(symbol: "xmark.octagon.fill", tint: Theme.destructive, title: "Your records couldn't be checked",
                         message: "TallySeam couldn't read them just now. Nothing was changed. Try again, and if it keeps happening, close and reopen TallySeam.")
            runAgainButton("Try Again")
        } footer: {
            Text(CheckRecordsText.readsOnly)
        }
    }
}

/// What the running check is doing.
private struct CheckingSection: View {
    let step: LoanRecordCheck.Step

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 12) {
                Text("Checking your records").font(.headline).accessibilityAddTraits(.isHeader)
                ProgressView(value: step.fractionDone) {
                    Text(step.title).font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                .tint(Theme.brand)
                .motion(.chart, value: step)
            }
            .padding(.vertical, 8)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.updatesFrequently)
            .accessibilityIdentifier("checkRecords.progress")
        } footer: {
            Text(CheckRecordsText.readsOnly)
        }
    }
}

/// The outcome in one line and a sentence. The symbol goes above the words at the accessibility text sizes.
private struct ResultHeader: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let symbol: String
    let tint: Color
    let title: String
    let message: String

    var body: some View {
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .top, spacing: 16))
        layout {
            Image(systemName: symbol).font(.largeTitle).foregroundStyle(tint).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.title3.weight(.semibold))
                Text(message).font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 8)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
        .accessibilityIdentifier("checkRecords.result")
    }
}

private struct RecordIssueRow: View {
    let issue: LoanRecordIssue

    var body: some View {
        HStack(spacing: 12) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(issue.kind.title).foregroundStyle(Theme.textPrimary)
                    Text(issue.subject.isEmpty ? "The records it names no longer exist." : issue.subject).font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                .multilineTextAlignment(.leading)
            } icon: {
                Image(systemName: issue.kind.isOnlyWorthALook ? "eye" : "exclamationmark.triangle").foregroundStyle(issue.kind.isOnlyWorthALook ? Theme.brand : Theme.warning)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
        }
        .frame(minHeight: Theme.minTapTarget)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Explains it and opens the records")
    }
}

// MARK: One finding

/// One finding: what it means, what can be done and the records it is about.
struct RecordIssueView: View {
    let issue: LoanRecordIssue
    let model: CheckRecordsModel
    let check: CheckRecordsModel.Check

    /// The latest check no longer finds it.
    private var isSettled: Bool { model.report.map { r in !r.issues.contains { $0.id == issue.id } } ?? false }
    /// The names and what still exists as of the latest check.
    private var current: LoanRecordIssue { model.report?.issues.first { $0.id == issue.id } ?? issue }

    var body: some View {
        BrandList {
            if isSettled {
                Section {
                    Label("The latest check no longer finds this.", systemImage: "checkmark.seal.fill").foregroundStyle(Theme.success)
                        .accessibilityIdentifier("recordIssue.settled")
                }
            }
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(issue.kind.title).font(.title3.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Text(issue.kind.explanation).foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 4)
            }
            // Nothing is left to do once it is corrected.
            if !isSettled {
                Section("What You Can Do") { Text(issue.kind.advice) }
                Section {
                    ForEach(current.records) { RecordReferenceRow(record: $0) }
                } header: {
                    Text(current.records.count == 1 ? "Record" : "Records")
                } footer: {
                    Text(CheckRecordsText.readsOnly)
                }
            }
        }
        .brandScreen()
        .navigationTitle(issue.kind.area.title)
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.appeared(check) }
    }
}

/// Opens a record on its own screen. One that no longer exists says so instead of opening an empty screen.
private struct RecordReferenceRow: View {
    let record: LoanRecordReference

    var body: some View {
        if record.canBeOpened {
            NavigationLink { destination } label: { label }
                .accessibilityHint("Opens it")
                .accessibilityIdentifier("recordIssue.open")
        } else {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.name ?? record.target.noun)
                    Text(CheckRecordsText.whyItCannotBeOpened(record)).font(.footnote)
                }
            } icon: { Image(systemName: "questionmark.circle") }
            .foregroundStyle(Theme.textSecondary)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("recordIssue.gone")
        }
    }

    @ViewBuilder
    private var destination: some View {
        switch record.target {
        case .loan(let id): LoanDetailView(loanId: id)
        case .debt(let id): PersonalDebtDetailView(debtId: id)
        case .transaction(let id): TransactionDetailView(transactionID: id)
        }
    }

    private var label: some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.name ?? record.target.noun)
                Text(record.day.map { "\(record.target.noun) · \(LoanText.day($0))" } ?? record.target.noun).font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        } icon: {
            Image(systemName: symbol).foregroundStyle(Theme.brand)
        }
        .frame(minHeight: Theme.minTapTarget)
        .accessibilityElement(children: .combine)
    }

    private var symbol: String {
        switch record.target {
        case .loan: "building.columns"
        case .debt: "person.2"
        case .transaction: "list.bullet.rectangle"
        }
    }
}
