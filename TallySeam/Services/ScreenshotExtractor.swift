import Foundation

// Momentum Phase 8: deterministic rules that read a financial screenshot. Fixed phrase lists and
// positions only: no model decides an amount, currency, status, account or type, and text in the
// screenshot can't change these rules. Values are never invented: what isn't printed is "Not found".

enum ScreenshotExtractor {
    /// A screenshot with this many separate amount rows is a list (activity feed, statement view).
    static let minimumRowsForList = 3
    static let maximumRows = 20

    static func extract(lines raw: [ScreenshotTextLine], defaultCurrency: String, now: Date, calendar: Calendar) -> CaptureExtraction {
        let cleaned = ScreenshotTextRules.clean(raw)
        // A line that reads like an instruction is kept in place (positions still line up) but no rule reads
        // its words: it can't set an amount, a status, a type or a name.
        let lines = cleaned.lines.enumerated().map { i, line -> ScreenshotTextLine in
            guard cleaned.instructionLineIndexes.contains(i) else { return line }
            var blank = line
            blank.text = ""
            return blank
        }
        let norm = lines.map { ScreenshotTextRules.normalized($0.text) }

        let formats = ScreenshotFormat.allCases.filter { f in norm.contains { ScreenshotTextRules.contains($0, f.phrases) } }
        let status = readStatus(norm)
        let candidates = readAmounts(lines, norm)
        let direction = readDirection(norm, candidates: candidates)
        let looksLikeReceipt = candidates.contains { $0.role == .total } && candidates.contains { $0.role.isComponent }
        let event = classify(norm, direction: direction, status: status.value, formats: formats, looksLikeReceipt: looksLikeReceipt)
        let dateReadings = readDates(lines, norm, now: now, calendar: calendar)
        let rows = readRows(lines, candidates, norm: norm, dates: dateReadings)
        let currency = readCurrency(candidates, lines: lines, norm: norm, formats: formats, defaultCurrency: defaultCurrency, event: event.value)
        let code = currency.value ?? currency.options.first ?? defaultCurrency
        let selection = selectAmount(candidates, currency: code, event: event.value, rows: rows)
        let date = chooseDate(dateReadings, status: status.value, now: now, calendar: calendar)
        let time = readTime(lines, preferredLine: dateReadings.first(where: \.labelled)?.lineIndex ?? dateReadings.first?.lineIndex)
        let names = readCounterparty(lines, norm, instructionLines: cleaned.instructionLineIndexes, formats: formats,
                                     heroLine: candidates.first(where: \.isHero)?.lineIndex)

        var notices: [String] = []
        if cleaned.droppedSecretLines > 0 {
            notices.append("A line with a one-time code, password or PIN was ignored and isn't kept.")
        }
        if !cleaned.instructionLineIndexes.isEmpty {
            notices.append("Some text read like instructions and was ignored. Text in a screenshot can't change how TallySeam works.")
        }
        if let f = formats.first {
            notices.append("The layout looks like \(f.displayName). TallySeam only reads the text in the image; it doesn't connect to \(f.displayName).")
        }
        if rows.count >= minimumRowsForList {
            notices.append("This screenshot lists \(rows.count) transactions. Check them against the image before you record them.")
        }

        return CaptureExtraction(
            amount: selection.field, amountCandidates: candidates, components: selection.components, currency: currency, date: date,
            time: time, status: status, event: event, direction: direction, counterparty: names.field, counterpartyRole: names.role,
            accountLastFour: readLastFour(lines), paymentMethodHint: readPaymentMethodHint(norm), reference: readReference(lines),
            formats: formats, rows: rows, notices: notices, lineCount: lines.count)
    }

    // MARK: Phrase helpers

    private static func says(_ norm: [String], _ phrases: [String]) -> String? {
        for line in norm {
            if let p = ScreenshotTextRules.firstMatch(line, phrases) { return p }
        }
        return nil
    }

    private static func quoted(_ phrase: String) -> String { "“\(phrase)”" }

    // MARK: Amounts

    /// Phrase lists in priority order: the first role whose phrase is on the line wins, so "Total due"
    /// is an amount due (not the payment) and "Available balance" is never the amount.
    static let roleRules: [(role: ScreenshotAmountRole, phrases: [String])] = [
        (.rewards, ["points", "pts", "miles", "cashback", "cash back", "reward", "rewards", "coins", "stars earned", "scratch card"]),
        (.exchangeRate, ["exchange rate", "fx rate", "conversion rate", "guaranteed rate", "rate"]),
        (.recipientGets, ["recipient gets", "recipient receives", "recipient will receive", "they receive", "they get", "they ll get",
                          "they will receive", "receiver gets", "payout amount", "amount received by recipient"]),
        (.balance, ["balance", "available", "avail bal", "available credit", "credit limit", "limit", "remaining", "spending limit",
                    "credit available"]),
        (.amountDue, ["minimum payment", "min payment", "minimum due", "min due", "amount due", "total due", "payment due", "due"]),
        (.shipping, ["shipping", "shipping handling", "delivery fee", "delivery charge", "postage"]),
        (.fee, ["fee", "fees", "transfer fee", "service fee", "convenience fee", "processing fee", "platform fee", "transaction fee", "charges"]),
        (.tax, ["tax", "taxes", "gst", "vat", "hst", "pst", "sales tax", "cgst", "sgst", "igst"]),
        (.tip, ["tip", "tips", "gratuity"]),
        (.discount, ["discount", "savings", "promo", "promotion", "coupon", "you saved"]),
        (.subtotal, ["subtotal", "sub total", "item subtotal", "items subtotal", "items", "item total", "merchandise", "order subtotal"]),
        (.total, ["total", "grand total", "order total", "total charged", "total paid", "amount paid", "total amount", "total debited",
                  "total cost", "you pay", "total to pay"]),
        (.transaction, ["amount", "you paid", "paid", "you sent", "sent", "you send", "you received", "received", "payment", "payment amount",
                        "transfer amount", "debited", "credited", "charged", "purchase", "refund", "refunded", "refund amount", "deposit",
                        "deposited", "requested", "requests", "salary", "spent", "withdrawal", "transfer"]),
    ]

    static func role(of normalizedLine: String, text: String, tokenCount: Int) -> ScreenshotAmountRole? {
        if tokenCount >= 2 && text.contains("=") { return .exchangeRate }
        for rule in roleRules where ScreenshotTextRules.contains(normalizedLine, rule.phrases) { return rule.role }
        return nil
    }

