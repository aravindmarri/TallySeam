import SwiftData
import SwiftUI

// Tally Intelligence (Momentum Phase 13). Every figure comes from `TallyInsightsService`; the view only formats it.

private extension Int64 {
    func money(_ code: String) -> String { CurrencyMath.format(self, currencyCode: code) }
}

enum InsightsText {
    static func signedChange(_ value: Int64, _ code: String) -> String {
        if value > 0 { return "+\(value.money(code))" }
        if value < 0 { return "−\(value.magnitudeClamped.money(code))" }
        return "no change"
    }

    static func percent(_ value: Double) -> String {
        let p = Int((abs(value) * 100).rounded(.down))
        return "\(p)%"
    }

    static func day(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.abbreviated).day()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    static func weekTitle(_ range: DateRange, calendar: Calendar) -> String {
        let last = calendar.date(byAdding: .day, value: -1, to: range.end) ?? range.end
        return "\(day(range.start, calendar: calendar)) – \(day(last, calendar: calendar))"
    }

    /// "Dining is up 45% (+$120.00) on the same days last month."
    static func trend(_ t: CategoryTrend, name: String, code: String) -> String {
        let direction = t.differenceMinorUnits > 0 ? "up" : "down"
        if let change = t.change {
            return "\(name) is \(direction) \(percent(change)) (\(signedChange(t.differenceMinorUnits, code))) on the same days last month."
        }
        return "\(name): \(t.thisPeriodMinorUnits.money(code)) so far, nothing on the same days last month."
    }

    static func unusual(_ u: UnusualExpense, name: String, code: String, calendar: Calendar) -> String {
        "\(u.minorUnits.money(code)) on \(day(u.date, calendar: calendar)) is about \(u.multiple) times your usual \(name) expense of \(u.typicalMinorUnits.money(code)) (from \(u.basedOn) earlier ones)."
    }
}

/// Entry from Reports. Light: it computes nothing until opened.
struct InsightsEntryCard: View {
    var body: some View {
        NavigationLink { InsightsView() } label: {
            HStack(spacing: 12) {
                Image(systemName: "sparkle.magnifyingglass")
                    .font(.title2)
                    .foregroundStyle(Theme.brand)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Tally Insights").font(.headline)
                    Text("Your week, trends, anything unusual and what repeats").font(.footnote).foregroundStyle(Theme.textSecondary)
                }
                Spacer()
                Image(systemName: "chevron.forward").foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
            }
            .card()
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
    }
}

struct InsightsView: View {
    @Environment(AppContainer.self) private var app
    @Query private var transactions: [MoneyTransaction]
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query private var bills: [RecurringBill]
    @Query private var settings: [AppSettings]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @ReportingLedger private var reportingLedger
    @AppStorage(InsightExplainer.preferenceKey) private var explanationsOn = false
    @State private var explainer = InsightExplainer()

    private var currency: String { settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }
    private var calendar: Calendar { app.finance.calendar }

    private var report: TallyInsightsReport {
        let records = LedgerReporting.reportingRecords(SplitMath.personalRecords(transactions.map(\.record), splits: splitShares.map(\.value), ledger: splitLedger.map(\.value)), ledger: reportingLedger)
        let subscriptionCategories = Set(categories.filter {
            SubscriptionMath.isSubscriptionCategory(name: $0.name, symbol: $0.symbol, kind: $0.kind)
        }.map(\.id))
        let billInputs = bills.map {
            InsightBillInput(id: $0.id, title: $0.title, expectedAmountMinorUnits: $0.expectedAmountMinorUnits, currencyCode: $0.currencyCode,
                             rule: $0.recurrenceRule, customIntervalDays: $0.customIntervalDays, isActive: $0.isActive,
                             isSubscription: $0.categoryId.map(subscriptionCategories.contains) ?? false)
        }
        let paidAmounts = Dictionary(transactions.filter { $0.recurringBillId != nil }.map { ($0.id, $0.amountMinorUnits) }, uniquingKeysWith: { a, _ in a })
        return DiagnosticsService.shared.measure(.calculation) {
            TallyInsightsService.evaluate(TallyInsightsInput(now: .now, calendar: calendar,
                                                             firstWeekday: WrappedLoader.weekCalendar(calendar, settings: settings.first).firstWeekday,
                                                             currencyCode: currency, records: records, bills: billInputs,
                                                             paidAmounts: paidAmounts))
        }
    }

    private func name(_ id: UUID?) -> String {
        guard let id else { return "Uncategorized" }
        return categories.first { $0.id == id }?.name ?? "Uncategorized"
    }

