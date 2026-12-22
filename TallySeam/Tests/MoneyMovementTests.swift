import Foundation
import XCTest
@testable import TallySeam

/// Quick Add 3.0, the pure rules: destinations, purposes, labels, titles, inline guidance, the impact preview, the
/// loan breakdown text and investment trades. Synthetic data only.
final class MoneyMovementTests: XCTestCase {
    private let checking = QuickCaptureMethod(id: UUID(), name: "Synthetic Checking", type: .debitCard, isActive: true)
    private let savings = QuickCaptureMethod(id: UUID(), name: "Synthetic Savings", type: .bankTransfer, isActive: true)
    private let cash = QuickCaptureMethod(id: UUID(), name: "Wallet", type: .cash, isActive: true)
    private let card = QuickCaptureMethod(id: UUID(), name: "Synthetic Card", type: .creditCard, isActive: true)
    private let brokerage = QuickCaptureMethod(id: UUID(), name: "Synthetic Brokerage", type: .investment, isActive: true)
    private let wallet = QuickCaptureMethod(id: UUID(), name: "Phone Wallet", type: .applePay, isActive: true)
    private let closed = QuickCaptureMethod(id: UUID(), name: "Old Account", type: .debitCard, isActive: false)
    private var methods: [QuickCaptureMethod] { [checking, savings, cash, card, brokerage, wallet, closed] }

    private let autoLoan = MovementLoan(id: UUID(), name: "Auto Loan", kind: .auto, lender: "Synthetic Lender", currencyCode: "USD",
                                        paymentMinorUnits: 65_000)
    private let studentLoan = MovementLoan(id: UUID(), name: "Student Loan", kind: .student, currencyCode: "USD")
    private let euroLoan = MovementLoan(id: UUID(), name: "Euro Loan", kind: .personal, currencyCode: "EUR")
    private lazy var cardLoan = MovementLoan(id: UUID(), name: "Card debt", kind: .creditCard, currencyCode: "USD",
                                             cardPaymentMethodId: card.id)
    private let borrowed = MovementDebt(id: UUID(), direction: .borrowed, counterparty: "Sam", currencyCode: "USD", remainingMinorUnits: 30_000)
    private let lent = MovementDebt(id: UUID(), direction: .lent, counterparty: "Alex", currencyCode: "USD", remainingMinorUnits: 20_000)
    private let settled = MovementDebt(id: UUID(), direction: .borrowed, counterparty: "Jo", currencyCode: "USD", remainingMinorUnits: 0)

    // MARK: - Destinations

    func testDestinationsAreGroupedFromRealRecordsOnly() {
        let groups = MovementCatalog.destinations(sourceId: checking.id, methods: methods, loans: [autoLoan, studentLoan, cardLoan],
                                                  debts: [borrowed, lent, settled], currencyCode: "USD")
        XCTAssertEqual(groups.map(\.group), [.myAccounts, .creditCards, .loansAndDebts, .investments, .other])
        let all = groups.flatMap(\.options).map(\.destination)
        XCTAssertFalse(all.contains(.account(checking.id)), "An account is never offered as a transfer to itself.")
        XCTAssertFalse(all.contains(.account(closed.id)), "Inactive accounts aren't offered.")
        XCTAssertFalse(all.contains(.account(wallet.id)), "A wallet is a payment channel, not a destination.")
        XCTAssertTrue(all.contains(.account(savings.id)))
        XCTAssertTrue(all.contains(.account(cash.id)))
        XCTAssertTrue(all.contains(.card(card.id)))
        XCTAssertTrue(all.contains(.investmentAccount(brokerage.id)))
        XCTAssertTrue(all.contains(.loan(autoLoan.id)))
        XCTAssertTrue(all.contains(.loan(studentLoan.id)))
        XCTAssertFalse(all.contains(.loan(cardLoan.id)), "A card's debt is paid by a transfer to the card, never listed twice.")
        XCTAssertTrue(all.contains(.borrowedFrom(borrowed.id)))
        XCTAssertFalse(all.contains(.borrowedFrom(settled.id)), "A settled debt isn't offered.")
        XCTAssertFalse(all.contains(.borrowedFrom(lent.id)), "Money lent is owed to the person, so it isn't paid back by them.")
        XCTAssertTrue(all.contains(.lendTo))
        XCTAssertTrue(all.contains(.international))
        XCTAssertTrue(all.contains(.external))
    }

