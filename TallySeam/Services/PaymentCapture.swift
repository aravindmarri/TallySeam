import Foundation

// Momentum Phase 10: Tally Tap. "Tap. Capture. Review." A Shortcuts automation the user builds themselves (for
// example Apple's Wallet "Transaction" trigger) runs the "Capture Payment to TallySeam" action. That action
// prepares an editable, unconfirmed draft and nothing else: it never records a transaction, never reads the
// user's data, and never answers with a merchant, an amount or an account.
//
// The work is split into layers so later phases (Siri, widgets, App Shortcuts) can reuse each one:
//   1. `PaymentCaptureInput`: the input contract, optional text only, untrusted.
//   2. `PaymentCaptureValidator`: pure validation into `ValidatedPaymentCapture` (no store, no account list).
//   3. `PaymentCaptureCenter`: an in-memory queue the action adds to; nothing is written there.
//   4. `PaymentCaptureResolver`: currency, minor units, payment method and category suggestions, inside the app lock.
//   5. Persistence as a schema 10.0.0 `InboxDraft` with source `shortcutsPayment`, read back before success is shown.
//   6. `TallyTapReview`: the user's review; only a confirmed payment is recorded.
// No network, no bank connection, no FinanceKit or PassKit, no logging of what was sent.

// MARK: Input contract

/// What a Shortcuts automation may send. Every field is optional text exactly as the automation passes it, and
/// nothing in it is trusted. There is deliberately no field for a card number, security code, password,
/// one-time code, token, note or status: anything like that is never asked for, read or kept.
struct PaymentCaptureInput: Equatable, Sendable {
    /// The amount as text ("5.49", "$5.49", "5,49 €"). Read into integer minor units only once the currency is settled.
    var amountText: String?
    var merchant: String?
    /// The card or pass name the automation reports ("Synthetic Visa"). Used only to suggest a payment method.
    var cardLabel: String?
    /// An ISO 4217 code ("USD"), if the user typed one into the action.
    var currencyCode: String?
    /// A unique id for the payment, if a future source provides one. Apple documents none for the Wallet
    /// transaction trigger, so the Shortcuts action doesn't offer it; without one, nothing is treated as a repeat.
    var eventId: String?
    /// The payment's day, if a source provides one. The Shortcuts action doesn't: the capture time is suggested.
    var transactionDate: Date?

    init(amountText: String? = nil, merchant: String? = nil, cardLabel: String? = nil, currencyCode: String? = nil,
         eventId: String? = nil, transactionDate: Date? = nil) {
        self.amountText = amountText; self.merchant = merchant; self.cardLabel = cardLabel
        self.currencyCode = currencyCode; self.eventId = eventId; self.transactionDate = transactionDate
    }
}

/// Bounds for untrusted input.
enum PaymentCaptureLimits {
    /// A field longer than this (before cleaning) makes the whole capture malformed.
    static let rawFieldLength = 1_000
    static let amountTextLength = 32
    /// Letters allowed in the amount text: a currency code or "Rs"/"KD", never words.
    static let amountLetters = 3
    static let merchantLength = 100
    static let cardLabelLength = 60
    /// A card name with this many digits may hold a card number, so it is dropped and never kept.
    static let cardLabelDigits = 8
    /// Runs of this many digits (spaces or dashes between them allowed) are removed from a merchant name.
    static let merchantDigitRun = 9
    static let eventIdLength = 64
    /// A sent payment day further back than this, or later than tomorrow, is ignored.
    static let pastDays = 31
    static let futureDays = 1
    /// Captures waiting in memory for TallySeam to be unlocked.
    static let queue = 20
    /// Event ids remembered in memory, and for how long.
    static let rememberedEventIds = 200
    static let eventIdMemory: TimeInterval = 24 * 60 * 60
}

/// Something the validator changed or left out, as a plain fact for the review. Memory only.
enum PaymentCaptureNotice: String, CaseIterable, Equatable, Sendable {
    case amountMissing, amountUnreadable, cardLabelDropped, merchantDigitsRemoved, merchantTooLong, hiddenCharactersRemoved
    case dateIgnored, eventIdIgnored

