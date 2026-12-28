import Charts
import SwiftData
import SwiftUI

// Savings Goals and Forecasting (Momentum Phase 14). Records (contributions) and plans or projections are shown in
// separate, labelled places. Every figure comes from `SavingsPlanService` or `CashFlowForecastService`.

private extension Int64 {
    func money(_ code: String) -> String { CurrencyMath.format(self, currencyCode: code) }
}

enum GoalText {
    static func month(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.wide).year()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func day(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day().year()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func plan(_ p: GoalProgress, calendar: Calendar) -> String? {
        let code = p.goal.currencyCode
        if p.isReached { return "Reached." }
        if p.isPastTargetDate { return "The target date has passed. \(p.remainingMinorUnits.money(code)) still to go." }
        guard let needed = p.neededPerMonthMinorUnits, let months = p.monthsLeft, let date = p.goal.targetDate else { return nil }
        return "\(needed.money(code)) a month for \(months) \(months == 1 ? "month" : "months") reaches it by \(month(date, calendar: calendar))."
    }

    static func projection(_ p: GoalProgress, calendar: Calendar) -> String? {
        guard !p.isReached, let pace = p.recentMonthlyPaceMinorUnits else { return nil }
        let code = p.goal.currencyCode
        guard let done = p.projectedCompletion else { return "At \(pace.money(code)) a month, it would take more than a lifetime." }
        return "At your recent pace of \(pace.money(code)) a month, you'd reach it around \(month(done, calendar: calendar))."
    }
}

// MARK: Goals list

struct SavingsGoalsView: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \SavingsGoal.createdAt) private var goals: [SavingsGoal]
    @Query private var contributions: [GoalContribution]
    @Query private var transactions: [MoneyTransaction]
    @Query private var settings: [AppSettings]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @ReportingLedger private var reportingLedger
    @State private var editing: GoalEditorRoute?

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var calendar: Calendar { app.finance.calendar }

    /// A figure from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_goals.fetchError, _contributions.fetchError, _transactions.fetchError, _splitShares.fetchError,
                           _splitLedger.fetchError, $reportingLedger)
    }

    var body: some View {
        let records = contributions.map(\.record)
        let progress = goals.map { SavingsPlanService.progress($0.record, contributions: records, now: .now, calendar: calendar) }
        let active = progress.filter { $0.goal.archivedAt == nil }
        let archived = progress.filter { $0.goal.archivedAt != nil }
        BrandList {
            if goals.isEmpty {
                Section {
                    ContentUnavailableView {
                        Label("No Savings Goals Yet", systemImage: "star.circle")
                    } description: {
                        Text("Set a target, such as a trip or an emergency fund, and note what you put toward it.")
                    } actions: {
                        Button("Add a Goal") { editing = .new(currencyCode: currency, kind: .goal) }
                            .buttonStyle(.tally(.primary))
                    }
                }
            }
            if !active.isEmpty {
                Section("Goals") {
                    ForEach(active) { p in
                        NavigationLink { GoalDetailView(goalId: p.id) } label: { GoalRow(progress: p) }
                    }
                }
            }
            emergencySuggestion(hasEmergencyFund: goals.contains { $0.kindRaw == SavingsGoalKind.emergencyFund.rawValue && $0.archivedAt == nil })
            Section {
                NavigationLink { CashFlowForecastView() } label: {
                    Label("Cash-Flow Forecast", systemImage: "chart.line.uptrend.xyaxis")
                }
            } footer: {
                Text("A projection of the months ahead from your recent income, spending and bills, with what-if changes.")
            }
            if !archived.isEmpty {
                Section("Archived") {
                    ForEach(archived) { p in
                        NavigationLink { GoalDetailView(goalId: p.id) } label: { GoalRow(progress: p) }
                    }
                }
            }
            Section {
                Text("Goals record what you put aside. They aren't transactions and don't change your income, spending or budgets. Record money moved to a savings account as a transfer, as usual.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
        .brandScreen()
        .unavailable(when: cannotRead)
        .screenTitle("Savings Goals")
        .toolbar {
            Button { editing = .new(currencyCode: currency, kind: .goal) } label: { Label("Add Goal", systemImage: "plus") }
                .accessibilityLabel("Add goal")
        }
        .sheet(item: $editing) { route in
            GoalEditorView(route: route) { try app.goals.save($0, now: .now) }
        }
    }

    @ViewBuilder
    private func emergencySuggestion(hasEmergencyFund: Bool) -> some View {
        if !hasEmergencyFund {
            let records = LedgerReporting.reportingRecords(SplitMath.personalRecords(transactions.map(\.record), splits: splitShares.map(\.value), ledger: splitLedger.map(\.value)), ledger: reportingLedger, mode: .cashPlan)
            if let s = SavingsPlanService.emergencyFund(records: records, currencyCode: currency, now: .now, calendar: calendar) {
                Section {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Emergency Fund", systemImage: "shield.lefthalf.filled").font(.headline)
                        Text("You spent \(s.averageMonthlySpendingMinorUnits.money(s.currencyCode)) a month on average over the last \(s.monthsUsed) months. Three months of that is \(s.threeMonthsMinorUnits.money(s.currencyCode)); six months is \(s.sixMonthsMinorUnits.money(s.currencyCode)).")
                            .font(.subheadline).foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    Button("Start an Emergency Fund") {
                        editing = .new(currencyCode: s.currencyCode, kind: .emergencyFund, suggestedTarget: s.threeMonthsMinorUnits)
                    }
                } footer: {
                    Text("Worked out from your recorded spending. You choose the target.")
                }
            }
        }
    }
}

struct GoalRow: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let progress: GoalProgress

    var body: some View {
        let code = progress.goal.currencyCode
        HStack(spacing: 12) {
            ZStack {
                Circle().stroke(Theme.brand.opacity(0.15), lineWidth: 5)
                Circle().trim(from: 0, to: progress.fraction)
                    .stroke(progress.isReached ? Theme.income : Theme.brand, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: progress.goal.symbol).font(.caption).foregroundStyle(Theme.brand)
            }
            .frame(width: 40, height: 40)
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(progress.goal.title).font(.headline)
                Group {
                    if dynamicTypeSize.isAccessibilitySize {
                        Text(progress.savedMinorUnits.money(code)).amountLine()
                        Text("of \(progress.goal.targetMinorUnits.money(code))").amountLine()
                    } else {
                        Text("\(progress.savedMinorUnits.money(code)) of \(progress.goal.targetMinorUnits.money(code))")
                    }
                }
                .font(.subheadline.monospacedDigit()).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            if progress.isReached {
                Image(systemName: "checkmark.seal.fill").foregroundStyle(Theme.income).accessibilityLabel("Reached")
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Goal detail

struct GoalDetailView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var goals: [SavingsGoal]
    @Query private var contributions: [GoalContribution]
    @State private var editing: GoalEditorRoute?
    @State private var adding: ContributionRoute?
    @State private var confirmDelete = false
    @State private var errorMessage: String?
    @State private var pendingContributionDelete: GoalContribution?
    @State private var deleteFailure: String?
    let goalId: UUID

    init(goalId: UUID) {
        self.goalId = goalId
        _goals = Query(filter: #Predicate<SavingsGoal> { $0.id == goalId })
        _contributions = Query(filter: #Predicate<GoalContribution> { $0.goalId == goalId }, sort: \GoalContribution.date, order: .reverse)
    }

    private var calendar: Calendar { app.finance.calendar }

    var body: some View {
        if let goal = goals.first?.record {
            let p = SavingsPlanService.progress(goal, contributions: contributions.map(\.record), now: .now, calendar: calendar)
            content(p)
        } else {
            ContentUnavailableView("Goal Removed", systemImage: "star.slash")
        }
    }

    private func content(_ p: GoalProgress) -> some View {
        let code = p.goal.currencyCode
        return BrandList {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(p.goal.kind.title).font(.subheadline).foregroundStyle(Theme.textSecondary)
                    Text(p.savedMinorUnits.money(code))
                        .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                        .amountLine()
                        .amountTransition()
                        .motion(.value, value: p.savedMinorUnits)
                    ProgressView(value: p.fraction).tint(p.isReached ? Theme.income : Theme.brand)
                        .motion(.chart, value: p.fraction)
                    Text(p.isReached ? "Target of \(p.goal.targetMinorUnits.money(code)) reached"
                         : "\(p.remainingMinorUnits.money(code)) to go of \(p.goal.targetMinorUnits.money(code))")
                        .font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
                ButtonRow {
                    Button { adding = .add(goalId: p.id, currencyCode: code) } label: { Label("Add Money", systemImage: "plus.circle.fill") }
                        .buttonStyle(.tally(.primary))
                    Button { adding = .withdraw(goalId: p.id, currencyCode: code) } label: { Label("Take Out", systemImage: "minus.circle") }
                        .buttonStyle(.tally(.secondary))
                        .disabled(p.savedMinorUnits == 0)
                }
                .tint(Theme.brand)
            }
            if let plan = GoalText.plan(p, calendar: calendar) {
                Section {
                    Label(plan, systemImage: "calendar")
                } header: {
                    Text("Plan")
                } footer: {
                    Text("Rounded up so the plan reaches the target.")
                }
            }
            if let projection = GoalText.projection(p, calendar: calendar) {
                Section {
                    Label(projection, systemImage: "chart.line.uptrend.xyaxis")
                } header: {
                    Text("Projection, Not a Record")
                } footer: {
                    Text("From what you put toward this goal over the last three months. It changes as you add money.")
                }
            }
            Section {
                if contributions.isEmpty {
                    Text("Nothing recorded yet.").foregroundStyle(Theme.textSecondary)
                }
                ForEach(contributions) { c in
                    LabeledContent {
                        Text(c.amountMinorUnits > 0 ? "+\(c.amountMinorUnits.money(code))" : "−\(c.amountMinorUnits.magnitudeClamped.money(code))")
                            .monospacedDigit()
                            .foregroundStyle(c.amountMinorUnits > 0 ? Theme.income : Theme.expense)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(GoalText.day(c.date, calendar: calendar))
                            if !c.note.isEmpty { Text(c.note).font(.caption).foregroundStyle(Theme.textSecondary) }
                        }
                    }
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        AskFirstDeleteButton { pendingContributionDelete = c }
                    }
                }
            } header: {
                Text("Recorded")
            }
            Section {
                Button("Edit Goal") { editing = .edit(p.goal) }
                Button(p.goal.archivedAt == nil ? "Archive Goal" : "Restore Goal") {
                    run { try app.goals.setArchived(p.goal.archivedAt == nil, goalId: p.id, now: .now) }
                }
                Button("Delete Goal", role: .destructive) { confirmDelete = true }
            }
        }
        .brandScreen()
        .screenTitle(p.goal.title)
        .sheet(item: $editing) { route in GoalEditorView(route: route) { try app.goals.save($0, now: .now) } }
        .sheet(item: $adding) { route in ContributionEditorView(route: route) { try app.goals.addContribution($0, now: .now) } }
        .alert("Delete \(p.goal.title)?", isPresented: $confirmDelete) {
            Button("Delete Goal and Its Records", role: .destructive) {
                run { try app.goals.delete(goalId: p.id) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its contributions are deleted too. Your transactions aren't affected.")
        }
        .alert("Couldn't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .deleteFailureNotice($deleteFailure)
        .askFirstDelete("Delete This Record?", item: $pendingContributionDelete) { c in
            "The record from \(GoalText.day(c.date, calendar: calendar)). The goal's progress goes back by that amount. Your transactions aren't affected."
        } perform: { c in
            do { try app.goals.deleteContribution(id: c.id) } catch {
                deleteFailure = (error as? LocalizedError)?.errorDescription ?? "This couldn't be deleted."
            }
        }
    }

    private func run(_ action: () throws -> Void) {
        do { try action() } catch { errorMessage = (error as? LocalizedError)?.errorDescription ?? "This couldn't be saved." }
    }
}

// MARK: Editors

enum GoalEditorRoute: Identifiable {
    case new(currencyCode: String, kind: SavingsGoalKind, suggestedTarget: Int64? = nil)
    case edit(SavingsGoalRecord)

    var id: String {
        switch self {
        case .new(let code, let kind, _): "new-\(code)-\(kind.rawValue)"
        case .edit(let g): g.id.uuidString
        }
    }
}

struct GoalEditorView: View {
    let route: GoalEditorRoute
    /// Saves, or throws an error to show.
    let save: (SavingsGoalRecord) throws -> SavingsGoalRecord
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var kind = SavingsGoalKind.goal
    @State private var targetText = ""
    @State private var currency = CurrencyMath.defaultCode
    @State private var hasDate = false
    @State private var date = Date.now
    @State private var symbol = "star.fill"
    @State private var message: String?
    @State private var loaded = false

    private var base: SavingsGoalRecord {
        switch route {
        case .new(let code, let kind, let target):
            SavingsGoalRecord(title: "", kind: kind, targetMinorUnits: target ?? 0, currencyCode: code,
                              symbol: kind == .emergencyFund ? "shield.lefthalf.filled" : "star.fill", createdAt: .now)
        case .edit(let g): g
        }
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    TextField(kind == .emergencyFund ? "Name, such as Emergency fund" : "Name, such as Summer trip", text: $title)
                    Picker("Kind", selection: $kind) {
                        ForEach(SavingsGoalKind.allCases) { Text($0.title).tag($0) }
                    }
                    TextField("Target", text: $targetText).keyboardType(.decimalPad).monospacedDigit()
                    TextField("Currency", text: $currency)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                Section {
                    Toggle("Target Date", isOn: $hasDate)
                    if hasDate {
                        DateRow("Reach By", date: $date, in: Date.now...)
                    }
                }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 6), spacing: 12) {
                        ForEach(SavingsGoalRecord.symbols, id: \.self) { s in
                            Button { symbol = s } label: {
                                Image(systemName: s)
                                    .frame(width: 36, height: 36)
                                    .background(Circle().fill(symbol == s ? Theme.brand.opacity(0.2) : Color.clear))
                                    .frame(maxWidth: .infinity, minHeight: 44)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(CategoryEditorView.symbolName(s))
                            .accessibilityAddTraits(symbol == s ? .isSelected : [])
                        }
                    }
                }
                if let message {
                    Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
            }
            .keepsTyping([title, targetText])
            .navigationTitle(isNew ? "New Goal" : "Edit Goal")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { submit() } }
            }
            .onAppear(perform: load)
        }
    }

    private var isNew: Bool { if case .new = route { true } else { false } }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let b = base
        title = b.title
        kind = b.kind
        targetText = b.targetMinorUnits > 0 ? TransactionDraft.editableAmount(b.targetMinorUnits, currencyCode: b.currencyCode) : ""
        currency = b.currencyCode
        hasDate = b.targetDate != nil
        date = b.targetDate ?? Calendar.current.date(byAdding: .month, value: 6, to: .now) ?? .now
        symbol = b.symbol
    }

    private func submit() {
        let code = currency.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard let target = CurrencyMath.parseTyped(targetText, currencyCode: code), target > 0 else {
            message = SavingsGoalError.invalidTarget.errorDescription
            return
        }
        var g = base
        g.title = title
        g.kind = kind
        g.targetMinorUnits = target
        g.currencyCode = code
        g.targetDate = hasDate ? date : nil
        g.symbol = symbol
        do {
            _ = try save(g)
            dismiss()
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "This couldn't be saved."
        }
    }
}

