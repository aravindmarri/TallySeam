import SwiftUI
import SwiftData

/// The Daily Tally review for one day: what was recorded, what may be missing, and a way to close
/// the day. Closing a day is the user's own statement. It never creates, changes, locks or verifies
/// a transaction, and the day can be reviewed again at any time.
struct DailyReviewView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(filter: #Predicate<RecurringBill> { $0.isActive }, sort: \RecurringBill.nextDueDate) private var bills: [RecurringBill]
    @Query private var settings: [AppSettings]
    @State private var model: DailyReviewModel
    @State private var quickCapture: QuickCaptureRoute?
    @State private var showScreenshots = false
    @State private var showVoice = false
    @State private var editorRoute: TransactionEditorRoute?
    @State private var capture = FinancialInboxCapture()
    @State private var pendingDeclaration: DailyDeclaration?
    @State private var generation = 0
    @State private var inbox = FinancialInboxModel()

    init(route: DailyReviewRoute) {
        _model = State(initialValue: DailyReviewModel(day: route.day, today: DayKey(.now, calendar: .current)))
    }

    private var calendar: Calendar { app.finance.calendar }
    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Theme.spacing) {
                    header
                    if let s = model.summary {
                        if case .needsAnotherReview(_, let change) = s.state { changeNotice(change, review: s.review) }
                        if model.isFuture {
                            Text("This day hasn't started yet, so there's nothing to review.")
                                .font(.subheadline).foregroundStyle(Theme.textSecondary).card()
                        } else {
                            DailyTotalsCard(activity: s.activity)
                            if !s.records.isEmpty { DailyRecordsCard(records: s.records) { editorRoute = .edit($0) } }
                            if model.day == model.today { upcomingBills }
                            outstanding(s)
                            addActions
                            closeActions(s)
                        }
                    } else {
                        ProgressView().frame(maxWidth: .infinity)
                    }
                }
                .padding()
            }
            .brandScreen()
            .navigationTitle("Daily Tally")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .overlay {
                if let d = model.justConfirmed { successPanel(d) }
            }
            .motion(.content, value: model.justConfirmed)
            .sensoryFeedback(.success, trigger: model.confirmCount)
            .task(id: generation) { model.load(repository: app.dailyReviews, calendar: calendar, now: .now) }
            // Saves anywhere (Quick Capture, Undo, an edit, a delete) refresh what the day shows.
            .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in
                generation &+= 1
                inbox.generation &+= 1
            }
            .task(id: inbox.key(app)) { inbox.refresh(app: app) }
            .sheet(item: $quickCapture, onDismiss: { generation &+= 1 }) { route in
                QuickCaptureView(route: route, currencyCode: currency, app: app)
            }
            .sheet(item: $editorRoute) { TransactionEditorView(route: $0) }
            .financialInboxCapture($capture, currency: currency, day: model.day)
            .screenshotImport(isPresented: $showScreenshots, currency: currency)
            .tallyVoice(isPresented: $showVoice, currency: currency, day: model.day)
            .alert(dialogTitle, isPresented: dialogBinding) {
                if let d = pendingDeclaration {
                    Button(d == .noActivity ? "No Financial Activity" : "No Spending") { confirm(d) }
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("This is your own note for the day. TallySeam doesn't check it against your bank, and you can change it later.")
            }
            .alert("Can't Save", isPresented: errorBinding) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.errorMessage ?? "") }
        }
    }

    // MARK: Sections

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(DailyTallyWording.dayTitle(model.day, today: model.today, calendar: calendar))
                .font(.largeTitle.weight(.bold))
            Text(DailyTallyWording.longDate(model.day, calendar: calendar)).font(.subheadline).foregroundStyle(Theme.textSecondary)
            if let s = model.summary {
                Label(s.state.title, systemImage: DailyDayStyle(s.state).systemImage.isEmpty ? "circle.dashed" : DailyDayStyle(s.state).systemImage)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(DailyDayStyle(s.state).tint)
                    .padding(.horizontal, 10)
                    .frame(minHeight: 28)
                    .background(DailyDayStyle(s.state).tint.opacity(0.12), in: Capsule())
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func changeNotice(_ change: DailyChange, review: DailyReviewRecord?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Worth another look", systemImage: "arrow.triangle.2.circlepath").font(.headline).foregroundStyle(Theme.warning)
            Text(change.explanation).font(.subheadline)
            if let at = review?.reviewedAt {
                Text("Your earlier review from \(at.formatted(date: .abbreviated, time: .shortened)) is kept. Confirm the day again when it looks right.")
                    .font(.caption).foregroundStyle(Theme.textSecondary)
            }
        }
        .card()
    }

    /// Active bills due in the next week (today's review only).
    @ViewBuilder
    private var upcomingBills: some View {
        let end = calendar.date(byAdding: .day, value: 8, to: calendar.startOfDay(for: .now)) ?? .now
        let due = bills.filter { $0.nextDueDate < end }.prefix(4)
        if !due.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text("Coming up").font(.headline).accessibilityAddTraits(.isHeader)
                ForEach(Array(due)) { b in
                    LabeledContent(b.title) {
                        Text(b.nextDueDate.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    }
                    .font(.subheadline)
                }
            }
            .card()
        }
    }

    @ViewBuilder
    private func outstanding(_ s: DailyDaySummary) -> some View {
        let pending = pendingReceiptCount
        let items = DailyOutstanding.make(records: s.records, pendingReceiptCount: pending)
        let forDay = inbox.snapshot?.items(on: model.day).count ?? 0
        let waiting = inbox.snapshot?.summary.actionable ?? 0
        if items.total > 0 || waiting > 0 {
            VStack(alignment: .leading, spacing: 8) {
                Text("Worth a look").font(.headline).accessibilityAddTraits(.isHeader)
                if items.recordsMissingDetails > 0 {
                    Label(items.recordsMissingDetails == 1 ? "1 record is missing a category" : "\(items.recordsMissingDetails) records are missing a category",
                          systemImage: "tag").font(.subheadline)
                }
                // Phase 5: receipts saved for later, files, unfinished entries and duplicates live in the inbox.
                if forDay > 0 {
                    NavigationLink { FinancialInboxView(day: model.day) } label: {
                        Label(forDay == 1 ? "1 inbox item from this day" : "\(forDay) inbox items from this day", systemImage: "tray.full")
                            .font(.subheadline)
                    }
                }
                if waiting > 0 {
                    NavigationLink { FinancialInboxView() } label: {
                        Label(waiting == 1 ? "1 item waiting in your Financial Inbox" : "\(waiting) items waiting in your Financial Inbox",
                              systemImage: "tray").font(.subheadline)
                    }
                }
            }
            .card()
        }
    }

    private var pendingReceiptCount: Int {
        let pending = ReceiptReviewStatus.pending.rawValue
        return (try? app.persistence.context.fetchCount(FetchDescriptor<Receipt>(predicate: #Predicate { $0.reviewStatusRaw == pending }))) ?? 0
    }

    private var addActions: some View {
        VStack(spacing: 10) {
            actionButton("Add Missing Transaction", systemImage: "plus.circle.fill") { quickCapture = .newOnDay(.expense, model.day) }
                .accessibilityHint("Opens Quick Add dated \(DailyTallyWording.dayTitle(model.day, today: model.today, calendar: calendar)).")
            HStack(spacing: 10) {
                ReceiptCaptureMenu(capture: $capture) { actionLabel("Scan Receipt", systemImage: "doc.viewfinder") }
                    .buttonStyle(.quiet)
                    .tint(Theme.brand)
                    .disabled(capture.isProcessing)
                actionButton("Review Transactions", systemImage: "list.bullet.rectangle") { app.selectedTab = .transactions; dismiss() }
            }
            // Momentum Phase 8: a payment confirmation for a missing transaction, reviewed before anything is saved.
            // Momentum Phase 9: or say it, dated this day unless another day is said.
            HStack(spacing: 10) {
                actionButton("Payment Screenshot", systemImage: "rectangle.on.rectangle") { showScreenshots = true }
                    .accessibilityLabel("Import Payment Screenshot")
                actionButton("Speak an Entry", systemImage: "mic.fill") { showVoice = true }
                    .accessibilityHint("Say or type what you paid. You review it before anything is saved.")
            }
        }
    }

    private func actionButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { actionLabel(title, systemImage: systemImage) }
            .buttonStyle(.quiet)
            .tint(Theme.brand)
    }

    private func actionLabel(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
    }

    @ViewBuilder
    private func closeActions(_ s: DailyDaySummary) -> some View {
        let allowed = model.allowedDeclarations
        VStack(spacing: 10) {
            if allowed.contains(.allRecorded) {
                primaryButton("Everything Is Recorded") { confirm(.allRecorded) }
            }
            if allowed.contains(.noSpending) {
                Button { pendingDeclaration = .noSpending } label: {
                    Text("No Spending Today").font(.subheadline.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.quiet).tint(Theme.brand)
            }
            if allowed.contains(.noActivity) {
                primaryButton("No Financial Activity") { pendingDeclaration = .noActivity }
            }
            Button("Review Later") {
                model.reviewLater(repository: app.dailyReviews, calendar: calendar, now: .now)
                dismiss()
            }
            .font(.subheadline).frame(minHeight: 44)
            Text("Closing a day is your own confirmation. It doesn't verify anything with your bank, and you can still add, edit or delete transactions afterwards.")
                .font(.caption).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
        }
        .buttonStyle(.borderedProminent)
        .tint(Theme.brand)
    }

    private func successPanel(_ d: DailyDeclaration) -> some View {
        VStack(spacing: 14) {
            Image(systemName: d == .noActivity ? "moon.stars.fill" : "checkmark.circle.fill")
                .font(.system(size: 56))
                .foregroundStyle(Theme.brand)
                .symbolEffect(.bounce, value: reduceMotion ? 0 : model.confirmCount)
                .accessibilityHidden(true)
            Text("Your day is reviewed.").font(.title2.weight(.semibold))
            Text(DailyTallyWording.closingMessage(for: model.day)).font(.subheadline).foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
            Button { dismiss() } label: {
                Text("Done").font(.headline).frame(maxWidth: .infinity, minHeight: 50).foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent).tint(Theme.brand)
            Button("Review Again") { model.reviewAgain() }.font(.subheadline).frame(minHeight: 44)
        }
        .padding(24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.regularMaterial)
        .transition(reduceMotion ? .opacity : .scale(scale: 0.96).combined(with: .opacity))
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
    }

    // MARK: Actions

    private func confirm(_ d: DailyDeclaration) {
        if let confirmation = model.confirm(d, repository: app.dailyReviews, calendar: calendar, now: .now) {
            app.achievements.didConfirmReview(confirmation, now: .now)
            app.engagement.didCompleteReview(of: confirmation.day, now: .now)
        }
        // A reviewed day needs no reminder.
        app.dailyReminders.refresh()
    }

    private var dialogTitle: String {
        pendingDeclaration == .noActivity ? "No financial activity on this day?" : "No spending on this day?"
    }

    private var dialogBinding: Binding<Bool> {
        Binding(get: { pendingDeclaration != nil }, set: { if !$0 { pendingDeclaration = nil } })
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })
    }
}