    var message: String {
        switch self {
        case .amountMissing: "Your automation didn't send an amount. Enter it."
        case .amountUnreadable: "The amount your automation sent couldn't be read exactly, so it was left empty. Enter it."
        case .cardLabelDropped: "The card name was left out because it looked like it could contain a card number or was too long."
        case .merchantDigitsRemoved: "A long number was removed from the merchant name. Card and account numbers are never kept."
        case .merchantTooLong: "The merchant name was too long, so it was left out."
        case .hiddenCharactersRemoved: "Hidden or control characters were removed from the text."
        case .dateIgnored: "The date sent was too far from when the capture ran, so the capture time is suggested instead."
        case .eventIdIgnored: "The payment reference sent wasn't usable, so it wasn't used to spot repeats."
        }
    }
}

/// Why a capture was refused. The action answers only with a generic sentence; none of these reach the automation.
enum PaymentCaptureRejection: String, Error, CaseIterable, Equatable, Sendable {
    /// No readable amount and no merchant name.
    case nothingUsable
    /// A field far beyond any real value (possibly not meant for TallySeam).
    case malformed
    /// A currency TallySeam doesn't handle for captures, or not a currency code at all.
    case unsupportedCurrency
    /// The currency code and the amount's own currency disagree. Never guessed.
    case conflictingCurrency
}

/// An accepted capture: cleaned values only. Amounts stay as the printed number until the currency is settled.
struct ValidatedPaymentCapture: Equatable, Sendable, Identifiable {
    var id: UUID
    /// When the action ran. Kept apart from the payment's day.
    var capturedAt: Date
    var transactionDate: Date?
    var amount: ScreenshotNumber?
    /// The amount came with a minus sign or in parentheses (a refund or reversal, perhaps). Never guessed further.
    var isNegative: Bool
    /// The currency printed with the amount ("$" is several currencies).
    var marker: ScreenshotCurrencyMarker?
    var explicitCurrency: String?
    var merchant: String
    var cardLabel: String?
    var eventId: String?
    var notices: [PaymentCaptureNotice]
}

// MARK: Validation

/// Text cleaning for untrusted fields: control and invisible formatting characters (including the ones that
/// reverse text direction) are removed, line breaks and tabs become spaces, and runs of spaces collapse.
enum PaymentCaptureText {
    static func clean(_ raw: String) -> (text: String, removedHidden: Bool) {
        var removed = false
        var out = ""
        out.reserveCapacity(raw.count)
        for scalar in raw.unicodeScalars {
            switch scalar.properties.generalCategory {
            case .control:
                if scalar == "\n" || scalar == "\r" || scalar == "\t" { out.unicodeScalars.append(" ") } else { removed = true }
            case .format, .lineSeparator, .paragraphSeparator, .privateUse, .surrogate, .unassigned:
                removed = true
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        let collapsed = out.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        return (collapsed, removed)
    }

    /// Digits in `text`, counted across the whole string.
    static func digitCount(_ text: String) -> Int { text.unicodeScalars.filter { CharacterSet.decimalDigits.contains($0) }.count }

    private static let longDigitRun = try! NSRegularExpression(
        pattern: "\\d(?:[\\s\\-]?\\d){\(PaymentCaptureLimits.merchantDigitRun - 1),}")

    /// Removes runs of nine or more digits (a card, account or phone number), with spaces or dashes between them.
    static func removingLongNumbers(_ text: String) -> (text: String, removed: Bool) {
        let ns = text as NSString
        let matches = longDigitRun.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return (text, false) }
        let m = NSMutableString(string: text)
        for match in matches.reversed() { m.replaceCharacters(in: match.range, with: " ") }
        return ((m as String).split(whereSeparator: { $0.isWhitespace }).joined(separator: " "), true)
    }
}

/// The currencies captures accept: the ones the app's amount reading handles. Others are refused, never guessed.
enum PaymentCaptureCurrencies {
    static let supported: Set<String> = ScreenshotCurrencies.supported.union(CurrencyMath.supportedCodes)
    /// The supported currencies a printed marker can mean.
    static func family(_ marker: ScreenshotCurrencyMarker) -> [String] {
        switch marker {
        case .code(let c): supported.contains(c) ? [c] : []
        case .dollarSign: ["USD", "CAD", "AUD"]
        case .yenSign: ["JPY"]
        }
    }
}

enum PaymentCaptureValidator {
    private static let amountSymbols: Set<Character> = ["$", "€", "£", "₹", "¥", "￥", "円", ".", ",", "-", "\u{2212}", "\u{2013}", "+", "(", ")", " "]

