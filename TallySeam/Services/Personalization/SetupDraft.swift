import Foundation

// Getting Started: what can be set up, and what was chosen so far. Everything here is a value. Nothing is saved while someone
// goes through the guide (`SetupModel` saves it at the end), and only what they changed is.

/// The parts of the guide. Each can be left out, and each of its questions skipped.
enum SetupSection: String, CaseIterable, Identifiable, Sendable {
    case personal, goals, payment, budget, intelligence, reminders, privacy, appearance

    var id: String { rawValue }

    /// About a minute.
    static let quick: Set<SetupSection> = [.personal, .goals, .payment, .budget]

    var title: String {
        switch self {
        case .personal: "Personal Details"
        case .goals: "Financial Goals"
        case .payment: "Payment Methods"
        case .budget: "Monthly Budget"
        case .intelligence: "Apple Intelligence"
        case .reminders: "Reminders"
        case .privacy: "Privacy & Security"
        case .appearance: "Appearance"
        }
    }

    var detail: String {
        switch self {
        case .personal: "Your name, currency and week"
        case .goals: "What Home puts first"
        case .payment: "Cash and the cards you use"
        case .budget: "A limit, and what's left each day"
        case .intelligence: "Extra help on this iPhone"
        case .reminders: "When TallySeam checks in"
        case .privacy: "Face ID and hidden amounts"
        case .appearance: "Light, dark or like your iPhone"
        }
    }

    var systemImage: String {
        switch self {
        case .personal: "person.crop.circle"
        case .goals: "target"
        case .payment: "creditcard"
        case .budget: "gauge.with.dots.needle.33percent"
        case .intelligence: "sparkles"
        case .reminders: "bell.badge"
        case .privacy: "lock.shield"
        case .appearance: "circle.lefthalf.filled"
        }
    }
}

// MARK: Budget

/// The monthly limit and the limits by category. The same budgets as in Settings > Budgets.
struct SetupBudget: Equatable, Sendable {
    enum Problem: Error, Equatable, Sendable, LocalizedError {
        case amount(decimals: Int)

        var errorDescription: String? {
            switch self {
            case .amount(0): "Enter a whole amount greater than zero."
            case .amount(let n): "Enter an amount greater than zero, with at most \(n) decimals."
            }
        }
    }

    /// The active budgets there were when the guide opened, in every currency.
    var saved: [BudgetRecord] = []
    /// "Set my monthly budget" is chosen.
    var setsMonthly = false
    /// "Set up category budgets" is chosen.
    var setsCategories = false
    var monthlyText = ""
    var categoryTexts: [UUID: String] = [:]
    // How the Daily Allowance is worked out.
    var includesBills = true
    var rollover = AllowanceRolloverMode.off
    var showsOnHome = true

    func savedBudget(for category: UUID?, currency: String) -> BudgetRecord? {
        saved.filter { $0.isActive && $0.categoryId == category && $0.currencyCode == currency }.max { $0.effectiveStartMonth < $1.effectiveStartMonth }
    }

    /// Chooses or stops choosing the monthly budget. One that is saved starts from its amount.
    mutating func toggleMonthly(currency: String) {
        setsMonthly.toggle()
        if setsMonthly, monthlyText.isEmpty { monthlyText = Self.text(savedBudget(for: nil, currency: currency)) }
    }

    mutating func toggleCategories(currency: String) {
        setsCategories.toggle()
        guard setsCategories else { return }
        for budget in saved where budget.isActive && budget.currencyCode == currency {
            if let id = budget.categoryId, (categoryTexts[id] ?? "").isEmpty { categoryTexts[id] = Self.text(budget) }
        }
    }

    /// "I'll decide later": what was typed stays, in case they change their mind, but nothing is saved.
    mutating func decideLater() {
        setsMonthly = false
        setsCategories = false
    }

    /// Another currency has other limits. Amounts filled in from the saved ones go; typed ones stay.
    mutating func currencyChanged(from old: String, to new: String) {
        guard old != new else { return }
        if monthlyText == Self.text(savedBudget(for: nil, currency: old)) { monthlyText = setsMonthly ? Self.text(savedBudget(for: nil, currency: new)) : "" }
        for (id, text) in categoryTexts where text == Self.text(savedBudget(for: id, currency: old)) {
            categoryTexts[id] = setsCategories ? Self.text(savedBudget(for: id, currency: new)) : ""
        }
    }

    private static func text(_ budget: BudgetRecord?) -> String {
        budget.map { TransactionDraft.editableAmount($0.amountMinorUnits, currencyCode: $0.currencyCode) } ?? ""
    }

    private static func isEmpty(_ text: String) -> Bool { text.allSatisfy(\.isWhitespace) }

    /// The typed monthly limit; nil while it is empty or can't be read.
    func monthlyAmount(currency: String) -> Int64? { setsMonthly ? draft(monthlyText, category: nil, currency: currency).amountMinorUnits : nil }