enum ContributionRoute: Identifiable {
    case add(goalId: UUID, currencyCode: String)
    case withdraw(goalId: UUID, currencyCode: String)

    var id: String {
        switch self {
        case .add(let id, _): "add-\(id)"
        case .withdraw(let id, _): "withdraw-\(id)"
        }
    }
}

struct ContributionEditorView: View {
    let route: ContributionRoute
    let save: (GoalContributionRecord) throws -> GoalContributionRecord
    @Environment(\.dismiss) private var dismiss
    @State private var amountText = ""
    @State private var date = Date.now
    @State private var note = ""
    @State private var message: String?
    @FocusState private var focused: Bool

    private var isWithdrawal: Bool { if case .withdraw = route { true } else { false } }
    private var goalId: UUID { switch route { case .add(let id, _), .withdraw(let id, _): id } }
    private var currency: String { switch route { case .add(_, let c), .withdraw(_, let c): c } }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    TextField("Amount", text: $amountText).keyboardType(.decimalPad).focused($focused).monospacedDigit()
                    DateRow("Date", date: $date, in: ...Date.now)
                    TextField("Note (optional)", text: $note)
                } footer: {
                    Text(isWithdrawal ? "Notes money taken out of this goal, in \(currency)."
                         : "Notes money you put toward this goal, in \(currency). It isn't a transaction.")
                }
                if let message {
                    Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
            }
            .keepsTyping([amountText, note])
            .navigationTitle(isWithdrawal ? "Take Out" : "Add Money")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { submit() } }
            }
            .onAppear { focused = true }
        }
    }

    private func submit() {
        guard let amount = CurrencyMath.parseTyped(amountText, currencyCode: currency), amount > 0 else {
            message = SavingsGoalError.invalidAmount.errorDescription
            return
        }
        let record = GoalContributionRecord(goalId: goalId, amountMinorUnits: isWithdrawal ? 0 - amount : amount, date: date, note: note,
                                            createdAt: .now)
        do {
            _ = try save(record)
            dismiss()
        } catch {
            message = (error as? LocalizedError)?.errorDescription ?? "This couldn't be saved."
        }
    }
}