    static func validate(_ input: PaymentCaptureInput, now: Date, id: UUID = UUID(), calendar: Calendar = .current)
        -> Result<ValidatedPaymentCapture, PaymentCaptureRejection> {
        let fields = [input.amountText, input.merchant, input.cardLabel, input.currencyCode, input.eventId]
        if fields.contains(where: { ($0?.count ?? 0) > PaymentCaptureLimits.rawFieldLength }) { return .failure(.malformed) }
        var notices: [PaymentCaptureNotice] = []
        var hidden = false
        func cleaned(_ s: String?) -> String {
            guard let s else { return "" }
            let c = PaymentCaptureText.clean(s)
            if c.removedHidden { hidden = true }
            return c.text
        }

        // Currency code
        var explicitCurrency: String?
        let currencyText = cleaned(input.currencyCode).uppercased()
        if !currencyText.isEmpty {
            guard currencyText.count == 3, currencyText.allSatisfy({ $0.isASCII && $0.isLetter }),
                  PaymentCaptureCurrencies.supported.contains(currencyText) else { return .failure(.unsupportedCurrency) }
            explicitCurrency = currencyText
        }

        // Amount
        var amount: ScreenshotNumber?
        var isNegative = false
        var marker: ScreenshotCurrencyMarker?
        let amountText = cleaned(input.amountText)
        if amountText.isEmpty {
            notices.append(.amountMissing)
        } else if let token = readAmount(amountText), isPlausible(token.number) {
            amount = token.number
            isNegative = token.sign == .negative
            marker = token.marker
        } else {
            notices.append(.amountUnreadable)
        }
        if let marker {
            let family = PaymentCaptureCurrencies.family(marker)
            if family.isEmpty { return .failure(.unsupportedCurrency) }
            if let explicitCurrency, !family.contains(explicitCurrency) { return .failure(.conflictingCurrency) }
        }

        // Merchant: long numbers removed, too long left out.
        var merchant = cleaned(input.merchant)
        let stripped = PaymentCaptureText.removingLongNumbers(merchant)
        if stripped.removed { notices.append(.merchantDigitsRemoved) }
        merchant = stripped.text
        if merchant.count > PaymentCaptureLimits.merchantLength {
            merchant = ""
            notices.append(.merchantTooLong)
        }

        // Card or pass name: only a short name, never anything that could be a card number.
        var cardLabel: String? = cleaned(input.cardLabel)
        if let label = cardLabel, label.isEmpty {
            cardLabel = nil
        } else if let label = cardLabel,
                  label.count > PaymentCaptureLimits.cardLabelLength || PaymentCaptureText.digitCount(label) >= PaymentCaptureLimits.cardLabelDigits {
            cardLabel = nil
            notices.append(.cardLabelDropped)
        }

        // Event id: used only to spot the same event twice, in memory.
        var eventId: String? = cleaned(input.eventId)
        if let e = eventId, e.isEmpty {
            eventId = nil
        } else if let e = eventId, e.count > PaymentCaptureLimits.eventIdLength
                    || !e.unicodeScalars.allSatisfy({ $0.isASCII && (CharacterSet.alphanumerics.contains($0) || "-_.:".unicodeScalars.contains($0)) }) {
            eventId = nil
            notices.append(.eventIdIgnored)
        }

        // Payment day
        var transactionDate = input.transactionDate
        if let date = transactionDate {
            let earliest = calendar.date(byAdding: .day, value: -PaymentCaptureLimits.pastDays, to: now) ?? now
            let latest = calendar.date(byAdding: .day, value: PaymentCaptureLimits.futureDays, to: now) ?? now
            if date < earliest || date > latest {
                transactionDate = nil
                notices.append(.dateIgnored)
            }
        }

        if hidden { notices.append(.hiddenCharactersRemoved) }
        guard amount != nil || !merchant.isEmpty else { return .failure(.nothingUsable) }
        return .success(ValidatedPaymentCapture(id: id, capturedAt: now, transactionDate: transactionDate, amount: amount, isNegative: isNegative,
                                                marker: marker, explicitCurrency: explicitCurrency, merchant: merchant, cardLabel: cardLabel,
                                                eventId: eventId, notices: notices))
    }

