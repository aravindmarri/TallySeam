import SwiftUI
import SwiftData
import UIKit

/// "Would you like a reminder when your next statement may be ready?" After an import, once for each account.
struct StatementReminderQuestion: View {
    @Environment(AppContainer.self) private var app
    let accountId: UUID
    @State private var picksDate = false
    @State private var day = Date.now
    @State private var answer: String?

    private var center: StatementFollowUpCenter { app.statementFollowUps }

    var body: some View {
        // Read again after every change.
        let _ = center.version
        if let answer {
            Section { Label(answer, systemImage: "checkmark.circle").accessibilityIdentifier("statement.answer") }
        } else if let question = center.question(for: accountId) {
            Section {
                if picksDate {
                    DateRow("Next statement", date: $day, in: Date.now...)
                    Button("Remind Me") { turnOn(DayKey(day, calendar: app.finance.calendar)) }
                        .disabled(center.isAsking)
                        .accessibilityIdentifier("statement.remindOnDate")
                } else {
                    if let suggestion = question.suggestion {
                        Text("Statement expected around \(StatementFollowUpText.date(suggestion.day, calendar: app.finance.calendar))")
                            .font(Typography.cardTitle)
                        Button { turnOn(nil) } label: { Label(question.isWanted ? "Confirm and Remind Me" : "Remind Me", systemImage: "bell") }
                            .disabled(center.isAsking)
                            .accessibilityIdentifier("statement.remind")
                    }
                    Button {
                        day = question.suggestion?.day.noon(in: app.finance.calendar) ?? app.finance.calendar.date(byAdding: .month, value: 1, to: .now) ?? .now
                        withMotion(.expand) { picksDate = true }
                    } label: { Label("Choose a Date", systemImage: "calendar") }
                        .accessibilityIdentifier("statement.chooseDate")
                }
                Button("Not Now") {
                    center.turnOff(accountId)
                    answer = "No reminder for \(question.accountName). You can turn it on in Settings > Statement Reminders."
                }
                .accessibilityIdentifier("statement.notNow")
            } header: {
                Text(question.isWanted ? "When may the next statement for \(question.accountName) be ready?"
                     : "Would you like a reminder when your next statement may be ready?")
            } footer: {
                Text(question.isFromHistory ? "Estimated on this iPhone from this account's earlier statements. TallySeam isn't connected to your bank."
                     : "A first guess: about a month after this one. It gets better after a few statements. TallySeam isn't connected to your bank.")
            }
        }
    }

    private func turnOn(_ chosen: DayKey?) {
        Task {
            let comes = await center.turnOn(accountId, chosenDay: chosen)
            let expected = center.followUps.first { $0.accountId == accountId }?.expected.map { StatementFollowUpText.date($0.day, calendar: app.finance.calendar) }
            answer = (expected.map { "The next statement is expected around \($0). " } ?? "")
                + (comes ? "TallySeam will remind you." : "Notifications are off for TallySeam, so Home shows it instead.")
        }
    }
}

/// The dates of a saved statement that aren't its period, each with where it comes from.
struct StatementDateRows: View {
    @Environment(AppContainer.self) private var app
    let statement: ImportedStatement

    var body: some View {
        let _ = app.statementFollowUps.version
        if let times = app.statementFollowUps.times(statement.id) {
            if let issued = times.issued {
                LabeledContent("Statement date", value: StatementFollowUpText.date(issued.day, calendar: app.finance.calendar) + Self.suffix(issued.source))
            }
            if let shared = times.sharedAt { LabeledContent("Shared with TallySeam", value: Self.text(shared)) }
            if let reviewed = times.reviewedAt { LabeledContent("Review finished", value: Self.text(reviewed)) }
            if let reconciled = times.reconciledAt { LabeledContent("Reconciled", value: Self.text(reconciled)) }
        }
    }

    private static func text(_ date: Date) -> String { date.formatted(date: .abbreviated, time: .omitted) }

    static func suffix(_ source: StatementDateSource) -> String {
        switch source {
        case .extracted: ""
        case .estimated: " (estimated)"
        case .entered: " (entered by you)"
        }
    }
}

/// Settings > Statement Reminders: every account with a statement, and what it is waiting for.
struct StatementRemindersView: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \FinancialAccount.nickname) private var accounts: [FinancialAccount]

    init() {}

    var body: some View {
        let _ = app.statementFollowUps.version
        BrandList {
            Section {
                Toggle("Remind Me About Statements", isOn: Binding(get: { app.engagement.settings.isOn(.statements) }, set: { on in
                    app.engagement.change { $0.set(.statements, on: on) }
                    app.dailyReminders.refresh()
                }))
                .accessibilityIdentifier("statements.all")
            } footer: {
                Text("A reminder says only that a statement may be ready, never which bank or how much. The dates are estimated on this iPhone from statements you imported. TallySeam isn't connected to your bank.")
            }
            if accounts.isEmpty {
                Section { Text("After you import a statement, its account appears here.").foregroundStyle(Theme.textSecondary) }
            } else {
                Section("Accounts") {
                    ForEach(accounts) { account in
                        NavigationLink { StatementAccountView(accountId: account.id, name: account.nickname) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(account.nickname)
                                Text(status(account.id)).font(Typography.helper).foregroundStyle(Theme.textSecondary)
                            }
                            .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityIdentifier("statements.account")
                    }
                }
            }
        }
        .navigationTitle("Statement Reminders")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { app.statementFollowUps.refresh() }
    }

    private func status(_ id: UUID) -> String {
        guard let f = app.statementFollowUps.followUps.first(where: { $0.accountId == id }) else { return "No statement yet" }
        guard let expected = f.expected else { return f.status.title + " · No reminder" }
        return f.status.title + " · Next around \(StatementFollowUpText.date(expected.day, calendar: app.finance.calendar))"
    }
}