// MARK: Forecast

struct CashFlowForecastView: View {
    @Environment(AppContainer.self) private var app
    @Query private var transactions: [MoneyTransaction]
    @Query private var bills: [RecurringBill]
    @Query private var goals: [SavingsGoal]
    @Query private var contributions: [GoalContribution]
    @Query private var settings: [AppSettings]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @ReportingLedger private var reportingLedger
    @Query private var loans: [LoanAccount]
    @State private var months = 6
    @State private var spendLess = 0.0
    @State private var extraIncomeText = ""
    @State private var oneOffText = ""
    @State private var oneOffMonth = 0
    @State private var includeGoals = false

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var calendar: Calendar { app.finance.calendar }

    /// Payments of loans that have an active reminder: the reminder's bill already counts them.
    private var loanPaymentsWithReminder: Set<UUID> {
        let active = Set(bills.filter(\.isActive).map(\.id))
        let covered = Set(loans.filter { $0.billId.map(active.contains) == true }.map(\.id))
        guard !covered.isEmpty else { return [] }
        return Set(reportingLedger.payments.filter { covered.contains($0.payment.loanId) }.map(\.payment.transactionId))
    }

    private var scenario: ForecastScenario {
        ForecastScenario(spendLessPercent: Int(spendLess), extraIncomePerMonthMinorUnits: CurrencyMath.parseTyped(extraIncomeText, currencyCode: currency) ?? 0,
                         oneOffExpenseMinorUnits: CurrencyMath.parseTyped(oneOffText, currencyCode: currency) ?? 0, oneOffMonthIndex: oneOffMonth,
                         includeGoalPlans: includeGoals)
    }