    private func draft(_ text: String, category: UUID?, currency: String) -> BudgetDraft {
        var d = BudgetDraft(currencyCode: currency)
        d.categoryId = category
        d.amountText = text
        d.editingId = savedBudget(for: category, currency: currency)?.id
        return d
    }

    /// What is wrong with a typed amount. An empty one isn't wrong: that question was skipped.
    func problem(with text: String, currency: String) -> Problem? {
        guard !Self.isEmpty(text), draft(text, category: nil, currency: currency).amountMinorUnits == nil else { return nil }
        return .amount(decimals: CurrencyMath.exponent(for: currency))
    }

    func problem(currency: String) -> Problem? {
        let texts = (setsMonthly ? [monthlyText] : []) + (setsCategories ? Array(categoryTexts.values) : [])
        return texts.lazy.compactMap { problem(with: $0, currency: currency) }.first
    }

    /// The budgets to save: new ones, and saved ones with another amount. A budget that is there already is changed, never
    /// doubled, and one that wasn't touched isn't in the list. Nothing is ever removed.
    func changes(currency: String) throws -> [BudgetDraft] {
        if let problem = problem(currency: currency) { throw problem }
        var result: [BudgetDraft] = []
        if setsMonthly, !Self.isEmpty(monthlyText) { result.append(draft(monthlyText, category: nil, currency: currency)) }
        if setsCategories {
            for (id, text) in categoryTexts.sorted(by: { $0.key.uuidString < $1.key.uuidString }) where !Self.isEmpty(text) {
                result.append(draft(text, category: id, currency: currency))
            }
        }
        return result.filter { d in saved.first { $0.id == d.editingId }?.amountMinorUnits != d.amountMinorUnits }
    }

    /// The category limits together, when they are more than the monthly one: worth a word, not an error.
    func categoriesExceedMonthly(currency: String) -> Bool {
        guard setsCategories, let monthly = monthlyAmount(currency: currency) ?? savedBudget(for: nil, currency: currency)?.amountMinorUnits else { return false }
        let total = categoryTexts.compactMap { draft($0.value, category: $0.key, currency: currency).amountMinorUnits }.reduce(Int64(0)) { $0.addingClamped($1) }
        return total > monthly
    }
}

/// "$80.64 a day" for a budget that is being chosen: `DailyAllowanceService` on the first day of this month, with nothing
/// recorded yet, so it is the amount spread evenly over the month's real days.
struct SetupBudgetPreview: Equatable, Sendable {
    var perDayMinorUnits: Int64
    var days: Int
    var month: Date

    init?(monthlyMinorUnits: Int64?, currency: String, now: Date, calendar: Calendar) {
        guard let monthly = monthlyMinorUnits, monthly > 0 else { return nil }
        let start = DayKey(now, calendar: calendar).firstOfMonth.noon(in: calendar)
        let report = DailyAllowanceService.evaluate(DailyAllowanceInput(now: start, calendar: calendar, currencyCode: currency, monthlyBudgetMinorUnits: monthly,
                                                                        previousMonthBudgetMinorUnits: nil, records: [], bills: [], reserves: [],
                                                                        rollover: .off, includeBills: false))
        perDayMinorUnits = report.dailyAllowanceMinorUnits
        days = report.daysInMonth
        month = start
    }

    func explanation(calendar: Calendar, locale: Locale = .autoupdatingCurrent) -> String {
        var style = Date.FormatStyle(locale: locale)
        style.calendar = DailyDayCalendar.gregorian(in: calendar.timeZone)
        style.timeZone = calendar.timeZone
        return "Your budget spread evenly over the \(days) days of \(month.formatted(style.month(.wide))), before any spending, bills or money set aside. Home shows the real figure for each day, from what is left and the days that remain."
    }
}

// MARK: Reminders

/// The ways to say when. Presets are fixed times, so they never move.
enum SetupTiming: String, CaseIterable, Identifiable, Sendable {
    case morning, afternoon, evening, custom, smart, off

    var id: String { rawValue }

    var title: String {
        switch self {
        case .morning: "Morning"
        case .afternoon: "Afternoon"
        case .evening: "Evening"
        case .custom: "Choose a Time"
        case .smart: "Smart Timing"
        case .off: "No Reminders"
        }
    }

    var minute: Int? {
        switch self {
        case .morning: 9 * 60
        case .afternoon: 13 * 60
        case .evening: DailyReminderSettings.defaultMinuteOfDay
        case .custom, .smart, .off: nil
        }
    }
}

struct SetupReminders: Equatable, Sendable {
    /// The choices of Smart Check-Ins and the daily reminder, as they will be saved.
    var checkIns = EngagementSettings()
    var bills = BillReminderSettings()
    /// Asked for in the guide. Each account still confirms its own date.
    var wantsStatements = false
    /// "Choose a Time" was picked, also while its time equals a preset.
    var picksTime = false

