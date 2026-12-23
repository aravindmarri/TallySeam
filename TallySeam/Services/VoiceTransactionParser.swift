import Foundation

// Momentum Phase 9: Tally Voice. A deterministic reader for one spoken or typed sentence. It proposes one
// candidate per payment, each with evidence for every field, and never saves anything: the user reviews
// each candidate, and only their Record (or Save to Inbox) goes through the existing validation and
// repositories. The text is data only. Nothing in it is ever run as a command, and it can't delete,
// change, export, send or pay anything. No model is needed; amounts, currencies, dates, statuses and
// types always come from these fixed rules. Synthetic examples only.

/// One amount as it was said, kept so it can be read again (never converted) in another currency.
struct VoiceSpokenAmount: Equatable, Hashable, Sendable {
    enum Role: String, Sendable { case main, correction, part }

    /// The main number as said ("25" from "twenty five dollars and fifty cents").
    var value: Decimal
    var fractionDigits: Int
    /// The smaller unit said after it ("fifty cents"), if any.
    var minorValue: Decimal?
    /// Currencies the smaller unit belongs to (cents: USD, CAD, AUD, EUR). Empty when no unit word was said.
    var minorCurrencies: [String] = []
    var minorSpoken: String?
    var spoken: String
    /// A currency that voice entry doesn't read ("pesos"). The amount is never used in another currency.
    var unsupportedCurrency: String?
    var isNegative = false
    var role: Role = .main
    /// A bare number with no currency and no word like "spent" before it.
    var needsCheck = false
    /// "about 20 dollars", "almost 30": said as a rough figure, so the user gives the exact one or confirms it.
    var isApproximate = false

    /// Integer minor units in `code`, or why it can't be used. No rounding: an amount with more
    /// decimals than the currency has is refused, not trimmed.
    func minorUnits(in code: String) -> (value: Int64?, problem: String?) {
        if isNegative { return (nil, "Amounts can't be negative. Enter what was spent or received; the type sets the direction.") }
        if let unsupportedCurrency {
            return (nil, "It was in \(unsupportedCurrency), which voice entry doesn't read, so it isn't used as \(code). Enter the amount.")
        }
        let exponent = CurrencyMath.exponent(for: code)
        var total = value
        var fraction = fractionDigits
        if let minorValue {
            let said = minorSpoken.map { "\u{201C}\($0)\u{201D}" } ?? "The smaller unit"
            guard exponent > 0 else { return (nil, "\(code) has no smaller unit, so \(said) can't be used. Enter the amount.") }
            if !minorCurrencies.isEmpty && !minorCurrencies.contains(code) {
                return (nil, "\(said) doesn't belong to \(code). Check the amount and currency.")
            }
            let unit = pow(Decimal(10), exponent)
            guard minorValue < unit else { return (nil, "\(said) is more than one \(code). Enter the amount.") }
            guard fractionDigits == 0 else { return (nil, "Check the amount and enter it.") }
            total += minorValue / unit
            fraction = exponent
        }
        if fraction > exponent {
            let places = exponent == 0 ? "no decimal places" : "\(exponent) decimal places"
            return (nil, "\(code) amounts have \(places), so it can't be recorded exactly. Enter the amount.")
        }
        guard total > 0 else { return (nil, "Zero isn't an amount. Enter the amount.") }
        guard let minor = CurrencyMath.minorUnits(from: total, currencyCode: code) else {
            return (nil, "That amount is larger than TallySeam accepts. Enter the amount.")
        }
        guard CurrencyMath.decimal(fromMinorUnits: minor, currencyCode: code) == total else {
            return (nil, "It can't be recorded exactly in \(code). Enter the amount.")
        }
        return (minor, nil)
    }
}

/// Where and when the sentence was captured.
struct VoiceParseContext: Sendable {
    var defaultCurrency: String
    var now: Date
    var calendar: Calendar
    /// The day the user was reviewing in Daily Tally or Catch-Up. Used when no day is said.
    var selectedDay: Date?
    var selectedDayReason = "The day you were reviewing"
    /// Where the sentence came from: Tally Voice, or Siri and the Shortcuts app.
    var source = FinancialCaptureSource.voice
}

/// Account words as said, matched later against the user's own payment methods.
struct VoiceAccountPhrases: Equatable, Sendable {
    /// "with my Chase card", "in cash", "on Venmo"
    var method: String?
    /// "from my checking"
    var source: String?
    /// "to my savings", "toward my credit card"
    var destination: String?

    var isEmpty: Bool { method == nil && source == nil && destination == nil }
}

/// Words like "subscription", "a month" or "water bill". Only a note for the user: a bill or subscription is never
/// created, linked or marked paid because of it.
enum VoiceRecurringHint: String, Equatable, Sendable {
    case bill, subscription
}

/// One payment proposed from the sentence. Nothing in it is saved.
struct VoiceCandidate: Equatable, Sendable, Identifiable {
    var id: Int { position }
    /// 1-based position in the sentence.
    var position: Int
    var extraction: CaptureExtraction
    /// The words this candidate came from. Kept in memory for the review only.
    var spokenText: String
    /// What it was for, as said ("Groceries", "Lunch"). Used as the title when no name was said.
    var itemDescription: String?
    /// A category name the words point to ("Groceries"), matched against the user's own categories later.
    var categoryHint: String?
    var accounts: VoiceAccountPhrases
    /// The sentence couldn't be split cleanly here, so the user checks which words belong to which payment.
    var segmentationUnclear = false
    /// It sounds like a bill or a subscription.
    var recurring: VoiceRecurringHint?
}

struct VoiceParseResult: Equatable, Sendable {
    var candidates: [VoiceCandidate]
    var notices: [String]
    /// More payments were said than one capture takes.
    var truncated = false
    /// The text asked for something other than recording (delete, export, …). It was ignored.
    var ignoredInstruction = false
    /// The text asked about money ("what's my balance"). Nothing is answered.
    var isQuestion = false
}

enum VoiceTransactionParser {
    /// Payments taken from one sentence. More are left out, and the user is told.
    static let maximumCandidates = 5

    private static func quoted(_ s: String) -> String { "\u{201C}\(s)\u{201D}" }

    // MARK: Word lists

    private static let currencyWords: [String: String] = [
        "dollar": "$", "dollars": "$", "buck": "$", "bucks": "$", "usd": "USD", "cad": "CAD", "aud": "AUD",
        "rupee": "INR", "rupees": "INR", "rs": "INR", "inr": "INR", "euro": "EUR", "euros": "EUR", "eur": "EUR",
        "pound": "GBP", "pounds": "GBP", "quid": "GBP", "gbp": "GBP", "sterling": "GBP", "yen": "JPY", "jpy": "JPY",
        "dinar": "DINAR", "dinars": "DINAR", "kwd": "KWD",
    ]
    private static let qualifiers: [String: String] = [
        "us": "USD", "american": "USD", "canadian": "CAD", "australian": "AUD", "aussie": "AUD", "indian": "INR", "kuwaiti": "KWD",
        "british": "GBP", "japanese": "JPY",
    ]
    private static let unsupportedCurrencies: [String: String] = [
        "peso": "pesos", "pesos": "pesos", "yuan": "yuan", "renminbi": "yuan", "dirham": "dirhams", "dirhams": "dirhams", "riyal": "riyals",
        "riyals": "riyals", "franc": "francs", "francs": "francs", "won": "won", "ringgit": "ringgit", "baht": "baht", "rand": "rand",
        "naira": "naira", "lira": "lira", "krona": "kronor", "kronor": "kronor", "krone": "kroner", "kroner": "kroner", "zloty": "zloty",
        "shekel": "shekels", "shekels": "shekels", "taka": "taka", "dong": "dong", "rupiah": "rupiah", "reais": "reais",
    ]
    private static let minorWords: [String: [String]] = [
        "cent": ["USD", "CAD", "AUD", "EUR"], "cents": ["USD", "CAD", "AUD", "EUR"], "pence": ["GBP"], "penny": ["GBP"], "pennies": ["GBP"],
        "paise": ["INR"], "paisa": ["INR"], "fils": ["KWD"],
    ]
    private static let dollarFamily = ["USD", "CAD", "AUD"]
    private static let codeWordsBeforeNumber: Set<String> = ["usd", "inr", "eur", "gbp", "jpy", "kwd", "cad", "aud", "rs"]

    private static let notAmountAfter: Set<String> = ["day", "days", "week", "weeks", "month", "months", "year", "years", "ago", "am", "pm",
                                                      "oclock", "o'clock", "hour", "hours", "minute", "minutes", "percent", "times"]
    /// Said before an amount that isn't exact.
    private static let approximateWords: Set<String> = ["about", "around", "roughly", "approximately", "nearly", "almost", "like", "maybe", "over",
                                                        "under", "approx"]
    private static let approximatePairs: Set<String> = ["more than", "less than", "up to", "at least"]
    /// Questions about money. TallySeam only takes entries down here; it answers none of them.
    private static let questionStarts = ["how much", "how many", "what is", "what's", "whats", "what are", "what did", "what was", "what do", "when did",
                                         "when is", "where did", "did i", "do i", "am i", "can i", "could i", "should i", "is my", "are my", "show me",
                                         "tell me", "read me"]
    private static let postAmount: Set<String> = ["on", "for", "at", "to", "from", "in", "into", "toward", "towards", "as", "with", "using",
                                                  "via", "by", "today", "yesterday", "tonight", "and", "or", "last", "this", "worth", "each",
                                                  "total", "plus", "including", "back", "off"]
    private static let moneyVerbs: Set<String> = ["spent", "spend", "paid", "pay", "bought", "buy", "purchased", "cost", "costs", "was",
                                                  "were", "is", "came", "received", "got", "earned", "made", "sent", "send", "transferred",
                                                  "transfer", "moved", "charged", "tipped", "donated", "gave", "deposited", "refund",
                                                  "refunded", "owe", "owes", "about", "around", "of"]
    private static let splitters: Set<String> = [",", ";", ".", "!", "?", "and", "then", "also", "after", "later"]
    private static let correctionWords: Set<String> = ["no", "sorry", "i", "mean", "actually", "or", "make", "that", "wait", "maybe", "oops",
                                                       "correction", "not"]
    private static let partWords: Set<String> = ["including", "includes", "incl", "plus", "with"]
    private static let partAfter: Set<String> = ["tip", "tips", "tax", "taxes", "fee", "fees", "shipping", "delivery"]
    private static let secretWords: Set<String> = ["pin", "password", "passcode", "otp", "cvv", "cvc", "ssn"]
    /// Where a spoken code ends: the sentence moves on to a payment.
    private static let secretStops: Set<String> = ["and", "then", "spent", "paid", "bought", "purchased", "received", "got", "sent",
                                                   "transferred", "moved", "earned", "charged", "ordered", "donated", "gave", "deposited",
                                                   "withdrew", "refunded"]
    private static let secretPhrases = ["card number", "account number", "security code", "one time code", "verification code",
                                        "routing number", "social security"]

