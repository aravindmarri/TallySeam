import SwiftData
import SwiftUI

enum LoanSetupRoute: Identifiable {
    case new(currencyCode: String)
    case edit(LoanRecord)

    var id: String {
        switch self {
        case .new: "new"
        case .edit(let l): l.id.uuidString
        }
    }
}

/// Adds or edits a loan. A new loan needs only a name and its current balance; everything else is optional and can
/// be left as "I don't know". Adding a loan writes the loan and its starting balance only: no transaction is created.
struct LoanSetupView: View {
    enum Step: Int, CaseIterable { case type, basics, interest, repayment, review }

    let route: LoanSetupRoute
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    @State private var step = Step.type
    @State private var detailed = false
    @State private var loaded = false
    @State private var message: String?

    @State private var kind = LoanKind.personal
    @State private var name = ""
    @State private var lender = ""
    @State private var currency = CurrencyMath.defaultCode
    @State private var balanceText = ""
    @State private var asOf = Date.now
    @State private var originalText = ""
    @State private var originalIsEstimate = false
    @State private var hasStart = false
    @State private var startDate = Date.now
    @State private var hasMaturity = false
    @State private var maturityDate = Date.now
    @State private var groupName = ""
    @State private var assetName = ""
    @State private var cardId: UUID?

    @State private var interestType = LoanInterestType.unknown
    @State private var rateText = ""
    @State private var accrual = LoanAccrualMethod.unknown
    @State private var hasPromo = false
    @State private var promoRateText = ""
    @State private var promoEnd = Date.now

    @State private var paymentText = ""
    @State private var paymentIsEstimate = false
    @State private var frequency = LoanPaymentFrequency.monthly
    @State private var hasNext = false
    @State private var nextDate = Date.now
    @State private var termText = ""
    @State private var methodId: UUID?
    @State private var status = LoanStatus.active
    @State private var hasGraceEnd = false
    @State private var graceEnd = Date.now
    @State private var notes = ""

    private var existing: LoanRecord? { if case .edit(let l) = route { l } else { nil } }
    private var isNew: Bool { existing == nil }

