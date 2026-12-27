#if DEBUG
import Foundation
import SwiftData

/// Debug-only demo mode for the App Store screenshots (see appstore/screenshots/README.md).
///
/// A Debug build launched with `--tallyseam-screenshots` opens an in-memory store filled with synthetic,
/// fictional data instead of the real store. The on-disk database is never opened, no reminder permission
/// is asked for, and the getting-started guide and the app lock never show.
/// This whole file is compiled only in Debug builds, so none of it is in a Release build.
enum ScreenshotDemo {
    static let launchArgument = "--tallyseam-screenshots"
    /// With the demo argument: show the app in dark mode (Momentum showcase).
    static let darkArgument = "--tallyseam-screenshots-dark"
    /// With the demo argument: also add a loan and two holdings (loan and investment journeys). Never used for the
    /// App Store screenshots, so their figures stay as they were.
    static let moneyArgument = "--tallyseam-screenshots-money"

    /// With the demo argument: keep the hidden amounts of the launch before.
    static let keepPrivacyArgument = "--tallyseam-screenshots-keep-privacy"
    /// With `launchArgument`: the settings can't be read, so TallySeam can't tell whether the app lock is on.
    static let unreadableSettingsArgument = "--tallyseam-unreadable-settings"

    static var isRequested: Bool {
        ProcessInfo.processInfo.arguments.contains(launchArgument)
    }

    @MainActor
    static func makeContainer(now: Date = .now, engagement: DemoEngagement? = .requested, widgets: DemoWidgets? = .requested,
                              share: DemoShare? = .requested, entry: DemoEntry? = .requested) throws -> AppContainer {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        let settings = try persistence.settings()
        settings.preferredCurrencyCode = "USD"
        let calendar = Calendar.current
        settings.requireBiometricUnlock = engagement == .locked || widgets?.isLocked == true || entry?.isLocked == true
        if let day = engagement?.firstDayOfWeek(now, calendar: calendar) { settings.firstDayOfWeek = day }
        settings.preferredAppearance = ProcessInfo.processInfo.arguments.contains(darkArgument) ? .dark : .light
        try persistence.context.save()

        // Every demo launch starts with amounts shown, unless a test checks that hiding them is remembered.
        if !ProcessInfo.processInfo.arguments.contains(keepPrivacyArgument) { DisplayPrivacy().reset() }

        DemoSetup.forgetEarlierLaunches()
        DemoWidgets.choose(widgets)

        let receiptsFolder = FileManager.default.temporaryDirectory
            .appending(path: "TallySeamScreenshots", directoryHint: .isDirectory)
        // A separate defaults suite, so demo mode never marks the real guide as finished.
        let defaults: UserDefaults = UserDefaults(suiteName: "TallySeamScreenshots") ?? UserDefaults.standard
        // Screenshots show the screens themselves, never an unlock celebration on top of them.
        let achievementPreferences = TallyAchievementPreferences(defaults: defaults)
        achievementPreferences.setCelebrationsEnabled(false)
        var reads = StoreReads.live(persistence.context)
        if ProcessInfo.processInfo.arguments.contains(unreadableSettingsArgument) { reads.settings = { throw CocoaError(.fileReadUnknown) } }
        let container = AppContainer(persistence: persistence,
                                     receiptStorage: ReceiptStorageService(rootURL: receiptsFolder),
                                     authenticator: engagement?.authenticator ?? widgets?.authenticator ?? entry?.authenticator
                                         ?? LocalDeviceAuthenticator(),
                                     onboardingStore: OnboardingStore(defaults: defaults),
                                     notificationScheduler: engagement?.scheduler ?? SilentNotificationScheduler(),
                                     reminderDefaults: DemoEngagement.defaults(for: engagement, now: now, calendar: calendar),
                                     achievementPreferences: achievementPreferences,
                                     shareHandover: DemoShare.handover(share, now: now, calendar: calendar),
                                     reads: reads)
        let shownAt = engagement?.shownAt(now, calendar: calendar) ?? now
        let data = ScreenshotDemoData(app: container, calendar: container.finance.calendar, now: shownAt, engagement: engagement)
        try data.insertAll()
        if ScreenshotDemoYear.isRequested { try ScreenshotDemoYear(app: container, calendar: container.finance.calendar, now: shownAt).insert() }
        try widgets?.changeRecords(in: container)
        if let engagement {
            try engagement.addRecords(to: container, now: shownAt, calendar: calendar)
            container.engagement.clock = { shownAt }
        }
        try DemoRecords.requested?.addRecords(to: container, now: now, calendar: container.finance.calendar)
        container.onboarding = nil
        container.selectedTab = .home
        try DemoSetup.requested?.show(in: container, now: now)
        if let entry { Task { try await entry.run(now: now, calendar: calendar) } }
        return container
    }
}