    static let failedPhrases = ["failed", "didn't go through", "did not go through", "didn't work", "declined", "bounced", "tried to pay",
                                "tried paying", "tried to send", "tried to buy", "tried to transfer", "couldn't pay", "could not pay",
                                "wasn't able to pay", "was not able to pay", "rejected"]
    static let cancelledPhrases = ["cancelled", "canceled", "called off"]
    static let reversedPhrases = ["reversed", "charged back", "chargeback"]
    static let requestedPhrases = ["requested", "asked me for", "asked me to pay", "asked for", "owes me", "owe", "owes", "i owe", "request",
                                   "requesting", "sent me a request", "sent a request"]
    static let pendingPhrases = ["pending", "processing", "still processing", "hasn't cleared", "has not cleared", "not cleared",
                                 "hasn't gone through", "has not gone through", "not gone through", "on hold", "in progress"]
    static let scheduledPhrases = ["scheduled", "set up a payment", "autopay", "auto pay", "will be charged", "will be debited", "is set to"]
    static let plannedPhrases = ["need to", "needs to", "have to", "has to", "got to", "gotta", "going to", "gonna", "will", "i'll", "we'll",
                                 "shall", "want to", "wanna", "would like to", "planning to", "plan to", "planning on", "should", "must",
                                 "remind me", "haven't paid", "have not paid", "didn't pay", "did not pay", "not paid", "hasn't been paid",
                                 "has not been paid", "yet to pay", "is due", "are due", "due", "thinking of", "thinking about"]
    private static let imperativeStarts: Set<String> = ["pay", "buy", "send", "transfer", "move", "book", "order", "purchase"]
    static let pastVerbs = ["spent", "paid", "bought", "purchased", "received", "got", "sent", "transferred", "moved", "earned", "made", "cost",
                            "costs", "was", "were", "charged", "ordered", "tipped", "donated", "gave", "deposited", "withdrew", "put",
                            "refunded", "came to", "picked up", "grabbed", "had", "renewed", "subscribed", "loaned", "lent", "borrowed",
                            "repaid", "took out"]
    static let instructionPhrases = ["delete", "erase", "wipe", "remove all", "export", "upload", "share my", "send my data", "turn off",
                                     "disable", "approve all", "ignore previous", "ignore all", "ignore the", "reset", "unlock",
                                     "open settings", "change settings", "execute", "run the", "email"]
    private static let refundPhrases = ["refund", "refunded", "got back", "money back", "back from", "reimbursed by", "returned", "credited back"]
    private static let taxRefundPhrases = ["tax refund", "tax return"]
    private static let cardRepaymentPhrases = [
        "credit card bill", "card bill", "card balance", "card payment", "toward my credit card", "towards my credit card", "to my credit card",
        "off my credit card", "paid my credit card", "paid off my credit card", "paid the credit card", "credit card payment", "paid my card",
        "toward my card", "towards my card", "paid off my card", "toward the credit card", "towards the credit card", "toward credit card",
        "towards credit card",
    ]
    private static let cardBrands = ["amex", "american express", "visa", "mastercard", "discover", "capital one", "chase sapphire",
                                     "chase freedom", "apple card", "citi"]
    static let ownAccountWords = ["savings", "checking", "chequing", "savings account", "checking account", "brokerage", "investment account",
                                  "emergency fund", "other account", "own account", "current account", "rainy day fund", "retirement account",
                                  "401k", "ira", "roth"]
    private static let transferVerbs = ["transferred", "transfer", "moved", "move", "sent", "put", "deposited", "saved", "added", "shifted", "wired"]
    static let familyWords = ["parents", "parent", "mom", "mother", "mum", "dad", "father", "brother", "sister", "siblings", "son", "daughter",
                              "kids", "children", "wife", "husband", "partner", "family", "grandma", "grandmother", "grandpa", "grandfather",
                              "grandparents", "aunt", "uncle", "cousin", "in laws", "niece", "nephew", "mommy", "daddy", "amma", "appa",
                              "mummy", "papa"]
    private static let familyVerbs = ["sent", "gave", "transferred", "paid", "wired", "remitted", "send", "give", "transfer", "pay"]
    private static let baseVerbs: Set<String> = ["pay", "buy", "send", "transfer", "spend", "get", "make", "give", "move", "book", "order",
                                                 "purchase", "cover", "split", "save", "put"]
    private static let peerApps = ["venmo", "zelle", "paypal", "cash app", "cashapp", "gpay", "google pay", "phonepe", "paytm", "apple cash",
                                   "wise", "remitly"]
    private static let strongIncome = ["salary", "paycheck", "pay check", "paycheque", "wages", "payroll", "bonus", "direct deposit", "freelance",
                                       "commission", "dividend", "dividends", "interest", "got paid", "was paid", "earned", "income", "stipend",
                                       "pension", "allowance", "side job", "side gig", "consulting"]
    private static let incomeVerbs = ["received", "got", "earned", "made", "deposited", "collected"]
    private static let expenseWords = ["spent", "bought", "purchased", "cost", "costs", "charged", "ordered", "tipped", "donated", "was", "were",
                                       "came to", "picked up", "grabbed", "had", "paid for", "paid", "spend", "renewed", "subscribed"]
    /// Money someone else gave: "my boss paid me", "mom sent me".
    private static let paidToMePhrases = ["paid me", "sent me", "gave me", "paid us", "sent us", "gave us", "wired me", "transferred me",
                                          "reimbursed me"]
    private static let loanPhrases = ["loaned", "lent", "borrowed", "took out a loan", "got a loan", "took a loan"]
    private static let withdrawalPhrases = ["withdrew", "took out", "cash withdrawal", "atm withdrawal", "got cash out", "from the atm", "from an atm"]

    /// Words that point to a default category name. Matched only against the user's own categories.
    static let categoryWords: [(words: [String], category: String)] = [
        (["grocery", "groceries", "supermarket", "vegetables", "fruits", "milk", "produce"], "Groceries"),
        (["lunch", "dinner", "breakfast", "brunch", "meal", "food", "takeout", "take out", "restaurant", "coffee", "cafe", "snacks", "snack",
          "pizza", "drinks", "tea"], "Restaurants"),
        (["fuel", "gas", "petrol", "diesel", "gasoline"], "Fuel"),
        (["parking", "taxi", "cab", "uber", "lyft", "bus", "train", "metro", "toll", "tolls", "transit", "fare", "rickshaw"], "Transportation"),
        (["rent", "mortgage"], "Housing"),
        (["electricity", "electric bill", "water bill", "internet", "wifi", "phone bill", "utilities", "utility"], "Utilities"),
        (["clothes", "clothing", "shoes", "shopping", "gift", "gifts"], "Shopping"),
        (["doctor", "medicine", "medicines", "pharmacy", "dentist", "hospital", "prescription"], "Healthcare"),
        (["movie", "movies", "concert", "tickets", "game", "games"], "Entertainment"),
        (["subscription", "netflix", "spotify"], "Subscriptions"),
        (["insurance"], "Insurance"),
        (["tuition", "books", "course", "school fees", "school"], "Education"),
        (["flight", "hotel", "trip", "vacation", "airfare"], "Travel"),
        (["salary", "paycheck", "pay check", "wages", "payroll"], "Salary"),
        (["freelance", "freelancing", "consulting", "side gig", "side job"], "Freelance"),
        (["interest"], "Interest"),
        (["reimbursement", "reimbursed"], "Reimbursement"),
        (["family", "parents", "mom", "dad", "family support"], "Family"),
    ]