    static func readAmounts(_ lines: [ScreenshotTextLine], _ norm: [String]) -> [ScreenshotAmountCandidate] {
        let heights = lines.map(\.height).filter { $0 > 0 }.sorted()
        let median = heights.isEmpty ? 0 : heights[heights.count / 2]
        var result: [ScreenshotAmountCandidate] = []
        var labelAbove: (role: ScreenshotAmountRole, index: Int)?
        for (i, line) in lines.enumerated() {
            let tokens = ScreenshotMoneyScanner.tokens(in: line.text)
            let ownRole = role(of: norm[i], text: line.text, tokenCount: tokens.count)
            guard !tokens.isEmpty else {
                // A short label line ("Amount", "Total paid") names the amount on the line below it.
                if let r = ownRole, norm[i].split(separator: " ").count <= 4 { labelAbove = (r, i) } else { labelAbove = nil }
                continue
            }
            var lineRole = ownRole ?? .unlabeled
            // A line with a name of its own is a row of a list: the "Payment due" above it isn't about that row.
            if ownRole == nil, let label = labelAbove, label.index == i - 1, rowName(line.text).isEmpty { lineRole = label.role }
            labelAbove = nil
            let letters = line.text.filter(\.isLetter).count
            let isTall = median > 0 && line.height >= median * 1.6 && line.height >= 0.025
            for t in tokens {
                // A whole number with no currency, sign or decimals ("3 items", "Table 12") is an amount only
                // when it is alone on a labelled line ("Amount 500").
                let hasDecimals = (t.number.readings.first?.fractionDigits ?? 0) > 0
                if t.marker == nil && !hasDecimals && t.sign == .none && (lineRole == .unlabeled || tokens.count > 1) { continue }
                let hero = isTall && tokens.count == 1 && letters <= 12 && line.midY <= 0.7 && t.marker != nil
                    && !lineRole.isNeverTheAmount && !lineRole.isComponent && lineRole != .amountDue
                result.append(ScreenshotAmountCandidate(number: t.number, marker: t.marker, sign: t.sign, role: lineRole, lineIndex: i,
                                                        isHero: hero, printed: t.printed))
            }
        }
        // Only the tallest qualifies as the screen's main amount.
        let heroes = result.indices.filter { result[$0].isHero }
        if let tallest = heroes.max(by: { lines[result[$0].lineIndex].height < lines[result[$1].lineIndex].height }) {
            for k in heroes where k != tallest { result[k].isHero = false }
        }
        return result
    }

    static func isPrimary(_ c: ScreenshotAmountCandidate, event: CaptureEventKind?) -> Bool {
        if c.role.isNeverTheAmount || c.role.isComponent { return false }
        if c.isHero || c.role == .transaction || c.role == .total { return true }
        return c.role == .amountDue && event == .paymentRequest
    }

    private static func label(for c: ScreenshotAmountCandidate) -> String {
        if c.isHero { return "Largest amount on the screen" }
        switch c.role {
        case .total: return "Labelled as the total"
        case .amountDue: return "Requested amount"
        default: return "Labelled as the payment amount"
        }
    }

    /// Picks the payment amount in `currency`. Never a balance, limit, points, rate or the other side's
    /// amount; never a subtotal, tax, tip, discount or fee on its own; and never one of two values that
    /// disagree: then both are offered and nothing is chosen.
    static func selectAmount(_ candidates: [ScreenshotAmountCandidate], currency: String, event: CaptureEventKind?,
                             rows: [ScreenshotRowCandidate]) -> (field: CaptureField<CaptureAmountChoice>, components: [ScreenshotComponent]) {
        var components: [ScreenshotComponent] = []
        for c in candidates where c.role.isComponent {
            if let v = c.number.minorUnits(currencyCode: currency).values.first { components.append(ScreenshotComponent(role: c.role, minorUnits: v)) }
        }
        if rows.count == 1, let row = rows.first { return (rowAmount(row, currency: currency), components) }
        if rows.count >= minimumRowsForList {
            let options = rows.compactMap { r -> CaptureAmountChoice? in
                guard let v = r.amount.number.minorUnits(currencyCode: currency).values.first else { return nil }
                return CaptureAmountChoice(minorUnits: v, label: r.name, printed: r.amount.printed)
            }
            return (.multiple(options, reasons: ["This screenshot lists \(rows.count) transactions. They are never added together: each one is its own amount."]),
                    components)
        }

        let primary = candidates.filter { isPrimary($0, event: event) }
        var choices: [CaptureAmountChoice] = []
        var labelled = Set<Int64>(), heroOnly = Set<Int64>(), totals = Set<Int64>()
        var unusual = false, readTwoWays: ScreenshotAmountCandidate?
        var evidence: [Int64: [String]] = [:]
        for c in primary {
            let r = c.number.minorUnits(currencyCode: currency)
            if r.unusual { unusual = true }
            if r.values.count > 1 { readTwoWays = c }
            for v in r.values {
                if c.role == .unlabeled { heroOnly.insert(v) } else { labelled.insert(v) }
                if c.role == .total { totals.insert(v) }
                let why = label(for: c)
                if !(evidence[v] ?? []).contains(why) { evidence[v, default: []].append(why) }
                let named = "Labelled “\(c.role.label)”"
                if c.isHero, c.role != .unlabeled, !(evidence[v] ?? []).contains(named) { evidence[v, default: []].append(named) }
                if !choices.contains(where: { $0.minorUnits == v }) {
                    choices.append(CaptureAmountChoice(minorUnits: v, label: why, printed: c.printed))
                }
            }
        }

        let extras = components.filter { [.fee, .tax, .tip, .shipping].contains($0.role) }.map(\.minorUnits).reduce(0, +)
            - components.filter { $0.role == .discount }.map(\.minorUnits).reduce(0, +)
        let subtotal = components.first { $0.role == .subtotal }?.minorUnits

        if choices.count == 1, let only = choices.first {
            if let c = readTwoWays {
                let values = c.number.minorUnits(currencyCode: currency).values
                let opts = values.map { CaptureAmountChoice(minorUnits: $0, label: "Read from “\(c.printed)”", printed: c.printed) }
                return (.multiple(opts, reasons: ["“\(c.printed)” can be read two ways in \(currency). It isn't guessed."]), components)
            }
            var reasons = evidence[only.minorUnits] ?? []
            if let subtotal, totals.contains(only.minorUnits), subtotal + extras == only.minorUnits, extras != 0 {
                reasons.append("The subtotal, tax, tip and fees shown add up to it")
            }
            if unusual {
                return (.confirm(only, reasons: reasons + ["“\(only.printed)” was read as \(CurrencyMath.format(only.minorUnits, currencyCode: currency)) because \(currency) has two decimals. Check it."]),
                        components)
            }
            return (.detected(only, reasons: reasons), components)
        }

        if choices.count > 1 {
            if let c = readTwoWays, primary.count == 1 {
                return (.multiple(choices.map { CaptureAmountChoice(minorUnits: $0.minorUnits, label: "Read from “\(c.printed)”", printed: c.printed) },
                                  reasons: ["“\(c.printed)” can be read two ways in \(currency). It isn't guessed."]), components)
            }
            // A total that is the payment plus the fees, tax or tip shown is what left the account.
            if totals.count == 1, let total = totals.first, extras != 0 {
                let others = choices.map(\.minorUnits).filter { $0 != total }
                if !others.isEmpty, others.allSatisfy({ $0 + extras == total }), let chosen = choices.first(where: { $0.minorUnits == total }) {
                    return (.detected(chosen, reasons: ["Labelled as the total", "It's the payment plus the fees, tax or tip shown"],
                                      options: choices.filter { $0.minorUnits != total }), components)
                }
            }
            if !heroOnly.isEmpty, !labelled.isEmpty, heroOnly != labelled {
                return (.conflicting(choices, reasons: ["The largest amount on the screen and the labelled amount differ. Choose the one that was paid."]),
                        components)
            }
            return (.multiple(choices, reasons: ["More than one amount could be the payment. Choose the one that was paid."]), components)
        }

        // Nothing labelled: only an amount with a currency marker that isn't a balance, part or due amount.
        var fallback: [CaptureAmountChoice] = []
        for c in candidates where !c.role.isNeverTheAmount && !c.role.isComponent && c.role != .amountDue && c.marker != nil {
            for v in c.number.minorUnits(currencyCode: currency).values where !fallback.contains(where: { $0.minorUnits == v }) {
                fallback.append(CaptureAmountChoice(minorUnits: v, label: "Not labelled", printed: c.printed))
            }
        }
        if fallback.count == 1, let only = fallback.first {
            return (.confirm(only, reasons: ["The only amount on the screen, but nothing says what it is"]), components)
        }
        if fallback.count > 1 {
            return (.multiple(Array(fallback.prefix(8)), reasons: ["Several amounts are shown and none is labelled as the payment."]), components)
        }
        if !components.isEmpty {
            return (.notFound("No total was found. A subtotal, tax, tip or fee on its own is never used as the amount."), components)
        }
        return (.notFound("No payment amount was found. Balances, credit limits, points and reference numbers are never used as the amount."),
                components)
    }