/// Never asks for notification permission and never schedules anything.
struct SilentNotificationScheduler: NotificationScheduling {
    /// What the settings show: allowed, or never asked.
    var isAllowed = false
    func authorization() async -> ReminderAuthorization { isAllowed ? .allowed : .notDetermined }
    func requestAuthorization() async -> Bool { isAllowed }
    func pendingIdentifiers() async -> [String] { [] }
    func removePending(_ identifiers: [String]) async {}
    func deliveredIdentifiers() async -> [String] { [] }
    func removeDelivered(_ identifiers: [String]) async {}
    func add(_ reminder: PlannedReminder, calendar: Calendar) async throws {}
}

/// Which demo payment method a transaction uses.
private enum DemoMethodKind {
    case checking, debit, credit, cash
}

private struct DemoMethods {
    let checking: PaymentMethod
    let debit: PaymentMethod
    let credit: PaymentMethod
    let cash: PaymentMethod

    var all: [PaymentMethod] { [checking, debit, credit, cash] }

    func method(_ kind: DemoMethodKind) -> PaymentMethod {
        switch kind {
        case .checking: checking
        case .debit: debit
        case .credit: credit
        case .cash: cash
        }
    }
}

private struct DemoBills {
    let rent: RecurringBill
    let electricity: RecurringBill
    let internet: RecurringBill
    let carInsurance: RecurringBill
    let streaming: RecurringBill
    let rentersInsurance: RecurringBill

    var all: [RecurringBill] { [rent, electricity, internet, carInsurance, streaming, rentersInsurance] }
}

/// A purchase that repeats every few days, counted back from today.
private struct DemoPurchase {
    let merchant: String
    let title: String
    let category: String
    let method: DemoMethodKind
    let everyDays: Int
    let firstDaysAgo: Int
    let hour: Int
    let amounts: [Int64]
}

/// Synthetic data for the screenshots: about three months of US dollar activity ending today.
/// Every merchant, bill and account name is made up. Amounts are in cents.
@MainActor
private struct ScreenshotDemoData {
    let app: AppContainer
    let calendar: Calendar
    let now: Date
    /// A state of Smart Check-Ins that needs a few records more or less.
    var engagement: DemoEngagement?

    private var context: ModelContext { app.persistence.context }
    private var today: Date { calendar.startOfDay(for: now) }
    private var thisMonthStart: Date { calendar.monthRange(containing: now).start }
    /// The first day of the month three months ago. No data is older than this.
    private var firstDay: Date { calendar.date(byAdding: .month, value: -3, to: thisMonthStart) ?? thisMonthStart }

    func insertAll() throws {
        let categories: [SpendingCategory] = try context.fetch(FetchDescriptor<SpendingCategory>())
        var categoryIds: [String: UUID] = [:]
        for category in categories where categoryIds[category.name] == nil {
            categoryIds[category.name] = category.id
        }

        let methods = makePaymentMethods()
        for method in methods.all { context.insert(method) }
        let bills = makeBills(categoryIds: categoryIds, methods: methods)
        for bill in bills.all { context.insert(bill) }
        for snapshot in makeSnapshots() { context.insert(snapshot) }
        try context.save()

        let records: [TransactionRecord] = makeTransactions(categoryIds: categoryIds, methods: methods, bills: bills)
        try app.transactions.insertImported(records)

        for budget in makeBudgets(records: records, categoryIds: categoryIds) { context.insert(budget) }
        try context.save()
        insertMomentum()
        if ProcessInfo.processInfo.arguments.contains(ScreenshotDemo.moneyArgument) { try insertLoanAndHoldings() }
    }