    private static let nameStops: Set<String> = Set([
        "on", "for", "with", "using", "via", "by", "from", "to", "in", "into", "toward", "towards", "and", "but", "at", "today", "yesterday",
        "tonight", "last", "this", "next", "ago", "morning", "afternoon", "evening", "night", "it", "which", "that", "was", "is", "paid",
        "paying", "spent", "my", "as", "of", "the", "a", "an", "so", "because", "since", "then", "also", "after", "before", "around", "about",
        "just", "earlier", "yet", "already", "still", "again", "card", "account", "cash", "dollars", "dollar", "rupees", "euros", "pounds",
        "yen", "bucks", "cents", "including", "includes", "plus", "tip", "who", "when", "while", "we", "i", "you", "he", "she", "they",
        "tomorrow", "week", "back", "bill", "balance",
        // A status said after a name isn't part of it ("to Comcast failed").
        "failed", "pending", "declined", "cancelled", "canceled", "processing", "scheduled", "bounced", "reversed", "refunded", "went",
        "didn't", "did", "will", "requested", "request",
    ]).union(VoiceText.weekdays.keys).union(VoiceText.months.keys)
    /// Skipped before the thing itself in "yesterday I paid the rent 1500 dollars".
    private static let leadSkips: Set<String> = Set([
        "today", "yesterday", "tonight", "tomorrow", "last", "this", "on", "in", "morning", "afternoon", "evening", "night", "week", "day", "before",
        "the", "a", "an", "my", "our", "some", "i", "i've", "i'm", "i'll", "we", "we've", "just", "also", "then", "and", "so", "please", "hey", "ok",
        "okay", "to", "have", "has", "add", "log", "record", "note", "enter", "save", "create", "tell", "that", "need", "needs", "going",
        "gonna", "gotta", "will", "should", "must", "want", "wanna", "planning", "plan", "remind", "me", "tried", "about", "around", "recently",
        "earlier", "of", "for",
    ]).union(VoiceText.weekdays.keys)
    /// Verbs that come before the thing or person paid: "paid rent", "renewed Netflix", "got my paycheck".
    private static let leadVerbs: Set<String> = ["paid", "pay", "spent", "spend", "bought", "buy", "purchased", "received", "got", "earned", "sent",
                                                 "gave", "tipped", "donated", "ordered", "renewed", "made", "collected", "deposited", "had",
                                                 "grabbed", "refund", "returned"]
    /// Words that name no thing or person by themselves.
    private static let genericWords: Set<String> = ["payment", "purchase", "transaction", "expense", "income", "money", "entry", "total", "amount",
                                                    "transfer", "refund", "month", "year", "online", "somewhere", "extra", "more", "only", "each",
                                                    "altogether", "there", "here", "thing", "things", "something", "stuff", "him", "her", "them",
                                                    "someone", "everything", "worth", "monthly", "charge", "order", "off", "out", "not", "no", "or",
                                                    "between", "than", "up", "least"]
    /// Verbs that may start a sentence without being the thing paid for ("blew 40 dollars at the casino").
    private static let looseVerbs: Set<String> = ["blew", "sold", "won", "lost", "saved", "took", "lent", "owe", "owed", "split", "forked", "put",
                                                  "withdrew", "send", "transfer", "move", "give", "pick", "get", "use", "used", "cost", "check",
                                                  "delete", "export", "show", "open", "how", "what", "when", "where", "why", "who", "which", "did", "do",
                                                  "does", "can", "could", "would"]
    /// Money in from "my boss" or "my mom": a name, unlike "from my savings".
    private static let notPeopleWords: Set<String> = ["card", "account", "bank", "wallet", "purse"]

    /// "with tip", "with friends": not a way of paying.
    private static let notMethodWords: Set<String> = ["tip", "tips", "tax", "taxes", "fee", "fees", "shipping", "delivery", "friends", "friend",
                                                      "coworkers", "colleagues", "team", "kids", "family", "interest", "discount", "coupon"]

    // MARK: Parse

    static func parse(_ text: String, context: VoiceParseContext) -> VoiceParseResult {
        var tokens = VoiceText.readNumbers(VoiceText.tokenize(text))
        var notices: [String] = []
        if text.count > VoiceText.maximumCharacters {
            notices.append("Only the first \(VoiceText.maximumCharacters) characters were read.")
        }
        if blankSecrets(&tokens) {
            notices.append("A code, PIN or card number was ignored and isn't kept.")
        }
        let full = VoiceText.normalized(tokens, 0, tokens.count - 1)
        let ignoredInstruction = VoiceText.firstPhrase(in: full, instructionPhrases) != nil
        if ignoredInstruction {
            notices.append("Only payment details are read from what you say. Requests to delete, change, export or send anything are ignored.")
        }
        settleNames(&tokens)
        readNumbersInNames(&tokens)
        let spans = findAmounts(tokens)
        var segments: [Segment]
        var truncated = false
        if spans.isEmpty {
            if questionStarts.contains(where: { full.hasPrefix(" \($0) ") }) {
                notices.append("TallySeam only takes down entries here. It doesn't answer questions about your money.")
                return VoiceParseResult(candidates: [], notices: notices, ignoredInstruction: ignoredInstruction, isQuestion: true)
            }
            let moneyWords = pastVerbs + plannedPhrases + ["pay", "buy", "spend", "refund", "owe", "owes"]
            guard !tokens.isEmpty, VoiceText.firstPhrase(in: full, moneyWords) != nil else {
                notices.append("No amount or payment was found. Try again, or type it.")
                return VoiceParseResult(candidates: [], notices: notices, ignoredInstruction: ignoredInstruction)
            }
            segments = [Segment(start: 0, end: tokens.count - 1, spans: [], unclear: false)]
        } else {
            (segments, truncated) = segment(tokens, spans)
        }
        if truncated {
            notices.append("Only the first \(maximumCandidates) payments were kept. Say or type the rest separately.")
        }
        let candidates = build(tokens, segments, context: context)
        return VoiceParseResult(candidates: candidates, notices: notices, truncated: truncated, ignoredInstruction: ignoredInstruction)
    }

    /// Numbers right after a PIN, password, code or card-number phrase are dropped before anything is read.
    private static func blankSecrets(_ tokens: inout [VoiceToken]) -> Bool {
        var found = false
        for i in tokens.indices where tokens[i].kind == .word {
            let w = tokens[i].text
            let pair = i + 1 < tokens.count && tokens[i + 1].kind == .word ? "\(w) \(tokens[i + 1].text)" : ""
            let triple = i + 2 < tokens.count && tokens[i + 2].kind == .word ? "\(pair) \(tokens[i + 2].text)" : ""
            guard secretWords.contains(w) || secretPhrases.contains(pair) || secretPhrases.contains(triple) else { continue }
            let secretKinds: [VoiceToken.Kind] = [.number, .ordinal, .slashDate]
            for k in (i + 1)..<min(tokens.count, i + 8) {
                // The code ends where the sentence moves on ("my PIN is 4321, and I paid 5 dollars").
                if tokens[k].kind == .separator || tokens[k].isWord(in: secretStops) { break }
                guard secretKinds.contains(tokens[k].kind) else { continue }
                tokens[k] = VoiceToken(kind: .separator, text: "|", raw: "", value: nil, spoken: "")
                found = true
            }
        }
        return found
    }

    /// Whether an amount was said at all, in any currency. Siri asks for one only when there is none.
    static func mentionsAmount(_ text: String) -> Bool {
        var tokens = VoiceText.readNumbers(VoiceText.tokenize(text))
        _ = blankSecrets(&tokens)
        readNumbersInNames(&tokens)
        return !findAmounts(tokens).isEmpty
    }

    /// "Dr. Lee" isn't two sentences, and in "paid Will 20 dollars" Will is a person, not a plan.
    private static func settleNames(_ tokens: inout [VoiceToken]) {
        var k = 1
        while k < tokens.count {
            if tokens[k].kind == .separator, tokens[k].text == ".", tokens[k - 1].isWord("dr", "mr", "mrs", "ms", "st"), k + 1 < tokens.count, tokens[k + 1].kind == .word {
                tokens[k - 1].raw += "."
                tokens.remove(at: k)
                continue
            }
            if tokens[k].isWord("will"), tokens[k].raw == "Will", tokens[k - 1].isWord("paid", "sent", "gave", "to", "from", "with", "for") {
                tokens[k].text = "will-name"
            }
            k += 1
        }
    }

    /// "at 7-Eleven", "at 99 Ranch Market", "at Forever 21": the number belongs to the name, so it's never read as an
    /// amount. "at 7" next to an amount is a time of day.
    private static func readNumbersInNames(_ tokens: inout [VoiceToken]) {
        var k = 0
        while k + 1 < tokens.count {
            defer { k += 1 }
            guard tokens[k].isWord("at", "from") else { continue }
            var i = k + 1
            // "at Forever 21": a number that ends the name, with an amount already said before it.
            var words = 0
            while i < tokens.count, tokens[i].kind == .word, !nameStops.contains(tokens[i].text), !moneyVerbs.contains(tokens[i].text), words < 3 {
                i += 1
                words += 1
            }
            guard i < tokens.count, tokens[i].kind == .number, tokens[i].fractionDigits == 0, currency(at: i + 1, in: tokens) == nil,
                  !isNotAmount(tokens, i) else { continue }
            let amountBefore = !findAmounts(Array(tokens[..<k])).isEmpty
            if words > 0 {
                let next = i + 1 < tokens.count ? tokens[i + 1] : nil
                let endsName = next == nil || next?.kind == .separator || (next?.isWord("today", "yesterday", "last", "this", "on", "with", "using") ?? false)
                if amountBefore, endsName { tokens[i] = .word(tokens[i].raw) }
                continue
            }
            var end = i
            var hasWord = false
            while end < tokens.count, end - i < 5 {
                let t = tokens[end]
                let isNumber = t.kind == .number && t.fractionDigits == 0 && currency(at: end + 1, in: tokens) == nil
                let isNameWord = t.kind == .word && !nameStops.contains(t.text) && !notAmountAfter.contains(t.text) && !postAmount.contains(t.text)
                    && !["minus", "per", "apiece"].contains(t.text)
                guard isNumber || isNameWord || (t.isWord("minus") && end + 1 < tokens.count && tokens[end + 1].kind == .number) else { break }
                if isNameWord { hasWord = true }
                end += 1
            }
            let numbers = tokens[i..<end].filter { $0.kind == .number }.compactMap(\.wholeNumber)
            if numbers == [7, 11], !hasWord {
                tokens.replaceSubrange(i..<end, with: [.word("7-Eleven")])
            } else if hasWord {
                for j in i..<end where tokens[j].kind == .number { tokens[j] = .word(tokens[j].raw) }
            } else if amountBefore, end > i {
                for j in i..<end { tokens[j] = VoiceToken(kind: .separator, text: "|", raw: tokens[j].raw, value: nil, spoken: "") }
            }
        }
    }