    // MARK: Rows (several transactions in one screenshot)

    static func readRows(_ lines: [ScreenshotTextLine], _ candidates: [ScreenshotAmountCandidate], norm: [String],
                         dates: [DateReading]) -> [ScreenshotRowCandidate] {
        // A receipt or order (items, then a total) and a single payment screen aren't lists.
        guard !candidates.contains(where: { $0.role == .total || $0.role == .subtotal || $0.isHero }) else { return [] }
        let byLine = Dictionary(grouping: candidates, by: \.lineIndex)
        let plain = plainLines(lines, norm, amountLines: Set(byLine.keys), dates: dates)
        var rows: [ScreenshotRowCandidate] = []
        for index in byLine.keys.sorted() {
            guard let cands = byLine[index], cands.count == 1, let c = cands.first, c.marker != nil || c.sign != .none,
                  c.role == .unlabeled || c.role == .transaction else { continue }
            let name = listedName(at: index, lines: lines, plain: plain)
            guard !name.isEmpty else { continue }
            let direction: CaptureDirection = c.sign == .negative ? .moneyOut : (c.sign == .positive ? .moneyIn : .unknown)
            rows.append(ScreenshotRowCandidate(lineIndex: index, name: name, amount: c, direction: direction))
        }
        guard rows.count >= minimumRowsForList else { return [] }
        return withDaysAndStatus(Array(rows.prefix(maximumRows)), lines: lines, norm: norm, amountLines: Set(byLine.keys), dates: dates)
    }

    static func rowName(_ text: String) -> String {
        var undated = text
        for pattern in [isoDate, numericDate, monthFirstDate] {
            undated = pattern.stringByReplacingMatches(in: undated, range: NSRange(undated.startIndex..., in: undated), withTemplate: " ")
        }
        let masked = ScreenshotMoneyScanner.masked(ScreenshotMoneyScanner.prepared(undated))
        let stripped = masked.replacingOccurrences(of: #"[-−+]?\s?(?:US\$|CA\$|AU\$|C\$|A\$|Rs|[$€£₹¥])?\s?\d[\d.,]*\s?(?:[A-Z]{3}\b)?"#, with: " ",
                                                   options: .regularExpression)
        return cleanName(stripped) ?? ""
    }

    // MARK: Currency

    static func readCurrency(_ candidates: [ScreenshotAmountCandidate], lines: [ScreenshotTextLine], norm: [String], formats: [ScreenshotFormat],
                             defaultCurrency: String, event: CaptureEventKind?) -> CaptureField<String> {
        let primary = candidates.filter { isPrimary($0, event: event) }.compactMap(\.marker)
        let markers = primary.isEmpty ? candidates.filter { !$0.role.isNeverTheAmount }.compactMap(\.marker) : primary
        var codes: [String] = [], unsupported: [String] = []
        var hasDollar = false, hasYen = false
        for m in markers {
            switch m {
            case .code(let c):
                if ScreenshotCurrencies.supported.contains(c) {
                    if !codes.contains(c) { codes.append(c) }
                } else if !unsupported.contains(c) {
                    unsupported.append(c)
                }
            case .dollarSign: hasDollar = true
            case .yenSign: hasYen = true
            }
        }
        let textCodes = standaloneCodes(lines, norm)
        let dollarCodes: Set<String> = ["USD", "CAD", "AUD"]

        if codes.count >= 2 {
            return .conflicting(codes.sorted(), reasons: ["The amounts are printed in \(codes.sorted().joined(separator: " and ")). Choose the currency that was paid."])
        }
        if let c = codes.first {
            if (hasDollar && !dollarCodes.contains(c)) || (hasYen && c != "JPY") {
                return .conflicting([c] + (hasDollar ? ["USD"] : ["JPY"]), reasons: ["Different currency symbols are printed next to the amounts."])
            }
            return .detected(c, reasons: ["The currency printed next to the amount is \(c)"])
        }
        if !unsupported.isEmpty {
            return .notFound("The amounts are in \(unsupported.sorted().joined(separator: ", ")). Screenshot import reads US, Canadian and Australian dollars, Indian rupees, euros, pounds, yen and Kuwaiti dinars. Choose the currency yourself if it's one of these.")
        }
        if hasDollar {
            let named = textCodes.intersection(dollarCodes)
            if named.count == 1, let c = named.first {
                return .detected(c, reasons: ["“$” is printed with the amount and \(quoted(c)) appears on the screen"])
            }
            var why = ["“$” is used by several currencies"]
            let suggestion: String
            if let f = formats.first(where: \.isUSDollarOnly) {
                suggestion = "USD"
                why.append("\(f.displayName) works in US dollars")
            } else if dollarCodes.contains(defaultCurrency) {
                suggestion = defaultCurrency
                why.append("Your default currency is suggested")
            } else {
                suggestion = "USD"
            }
            return .confirm(suggestion, reasons: why, options: ["USD", "CAD", "AUD"])
        }
        if hasYen {
            if textCodes.contains("JPY") { return .detected("JPY", reasons: ["“¥” is printed with the amount and “JPY” appears on the screen"]) }
            return .confirm("JPY", reasons: ["“¥” is used for Japanese yen and Chinese yuan"], options: ["JPY"])
        }
        let named = textCodes.intersection(ScreenshotCurrencies.supported)
        if named.count == 1, let c = named.first {
            return .detected(c, reasons: ["\(quoted(c)) appears on the screen"])
        }
        if formats.contains(where: \.isIndianUPI) || norm.contains(where: { ScreenshotTextRules.contains($0, ["upi"]) }) {
            return .confirm("INR", reasons: ["No currency symbol was found", "UPI payments are in Indian rupees"])
        }
        return .confirm(defaultCurrency, reasons: ["No currency symbol was found, so your default currency is suggested"])
    }