    /// A car loan with a reported balance, a US dollar holding and a euro holding, through the normal repositories.
    private func insertLoanAndHoldings() throws {
        let loan = LoanRecord(name: "Car loan", kind: .auto, lender: "Northwind Auto Finance", currencyCode: "USD",
                              interestType: .fixed, rateMilliPercent: 6_000, paymentMinorUnits: 66_277,
                              nextPaymentDate: date(daysAhead: 12), createdAt: now)
        try app.liabilities.createLoan(loan, balanceMinorUnits: 1_840_000, asOf: date(daysAgo: 20, hour: 9) ?? now, now: now)
        try app.investments.add(ticker: "TOTL", name: "Total Market Fund", kind: .etf, shareMicros: 12_000_000,
                                purchasePriceMinorUnits: 21_450, currentPriceMinorUnits: 24_810, currencyCode: "USD", now: now)
        try app.investments.add(ticker: "WRLD", name: "World Equity Fund", kind: .etf, shareMicros: 30_000_000,
                                purchasePriceMinorUnits: 8_920, currentPriceMinorUnits: 9_640, currencyCode: "EUR", now: now)
    }

    /// Momentum demo data: reviewed days, money set aside, savings goals, an exchange rate and money sent noted
    /// without expenses (so the App Store figures stay as they were). Each step is optional: a rule that refuses
    /// one never stops the demo.
    private func insertMomentum() {
        let todayKey = DayKey(now, calendar: calendar)
        for daysAgo in engagement?.reviewedDaysAgo(now, calendar: calendar) ?? [1, 2, 3, 5, 6] {
            let day = todayKey.adding(days: -daysAgo)
            if (try? app.dailyReviews.confirm(.allRecorded, day: day, today: todayKey, calendar: calendar, now: now)) == nil {
                _ = try? app.dailyReviews.confirm(.noSpending, day: day, today: todayKey, calendar: calendar, now: now)
            }
        }
        _ = try? app.reserves.save(SpendingReserveRecord(title: "Birthday gift", amountMinorUnits: 6_000, currencyCode: "USD",
                                                         monthKey: SpendingReserveRecord.monthKey(for: now, calendar: calendar),
                                                         createdAt: now), now: now)
        let started = date(daysAgo: 80, hour: 9) ?? now
        if let trip = try? app.goals.save(SavingsGoalRecord(title: "Summer trip", targetMinorUnits: 180_000, currencyCode: "USD",
                                                            targetDate: calendar.date(byAdding: .month, value: 6, to: today),
                                                            symbol: "airplane", createdAt: started), now: now) {
            for (daysAgo, amount) in [(75, Int64(25_000)), (45, 25_000), (15, 30_000)] {
                _ = try? app.goals.addContribution(GoalContributionRecord(goalId: trip.id, amountMinorUnits: amount,
                                                                         date: date(daysAgo: daysAgo, hour: 10) ?? now,
                                                                         createdAt: date(daysAgo: daysAgo, hour: 10) ?? now), now: now)
            }
        }
        if let fund = try? app.goals.save(SavingsGoalRecord(title: "Emergency fund", kind: .emergencyFund, targetMinorUnits: 600_000,
                                                            currencyCode: "USD", symbol: "shield.lefthalf.filled", createdAt: started),
                                          now: now) {
            _ = try? app.goals.addContribution(GoalContributionRecord(goalId: fund.id, amountMinorUnits: 210_000,
                                                                     date: date(daysAgo: 60, hour: 10) ?? now,
                                                                     createdAt: date(daysAgo: 60, hour: 10) ?? now), now: now)
        }
        _ = try? app.global.saveRate(ExchangeRateRecord(fromCurrency: "USD", toCurrency: "INR", rateText: "84.20",
                                                        effectiveDate: date(daysAgo: 10, hour: 9) ?? now,
                                                        createdAt: date(daysAgo: 10, hour: 9) ?? now), now: now)
        _ = try? app.global.record(RemittanceEntry(date: date(daysAgo: 9, hour: 18) ?? now, recipient: "Family", countryCode: "IN",
                                                   sentMinorUnits: 30_000, sentCurrency: "USD", feeMinorUnits: 399,
                                                   receivedMinorUnits: 2_490_000, receivedCurrency: "INR", recordExpenses: false,
                                                   categoryId: nil),
                                   categoryKinds: [:], now: now, calendar: calendar)
    }

    // MARK: Dates