private struct StatementAccountView: View {
    @Environment(AppContainer.self) private var app
    let accountId: UUID
    let name: String
    @State private var comesAsNotification = true

    private var center: StatementFollowUpCenter { app.statementFollowUps }

    var body: some View {
        let _ = center.version
        let schedule = center.schedule(accountId), followUp = center.followUps.first { $0.accountId == accountId }
        BrandForm {
            Section {
                Toggle("Remind Me", isOn: Binding(get: { schedule.isOn }, set: { on in
                    if on { Task { comesAsNotification = await center.turnOn(accountId) } } else { center.turnOff(accountId) }
                }))
                .disabled(center.isAsking)
                .accessibilityIdentifier("statements.account.on")
                if let followUp { LabeledContent("Status", value: followUp.status.title) }
                if let expected = followUp?.expected {
                    LabeledContent("Next statement", value: StatementFollowUpText.date(expected.day, calendar: app.finance.calendar) + StatementDateRows.suffix(expected.source))
                }
            } footer: {
                if schedule.isOn, followUp?.expected == nil {
                    Text("There isn't enough to go on yet. Choose a date below, or import a statement.")
                } else if schedule.isOn, !comesAsNotification {
                    Text(EngagementCoordinator.notificationsOff)
                }
            }
            if schedule.isOn {
                Section {
                    OptionalDateRow(title: "Choose a date", date: Binding(get: { schedule.chosenDay?.noon(in: app.finance.calendar) },
                                                                          set: { center.setChosenDay($0.map { DayKey($0, calendar: app.finance.calendar) }, for: accountId) }))
                    Picker("Remind Me", selection: Binding(get: { schedule.delay }, set: { center.setDelay($0, for: accountId) })) {
                        Text("Automatic").tag(Int?.none)
                        ForEach(StatementSchedule.delayChoices, id: \.self) { days in
                            Text(days == 0 ? "The same day" : days == 1 ? "1 day later" : "\(days) days later").tag(Optional(days))
                        }
                    }
                    if followUp?.expected != nil { Button("Skip This Statement") { center.skip(accountId) }.accessibilityIdentifier("statements.account.skip") }
                } footer: {
                    Text("Automatic uses how long you usually take to import a statement once it's out, or two days. Statements imported many at once, restored from a backup or imported twice don't count.")
                }
            }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: Home

/// Home's one card about a statement: the most pressing account, small, with at most two buttons.
struct StatementFollowUpCard: View {
    @Environment(AppContainer.self) private var app
    @State private var opened: Opened?

    private struct Opened: Identifiable { let id: UUID }

    var body: some View {
        let today = DayKey(.now, calendar: app.finance.calendar)
        if let f = app.statementFollowUps.followUps.filter({ StatementFollowUpRules.showsCard($0, today: today) }).min(by: { Self.rank($0) < Self.rank($1) }) {
            VStack(alignment: .leading, spacing: Space.s) {
                VStack(alignment: .leading, spacing: 2) {
                    Label(StatementFollowUpText.title(f), systemImage: "doc.text.magnifyingglass").font(Typography.secondary.weight(.semibold)).foregroundStyle(Theme.brandText)
                        .accessibilityAddTraits(.isHeader)
                    Text(f.accountName).font(Typography.cardTitle)
                    Text(StatementFollowUpText.detail(f, calendar: app.finance.calendar)).font(Typography.secondary).foregroundStyle(Theme.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: Space.xs) { buttons(f) }
                    VStack(alignment: .leading, spacing: Space.xs) { buttons(f) }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("home.statement")
            .sheet(item: $opened) { statement in
                NavigationStack {
                    StatementDetailView(statementId: statement.id)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { opened = nil } } }
                }
            }
        }
    }

    /// What is started comes first, then what is here, then what is late.
    private static func rank(_ f: StatementFollowUp) -> (Int, DayKey, String) {
        let kind = switch f.status {
        case .reviewPending: 0
        case .fileReceived: 1
        case .waitingForImport: 2
        case .expected: 3
        default: 4
        }
        return (kind, f.expected?.day ?? .first, f.id.uuidString)
    }

    @ViewBuilder
    private func buttons(_ f: StatementFollowUp) -> some View {
        switch f.status {
        case .reviewPending:
            Button("Continue Review") { opened = f.statementId.map(Opened.init) }
                .buttonStyle(.tally(.primary, .compact)).accessibilityIdentifier("home.statement.review")
        case .fileReceived:
            Button("Open Statement") { app.sharedItemsRoute = SharedItemsRoute() }
                .buttonStyle(.tally(.primary, .compact)).accessibilityIdentifier("home.statement.open")
        default:
            Button("Import Statement") { app.selectedTab = .scan }
                .buttonStyle(.tally(.primary, .compact)).accessibilityIdentifier("home.statement.import")
            Button("Later") { withMotion(.content) { app.statementFollowUps.snooze(f.accountId) } }
                .buttonStyle(.quiet)
                .accessibilityHint("Asks again in \(StatementFollowUpRules.snoozeDays) days.")
                .accessibilityIdentifier("home.statement.later")
        }
    }
}