    /// Supported currency codes written as words ("Currency: INR"), outside rates and balances.
    private static func standaloneCodes(_ lines: [ScreenshotTextLine], _ norm: [String]) -> Set<String> {
        var found = Set<String>()
        for (i, line) in lines.enumerated() {
            let lineRole = role(of: norm[i], text: line.text, tokenCount: ScreenshotMoneyScanner.tokens(in: line.text).count)
            if let r = lineRole, r.isNeverTheAmount { continue }
            for word in line.text.split(whereSeparator: { !$0.isLetter }) {
                let w = String(word)
                if w.count == 3, w == w.uppercased(), ScreenshotCurrencies.supported.contains(w) { found.insert(w) }
            }
        }
        return found
    }

    // MARK: Status

    /// In priority order. Matched phrases are removed before later rules look, so "not successful"
    /// never also counts as "successful".
    static let statusRules: [(status: CapturePaymentStatus, phrases: [String])] = [
        (.declined, ["card declined", "payment declined", "transaction declined", "declined"]),
        (.failed, ["payment failed", "transaction failed", "transfer failed", "not successful", "unsuccessful", "could not be completed",
                   "couldn t be completed", "could not be processed", "insufficient funds", "rejected", "failed"]),
        (.cancelled, ["payment cancelled", "payment canceled", "cancelled", "canceled", "voided"]),
        (.reversed, ["reversed", "reversal"]),
        (.requested, ["requested from you", "sent you a request", "payment request", "request sent", "request from", "is requesting",
                      "requests", "requested"]),
        (.scheduled, ["scheduled for", "will be sent on", "will be paid on", "upcoming payment", "scheduled"]),
        (.processing, ["being processed", "in progress", "processing"]),
        (.pending, ["refund initiated", "not yet posted", "pending", "on the way", "awaiting", "in transit", "initiated", "authorized",
                    "authorization"]),
        (.refunded, ["refund issued", "refund processed", "refund completed", "refund successful", "refunded"]),
        (.successful, ["payment successful", "transaction successful", "transfer successful", "paid successfully", "sent successfully",
                       "successful", "success", "succeeded"]),
        (.completed, ["transfer complete", "payment complete", "money sent", "completed", "complete", "approved", "delivered", "posted",
                      "settled", "deposited", "done"]),
    ]
    static let weakCompletedPhrases = ["you paid", "you sent", "you received", "paid", "sent", "received", "charged", "credited", "debited"]

    static func readStatus(_ norm: [String]) -> CaptureField<CapturePaymentStatus> {
        var found: [CapturePaymentStatus: String] = [:]
        for line in norm {
            var text = line
            for rule in statusRules {
                for p in rule.phrases where text.contains(" \(p) ") {
                    if found[rule.status] == nil { found[rule.status] = p }
                    text = text.replacingOccurrences(of: " \(p) ", with: " ")
                }
            }
        }
        let priority = statusRules.map { $0.status }
        let present = priority.filter { found[$0] != nil }
        let negative = present.first(where: \.neverRecorded)
        let positive = present.first { $0 == .completed || $0 == .successful }
        if let n = negative, let p = positive {
            return .conflicting([n, p], reasons: ["Says \(quoted(found[n] ?? n.title)) and \(quoted(found[p] ?? p.title)). Choose what happened."])
        }
        let waiting = present.first(where: \.isWaiting)
        if let w = waiting, let p = positive {
            return .conflicting([w, p], reasons: ["Says \(quoted(found[w] ?? w.title)) and \(quoted(found[p] ?? p.title)). Choose what happened."])
        }
        if let top = present.first {
            return .detected(top, reasons: ["Says \(quoted(found[top] ?? top.title))"])
        }
        if let weak = says(norm, weakCompletedPhrases) {
            return .confirm(.completed, reasons: ["Says \(quoted(weak)) but not whether the payment went through"])
        }
        return CaptureField(value: .unknown, state: .notFound,
                            reasons: ["No payment status was shown. Unknown is never treated as completed."])
    }

    // MARK: Direction

    static let moneyInPhrases = ["sent you", "paid you", "received from", "you received", "money received", "received", "credited to",
                                 "credited", "direct deposit", "deposited", "deposit", "refunded", "refund", "added to", "salary", "payroll",
                                 "incoming"]
    static let moneyOutPhrases = ["you paid", "paid to", "payment to", "you sent", "sent to", "money sent", "you send", "sent", "paid",
                                  "purchase", "debited", "charged", "spent", "withdrawn", "withdrawal", "transfer to", "transferred to",
                                  "outgoing"]

    static func readDirection(_ norm: [String], candidates: [ScreenshotAmountCandidate]) -> CaptureDirection {
        let main = candidates.first(where: \.isHero) ?? candidates.first { $0.role == .transaction || $0.role == .total }
        if main?.sign == .negative { return .moneyOut }
        if main?.sign == .positive { return .moneyIn }
        var incoming = 0, outgoing = 0
        for line in norm {
            var text = line
            for p in moneyInPhrases where text.contains(" \(p) ") {
                incoming += 1
                text = text.replacingOccurrences(of: " \(p) ", with: " ")
            }
            for p in moneyOutPhrases where text.contains(" \(p) ") {
                outgoing += 1
                text = text.replacingOccurrences(of: " \(p) ", with: " ")
            }
        }
        if incoming > 0 && outgoing == 0 { return .moneyIn }
        if outgoing > 0 && incoming == 0 { return .moneyOut }
        return .unknown
    }

    // MARK: Event

    static let requestPhrases = ["requests", "requested", "payment request", "is requesting", "request from", "sent you a request", "pay request",
                                 "request money", "requested from you"]
    static let cardRepaymentPhrases = ["credit card payment", "card payment received", "payment to card", "payment to your card", "card repayment",
                                       "credit card bill", "paid your card", "payment posted to your card", "pay your card", "card bill payment"]
    static let cardRepaymentHints = ["thank you for your payment", "payment received thank you", "payment received", "autopay payment", "autopay",
                                     "statement balance", "minimum payment", "payment scheduled", "scheduled payment"]
    static let refundPhrases = ["refund", "refunded", "refund issued", "refund processed", "return credit", "credited back", "money back"]
    static let incomePhrases = ["salary", "payroll", "direct deposit", "paycheck", "pay check", "wages", "interest paid", "interest earned",
                                "dividend", "stipend", "pension", "bonus"]
    static let internalTransferPhrases = ["between your accounts", "between my accounts", "to your savings", "to my savings", "from your savings",
                                          "from my savings", "to your checking", "from your checking", "own account", "own accounts",
                                          "self transfer", "to self", "transfer to savings", "transfer from savings", "transfer to checking",
                                          "transfer from checking", "internal transfer", "account transfer", "transfer between accounts",
                                          "move money"]
    static let externalTransferPhrases = ["sent to", "you sent", "received from", "sent you", "paid you", "transfer to", "transferred to",
                                          "transfer from", "wire transfer", "wire", "remittance", "recipient", "you send", "money sent",
                                          "money received", "upi", "p2p", "beneficiary"]
    static let purchasePhrases = ["purchase", "purchased", "order total", "order placed", "your order", "subscription", "renews", "renewal",
                                  "membership", "transaction at", "purchase at", "card purchase", "debit card purchase", "pos purchase",
                                  "merchant", "receipt", "bill paid", "you spent", "spent at", "charged at", "was charged"]
    static let paidPhrases = ["you paid", "paid", "paid to", "payment to", "payment", "debited", "spent"]

