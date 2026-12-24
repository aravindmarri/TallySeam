import Charts
import SwiftData
import SwiftUI

/// One loan: what is owed and as of when, what has been confirmed, recorded history and, where it can be worked out
/// honestly, an estimate that is labelled as one.
struct LoanDetailView: View {
    let loanId: UUID
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @FullLedger private var ledger
    @Query private var bills: [RecurringBill]
    @State private var paymentRoute: LoanPaymentRoute?
    @State private var balanceRoute: LoanBalanceRoute?
    @State private var editing: LoanRecord?
    @State private var confirmDelete = false
    @State private var errorMessage: String?
    @State private var pendingEventDelete: LoanBalanceEventRecord?
    @State private var pendingRateDelete: LoanRateChangeRecord?
    @State private var deleteFailure: String?

    private var calendar: Calendar { app.finance.calendar }

    var body: some View {
        let ledger = self.ledger
        Group {
            if let loan = ledger.loans.first(where: { $0.id == loanId }) {
                content(loan, ledger: ledger)
            } else {
                ContentUnavailableView("Loan Deleted", systemImage: "trash")
            }
        }
        .sheet(item: $paymentRoute) { RecordLoanPaymentView(route: $0) }
        .sheet(item: $editing) { LoanSetupView(route: .edit($0)) }
        .alert("Something Went Wrong", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .deleteFailureNotice($deleteFailure)
        .askFirstDelete("Delete Balance Entry?", item: $pendingEventDelete) { e in
            "\(e.kind.title) on \(LoanText.day(e.date)). The loan's balance is worked out again without it."
        } perform: { e in
            do { try app.liabilities.deleteBalanceEvent(id: e.id) } catch {
                deleteFailure = "A loan keeps at least one reported balance. Add a newer balance before deleting this one."
            }
        }
        .askFirstDelete("Delete Rate Change?", item: $pendingRateDelete) { c in
            "\(LoanRate.format(c.rateMilliPercent)) from \(LoanText.day(c.effectiveDate))."
        } perform: { c in
            do { try app.liabilities.deleteRateChange(id: c.id) } catch { deleteFailure = error.localizedDescription }
        }
    }

    private func content(_ loan: LoanRecord, ledger: LiabilityLedger) -> some View {
        let now = Date.now
        let balance = ledger.balance(of: loan, asOf: now, calendar: calendar)
        let totals = LoanMath.totals(loanId: loan.id, events: ledger.events, payments: ledger.payments)
        let plan = LoanProjection.plan(loan: loan, balance: balance, rateChanges: ledger.rateChanges, now: now, calendar: calendar)
        let payments = ledger.payments.filter { $0.loanId == loan.id }.sorted { $0.date > $1.date }
        let events = ledger.events.filter { $0.loanId == loan.id }.sorted { ($0.date, $0.createdAt) > ($1.date, $1.createdAt) }
        return BrandList {
            Section { LoanHeaderCard(loan: loan, balance: balance, rateText: LoanText.rate(loan, changes: ledger.rateChanges, now: now)) }
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
            actionsSection(loan)
            if let b = balance, b.unallocatedPaymentCount > 0 || b.overpaidMinorUnits > 0 { noticeSection(b, loan: loan) }
            factsSection(loan, ledger: ledger, now: now)
            LoanBalanceChartSection(loan: loan, history: LoanMath.history(loanId: loan.id, events: ledger.events, payments: ledger.payments,
                                                                         through: now, calendar: calendar), plan: plan, calendar: calendar)
            breakdownSection(totals, loan: loan)
            estimateSection(plan, loan: loan)
            paymentsSection(payments, loan: loan)
            eventsSection(events, loan: loan)
            ratesSection(ledger.rateChanges.filter { $0.loanId == loan.id }.sorted { $0.effectiveDate > $1.effectiveDate }, loan: loan)
            remindersSection(loan)
            if !loan.notes.isEmpty { Section("Notes") { Text(loan.notes) } }
            manageSection(loan)
        }
        .brandScreen()
        .navigationTitle(loan.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Edit") { editing = loan } }
        .sheet(item: $balanceRoute) { LoanBalanceEditorView(route: $0, currencyCode: loan.currencyCode) }
        .alert("Delete This Loan?", isPresented: $confirmDelete) {
            Button("Delete Loan", role: .destructive) {
                do {
                    try app.liabilities.deleteLoan(id: loan.id)
                    dismiss()
                } catch { errorMessage = error.localizedDescription }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its balance history and payment breakdowns are deleted. The transactions that paid it are kept and count as ordinary transactions again.")
        }
    }

    // MARK: Sections

    private func actionsSection(_ loan: LoanRecord) -> some View {
        Section {
            if loan.status.isOpen {
                Button { paymentRoute = .record(loanId: loan.id, kind: .regular) } label: {
                    Label("Record Payment", systemImage: "plus.circle.fill")
                }
                .accessibilityIdentifier("loan.recordPayment")
                Button { paymentRoute = .record(loanId: loan.id, kind: .extra) } label: {
                    Label("Extra Payment", systemImage: "arrow.up.forward.circle")
                }
            }
            Button { balanceRoute = .update(loanId: loan.id) } label: { Label("Update Balance", systemImage: "arrow.triangle.2.circlepath") }
                .accessibilityIdentifier("loan.updateBalance")
        }
    }

    private func noticeSection(_ b: LoanBalance, loan: LoanRecord) -> some View {
        Section {
            if b.unallocatedPaymentCount > 0 {
                Label {
                    Text("\(b.unallocatedPaymentCount == 1 ? "1 payment" : "\(b.unallocatedPaymentCount) payments") (\(b.unallocatedMinorUnits.loanMoney(loan.currencyCode))) since your last balance update \(b.unallocatedPaymentCount == 1 ? "has" : "have") no breakdown, so the balance above hasn't gone down for \(b.unallocatedPaymentCount == 1 ? "it" : "them").")
                } icon: { Image(systemName: "chart.pie").foregroundStyle(Theme.brand) }
                .font(.footnote)
            }
            if b.overpaidMinorUnits > 0 {
                Label {
                    Text("Confirmed principal is \(b.overpaidMinorUnits.loanMoney(loan.currencyCode)) more than the balance you reported. Update the balance from your statement.")
                } icon: { Image(systemName: "info.circle").foregroundStyle(Theme.brand) }
                .font(.footnote)
            }
        }
    }

    private func factsSection(_ loan: LoanRecord, ledger: LiabilityLedger, now: Date) -> some View {
        Section("Details") {
            LabeledContent("Type", value: loan.kind.title)
            if !loan.lender.isEmpty { LabeledContent("Lender", value: loan.lender) }
            if let group = loan.groupName { LabeledContent("Group", value: group) }
            if let asset = loan.assetName, let label = loan.kind.assetLabel { LabeledContent(label, value: asset) }
            LabeledContent("Status", value: loan.status.title)
            if let original = loan.originalPrincipalMinorUnits {
                LabeledContent("Original amount", value: "\(original.loanMoney(loan.currencyCode))\(loan.originalPrincipalIsEstimate ? " (estimate)" : "")")
            }
            LabeledContent("Interest", value: LoanText.rate(loan, changes: ledger.rateChanges, now: now))
            if let promo = loan.promoRateMilliPercent, let end = loan.promoEndDate, end > now {
                LabeledContent("Promotional rate", value: "\(LoanRate.format(promo)) until \(LoanText.day(end))")
            }
            LabeledContent("Regular payment", value: LoanText.payment(loan) ?? "Not set")
            if let next = loan.nextPaymentDate, !loan.status.paymentsPaused { LabeledContent("Next payment", value: LoanText.day(next)) }
            if let term = loan.termMonths { LabeledContent("Term", value: "\(term) months") }
            if let start = loan.startDate { LabeledContent("Started", value: LoanText.day(start)) }
            if let end = loan.maturityDate { LabeledContent("Matures", value: LoanText.day(end)) }
            if let end = loan.graceEndDate, loan.status.paymentsPaused { LabeledContent("\(loan.status.title) ends", value: LoanText.day(end)) }
        }
    }

    @ViewBuilder
    private func breakdownSection(_ t: LoanTotals, loan: LoanRecord) -> some View {
        let code = loan.currencyCode
        if t.paymentCount > 0 {
            Section {
                PrincipalInterestBar(principal: t.principalPaidMinorUnits, interest: t.interestPaidMinorUnits,
                                     other: t.feesPaidMinorUnits.addingClamped(t.escrowPaidMinorUnits).addingClamped(t.insurancePaidMinorUnits)
                                        .addingClamped(t.otherPaidMinorUnits))
                LabeledContent("Principal repaid", value: t.principalPaidMinorUnits.loanMoney(code))
                LabeledContent("Interest paid", value: t.interestPaidMinorUnits.loanMoney(code))
                if t.feesPaidMinorUnits > 0 { LabeledContent("Fees paid", value: t.feesPaidMinorUnits.loanMoney(code)) }
                if t.escrowPaidMinorUnits > 0 { LabeledContent("Escrow paid", value: t.escrowPaidMinorUnits.loanMoney(code)) }
                if t.insurancePaidMinorUnits > 0 { LabeledContent("Insurance paid", value: t.insurancePaidMinorUnits.loanMoney(code)) }
                if t.otherPaidMinorUnits > 0 { LabeledContent("Other charges", value: t.otherPaidMinorUnits.loanMoney(code)) }
                if t.unallocatedCount > 0 {
                    LabeledContent("Without a breakdown", value: t.unallocatedMinorUnits.loanMoney(code))
                }
                LabeledContent("Total cash paid", value: t.cashPaidMinorUnits.loanMoney(code)).fontWeight(.semibold)
            } header: {
                Text("Confirmed So Far")
            } footer: {
                Text("From the payments recorded in TallySeam, not the loan's whole life.")
            }
        }
    }

    @ViewBuilder
    private func estimateSection(_ plan: LoanProjectionPlan, loan: LoanRecord) -> some View {
        switch plan {
        case .manual(let reason):
            Section {
                Label(reason, systemImage: "hand.raised").font(.footnote).foregroundStyle(Theme.textSecondary)
            } header: {
                Text("Tracked by Hand")
            }
        case .estimate(let input, let assumptions, let paymentWasEstimated):
            Section {
                switch LoanAmortization.schedule(input, calendar: calendar) {
                case .success(let schedule):
                    LabeledContent("Estimated payoff", value: LoanText.month(schedule.payoffDate))
                    LabeledContent("Payments left", value: "\(schedule.paymentCount)")
                    LabeledContent("Interest still to pay", value: schedule.totalInterestMinorUnits.loanMoney(loan.currencyCode))
                    if paymentWasEstimated {
                        LabeledContent("Payment used", value: "\(input.paymentMinorUnits.loanMoney(loan.currencyCode)) (estimate)")
                    }
                    NavigationLink { AmortizationScheduleView(loanName: loan.name, currencyCode: loan.currencyCode, schedule: schedule, assumptions: assumptions) } label: {
                        Label("Repayment Schedule", systemImage: "tablecells")
                    }
                    NavigationLink { ExtraPaymentSimulatorView(loanName: loan.name, currencyCode: loan.currencyCode, base: input, assumptions: assumptions) } label: {
                        Label("Extra Payment Simulator", systemImage: "slider.horizontal.3")
                    }
                case .failure(let problem):
                    Label(problem.message(currencyCode: loan.currencyCode), systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.textSecondary)
                }
            } header: {
                Text("Estimate")
            } footer: {
                Text("An estimate from what you entered, not a figure from your lender. It never changes your records.")
            }
        }
    }

    @ViewBuilder
    private func paymentsSection(_ payments: [LoanPaymentFact], loan: LoanRecord) -> some View {
        if !payments.isEmpty {
            Section("Payment History") {
                ForEach(payments) { p in
                    NavigationLink { TransactionDetailView(transactionID: p.payment.transactionId) } label: {
                        LoanPaymentRow(payment: p, currencyCode: loan.currencyCode)
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Breakdown") { paymentRoute = .allocate(paymentId: p.id) }.tint(Theme.brand)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func eventsSection(_ events: [LoanBalanceEventRecord], loan: LoanRecord) -> some View {
        Section {
            ForEach(events) { e in
                LabeledContent {
                    Text(e.kind == .reportedBalance ? e.amountMinorUnits.loanMoney(loan.currencyCode)
                                                    : "\(e.kind.sign > 0 ? "+" : "−")\(e.amountMinorUnits.loanMoney(loan.currencyCode))")
                        .monospacedDigit()
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(e.kind.title)
                        Text(e.note.isEmpty ? LoanText.day(e.date) : "\(LoanText.day(e.date)) · \(e.note)").font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    AskFirstDeleteButton { pendingEventDelete = e }
                }
            }
            Button { balanceRoute = .change(loanId: loan.id) } label: { Label("Add a Balance Change", systemImage: "plus") }
        } header: {
            Text("Balance History")
        } footer: {
            Text(loan.kind.isEducation ? "Use a balance change for interest added to the principal (capitalized), more borrowed, or an amount your servicer confirmed as forgiven."
                                       : "Use a balance change for more borrowed, a charge added to the balance, or an amount written off.")
        }
    }

    @ViewBuilder
    private func ratesSection(_ changes: [LoanRateChangeRecord], loan: LoanRecord) -> some View {
        if loan.interestType == .variable || !changes.isEmpty {
            Section("Rate Changes") {
                ForEach(changes) { c in
                    LabeledContent(LoanRate.format(c.rateMilliPercent), value: "from \(LoanText.day(c.effectiveDate))")
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            AskFirstDeleteButton { pendingRateDelete = c }
                        }
                }
                Button { balanceRoute = .rate(loanId: loan.id) } label: { Label("Add a Rate Change", systemImage: "plus") }
            }
        }
    }

    @ViewBuilder
    private func remindersSection(_ loan: LoanRecord) -> some View {
        if loan.status.isOpen {
            Section {
                if let billId = loan.billId, let bill = bills.first(where: { $0.id == billId }) {
                    LabeledContent("Reminder", value: "On · next \(LoanText.day(bill.nextDueDate))")
                    Button("Turn Off Reminder") {
                        do {
                            try app.liabilities.disableReminder(loanId: loan.id, now: .now)
                            app.reminders.refresh()
                        } catch { errorMessage = error.localizedDescription }
                    }
                } else {
                    Button {
                        do {
                            try app.liabilities.enableReminder(loanId: loan.id, now: .now)
                            app.reminders.refresh()
                        } catch {
                            errorMessage = "Add the next payment date to the loan first."
                        }
                    } label: { Label("Remind Me Before Each Payment", systemImage: "bell") }
                }
            } footer: {
                Text("Reminders use your Bill Reminders settings and stay on this iPhone. Unless you turn on details there, a reminder says only that a bill is due: no loan name, lender or amount on the Lock Screen.")
            }
        }
    }

    private func manageSection(_ loan: LoanRecord) -> some View {
        Section {
            if loan.status.isOpen {
                Button("Mark as Paid Off") { setStatus(.paidOff, loan) }
            } else {
                Button("Reopen Loan") { setStatus(.active, loan) }
            }
            Button("Delete Loan", role: .destructive) { confirmDelete = true }
        }
    }

    private func setStatus(_ status: LoanStatus, _ loan: LoanRecord) {
        do { try app.liabilities.setStatus(status, loanId: loan.id, now: .now) } catch { errorMessage = error.localizedDescription }
    }
}

// MARK: Parts

struct LoanHeaderCard: View {
    let loan: LoanRecord
    let balance: LoanBalance?
    let rateText: String

    var body: some View {
        let progress = balance.flatMap { LoanMath.progress(original: loan.originalPrincipalMinorUnits, current: $0.principalMinorUnits) }
        VStack(alignment: .leading, spacing: 12) {
            Label(loan.lender.isEmpty ? loan.kind.title : "\(loan.kind.title) · \(loan.lender)", systemImage: loan.kind.symbol)
                .font(.subheadline).foregroundStyle(Theme.onPanelSecondary)
            if !loan.status.isOpen {
                Label(loan.status == .paidOff ? "Paid off. Well done." : "Closed", systemImage: "checkmark.seal.fill")
                    .font(.title2.weight(.bold)).foregroundStyle(Theme.onPanel)
            }
            Text(balance.map { $0.principalMinorUnits.loanMoney(loan.currencyCode) } ?? "No balance yet")
                .font(.largeTitle.weight(.bold).monospacedDigit()).foregroundStyle(Theme.onPanel)
                .minimumScaleFactor(0.5).lineLimit(1)
            if let b = balance {
                Text(b.principalPaidSinceReport > 0 || b.otherChangesSinceReport != 0
                     ? "Balance reported \(LoanText.day(b.reportedOn)), with confirmed changes since"
                     : "Balance as of \(LoanText.day(b.reportedOn))")
                    .font(.caption).foregroundStyle(Theme.onPanelSecondary)
            }
            if let progress {
                ProgressView(value: NSDecimalNumber(decimal: progress).doubleValue)
                    .tint(Theme.onPanel)
                    .accessibilityLabel("Repaid")
                    .accessibilityValue(LoanText.percent(progress))
                    .motion(.chart, value: progress)
                Text("\(LoanText.percent(progress)) of the original amount repaid").font(.caption).foregroundStyle(Theme.onPanelSecondary)
            }
            Text(rateText).font(.caption).foregroundStyle(Theme.onPanelSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .hero()
        .accessibilityElement(children: .combine)
    }
}

struct LoanPaymentRow: View {
    let payment: LoanPaymentFact
    let currencyCode: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(LoanText.day(payment.date))
                if payment.payment.kind != .regular {
                    Text(payment.payment.kind.title).font(.caption2.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 2)
                        .background(Capsule().fill(Theme.brand.opacity(0.15)))
                }
                Spacer()
                Text(payment.amountMinorUnits.loanMoney(currencyCode)).monospacedDigit()
            }
            if let a = payment.allocation {
                Text("Principal \(a.principalMinorUnits.loanMoney(currencyCode)) · Interest \(a.interestMinorUnits.loanMoney(currencyCode))\(a.spendingMinorUnits > a.interestMinorUnits ? " · Other \(a.spendingMinorUnits.subtractingClamped(a.interestMinorUnits).loanMoney(currencyCode))" : "")")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            } else {
                Label("Needs a breakdown. Swipe to add it.", systemImage: "chart.pie").font(.caption).foregroundStyle(Theme.brand)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Principal against interest (and other charges) for the confirmed payments, as one bar.
struct PrincipalInterestBar: View {
    let principal: Int64
    let interest: Int64
    let other: Int64
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate

    var body: some View {
        let total = Double(max(1, principal.addingClamped(interest).addingClamped(other)))
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { geo in
                HStack(spacing: 2) {
                    Rectangle().fill(Theme.brand).frame(width: geo.size.width * Double(principal) / total)
                    Rectangle().fill(Theme.ringBalance).frame(width: geo.size.width * Double(interest) / total)
                    Rectangle().fill(Theme.textSecondary.opacity(0.5))
                }
                .clipShape(Capsule())
            }
            .frame(height: 12)
            HStack(spacing: 12) {
                legend("Principal", Theme.brand, symbol: "circle.fill")
                legend("Interest", Theme.ringBalance, symbol: differentiate ? "square.fill" : "circle.fill")
                if other > 0 { legend("Other", Theme.textSecondary, symbol: differentiate ? "triangle.fill" : "circle.fill") }
            }
            .font(.caption)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Principal \(Int((Double(principal) / total * 100).rounded())) percent, interest \(Int((Double(interest) / total * 100).rounded())) percent of confirmed payments")
    }

    private func legend(_ title: String, _ color: Color, symbol: String) -> some View {
        Label { Text(title).foregroundStyle(Theme.textSecondary) } icon: { Image(systemName: symbol).font(.system(size: 8)).foregroundStyle(color) }
    }
}

/// The balance over time: recorded points as a solid line, the estimate (if there is one) dashed and labelled.
/// Days with no record have no point; nothing between records is made up.
struct LoanBalanceChartSection: View {
    let loan: LoanRecord
    let history: [LoanHistoryPoint]
    let plan: LoanProjectionPlan
    let calendar: Calendar
    @State private var showProjection = true

    private var projected: [LoanHistoryPoint] {
        guard case .estimate(let input, _, _) = plan, case .success(let schedule) = LoanAmortization.schedule(input, calendar: calendar) else { return [] }
        // At most about 60 points, so a long loan still draws quickly.
        let step = max(1, schedule.rows.count / 60)
        var points = schedule.rows.enumerated().filter { $0.offset % step == 0 || $0.offset == schedule.rows.count - 1 }
            .map { LoanHistoryPoint(date: $0.element.date, principalMinorUnits: $0.element.balanceMinorUnits) }
        if let last = history.last { points.insert(last, at: 0) }
        return points
    }

    var body: some View {
        if history.count >= 2 || !projected.isEmpty {
            let future = showProjection ? projected : []
            Section {
                Chart {
                    ForEach(history) { p in
                        LineMark(x: .value("Date", p.date), y: .value("Balance", CurrencyMath.plotValue(p.principalMinorUnits, currencyCode: loan.currencyCode)),
                                 series: .value("Kind", "Recorded"))
                            .foregroundStyle(Theme.brand)
                            .interpolationMethod(.stepEnd)
                        PointMark(x: .value("Date", p.date), y: .value("Balance", CurrencyMath.plotValue(p.principalMinorUnits, currencyCode: loan.currencyCode)))
                            .foregroundStyle(Theme.brand)
                            .symbolSize(30)
                    }
                    ForEach(future) { p in
                        LineMark(x: .value("Date", p.date), y: .value("Balance", CurrencyMath.plotValue(p.principalMinorUnits, currencyCode: loan.currencyCode)),
                                 series: .value("Kind", "Estimate"))
                            .foregroundStyle(Theme.brand.opacity(0.55))
                            .lineStyle(StrokeStyle(lineWidth: 2, dash: [5, 4]))
                    }
                }
                .chartFrame(height: 180)
                .accessibilityLabel("Loan balance over time")
                .accessibilityValue(summary)
                .chartMonths((history + future).map(\.date)) { AxisMarks() }
                if !projected.isEmpty { Toggle("Show estimate", isOn: $showProjection) }
            } header: {
                Text("Balance Over Time")
            } footer: {
                Text(projected.isEmpty ? "Each point is a day you recorded a balance or a confirmed payment."
                                       : "Solid: what you recorded. Dashed: an estimate of what comes next, not a lender figure.")
            }
        }
    }

    private var summary: String {
        guard let first = history.first, let last = history.last else { return "No recorded history yet" }
        return "From \(first.principalMinorUnits.loanMoney(loan.currencyCode)) on \(LoanText.day(first.date)) to \(last.principalMinorUnits.loanMoney(loan.currencyCode)) on \(LoanText.day(last.date))"
    }
}