    /// A figure from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_transactions.fetchError, _splitShares.fetchError, _splitLedger.fetchError, $reportingLedger)
    }

    var body: some View {
        let r = report
        BrandList {
            weekSection(r.week)
            if !r.trends.isEmpty {
                Section {
                    ForEach(r.trends) { t in
                        Label(InsightsText.trend(t, name: name(t.categoryId), code: r.currencyCode),
                              systemImage: t.differenceMinorUnits > 0 ? "arrow.up.right" : "arrow.down.right")
                            .foregroundStyle(Theme.textPrimary)
                    }
                } header: {
                    Text("This Month So Far")
                } footer: {
                    Text("Compared with the same number of days at the start of last month. Shown when a category changed by at least a quarter and a meaningful amount.")
                }
            }
            if !r.unusual.isEmpty {
                Section {
                    ForEach(r.unusual) { u in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(u.title).font(.headline)
                            Text(InsightsText.unusual(u, name: name(u.categoryId), code: r.currencyCode, calendar: calendar))
                                .font(.subheadline).foregroundStyle(Theme.textSecondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                } header: {
                    Text("Worth a Look")
                } footer: {
                    Text("Expenses from the last two weeks that are far above what you usually spend in that category. Nothing is wrong with them necessarily: it's a prompt to check.")
                }
            }
            if !r.recurring.isEmpty {
                Section {
                    ForEach(r.recurring) { c in
                        LabeledContent {
                            Text("about \(c.typicalMinorUnits.money(r.currencyCode))").monospacedDigit()
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.merchant)
                                Text("\(c.cadence.title) · \(c.occurrences) times, last on \(InsightsText.day(c.lastDate, calendar: calendar))")
                                    .font(.caption).foregroundStyle(Theme.textSecondary)
                            }
                        }
                    }
                    NavigationLink("Open Bills") { BillsView() }
                } header: {
                    Text("Looks Recurring")
                } footer: {
                    Text("Charges at the same place, at a steady interval and a similar amount, that aren't a bill yet. Add one as a bill to see it coming and plan for it. Nothing is added for you.")
                }
            }
            subscriptionsSection(r)
            DebtInsightsSection()
            if InsightExplainer.isSupported {
                explanationSection(r)
            }
            Section {
                Text("Insights are worked out on this iPhone from your own records each time you open them. Nothing is estimated, sent anywhere or kept. Other currencies aren't converted.")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        }
        .brandScreen()
        .unavailable(when: cannotRead)
        .navigationTitle("Tally Insights")
    }

    private func weekSection(_ w: WeeklyReport) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 8) {
                Text("Spent last week").font(.subheadline).foregroundStyle(Theme.textSecondary)
                Text(w.spentMinorUnits.money(w.currencyCode))
                    .font(.system(.largeTitle, design: .rounded).weight(.bold).monospacedDigit())
                Text("\(InsightsText.signedChange(w.changeFromPreviousWeek, w.currencyCode)) on the week before")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            if let average = w.fourWeekAverageMinorUnits {
                LabeledContent("Average of the 4 weeks before", value: average.money(w.currencyCode))
            }
            LabeledContent("Expenses recorded", value: "\(w.transactionCount)")
            LabeledContent("Days without spending", value: "\(w.daysWithoutSpending)")
            ForEach(w.topCategories) { c in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent(name(c.categoryId), value: c.minorUnits.money(w.currencyCode))
                    ProgressView(value: c.share)
                        .tint(Theme.brand)
                        .accessibilityHidden(true)
                }
                .accessibilityElement(children: .combine)
            }
            if let big = w.largestExpense {
                LabeledContent("Largest: \(big.title)", value: big.minorUnits.money(w.currencyCode))
            }
            if w.otherCurrencyCount > 0 {
                Label(w.otherCurrencyCount == 1 ? "1 expense in another currency isn't included."
                      : "\(w.otherCurrencyCount) expenses in other currencies aren't included.", systemImage: "info.circle")
                    .font(.footnote).foregroundStyle(Theme.textSecondary)
            }
        } header: {
            Text("Last Week · \(InsightsText.weekTitle(w.week, calendar: calendar))")
        }
    }

    private func explanationSection(_ r: TallyInsightsReport) -> some View {
        Section {
            Toggle("Plain-Language Summary", isOn: $explanationsOn)
                .onChange(of: explanationsOn) { _, on in if !on { explainer.reset() } }
            if explanationsOn {
                switch explainer.state {
                case .idle:
                    Button("Write Summary") {
                        let facts = InsightExplanationFacts.facts(r, categoryName: name)
                        Task { await explainer.explain(facts) }
                    }
                case .working:
                    HStack { ProgressView(); Text("Writing on this iPhone…").foregroundStyle(Theme.textSecondary) }
                case .ready(let text):
                    VStack(alignment: .leading, spacing: 8) {
                        Text(text)
                        Text("Written on this iPhone by Apple Intelligence from the facts above. It never states amounts.")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Button("Clear") { explainer.reset() }
                case .failed:
                    Text("A summary couldn't be written this time. Every figure above still comes from your records.")
                        .foregroundStyle(Theme.textSecondary)
                    Button("Try Again") { explainer.reset() }
                }
            }
        } header: {
            Text("Summary")
        } footer: {
            Text("Optional. Uses Apple's on-device model with short facts that contain no amounts, and shows the reply only if it contains no numbers. Nothing leaves this iPhone or is saved.")
        }
    }

    @ViewBuilder
    private func subscriptionsSection(_ r: TallyInsightsReport) -> some View {
        if r.subscriptions.count > 0 || !r.priceIncreases.isEmpty {
            Section {
                if r.subscriptions.count > 0 {
                    LabeledContent(r.subscriptions.count.counted("subscription"), value: "\(r.subscriptions.monthlyMinorUnits.money(r.currencyCode)) a month")
                    LabeledContent("Over a year", value: r.subscriptions.yearlyMinorUnits.money(r.currencyCode))
                    if r.subscriptions.withoutAmount > 0 {
                        Text("\(r.subscriptions.withoutAmount) without an expected amount aren't included.").font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
                ForEach(r.priceIncreases) { p in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(p.title)
                        Text("Went up from \(p.previousMinorUnits.money(r.currencyCode)) to \(p.latestMinorUnits.money(r.currencyCode)) (\(InsightsText.signedChange(p.increaseMinorUnits, r.currencyCode))) on \(InsightsText.day(p.latestDate, calendar: calendar))")
                            .font(.caption).foregroundStyle(Theme.warning)
                    }
                    .accessibilityElement(children: .combine)
                }
                NavigationLink("Open Subscriptions") { SubscriptionsView() }
            } header: {
                Text("Subscriptions and Bills")
            } footer: {
                Text("Costs come from the expected amounts of your active bills in the Subscriptions category. Price changes compare the last two payments recorded for a bill.")
            }
        }
    }
}