    var timing: SetupTiming {
        switch checkIns.timing {
        case .off: return .off
        case .smart: return .smart
        case .fixed:
            guard !picksTime else { return .custom }
            return [.morning, .afternoon, .evening].first { $0.minute == checkIns.daily.minuteOfDay } ?? .custom
        }
    }

    mutating func choose(_ timing: SetupTiming) {
        picksTime = timing == .custom
        checkIns.daily.isEnabled = timing != .off
        guard timing != .off else { return }
        // A time to be reminded at and "In-App Only" contradict each other: the latest choice holds.
        if checkIns.frequency == .inAppOnly { checkIns.frequency = .adaptive }
        checkIns.usesSmartTiming = timing == .smart
        if timing == .smart { checkIns.learnsRoutine = true }
        if let minute = timing.minute { checkIns.daily.minuteOfDay = minute }
    }

    mutating func setFrequency(_ frequency: EngagementFrequency) {
        checkIns.frequency = frequency
        if frequency == .inAppOnly { checkIns.daily.isEnabled = false }
    }

    mutating func set(_ topic: CheckInTopic, on: Bool) {
        if on { checkIns.topicsOff.remove(topic) } else { checkIns.topicsOff.insert(topic) }
        if topic == .statements { wantsStatements = on }
    }

    /// Something chosen here is a notification.
    var notifies: Bool { checkIns.timing != .off || bills.isEnabled || wantsStatements }

    /// Notifications aren't allowed: what can only be a notification is off again. Check-ins inside TallySeam and the
    /// statement card on Home work without them.
    mutating func notificationsRefused(before: SetupReminders) {
        if before.checkIns.timing == .off { checkIns.daily.isEnabled = false; checkIns.usesSmartTiming = before.checkIns.usesSmartTiming; checkIns.learnsRoutine = before.checkIns.learnsRoutine }
        if !before.bills.isEnabled { bills.isEnabled = false }
    }
}

// MARK: Privacy

struct SetupPrivacy: Equatable, Sendable {
    /// Changed only after the owner has confirmed it is them.
    var requiresUnlock = false
    var hidesIncome = false
    var hidesNetWorth = false
    var hidesInBackground = false
    var showsWidgetAmounts = false
    var showsWatchAmounts = false

    /// How many of the choices protect something.
    func protections(privateNotifications: Bool) -> Int {
        [requiresUnlock, hidesIncome, hidesNetWorth, hidesInBackground, !showsWidgetAmounts, !showsWatchAmounts, privateNotifications].filter { $0 }.count
    }
}

// MARK: Everything together

struct SetupDraft: Equatable, Sendable {
    var name = ""
    var includesName = false
    var currency = CurrencyMath.defaultCode
    var firstWeekday = 1
    var goals: Set<FinancialFocus> = []
    var payment = OnboardingPaymentSelection()
    var budget = SetupBudget()
    var intelligence: Set<IntelligenceFeature> = []
    var reminders = SetupReminders()
    var privacy = SetupPrivacy()
    var appearance = AppearancePreference.system

    mutating func setCurrency(_ code: String) {
        budget.currencyChanged(from: currency, to: code)
        currency = code
    }

    /// The currency of the iPhone's region, when TallySeam has it.
    static func suggestedCurrency(_ locale: Locale = .current) -> String? {
        locale.currency.map(\.identifier).flatMap { CurrencyMath.supportedCodes.contains($0) ? $0 : nil }
    }
}

/// Where the guide leads. One of them is put first, by what someone said they want help with.
enum SetupNextAction: String, CaseIterable, Identifiable, Sendable {
    case addExpense, importStatement, addBill, exploreHome
    var id: String { rawValue }

    var title: String {
        switch self {
        case .addExpense: "Add Your First Expense"
        case .importStatement: "Import a Statement"
        case .addBill: "Add a Recurring Bill"
        case .exploreHome: "Explore Home"
        }
    }

    var systemImage: String {
        switch self {
        case .addExpense: "plus.circle"
        case .importStatement: "doc.text.magnifyingglass"
        case .addBill: "calendar.badge.plus"
        case .exploreHome: "house"
        }
    }

    var outcome: OnboardingOutcome {
        switch self {
        case .addExpense: .addExpense
        case .importStatement: .importStatement
        case .addBill: .addBill
        case .exploreHome: .dashboard
        }
    }

    /// Someone who already has records doesn't need a first one.
    static func recommended(goals: Set<FinancialFocus>, hasRecords: Bool) -> SetupNextAction {
        if hasRecords { return .exploreHome }
        if goals.contains(.everydaySpending) || goals.contains(.monthlyBudget) || goals.contains(.reduceSpending) { return .addExpense }
        if goals.contains(.bankStatements) { return .importStatement }
        if goals.contains(.billsAndSubscriptions) { return .addBill }
        return .addExpense
    }
}