/// A day's recorded totals, one block per currency (never added together); transfers apart. Shared by
/// the Daily Tally review and Catch-Up.
struct DailyTotalsCard: View {
    let activity: DailyActivity

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(DailyTallyWording.recordCount(activity.recordCount)).font(.headline)
            if activity.isEmpty {
                Text("An empty day isn't counted as a day without spending. Add anything that's missing, or tell TallySeam there was no activity.")
                    .font(.subheadline).foregroundStyle(Theme.textSecondary)
            }
            ForEach(activity.totals) { t in
                VStack(alignment: .leading, spacing: 4) {
                    if activity.totals.count > 1 { Text(t.currencyCode).font(.caption.weight(.semibold)).foregroundStyle(Theme.textSecondary) }
                    amountRow("Spent", t.spentMinorUnits, t.currencyCode, tint: Theme.expense)
                    if t.refundMinorUnits > 0 { amountRow("Refunds", t.refundMinorUnits, t.currencyCode, tint: Theme.income) }
                    amountRow("Income", t.incomeMinorUnits, t.currencyCode, tint: Theme.income)
                    if t.reversalMinorUnits > 0 { amountRow("Income reversed", t.reversalMinorUnits, t.currencyCode, tint: Theme.expense) }
                    if t.transferMinorUnits > 0 {
                        amountRow("Transfers", t.transferMinorUnits, t.currencyCode, tint: Theme.textSecondary)
                        Text("Moves between your own accounts. Not income or spending.").font(.caption2).foregroundStyle(Theme.textSecondary)
                    }
                }
            }
        }
        .card()
    }

    private func amountRow(_ title: String, _ amount: Int64, _ currency: String, tint: Color) -> some View {
        LabeledContent(title) {
            Text(CurrencyMath.format(amount, currencyCode: currency)).monospacedDigit().foregroundStyle(amount == 0 ? Theme.textSecondary : tint)
        }
        .font(.subheadline)
    }
}

