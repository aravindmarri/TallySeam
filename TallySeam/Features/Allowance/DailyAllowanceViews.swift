import Charts
import SwiftData
import SwiftUI

// Tally Daily Allowance (Momentum Phase 11): Home card, detail screen and the "set aside" editor.
// Every figure comes from `DailyAllowanceService`; the views only format it.

private extension Int64 {
    func money(_ code: String) -> String { CurrencyMath.format(self, currencyCode: code) }
}

enum AllowanceText {
    static func headline(_ r: DailyAllowanceReport) -> String {
        switch r.status {
        case .onTrack: "Left to spend today"
        case .overToday: "Over today's allowance"
        case .budgetUsedUp: r.availableMinorUnits < 0 ? "Over budget this month" : "Budget used up"
        }
    }

    static func amount(_ r: DailyAllowanceReport) -> String {
        switch r.status {
        case .onTrack, .overToday: r.leftTodayMinorUnits.magnitudeClamped.money(r.currencyCode)
        case .budgetUsedUp: r.availableMinorUnits.magnitudeClamped.money(r.currencyCode)
        }
    }

    static func detail(_ r: DailyAllowanceReport) -> String {
        switch r.status {
        case .onTrack, .overToday:
            let days = r.daysLeft == 1 ? "the last day of the month" : "\(r.daysLeft) days left"
            return "\(r.dailyAllowanceMinorUnits.money(r.currencyCode)) a day · \(days)"
        case .budgetUsedUp:
            return r.availableMinorUnits == 0 ? "Nothing left this month after bills and amounts set aside"
                : "Over this month's budget once bills and amounts set aside are counted"
        }
    }

    static func color(_ r: DailyAllowanceReport) -> Color {
        switch r.status {
        case .onTrack: Theme.income
        case .overToday: Theme.warning
        case .budgetUsedUp: Theme.expense
        }
    }

    static func day(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}

/// The Daily Allowance opened as a sheet (from an App Shortcut).
struct DailyAllowanceRoute: Identifiable, Equatable {
    var id = UUID()
}

/// The allowance screen in its own navigation stack, with a Done button, for presenting as a sheet.
struct DailyAllowanceSheet: View {
    @Environment(\.dismiss) private var dismiss
    let currencyCode: String

    var body: some View {
        NavigationStack {
            ReadsAgain { DailyAllowanceView(initialCurrency: currencyCode) }
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
        }
    }
}

// MARK: Home card

/// Compact Home card. Shown only when there's an overall budget and the user hasn't hidden it.
struct DailyAllowanceCard: View {
    let report: DailyAllowanceReport
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        NavigationLink { DailyAllowanceView(initialCurrency: report.currencyCode) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Daily Allowance", systemImage: "calendar.day.timeline.left").font(.headline).labelStyle(.cardTitle)
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.forward").foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                }
                let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
                    : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
                layout {
                    Text(AllowanceText.amount(report))
                        .font(.title2.weight(.bold).monospacedDigit())
                        .foregroundStyle(AllowanceText.color(report))
                        .amountLine()
                        .amountTransition()
                        .motion(.value, value: AllowanceText.amount(report))
                    Text(AllowanceText.headline(report)).font(.subheadline).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if report.status != .budgetUsedUp, report.dailyAllowanceMinorUnits > 0 {
                    AllowanceTodayBar(report: report)
                }
                Text(AllowanceText.detail(report)).font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows how today's allowance is worked out")
    }
}

/// How much of today's allowance is spent, as a bar. The words beside it carry the same figures.
struct AllowanceTodayBar: View {
    let report: DailyAllowanceReport

    private var fraction: Double {
        guard report.dailyAllowanceMinorUnits > 0 else { return 1 }
        return min(1, max(0, Double(report.spentTodayMinorUnits) / Double(report.dailyAllowanceMinorUnits)))
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.brand.opacity(0.14))
                Capsule().fill(AllowanceText.color(report)).frame(width: max(6, proxy.size.width * fraction))
            }
        }
        .frame(height: 8)
        .motion(.chart, value: fraction)
        .accessibilityHidden(true)
    }
}

