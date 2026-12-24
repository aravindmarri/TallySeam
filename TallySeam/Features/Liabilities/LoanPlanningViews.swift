import SwiftData
import SwiftUI

// Estimates only. Nothing on these screens reads a bank, moves money or changes a record. Every figure comes from
// `LoanAmortization`, `ExtraPaymentSimulator` or `RepaymentPlanner` and is labelled as an estimate.

/// The banner every estimate screen opens with.
struct EstimateBanner: View {
    let text: String

    var body: some View {
        Label {
            Text(text).font(.footnote)
        } icon: {
            Image(systemName: "function").foregroundStyle(Theme.brand)
        }
        .accessibilityElement(children: .combine)
    }
}

struct AssumptionsSection: View {
    let assumptions: [String]

    var body: some View {
        Section("How This Is Worked Out") {
            ForEach(assumptions, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.textSecondary) }
        }
    }
}

enum PlanText {
    /// "2 years 3 months" for a number of months.
    static func duration(months: Int) -> String {
        let years = months / 12, rest = months % 12
        var parts: [String] = []
        if years > 0 { parts.append(years == 1 ? "1 year" : "\(years) years") }
        if rest > 0 || parts.isEmpty { parts.append(rest == 1 ? "1 month" : "\(rest) months") }
        return parts.joined(separator: " ")
    }

    static func payments(_ count: Int) -> String { count == 1 ? "1 payment" : "\(count) payments" }
}

// MARK: Repayment schedule

struct AmortizationScheduleView: View {
    let loanName: String
    let currencyCode: String
    let schedule: AmortizationSchedule
    let assumptions: [String]
    @State private var showAll = false

    private static let firstRows = 24