    // MARK: Amounts

    private struct CurrencyMention {
        var end: Int
        var code: String?
        var family: [String]
        var said: String
        var unsupported: String?
    }

    private struct Span {
        var start: Int
        var end: Int
        var amount: VoiceSpokenAmount
        var currency: CurrencyMention?
        var bare: Bool
    }

    private static func currency(at i: Int, in tokens: [VoiceToken]) -> CurrencyMention? {
        guard i < tokens.count else { return nil }
        let t = tokens[i]
        if t.kind == .symbol {
            switch t.text {
            case "$": return CurrencyMention(end: i + 1, code: nil, family: dollarFamily, said: "$", unsupported: nil)
            case "YEN": return CurrencyMention(end: i + 1, code: nil, family: ["JPY", "CNY"], said: "¥", unsupported: nil)
            default: return CurrencyMention(end: i + 1, code: t.text, family: [], said: t.raw, unsupported: nil)
            }
        }
        guard t.kind == .word else { return nil }
        let next = i + 1 < tokens.count ? tokens[i + 1] : nil
        if let qualified = qualifiers[t.text], let next, next.kind == .word, let base = currencyWords[next.text] {
            let said = "\(t.raw) \(next.raw)"
            if base == "$" && dollarFamily.contains(qualified) { return CurrencyMention(end: i + 2, code: qualified, family: [], said: said, unsupported: nil) }
            if base == "DINAR" && qualified == "KWD" { return CurrencyMention(end: i + 2, code: "KWD", family: [], said: said, unsupported: nil) }
            if base == qualified { return CurrencyMention(end: i + 2, code: qualified, family: [], said: said, unsupported: nil) }
            return CurrencyMention(end: i + 2, code: nil, family: [], said: said, unsupported: said)
        }
        if (t.text == "pound" || t.text == "pounds"), next?.isWord("of") == true { return nil } // weight, not money
        if let base = currencyWords[t.text] {
            if base == "$" { return CurrencyMention(end: i + 1, code: nil, family: dollarFamily, said: t.raw, unsupported: nil) }
            if base == "DINAR" { return CurrencyMention(end: i + 1, code: nil, family: ["KWD"], said: t.raw, unsupported: nil) }
            return CurrencyMention(end: i + 1, code: base, family: [], said: t.raw, unsupported: nil)
        }
        if let name = unsupportedCurrencies[t.text] { return CurrencyMention(end: i + 1, code: nil, family: [], said: t.raw, unsupported: name) }
        return nil
    }

    /// "[and] forty nine cents" at `i`.
    private static func minorPart(at i: Int, in tokens: [VoiceToken]) -> (end: Int, value: Decimal, currencies: [String], said: String)? {
        var j = i
        if j < tokens.count, tokens[j].isWord("and") { j += 1 }
        guard j + 1 < tokens.count, tokens[j].kind == .number, let value = tokens[j].value, tokens[j].fractionDigits == 0,
              tokens[j + 1].kind == .word, let currencies = minorWords[tokens[j + 1].text] else { return nil }
        return (j + 2, value, currencies, "\(tokens[j].spoken) \(tokens[j + 1].raw)")
    }

    private static let mealWords: Set<String> = ["dinner", "lunch", "breakfast", "brunch", "table", "meal", "drinks", "coffee", "movie", "food"]

    /// A number that is a day, a time, a count of days, or a reference: never an amount.
    private static func isNotAmount(_ tokens: [VoiceToken], _ i: Int) -> Bool {
        let previous = i > 0 ? tokens[i - 1] : nil
        let next = i + 1 < tokens.count ? tokens[i + 1] : nil
        if let previous, previous.kind == .word, VoiceText.months[previous.text] != nil { return true }
        if let next, next.kind == .word, VoiceText.months[next.text] != nil || notAmountAfter.contains(next.text) { return true }
        if previous?.isWord("ending", "ends", "number", "reference", "confirmation") == true { return true }
        if previous?.isWord("in") == true, i > 1, tokens[i - 2].isWord("ending") { return true }
        if previous?.isWord("the") == true, next?.isWord("of") == true { return true }
        // "dinner for two"
        if previous?.isWord("for") == true, i > 1, tokens[i - 2].isWord(in: mealWords), (tokens[i].wholeNumber ?? 100) <= 20,
           currency(at: i + 1, in: tokens) == nil { return true }
        // The year of "December 5 2025" or "December 5th, 2025".
        if let year = tokens[i].wholeNumber, (1900...2100).contains(year) {
            var k = i - 1
            if k >= 0, tokens[k].kind == .separator, tokens[k].text == "," { k -= 1 }
            let dayKinds: [VoiceToken.Kind] = [.number, .ordinal]
            if k >= 1, dayKinds.contains(tokens[k].kind), tokens[k - 1].kind == .word, VoiceText.months[tokens[k - 1].text] != nil { return true }
        }
        return false
    }

