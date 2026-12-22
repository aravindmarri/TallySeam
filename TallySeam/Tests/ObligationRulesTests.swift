import Foundation
import Testing
@testable import TallySeam

/// The pure rules behind bills and subscriptions while recording (2.2): dates, what is missing, what is said, and
/// what is suggested. Synthetic data only.
struct ObligationRulesTests {
    private static func calendar(_ zone: String = "America/New_York") -> Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: zone)!
        c.locale = Locale(identifier: "en_US_POSIX")
        return c
    }
    private let calendar = ObligationRulesTests.calendar()
    private let us = Locale(identifier: "en_US")

    private func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    private func draft(_ amount: String = "17.99", merchant: String = "Netflix", currency: String = "USD", on date: Date? = nil) -> TransactionDraft {
        var d = TransactionDraft(currencyCode: currency, date: date ?? day(2026, 12, 21))
        d.amountText = amount
        d.merchant = merchant
        return d
    }

    private func option(_ title: String, kind: ObligationKind = .bill, currency: String = "USD", due: Date? = nil, rule: RecurrenceRule = .monthly,
                        paidOn: [Date] = []) -> ObligationOption {
        ObligationOption(id: UUID(), kind: kind, title: title, expectedAmountMinorUnits: 5_000, currencyCode: currency, rule: rule,
                         nextDueDate: due ?? day(2026, 12, 28), paidOn: paidOn)
    }

    // MARK: One-time bills

    @Test func aOneTimeBillHasNoNextDateAndNoRunningCost() {
        #expect(BillSchedule.nextDueDate(after: day(2027, 1, 5), rule: .once, customIntervalDays: nil, calendar: calendar) == nil)
        #expect(SubscriptionMath.monthlyAmount(expected: 12_000, rule: .once, customDays: nil) == nil)
        #expect(SubscriptionMath.yearlyAmount(expected: 12_000, rule: .once, customDays: nil) == nil)
        #expect(RecurrenceRule.once.displayName == "One time")
        #expect(RecurrenceRule(rawValue: "once") == .once)
        #expect(!RecurrenceRule.repeating.contains(.once))
    }

    // MARK: Next due date after a first payment

    @Test func theFirstDueDateIsOnePeriodAfterThePayment() {
        let paid = day(2026, 12, 21)
        func next(_ rule: RecurrenceRule, _ days: Int? = nil) -> Date? {
            BillSchedule.firstDueDate(afterPayment: paid, rule: rule, customIntervalDays: days, now: paid, calendar: calendar)
        }
        #expect(next(.weekly) == day(2026, 12, 28))
        #expect(next(.monthly) == day(2027, 1, 21))
        #expect(next(.yearly) == day(2027, 12, 21))
        #expect(next(.custom, 10) == day(2026, 12, 31))
        #expect(next(.custom) == nil)
        #expect(next(.once) == nil)
    }

    @Test func monthEndsAndLeapDaysAreKept() {
        func next(_ paid: Date, _ rule: RecurrenceRule, now: Date? = nil) -> Date? {
            BillSchedule.firstDueDate(afterPayment: paid, rule: rule, customIntervalDays: nil, now: now ?? paid, calendar: calendar)
        }
        #expect(next(day(2027, 1, 31), .monthly) == day(2027, 2, 28))
        #expect(next(day(2028, 1, 31), .monthly) == day(2028, 2, 29))
        #expect(next(day(2027, 1, 30), .monthly) == day(2027, 2, 28))
        #expect(next(day(2027, 1, 30), .monthly, now: day(2027, 3, 5)) == day(2027, 3, 30), "Counted from the 30th, not from February's end")
        #expect(next(day(2028, 2, 29), .yearly) == day(2029, 2, 28))
        #expect(next(day(2026, 2, 28), .monthly) == day(2026, 3, 31), "The last day of a month stays the last day")
    }

    @Test func anOldPaymentStartsAtTheNextDateStillAhead() {
        let next = BillSchedule.firstDueDate(afterPayment: day(2026, 8, 15), rule: .monthly, customIntervalDays: nil, now: day(2026, 12, 21), calendar: calendar)
        #expect(next == day(2027, 1, 15))
        let weekly = BillSchedule.firstDueDate(afterPayment: day(2026, 12, 1), rule: .weekly, customIntervalDays: nil, now: day(2026, 12, 21), calendar: calendar)
        #expect(weekly == day(2026, 12, 22))
    }

    @Test(arguments: ["America/Los_Angeles", "Asia/Kolkata", "Pacific/Auckland", "Europe/London"])
    func datesHoldAcrossTimeZonesAndClockChanges(_ zone: String) {
        let c = Self.calendar(zone)
        let paid = c.date(from: DateComponents(year: 2027, month: 2, day: 20, hour: 23, minute: 30))!
        let next = BillSchedule.firstDueDate(afterPayment: paid, rule: .monthly, customIntervalDays: nil, now: paid, calendar: c)!
        #expect(c.dateComponents([.year, .month, .day, .hour], from: next) == DateComponents(year: 2027, month: 3, day: 20, hour: 23))
    }

    // MARK: Paid twice

    @Test func aSecondPaymentOfTheSamePeriodIsNoticed() {
        // Paid on the 21st, so the bill moved to January.
        let paid = [day(2026, 12, 21)], next = day(2027, 1, 21)
        func earlier(_ on: Date, _ payments: [Date], _ due: Date, _ rule: RecurrenceRule = .monthly) -> Date? {
            BillSchedule.earlierPayment(near: on, payments: payments, nextDueDate: due, rule: rule, customIntervalDays: nil, calendar: calendar)
        }
        #expect(earlier(day(2026, 12, 21, 18), paid, next) == paid[0])
        #expect(earlier(day(2026, 12, 24), paid, next) == paid[0])
        #expect(earlier(day(2027, 1, 20), paid, next) == nil, "January's payment")
        #expect(earlier(day(2026, 12, 21), [], next) == nil)
        // Three months overdue: catching up on one day isn't a duplicate.
        #expect(earlier(day(2026, 12, 21), paid, day(2026, 11, 10)) == nil)
        #expect(earlier(day(2026, 12, 21), paid, day(2026, 12, 10)) == nil)
        #expect(earlier(day(2026, 12, 29), paid, day(2027, 1, 4), .once) == paid[0], "A one-time bill is paid once")
        #expect(earlier(day(2026, 12, 22), paid, day(2026, 12, 28), .weekly) == paid[0])
    }

    @Test func onlyAPaymentForTheDuePeriodMovesTheSchedule() {
        func current(_ on: Date) -> Bool {
            BillSchedule.paysCurrentPeriod(paidOn: on, nextDueDate: day(2026, 12, 28), rule: .monthly, customIntervalDays: nil, calendar: calendar)
        }
        #expect(current(day(2026, 12, 21)))
        #expect(current(day(2027, 1, 3)), "Paid late")
        #expect(!current(day(2026, 11, 28)), "Last month's payment")
    }

    // MARK: What is missing

    private func issues(_ choice: ObligationChoice, _ d: TransactionDraft, _ options: [ObligationOption] = []) -> [ObligationIssue] {
        ObligationRules.issues(choice, draft: d, options: options, now: day(2026, 12, 21), calendar: calendar)
    }

    @Test func aNewBillNeedsANameAndAnAmountUnlessItVaries() {
        var s = ObligationSetup(kind: .bill, isPaid: false)
        #expect(issues(.create(s), draft("", merchant: "")) == [.missingName(.bill), .missingAmount])
        s.amountVaries = true
        s.name = "Electricity"
        #expect(issues(.create(s), draft("", merchant: "")).isEmpty)
        s.rule = .custom
        #expect(issues(.create(s), draft()) == [.invalidInterval])
        s.customIntervalText = "45"
        #expect(issues(.create(s), draft()).isEmpty)
    }

    @Test func theNextDueDateMustFollowThePayment() {
        var s = ObligationSetup(kind: .subscription)
        s.dueDate = day(2026, 12, 21, 20)
        #expect(issues(.create(s), draft()) == [.dueBeforePayment])
        s.dueDate = day(2026, 12, 22)
        #expect(issues(.create(s), draft()).isEmpty)
        s.startedOn = day(2026, 12, 1)
        s.trialEndsOn = day(2026, 11, 1)
        #expect(issues(.create(s), draft()) == [.trialBeforeStart])
    }

    @Test func onlyExpensesInTheSameCurrencyPayABill() {
        let bill = option("Rent", currency: "EUR")
        #expect(issues(.payExisting(bill.id), draft(), [bill]) == [.otherCurrency("EUR")])
        #expect(issues(.payExisting(UUID()), draft(), [bill]) == [.chooseExisting])
        var income = draft()
        income.type = .income
        #expect(issues(.create(ObligationSetup(kind: .bill)), income) == [.notAnExpense])
        var refund = draft()
        refund.isRefund = true
        #expect(issues(.create(ObligationSetup(kind: .bill)), refund) == [.notAnExpense])
        #expect(issues(.none, income).isEmpty)
    }

    // MARK: Saying what happens

    private func effect(_ choice: ObligationChoice, _ d: TransactionDraft, _ options: [ObligationOption] = []) -> String? {
        ObligationText.effect(of: choice, draft: d, options: options, now: day(2026, 12, 21), calendar: calendar, locale: us)
    }

    @Test func theEffectSaysWhatIsRecordedAndWhatIsNext() {
        var next = ObligationSetup(kind: .subscription)
        next.dueDate = day(2026, 12, 30)
        #expect(effect(.create(next), draft()) == "$17.99 will be recorded today. The next renewal is December 30.")
        #expect(effect(.create(ObligationSetup(kind: .subscription)), draft()) == "$17.99 will be recorded today. The next renewal is January 21, 2027.")
        var later = ObligationSetup(kind: .bill, isPaid: false)
        later.dueDate = day(2026, 12, 29)
        #expect(effect(.create(later), draft("120")) == "This bill is scheduled for December 29. No payment will be recorded today.")
        var once = ObligationSetup(kind: .bill)
        once.rule = .once
        #expect(effect(.create(once), draft("80")) == "$80.00 will be recorded today. Nothing else will be scheduled.")
        #expect(effect(.create(ObligationSetup(kind: .bill)), draft("")) == nil)
        let rent = option("Rent", due: day(2026, 11, 28))
        #expect(effect(.payExisting(rent.id), draft("50"), [rent]) == "$50.00 will be recorded today for Rent. The next payment is then due December 28.")
        #expect(effect(.none, draft()) == nil)
    }

    @Test func zeroDecimalCurrenciesAreShownWhole() {
        #expect(effect(.create({ var s = ObligationSetup(kind: .bill); s.rule = .once; return s }()), draft("1200", currency: "JPY"))?.hasPrefix("¥1,200 will") == true)
    }

    @Test func theSaveButtonNamesWhatIsSaved() {
        var c = TransactionComposition(draft: draft())
        #expect(c.saveTitle == "Save Expense")
        c.obligation = .create(ObligationSetup(kind: .bill))
        #expect(c.saveTitle == "Save Bill & Payment")
        c.obligation = .create(ObligationSetup(kind: .bill, isPaid: false))
        #expect(c.saveTitle == "Schedule Bill")
        c.obligation = .create(ObligationSetup(kind: .subscription))
        #expect(c.saveTitle == "Save Subscription & Payment")
        c.obligation = .create(ObligationSetup(kind: .subscription, isPaid: false))
        #expect(c.saveTitle == "Save Subscription")
        c.obligation = .payExisting(UUID())
        #expect(c.saveTitle == "Record Payment")
        c.obligation = .none
        c.draft.type = .income
        #expect(c.saveTitle == "Save Income")
        c.draft.type = .transfer
        #expect(c.saveTitle == "Save Transfer")
        c.draft.editingId = UUID()
        #expect(c.saveTitle == "Save Changes")
    }

    // MARK: Suggestions

    @Test func namesSuggestBillsAndSubscriptions() {
        #expect(ObligationAdvisor.likelyKind(for: "Netflix") == .subscription)
        #expect(ObligationAdvisor.likelyKind(for: "SPOTIFY 0142") == .subscription)
        #expect(ObligationAdvisor.likelyKind(for: "City Electricity") == .bill)
        #expect(ObligationAdvisor.likelyKind(for: "Rent") == .bill)
        #expect(ObligationAdvisor.likelyKind(for: "Verizon") == .bill)
        #expect(ObligationAdvisor.likelyKind(for: "Corner Coffee") == nil)
        #expect(ObligationAdvisor.likelyKind(for: "Parenthood Books") == nil, "Whole words only")
        #expect(ObligationAdvisor.likelyKind(for: "") == nil)
    }

    @Test func aSavedBillIsOfferedBeforeANewOne() {
        let netflix = option("Netflix", kind: .subscription), rent = option("Rent"), euro = option("Netflix", kind: .subscription, currency: "EUR")
        #expect(ObligationAdvisor.suggestion(merchant: "NETFLIX.COM", options: [rent, euro, netflix], currencyCode: "USD") == .payExisting(netflix))
        #expect(ObligationAdvisor.suggestion(merchant: "Netflix", options: [rent], currencyCode: "USD") == .setUp(.subscription))
        #expect(ObligationAdvisor.suggestion(merchant: "Corner Coffee", options: [rent, netflix], currencyCode: "USD") == nil)
        #expect(ObligationAdvisor.ranked([rent, netflix, euro], kind: .subscription, merchant: "Netflix", currencyCode: "USD").map(\.id) == [netflix.id, euro.id])
    }

    // MARK: Kept for later

    @Test func theSetupSurvivesFinishLaterAndOldPayloadsStillRead() throws {
        var s = ObligationSetup(kind: .subscription)
        s.name = "Music"
        s.rule = .yearly
        s.paysAutomatically = true
        var c = CarriedPurpose(purpose: .expense)
        c.obligation = .create(s)
        #expect(try JSONDecoder().decode(CarriedPurpose.self, from: JSONEncoder().encode(c)) == c)
        let old = try JSONDecoder().decode(CarriedPurpose.self, from: Data(#"{"purpose":"workPayment"}"#.utf8))
        #expect(old.obligation == nil)
    }
}