    /// Above zero and, read with no decimals at all (the loosest reading), within the app's amount limit.
    static func isPlausible(_ number: ScreenshotNumber) -> Bool {
        number.readings.contains { r in r.value > 0 && CurrencyMath.minorUnits(from: r.value, currencyCode: "JPY") != nil }
    }

    /// Exactly one amount, written only with digits, separators, a sign, parentheses, a currency symbol and at
    /// most three letters (a currency code). Two numbers, words or anything else means it isn't read.
    static func readAmount(_ text: String) -> ScreenshotMoneyToken? {
        guard text.count <= PaymentCaptureLimits.amountTextLength, let text = NumberText.western(text, fractionDigits: 3) else { return nil }
        var letters = 0
        for c in text {
            if c.isASCII && c.isNumber { continue }
            if c.isASCII && c.isLetter { letters += 1; continue }
            if c == "\u{00A0}" || c == "\u{202F}" || amountSymbols.contains(c) { continue }
            return nil
        }
        guard letters <= PaymentCaptureLimits.amountLetters else { return nil }
        let tokens = ScreenshotMoneyScanner.tokens(in: text)
        guard tokens.count == 1, let token = tokens.first else { return nil }
        return token
    }
}

// MARK: Reading the amount and currency (inside the app)

enum PaymentCaptureReading {
    static let amountReason = "Sent by your payment automation. The final amount can differ, for example after a tip or a hold."

    /// The amount evidence for `currency`. One exact value is offered for confirmation; anything else waits
    /// for the user. Nothing is rounded: a value with more decimals than the currency has isn't an amount.
    static func amountField(_ number: ScreenshotNumber?, currency code: String) -> CaptureField<CaptureAmountChoice> {
        guard let number else { return .notFound("No amount was captured. Enter it.") }
        let quoted = "\u{201C}\(number.printed)\u{201D}"
        let read = number.minorUnits(currencyCode: code)
        let choices = read.values.map { CaptureAmountChoice(minorUnits: $0, label: "Captured \(quoted)", printed: number.printed) }
        if choices.count == 1, !read.unusual, let only = choices.first {
            return .confirm(only, reasons: [amountReason])
        }
        if choices.isEmpty {
            return CaptureField(value: nil, state: .needsConfirmation,
                                reasons: ["\(quoted) isn't an exact amount in \(code). Enter the amount."])
        }
        if read.unusual {
            // "5.499" in dollars: a dot as a thousands separator is unusual there, and an automation sends computed
            // amounts, so no reading is offered at all.
            return CaptureField(value: nil, state: .needsConfirmation,
                                reasons: ["\(quoted) can be read more than one way in \(code). Enter the amount."])
        }
        return CaptureField(value: nil, state: .multiplePossibleValues, options: choices,
                            reasons: ["\(quoted) can be read more than one way in \(code). Choose the amount or enter it."])
    }

    /// The minor units to store with a new draft: only one clear value, otherwise none (the user enters it).
    static func minorUnits(_ number: ScreenshotNumber?, currency code: String) -> Int64? {
        amountField(number, currency: code).value?.minorUnits
    }