    func testCardDebtLoanShowsWhenItsCardIsInactive() {
        let inactiveCard = QuickCaptureMethod(id: card.id, name: card.name, type: .creditCard, isActive: false)
        let groups = MovementCatalog.destinations(sourceId: nil, methods: [checking, inactiveCard], loans: [cardLoan], debts: [], currencyCode: "USD")
        XCTAssertTrue(groups.flatMap(\.options).map(\.destination).contains(.loan(cardLoan.id)))
    }

    func testLoanInAnotherCurrencySaysSo() {
        let groups = MovementCatalog.destinations(sourceId: nil, methods: [], loans: [euroLoan], debts: [], currencyCode: "USD")
        let option = groups.flatMap(\.options).first { $0.destination == .loan(euroLoan.id) }
        XCTAssertEqual(option?.subtitle?.contains("EUR"), true)
    }

    func testNoAccountsStillOffersOtherActivitiesButNoMadeUpAccounts() {
        let groups = MovementCatalog.destinations(sourceId: nil, methods: [], loans: [], debts: [], currencyCode: "USD")
        XCTAssertEqual(groups.map(\.group), [.investments, .other])
        XCTAssertEqual(groups.first?.options.map(\.destination), [.investmentTrade])
    }

    // MARK: - Purposes

    func testSuggestedPurposeFollowsTheDestination() {
        func p(_ from: PaymentMethodType?, _ to: MovementDestination, _ toType: PaymentMethodType?) -> TransactionPurpose {
            MovementPurposes.suggested(sourceType: from, destination: to, destinationType: toType)
        }
        XCTAssertEqual(p(.debitCard, .account(savings.id), .bankTransfer), .internalTransfer, "Checking to savings")
        XCTAssertEqual(p(.debitCard, .card(card.id), .creditCard), .creditCardRepayment, "Checking to credit card")
        XCTAssertEqual(p(.debitCard, .loan(studentLoan.id), nil), .loanPayment, "Checking to student loan")
        XCTAssertEqual(p(.debitCard, .loan(autoLoan.id), nil), .loanPayment, "Checking to auto loan")
        XCTAssertEqual(p(.debitCard, .investmentAccount(brokerage.id), .investment), .investmentContribution, "Checking to brokerage")
        XCTAssertEqual(p(.investment, .account(checking.id), .debitCard), .investmentWithdrawal, "Brokerage to checking")
        XCTAssertEqual(p(.debitCard, .account(cash.id), .cash), .cashWithdrawal)
        XCTAssertEqual(p(.cash, .account(checking.id), .debitCard), .cashDeposit)
        XCTAssertEqual(p(.debitCard, .external, nil), .externalPayment, "Someone else's account is never an internal transfer.")
        XCTAssertEqual(p(.debitCard, .lendTo, nil), .moneyLent)
        XCTAssertEqual(p(.debitCard, .borrowedFrom(borrowed.id), nil), .borrowedMoneyRepaid)
    }

    func testTransferPurposeChoicesNeverCountAsSpendingForOwnAccounts() {
        for p in MovementPurposes.transferChoices(for: .account(savings.id)) {
            XCTAssertEqual(p.treatment, .notCounted, "\(p) moves money the person still owns.")
        }
        XCTAssertFalse(MovementPurposes.transferChoices(for: .external).contains(.internalTransfer),
                       "A payment to someone else can't be called an internal transfer.")
    }

    func testPersonalPurposesAreOfferedBothWays() {
        let out = MovementPurposes.choices(for: .expense)
        let into = MovementPurposes.choices(for: .income)
        XCTAssertEqual(out.first, .expense)
        XCTAssertEqual(into.first, .income)
        for p in [TransactionPurpose.giftGiven, .familySupport, .splitSettlement, .moneyLent, .borrowedMoneyRepaid] { XCTAssertTrue(out.contains(p)) }
        for p in [TransactionPurpose.giftReceived, .familySupport, .reimbursement, .moneyBorrowed, .loanRepaymentReceived] {
            XCTAssertTrue(into.contains(p))
        }
        XCTAssertFalse(into.contains(.splitSettlement), "Money received for a split goes through Settle Up: here it would count as income and leave the debt")
        for p in out { XCTAssertTrue(p.directions.contains(.moneyOut), "\(p) must fit money out.") }
        for p in into { XCTAssertTrue(p.directions.contains(.moneyIn), "\(p) must fit money in.") }
        XCTAssertTrue(MovementPurposes.choices(for: .transfer).isEmpty)
    }