    private var goalPlans: Int64 {
        let records = contributions.map(\.record)
        return goals.filter { $0.archivedAt == nil && $0.currencyCode == currency }
            .compactMap { SavingsPlanService.progress($0.record, contributions: records, now: .now, calendar: calendar).neededPerMonthMinorUnits }
            .clampedSum()
    }

    @ViewBuilder
    private func overdueRow(_ line: ForecastOverdueBill) -> some View {
        if let bill = bills.first(where: { $0.id == line.billId }) {
            NavigationLink {
                BillDetailView(bill: bill)
            } label: {
                AdaptiveRow {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(bill.title)
                        Text(line.occurrences == 1 ? "Overdue since \(AllowanceText.day(line.since, calendar: calendar))"
                             : "\(line.occurrences) payments overdue since \(AllowanceText.day(line.since, calendar: calendar))")
                            .font(.caption).foregroundStyle(Theme.warning)
                    }
                } trailing: {
                    Text(line.amountMinorUnits.map { $0.money(currency) } ?? "No amount").monospacedDigit().foregroundStyle(Theme.textSecondary)
                }
            }
        }
    }

    /// A figure from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_transactions.fetchError, _bills.fetchError, _goals.fetchError, _contributions.fetchError, _loans.fetchError,
                           _splitShares.fetchError, _splitLedger.fetchError, $reportingLedger)
    }

    var body: some View {
        let records = LedgerReporting.reportingRecords(SplitMath.personalRecords(transactions.map(\.record), splits: splitShares.map(\.value), ledger: splitLedger.map(\.value)), ledger: reportingLedger, mode: .cashPlan)
        let f = CashFlowForecastService.forecast(records: records, bills: bills.map(\.forecastInput), goalPlansPerMonthMinorUnits: goalPlans,
                                                 currencyCode: currency, now: .now, calendar: calendar, monthsAhead: months, scenario: scenario,
                                                 loanPaymentsWithReminder: loanPaymentsWithReminder)
        BrandList {
            Section {
                Label("Projection, not a record", systemImage: "chart.line.uptrend.xyaxis").font(.headline)
                if f.hasHistory {
                    Text("Based on your average income of \(f.averageIncomeMinorUnits.money(currency)) and everyday spending of \(f.averageEverydaySpendingMinorUnits.money(currency)) a month over the last \(f.basedOnMonths) complete \(f.basedOnMonths == 1 ? "month" : "months"), plus the bills you've set up.")
                        .font(.subheadline).foregroundStyle(Theme.textSecondary)
                } else {
                    Text("There's no income or spending recorded in the last three complete months, so only bills are shown.")
                        .font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                Picker("Months", selection: $months) {
                    Text("3 months").tag(3)
                    Text("6 months").tag(6)
                    Text("12 months").tag(12)
                }
                .pickerStyle(.segmented)
            }
            Section {
                Chart(f.months) { m in
                    BarMark(x: .value("Month", m.monthStart, unit: .month), y: .value("Net", CurrencyMath.plotValue(m.netMinorUnits, currencyCode: currency)))
                        .foregroundStyle(m.netMinorUnits >= 0 ? Theme.income.opacity(0.6) : Theme.expense.opacity(0.6))
                    LineMark(x: .value("Month", m.monthStart, unit: .month),
                             y: .value("Running total", CurrencyMath.plotValue(m.cumulativeMinorUnits, currencyCode: currency)))
                        .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                        .foregroundStyle(Theme.brand)
                }
                .chartFrame(height: 200)
                .accessibilityLabel("Projected cash flow")
                .accessibilityValue(f.months.last.map { "Running total after \(f.months.count) months: \($0.cumulativeMinorUnits.money(currency))" } ?? "")
                .chartMonths(f.months.map(\.monthStart)) { AxisMarks() }
            } header: {
                Text("Each Month and Running Total")
            } footer: {
                Text("Bars: income minus spending, bills and anything below. Dashed line: the running total. It isn't your bank balance.")
            }
            if !f.overdueBills.isEmpty {
                Section {
                    ForEach(f.overdueBills) { overdueRow($0) }
                } header: {
                    Text("Overdue Bills")
                } footer: {
                    Text("Counted in this month, because they are still owed. If one was paid, mark it paid in Bills, or skip the period, so it isn't counted on top of your everyday spending.")
                }
            }
            Section("What If") {
                VStack(alignment: .leading) {
                    Text("Spend \(Int(spendLess))% less on everyday things")
                    Slider(value: $spendLess, in: 0...50, step: 5).tint(Theme.brand)
                }
                TextField("Extra income each month", text: $extraIncomeText).keyboardType(.decimalPad)
                TextField("One-off expense", text: $oneOffText).keyboardType(.decimalPad)
                if !oneOffText.isEmpty {
                    Picker("In", selection: $oneOffMonth) {
                        ForEach(Array(f.months.enumerated()), id: \.offset) { index, m in Text(GoalText.month(m.monthStart, calendar: calendar)).tag(index) }
                    }
                }
                Toggle("Set Aside What Goals Need", isOn: $includeGoals)
            }
            Section("Months") {
                ForEach(f.months) { m in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(GoalText.month(m.monthStart, calendar: calendar)) {
                            Text(m.netMinorUnits >= 0 ? "+\(m.netMinorUnits.money(currency))" : "−\(m.netMinorUnits.magnitudeClamped.money(currency))")
                                .monospacedDigit().foregroundStyle(m.netMinorUnits >= 0 ? Theme.income : Theme.expense)
                        }
                        Text("Income \(m.incomeMinorUnits.money(currency)) · everyday \(m.everydaySpendingMinorUnits.money(currency)) · bills \(m.billsMinorUnits.money(currency))\(m.overdueBillsMinorUnits > 0 ? " (\(m.overdueBillsMinorUnits.money(currency)) overdue)" : "")\(m.goalsMinorUnits > 0 ? " · goals \(m.goalsMinorUnits.money(currency))" : "")\(m.oneOffMinorUnits > 0 ? " · one-off \(m.oneOffMinorUnits.money(currency))" : "")")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            if f.otherCurrencyBillCount > 0 || f.billsWithoutAmount > 0 {
                Section {
                    if f.otherCurrencyBillCount > 0 { Text("\(f.otherCurrencyBillCount) bills in other currencies aren't included.") }
                    if f.billsWithoutAmount > 0 { Text("\(f.billsWithoutAmount) bills without an expected amount aren't included.") }
                }
                .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
        .brandScreen()
        .unavailable(when: cannotRead)
        .screenTitle("Cash-Flow Forecast")
    }
}