/// A day's transactions, newest first; each opens the editor to check or correct it. Shared by the
/// Daily Tally review and Catch-Up.
struct DailyRecordsCard: View {
    let records: [TransactionRecord]
    let open: (TransactionRecord) -> Void
    @State private var showAll = false
    static let visibleRecords = 6

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Recorded").font(.headline).accessibilityAddTraits(.isHeader)
            let shown = showAll ? records : Array(records.prefix(Self.visibleRecords))
            ForEach(shown) { r in
                Button { open(r) } label: { row(r) }
                    .buttonStyle(.plain)
                    .accessibilityHint("Opens the transaction to check or correct it.")
            }
            if records.count > Self.visibleRecords && !showAll {
                Button("Show all \(records.count)") { showAll = true }
                    .font(.subheadline).frame(minHeight: 44)
            }
        }
        .card()
    }

    private func row(_ r: TransactionRecord) -> some View {
        HStack(spacing: 12) {
            Image(systemName: r.transactionType.symbol).foregroundStyle(Theme.brand).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(r.title.isEmpty ? r.transactionType.displayName : r.title).font(.subheadline).lineLimit(1)
                Text(r.transactionDate.formatted(date: .omitted, time: .shortened)).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Text(Self.signedAmount(r)).font(.subheadline.monospacedDigit())
        }
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    static func signedAmount(_ r: TransactionRecord) -> String {
        let formatted = CurrencyMath.format(r.amountMinorUnits, currencyCode: r.currencyCode)
        switch r.transactionType {
        case .income: return (r.isRefund ? "−" : "+") + formatted
        case .expense: return (r.isRefund ? "+" : "−") + formatted
        case .transfer, .adjustment: return formatted
        }
    }
}