    var body: some View {
        NavigationStack {
            Group {
                if isNew {
                    switch step {
                    case .type: typeStep
                    case .basics: Form { basicsSections; messageSection }
                    case .interest: Form { interestSections; messageSection }
                    case .repayment: Form { repaymentSections; messageSection }
                    case .review: Form { reviewSections; messageSection }
                    }
                } else {
                    Form { basicsSections; interestSections; repaymentSections; notesSection; messageSection }
                }
            }
            .keepsTyping([name, lender, balanceText, originalText, groupName, assetName, rateText, promoRateText, paymentText, termText, notes])
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if isNew, step != .type {
                        Button("Back") { back() }
                    } else {
                        Button("Cancel") { dismiss() }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    if !isNew || step == .review {
                        Button("Save") { save() }
                    } else if step != .type {
                        Button("Next") { next() }
                    }
                }
            }
            .onAppear(perform: load)
        }
    }

    private var title: String {
        guard isNew else { return "Edit Loan" }
        switch step {
        case .type: return "Add a Loan"
        case .basics: return kind.title
        case .interest: return "Interest"
        case .repayment: return "Repayment"
        case .review: return "Review"
        }
    }

    // MARK: Type

    private var typeStep: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("What kind of loan or debt is it?").font(.title3.weight(.semibold))
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
                    ForEach(LoanKind.allCases) { k in
                        Button {
                            kind = k
                            if k == .interestFree { interestType = .interestFree }
                            step = .basics
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Image(systemName: k.symbol).font(.title2).foregroundStyle(Theme.brand)
                                Text(k.title).font(.subheadline.weight(.semibold)).foregroundStyle(.primary)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, minHeight: 76, alignment: .leading)
                            .card()
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("loanKind.\(k.rawValue)")
                    }
                }
                Text("Money lent to or borrowed from a person without a lender's statement fits better under Lent & Borrowed.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding()
        }
        .brandScreen()
    }

    // MARK: Basics

    @ViewBuilder
    private var basicsSections: some View {
        if isNew {
            Section {
                Picker("Setup", selection: $detailed) {
                    Text("Quick").tag(false)
                    Text("Detailed").tag(true)
                }
                .pickerStyle(.segmented)
            } footer: {
                Text(detailed ? "Add the rate, term and repayment details you know." : "Just the balance and, if you know it, the payment. You can add more later.")
            }
        }
        Section {
            TextField("Name, such as Car loan", text: $name).accessibilityIdentifier("loan.name")
            if !isNew {
                Picker("Type", selection: $kind) { ForEach(LoanKind.allCases) { Text($0.title).tag($0) } }
            }
            TextField("Lender or servicer (optional)", text: $lender)
            Picker("Currency", selection: $currency) {
                ForEach(CurrencyMath.choices(including: currency), id: \.self) { Text($0).tag($0) }
            }
            .disabled(!isNew)
        } header: {
            Text("Loan")
        }
        if isNew {
            Section {
                TextField("Current balance", text: $balanceText).keyboardType(.decimalPad).monospacedDigit()
                    .accessibilityIdentifier("loan.balance")
                DatePicker("As of", selection: $asOf, in: ...Date.now, displayedComponents: .date)
            } header: {
                Text("What You Owe Now")
            } footer: {
                Text("The principal on your latest statement, and that statement's date. Adding a loan you already have doesn't create income or a deposit.")
            }
        }
        if !isNew || detailed {
            Section {
                TextField("Original amount (optional)", text: $originalText).keyboardType(.decimalPad).monospacedDigit()
                if !originalText.isEmpty { Toggle("This is an estimate", isOn: $originalIsEstimate) }
                Toggle("Start date", isOn: $hasStart)
                if hasStart { DatePicker("Started", selection: $startDate, in: ...Date.now, displayedComponents: .date) }
                Toggle("Maturity date", isOn: $hasMaturity)
                if hasMaturity { DatePicker("Ends", selection: $maturityDate, displayedComponents: .date) }
            } header: {
                Text("Optional Details")
            }
            Section {
                if kind.isEducation {
                    TextField("Portfolio or servicer group (optional)", text: $groupName)
                }
                if let label = kind.assetLabel {
                    TextField("\(label) name (optional)", text: $assetName)
                }
                if kind == .creditCard {
                    Picker("Card", selection: $cardId) {
                        Text("Not linked").tag(UUID?.none)
                        ForEach(methods.filter { $0.type == .creditCard }) { Text($0.name).tag(UUID?.some($0.id)) }
                    }
                }
            } footer: {
                if kind.assetLabel != nil {
                    Text("A label only. The loan and what it paid for are separate, and TallySeam keeps no value for it.")
                } else if kind == .creditCard {
                    Text("Linking the card makes sure its debt is tracked once.")
                } else if kind.isEducation {
                    Text("Loans with the same group name are shown together.")
                }
            }
        }
        if isNew && !detailed {
            Section {
                TextField("Regular payment (optional)", text: $paymentText).keyboardType(.decimalPad).monospacedDigit()
                Picker("How often", selection: $frequency) { ForEach(LoanPaymentFrequency.allCases) { Text($0.title).tag($0) } }
            } header: {
                Text("Payment")
            }
        }
    }

    // MARK: Interest

    @ViewBuilder
    private var interestSections: some View {
        Section {
            Picker("Interest", selection: $interestType) { ForEach(LoanInterestType.allCases) { Text($0.title).tag($0) } }
            if interestType == .fixed || interestType == .variable {
                TextField("Yearly rate, such as 6.5", text: $rateText).keyboardType(.decimalPad).monospacedDigit()
                Picker("Interest builds up", selection: $accrual) { ForEach(LoanAccrualMethod.allCases) { Text($0.title).tag($0) } }
            }
        } header: {
            Text("Interest")
        } footer: {
            switch interestType {
            case .unknown: Text("That's fine. Without a rate there's no repayment estimate; you enter each payment's breakdown from your statement.")
            case .variable: Text("Record each change under Rate Changes on the loan. Estimates assume the latest rate stays.")
            case .interestFree: Text("Every payment reduces what you owe.")
            case .fixed: Text("Up to three decimals.")
            }
        }
        if interestType == .fixed || interestType == .variable {
            Section {
                Toggle("Promotional rate", isOn: $hasPromo)
                if hasPromo {
                    TextField("Promotional yearly rate", text: $promoRateText).keyboardType(.decimalPad).monospacedDigit()
                    DatePicker("Ends", selection: $promoEnd, displayedComponents: .date)
                }
            }
        }
    }

    // MARK: Repayment

    @ViewBuilder
    private var repaymentSections: some View {
        Section {
            TextField("Regular payment (optional)", text: $paymentText).keyboardType(.decimalPad).monospacedDigit()
            if !paymentText.isEmpty { Toggle("This is an estimate", isOn: $paymentIsEstimate) }
            Picker("How often", selection: $frequency) { ForEach(LoanPaymentFrequency.allCases) { Text($0.title).tag($0) } }
            Toggle("Next payment date", isOn: $hasNext)
            if hasNext { DatePicker("Next payment", selection: $nextDate, displayedComponents: .date) }
            TextField("Term in months (optional)", text: $termText).keyboardType(.numberPad).monospacedDigit()
            Picker("Usually paid from", selection: $methodId) {
                Text("Not set").tag(UUID?.none)
                ForEach(methods.filter { $0.isActive && $0.type != .creditCard }) { Text($0.name).tag(UUID?.some($0.id)) }
            }
        } header: {
            Text("Repayment")
        }
        Section {
            Picker("Status", selection: $status) {
                ForEach(LoanStatus.allCases.filter { isNew ? $0.isOpen : true }) { Text($0.title).tag($0) }
            }
            if status == .inGrace || status == .deferment || status == .forbearance {
                Toggle("End date", isOn: $hasGraceEnd)
                if hasGraceEnd { DatePicker("Ends", selection: $graceEnd, displayedComponents: .date) }
            }
        } footer: {
            if status.paymentsPaused {
                Text("While payments are paused there's no schedule or reminder. Interest may still build up: record it under Balance Changes when your statement shows it.")
            }
        }
    }

    private var notesSection: some View {
        Section("Notes") {
            TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
        }
    }

    // MARK: Review

    @ViewBuilder
    private var reviewSections: some View {
        Section {
            reviewRow("Name", name.trimmingCharacters(in: .whitespaces), tag: nil)
            reviewRow("Type", kind.title, tag: nil)
            if !lender.isEmpty { reviewRow("Lender", lender, tag: nil) }
            reviewRow("Balance", (CurrencyMath.parseTyped(balanceText, currencyCode: currency) ?? 0).loanMoney(currency) + " as of " + LoanText.day(asOf),
                      tag: "Confirmed")
            if let original = CurrencyMath.parseTyped(originalText, currencyCode: currency) {
                reviewRow("Original amount", original.loanMoney(currency), tag: originalIsEstimate ? "Estimate" : "Confirmed")
            } else {
                reviewRow("Original amount", "Not provided", tag: "Optional")
            }
            switch interestType {
            case .fixed, .variable:
                reviewRow("Rate", LoanRate.parse(rateText).map { LoanRate.format($0) + " " + interestType.title.lowercased() } ?? "Not provided", tag: "Confirmed")
            case .interestFree: reviewRow("Rate", "Interest-free", tag: "Confirmed")
            case .unknown: reviewRow("Rate", "Not known", tag: "Optional")
            }
            if let payment = CurrencyMath.parseTyped(paymentText, currencyCode: currency) {
                reviewRow("Payment", "\(payment.loanMoney(currency)) \(frequency.title.lowercased())", tag: paymentIsEstimate ? "Estimate" : "Confirmed")
            } else {
                reviewRow("Payment", "Not provided", tag: "Optional")
            }
        } footer: {
            Text("Saving adds the loan and its starting balance. No transaction, income or deposit is created.")
        }
        notesSection
    }

    private func reviewRow(_ title: String, _ value: String, tag: String?) -> some View {
        LabeledContent {
            VStack(alignment: .trailing, spacing: 2) {
                Text(value).multilineTextAlignment(.trailing)
                if let tag { Text(tag).font(.caption2.weight(.semibold)).foregroundStyle(tag == "Estimate" ? Theme.warning : .secondary) }
            }
        } label: { Text(title) }
    }

    @ViewBuilder
    private var messageSection: some View {
        if let message {
            Section { Label(message, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning) }
        }
    }

    // MARK: Steps

    private func next() {
        message = nil
        switch step {
        case .type: step = .basics
        case .basics:
            guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { message = LiabilityError.missingName.errorDescription; return }
            guard CurrencyMath.parseTyped(balanceText, currencyCode: currency) != nil else {
                message = "Enter the current balance. Use 0 if nothing is owed yet."
                return
            }
            step = detailed ? .interest : .review
        case .interest:
            if interestType == .fixed || interestType == .variable {
                guard LoanRate.parse(rateText) != nil else { message = LiabilityError.invalidRate.errorDescription; return }
            }
            step = .repayment
        case .repayment: step = .review
        case .review: break
        }
    }

    private func back() {
        message = nil
        switch step {
        case .type: break
        case .basics: step = .type
        case .interest: step = .basics
        case .repayment: step = .interest
        case .review: step = detailed ? .repayment : .basics
        }
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        guard let l = existing else {
            if case .new(let code) = route { currency = code }
            return
        }
        detailed = true
        kind = l.kind; name = l.name; lender = l.lender; currency = l.currencyCode
        originalText = l.originalPrincipalMinorUnits.map { TransactionDraft.editableAmount($0, currencyCode: l.currencyCode) } ?? ""
        originalIsEstimate = l.originalPrincipalIsEstimate
        hasStart = l.startDate != nil; startDate = l.startDate ?? .now
        hasMaturity = l.maturityDate != nil; maturityDate = l.maturityDate ?? .now
        groupName = l.groupName ?? ""; assetName = l.assetName ?? ""; cardId = l.cardPaymentMethodId
        interestType = l.interestType
        rateText = l.rateMilliPercent.map { LoanRate.format($0).replacingOccurrences(of: "%", with: "") } ?? ""
        accrual = l.accrual
        hasPromo = l.promoRateMilliPercent != nil && l.promoEndDate != nil
        promoRateText = l.promoRateMilliPercent.map { LoanRate.format($0).replacingOccurrences(of: "%", with: "") } ?? ""
        promoEnd = l.promoEndDate ?? .now
        paymentText = l.paymentMinorUnits.map { TransactionDraft.editableAmount($0, currencyCode: l.currencyCode) } ?? ""
        paymentIsEstimate = l.paymentIsEstimate
        frequency = l.frequency
        hasNext = l.nextPaymentDate != nil; nextDate = l.nextPaymentDate ?? .now
        termText = l.termMonths.map(String.init) ?? ""
        methodId = l.paymentMethodId
        status = l.status
        hasGraceEnd = l.graceEndDate != nil; graceEnd = l.graceEndDate ?? .now
        notes = l.notes
    }

    private func save() {
        message = nil
        var l = existing ?? LoanRecord(name: "", kind: kind, currencyCode: currency, createdAt: .now)
        l.name = name; l.kind = kind; l.lender = lender; l.currencyCode = currency
        if originalText.trimmingCharacters(in: .whitespaces).isEmpty {
            l.originalPrincipalMinorUnits = nil
            l.originalPrincipalIsEstimate = false
        } else {
            guard let v = CurrencyMath.parseTyped(originalText, currencyCode: currency), v > 0 else { message = "Check the original amount."; return }
            l.originalPrincipalMinorUnits = v
            l.originalPrincipalIsEstimate = originalIsEstimate
        }
        l.startDate = hasStart ? startDate : nil
        l.maturityDate = hasMaturity ? maturityDate : nil
        l.groupName = groupName; l.assetName = assetName; l.cardPaymentMethodId = kind == .creditCard ? cardId : nil
        l.interestType = interestType
        if interestType == .fixed || interestType == .variable {
            guard let r = LoanRate.parse(rateText) else { message = LiabilityError.invalidRate.errorDescription; return }
            l.rateMilliPercent = r
            l.accrual = accrual
            if hasPromo {
                guard let p = LoanRate.parse(promoRateText) else { message = "Check the promotional rate."; return }
                l.promoRateMilliPercent = p
                l.promoEndDate = promoEnd
            } else {
                l.promoRateMilliPercent = nil
                l.promoEndDate = nil
            }
        } else {
            l.rateMilliPercent = nil; l.accrual = .unknown; l.promoRateMilliPercent = nil; l.promoEndDate = nil
        }
        if paymentText.trimmingCharacters(in: .whitespaces).isEmpty {
            l.paymentMinorUnits = nil
            l.paymentIsEstimate = false
        } else {
            guard let v = CurrencyMath.parseTyped(paymentText, currencyCode: currency), v > 0 else { message = "Check the regular payment."; return }
            l.paymentMinorUnits = v
            l.paymentIsEstimate = paymentIsEstimate
        }
        l.frequency = frequency
        l.nextPaymentDate = hasNext ? nextDate : nil
        if termText.trimmingCharacters(in: .whitespaces).isEmpty {
            l.termMonths = nil
        } else {
            guard let t = Int(termText.trimmingCharacters(in: .whitespaces)) else { message = LiabilityError.invalidTerm.errorDescription; return }
            l.termMonths = t
        }
        l.paymentMethodId = methodId
        l.status = status
        l.graceEndDate = status.paymentsPaused && hasGraceEnd ? graceEnd : nil
        l.notes = notes
        do {
            if isNew {
                guard let balance = CurrencyMath.parseTyped(balanceText, currencyCode: currency) else {
                    message = "Enter the current balance. Use 0 if nothing is owed yet."
                    return
                }
                try app.liabilities.createLoan(l, balanceMinorUnits: balance, asOf: asOf, now: .now)
            } else {
                l.closedAt = status.isOpen ? nil : (l.closedAt ?? .now)
                try app.liabilities.updateLoan(l, now: .now)
            }
            dismiss()
        } catch {
            message = error.localizedDescription
        }
    }
}