    /// The currency to suggest, and why. Always a suggestion: the user confirms it before anything is recorded.
    static func currency(for capture: ValidatedPaymentCapture, defaultCurrency: String) -> (code: String, reason: String) {
        if let explicit = capture.explicitCurrency {
            return (explicit, "Your automation sent \u{201C}\(explicit)\u{201D}.")
        }
        if let marker = capture.marker {
            let family = PaymentCaptureCurrencies.family(marker)
            if family.count == 1, let only = family.first {
                if marker == .yenSign {
                    return (only, "The amount came with \u{201C}¥\u{201D}, which yen and yuan both use. \(only) is suggested.")
                }
                return (only, "The amount came with \u{201C}\(marker.printed)\u{201D}.")
            }
            let pick = family.contains(defaultCurrency) ? defaultCurrency : (family.first ?? defaultCurrency)
            let why = pick == defaultCurrency ? "\(pick) (your default)" : pick
            return (pick, "The amount came with \u{201C}\(marker.printed)\u{201D}, which more than one currency uses. \(why) is suggested.")
        }
        return (defaultCurrency, "No currency was sent, so your default (\(defaultCurrency)) is suggested.")
    }
}

// MARK: What the action answers

/// The only answers the Shortcuts action gives. None names a merchant, an amount or an account, and none says a
/// payment was captured before it was saved. `captured` is shown inside TallySeam once the draft is read back.
enum PaymentCaptureResponse: String, CaseIterable, Equatable, Sendable {
    case queued, captured, needsMoreInformation, disabled, notSaved, alreadyReceived

    var message: String {
        switch self {
        case .queued, .alreadyReceived: "Open TallySeam to review."
        case .captured: "Payment draft captured."
        case .needsMoreInformation: "Payment capture needs more information."
        case .disabled: "Tally Tap is disabled."
        case .notSaved: "Payment capture couldn't be saved. Open TallySeam."
        }
    }
}

// MARK: Settings (device preferences, not backed up)

/// One remembered card or pass name and the payment method it means. The name is the user's own label for their
/// card (never a number); the method is matched again every time and used only while it exists and is active.
struct PaymentCardMapping: Codable, Equatable, Hashable, Sendable, Identifiable {
    var label: String
    var paymentMethodId: UUID
    var id: String { key }
    var key: String { MerchantName.normalize(label) }
}

enum PaymentCardMappingError: Error, Equatable, LocalizedError {
    case invalidName, limitReached

    var errorDescription: String? {
        switch self {
        case .invalidName: "Use the card's name as your automation shows it, up to \(PaymentCaptureLimits.cardLabelLength) characters, without card numbers."
        case .limitReached: "Up to \(TallyTapSettings.maximumMappings) card names can be remembered. Remove one first."
        }
    }
}

/// Tally Tap's device preferences. Off unless the user turns it on. None of this is backed up, and Delete All
/// removes it. Only names and ids are kept: no amounts, merchants or anything an automation sent.
struct TallyTapSettings: @unchecked Sendable {
    static let enabledKey = "tallyTap.enabled"
    static let defaultCurrencyKey = "tallyTap.defaultCurrency"
    static let cardMappingsKey = "tallyTap.cardMappings"
    static let allKeys = [enabledKey, defaultCurrencyKey, cardMappingsKey]
    static let maximumMappings = 20
    static let didChange = Notification.Name("TallyTapSettingsDidChange")

    let defaults: UserDefaults
    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    /// Off by default. When off, the action captures nothing new; drafts already captured stay in the inbox.
    var isEnabled: Bool { defaults.bool(forKey: Self.enabledKey) }