    private func date(daysAgo: Int, hour: Int) -> Date? {
        guard let day = calendar.date(byAdding: .day, value: -daysAgo, to: today) else { return nil }
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)
    }

    private func date(daysAhead: Int) -> Date {
        date(daysAgo: -daysAhead, hour: 12) ?? now
    }

    /// `day` of the month `monthsAgo` months before this one (negative values are later months).
    private func date(day: Int, monthsAgo: Int, hour: Int) -> Date? {
        guard let monthStart = calendar.date(byAdding: .month, value: -monthsAgo, to: thisMonthStart),
              let dayDate = calendar.date(byAdding: .day, value: day - 1, to: monthStart) else { return nil }
        return calendar.date(bySettingHour: hour, minute: 0, second: 0, of: dayDate)
    }

    // MARK: Accounts, bills, check-ins

    private func makePaymentMethods() -> DemoMethods {
        let created: Date = calendar.date(byAdding: .day, value: -1, to: firstDay) ?? firstDay
        return DemoMethods(
            checking: PaymentMethod(name: "Checking Account", type: .bankTransfer, createdAt: created),
            debit: PaymentMethod(name: "Everyday Debit", type: .debitCard, createdAt: created.addingTimeInterval(1)),
            credit: PaymentMethod(name: "Rewards Credit Card", type: .creditCard, createdAt: created.addingTimeInterval(2)),
            cash: PaymentMethod(name: "Cash", type: .cash, createdAt: created.addingTimeInterval(3)))
    }

    private func makeBills(categoryIds: [String: UUID], methods: DemoMethods) -> DemoBills {
        func bill(_ title: String, _ amount: Int64, _ rule: RecurrenceRule, due: Date, category: String,
                  method: DemoMethodKind) -> RecurringBill {
            let b = RecurringBill(title: title, expectedAmountMinorUnits: amount, currencyCode: "USD",
                                  recurrenceRule: rule, nextDueDate: due)
            b.categoryId = categoryIds[category]
            b.paymentMethodId = methods.method(method).id
            return b
        }
        let firstOfNextMonth: Date = date(day: 1, monthsAgo: -1, hour: 12) ?? date(daysAhead: 30)
        return DemoBills(
            rent: bill("Rent", 165_000, .monthly, due: firstOfNextMonth, category: "Housing", method: .checking),
            electricity: bill("Electricity", 8_800, .monthly, due: date(daysAhead: 3), category: "Utilities", method: .checking),
            internet: bill("Home Internet", 5_500, .monthly, due: date(daysAhead: 6), category: "Utilities", method: .credit),
            carInsurance: bill("Car Insurance", 9_600, .monthly, due: date(daysAhead: 11), category: "Insurance", method: .checking),
            streaming: bill("Streaming Plan", 1_299, .monthly, due: date(daysAhead: 17), category: "Subscriptions", method: .credit),
            rentersInsurance: bill("Renters Insurance", 18_000, .yearly, due: date(daysAhead: 45), category: "Insurance",
                                   method: .checking))
    }

    /// Monthly check-ins, so the net worth card has balances and no check-in is due.
    private func makeSnapshots() -> [MonthlySnapshot] {
        let cash: [Int64] = [18_000, 16_500, 21_000]
        let bank: [Int64] = [624_000, 581_500, 547_200]
        let investments: [Int64] = [1_850_000, 1_792_000, 1_738_500]
        let debt: [Int64] = [64_000, 61_250, 58_840]
        var snapshots: [MonthlySnapshot] = []
        for monthsAgo in 0..<3 where monthsAgo > 0 || engagement?.skipsThisMonthsBalances != true {
            let recorded: Date = min(date(day: 1, monthsAgo: monthsAgo, hour: 9) ?? now, now)
            snapshots.append(MonthlySnapshot(month: SnapshotMonth.key(for: recorded, calendar: calendar), currencyCode: "USD",
                                             cashMinorUnits: cash[monthsAgo], bankMinorUnits: bank[monthsAgo],
                                             investmentsMinorUnits: investments[monthsAgo], creditCardDebtMinorUnits: debt[monthsAgo],
                                             recordedAt: recorded))
        }
        return snapshots
    }

    // MARK: Transactions

    private func makeTransactions(categoryIds: [String: UUID], methods: DemoMethods, bills: DemoBills) -> [TransactionRecord] {
        var records: [TransactionRecord] = []
        let start = firstDay
        let end = engagement?.leavesTodayEmpty == true ? today.addingTimeInterval(-1) : now

        func add(_ when: Date?, _ amount: Int64, title: String, merchant: String? = nil, type: TransactionType,
                 category: String? = nil, method: DemoMethodKind, bill: RecurringBill? = nil, isRefund: Bool = false,
                 destination: DemoMethodKind? = nil) {
            guard let when, when >= start, when <= end else { return }
            let categoryId: UUID? = category.flatMap { categoryIds[$0] }
            let destinationId: UUID? = destination.map { methods.method($0).id }
            records.append(TransactionRecord(transactionDate: when, createdAt: when, updatedAt: when, amountMinorUnits: amount,
                                             currencyCode: "USD", merchant: merchant, title: title, transactionType: type,
                                             categoryId: categoryId, paymentMethodId: methods.method(method).id,
                                             recurringBillId: bill?.id, isRefund: isRefund,
                                             transferDestinationPaymentMethodId: destinationId))
        }

        // Fixed monthly items: pay, rent, utilities, insurance, a card repayment and interest.
        for monthsAgo in 0...3 {
            let i = monthsAgo
            add(date(day: 1, monthsAgo: i, hour: 9), 245_000, title: "Paycheck", type: .income, category: "Salary", method: .checking)
            add(date(day: 15, monthsAgo: i, hour: 9), 245_000, title: "Paycheck", type: .income, category: "Salary", method: .checking)
            add(date(day: 1, monthsAgo: i, hour: 10), 165_000, title: "Rent", type: .expense, category: "Housing",
                method: .checking, bill: bills.rent)
            add(date(day: 2, monthsAgo: i, hour: 8), 6_400, title: "Monthly transit pass", merchant: "City Transit",
                type: .expense, category: "Transportation", method: .debit)
            let power: [Int64] = [8_640, 9_215, 7_980, 8_810]
            add(date(day: 9, monthsAgo: i, hour: 12), power[i], title: "Electricity", merchant: "Riverside Power",
                type: .expense, category: "Utilities", method: .checking, bill: bills.electricity)
            add(date(day: 12, monthsAgo: i, hour: 12), 5_500, title: "Home Internet", type: .expense, category: "Utilities",
                method: .credit, bill: bills.internet)
            add(date(day: 18, monthsAgo: i, hour: 12), 9_600, title: "Car Insurance", type: .expense, category: "Insurance",
                method: .checking, bill: bills.carInsurance)
            add(date(day: 20, monthsAgo: i, hour: 12), 4_500, title: "Mobile Plan", type: .expense, category: "Utilities",
                method: .credit)
            add(date(day: 24, monthsAgo: i, hour: 12), 1_299, title: "Streaming Plan", type: .expense, category: "Subscriptions",
                method: .credit, bill: bills.streaming)
            let repayment: [Int64] = [61_250, 58_840, 64_310, 60_125]
            add(date(day: 26, monthsAgo: i, hour: 18), repayment[i], title: "Card payment", type: .transfer, method: .checking,
                destination: .credit)
            let interest: [Int64] = [412, 405, 398, 391]
            add(date(day: 28, monthsAgo: i, hour: 6), interest[i], title: "Savings interest", type: .income, category: "Interest",
                method: .checking)
        }

        // One-off items: freelance income and a refund.
        add(date(day: 20, monthsAgo: 1, hour: 16), 42_000, title: "Design project", type: .income, category: "Freelance",
            method: .checking)
        add(date(day: 19, monthsAgo: 1, hour: 14), 2_499, title: "Return", merchant: "Maple Home Goods", type: .expense,
            category: "Shopping", method: .credit, isRefund: true)
        if engagement?.addsLunchToday == true {
            add(date(daysAgo: 0, hour: 12), 1_450, title: "Lunch", merchant: "Noodle House", type: .expense, category: "Restaurants", method: .credit)
        }

        // Everyday purchases, counted back from today so the current month always has recent spending.
        let maxDaysAgo: Int = calendar.dateComponents([.day], from: start, to: today).day ?? 90
        for purchase in everydayPurchases() {
            var index = 0
            var daysAgo = purchase.firstDaysAgo
            while daysAgo <= maxDaysAgo {
                let amount = purchase.amounts[index % purchase.amounts.count]
                add(date(daysAgo: daysAgo, hour: purchase.hour), amount, title: purchase.title, merchant: purchase.merchant,
                    type: .expense, category: purchase.category, method: purchase.method)
                index += 1
                daysAgo += purchase.everyDays
            }
        }
        return records
    }

    private func everydayPurchases() -> [DemoPurchase] {
        [
            DemoPurchase(merchant: "Fresh Mart", title: "Groceries", category: "Groceries", method: .debit,
                         everyDays: 6, firstDaysAgo: 1, hour: 18, amounts: [8_432, 11_257, 6_790, 9_514, 7_348, 10_421]),
            DemoPurchase(merchant: "Green Valley Market", title: "Produce", category: "Groceries", method: .debit,
                         everyDays: 15, firstDaysAgo: 4, hour: 11, amounts: [4_218, 3_675, 5_120]),
            DemoPurchase(merchant: "Corner Cafe", title: "Coffee", category: "Restaurants", method: .cash,
                         everyDays: 3, firstDaysAgo: 0, hour: 8, amounts: [675, 840, 595, 1_230, 720, 985]),
            DemoPurchase(merchant: "Lakeside Bistro", title: "Dinner", category: "Restaurants", method: .credit,
                         everyDays: 12, firstDaysAgo: 5, hour: 19, amounts: [4_860, 6_215, 3_990]),
            DemoPurchase(merchant: "Noodle House", title: "Lunch", category: "Restaurants", method: .credit,
                         everyDays: 10, firstDaysAgo: 8, hour: 13, amounts: [2_375, 1_980, 2_640]),
            DemoPurchase(merchant: "Quick Fuel", title: "Fuel", category: "Fuel", method: .debit,
                         everyDays: 11, firstDaysAgo: 3, hour: 17, amounts: [4_120, 3_875, 4_430]),
            DemoPurchase(merchant: "Sunrise Pharmacy", title: "Pharmacy", category: "Healthcare", method: .debit,
                         everyDays: 24, firstDaysAgo: 9, hour: 16, amounts: [1_840, 2_615]),
            DemoPurchase(merchant: "Starlight Cinema", title: "Movie night", category: "Entertainment", method: .credit,
                         everyDays: 16, firstDaysAgo: 6, hour: 20, amounts: [2_850, 3_200]),
            DemoPurchase(merchant: "Maple Home Goods", title: "Home supplies", category: "Shopping", method: .credit,
                         everyDays: 21, firstDaysAgo: 2, hour: 15, amounts: [5_499, 3_250, 7_820]),
        ]
    }

    // MARK: Budgets

    /// Budgets sized from this month's spending, so some are near their limit and some are well under,
    /// whatever day of the month the screenshots are taken.
    private func makeBudgets(records: [TransactionRecord], categoryIds: [String: UUID]) -> [Budget] {
        let month = calendar.monthRange(containing: now)
        var spentByCategory: [UUID: Int64] = [:]
        var spentTotal: Int64 = 0
        for r in records where r.transactionType == .expense && month.contains(r.transactionDate) {
            let signed: Int64 = r.isRefund ? -r.amountMinorUnits : r.amountMinorUnits
            spentTotal += signed
            if let id = r.categoryId { spentByCategory[id, default: 0] += signed }
        }
        let start = firstDay
        var budgets: [Budget] = [
            Budget(categoryId: nil, amountMinorUnits: limit(spent: spentTotal, share: 0.72, fallback: 350_000),
                   currencyCode: "USD", effectiveStartMonth: start),
        ]
        let plan: [(name: String, share: Double, fallback: Int64)] = [
            ("Groceries", 0.88, 60_000),
            ("Restaurants", 0.84, 25_000),
            ("Fuel", 0.50, 15_000),
            ("Shopping", 0.62, 20_000),
            ("Entertainment", 0.40, 10_000),
        ]
        for item in plan {
            guard let id = categoryIds[item.name] else { continue }
            let amount = limit(spent: spentByCategory[id] ?? 0, share: item.share, fallback: item.fallback)
            budgets.append(Budget(categoryId: id, amountMinorUnits: amount, currencyCode: "USD", effectiveStartMonth: start))
        }
        return budgets
    }

    /// A round limit that `spent` fills to about `share`.
    private func limit(spent: Int64, share: Double, fallback: Int64) -> Int64 {
        guard spent > 0 else { return fallback }
        let raw: Double = Double(spent) / share
        let step: Double = raw >= 100_000 ? 5_000 : (raw >= 20_000 ? 2_500 : 500)
        return Int64((raw / step).rounded(.up) * step)
    }
}
#endif