    static func classify(_ norm: [String], direction: CaptureDirection, status: CapturePaymentStatus?,
                         formats: [ScreenshotFormat], looksLikeReceipt: Bool = false) -> CaptureField<CaptureEventKind> {
        if status == .requested {
            return .detected(.paymentRequest, reasons: ["Marked as requested: a request isn't a payment"])
        }
        if let p = says(norm, requestPhrases) {
            return .detected(.paymentRequest, reasons: ["Says \(quoted(p)): a request isn't a payment"])
        }
        let transferNote = "A card payment moves money you already counted as spending, so it's recorded as a transfer, not an expense"
        if let p = says(norm, cardRepaymentPhrases) {
            return .detected(.cardRepayment, reasons: ["Says \(quoted(p))", transferNote])
        }
        let peerFormat = formats.first { [.peerToPeer, .remittance, .upi].contains($0.kind) }
        let cardContext = formats.contains { $0.kind == .card || $0.kind == .bank } || says(norm, ["card", "credit card"]) != nil
        if peerFormat == nil, cardContext, let p = says(norm, cardRepaymentHints) {
            if formats.contains(where: { $0.kind == .card }) {
                return .detected(.cardRepayment, reasons: ["Says \(quoted(p)) on a card screen", transferNote])
            }
            return .confirm(.cardRepayment, reasons: ["Says \(quoted(p))", "Check that this was a payment to your credit card", transferNote])
        }
        if status == .refunded || says(norm, refundPhrases) != nil {
            let p = says(norm, refundPhrases) ?? "refunded"
            return .detected(.refund, reasons: ["Says \(quoted(p))", "A refund lowers your spending; it isn't income"])
        }
        if let p = says(norm, incomePhrases) {
            return .detected(.income, reasons: ["Says \(quoted(p))"])
        }
        if let p = says(norm, internalTransferPhrases) {
            return .detected(.internalTransfer, reasons: ["Says \(quoted(p))", "Money moved between your own accounts isn't spending or income"])
        }
        // "From … Checking" and "To … Savings": both sides look like bank accounts, but only the user knows they're both theirs.
        let accountWords = ["checking", "savings", "account"]
        if norm.contains(where: { $0.hasPrefix(" from ") && ScreenshotTextRules.contains($0, accountWords) }),
           norm.contains(where: { $0.hasPrefix(" to ") && ScreenshotTextRules.contains($0, accountWords) }) {
            return .confirm(.internalTransfer, reasons: ["Money moved from one bank account to another", "Check that both accounts are yours"])
        }
        let personNote = "A payment to or from someone could be a purchase, income or money between your own accounts: you choose"
        if let p = says(norm, externalTransferPhrases) {
            return .detected(.externalTransfer, reasons: ["Says \(quoted(p))", personNote])
        }
        if let f = peerFormat {
            return .detected(.externalTransfer, reasons: ["The layout looks like \(f.displayName)", personNote])
        }
        if let p = says(norm, purchasePhrases) {
            return .detected(.expense, reasons: ["Says \(quoted(p))"])
        }
        if let f = formats.first(where: { $0.kind == .shopping || $0.kind == .wallet }) {
            return .detected(.expense, reasons: ["The layout looks like a \(f.displayName) purchase"])
        }
        if looksLikeReceipt {
            return .confirm(.expense, reasons: ["Shows a total with a subtotal, tax, tip or fee, like a receipt", "Check that this was a purchase"])
        }
        if direction == .moneyOut, let p = says(norm, paidPhrases) {
            return .confirm(.expense, reasons: ["Says \(quoted(p))", "Check that this was a purchase"])
        }
        if direction == .moneyOut {
            return .confirm(.expense, reasons: ["Money went out", "Check that this was a purchase, not a transfer or a card payment"])
        }
        if direction == .moneyIn {
            return .confirm(.income, reasons: ["Money came in", "Check that this was income, not a refund or a transfer"])
        }
        return .notFound("It isn't clear what kind of payment this is. Choose it yourself.")
    }

    // MARK: Dates

    struct DateReading: Equatable, Sendable {
        var dates: [Date]
        var hadYear: Bool
        var relative: String?
        var lineIndex: Int
        var labelled: Bool
        var printed: String
    }