    // MARK: - Activity and labels

    func testActivityResolution() {
        XCTAssertEqual(MovementActivity.resolve(type: .expense, destination: nil, purpose: nil), .expense)
        XCTAssertEqual(MovementActivity.resolve(type: .expense, destination: nil, purpose: .expense), .expense)
        XCTAssertEqual(MovementActivity.resolve(type: .income, destination: nil, purpose: nil), .income)
        XCTAssertEqual(MovementActivity.resolve(type: .transfer, destination: .account(savings.id), purpose: .internalTransfer), .internalTransfer)
        XCTAssertEqual(MovementActivity.resolve(type: .transfer, destination: .card(card.id), purpose: .creditCardRepayment), .cardRepayment)
        XCTAssertEqual(MovementActivity.resolve(type: .transfer, destination: .loan(autoLoan.id), purpose: .loanPayment), .loanPayment)
        XCTAssertEqual(MovementActivity.resolve(type: .transfer, destination: .investmentAccount(brokerage.id), purpose: .investmentContribution),
                       .investmentContribution)
        XCTAssertEqual(MovementActivity.resolve(type: .transfer, destination: .account(checking.id), purpose: .investmentWithdrawal),
                       .investmentWithdrawal)
        XCTAssertEqual(MovementActivity.resolve(type: .transfer, destination: .lendTo, purpose: nil), .personal(.moneyLent))
        XCTAssertEqual(MovementActivity.resolve(type: .income, destination: nil, purpose: .reimbursement), .personal(.reimbursement))
        XCTAssertEqual(MovementActivity.resolve(type: .income, destination: nil, purpose: .dividend), .purposed(.dividend))
        XCTAssertFalse(MovementActivity.expense.isAdvanced)
        XCTAssertFalse(MovementActivity.internalTransfer.isAdvanced)
        XCTAssertTrue(MovementActivity.loanPayment.isAdvanced)
    }

    func testContextAwareLabels() {
        let expense = MovementLabels.of(.expense)
        XCTAssertEqual([expense.counterparty, expense.category, expense.source], ["Merchant", "Category", "Paid with"])
        XCTAssertEqual(expense.counterpartyPlaceholder, "Enter merchant")
        let income = MovementLabels.of(.income)
        XCTAssertEqual([income.counterparty, income.category, income.source], ["Received from", "Income category", "Received into"])
        let transfer = MovementLabels.of(.internalTransfer)
        XCTAssertNil(transfer.counterparty, "Nobody else is involved, so there's no merchant field.")
        XCTAssertEqual([transfer.source, transfer.destination, transfer.detail], ["From", "To", "Purpose"])
        let loan = MovementLabels.of(.loanPayment)
        XCTAssertEqual([loan.source, loan.destination, loan.detail], ["Pay from", "Loan", "Payment breakdown"])
        let invest = MovementLabels.of(.investmentContribution)
        XCTAssertEqual([invest.source, invest.destination], ["From account", "Investment account"])
        let personal = MovementLabels.of(.personal(.loanRepaymentReceived))
        XCTAssertEqual([personal.counterparty, personal.detail], ["Person", "Related debt or receivable"])
        XCTAssertEqual(personal.source, "Received into")
        XCTAssertNil(personal.category)
        XCTAssertEqual(MovementLabels.of(.personal(.borrowedMoneyRepaid)).source, "Paid from")
    }

    // MARK: - Titles and optional fields