    var body: some View {
        let rows = showAll ? schedule.rows : Array(schedule.rows.prefix(Self.firstRows))
        BrandList {
            Section {
                EstimateBanner(text: "An estimate from the balance, rate and payment you entered. Your lender's figures are the ones that count.")
                LabeledContent("Estimated payoff", value: LoanText.month(schedule.payoffDate))
                LabeledContent("Payments left", value: "\(schedule.paymentCount)")
                LabeledContent("Estimated interest left", value: schedule.totalInterestMinorUnits.loanMoney(currencyCode))
                LabeledContent("Estimated total to pay", value: schedule.totalPaidMinorUnits.loanMoney(currencyCode))
            }
            Section("Estimated Payments") {
                ForEach(rows) { row in ScheduleRow(row: row, currencyCode: currencyCode) }
                if !showAll && schedule.rows.count > Self.firstRows {
                    Button("Show All \(schedule.rows.count) Payments") { showAll = true }
                }
            }
            AssumptionsSection(assumptions: assumptions)
        }
        .brandScreen()
        .navigationTitle("Repayment Schedule")
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct ScheduleRow: View {
    let row: AmortizationRow
    let currencyCode: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("\(row.index). \(LoanText.day(row.date))").font(.subheadline.weight(.medium))
                Spacer()
                Text(row.paymentMinorUnits.loanMoney(currencyCode)).font(.subheadline).monospacedDigit()
            }
            Text("Principal \(row.principalMinorUnits.loanMoney(currencyCode)) · Interest \(row.interestMinorUnits.loanMoney(currencyCode))")
                .font(.caption).foregroundStyle(Theme.textSecondary)
            Text("Balance after \(row.balanceMinorUnits.loanMoney(currencyCode))").font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: Extra payment simulator

struct ExtraPaymentSimulatorView: View {
    let loanName: String
    let currencyCode: String
    let base: AmortizationInput
    let assumptions: [String]
    @Environment(AppContainer.self) private var app
    @State private var extraText = ""
    @State private var oneTimeText = ""
    @State private var oneTimeDate = Date.now
    @State private var paymentText = ""
    @State private var changeDate = false
    @State private var firstDate = Date.now
    @State private var rateText = ""
    @State private var rateFrom = Date.now

    private var calendar: Calendar { app.finance.calendar }

    /// The scenario, or a message when something typed isn't a valid amount or rate.
    private var scenario: Result<ExtraPaymentScenario, SimulatorInputProblem> {
        var s = ExtraPaymentScenario()
        func amount(_ text: String) -> Result<Int64?, SimulatorInputProblem> {
            let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { return .success(nil) }
            guard let v = CurrencyMath.parseTyped(t, currencyCode: currencyCode), v > 0 else { return .failure(.amount) }
            return .success(v)
        }
        switch amount(extraText) {
        case .success(let v): s.extraPerPaymentMinorUnits = v ?? 0
        case .failure(let e): return .failure(e)
        }
        switch amount(oneTimeText) {
        case .success(let v):
            s.oneTimeExtraMinorUnits = v ?? 0
            if v != nil { s.oneTimeExtraDate = oneTimeDate }
        case .failure(let e): return .failure(e)
        }
        switch amount(paymentText) {
        case .success(let v): s.paymentMinorUnits = v
        case .failure(let e): return .failure(e)
        }
        if changeDate { s.firstPaymentDate = firstDate }
        let r = rateText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !r.isEmpty {
            guard let rate = LoanRate.parse(r) else { return .failure(.rate) }
            s.newRateMilliPercent = rate
            s.newRateFrom = rateFrom
        }
        return .success(s)
    }

    var body: some View {
        BrandForm {
            Section {
                EstimateBanner(text: "Try a change and see an estimate. Nothing here is saved, and no payment is made or recorded.")
            }
            Section {
                amountField("Extra with every payment", $extraText, id: "simulator.extra")
                amountField("One-time extra", $oneTimeText, id: "simulator.oneTime")
                if !oneTimeText.isEmpty { DatePicker("Paid on", selection: $oneTimeDate, in: Date.now..., displayedComponents: .date) }
            } header: {
                Text("Pay Extra")
            } footer: {
                Text("This assumes your lender puts extra money toward principal on the day it is paid. Some lenders apply it to future payments or fees instead, so check with yours.")
            }
            Section("Change the Plan") {
                amountField("Different regular payment", $paymentText, id: "simulator.payment",
                            prompt: TransactionDraft.editableAmount(base.paymentMinorUnits, currencyCode: currencyCode))
                Toggle("Different next payment date", isOn: $changeDate)
                if changeDate { DatePicker("Next payment", selection: $firstDate, in: Date.now..., displayedComponents: .date) }
                LabeledContent("Different yearly rate") {
                    TextField("%", text: $rateText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                        .accessibilityLabel("Different yearly rate")
                }
                if !rateText.isEmpty { DatePicker("Rate from", selection: $rateFrom, in: Date.now..., displayedComponents: .date) }
            }
            resultSection
            AssumptionsSection(assumptions: assumptions)
        }
        .navigationTitle("Extra Payment Simulator")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            oneTimeDate = base.firstPaymentDate
            firstDate = base.firstPaymentDate
            rateFrom = base.firstPaymentDate
        }
    }

    private func amountField(_ title: String, _ text: Binding<String>, id: String, prompt: String = "0") -> some View {
        LabeledContent(title) {
            TextField(prompt, text: text).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                .accessibilityLabel(title)
                .accessibilityIdentifier(id)
        }
    }

    @ViewBuilder
    private var resultSection: some View {
        switch scenario {
        case .failure(let problem):
            Section { Label(problem.message, systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning) }
        case .success(let s):
            switch ExtraPaymentSimulator.compare(base: base, scenario: s, calendar: calendar) {
            case .failure(let problem):
                Section { Label(problem.message(currencyCode: currencyCode), systemImage: "info.circle").font(.footnote) }
            case .success(let c):
                Section {
                    comparisonRow("Estimated payoff", now: LoanText.month(c.baseline.payoffDate), then: LoanText.month(c.scenario.payoffDate),
                                  changed: s.changesAnything)
                    comparisonRow("Payments left", now: "\(c.baseline.paymentCount)", then: "\(c.scenario.paymentCount)", changed: s.changesAnything)
                    comparisonRow("Estimated interest left", now: c.baseline.totalInterestMinorUnits.loanMoney(currencyCode),
                                  then: c.scenario.totalInterestMinorUnits.loanMoney(currencyCode), changed: s.changesAnything)
                    if s.changesAnything { Text(summary(c)).font(.subheadline.weight(.medium)).accessibilityIdentifier("simulator.summary") }
                } header: {
                    Text(s.changesAnything ? "Estimated Difference" : "Current Estimate")
                } footer: {
                    Text("An estimate, not a quote. Your records are not changed.")
                }
            }
        }
    }

    private func comparisonRow(_ title: String, now: String, then: String, changed: Bool) -> some View {
        LabeledContent(title) {
            VStack(alignment: .trailing, spacing: 2) {
                Text(changed ? then : now).monospacedDigit()
                if changed && now != then { Text("now \(now)").font(.caption).foregroundStyle(Theme.textSecondary).monospacedDigit() }
            }
        }
    }

    private func summary(_ c: ExtraPaymentComparison) -> String {
        let saved = c.interestSavedMinorUnits
        let periods = base.frequency.periodsPerYear
        let months = abs(c.paymentsSaved) * 12 / max(1, periods)
        let time = months > 0 ? PlanText.duration(months: months) : PlanText.payments(abs(c.paymentsSaved))
        var parts: [String] = []
        if c.paymentsSaved > 0 { parts.append("about \(time) sooner") } else if c.paymentsSaved < 0 { parts.append("about \(time) later") }
        if saved > 0 {
            parts.append("about \(saved.loanMoney(currencyCode)) less interest")
        } else if saved < 0 {
            parts.append("about \(saved.magnitudeClamped.loanMoney(currencyCode)) more interest")
        }
        return parts.isEmpty ? "No difference from the current estimate." : "Estimated: " + parts.joined(separator: " and ") + "."
    }
}

enum SimulatorInputProblem: Error {
    case amount, rate
    var message: String {
        switch self {
        case .amount: "One of the amounts isn't valid."
        case .rate: "Enter the yearly rate as a number between 0 and 100."
        }
    }
}

// MARK: Repayment planner

/// Compares ways of sharing extra money between loans. A projection only: it never starts a payment, and the best
/// order for a person depends on things TallySeam doesn't know.
struct DebtPlannerView: View {
    @Environment(AppContainer.self) private var app
    @FullLedger private var ledger
    @Query private var settings: [AppSettings]
    @State private var currencyCode: String?
    @State private var strategy = RepaymentStrategy.avalanche
    @State private var extraText = ""
    @State private var customOrder: [UUID] = []
    @State private var manualText: [UUID: String] = [:]

    private var calendar: Calendar { app.finance.calendar }

    var body: some View {
        let ledger = self.ledger
        let now = Date.now
        let candidates = PlannerCandidates.make(ledger: ledger, now: now, calendar: calendar)
        let currencies = Array(Set(candidates.included.map(\.currencyCode))).sorted()
        let code = currencyCode ?? currencies.first ?? (settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode)
        let debts = candidates.included.filter { $0.currencyCode == code }.map(\.debt)
        BrandForm {
            Section {
                EstimateBanner(text: "A projection to help you compare. It never makes or schedules a payment, and no single order suits everyone.")
            }
            if debts.isEmpty {
                Section {
                    Text("Add a loan with a balance, a rate and a regular payment to compare repayment plans.").foregroundStyle(Theme.textSecondary)
                }
            } else {
                if currencies.count > 1 {
                    Section {
                        Picker("Currency", selection: Binding(get: { code }, set: { currencyCode = $0 })) {
                            ForEach(currencies, id: \.self) { Text($0).tag($0) }
                        }
                    } footer: { Text("Loans in different currencies are planned separately and never added together.") }
                }
                Section {
                    Picker("Plan", selection: $strategy) {
                        ForEach(RepaymentStrategy.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("planner.strategy")
                    Text(strategy.summary).font(.footnote).foregroundStyle(Theme.textSecondary)
                    if strategy != .manual {
                        LabeledContent("Extra each month") {
                            TextField("0", text: $extraText).keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit()
                                .accessibilityLabel("Extra each month")
                                .accessibilityIdentifier("planner.extra")
                        }
                    }
                }
                debtsSection(debts, code: code)
                resultSection(debts, code: code, now: now)
            }
            if !candidates.excluded.isEmpty {
                Section {
                    ForEach(candidates.excluded, id: \.name) { item in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(item.name)
                            Text(item.reason).font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                    }
                } header: { Text("Not Included") } footer: {
                    Text("These are left out because an estimate would not be reliable. Keep tracking them from your statements.")
                }
            }
        }
        .navigationTitle("Repayment Planner")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { if strategy == .custom { EditButton() } }
    }

    private func ordered(_ debts: [PlannerDebt]) -> [PlannerDebt] {
        let listed = customOrder.compactMap { id in debts.first { $0.id == id } }
        return listed + debts.filter { d in !customOrder.contains(d.id) }
    }

    @ViewBuilder
    private func debtsSection(_ debts: [PlannerDebt], code: String) -> some View {
        Section {
            switch strategy {
            case .custom:
                ForEach(ordered(debts)) { d in debtRow(d, code: code) }
                    .onMove { from, to in
                        var ids = ordered(debts).map(\.id)
                        ids.move(fromOffsets: from, toOffset: to)
                        customOrder = ids
                    }
            case .manual:
                ForEach(debts) { d in
                    LabeledContent {
                        TextField("Extra", text: Binding(get: { manualText[d.id] ?? "" }, set: { manualText[d.id] = $0 }))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing).monospacedDigit().frame(maxWidth: 110)
                            .accessibilityLabel("Extra each month for \(d.name)")
                    } label: { debtRow(d, code: code) }
                }
            case .snowball, .avalanche:
                ForEach(debts) { d in debtRow(d, code: code) }
            }
        } header: {
            Text("Loans in This Plan")
        } footer: {
            if strategy == .custom { Text("Tap Edit and drag to set the order. Extra money goes to the first loan until it is paid off.") }
        }
    }

    private func debtRow(_ d: PlannerDebt, code: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(d.name)
            Text("\(d.balanceMinorUnits.loanMoney(code)) · \(LoanRate.format(d.rateMilliPercent)) · \(d.monthlyPaymentMinorUnits.loanMoney(code)) a month")
                .font(.caption).foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func resultSection(_ debts: [PlannerDebt], code: String, now: Date) -> some View {
        let minimum = debts.map(\.monthlyPaymentMinorUnits).clampedSum()
        let extraTrimmed = extraText.trimmingCharacters(in: .whitespacesAndNewlines)
        let extra: Int64? = extraTrimmed.isEmpty ? 0 : CurrencyMath.parseTyped(extraTrimmed, currencyCode: code)
        let manual = manualExtras(debts, code: code)
        if extra == nil || manual == nil {
            Section { Label("One of the amounts isn't valid.", systemImage: "exclamationmark.circle").foregroundStyle(Theme.warning) }
        } else {
            let budget = minimum.addingClamped(extra ?? 0)
            let chosen = RepaymentPlanner.plan(debts: debts, monthlyBudget: budget, strategy: strategy, customOrder: customOrder, manualExtras: manual ?? [:])
            let baseline = RepaymentPlanner.plan(debts: debts, monthlyBudget: minimum, strategy: .manual)
            switch chosen {
            case .failure(let problem):
                Section { Label(Self.message(problem, code: code), systemImage: "info.circle").font(.footnote) }
            case .success(let result):
                Section {
                    LabeledContent("Estimated debt-free", value: LoanText.month(calendar.date(byAdding: .month, value: result.months, to: now) ?? now))
                    LabeledContent("Time", value: PlanText.duration(months: result.months))
                    LabeledContent("Estimated interest", value: result.totalInterestMinorUnits.loanMoney(code))
                    if case .success(let b) = baseline, b.months != result.months || b.totalInterestMinorUnits != result.totalInterestMinorUnits {
                        Text(Self.difference(result, from: b, code: code)).font(.subheadline.weight(.medium))
                            .accessibilityIdentifier("planner.summary")
                    }
                } header: {
                    Text("Estimate")
                } footer: {
                    Text("Compared with making only the regular payments. Interest is estimated monthly from each balance and rate; your lenders' figures will differ.")
                }
                Section("Estimated Payoff Order") {
                    ForEach(Array(result.outcomes.enumerated()), id: \.element.id) { index, o in
                        LabeledContent {
                            Text(LoanText.month(calendar.date(byAdding: .month, value: o.payoffMonth, to: now) ?? now)).monospacedDigit()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(index + 1). \(o.name)")
                                Text("Estimated interest \(o.interestMinorUnits.loanMoney(code))").font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                }
            }
        }
    }

    /// The typed extra for each loan, or nil when one of them isn't a valid amount.
    private func manualExtras(_ debts: [PlannerDebt], code: String) -> [UUID: Int64]? {
        var out: [UUID: Int64] = [:]
        for d in debts {
            let t = (manualText[d.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if t.isEmpty { continue }
            guard let v = CurrencyMath.parseTyped(t, currencyCode: code) else { return nil }
            out[d.id] = v
        }
        return out
    }

    private static func difference(_ r: PlannerResult, from b: PlannerResult, code: String) -> String {
        var parts: [String] = []
        if b.months > r.months { parts.append("about \(PlanText.duration(months: b.months - r.months)) sooner") }
        if b.months < r.months { parts.append("about \(PlanText.duration(months: r.months - b.months)) later") }
        let saved = b.totalInterestMinorUnits.subtractingClamped(r.totalInterestMinorUnits)
        if saved > 0 { parts.append("about \(saved.loanMoney(code)) less interest") }
        if saved < 0 { parts.append("about \(saved.magnitudeClamped.loanMoney(code)) more interest") }
        return "Estimated: " + parts.joined(separator: " and ") + "."
    }

    private static func message(_ p: PlannerProblem, code: String) -> String {
        switch p {
        case .noDebts: "Nothing is owed on these loans."
        case .budgetBelowMinimum(let minimum): "The regular payments come to \(minimum.loanMoney(code)) a month."
        case .paymentDoesNotCoverInterest(let name): "The payment on \(name) doesn't cover its estimated monthly interest, so no payoff can be estimated. Check its rate and payment."
        case .tooLong: "At these payments it would take longer than 60 years, so no plan is shown."
        case .invalidInput: "There isn't enough information for a plan."
        }
    }
}

/// Which loans a plan can honestly include.
struct PlannerCandidates: Equatable, Sendable {
    struct Included: Equatable, Sendable {
        var debt: PlannerDebt
        var currencyCode: String
    }
    struct Excluded: Equatable, Sendable {
        var name: String
        var reason: String
    }
    var included: [Included] = []
    var excluded: [Excluded] = []

    static func make(ledger: LiabilityLedger, now: Date, calendar: Calendar) -> PlannerCandidates {
        var c = PlannerCandidates()
        for loan in ledger.loans.sorted(by: { ($0.name, $0.id.uuidString) < ($1.name, $1.id.uuidString) }) where loan.status.isOpen {
            guard let balance = ledger.balance(of: loan, asOf: now, calendar: calendar), balance.principalMinorUnits > 0 else { continue }
            if loan.status.paymentsPaused {
                c.excluded.append(.init(name: loan.name, reason: "Payments are paused."))
            } else if loan.kind.isRevolving {
                c.excluded.append(.init(name: loan.name, reason: "The balance changes as you use it."))
            } else if let rate = loan.rate(on: now, changes: ledger.rateChanges), let payment = loan.paymentMinorUnits, payment > 0 {
                let monthly = CurrencyMath.clampedAmount(payment).multipliedClamped(by: Int64(loan.frequency.periodsPerYear)) / 12
                guard monthly > 0 else { continue }
                c.included.append(.init(debt: PlannerDebt(id: loan.id, name: loan.name, balanceMinorUnits: balance.principalMinorUnits,
                                                          rateMilliPercent: rate, monthlyPaymentMinorUnits: monthly),
                                        currencyCode: loan.currencyCode))
            } else {
                c.excluded.append(.init(name: loan.name, reason: loan.paymentMinorUnits == nil ? "The regular payment isn't set." : "The interest rate isn't known."))
            }
        }
        return c
    }
}