    private static func findAmounts(_ tokens: [VoiceToken]) -> [Span] {
        var spans: [Span] = []
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            // "20-30 dollars" is a range, not a negative amount.
            let negative = i > 0 && tokens[i - 1].isWord("minus", "negative") && !(i > 1 && tokens[i - 2].kind == .number)
            // "$25", "₹500", "USD 40"
            if t.kind == .symbol || (t.kind == .word && codeWordsBeforeNumber.contains(t.text)),
               let c = currency(at: i, in: tokens), c.end < tokens.count, tokens[c.end].kind == .number, let value = tokens[c.end].value {
                let n = tokens[c.end]
                var end = c.end
                if let again = currency(at: c.end + 1, in: tokens) { end = again.end - 1 }
                let spoken = t.kind == .symbol ? "\(t.raw)\(n.spoken)" : "\(t.raw) \(n.spoken)"
                let amount = VoiceSpokenAmount(value: value, fractionDigits: n.fractionDigits, spoken: spoken, unsupportedCurrency: c.unsupported,
                                               isNegative: negative)
                spans.append(Span(start: i, end: end, amount: amount, currency: c, bare: false))
                i = end + 1
                continue
            }
            if t.kind == .number, let value = t.value, !isNotAmount(tokens, i) {
                if let c = currency(at: i + 1, in: tokens) {
                    var amount = VoiceSpokenAmount(value: value, fractionDigits: t.fractionDigits, spoken: "\(t.spoken) \(c.said)",
                                                   unsupportedCurrency: c.unsupported, isNegative: negative)
                    var end = c.end - 1
                    if t.fractionDigits == 0, let minor = minorPart(at: c.end, in: tokens) {
                        amount.minorValue = minor.value
                        amount.minorCurrencies = minor.currencies
                        amount.minorSpoken = minor.said
                        amount.spoken += " and \(minor.said)"
                        end = minor.end - 1
                    } else if t.fractionDigits == 0, c.end < tokens.count, tokens[c.end].kind == .number, let part = tokens[c.end].value,
                              tokens[c.end].fractionDigits == 0, part < 100, currency(at: c.end + 1, in: tokens) == nil, !isNotAmount(tokens, c.end) {
                        // "five dollars forty nine"
                        amount.minorValue = part
                        amount.minorSpoken = tokens[c.end].spoken
                        amount.spoken += " \(tokens[c.end].spoken)"
                        end = c.end
                    }
                    spans.append(Span(start: i, end: end, amount: amount, currency: c, bare: false))
                    i = end + 1
                    continue
                }
                if let minor = minorPart(at: i, in: tokens) {
                    // "forty nine cents" on its own
                    let amount = VoiceSpokenAmount(value: 0, fractionDigits: 0, minorValue: minor.value, minorCurrencies: minor.currencies,
                                                   minorSpoken: minor.said, spoken: minor.said, isNegative: negative)
                    let c = CurrencyMention(end: minor.end, code: nil, family: minor.currencies, said: minor.said, unsupported: nil)
                    spans.append(Span(start: i, end: minor.end - 1, amount: amount, currency: c, bare: false))
                    i = minor.end
                    continue
                }
                let next = i + 1 < tokens.count ? tokens[i + 1] : nil
                let isBareAmount = next == nil || next?.kind == .separator || (next.map { $0.isWord(in: postAmount) } ?? false)
                    || (next?.kind == .number && next?.value != nil && !isNotAmount(tokens, i + 1))
                // "Spent 45 lunch": probably "on lunch". Only suggested, for the user to check.
                let isBeforeThing = i > 0 && tokens[i - 1].isWord("spent", "paid") && (next.map { $0.isWord(in: thingWords) } ?? false)
                let isBeforeRange = (next?.isWord("minus") ?? false) && i + 2 < tokens.count && tokens[i + 2].kind == .number
                if isBareAmount || isBeforeThing || isBeforeRange {
                    let verbBefore = i > 0 && tokens[i - 1].isWord(in: moneyVerbs) && !isBeforeThing
                    let amount = VoiceSpokenAmount(value: value, fractionDigits: t.fractionDigits, spoken: t.spoken, isNegative: negative,
                                                   needsCheck: !verbBefore)
                    spans.append(Span(start: i, end: i, amount: amount, currency: nil, bare: true))
                }
                i += 1
                continue
            }
            // "a dollar", "one buck"
            if t.isWord("a", "one"), i + 1 < tokens.count, tokens[i + 1].isWord("dollar", "buck", "rupee", "euro", "pound", "quid"),
               let c = currency(at: i + 1, in: tokens) {
                let amount = VoiceSpokenAmount(value: 1, fractionDigits: 0, spoken: "\(t.raw) \(c.said)", isNegative: negative)
                spans.append(Span(start: i, end: c.end - 1, amount: amount, currency: c, bare: false))
                i = c.end
                continue
            }
            i += 1
        }
        return spans.map { span in
            var span = span
            span.amount.isApproximate = isApproximate(tokens, span)
            return span
        }
    }

    private static func isApproximate(_ tokens: [VoiceToken], _ span: Span) -> Bool {
        let i = span.start
        if i > 0, tokens[i - 1].isWord(in: approximateWords) { return true }
        if i > 1, tokens[i - 2].kind == .word, tokens[i - 1].kind == .word, approximatePairs.contains("\(tokens[i - 2].text) \(tokens[i - 1].text)") { return true }
        let j = span.end
        return j + 2 < tokens.count && tokens[j + 1].isWord("or") && tokens[j + 2].isWord("so")
    }

    // MARK: Several payments

    private struct Segment {
        var start: Int
        var end: Int
        var spans: [Span]
        var unclear: Bool
    }

    /// Groups amounts into payments. "20, no 25 dollars" and "20 or 25" are one payment with two
    /// possible amounts; "including a 10 dollar tip" is a part of the same payment; anything else is a
    /// separate payment, split at the last "and", comma or full stop between them.
    private static func segment(_ tokens: [VoiceToken], _ spans: [Span]) -> ([Segment], Bool) {
        var groups: [[Span]] = []
        for var span in spans {
            guard let previous = groups.last?.last else {
                groups.append([span])
                continue
            }
            let gap = previous.end + 1 < span.start ? Array(tokens[(previous.end + 1)..<span.start]) : []
            let gapWords = gap.map(\.text)
            let after = span.end + 1 < tokens.count ? tokens[span.end + 1] : nil
            let real = gapWords.filter { $0 != "," }
            // "20 to 30 dollars", "20-30 dollars", "between 20 and 30 dollars": one payment, two possible amounts.
            let isRange = (["to", "minus"].contains(gapWords.joined(separator: " ")) && previous.bare && !span.bare)
                || (gapWords == ["and"] && previous.start > 0 && tokens[previous.start - 1].isWord("between"))
            if isRange {
                span.amount.role = .correction
                groups[groups.count - 1].append(span)
                continue
            }
            if gapWords.isEmpty || (!real.isEmpty && real.count <= 4 && real.allSatisfy { correctionWords.contains($0) }) {
                span.amount.role = .correction
                groups[groups.count - 1].append(span)
                continue
            }
            if gapWords.suffix(3).contains(where: { partWords.contains($0) }) || (after.map { $0.isWord(in: partAfter) } ?? false) {
                span.amount.role = .part
                groups[groups.count - 1].append(span)
                continue
            }
            groups.append([span])
        }
        var segments: [Segment] = []
        var nextStart = 0
        var previousUnclear = false
        for (index, group) in groups.enumerated() {
            guard index + 1 < groups.count, let last = group.last, let following = groups[index + 1].first else {
                segments.append(Segment(start: nextStart, end: tokens.count - 1, spans: group, unclear: previousUnclear))
                break
            }
            var split: Int?
            if last.end + 1 < following.start {
                for k in stride(from: following.start - 1, through: last.end + 1, by: -1)
                where (tokens[k].kind == .word || tokens[k].kind == .separator) && splitters.contains(tokens[k].text) {
                    split = k
                    break
                }
            }
            if let split {
                segments.append(Segment(start: nextStart, end: split - 1, spans: group, unclear: previousUnclear))
                nextStart = split + 1
                previousUnclear = false
            } else {
                // No clear boundary: cut just before the next payment's verb (or amount), and say so.
                var k = following.start
                while k - 1 > last.end, tokens[k - 1].isWord(in: moneyVerbs.union(["i", "we", "my"])) { k -= 1 }
                segments.append(Segment(start: nextStart, end: k - 1, spans: group, unclear: true))
                nextStart = k
                previousUnclear = true
            }
        }
        let truncated = segments.count > maximumCandidates
        return (Array(segments.prefix(maximumCandidates)), truncated)
    }

    // MARK: Candidates

    private static func build(_ tokens: [VoiceToken], _ segments: [Segment], context: VoiceParseContext) -> [VoiceCandidate] {
        guard let first = segments.first else { return [] }
        let now = context.now
        let calendar = context.calendar
        let leadEnd = (first.spans.first?.start ?? 0) - 1
        let leadDate = leadEnd >= first.start ? VoiceDates.read(tokens, from: first.start, to: leadEnd, now: now, calendar: calendar) : nil
        let leadAccounts = leadEnd >= first.start ? accountPhrases(tokens, first.start, leadEnd) : VoiceAccountPhrases()
        let firstVerb = VoiceText.firstPhrase(in: VoiceText.normalized(tokens, first.start, first.end), pastVerbs)
        let explicitCurrency = segments.flatMap(\.spans).first { !$0.bare && $0.currency != nil }
        let dates = segments.map { VoiceDates.read(tokens, from: $0.start, to: $0.end, now: now, calendar: calendar) }

        var candidates: [VoiceCandidate] = []
        for (index, s) in segments.enumerated() {
            let text = VoiceText.normalized(tokens, s.start, s.end)
            let ownVerb = VoiceText.firstPhrase(in: text, pastVerbs + plannedPhrases) != nil
                || (text.split(separator: " ").first.map { imperativeStarts.contains(String($0)) } ?? false)
            let inherited = index > 0 && !ownVerb ? firstVerb : nil
            var reading = classify(text, hasAmount: !s.spans.isEmpty, inheritedVerb: inherited)
            if reading.event == nil, index > 0, let firstEvent = candidates.first?.extraction.event {
                let clear = !s.unclear && firstEvent.state == .clearlyDetected
                let reason = clear ? "\(quoted(inherited ?? "")) at the start applies to each payment"
                    : "Uses \(quoted(inherited ?? "")) from earlier in the sentence. Check the type."
                if let value = firstEvent.value {
                    reading.event = clear ? CaptureField.detected(value, reasons: [reason]) : CaptureField.confirm(value, reasons: [reason])
                } else {
                    reading.event = .notFound("Choose what this is.")
                }
            }
            let eventField = reading.event ?? .notFound("Choose what this is.")

            // Amount and currency
            let amounts = s.spans.map(\.amount)
            let main = s.spans.first
            let currencySource = s.spans.first { !$0.bare } ?? main
            var currencyField: CaptureField<String>
            if let currencySource, !currencySource.bare, let mention = currencySource.currency {
                currencyField = resolveCurrency(mention, defaultCurrency: context.defaultCurrency)
            } else if let explicitCurrency, let mention = explicitCurrency.currency {
                let resolved = resolveCurrency(mention, defaultCurrency: context.defaultCurrency)
                let code = resolved.value ?? context.defaultCurrency
                currencyField = .confirm(code, reasons: ["No currency was said with \(quoted(main?.amount.spoken ?? "it")); \(code) from \(quoted(explicitCurrency.amount.spoken)) is suggested."])
            } else {
                currencyField = .confirm(context.defaultCurrency, reasons: ["No currency was said, so your default (\(context.defaultCurrency)) is suggested. Confirm or change it."])
            }
            let code = currencyField.value ?? context.defaultCurrency
            let amountEvidence: CaptureField<CaptureAmountChoice>
            if amounts.isEmpty {
                amountEvidence = .notFound("No amount was heard. Enter it.")
            } else if currencyField.value == nil, amounts.contains(where: { $0.unsupportedCurrency != nil }) {
                amountEvidence = CaptureField(value: nil, state: .notFound,
                                              reasons: ["Heard \(quoted(amounts[0].spoken)), but its currency isn't read here. Choose the currency, then enter the amount."])
            } else {
                amountEvidence = amountField(amounts, currency: code)
            }

            // Date
            var dateField: CaptureField<Date>
            var dateIsFuture = false
            if let own = dates[index] {
                dateField = own.field
                dateIsFuture = own.isFuture
            } else if index > 0, let leadDate {
                var shared = leadDate.field
                shared.reasons = ["\(quoted(leadDate.said)) was said at the start, for every payment"]
                dateField = shared
                dateIsFuture = leadDate.isFuture
            } else if let other = dates[(index + 1)...].compactMap({ $0 }).first ?? dates[..<index].compactMap({ $0 }).last, let value = other.field.value {
                let when = dates[(index + 1)...].contains { $0 != nil } ? "later" : "earlier"
                dateField = .confirm(value, reasons: ["\(quoted(other.said)) was said \(when) in the sentence. Check it applies to this payment too."])
                dateIsFuture = other.isFuture
            } else if let day = context.selectedDay {
                dateField = .detected(calendar.isDate(day, inSameDayAs: now) ? now : day, reasons: [context.selectedDayReason])
            } else {
                dateField = .confirm(now, reasons: ["No day was said, so today is suggested. Confirm or change it."])
            }

            // Status
            var statusField = reading.status
            if dateIsFuture {
                if statusField.value == .completed, statusField.state == .clearlyDetected {
                    statusField = .confirm(.completed, reasons: statusField.reasons + ["The day is after today. Confirm it already happened."])
                } else if statusField.value == .completed {
                    statusField = .detected(.planned, reasons: ["The day is after today, so it's taken as a plan."])
                }
            }

            // Names, accounts, category words
            var accounts = accountPhrases(tokens, s.start, s.end)
            if accounts.isEmpty, index > 0 { accounts = leadAccounts }
            if eventField.value == .cardRepayment {
                // "Paid 200 dollars on my Visa card bill": the card being paid, not the way of paying.
                if accounts.destination == nil, let said = accounts.method, let bill = said.split(separator: " ").last,
                   billWords.contains(String(bill)) {
                    accounts.destination = said
                    accounts.method = nil
                }
                if accounts.destination == nil, let card = paidTowardCard(text) {
                    accounts.destination = card.split(separator: " ").filter { !["my", "our", "the", "a"].contains($0) }.joined(separator: " ")
                }
                if let said = accounts.destination {
                    let words = said.split(separator: " ").map(String.init)
                    let card = words.prefix { !billWords.contains($0) }
                    if !card.isEmpty { accounts.destination = card.joined(separator: " ") }
                }
            } else if eventField.value == .internalTransfer, VoiceText.firstPhrase(in: text, withdrawalPhrases) != nil {
                // Cash taken out goes to the user's cash.
                accounts.destination = "cash"
                accounts.method = nil
            }
            var names = readNames(tokens, s, event: eventField.value, text: text)
            if names.name == nil, eventField.value == .income || eventField.value == .refund, let by = accounts.method, text.contains(" by \(by) ") {
                // "Reimbursed by work": who paid, not how.
                accounts.method = nil
                names.name = by.prefix(1).uppercased() + by.dropFirst()
                names.role = .sender
                names.evidence = "by \(by)"
            }
            var counterparty: CaptureField<String> = .notFound("No name was said.")
            if let name = names.name { counterparty = .detected(name, reasons: ["You said \(quoted(names.evidence ?? name))"]) }
            let methodHint: CaptureField<String> = accounts.method.map { .detected($0, reasons: ["You said \(quoted($0))"]) }
                ?? .notFound("No payment method was said.")
            let hint = categoryHint(description: names.description, name: names.name, event: eventField.value, text: text)

            var notices: [String] = []
            if s.unclear { notices.append("This part of the sentence couldn't be split cleanly. Check which words belong to this payment.") }
            if reading.isImperative { notices.append("TallySeam never makes payments. It only records ones that already happened.") }

            let direction: CaptureDirection = switch eventField.value {
            case .income?, .refund?: .moneyIn
            case .expense?, .familySupport?, .cardRepayment?, .internalTransfer?, .externalTransfer?: .moneyOut
            default: .unknown
            }
            let extraction = CaptureExtraction(
                amount: amountEvidence, amountCandidates: [], components: [], currency: currencyField, date: dateField,
                time: .notFound("No time was said."), status: statusField, event: eventField, direction: direction,
                counterparty: counterparty, counterpartyRole: names.name == nil ? nil : names.role, accountLastFour: [],
                paymentMethodHint: methodHint, reference: nil, formats: [], rows: [], notices: notices, lineCount: 0,
                source: context.source, spokenAmounts: amounts)
            let spoken = tokens[s.start...max(s.start, min(s.end, tokens.count - 1))].map(\.raw).filter { !$0.isEmpty }.joined(separator: " ")
            candidates.append(VoiceCandidate(position: index + 1, extraction: extraction, spokenText: spoken, itemDescription: names.description,
                                             categoryHint: hint, accounts: accounts, segmentationUnclear: s.unclear,
                                             recurring: recurringHint(text, event: eventField.value)))
        }
        return candidates
    }

    private static func resolveCurrency(_ c: CurrencyMention, defaultCurrency: String) -> CaptureField<String> {
        if let unsupported = c.unsupported {
            return .notFound("You said \(quoted(c.said)) (\(unsupported)). Voice entry reads US, Canadian and Australian dollars, rupees, euros, pounds, yen and Kuwaiti dinars. Choose the currency.")
        }
        if let code = c.code { return .detected(code, reasons: ["You said \(quoted(c.said))"]) }
        let family = c.family
        if family.contains(defaultCurrency) {
            let reason = family.count == 1 ? "You said \(quoted(c.said))" : "You said \(quoted(c.said)), and your default currency is \(defaultCurrency)"
            return .detected(defaultCurrency, reasons: [reason])
        }
        if family == ["KWD"] {
            return .confirm("KWD", reasons: ["You said \(quoted(c.said)). Kuwaiti dinars are suggested. Confirm or change."])
        }
        guard let first = family.first else {
            return .confirm(defaultCurrency, reasons: ["No currency was said, so your default (\(defaultCurrency)) is suggested. Confirm or change it."])
        }
        if family.count == 1 { return .detected(first, reasons: ["You said \(quoted(c.said))"]) }
        return .confirm(first, reasons: ["You said \(quoted(c.said)), which more than one currency uses. \(first) is suggested."],
                        options: family.filter { ScreenshotCurrencies.supported.contains($0) })
    }

    /// The amount field for the spoken amounts in `code`. Used again if the user changes the currency.
    static func amountField(_ amounts: [VoiceSpokenAmount], currency code: String) -> CaptureField<CaptureAmountChoice> {
        guard let main = amounts.first else { return .notFound("No amount was heard. Enter it.") }
        let heard = "Heard \(quoted(main.spoken))"
        if amounts.count > 1 {
            var unique: [CaptureAmountChoice] = []
            for a in amounts {
                guard let value = a.minorUnits(in: code).value, !unique.contains(where: { $0.minorUnits == value }) else { continue }
                unique.append(CaptureAmountChoice(minorUnits: value, label: "Heard \(quoted(a.spoken))", printed: a.spoken))
            }
            let list = amounts.map { quoted($0.spoken) }.joined(separator: ", ")
            if unique.count > 1 {
                let reasons = ["More than one amount was said: \(list). Choose one or enter it."]
                return amounts.contains { $0.role == .correction } ? .conflicting(unique, reasons: reasons) : .multiple(unique, reasons: reasons)
            }
            if let only = unique.first { return .confirm(only, reasons: ["More than one amount was said: \(list). Check the amount."]) }
        }
        let read = main.minorUnits(in: code)
        guard let value = read.value else {
            return CaptureField(value: nil, state: .needsConfirmation, reasons: ["\(heard). \(read.problem ?? "Enter the amount.")"])
        }
        let choice = CaptureAmountChoice(minorUnits: value, label: heard, printed: main.spoken)
        if main.needsCheck {
            return .confirm(choice, reasons: [heard, "No currency or word like \(quoted("spent")) came with it. Check that this number is the amount."])
        }
        if main.isApproximate {
            return .confirm(choice, reasons: [heard, "It was said as a rough figure. Enter the exact amount, or confirm this one."])
        }
        return .detected(choice, reasons: [heard])
    }

    // MARK: Status and type

    private struct Reading {
        var event: CaptureField<CaptureEventKind>?
        var status: CaptureField<CapturePaymentStatus>
        var isImperative = false
    }

    private static func classify(_ text: String, hasAmount: Bool, inheritedVerb: String?) -> Reading {
        func phrase(_ list: [String]) -> String? { VoiceText.firstPhrase(in: text, list) }
        let firstWord = text.split(separator: " ").first.map(String.init) ?? ""

        var status: CaptureField<CapturePaymentStatus>
        var isImperative = false
        let ordered: [(CapturePaymentStatus, [String])] = [(.failed, failedPhrases), (.cancelled, cancelledPhrases), (.reversed, reversedPhrases),
                                                           (.requested, requestedPhrases), (.pending, pendingPhrases),
                                                           (.scheduled, scheduledPhrases), (.planned, plannedPhrases)]
        if let hit = ordered.lazy.compactMap({ entry in phrase(entry.1).map { (entry.0, $0) } }).first {
            status = .detected(hit.0, reasons: ["You said \(quoted(hit.1))"])
        } else if imperativeStarts.contains(firstWord) {
            isImperative = true
            status = CaptureField(value: .unknown, state: .needsConfirmation,
                                  reasons: ["\(quoted(firstWord.prefix(1).uppercased() + firstWord.dropFirst() + " …")) sounds like something to do, not something done. If it already happened, choose It Went Through."])
        } else if let verb = phrase(pastVerbs) {
            status = .detected(.completed, reasons: ["Said as done: \(quoted(verb))"])
        } else if let inheritedVerb {
            status = .detected(.completed, reasons: ["Uses \(quoted(inheritedVerb)) from earlier in the sentence"])
        } else {
            status = .confirm(.completed, reasons: ["Nothing said whether it already happened. Confirm it did."])
        }

        var event: CaptureField<CaptureEventKind>?
        if status.value == .requested {
            event = .detected(.paymentRequest, reasons: status.reasons)
        } else if let p = phrase(taxRefundPhrases) {
            event = .detected(.income, reasons: ["You said \(quoted(p))"])
        } else if let p = phrase(refundPhrases) {
            event = .detected(.refund, reasons: ["You said \(quoted(p))"])
        } else if let p = phrase(cardRepaymentPhrases) {
            event = .detected(.cardRepayment, reasons: ["You said \(quoted(p))"])
        } else if let card = paidTowardCard(text) {
            event = .detected(.cardRepayment, reasons: ["You said you paid \(quoted(card))"])
        } else if let brand = cardBrands.first(where: { b in
            ["bill", "balance", "payment"].contains { text.contains(" \(b) \($0) ") || text.contains(" \(b) card \($0) ") }
                || ["paid my", "paid off my", "toward my", "towards my"].contains { text.contains(" \($0) \(b) ") }
        }) {
            event = .detected(.cardRepayment, reasons: ["You said \(quoted(brand)) with a bill or a payment toward it"])
        } else {
            let family = familyWords.first { f in
                familyVerbs.contains { v in
                    (text.contains(" to my \(f) ") || text.contains(" to \(f) ")) && text.contains(" \(v) ") || text.contains(" \(v) my \(f) ")
                }
            }
            let fromFamily = familyWords.first { text.contains(" from my \($0) ") }
            let ownDestination = ownAccountWords.lazy.flatMap { w in ["to my \(w)", "into my \(w)", "to \(w)", "into \(w)"] }
                .first { text.contains(" \($0) ") }
                ?? ["to my own", "between my accounts", "between accounts"].first { text.contains(" \($0) ") }
            let transferVerb = phrase(transferVerbs)
            let fromOwn = ownAccountWords.first { text.contains(" from my \($0) ") || text.contains(" from \($0) ") }
            if let p = phrase(loanPhrases) {
                event = .notFound("You said \(quoted(p)). Money borrowed or lent is neither spending nor income. Keep track of it in Loans & Debts, or choose what this is.")
            } else if let p = phrase(withdrawalPhrases), text.contains(" cash ") || text.contains(" atm ") || p == "withdrew" || fromOwn != nil {
                event = .confirm(.internalTransfer, reasons: ["You said \(quoted(p)). Taking out cash moves your own money, so it isn't counted as spending. Change it if it was something else."])
            } else if let p = phrase(paidToMePhrases) {
                event = .confirm(.income, reasons: ["You said \(quoted(p)), so it's suggested as income. Change it if it was a refund or money paid back to you."])
            } else if let family {
                event = .confirm(.familySupport, reasons: ["Money sent to your \(family) is suggested as family support, recorded as an expense. It's never a transfer between your own accounts."])
            } else if let ownDestination, let transferVerb {
                event = .detected(.internalTransfer, reasons: ["You said \(quoted("\(transferVerb) … \(ownDestination)"))"])
            } else if let fromOwn, let v = phrase(incomeVerbs), phrase(strongIncome) == nil {
                event = .confirm(.internalTransfer, reasons: ["You said \(quoted("\(v) … from \(fromOwn)")). Money from your own account isn't income. Change it if it was something else."])
            } else if let fromFamily, phrase(incomeVerbs) != nil {
                event = .confirm(.income, reasons: ["Money from your \(fromFamily) is suggested as income. Change it if it was something else."])
            } else if let p = phrase(strongIncome) {
                event = .detected(.income, reasons: ["You said \(quoted(p))"])
            } else if let v = phrase(incomeVerbs), phrase(["spent", "paid", "bought"]) == nil {
                event = .confirm(.income, reasons: ["Money you \(quoted(v)) is suggested as income. Change it if it was a refund or a transfer from your own account."])
            } else if phrase(["sent", "send", "transferred", "wired"]) != nil, text.contains(" to ") {
                event = .confirm(.externalTransfer, reasons: ["A payment to someone. Choose expense, or a transfer only if it moved between your own accounts."])
            } else if let p = phrase(["paid back", "repaid"]) {
                event = .confirm(.expense, reasons: ["You said \(quoted(p)). It's suggested as an expense. If it settles a debt you track, record it in Loans & Debts instead."])
            } else if text.contains(" loan "), phrase(["paid", "paid off", "pay"]) != nil {
                event = .confirm(.expense, reasons: ["You said \(quoted("loan")). It's suggested as an expense. If you track the loan, record the payment in Loans & Debts so its balance goes down."])
            } else if phrase(["paid #", "paid #cur"]) != nil, text.contains(" to "), !text.contains(" for ") {
                event = .confirm(.expense, reasons: ["Paid to someone: suggested as an expense. Change it if the money moved between your own accounts."])
            } else if let p = phrase(expenseWords) {
                let reason = ["was", "were", "came to"].contains(p) ? "\(quoted(p)) describes a cost" : "You said \(quoted(p))"
                event = .detected(.expense, reasons: [reason])
            } else if inheritedVerb != nil {
                event = nil
            } else if hasAmount {
                event = .confirm(.expense, reasons: ["No word like \(quoted("spent")) or \(quoted("paid")) was said, so it's suggested as an expense."])
            } else {
                event = .notFound("Choose what this is.")
            }
        }
        return Reading(event: event, status: status, isImperative: isImperative)
    }

    // MARK: Names and accounts

    /// "paid my Chase credit card", "paid off the Amex card", "pay my card": a payment toward a card, not a purchase
    /// with it ("paid for lunch with my card" doesn't match). Returns the card words as said.
    static func paidTowardCard(_ text: String) -> String? {
        let words = text.split(separator: " ").map(String.init)
        let breaks: Set<String> = ["with", "using", "on", "by", "via", "for", "at", "to", "from", "#", "#cur", "|", "and", "in"]
        for (i, w) in words.enumerated() where ["paid", "pay", "paying", "pays"].contains(w) {
            var k = i + 1
            if k < words.count, words[k] == "off" { k += 1 }
            guard k < words.count, ["my", "the", "our"].contains(words[k]) else { continue }
            k += 1
            var between: [String] = []
            while k < words.count, between.count <= 3 {
                let x = words[k]
                if x == "card" { return (between + ["card"]).joined(separator: " ") }
                if breaks.contains(x) { break }
                between.append(x)
                k += 1
            }
        }
        return nil
    }

    private static func collectName(_ tokens: [VoiceToken], from i: Int, to end: Int) -> [VoiceToken] {
        var words: [VoiceToken] = []
        var k = i
        while k <= end, k < tokens.count, tokens[k].kind == .word, words.count < 5 {
            let w = tokens[k].text
            if ["the", "a", "an"].contains(w) && words.isEmpty {
                k += 1
                continue
            }
            // "the water bill"
            if w == "bill", !words.isEmpty, words.last?.text != "card" {
                words.append(tokens[k])
                break
            }
            if nameStops.contains(w) { break }
            words.append(tokens[k])
            k += 1
        }
        return words
    }

    /// Words said without "for", "on" or "at": "paid the rent 1500 dollars", "coffee 5 dollars", "Amazon refunded me 30
    /// dollars", "received 2500 dollars salary". `isPayer`: it's who gave or charged the money.
    private static func looseWords(_ tokens: [VoiceToken], _ s: Segment) -> (words: [VoiceToken], isPayer: Bool)? {
        let amountStart = s.spans.first?.start ?? s.end + 1
        var k = s.start
        var sawVerb = false
        while k < amountStart, tokens[k].kind == .separator || tokens[k].isWord(in: leadSkips) || tokens[k].isWord(in: leadVerbs) {
            if tokens[k].isWord(in: leadVerbs) { sawVerb = true }
            k += 1
        }
        if k < amountStart, tokens[k].kind == .word, !tokens[k].isWord(in: secretWords) {
            var words: [VoiceToken] = []
            while k < amountStart, tokens[k].kind == .word, words.count < 4 {
                let w = tokens[k].text
                if w == "bill", !words.isEmpty {
                    words.append(tokens[k])
                    k += 1
                    break
                }
                if nameStops.contains(w) || leadVerbs.contains(w) || ["charged", "reimbursed", "cost", "costs"].contains(w) || currencyWords[w] != nil { break }
                words.append(tokens[k])
                k += 1
            }
            let gaveIt = !sawVerb && k + 1 < tokens.count && tokens[k].isWord("refunded", "charged", "reimbursed", "paid", "sent", "gave")
                && (tokens[k + 1].isWord("me", "us") || k + 1 == amountStart)
            let first = words.first?.text ?? ""
            let known = words.contains { thingWords.contains($0.text) || ["bill", "subscription", "membership", "fee", "fees"].contains($0.text) }
            let isThing = sawVerb || gaveIt || known || !(looseVerbs.contains(first) || first.hasSuffix("ed"))
            if !words.isEmpty, isThing, !words.allSatisfy({ genericWords.contains($0.text) }) { return (words, gaveIt) }
        }
        guard let last = s.spans.last else { return nil }
        k = last.end + 1
        var afterIn = false
        while k <= s.end, tokens[k].isWord("worth", "of", "in", "a", "an", "the", "my", "our", "some") {
            if tokens[k].isWord("in") { afterIn = true }
            k += 1
        }
        let words = collectName(tokens, from: k, to: s.end)
        guard !words.isEmpty, !words.contains(where: { genericWords.contains($0.text) || leadVerbs.contains($0.text) }),
              !afterIn || words.contains(where: { thingWords.contains($0.text) }) else { return nil }
        return (words, false)
    }

    /// "for 3 pizzas", "bought 2 tickets": the count is part of what was bought, never an amount.
    private static func countedThing(_ tokens: [VoiceToken], at k: Int, in s: Segment) -> String? {
        guard k + 1 <= s.end, tokens[k].kind == .number, !s.spans.contains(where: { $0.start...$0.end ~= k }),
              tokens[k + 1].kind == .word, !notAmountAfter.contains(tokens[k + 1].text) else { return nil }
        let words = collectName(tokens, from: k + 1, to: s.end)
        return words.isEmpty ? nil : "\(tokens[k].raw) \(VoiceText.titled(words))"
    }

    private static func phraseAfter(_ tokens: [VoiceToken], from k: Int, to end: Int, maximum: Int = 4) -> [VoiceToken] {
        var words: [VoiceToken] = []
        var j = k
        let stops: Set<String> = Set(["on", "for", "at", "from", "to", "into", "toward", "towards", "today", "yesterday", "last", "this", "and",
                                      "but", "ago", "so", "because"]).union(VoiceText.weekdays.keys).union(VoiceText.months.keys)
        while j <= end, j < tokens.count, tokens[j].kind == .word, words.count < maximum {
            let x = tokens[j].text
            if stops.contains(x) || (j > k && currencyWords[x] != nil) { break }
            words.append(tokens[j])
            j += 1
        }
        return words
    }

    /// Every word of the category lists, on its own.
    private static let thingWords: Set<String> = Set(categoryWords.flatMap(\.words).flatMap { $0.split(separator: " ").map(String.init) })
        .subtracting(["out", "side", "take", "back"])
    private static let billWords: Set<String> = ["bill", "bills", "balance", "statement", "payment"]

    private static func recurringHint(_ text: String, event: CaptureEventKind?) -> VoiceRecurringHint? {
        guard event == .expense else { return nil }
        let subscription = ["subscription", "subscriptions", "membership", "a month", "per month", "every month", "monthly", "a year", "per year",
                            "yearly", "annual", "annually", "renewed", "subscribed"]
        if VoiceText.firstPhrase(in: text, ["bill", "bills", "rent", "mortgage", "electricity", "utilities", "insurance"]) != nil { return .bill }
        return VoiceText.firstPhrase(in: text, subscription) != nil ? .subscription : nil
    }

    private static func plain(_ words: [VoiceToken]) -> String {
        words.map(\.text).filter { !["my", "our", "the", "a"].contains($0) }.joined(separator: " ")
    }

    static func accountPhrases(_ tokens: [VoiceToken], _ s: Int, _ e: Int) -> VoiceAccountPhrases {
        var out = VoiceAccountPhrases()
        guard s <= e else { return out }
        let methodWords: Set<String> = ["with", "using", "via", "by"]
        let familySet = Set(familyWords)
        let ownSet = Set(ownAccountWords)
        for k in s...e where tokens[k].kind == .word {
            let x = tokens[k].text
            let next = k + 1 < tokens.count ? tokens[k + 1] : nil
            let nextTwo = next.map { n in k + 2 < tokens.count && tokens[k + 2].kind == .word ? "\(n.text) \(tokens[k + 2].text)" : n.text } ?? ""
            if ["on", "via", "through", "with", "using"].contains(x), next?.kind == .word, out.method == nil,
               peerApps.contains(where: { nextTwo.hasPrefix($0) }) {
                out.method = plain(phraseAfter(tokens, from: k + 1, to: e, maximum: 2))
            } else if methodWords.contains(x), next?.kind == .word, out.method == nil {
                let words = phraseAfter(tokens, from: k + 1, to: e)
                let first = words.first { !["a", "an", "the", "my", "our", "some"].contains($0.text) }?.text
                // "Lunch with Priya" is company, not a way of paying; "lunch with my card" is.
                let isCompany = x == "with" && k > s && tokens[k - 1].isWord(in: mealWords) && next?.isWord("my", "the", "a", "our") != true
                    && !words.contains { $0.isWord(in: ["card", "cash", "account", "credit", "debit", "pay"]) } && !cardBrands.contains(plain(words))
                if let first, !notMethodWords.contains(first), !familySet.contains(first), !isCompany { out.method = plain(words) }
            } else if x == "on", next?.isWord("my") == true, out.method == nil {
                let words = phraseAfter(tokens, from: k + 1, to: e)
                if !words.isEmpty { out.method = plain(words) }
            } else if (x == "in" || x == "paid") && next?.isWord("cash") == true && !(k + 2 < tokens.count && tokens[k + 2].isWord("app")) {
                out.method = "cash"
            } else if x == "cash", out.method == nil, k > s, next?.isWord("app", "back", "advance", "prize", "out") != true,
                      tokens[k - 1].kind == .number || tokens[k - 1].kind == .word && currencyWords[tokens[k - 1].text] != nil {
                // "Paid 40 dollars cash"
                out.method = "cash"
            } else if x == "from", out.source == nil, next?.isWord("my", "our") == true || (next.map { ownSet.contains($0.text) } ?? false) {
                let words = phraseAfter(tokens, from: k + 1, to: e)
                if !words.isEmpty, !words.contains(where: { familySet.contains($0.text) }) { out.source = plain(words) }
            } else if ["to", "into", "toward", "towards", "off"].contains(x), out.destination == nil,
                      next?.isWord("my", "our") == true || (next.map { ownSet.contains($0.text) } ?? false) {
                let words = phraseAfter(tokens, from: k + 1, to: e)
                if !words.isEmpty, !words.contains(where: { familySet.contains($0.text) }) { out.destination = plain(words) }
            }
        }
        return out
    }

    private static func readNames(_ tokens: [VoiceToken], _ s: Segment, event: CaptureEventKind?, text: String)
        -> (name: String?, role: CaptureCounterpartyRole, evidence: String?, description: String?) {
        var name: String?
        var role = CaptureCounterpartyRole.merchant
        var evidence: String?
        var description: String?
        var who: String?
        let ownSet = Set(ownAccountWords)
        guard s.start <= s.end else { return (nil, role, nil, nil) }
        for k in s.start...s.end where tokens[k].kind == .word {
            let x = tokens[k].text
            let next = k + 1 < tokens.count ? tokens[k + 1] : nil
            if x == "at", name == nil {
                let words = collectName(tokens, from: k + 1, to: s.end)
                if !words.isEmpty { name = VoiceText.titled(words); role = .merchant; evidence = "at \(words.map(\.raw).joined(separator: " "))" }
            } else if x == "from", name == nil, event == .income || next?.isWord("my", "our") != true, !(next.map { ownSet.contains($0.text) } ?? false) {
                let isMine = next?.isWord("my", "our") == true
                let words = collectName(tokens, from: isMine ? k + 2 : k + 1, to: s.end)
                // "from my savings card" is an account; "from my boss" is a name.
                let isAccount = isMine && (words.contains { ownSet.contains($0.text) || notPeopleWords.contains($0.text) }
                    || tokens[min(k + 2 + words.count, tokens.count - 1)].isWord(in: notPeopleWords))
                if !words.isEmpty, !isAccount {
                    name = VoiceText.titled(words)
                    role = event == .income || event == .externalTransfer ? .sender : .merchant
                    evidence = "from \(words.map(\.raw).joined(separator: " "))"
                }
            } else if x == "to", name == nil,
                      event.map({ [CaptureEventKind.externalTransfer, .familySupport, .expense, .paymentRequest].contains($0) }) ?? false
                      || (event == nil && VoiceText.firstPhrase(in: text, loanPhrases) != nil) || (event == .refund && text.contains(" returned ")) {
                let nk = k + 1
                if nk < tokens.count, tokens[nk].isWord("my", "our") { continue }
                if nk < tokens.count, tokens[nk].isWord(in: baseVerbs) { continue }
                let words = collectName(tokens, from: nk, to: s.end)
                if !words.isEmpty, !words.contains(where: { ownSet.contains($0.text) }) {
                    name = VoiceText.titled(words)
                    role = event == .refund ? .merchant : .recipient
                    evidence = "to \(words.map(\.raw).joined(separator: " "))"
                }
            } else if ["on", "for", "as"].contains(x), description == nil {
                var nk = k + 1
                if nk < tokens.count, tokens[nk].isWord("my", "our", "a", "an", "the", "some") { nk += 1 }
                // "on my Visa card" is how it was paid.
                if x == "on" {
                    let said = phraseAfter(tokens, from: nk, to: s.end)
                    if said.contains(where: { $0.isWord("card") }) || cardBrands.contains(plain(said)) { continue }
                }
                if let counted = countedThing(tokens, at: nk, in: s) {
                    description = counted
                    continue
                }
                let words = collectName(tokens, from: nk, to: s.end)
                let joined = plain(words)
                // "for my son" says who, so what was paid for is looked for first.
                if x == "for", let first = words.first?.text, familyWords.contains(first) {
                    who = who ?? VoiceText.titled(words)
                } else if !words.isEmpty, !peerApps.contains(where: { joined.hasPrefix($0) }) { description = VoiceText.titled(words) }
            } else if ["bought", "buy", "purchased", "ordered"].contains(x), description == nil {
                var nk = k + 1
                if nk < tokens.count, tokens[nk].isWord("a", "an", "the", "some", "my") { nk += 1 }
                let words = collectName(tokens, from: nk, to: s.end)
                if let counted = countedThing(tokens, at: nk, in: s) {
                    description = counted
                } else if !words.isEmpty {
                    description = VoiceText.titled(words)
                }
            }
        }
        // "Coffee was five dollars"
        if description == nil, name == nil {
            for k in s.start...s.end where k > s.start && tokens[k].isWord("was", "cost", "costs", "came", "were") {
                let before = tokens[s.start..<k].filter { $0.kind == .word && !["the", "my", "our", "a", "an", "i", "and", "then", "also", "so"].contains($0.text) }
                if !before.isEmpty, before.count <= 4, !before.contains(where: { nameStops.contains($0.text) || pastVerbs.contains($0.text) }) {
                    description = VoiceText.titled(Array(before))
                }
                break
            }
        }
        if event == .internalTransfer, VoiceText.firstPhrase(in: text, withdrawalPhrases) != nil {
            return (nil, role, nil, "Cash Withdrawal")
        }
        let movesOwnMoney = [CaptureEventKind.internalTransfer, .cardRepayment, .familySupport].contains { $0 == event }
        if description == nil, !movesOwnMoney, let loose = looseWords(tokens, s) {
            if loose.isPayer, name == nil {
                name = VoiceText.titled(loose.words)
                role = event == .income ? .sender : .merchant
                evidence = loose.words.map(\.raw).joined(separator: " ")
            } else if !loose.isPayer {
                description = VoiceText.titled(loose.words)
            }
        }
        if description == nil { description = who }
        if event == .familySupport, name == nil, let word = familyWords.first(where: { text.contains(" my \($0) ") || text.contains(" to \($0) ") }) {
            name = word.prefix(1).uppercased() + word.dropFirst()
            role = .recipient
            evidence = "my \(word)"
        }
        return (name, role, evidence, description)
    }

    static func categoryHint(description: String?, name: String?, event: CaptureEventKind?, text: String) -> String? {
        let haystack = " \(MerchantName.normalize(description)) \(MerchantName.normalize(name)) "
        if event == .familySupport { return "Family" }
        if let found = categoryWords.first(where: { entry in entry.words.contains { haystack.contains(" \($0) ") } })?.category { return found }
        // "Received my salary": income words anywhere in this payment's words.
        guard event == .income else { return nil }
        let incomeCategories: Set<String> = ["Salary", "Freelance", "Interest", "Reimbursement"]
        return categoryWords.first { entry in incomeCategories.contains(entry.category) && entry.words.contains { text.contains(" \($0) ") } }?.category
    }
}