    func testFallbackTitleNeverMakesUpAMerchant() {
        XCTAssertEqual(MovementTitle.fallback(type: .expense, isRefund: false, categoryName: "Groceries", purpose: nil), "Groceries")
        XCTAssertEqual(MovementTitle.fallback(type: .expense, isRefund: false, categoryName: "Transportation", purpose: nil), "Transportation")
        XCTAssertEqual(MovementTitle.fallback(type: .income, isRefund: false, categoryName: nil, purpose: nil), "Income")
        XCTAssertEqual(MovementTitle.fallback(type: .transfer, isRefund: false, categoryName: "Groceries", purpose: nil), "Transfer",
                       "A transfer has no category.")
        XCTAssertEqual(MovementTitle.fallback(type: .expense, isRefund: false, categoryName: nil, purpose: .loanPayment, loanName: "Auto Loan"),
                       "Auto Loan payment")
        XCTAssertEqual(MovementTitle.fallback(type: .transfer, isRefund: false, categoryName: nil, purpose: .creditCardRepayment), "Card payment")
        XCTAssertEqual(MovementTitle.fallback(type: .transfer, isRefund: false, categoryName: nil, purpose: .investmentContribution),
                       "Investment contribution")
        XCTAssertEqual(MovementTitle.fallback(type: .expense, isRefund: true, categoryName: nil, purpose: nil), "Refund")
    }

    func testBlankMerchantWithAValidAmountSaves() throws {
        var d = TransactionDraft(currencyCode: "USD")
        d.amountText = "12.40"
        XCTAssertEqual(d.validationErrors(categoryKinds: [:]), [], "Amount is the only required field.")
        let r = try d.makeRecord(categoryKinds: [:])
        XCTAssertEqual(r.title, "Expense")
        XCTAssertNil(r.merchant, "A merchant is never made up.")
        XCTAssertNil(r.notes)
        let named = try d.makeRecord(categoryKinds: [:], fallbackTitle: "Groceries")
        XCTAssertEqual(named.title, "Groceries")
        XCTAssertNil(named.merchant)
        let blankFallback = try d.makeRecord(categoryKinds: [:], fallbackTitle: "   ")
        XCTAssertEqual(blankFallback.title, "Expense")
    }

    func testBlankDescriptionAndNotesForEveryType() throws {
        for type in [TransactionType.expense, .income, .transfer, .adjustment] {
            var d = TransactionDraft(currencyCode: "USD")
            d.type = type
            d.amountText = "5"
            d.title = "   "
            d.notes = "  "
            let r = try d.makeRecord(categoryKinds: [:])
            XCTAssertEqual(r.title, TransactionDraft.genericTitle(type: type, isRefund: false))
            XCTAssertNil(r.notes)
        }
    }

    func testMerchantDescriptionAndNotesAreStoredIndependently() throws {
        var d = TransactionDraft(currencyCode: "USD")
        d.amountText = "18.75"
        d.merchant = "Corner Cafe"
        d.title = "Team lunch"
        d.notes = "Paid for two"
        let r = try d.makeRecord(categoryKinds: [:], fallbackTitle: "Restaurants")
        XCTAssertEqual(r.merchant, "Corner Cafe")
        XCTAssertEqual(r.title, "Team lunch", "The description is the title; the fallback is unused.")
        XCTAssertEqual(r.notes, "Paid for two")
        d.title = ""
        let m = try d.makeRecord(categoryKinds: [:], fallbackTitle: "Restaurants")
        XCTAssertEqual(m.title, "Corner Cafe", "With no description the merchant names it, as before.")
        XCTAssertEqual(m.merchant, "Corner Cafe")
    }

    func testRequiredFieldsStillRefused() {
        var d = TransactionDraft(currencyCode: "USD")
        XCTAssertEqual(d.validationErrors(categoryKinds: [:]), [.invalidAmount])
        d.amountText = "0"
        XCTAssertEqual(d.validationErrors(categoryKinds: [:]), [.zeroAmount])
        d.amountText = "12.345"
        XCTAssertEqual(d.validationErrors(categoryKinds: [:]), [.invalidAmount])
        d.amountText = "10"
        d.type = .transfer
        let a = UUID()
        d.paymentMethodId = a
        d.transferDestinationPaymentMethodId = a
        XCTAssertEqual(d.validationErrors(categoryKinds: [:]), [.sameTransferAccounts])
    }

    // MARK: - Inline guidance

