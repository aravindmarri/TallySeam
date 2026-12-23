import Foundation

// "Add an Entry" for Siri, Shortcuts and the Action button. The action only takes down what the user said or chose and asks
// TallySeam to open its Tally Voice review with it. Nothing is read from the user's records, answered, or saved by the
// action: recording, or saving to the Financial Inbox, is always the user's own choice in the review.

/// What an action asked TallySeam to review. Held in memory only, for at most five minutes (`AppShortcutRouter`).
enum SiriEntryRequest: Hashable, Sendable {
    /// One sentence, read by the same fixed rules as Tally Voice.
    case sentence(String)
    /// Values another Shortcuts step already has, so no sentence is needed.
    case details(SiriEntryDetails)
}

/// The values of the "Prepare an Entry" action.
struct SiriEntryDetails: Hashable, Sendable {
    enum Kind: String, CaseIterable, Sendable {
        case expense, income, refund, familySupport

        var event: CaptureEventKind {
            switch self {
            case .expense: .expense
            case .income: .income
            case .refund: .refund
            case .familySupport: .familySupport
            }
        }

        var title: String {
            switch self {
            case .expense: "Expense"
            case .income: "Income"
            case .refund: "Refund"
            case .familySupport: "Family Support"
            }
        }
    }

    var kind = Kind.expense
    var amount: Decimal?
    var currencyCode: String?
    /// The merchant, person or description.
    var name: String?
    var date: Date?
}

/// What the action does with the words it was given. Pure: it looks only at those words.
enum SiriEntryStep: Equatable, Sendable {
    case askForEntry
    /// Asked once, and only when no amount was said.
    case askForAmount
    /// The words ask about money or tell TallySeam to do something. No records are read and nothing is answered.
    case notAnEntry
    case review(SiriEntryRequest)

    static func next(entry: String, amount: String?) -> SiriEntryStep {
        let words = clean(entry)
        guard !words.isEmpty else { return .askForEntry }
        let reading = VoiceTransactionParser.parse(words, context: VoiceParseContext(defaultCurrency: CurrencyMath.defaultCode, now: .now, calendar: .current))
        if reading.isQuestion || (reading.ignoredInstruction && reading.candidates.isEmpty) { return .notAnEntry }
        if VoiceTransactionParser.mentionsAmount(words) { return .review(.sentence(words)) }
        guard let amount else { return .askForAmount }
        // An answer with no number in it isn't asked for again: the review has a place for the amount.
        let answer = clean(amount)
        guard VoiceTransactionParser.mentionsAmount(answer) else { return .review(.sentence(words)) }
        let start = words.trimmingCharacters(in: CharacterSet(charactersIn: " .,;!?"))
        return .review(.sentence(clean("\(start), \(answer)")))
    }

    /// One line, no control characters, and no longer than Tally Voice reads.
    static func clean(_ text: String) -> String {
        DescriptionPrompt.sanitize(text, maxLength: VoiceText.maximumCharacters)
    }
}

extension SiriEntryDetails {
    static let maximumNameLength = 100

    /// The values in one line, shown at the top of the review.
    func summary(calendar: Calendar) -> String {
        var parts = [kind.title]
        if let amount { parts.append([NSDecimalNumber(decimal: amount).stringValue, currencyCode].compactMap { $0 }.joined(separator: " ")) }
        if let name = cleanName { parts.append(name) }
        if let date { parts.append(VoiceDates.label(date, calendar: calendar)) }
        return parts.joined(separator: ", ")
    }

    var cleanName: String? {
        guard let name else { return nil }
        let clean = DescriptionPrompt.sanitize(name, maxLength: Self.maximumNameLength)
        return clean.isEmpty ? nil : clean
    }

    /// The same proposal a sentence gives, with the same checks: an amount that isn't exact in its currency, a negative one
    /// or an unread currency is left for the user, and a day after today isn't taken as done.
    func candidate(context: VoiceParseContext) -> VoiceCandidate {
        let calendar = context.calendar
        let chosen = ["From your shortcut"]
        let code = currencyCode?.uppercased()
        let isRead = code.map { ScreenshotCurrencies.supported.contains($0) } ?? true
        let currency: CaptureField<String>
        if let code, isRead {
            currency = .detected(code, reasons: chosen)
        } else if let code {
            currency = .notFound("Your shortcut gave \(DescriptionPrompt.sanitize(code, maxLength: 8)), which isn't read here. Choose the currency.")
        } else {
            currency = .confirm(context.defaultCurrency, reasons: ["Your shortcut gave no currency, so your default (\(context.defaultCurrency)) is suggested. Confirm or change it."])
        }
        var spoken: [VoiceSpokenAmount] = []
        if let amount {
            let text = NSDecimalNumber(decimal: amount).stringValue
            let digits = text.split(separator: ".", maxSplits: 1).dropFirst().first?.count ?? 0
            spoken = [VoiceSpokenAmount(value: abs(amount), fractionDigits: digits, spoken: text, unsupportedCurrency: isRead ? nil : code, isNegative: amount < 0)]
        }
        let amountField: CaptureField<CaptureAmountChoice> = spoken.isEmpty ? .notFound("Your shortcut gave no amount. Enter it.")
            : VoiceTransactionParser.amountField(spoken, currency: currency.value ?? context.defaultCurrency)

        var status: CaptureField<CapturePaymentStatus> = .detected(.completed, reasons: ["This action is for money already spent or received"])
        let day: CaptureField<Date>
        if let date {
            let isToday = calendar.isDate(date, inSameDayAs: context.now)
            let isFuture = !isToday && date > context.now
            day = isFuture ? .confirm(date, reasons: chosen + ["It's after today. Check the day."]) : .detected(isToday ? context.now : date, reasons: chosen)
            if isFuture { status = .confirm(.completed, reasons: ["The day is after today. Confirm it already happened."]) }
        } else {
            day = .confirm(context.now, reasons: ["Your shortcut gave no day, so today is suggested. Confirm or change it."])
        }
        let name = cleanName
        let extraction = CaptureExtraction(
            amount: amountField, amountCandidates: [], components: [], currency: currency, date: day, time: .notFound("No time was given."),
            status: status, event: .detected(kind.event, reasons: chosen), direction: kind == .expense || kind == .familySupport ? .moneyOut : .moneyIn,
            counterparty: name.map { .detected($0, reasons: chosen) } ?? .notFound("No name was given."),
            counterpartyRole: name == nil ? nil : (kind == .income ? .sender : .merchant), accountLastFour: [],
            paymentMethodHint: .notFound("No payment method was given."), reference: nil, formats: [], rows: [], notices: [], lineCount: 0,
            source: context.source, spokenAmounts: spoken)
        return VoiceCandidate(position: 1, extraction: extraction, spokenText: summary(calendar: calendar), itemDescription: nil,
                              categoryHint: VoiceTransactionParser.categoryHint(description: nil, name: name, event: kind.event, text: ""),
                              accounts: VoiceAccountPhrases())
    }
}

/// The Tally Voice review opened by an action. Presented by `RootTabView` inside the app lock.
struct SiriEntryRoute: Identifiable, Equatable {
    let id = UUID()
    /// nil opens Tally Voice to speak or type.
    var request: SiriEntryRequest?
}