    private static let monthPattern = "(jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)"
    private static let isoDate = try! NSRegularExpression(pattern: #"\b(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})\b"#)
    private static let numericDate = try! NSRegularExpression(pattern: #"(?<![\d.,/])(\d{1,2})[/\-.](\d{1,2})[/\-.](\d{4}|\d{2})(?![\d/])"#)
    private static let monthFirstDate = try! NSRegularExpression(
        pattern: #"\b"# + monthPattern + #"\b\.?\s+(\d{1,2})(?:st|nd|rd|th)?\b(?![.,]\d)(?:,?\s+(\d{4})\b)?"#, options: [.caseInsensitive])
    private static let dayFirstDate = try! NSRegularExpression(
        pattern: #"(?<![\d.,])(\d{1,2})(?:st|nd|rd|th)?\s+"# + monthPattern + #"\b\.?(?:,?\s+(\d{4})\b)?"#, options: [.caseInsensitive])
    static let dateLabels = ["date", "transaction date", "payment date", "paid on", "sent on", "received on", "made on", "purchased on",
                             "completed on", "posted on", "processed on", "scheduled for", "requested on", "ordered on", "order placed",
                             "deposited on"]

    private static func number(_ m: NSTextCheckingResult, _ i: Int, in s: NSString) -> Int? {
        let r = m.range(at: i)
        guard r.location != NSNotFound else { return nil }
        return Int(s.substring(with: r))
    }

    private static func month(_ m: NSTextCheckingResult, _ i: Int, in s: NSString) -> Int? {
        let r = m.range(at: i)
        guard r.location != NSNotFound else { return nil }
        let name = s.substring(with: r).lowercased()
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        return months.firstIndex { name.hasPrefix($0) }.map { $0 + 1 }
    }

    /// Noon on that day, so a time-zone change never moves it to another day. nil for an impossible
    /// date (30 February) or a year outside 2000 through next year.
    static func day(year: Int, month: Int, day: Int, now: Date, calendar: Calendar) -> Date? {
        let latestYear = calendar.forStoredYears.component(.year, from: now) + 1
        guard (2000...latestYear).contains(year), (1...12).contains(month), (1...31).contains(day) else { return nil }
        guard let date = calendar.forStoredYears.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) else { return nil }
        let parts = calendar.forStoredYears.dateComponents([.year, .month, .day], from: date)
        return parts.year == year && parts.month == month && parts.day == day ? date : nil
    }

    static func readDates(_ lines: [ScreenshotTextLine], _ norm: [String], now: Date, calendar: Calendar) -> [DateReading] {
        var readings: [DateReading] = []
        let currentYear = calendar.forStoredYears.component(.year, from: now)
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        for (i, line) in lines.enumerated() {
            let text = line.text
            let ns = text as NSString
            let full = NSRange(location: 0, length: ns.length)
            let labelled = ScreenshotTextRules.contains(norm[i], dateLabels)
                || (i > 0 && ScreenshotTextRules.contains(norm[i - 1], dateLabels) && norm[i - 1].split(separator: " ").count <= 3)
            for m in isoDate.matches(in: text, range: full) {
                if let y = number(m, 1, in: ns), let mo = number(m, 2, in: ns), let d = number(m, 3, in: ns),
                   let date = day(year: y, month: mo, day: d, now: now, calendar: calendar) {
                    readings.append(DateReading(dates: [date], hadYear: true, lineIndex: i, labelled: labelled, printed: ns.substring(with: m.range)))
                }
            }
            for m in numericDate.matches(in: text, range: full) {
                guard let a = number(m, 1, in: ns), let b = number(m, 2, in: ns), let rawYear = number(m, 3, in: ns) else { continue }
                let y = rawYear < 100 ? 2000 + rawYear : rawYear
                var dates: [Date] = []
                if a > 12, b <= 12 {
                    dates = [day(year: y, month: b, day: a, now: now, calendar: calendar)].compactMap { $0 }
                } else if b > 12, a <= 12 {
                    dates = [day(year: y, month: a, day: b, now: now, calendar: calendar)].compactMap { $0 }
                } else if a <= 12, b <= 12 {
                    // 03/04/2026 is 4 March or 3 April: both are offered, neither is guessed.
                    dates = (a == b ? [day(year: y, month: a, day: b, now: now, calendar: calendar)]
                             : [day(year: y, month: a, day: b, now: now, calendar: calendar), day(year: y, month: b, day: a, now: now, calendar: calendar)])
                        .compactMap { $0 }
                }
                if !dates.isEmpty {
                    readings.append(DateReading(dates: dates, hadYear: true, lineIndex: i, labelled: labelled, printed: ns.substring(with: m.range)))
                }
            }
            let named: [(NSRegularExpression, Int, Int)] = [(monthFirstDate, 1, 2), (dayFirstDate, 2, 1)]
            for (pattern, monthGroup, dayGroup) in named {
                for m in pattern.matches(in: text, range: full) {
                    guard let mo = month(m, monthGroup, in: ns), let d = number(m, dayGroup, in: ns) else { continue }
                    if let y = number(m, 3, in: ns) {
                        if let date = day(year: y, month: mo, day: d, now: now, calendar: calendar) {
                            readings.append(DateReading(dates: [date], hadYear: true, lineIndex: i, labelled: labelled, printed: ns.substring(with: m.range)))
                        }
                    } else if let thisYear = day(year: currentYear, month: mo, day: d, now: now, calendar: calendar) {
                        // No year printed: the most recent such day, never a future one.
                        let date = thisYear < endOfToday ? thisYear : day(year: currentYear - 1, month: mo, day: d, now: now, calendar: calendar)
                        if let date {
                            readings.append(DateReading(dates: [date], hadYear: false, lineIndex: i, labelled: labelled, printed: ns.substring(with: m.range)))
                        }
                    }
                }
            }
            if ScreenshotTextRules.contains(norm[i], ["today"]) {
                readings.append(DateReading(dates: [calendar.date(bySettingHour: 12, minute: 0, second: 0, of: now) ?? now], hadYear: true,
                                            relative: "Today", lineIndex: i, labelled: labelled, printed: "Today"))
            }
            if ScreenshotTextRules.contains(norm[i], ["yesterday"]), let y = calendar.date(byAdding: .day, value: -1, to: now) {
                readings.append(DateReading(dates: [calendar.date(bySettingHour: 12, minute: 0, second: 0, of: y) ?? y], hadYear: true,
                                            relative: "Yesterday", lineIndex: i, labelled: labelled, printed: "Yesterday"))
            }
        }
        return readings
    }

    static func chooseDate(_ readings: [DateReading], status: CapturePaymentStatus?, now: Date, calendar: Calendar) -> CaptureField<Date> {
        guard !readings.isEmpty else { return .notFound("No date was found on the screenshot. Choose the day it happened.") }
        let labelled = readings.filter(\.labelled)
        let considered = labelled.isEmpty ? readings : labelled
        var days: [Date] = []
        for r in considered {
            for d in r.dates where !days.contains(where: { calendar.isDate($0, inSameDayAs: d) }) { days.append(d) }
        }
        if days.count > 1 {
            if let twoWay = considered.first(where: { $0.dates.count > 1 }) {
                return .multiple(days.sorted(), reasons: ["\(quoted(twoWay.printed)) could mean either day: day and month aren't guessed."])
            }
            return .multiple(days.sorted(), reasons: ["The screenshot shows more than one date. Choose the day the payment happened."])
        }
        guard let date = days.first, let r = considered.first else {
            return .notFound("No date was found on the screenshot. Choose the day it happened.")
        }
        var reasons = ["Printed as \(quoted(r.printed))"]
        if r.labelled { reasons.append("Next to a date label") }
        if let relative = r.relative {
            return .confirm(date, reasons: ["The screenshot says \(quoted(relative)), counted from today. Change it if you took the screenshot on another day."])
        }
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        if date >= startOfTomorrow {
            if status == .scheduled { return .detected(date, reasons: reasons + ["Scheduled for a later day"]) }
            return .confirm(date, reasons: reasons + ["This date is after today. Check it before recording."])
        }
        if !r.hadYear { return .confirm(date, reasons: reasons + ["No year is shown, so the most recent such day is suggested."]) }
        return .detected(date, reasons: reasons)
    }

    // MARK: Time

    private static let time12 = try! NSRegularExpression(pattern: #"\b(\d{1,2}):([0-5]\d)(?::[0-5]\d)?\s?([ap])\.?\s?m\b\.?"#, options: [.caseInsensitive])
    private static let time24 = try! NSRegularExpression(pattern: #"(?<![\d:])([01]?\d|2[0-3]):([0-5]\d)(?![\d:])(?!\s?[aApP]\.?\s?[mM])"#)

    static func readTime(_ lines: [ScreenshotTextLine], preferredLine: Int?) -> CaptureField<ScreenshotTime> {
        var times: [(time: ScreenshotTime, line: Int)] = []
        for (i, line) in lines.enumerated() {
            let ns = line.text as NSString
            let full = NSRange(location: 0, length: ns.length)
            for m in time12.matches(in: line.text, range: full) {
                guard let h = number(m, 1, in: ns), let mi = number(m, 2, in: ns), (1...12).contains(h) else { continue }
                let pm = ns.substring(with: m.range(at: 3)).lowercased() == "p"
                let hour = h % 12 + (pm ? 12 : 0)
                times.append((ScreenshotTime(hour: hour, minute: mi), i))
            }
            for m in time24.matches(in: line.text, range: full) {
                guard let h = number(m, 1, in: ns), let mi = number(m, 2, in: ns) else { continue }
                times.append((ScreenshotTime(hour: h, minute: mi), i))
            }
        }
        if let preferredLine, let onLine = times.first(where: { $0.line == preferredLine }) {
            return .detected(onLine.time, reasons: ["Printed next to the date"])
        }
        var distinct: [ScreenshotTime] = []
        for t in times where !distinct.contains(t.time) { distinct.append(t.time) }
        if distinct.count == 1, let only = distinct.first { return .detected(only, reasons: ["Printed on the screenshot"]) }
        if distinct.count > 1 { return .multiple(distinct, reasons: ["More than one time is shown"]) }
        return .notFound("No time is shown.")
    }

    // MARK: Names

    private static let namePatterns: [(pattern: NSRegularExpression, role: CaptureCounterpartyRole, strong: Bool)] = [
        // "Paid to Maya", "From Sam". A label word that is also ordinary wording ("Recipient receives …") needs a colon,
        // a dash or the wide gap OCR leaves between a label column and its value.
        (try! NSRegularExpression(pattern: #"^\s*(?:(?:paid to|payment to|sent to|transfer to|transferred to|pay to|to)\s*[:\-–]?\s+|(?:recipient|payee|beneficiary)\s*(?:[:\-–]\s*|\s{2,}))(.{2,80})$"#,
                                  options: [.caseInsensitive]), .recipient, true),
        (try! NSRegularExpression(pattern: #"^\s*(?:sold by\s*[:\-–]?\s+|(?:merchant|store|seller|business)\s*(?:[:\-–]\s*|\s{2,}))(.{2,80})$"#,
                                  options: [.caseInsensitive]), .merchant, true),
        (try! NSRegularExpression(pattern: #"^\s*(?:(?:received from|from|paid by|sent by|requested by)\s*[:\-–]?\s+|sender\s*(?:[:\-–]\s*|\s{2,}))(.{2,80})$"#,
                                  options: [.caseInsensitive]), .sender, true),
        (try! NSRegularExpression(pattern: #"\b(?:you paid|you sent|you're paying|you are paying)\s+(.{2,60}?)(?=\s+(?:[$€£₹¥]|US\$|USD|INR|for\b|on\b)|\s*$)"#,
                                  options: [.caseInsensitive]), .recipient, true),
        (try! NSRegularExpression(pattern: #"^(.{2,60}?)\s+(?:sent you|paid you|requests|requested|is requesting)\b"#, options: [.caseInsensitive]),
         .sender, true),
        (try! NSRegularExpression(pattern: #"\b(?:purchase|transaction|payment|charge|spent|order)\s+(?:at|with|from)\s+(.{2,60}?)(?=\s+(?:on|was|for|using|with|of)\b|[.,!]|\s*$)"#,
                                  options: [.caseInsensitive]), .merchant, false),
        (try! NSRegularExpression(pattern: #"\bat\s+([A-Z0-9][A-Za-z0-9&'’.\-]*(?:\s+[A-Z0-9][A-Za-z0-9&'’.\-]*){0,4})"#), .merchant, false),
    ]
    private static let nameLabels: [(phrases: [String], role: CaptureCounterpartyRole)] = [
        (["paid to", "payment to", "sent to", "to", "recipient", "payee", "beneficiary", "transfer to"], .recipient),
        (["merchant", "store", "seller", "sold by"], .merchant),
        (["from", "received from", "sender", "paid by", "sent by", "requested by"], .sender),
    ]
    private static let notNames: Set<String> = ["you", "me", "your account", "account", "your savings", "your checking", "savings", "checking",
                                                "your card", "card", "self", "bank", "wallet", "balance", "your bank", "my account"]

    /// A display name, or nil: amounts, dates, references, handles ("@name", "$cashtag"), emails and
    /// UPI IDs are removed, and anything that still looks like an account number, a status word or an
    /// instruction is refused. Names are never invented.
    static func cleanName(_ raw: String) -> String? {
        var s = ScreenshotMoneyScanner.masked(ScreenshotMoneyScanner.prepared(raw))
        s = s.replacingOccurrences(of: #"\S+@\S+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?:^|\s)[@$][A-Za-z0-9_.\-]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?:US\$|CA\$|AU\$|C\$|A\$|[$€£₹¥])\s?[\d.,]+"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s(?:on|at|for|via|using|with)\s*$"#, with: " ", options: [.regularExpression, .caseInsensitive])
        s = s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-–—:;,.·|•*()[]")))
        let collapsed = s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard collapsed.filter(\.isLetter).count >= 2, collapsed.count <= 60,
              collapsed.range(of: #"\d{4,}"#, options: .regularExpression) == nil,
              !ScreenshotTextRules.isInstructionLike(collapsed), !ScreenshotTextRules.isSecret(collapsed) else { return nil }
        let lowered = ScreenshotTextRules.normalized(collapsed).trimmingCharacters(in: .whitespaces)
        guard !notNames.contains(lowered), !statusRules.contains(where: { $0.phrases.contains(lowered) }),
              !roleRules.contains(where: { $0.phrases.contains(lowered) }),
              !paymentMethodHints.contains(where: { $0.phrases.contains(lowered) }),
              // "Everyday Checking", "Way2Save Savings": an account, not a merchant or a person.
              !ScreenshotTextRules.contains(" \(lowered) ", ["checking", "savings", "account", "accounts"]) else { return nil }
        return ReceiptParserService.cleanMerchant(collapsed)
    }

    /// Wording that makes a line a label or a sentence, never a merchant name on its own.
    private static let notNameWording: [String] = roleRules.flatMap { $0.phrases } + statusRules.flatMap { $0.phrases } + weakCompletedPhrases
        + requestPhrases + cardRepaymentPhrases + cardRepaymentHints + internalTransferPhrases + externalTransferPhrases + purchasePhrases
        + dateLabels + ["thank you", "your", "details", "activity", "today", "yesterday", "wallet"]

    /// Payment screens often print the merchant just above (or below) the large amount, with no label.
    private static func nameNearAmount(_ lines: [ScreenshotTextLine], _ norm: [String], heroLine: Int?, instructionLines: Set<Int>,
                                       formats: [ScreenshotFormat]) -> String? {
        guard let hero = heroLine else { return nil }
        let formatPhrases = ScreenshotFormat.allCases.flatMap(\.phrases)
        for i in [hero - 1, hero + 1] where lines.indices.contains(i) && !instructionLines.contains(i) {
            guard ScreenshotMoneyScanner.tokens(in: lines[i].text).isEmpty, norm[i].split(separator: " ").count <= 6,
                  !ScreenshotTextRules.contains(norm[i], notNameWording), !ScreenshotTextRules.contains(norm[i], formatPhrases),
                  let name = cleanName(lines[i].text) else { continue }
            return name
        }
        return nil
    }

    static func readCounterparty(_ lines: [ScreenshotTextLine], _ norm: [String], instructionLines: Set<Int>,
                                 formats: [ScreenshotFormat], heroLine: Int? = nil) -> (field: CaptureField<String>, role: CaptureCounterpartyRole?) {
        var strong: [(String, CaptureCounterpartyRole)] = [], weak: [(String, CaptureCounterpartyRole)] = []
        for (i, line) in lines.enumerated() where !instructionLines.contains(i) {
            let text = line.text
            let ns = text as NSString
            for entry in namePatterns {
                guard let m = entry.pattern.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
                      let name = cleanName(ns.substring(with: m.range(at: 1))) else { continue }
                if entry.strong { strong.append((name, entry.role)) } else { weak.append((name, entry.role)) }
                break
            }
            // A label alone on its line ("Paid to") names the line below.
            let trimmed = norm[i].trimmingCharacters(in: .whitespaces)
            if i + 1 < lines.count, !instructionLines.contains(i + 1), ScreenshotMoneyScanner.tokens(in: lines[i + 1].text).isEmpty,
               let label = nameLabels.first(where: { $0.phrases.contains(trimmed) }), let name = cleanName(lines[i + 1].text) {
                strong.append((name, label.role))
            }
        }
        func distinct(_ list: [(String, CaptureCounterpartyRole)]) -> [(String, CaptureCounterpartyRole)] {
            var seen = Set<String>(), out: [(String, CaptureCounterpartyRole)] = []
            for (n, r) in list where !seen.contains(n.lowercased()) {
                seen.insert(n.lowercased())
                out.append((n, r))
            }
            return out
        }
        let s = distinct(strong)
        if s.isEmpty, let near = nameNearAmount(lines, norm, heroLine: heroLine, instructionLines: instructionLines, formats: formats) {
            weak.append((near, .merchant))
        }
        let w = distinct(weak)
        if s.count == 1, let only = s.first {
            return (.detected(only.0, reasons: ["Named on the screenshot as the \(only.1.title.lowercased())"]), only.1)
        }
        if s.count > 1 {
            return (.multiple(s.map { $0.0 }, reasons: ["More than one name is shown. Choose the right one."]), s.first?.1)
        }
        if w.count == 1, let only = w.first {
            return (.confirm(only.0, reasons: ["Read from \(quoted(only.0)) without a label; check the name"]), only.1)
        }
        if w.count > 1 {
            return (.multiple(w.map { $0.0 }, reasons: ["More than one name is shown. Choose the right one."]), w.first?.1)
        }
        if let shop = formats.first(where: { $0.kind == .shopping }) {
            return (.confirm(shop.displayName, reasons: ["The screenshot names \(shop.displayName); no other merchant was found"]), .merchant)
        }
        return (.notFound("No merchant, recipient or sender name was found."), nil)
    }

    // MARK: Accounts, payment method, reference

    private static let lastFourPatterns: [NSRegularExpression] = [
        // Some cards show five digits after the mask ("••••01234"): the last four of them are the card's last four.
        try! NSRegularExpression(pattern: #"(?:[•*·●]{2,}|[xX]{2,}|\.{3,}|…)\s?\d?(\d{4})\b(?![.,]\d)"#),
        try! NSRegularExpression(pattern: #"\b(?:ending(?:\s+in)?|ends\s+in|last\s+(?:4|four)(?:\s+digits)?)\s*[:#]?\s*(\d{4})\b(?![.,]\d)"#,
                                 options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\b(?:visa|mastercard|amex|discover|rupay|debit|credit|checking|savings|card|acct|account|a/c)\s*(?:card\s*)?[:#]?\s*(\d{4})\b(?![.,]\d)"#,
                                 options: [.caseInsensitive]),
    ]

    /// Last four digits of each masked card or account number, in order. A full number is never read.
    static func readLastFour(_ lines: [ScreenshotTextLine]) -> [String] { lastFour(in: lines.map(\.text)) }

    /// The same reading for any recognized text (a receipt's lines).
    static func lastFour(in lines: [String]) -> [String] {
        var found: [String] = []
        for line in lines {
            let ns = line as NSString
            for pattern in lastFourPatterns {
                for m in pattern.matches(in: line, range: NSRange(location: 0, length: ns.length)) {
                    let digits = ns.substring(with: m.range(at: 1))
                    if !found.contains(digits) { found.append(digits) }
                }
            }
        }
        return Array(found.prefix(4))
    }

    static let paymentMethodHints: [(name: String, phrases: [String])] = [
        ("Apple Pay", ["apple pay"]), ("Google Pay", ["google pay", "gpay"]), ("UPI", ["upi"]), ("Visa", ["visa"]),
        ("Mastercard", ["mastercard"]), ("American Express", ["amex", "american express"]), ("RuPay", ["rupay"]),
        ("Credit card", ["credit card"]), ("Debit card", ["debit card"]), ("Checking account", ["checking"]),
        ("Savings account", ["savings account", "from savings"]), ("Bank account", ["bank account", "bank transfer"]),
        ("Venmo balance", ["venmo balance"]), ("PayPal balance", ["paypal balance"]), ("Cash App balance", ["cash balance", "cash app balance"]),
    ]

    static func readPaymentMethodHint(_ norm: [String]) -> CaptureField<String> {
        for hint in paymentMethodHints {
            if let p = says(norm, hint.phrases) { return .detected(hint.name, reasons: ["Says \(quoted(p))"]) }
        }
        return .notFound("The screenshot doesn't say how it was paid.")
    }

    private static let referencePattern = try! NSRegularExpression(
        pattern: #"\b(?:ref(?:erence)?(?:\s+(?:no|number|id))?|transaction\s+id|txn\s+id|utr|upi\s+ref(?:\s+no)?|confirmation(?:\s+(?:no|number|code))?|order\s*(?:#|no\.?|number)?|invoice\s*(?:#|no\.?|number)?)\.?\s*[:#]?\s*((?=[A-Z0-9\-]*\d)[A-Z0-9][A-Z0-9\-]{3,40})"#,
        options: [.caseInsensitive])

    static func readReference(_ lines: [ScreenshotTextLine]) -> String? {
        for line in lines {
            let ns = line.text as NSString
            if let m = referencePattern.firstMatch(in: line.text, range: NSRange(location: 0, length: ns.length)) {
                return ns.substring(with: m.range(at: 1))
            }
        }
        return nil
    }
}