    private func input(_ type: TransactionType = .transfer, amount: Int64? = 65_000, currency: String = "USD", source: UUID? = nil,
                       to: MovementDestination? = nil, purpose: TransactionPurpose? = nil) -> MovementInput {
        MovementInput(type: type, amountMinorUnits: amount, currencyCode: currency, sourceId: source, destination: to, purpose: purpose)
    }

    func testOrdinaryExpenseHasNothingMissing() {
        XCTAssertEqual(MovementValidation.issues(input(.expense, amount: 450)), [])
        XCTAssertEqual(MovementValidation.issues(input(.income, amount: 250_000)), [])
    }

    func testTransferNeedsADestinationAndNeverItself() {
        XCTAssertEqual(MovementValidation.issues(input()).map(\.field), [.destination])
        XCTAssertEqual(MovementValidation.issues(input(source: checking.id, to: .account(checking.id))).map(\.field), [.destination])
        XCTAssertEqual(MovementValidation.issues(input(source: checking.id, to: .account(savings.id))), [])
    }

    func testLoanPaymentBreakdown() {
        var i = input(source: checking.id, to: .loan(autoLoan.id), purpose: .loanPayment)
        i.loan = autoLoan
        XCTAssertEqual(MovementValidation.issues(i), [], "\"I'll add the breakdown later\" is always allowed.")
        i.allocation = LoanAllocation(principalMinorUnits: 52_000, interestMinorUnits: 13_000)
        XCTAssertEqual(MovementValidation.issues(i), [])
        i.allocation = LoanAllocation(principalMinorUnits: 50_000, interestMinorUnits: 13_000)
        XCTAssertEqual(MovementValidation.issues(i).map(\.field), [.breakdown])
        XCTAssertTrue(MovementValidation.issues(i)[0].message.contains("short"))
        i.allocation = LoanAllocation(principalMinorUnits: 60_000, interestMinorUnits: 13_000)
        XCTAssertTrue(MovementValidation.issues(i)[0].message.contains("more than"))
        i.allocation = nil
        i.allocationTextInvalid = true
        XCTAssertEqual(MovementValidation.issues(i).map(\.field), [.breakdown])
    }

    func testLoanPaymentUsesTheLoansCurrency() {
        var i = input(to: .loan(euroLoan.id), purpose: .loanPayment)
        i.loan = euroLoan
        XCTAssertEqual(MovementValidation.issues(i).map(\.field), [.currency])
        i.currencyCode = "EUR"
        XCTAssertEqual(MovementValidation.issues(i), [])
        var missing = input(to: .loan(UUID()), purpose: .loanPayment)
        missing.loan = nil
        XCTAssertEqual(MovementValidation.issues(missing).map(\.field), [.destination])
    }

    func testPersonalPaymentsNeedThePersonOrTheirRecord() {
        var lend = input(to: .lendTo)
        XCTAssertEqual(MovementValidation.issues(lend).map(\.field), [.person])
        lend.counterparty = "Alex"
        XCTAssertEqual(MovementValidation.issues(lend), [])
        var repay = input(.income, amount: 5_000, purpose: .loanRepaymentReceived)
        XCTAssertEqual(MovementValidation.issues(repay).map(\.field), [.debt])
        repay.debt = lent
        XCTAssertEqual(MovementValidation.issues(repay), [])
        repay.amountMinorUnits = 25_000
        XCTAssertEqual(MovementValidation.issues(repay).map(\.field), [.debt], "More than is still owed.")
        var back = input(.expense, amount: 10_000, purpose: .borrowedMoneyRepaid)
        back.debt = MovementDebt(id: UUID(), direction: .borrowed, counterparty: "Kim", currencyCode: "EUR", remainingMinorUnits: 50_000)
        XCTAssertEqual(MovementValidation.issues(back).map(\.field), [.currency])
        let gift = input(.expense, amount: 2_000, purpose: .giftGiven)
        XCTAssertEqual(MovementValidation.issues(gift), [], "A gift needs no name.")
    }

    // MARK: - Impact preview

