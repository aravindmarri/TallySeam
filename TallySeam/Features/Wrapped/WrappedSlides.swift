import Foundation

// The words and figures of a story, one page at a time. Foundation only: what a page says is decided here and tested
// without a screen. An amount that is hidden on Home is hidden here too, in the text and for VoiceOver.

struct WrappedSlide: Identifiable, Equatable, Sendable {
    /// One line of a breakdown.
    struct Row: Equatable, Sendable {
        var name: String
        var value: String
        /// 0…1 for a small bar; nil for none.
        var share: Double?
        /// What VoiceOver says for the value, when it isn't the value itself.
        var spokenValue: String?
    }

    let id: Int
    let symbol: String
    let eyebrow: String
    let headline: String
    let detail: [String]
    /// An amount that counts up when the slide appears.
    let amount: Int64?
    var rows: [Row] = []
    /// The headline stands for a hidden amount.
    var isHidden = false

    var spokenHeadline: String { isHidden ? DisplayPrivacy.spokenMask : headline }
}

/// Which amounts are hidden, as chosen on Home and in Settings.
struct WrappedPrivacy: Equatable, Sendable {
    var hidesIncome = false
    var hidesNetWorth = false
}

enum WrappedSlides {
    private static func money(_ minor: Int64, _ code: String) -> String { CurrencyMath.format(minor, currencyCode: code) }

    private static func signed(_ minor: Int64, _ code: String) -> String { (minor > 0 ? "+" : "") + money(minor, code) }

    private static func count(_ n: Int, _ one: String, _ many: String) -> String { "\(n) \(n == 1 ? one : many)" }

    /// The pages, numbered in order.
    private struct Pages {
        var slides: [WrappedSlide] = []

        mutating func add(_ symbol: String, _ eyebrow: String, _ headline: String, _ detail: [String], amount: Int64? = nil, rows: [WrappedSlide.Row] = [],
                          isHidden: Bool = false) {
            slides.append(WrappedSlide(id: slides.count, symbol: symbol, eyebrow: eyebrow, headline: headline, detail: detail, amount: amount, rows: rows,
                                       isHidden: isHidden))
        }
    }

    static func make(_ s: WrappedStory, calendar: Calendar, privacy: WrappedPrivacy = WrappedPrivacy()) -> [WrappedSlide] {
        let code = s.currencyCode
        var pages = Pages()
        pages.add("sparkles", MoneyWrappedService.title(s, calendar: calendar), "Your Money Wrapped", [recorded(s)])
        if s.spentMinorUnits > 0 || s.incomeMinorUnits > 0 {
            var detail: [String] = []
            if let change = s.spendingChangePercent {
                detail.append(change == 0 ? "About the same as the \(s.period == .year ? "same time last year" : "one before")."
                              : "\(abs(change))% \(change < 0 ? "less" : "more") than the \(s.period == .year ? "same time last year" : "one before").")
            }
            // Beside the spending, the cash flow would give a hidden income away.
            if s.incomeMinorUnits > 0, !privacy.hidesIncome {
                detail.append("Income \(money(s.incomeMinorUnits, code)). Cash flow \(money(s.netMinorUnits, code)), which isn't a bank balance.")
            }
            if let other = otherCurrencies(s) { detail.append(other) }
            pages.add("creditcard", "You spent", money(s.spentMinorUnits, code), detail, amount: s.spentMinorUnits)
        }
        if let top = s.topCategory {
            pages.add("square.grid.2x2", "Most went to", top.name,
                      ["\(money(top.amountMinorUnits, code)), \(top.sharePercent)% of your spending.",
                       "\(count(s.categoriesUsed, "category", "categories")) in all."])
        }
        addBiggestDay(s, to: &pages, calendar: calendar)
        if let m = s.topMerchant {
            pages.add("storefront", "Your regular", m.name, ["\(m.count) times. Shown here only, never on a share card."])
        }
        if s.reviewedDays > 0 || s.savedTowardGoalsMinorUnits > 0 {
            var detail: [String] = []
            if s.reviewedDays > 0 { detail.append(reviewed(s)) }
            if s.savedTowardGoalsMinorUnits > 0 { detail.append("\(money(s.savedTowardGoalsMinorUnits, code)) put toward your goals.") }
            pages.add("checkmark.seal", "Your habits", s.reviewedDays > 0 ? count(s.reviewedDays, "day", "days") + " reviewed" : "Saving for what matters", detail)
        }
        pages.add("hand.wave", s.isComplete ? "That's a wrap" : "So far, so good",
                  s.isComplete ? "Thanks for keeping count." : "The year isn't over yet.", ["Share a card, or keep it to yourself."])
        return pages.slides
    }