// MARK: Detail

struct DailyAllowanceView: View {
    @Environment(AppContainer.self) private var app
    @Query private var transactions: [MoneyTransaction]
    @Query private var budgets: [Budget]
    @Query private var bills: [RecurringBill]
    @Query private var reserves: [SpendingReserve]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @ReportingLedger private var reportingLedger
    @Query private var settings: [AppSettings]
    @State private var currency: String
    @State private var editingReserve: ReserveEditorRoute?
    @AppStorage(AllowancePreferences.rolloverKey) private var rollover: AllowanceRolloverMode = .off
    @AppStorage(AllowancePreferences.includeBillsKey) private var includeBills = true
    @AppStorage(AllowancePreferences.showOnHomeKey) private var showOnHome = true
    @State private var pendingRemove: SpendingReserveRecord?
    @State private var removeFailure: String?

    init(initialCurrency: String) {
        _currency = State(initialValue: initialCurrency)
    }

    /// A total or an allowance from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_transactions.fetchError, _splitShares.fetchError, _splitLedger.fetchError, $reportingLedger, _budgets.fetchError, _bills.fetchError, _reserves.fetchError)
    }

    private var calendar: Calendar { app.finance.calendar }

    private var personalRecords: [TransactionRecord] {
        LedgerReporting.reportingRecords(SplitMath.personalRecords(transactions.map(\.record), splits: splitShares.map(\.value), ledger: splitLedger.map(\.value)), ledger: reportingLedger, mode: .cashPlan)
    }

    private func reports(_ records: [TransactionRecord]) -> [DailyAllowanceReport] {
        DailyAllowanceService.reports(records: records, budgets: budgets.map(\.record), bills: bills.filter(\.isActive).map(\.allowanceInput),
                                      reserves: reserves.map(\.record),
                                      preferredCurrency: settings.first?.preferredCurrencyCode ?? currency,
                                      now: .now, calendar: calendar, rollover: rollover, includeBills: includeBills)
    }

    var body: some View {
        let records = personalRecords
        let all = reports(records)
        let report = all.first { $0.currencyCode == currency } ?? all[0]
        BrandList {
            if all.count > 1 {
                Section {
                    Picker("Currency", selection: $currency) {
                        ForEach(all.map(\.currencyCode), id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                } footer: {
                    Text("Each currency has its own budget and allowance. Nothing is converted.")
                }
            }
            if report.state == .needsBudget {
                Section {
                    ContentUnavailableView {
                        Label("Set an Overall Budget", systemImage: "gauge.with.dots.needle.33percent")
                    } description: {
                        Text("The daily allowance spreads what's left of your overall monthly budget in \(report.currencyCode) over the rest of the month.")
                    } actions: {
                        NavigationLink("Open Budgets") { BudgetsView() }
                    }
                }
            } else {
                hero(report)
                calculation(report)
                AllowanceMonthChart(report: report, records: records, calendar: calendar)
            }
            billsSection(report)
            reservesSection(report)
            settingsSection
            notes(report)
        }
        .brandScreen()
        .unavailable(when: cannotRead)
        .navigationTitle("Daily Allowance")
        .sheet(item: $editingReserve) { route in
            ReserveEditorView(route: route) { record in
                do {
                    try app.reserves.save(record, now: .now)
                    return nil
                } catch {
                    return (error as? LocalizedError)?.errorDescription ?? "This couldn't be saved."
                }
            }
        }
        .deleteFailureNotice($removeFailure)
        .askFirstDelete("Remove Money Set Aside?", item: $pendingRemove, actionTitle: "Remove") { r in
            "\(r.title), \(r.amountMinorUnits.money(r.currencyCode)). It is counted in today's allowance again."
        } perform: { r in
            remove(r)
        }
        .sensoryFeedback(.selection, trigger: rollover)
    }

    private func hero(_ r: DailyAllowanceReport) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text(AllowanceText.headline(r)).font(.subheadline).foregroundStyle(Theme.textSecondary)
                Text(AllowanceText.amount(r))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                    .foregroundStyle(AllowanceText.color(r))
                    .amountLine()
                    .amountTransition()
                    .motion(.value, value: AllowanceText.amount(r))
                if r.status != .budgetUsedUp {
                    AllowanceTodayBar(report: r)
                }
                Text(AllowanceText.detail(r)).font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
        }
    }

    private func calculation(_ r: DailyAllowanceReport) -> some View {
        Section {
            ForEach(r.steps) { step in
                let isTotal = [AllowanceStep.Kind.available, .allowance, .leftToday].contains(step.kind)
                LabeledContent {
                    Text(step.isMoney ? signed(step.value, r.currencyCode, kind: step.kind) : "\(step.value)")
                        .monospacedDigit()
                        .fontWeight(isTotal ? .semibold : .regular)
                } label: {
                    Text(step.label).fontWeight(isTotal ? .semibold : .regular)
                }
            }
        } header: {
            Text("How It's Worked Out")
        } footer: {
            Text("What's available is spread evenly over the days left, rounded down to the smaller unit so it never promises more than there is. Spending today is taken off only today's share, so your allowance for tomorrow is worked out again tomorrow. While bills are set aside, a bill you pay is taken off the month instead of off today.")
        }
    }

    private func signed(_ value: Int64, _ code: String, kind: AllowanceStep.Kind) -> String {
        switch kind {
        case .budget, .available, .allowance, .leftToday: value.money(code)
        default: value < 0 ? "−\(value.magnitudeClamped.money(code))" : (value > 0 ? "+\(value.money(code))" : value.money(code))
        }
    }

    private func billsSection(_ r: DailyAllowanceReport) -> some View {
        Section {
            if r.upcomingBills.isEmpty {
                Text("No bills are due for the rest of this month.").foregroundStyle(Theme.textSecondary)
            }
            ForEach(r.upcomingBills) { line in
                LabeledContent {
                    Text(line.amountMinorUnits.map { $0.money(r.currencyCode) } ?? "No amount")
                        .monospacedDigit()
                        .foregroundStyle(line.amountMinorUnits == nil ? Theme.textSecondary : Theme.textPrimary)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title)
                        Text(line.isOverdue ? "Overdue since \(AllowanceText.day(line.dueDate, calendar: calendar))"
                             : "Due \(AllowanceText.day(line.dueDate, calendar: calendar))")
                            .font(.caption)
                            .foregroundStyle(line.isOverdue ? Theme.warning : Theme.textSecondary)
                    }
                }
            }
            ForEach(r.staleOverdueBills) { line in
                LabeledContent {
                    Text("Not included").foregroundStyle(Theme.textSecondary)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(line.title)
                        Text("Overdue since \(AllowanceText.day(line.dueDate, calendar: calendar)). Mark it paid in Bills if it was.")
                            .font(.caption).foregroundStyle(Theme.warning)
                    }
                }
            }
        } header: {
            Text("Bills Still Due This Month")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if !includeBills { Text("Bills aren't set aside, as chosen below.") }
                if !r.billsWithoutAmount.isEmpty {
                    Text("Bills without an expected amount can't be set aside. Add an amount in Bills to include them.")
                }
                if r.otherCurrencyBillCount > 0 {
                    Text(r.otherCurrencyBillCount == 1 ? "1 bill in another currency isn't included."
                         : "\(r.otherCurrencyBillCount) bills in other currencies aren't included.")
                }
            }
        }
    }

    private func reservesSection(_ r: DailyAllowanceReport) -> some View {
        Section {
            ForEach(r.reserves) { reserve in
                Button { editingReserve = .edit(reserve) } label: {
                    LabeledContent(reserve.title, value: reserve.amountMinorUnits.money(reserve.currencyCode))
                }
                .foregroundStyle(Theme.textPrimary)
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    AskFirstDeleteButton(title: "Remove") { pendingRemove = reserve }
                }
            }
            Button {
                editingReserve = .new(currencyCode: r.currencyCode, monthKey: SpendingReserveRecord.monthKey(for: .now, calendar: calendar))
            } label: {
                Label("Set Money Aside", systemImage: "plus.circle")
            }
        } header: {
            Text("Set Aside This Month")
        } footer: {
            Text("Money you plan to spend later this month, such as a birthday dinner. It isn't spending: remove it once you've recorded the purchase.")
        }
    }

    private var settingsSection: some View {
        Section {
            Picker("Last Month", selection: $rollover) {
                ForEach(AllowanceRolloverMode.allCases) { Text($0.title).tag($0) }
            }
            Toggle("Set Aside Bills Still Due", isOn: $includeBills)
            Toggle("Show on Home", isOn: $showOnHome)
        } header: {
            Text("Choices")
        } footer: {
            Text("Carrying over compares last month's overall budget with what was spent then, worked out from your records each time.")
        }
    }

    private func notes(_ r: DailyAllowanceReport) -> some View {
        Section {
            if let p = r.projection {
                VStack(alignment: .leading, spacing: 4) {
                    Label("Projection, not a record", systemImage: "chart.line.uptrend.xyaxis").font(.subheadline.weight(.semibold))
                    Text(projectionText(p, r)).font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                .accessibilityElement(children: .combine)
            }
            if r.otherCurrencyExpenseCount > 0 {
                Label(r.otherCurrencyExpenseCount == 1 ? "1 expense this month in another currency isn't included. Nothing is converted."
                      : "\(r.otherCurrencyExpenseCount) expenses this month in other currencies aren't included. Nothing is converted.",
                      systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func projectionText(_ p: AllowanceProjection, _ r: DailyAllowanceReport) -> String {
        let base = "At your average of \(p.averagePerDayMinorUnits.money(r.currencyCode)) a day over the last \(p.basedOnDays) days, plus bills still due, you'd spend about \(p.projectedMonthMinorUnits.money(r.currencyCode)) this month."
        guard r.state == .measured else { return base }
        if p.differenceFromBudgetMinorUnits > 0 {
            return base + " That's \(p.differenceFromBudgetMinorUnits.money(r.currencyCode)) over budget."
        }
        return base + " That's \(p.differenceFromBudgetMinorUnits.magnitudeClamped.money(r.currencyCode)) under budget."
    }

    private func remove(_ reserve: SpendingReserveRecord) {
        do {
            try app.reserves.delete(id: reserve.id)
        } catch {
            removeFailure = (error as? LocalizedError)?.errorDescription ?? "This couldn't be removed."
        }
    }
}

// MARK: Month chart

/// Spending so far this month against an even pace to the budget. A dashed line continues the
/// average to the end of the month and is labelled as a projection.
struct AllowanceMonthChart: View {
    let report: DailyAllowanceReport
    let records: [TransactionRecord]
    let calendar: Calendar

    private struct Point: Identifiable {
        var day: Int
        var value: Double
        var series: String
        var id: String { "\(series)-\(day)" }
    }

    private var points: [Point] {
        let code = report.currencyCode
        var byDay: [Int: Int64] = [:]
        for r in records where r.transactionType == .expense && r.currencyCode == code {
            let date = r.reportingDate(in: calendar)
            guard report.month.contains(date) else { continue }
            let day = calendar.component(.day, from: date)
            byDay[day, default: 0] = byDay[day, default: 0].addingClamped(r.clampedSignedMinorUnits)
        }
        var result: [Point] = []
        var running: Int64 = 0
        for day in 1...report.today.day {
            running = running.addingClamped(byDay[day] ?? 0)
            result.append(Point(day: day, value: CurrencyMath.plotValue(running, currencyCode: code), series: "Spent"))
        }
        let budget = report.budgetMinorUnits.addingClamped(report.rolloverMinorUnits)
        result.append(Point(day: 1, value: 0, series: "Even pace"))
        result.append(Point(day: report.daysInMonth, value: CurrencyMath.plotValue(budget, currencyCode: code), series: "Even pace"))
        if let p = report.projection {
            result.append(Point(day: report.today.day, value: CurrencyMath.plotValue(running, currencyCode: code), series: "Projection"))
            result.append(Point(day: report.daysInMonth, value: CurrencyMath.plotValue(p.projectedMonthMinorUnits, currencyCode: code),
                                series: "Projection"))
        }
        return result
    }

    var body: some View {
        Section {
            Chart(points) { p in
                LineMark(x: .value("Day", p.day), y: .value("Amount", p.value))
                    .foregroundStyle(by: .value("Series", p.series))
                    .lineStyle(p.series == "Spent" ? StrokeStyle(lineWidth: 3) : StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    .interpolationMethod(.monotone)
            }
            .chartForegroundStyleScale(["Spent": Theme.brand, "Even pace": Theme.textSecondary, "Projection": Theme.warning])
            .chartXScale(domain: 1...max(2, report.daysInMonth))
            .chartYAxis { AxisMarks(position: .leading) }
            .chartFrame(height: 180)
            .accessibilityLabel("Spending this month")
            .accessibilityValue("\(report.spentThisMonthMinorUnits.money(report.currencyCode)) spent so far, budget \(report.budgetMinorUnits.addingClamped(report.rolloverMinorUnits).money(report.currencyCode))")
        } header: {
            Text("This Month")
        }
    }
}

// MARK: Set aside editor

enum ReserveEditorRoute: Identifiable {
    case new(currencyCode: String, monthKey: Int)
    case edit(SpendingReserveRecord)

    var id: String {
        switch self {
        case .new(let code, let month): "new-\(code)-\(month)"
        case .edit(let r): r.id.uuidString
        }
    }
}

struct ReserveEditorView: View {
    let route: ReserveEditorRoute
    /// Saves and returns nil, or returns the message to show.
    let save: (SpendingReserveRecord) -> String?
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var amountText = ""
    @State private var message: String?
    @FocusState private var focused: Bool

    private var base: SpendingReserveRecord {
        switch route {
        case .new(let code, let month):
            SpendingReserveRecord(title: "", amountMinorUnits: 0, currencyCode: code, monthKey: month, createdAt: .now)
        case .edit(let r): r
        }
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    TextField("Name, such as Birthday dinner", text: $title)
                        .textInputAutocapitalization(.sentences)
                    TextField("Amount", text: $amountText)
                        .keyboardType(.decimalPad)
                        .focused($focused)
                        .monospacedDigit()
                } footer: {
                    Text("In \(base.currencyCode), for this month only. It lowers your daily allowance until you remove it.")
                }
                if let message {
                    Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
                }
            }
            .keepsTyping([title, amountText])
            .navigationTitle(isNew ? "Set Money Aside" : "Edit Amount Set Aside")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { submit() } }
            }
            .onAppear {
                title = base.title
                amountText = base.amountMinorUnits > 0 ? TransactionDraft.editableAmount(base.amountMinorUnits, currencyCode: base.currencyCode) : ""
                if isNew { focused = true }
            }
        }
    }

    private var isNew: Bool { if case .new = route { true } else { false } }

    private func submit() {
        guard let amount = CurrencyMath.parseTyped(amountText, currencyCode: base.currencyCode), amount > 0 else {
            message = SpendingReserveError.invalidAmount.errorDescription
            return
        }
        var r = base
        r.title = title
        r.amountMinorUnits = amount
        if let problem = save(r) {
            message = problem
        } else {
            dismiss()
        }
    }
}