    func testLoanPaymentWithUnknownBreakdownNeverClaimsPrincipal() {
        let lines = MovementImpact.preview(activity: .loanPayment, amountMinorUnits: 65_000, allocation: nil, debt: nil, destinationName: "Auto Loan")
        XCTAssertEqual(lines[0], ImpactLine(label: "Cash paid", amountMinorUnits: 65_000))
        XCTAssertNil(lines[1].amountMinorUnits, "No principal reduction without a confirmed breakdown.")
        XCTAssertEqual(lines[2].label, "Remaining amount requiring allocation")
        XCTAssertEqual(lines[2].amountMinorUnits, 65_000)
    }

    func testLoanPaymentWithBreakdown() {
        let a = LoanAllocation(principalMinorUnits: 52_000, interestMinorUnits: 12_000, feesMinorUnits: 1_000)
        let lines = MovementImpact.preview(activity: .loanPayment, amountMinorUnits: 65_000, allocation: a, debt: nil, destinationName: nil)
        XCTAssertEqual(lines.map(\.amountMinorUnits), [65_000, 52_000, 13_000])
    }

    func testPreviewsNeverClaimNetWorthIsUnchanged() {
        let activities: [MovementActivity] = [.internalTransfer, .cardRepayment, .loanPayment, .investmentContribution, .investmentWithdrawal,
                                              .personal(.moneyLent), .personal(.moneyBorrowed), .personal(.reimbursement), .purposed(.dividend)]
        for a in activities {
            let lines = MovementImpact.preview(activity: a, amountMinorUnits: 10_000, allocation: nil, debt: lent, destinationName: "X")
            XCTAssertFalse(lines.isEmpty, "\(a)")
            XCTAssertFalse(lines.contains { $0.label.localizedCaseInsensitiveContains("net worth") }, "\(a)")
        }
        let contribution = MovementImpact.preview(activity: .investmentContribution, amountMinorUnits: 10_000, allocation: nil, debt: nil,
                                                  destinationName: "Synthetic Brokerage")
        XCTAssertEqual(contribution.map(\.label), ["Moved into Synthetic Brokerage", "Ordinary spending", "Income", "Holdings"])
        let card = MovementImpact.preview(activity: .cardRepayment, amountMinorUnits: 10_000, allocation: nil, debt: nil, destinationName: "Card")
        XCTAssertEqual(card[1].detail, "Not counted as another purchase")
        XCTAssertTrue(MovementImpact.preview(activity: .expense, amountMinorUnits: 10_000, allocation: nil, debt: nil, destinationName: nil).isEmpty,
                      "An ordinary expense shows no preview.")
        XCTAssertTrue(MovementImpact.preview(activity: .loanPayment, amountMinorUnits: nil, allocation: nil, debt: nil, destinationName: nil).isEmpty)
    }

    func testRepaymentPreviewShowsWhatIsStillOwed() {
        let lines = MovementImpact.preview(activity: .personal(.loanRepaymentReceived), amountMinorUnits: 5_000, allocation: nil, debt: lent,
                                           destinationName: nil)
        XCTAssertEqual(lines[0], ImpactLine(label: "Alex will still owe", amountMinorUnits: 15_000))
    }

    // MARK: - Breakdown text

    func testAllocationTextIsStrict() {
        var t = AllocationText()
        XCTAssertTrue(t.isEmpty)
        XCTAssertEqual(t.allocation(currencyCode: "USD"), LoanAllocation())
        t.principal = "520"; t.interest = "130.00"
        XCTAssertEqual(t.allocation(currencyCode: "USD"), LoanAllocation(principalMinorUnits: 52_000, interestMinorUnits: 13_000))
        t.fees = "1e5"
        XCTAssertNil(t.allocation(currencyCode: "USD"), "A typo is never saved as zero.")
        t.fees = "12.345"
        XCTAssertNil(t.allocation(currencyCode: "USD"))
        let back = AllocationText(LoanAllocation(principalMinorUnits: 52_000, interestMinorUnits: 13_000), currencyCode: "USD")
        XCTAssertEqual(back.principal, "520.00")
        XCTAssertEqual(back.fees, "")
    }

    // MARK: - Investment trades

    private func trade(_ side: InvestmentTrade.Side, shares: Int64, price: Int64, fees: Int64 = 0, currency: String = "USD") -> InvestmentTrade {
        InvestmentTrade(side: side, ticker: "SYNTH", quantityMicros: shares * 1_000_000, priceMinorUnits: price, feesMinorUnits: fees,
                        currencyCode: currency)
    }