    /// The monthly review: the same story with everything there is to say about the month. A page without records behind
    /// it isn't there.
    static func make(_ r: MonthlyReview, calendar: Calendar, privacy: WrappedPrivacy = WrappedPrivacy()) -> [WrappedSlide] {
        let s = r.story
        let code = s.currencyCode
        let month = monthName(s.range.start, calendar: calendar)
        var pages = Pages()

        pages.add("sparkles", MoneyWrappedService.title(s, calendar: calendar), "Your \(month) story",
                  [recorded(s), "Everything here comes from what you recorded."])

        if r.hasIncome {
            let hidden = privacy.hidesIncome
            pages.add("arrow.down.circle", "Recorded income", DisplayPrivacy.text(money(s.incomeMinorUnits, code), hidden: hidden),
                      hidden ? ["Hidden, as you chose on Home."] : [], amount: hidden ? nil : s.incomeMinorUnits, isHidden: hidden)
        }
        if r.hasSpending {
            var detail: [String] = []
            if let before = r.previousSpentMinorUnits, before > 0, let change = s.spendingChangePercent {
                let earlier = monthName(calendar.date(byAdding: .month, value: -1, to: s.range.start) ?? s.range.start, calendar: calendar)
                detail.append(change == 0 ? "About the same as in \(earlier)." : "\(abs(change))% \(change < 0 ? "less" : "more") than in \(earlier).")
            }
            if let other = otherCurrencies(s) { detail.append(other) }
            pages.add("arrow.up.circle", "Recorded expenses", money(s.spentMinorUnits, code), detail, amount: s.spentMinorUnits)
        }
        if r.hasCashFlow {
            let hidden = privacy.hidesIncome
            pages.add("equal.circle", "Net cash flow", DisplayPrivacy.text(money(s.netMinorUnits, code), hidden: hidden),
                      [hidden ? "Hidden together with your income." : "Income minus expenses. It isn't a bank balance."],
                      amount: hidden ? nil : s.netMinorUnits, isHidden: hidden)
        }
        if !r.categories.isEmpty {
            var rows = r.categories.map { WrappedSlide.Row(name: $0.name, value: "\(money($0.amountMinorUnits, code)) · \($0.percent)%", share: Double($0.percent) / 100,
                                                           spokenValue: "\(money($0.amountMinorUnits, code)), \($0.percent) percent") }
            if r.otherCategoriesMinorUnits > 0 {
                rows.append(WrappedSlide.Row(name: "Everything else", value: money(r.otherCategoriesMinorUnits, code),
                                             share: Double(MonthlyReviewBuilder.percent(r.otherCategoriesMinorUnits, of: s.spentMinorUnits)) / 100))
            }
            pages.add("square.grid.2x2", "Where it went", r.categories.count == 1 ? r.categories[0].name : "Spending by category", [], rows: rows)
        }
        if !r.changes.isEmpty {
            let rows = r.changes.map { WrappedSlide.Row(name: $0.name, value: signed($0.differenceMinorUnits, code),
                                                        spokenValue: "\(money(Int64(clamping: $0.differenceMinorUnits.magnitude), code)) \($0.differenceMinorUnits < 0 ? "less" : "more")") }
            pages.add("arrow.up.arrow.down", "Compared with the month before", "Biggest changes", [], rows: rows)
        } else {
            addBiggestDay(s, to: &pages, calendar: calendar)
        }
        if let b = r.bills {
            var detail: [String] = []
            if b.payments > 0 { detail.append("\(money(b.paidMinorUnits, code)) of your spending.") }
            if b.subscriptions > 0 {
                var line = count(b.subscriptions, "active subscription", "active subscriptions")
                if b.monthlyCostMinorUnits > 0 { line += " now, about \(money(b.monthlyCostMinorUnits, code)) a month" }
                if b.subscriptionsWithoutAmount > 0 { line += ". \(b.subscriptionsWithoutAmount) without an amount \(b.subscriptionsWithoutAmount == 1 ? "isn't" : "aren't") counted" }
                detail.append(line + ".")
            }
            pages.add("calendar.badge.clock", "Bills and subscriptions",
                      b.payments > 0 ? count(b.payments, "payment", "payments") + " recorded" : count(b.subscriptions, "subscription", "subscriptions"), detail)
        }
        if !r.goals.isEmpty {
            let rows = r.goals.prefix(4).map { WrappedSlide.Row(name: $0.title, value: "\(signed($0.addedMinorUnits, code)) · \($0.percent)%", share: Double($0.percent) / 100,
                                                                spokenValue: "\(money($0.addedMinorUnits, code)) added, \($0.percent) percent of the goal") }
            pages.add("target", "Savings goals", r.goals.contains(where: \.isReached) ? "You reached a goal" : "A little closer", [], rows: Array(rows))
        }
        if let n = r.netWorth {
            let hidden = privacy.hidesNetWorth
            func name(_ key: Int) -> String { SnapshotMonth.date(for: key, calendar: calendar).map { monthName($0, calendar: calendar) } ?? "" }
            pages.add("chart.line.uptrend.xyaxis", "Net worth", DisplayPrivacy.text(signed(n.changeMinorUnits, code), hidden: hidden),
                      [hidden ? "Hidden, as you chose on Home." : "From your \(name(n.fromMonth)) check-in to your \(name(n.toMonth)) one."], isHidden: hidden)
        }
        if s.reviewedDays > 0 || !r.achievements.isEmpty {
            pages.add("checkmark.seal", "Your progress",
                      s.reviewedDays > 0 ? count(s.reviewedDays, "day", "days") + " reviewed" : count(r.achievements.count, "achievement", "achievements") + " earned",
                      s.reviewedDays > 0 ? [reviewed(s)] : [], rows: r.achievements.prefix(5).map { WrappedSlide.Row(name: $0, value: "Earned") })
        }
        if !r.nextSteps.isEmpty { pages.add("lightbulb", "For next month", "A few small steps", r.nextSteps) }
        pages.add("hand.wave", "That was \(month)", "Thanks for keeping count.", ["Share how it went, without any amounts, or keep it to yourself."])
        return pages.slides
    }

    private static func recorded(_ s: WrappedStory) -> String {
        "\(count(s.entryCount, "entry", "entries")) on \(s.activeDays) of \(s.elapsedDays) days."
    }

    private static func reviewed(_ s: WrappedStory) -> String {
        "\(count(s.reviewedDays, "day", "days")) reviewed in Daily Tally, \(s.longestReviewRun) in a row at best."
    }

    private static func otherCurrencies(_ s: WrappedStory) -> String? {
        s.otherCurrencyEntries > 0 ? "Plus \(count(s.otherCurrencyEntries, "entry", "entries")) in other currencies, not added here." : nil
    }

    private static func addBiggestDay(_ s: WrappedStory, to pages: inout Pages, calendar: Calendar) {
        guard let big = s.biggestDay else { return }
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.abbreviated).day()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        pages.add("calendar", "Your biggest day", big.date.formatted(style),
                  ["\(money(big.amountMinorUnits, s.currencyCode)) spent that day.",
                   s.noSpendDays == 1 ? "And 1 day with no spending recorded." : "And \(s.noSpendDays) days with no spending recorded."])
    }

    private static func monthName(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.month(.wide)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }
}