    func setEnabled(_ on: Bool) {
        defaults.set(on, forKey: Self.enabledKey)
        // Turning Tally Tap off also drops captures kept on disk that weren't saved yet (Phase 19 staging).
        if !on, defaults === UserDefaults.standard { TallyTapStaging().removeAll() }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// The currency suggested when an automation sends none. nil means the app's own currency. A stored value
    /// that isn't a supported code is ignored.
    var defaultCurrency: String? {
        guard let code = defaults.string(forKey: Self.defaultCurrencyKey), PaymentCaptureCurrencies.supported.contains(code) else { return nil }
        return code
    }

    func setDefaultCurrency(_ code: String?) {
        if let code, PaymentCaptureCurrencies.supported.contains(code) {
            defaults.set(code, forKey: Self.defaultCurrencyKey)
        } else {
            defaults.removeObject(forKey: Self.defaultCurrencyKey)
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Remembered card names, well formed only: a damaged or hand-edited value is ignored, never trusted.
    var cardMappings: [PaymentCardMapping] {
        guard let data = defaults.data(forKey: Self.cardMappingsKey),
              let decoded = try? JSONDecoder().decode([PaymentCardMapping].self, from: data) else { return [] }
        var seen = Set<String>()
        var result: [PaymentCardMapping] = []
        for m in decoded where Self.isValidLabel(m.label) && !m.key.isEmpty && !seen.contains(m.key) {
            seen.insert(m.key)
            result.append(m)
            if result.count == Self.maximumMappings { break }
        }
        return result
    }

    static func isValidLabel(_ label: String) -> Bool {
        let cleaned = PaymentCaptureText.clean(label).text
        return cleaned == label && !label.isEmpty && label.count <= PaymentCaptureLimits.cardLabelLength
            && PaymentCaptureText.digitCount(label) < PaymentCaptureLimits.cardLabelDigits && !MerchantName.normalize(label).isEmpty
    }

    /// Remembers that `label` means `paymentMethodId`, replacing an earlier choice for the same name.
    @discardableResult
    func remember(label raw: String, paymentMethodId: UUID) throws -> PaymentCardMapping {
        let label = PaymentCaptureText.clean(raw).text
        guard Self.isValidLabel(label) else { throw PaymentCardMappingError.invalidName }
        let mapping = PaymentCardMapping(label: label, paymentMethodId: paymentMethodId)
        var list = cardMappings.filter { $0.key != mapping.key }
        guard list.count < Self.maximumMappings else { throw PaymentCardMappingError.limitReached }
        list.append(mapping)
        store(list)
        return mapping
    }

    func forget(key: String) { store(cardMappings.filter { $0.key != key }) }

    private func store(_ list: [PaymentCardMapping]) {
        if list.isEmpty {
            defaults.removeObject(forKey: Self.cardMappingsKey)
        } else if let data = try? JSONEncoder().encode(list) {
            defaults.set(data, forKey: Self.cardMappingsKey)
        }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    /// Delete All: everything Tally Tap keeps on the device.
    func removeAll() {
        for key in Self.allKeys { defaults.removeObject(forKey: key) }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

// MARK: Payment method from the card name

/// Which payment method a card name points to. A suggestion only: shown with its reason, changeable, and never a
/// paused or deleted method.
enum PaymentCardResolution: Equatable, Sendable {
    case noName
    /// A name the user remembered for this method.
    case remembered(CapturePaymentMethod)
    /// Remembered, but that method is paused or no longer exists, so it isn't used.
    case rememberedUnavailable(paused: String?)
    /// The name matches one active method's name.
    case named(CapturePaymentMethod)
    case several
    case archived(String)
    case unmatched

    var paymentMethodId: UUID? {
        switch self {
        case .remembered(let m), .named(let m): m.id
        default: nil
        }
    }

    func note(label: String?) -> String? {
        let quoted = label.map { "\u{201C}\($0)\u{201D}" } ?? "The card"
        switch self {
        case .noName: return nil
        case .remembered(let m): return "You chose \(m.name) for \(quoted) in Tally Tap settings."
        case .rememberedUnavailable(let paused):
            if let paused { return "\(quoted) is set to \(paused), which is paused, so it isn't used. Choose a payment method." }
            return "\(quoted) was set to a payment method that no longer exists. Choose one."
        case .named(let m): return "\(quoted) matches \(m.name)."
        case .several: return "More than one payment method matches \(quoted). Choose the right one."
        case .archived(let name): return "\(quoted) matches \(name), which is archived, so it isn't used. Choose another."
        case .unmatched: return "No payment method matches \(quoted). Choose one, or remember it in Tally Tap settings."
        }
    }
}

enum PaymentCardMatcher {
    static func resolve(label: String?, mappings: [PaymentCardMapping], methods: [CapturePaymentMethod]) -> PaymentCardResolution {
        guard let label, !label.isEmpty else { return .noName }
        let key = MerchantName.normalize(label)
        if let mapping = mappings.first(where: { $0.key == key }) {
            guard let method = methods.first(where: { $0.id == mapping.paymentMethodId }) else { return .rememberedUnavailable(paused: nil) }
            return method.isActive ? .remembered(method) : .rememberedUnavailable(paused: method.name)
        }
        switch VoicePaymentMethodMatcher.match(label, methods: methods) {
        case .one(let m): return .named(m)
        case .several: return .several
        case .archived(let name): return .archived(name)
        case .none: return .unmatched
        }
    }
}