    func testPurchaseIntoANewHoldingFoldsFeesIntoCost() throws {
        let after = try InvestmentTradeMath.apply(trade(.buy, shares: 4, price: 2_500, fees: 100), to: nil, holdingCurrency: nil)
        XCTAssertEqual(after, HoldingPosition(shareMicros: 4_000_000, averageCostMinorUnits: 2_525))
        XCTAssertEqual(InvestmentTradeMath.cashValue(trade(.buy, shares: 4, price: 2_500, fees: 100)), 10_100)
    }

    func testPurchaseIntoAnExistingHoldingAveragesTheCost() throws {
        let before = HoldingPosition(shareMicros: 10_000_000, averageCostMinorUnits: 1_000)
        let after = try InvestmentTradeMath.apply(trade(.buy, shares: 10, price: 2_000), to: before, holdingCurrency: "USD")
        XCTAssertEqual(after, HoldingPosition(shareMicros: 20_000_000, averageCostMinorUnits: 1_500))
        let fractional = try InvestmentTradeMath.apply(
            InvestmentTrade(side: .buy, ticker: "SYNTH", quantityMicros: 333_333, priceMinorUnits: 3_000, currencyCode: "USD"),
            to: before, holdingCurrency: "USD")
        XCTAssertEqual(fractional.shareMicros, 10_333_333)
        XCTAssertEqual(fractional.averageCostMinorUnits, 1_065, "Decimal arithmetic, rounded to whole cents.")
    }

    func testSaleKeepsAverageCostAndCanEmptyTheHolding() throws {
        let before = HoldingPosition(shareMicros: 10_000_000, averageCostMinorUnits: 1_000)
        let after = try InvestmentTradeMath.apply(trade(.sell, shares: 4, price: 1_800, fees: 50), to: before, holdingCurrency: "USD")
        XCTAssertEqual(after, HoldingPosition(shareMicros: 6_000_000, averageCostMinorUnits: 1_000))
        XCTAssertEqual(InvestmentTradeMath.cashValue(trade(.sell, shares: 4, price: 1_800, fees: 50)), 7_150)
        let all = try InvestmentTradeMath.apply(trade(.sell, shares: 10, price: 1_800), to: before, holdingCurrency: "USD")
        XCTAssertEqual(all.shareMicros, 0)
    }

    func testTradesThatCantBeRecorded() {
        let before = HoldingPosition(shareMicros: 1_000_000, averageCostMinorUnits: 1_000)
        XCTAssertThrowsError(try InvestmentTradeMath.apply(trade(.sell, shares: 2, price: 1_000), to: before, holdingCurrency: "USD")) {
            XCTAssertEqual($0 as? InvestmentTradeError, .moreThanHeld)
        }
        XCTAssertThrowsError(try InvestmentTradeMath.apply(trade(.sell, shares: 1, price: 1_000), to: nil, holdingCurrency: nil)) {
            XCTAssertEqual($0 as? InvestmentTradeError, .holdingRequired)
        }
        XCTAssertThrowsError(try InvestmentTradeMath.apply(trade(.buy, shares: 1, price: 1_000, currency: "EUR"), to: before, holdingCurrency: "USD")) {
            XCTAssertEqual($0 as? InvestmentTradeError, .currencyMismatch)
        }
        XCTAssertThrowsError(try InvestmentTradeMath.apply(trade(.buy, shares: 0, price: 1_000), to: nil, holdingCurrency: nil)) {
            XCTAssertEqual($0 as? InvestmentTradeError, .invalidQuantity)
        }
        XCTAssertThrowsError(try InvestmentTradeMath.apply(trade(.buy, shares: 1, price: -1), to: nil, holdingCurrency: nil)) {
            XCTAssertEqual($0 as? InvestmentTradeError, .invalidPrice)
        }
        XCTAssertThrowsError(try InvestmentTradeMath.apply(trade(.buy, shares: 1, price: 1, fees: -1), to: nil, holdingCurrency: nil)) {
            XCTAssertEqual($0 as? InvestmentTradeError, .invalidFees)
        }
    }
}
