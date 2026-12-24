import Foundation

// Momentum Phase 9: Tally Voice. What was said (or typed) as tokens: words, numbers (digits or spoken
// words, with Indian lakh and crore), ordinals, currency symbols and separators. Pure values: no clock,
// no SwiftData, no network. Numbers are exact Decimals, never binary floating point.

/// One piece of a transcript.
struct VoiceToken: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case word, number, ordinal, symbol, separator, slashDate }

    var kind: Kind
    /// Lowercased word, digits, a currency code for a symbol ("INR", "$", "YEN"), or the separator.
    var text: String
    /// As said or typed, for names ("Trader Joe's").
    var raw: String
    /// The number or ordinal. nil for a number too long to be an amount.
    var value: Decimal?
    var fractionDigits = 0
    /// The words that made the number ("twenty five"), or the digits.
    var spoken: String
    /// For "12/5" or "12/5/2026": the two numbers and the year (0 when not typed).
    var slash: [Int] = []

    static func word(_ raw: String) -> VoiceToken {
        VoiceToken(kind: .word, text: raw.lowercased(), raw: raw, value: nil, spoken: raw)
    }

    static func number(_ value: Decimal?, fraction: Int, spoken: String) -> VoiceToken {
        VoiceToken(kind: .number, text: spoken, raw: spoken, value: value, fractionDigits: fraction, spoken: spoken)
    }

    func isWord(_ words: String...) -> Bool {
        kind == .word && (words.isEmpty || words.contains(text))
    }

    func isWord(in set: Set<String>) -> Bool { kind == .word && set.contains(text) }

    /// A whole number (no decimals), as Int, when small enough for a date.
    var wholeNumber: Int? {
        guard kind == .number || kind == .ordinal, let value, fractionDigits == 0, value >= 0, value < 100_000 else { return nil }
        return NSDecimalNumber(decimal: value).intValue
    }
}

enum VoiceText {
    static let units: [String: Int] = ["zero": 0, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5, "six": 6, "seven": 7, "eight": 8, "nine": 9]
    static let teens: [String: Int] = ["ten": 10, "eleven": 11, "twelve": 12, "thirteen": 13, "fourteen": 14, "fifteen": 15, "sixteen": 16,
                                       "seventeen": 17, "eighteen": 18, "nineteen": 19]
    static let tens: [String: Int] = ["twenty": 20, "thirty": 30, "forty": 40, "fourty": 40, "fifty": 50, "sixty": 60, "seventy": 70,
                                      "eighty": 80, "ninety": 90]
    /// Thousand, lakh (100,000), million, crore (10,000,000), billion, trillion.
    static let scales: [String: Decimal] = [
        "thousand": 1_000, "lakh": 100_000, "lakhs": 100_000, "lac": 100_000, "lacs": 100_000, "million": 1_000_000, "millions": 1_000_000,
        "crore": 10_000_000, "crores": 10_000_000, "billion": 1_000_000_000, "billions": 1_000_000_000, "trillion": 1_000_000_000_000,
    ]
    static let ordinalWords: [String: Int] = [
        "first": 1, "second": 2, "third": 3, "fourth": 4, "fifth": 5, "sixth": 6, "seventh": 7, "eighth": 8, "ninth": 9, "tenth": 10,
        "eleventh": 11, "twelfth": 12, "thirteenth": 13, "fourteenth": 14, "fifteenth": 15, "sixteenth": 16, "seventeenth": 17,
        "eighteenth": 18, "nineteenth": 19, "twentieth": 20, "thirtieth": 30,
    ]
    static let months: [String: Int] = [
        "january": 1, "jan": 1, "february": 2, "feb": 2, "march": 3, "mar": 3, "april": 4, "apr": 4, "may": 5, "june": 6, "jun": 6,
        "july": 7, "jul": 7, "august": 8, "aug": 8, "september": 9, "sept": 9, "sep": 9, "october": 10, "oct": 10, "november": 11,
        "nov": 11, "december": 12, "dec": 12,
    ]
    /// Calendar weekday numbers (Sunday is 1).
    static let weekdays: [String: Int] = ["sunday": 1, "monday": 2, "tuesday": 3, "wednesday": 4, "thursday": 5, "friday": 6, "saturday": 7]

    /// Longest transcript read. Anything after it is ignored and the user is told.
    static let maximumCharacters = 1_000

    private static let tokenPattern = try! NSRegularExpression(pattern:
        #"(\d{1,2})/(\d{1,2})(?:/(\d{2,4}))?(?![\d/])|(\d{1,3}(?:,\d{2,3})+(?:\.\d+)?|\d+(?:\.\d+)?)(st|nd|rd|th)?|(\p{L}+(?:'\p{L}+)?)|([$₹€£¥])|([,;.!?])|(-)(?=\d)"#)

    // MARK: Tokens

    static func tokenize(_ input: String) -> [VoiceToken] {
        var text = NumberText.line(String(input.prefix(maximumCharacters)))
        text = text.replacingOccurrences(of: "\u{2019}", with: "'").replacingOccurrences(of: "\u{2018}", with: "'")
        // "twenty-five" → "twenty five"; "9-5" is left alone.
        text = text.replacingOccurrences(of: #"(?<=\p{L})-(?=\p{L})"#, with: " ", options: .regularExpression)
        let ns = text as NSString
        var out: [VoiceToken] = []
        for m in tokenPattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            func group(_ i: Int) -> String? {
                let r = m.range(at: i)
                return r.location == NSNotFound ? nil : ns.substring(with: r)
            }
            if let a = group(1), let b = group(2), let first = Int(a), let second = Int(b) {
                let year = group(3).flatMap { Int($0) } ?? 0
                out.append(VoiceToken(kind: .slashDate, text: ns.substring(with: m.range), raw: ns.substring(with: m.range), value: nil,
                                      spoken: ns.substring(with: m.range), slash: [first, second, year]))
            } else if let digits = group(4) {
                out.append(contentsOf: numberTokens(digits, suffix: group(5), whole: ns.substring(with: m.range)))
            } else if let word = group(6) {
                out.append(.word(word))
            } else if let symbol = group(7) {
                let code: String = switch symbol {
                case "₹": "INR"
                case "€": "EUR"
                case "£": "GBP"
                case "¥": "YEN"
                default: "$"
                }
                out.append(VoiceToken(kind: .symbol, text: code, raw: symbol, value: nil, spoken: symbol))
            } else if let separator = group(8) {
                out.append(VoiceToken(kind: .separator, text: separator, raw: separator, value: nil, spoken: separator))
            } else if group(9) != nil {
                out.append(VoiceToken(kind: .word, text: "minus", raw: "-", value: nil, spoken: "-"))
            }
        }
        return out
    }

    private static func numberTokens(_ digits: String, suffix: String?, whole: String) -> [VoiceToken] {
        let integerPart = digits.split(separator: ".", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? digits
        if integerPart.contains(","), !ScreenshotNumber.isValidGrouping(integerPart, separator: ",") {
            // "5,20" isn't a grouped number: its parts are read on their own.
            var parts: [VoiceToken] = []
            for (i, piece) in digits.split(separator: ",", omittingEmptySubsequences: false).enumerated() {
                if i > 0 { parts.append(VoiceToken(kind: .separator, text: ",", raw: ",", value: nil, spoken: ",")) }
                if !piece.isEmpty { parts.append(contentsOf: numberTokens(String(piece), suffix: nil, whole: String(piece))) }
            }
            return parts
        }
        let plain = digits.replacingOccurrences(of: ",", with: "")
        if suffix != nil {
            return [VoiceToken(kind: .ordinal, text: whole.lowercased(), raw: whole, value: Decimal(string: plain), spoken: whole)]
        }
        let fraction = plain.split(separator: ".", maxSplits: 1).dropFirst().first?.count ?? 0
        guard plain.filter(\.isNumber).count <= ScreenshotNumber.maximumDigits else {
            return [.number(nil, fraction: fraction, spoken: digits)]
        }
        return [.number(Decimal(string: plain, locale: Locale(identifier: "en_US_POSIX")), fraction: fraction, spoken: digits)]
    }

    // MARK: Spoken numbers

    /// Turns spoken numbers into number tokens: "two hundred and fifty", "one lakh", "three point five",
    /// "2 lakh 50 thousand", "1.5 lakh". A run that isn't a valid number ("five fifty") becomes separate
    /// numbers, never a guessed one. Ordinal words become ordinals only next to a month or "the".
    static func readNumbers(_ tokens: [VoiceToken]) -> [VoiceToken] {
        var out: [VoiceToken] = []
        var i = 0
        while i < tokens.count {
            let t = tokens[i]
            if t.isWord("point"), i + 1 < tokens.count, tokens[i + 1].isWord(in: Set(units.keys)) {
                var digits = ""
                var k = i + 1
                while k < tokens.count, tokens[k].kind == .word, let d = units[tokens[k].text] { digits += String(d); k += 1 }
                out.append(.number(Decimal(string: "0.\(digits)", locale: Locale(identifier: "en_US_POSIX")), fraction: digits.count,
                                   spoken: tokens[i..<k].map(\.raw).joined(separator: " ")))
                i = k
                continue
            }
            if t.kind == .word {
                if let run = numberRun(tokens, from: i) {
                    out.append(.number(run.value, fraction: run.fraction, spoken: tokens[i..<run.end].map(\.raw).joined(separator: " ")))
                    i = run.end
                    continue
                }
                if let ordinal = ordinalWords[t.text] {
                    let previous = out.last
                    let next = i + 1 < tokens.count ? tokens[i + 1] : nil
                    let afterNext = i + 2 < tokens.count ? tokens[i + 2] : nil
                    let monthBefore = previous.map { $0.kind == .word && months[$0.text] != nil } ?? false
                    let theBefore = previous?.isWord("the") ?? false
                    let monthAfter = (next.map { $0.kind == .word && months[$0.text] != nil } ?? false)
                        || ((next?.isWord("of") ?? false) && (afterNext.map { $0.kind == .word && months[$0.text] != nil } ?? false))
                    let tensBefore = previous?.kind == .number && (previous?.value == 20 || previous?.value == 30) && ordinal < 10
                    if tensBefore, let tensValue = previous?.wholeNumber {
                        // "twenty first"
                        out.removeLast()
                        out.append(VoiceToken(kind: .ordinal, text: "\(tensValue + ordinal)", raw: "\(previous?.raw ?? "") \(t.raw)",
                                              value: Decimal(tensValue + ordinal), spoken: "\(previous?.spoken ?? "") \(t.raw)"))
                        i += 1
                        continue
                    }
                    if monthBefore || theBefore || monthAfter {
                        out.append(VoiceToken(kind: .ordinal, text: t.text, raw: t.raw, value: Decimal(ordinal), spoken: t.raw))
                        i += 1
                        continue
                    }
                }
            }
            if t.kind == .number, let value = t.value, t.fractionDigits == 0, i + 2 < tokens.count, tokens[i + 1].isWord("point") {
                // "12 point 5", "12 point five", "7 point 2 5"
                let next = tokens[i + 2]
                var digits = ""
                var k = i + 2
                if next.kind == .number, next.value != nil, next.fractionDigits == 0, !next.spoken.isEmpty, next.spoken.allSatisfy(\.isNumber) {
                    digits = next.spoken
                    k = i + 3
                } else {
                    while k < tokens.count, tokens[k].kind == .word, let d = units[tokens[k].text] ?? (tokens[k].text == "oh" ? 0 : nil) {
                        digits += String(d)
                        k += 1
                    }
                }
                if !digits.isEmpty,
                   let decimal = Decimal(string: "\(NSDecimalNumber(decimal: value).stringValue).\(digits)", locale: Locale(identifier: "en_US_POSIX")) {
                    out.append(.number(decimal, fraction: digits.count, spoken: tokens[i..<k].map(\.raw).joined(separator: " ")))
                    i = k
                    continue
                }
            }
            if t.kind == .number, let value = t.value, i + 1 < tokens.count, tokens[i + 1].kind == .word, let scale = scales[tokens[i + 1].text] {
                // "12 thousand", "1.5 lakh", "2 lakh 50 thousand", "2 thousand 500"
                var total = value * scale
                let scaleDigits = NSDecimalNumber(decimal: scale).stringValue.count - 1
                let fraction = max(0, t.fractionDigits - scaleDigits)
                var spoken = "\(t.spoken) \(tokens[i + 1].raw)"
                var last = scale
                var j = i + 2
                while j < tokens.count, tokens[j].kind == .number, let part = tokens[j].value, tokens[j].fractionDigits == 0 {
                    if j + 1 < tokens.count, tokens[j + 1].kind == .word, let smaller = scales[tokens[j + 1].text], smaller < last {
                        total += part * smaller
                        spoken += " \(tokens[j].spoken) \(tokens[j + 1].raw)"
                        last = smaller
                        j += 2
                        continue
                    }
                    let nextIsScale = j + 1 < tokens.count && tokens[j + 1].kind == .word && scales[tokens[j + 1].text] != nil
                    if part < last, fraction == 0, !nextIsScale {
                        total += part
                        spoken += " \(tokens[j].spoken)"
                        j += 1
                    }
                    break
                }
                out.append(.number(total, fraction: fraction, spoken: spoken))
                i = j
                continue
            }
            out.append(t)
            i += 1
        }
        return out
    }

    /// The longest valid spelled-out number starting at `i`: "a hundred", "twelve hundred", "one
    /// thousand two hundred and five", "two crore fifty lakh", then optional "point" digits.
    static func numberRun(_ tokens: [VoiceToken], from i: Int) -> (value: Decimal, fraction: Int, end: Int)? {
        enum State { case start, unit, zero, teen, tens, tensUnit, hundred, scale, and }
        var state = State.start
        var total = Decimal(0)
        var group = 0
        var lastScale: Decimal?
        var j = i
        var end = i
        while j < tokens.count, tokens[j].kind == .word {
            let w = tokens[j].text
            let next = j + 1 < tokens.count ? tokens[j + 1] : nil
            let nextIsNumberWord = next.map { $0.kind == .word && $0.text != "zero" && (units[$0.text] != nil || teens[$0.text] != nil || tens[$0.text] != nil) } ?? false
            if w == "a", state == .start, let next, next.kind == .word, next.text == "hundred" || scales[next.text] != nil {
                group = 1
                state = .unit
                j += 1
                continue
            }
            if w == "zero" {
                guard state == .start else { break }
                state = .zero
            } else if let u = units[w] {
                if [.start, .hundred, .scale, .and].contains(state) {
                    group += u
                    state = .unit
                } else if state == .tens {
                    group += u
                    state = .tensUnit
                } else {
                    break
                }
            } else if let t = teens[w] {
                guard [.start, .hundred, .scale, .and].contains(state) else { break }
                group += t
                state = .teen
            } else if let t = tens[w] {
                guard [.start, .hundred, .scale, .and].contains(state) else { break }
                group += t
                state = .tens
            } else if w == "hundred" {
                guard [.unit, .teen, .tens, .tensUnit].contains(state), group > 0, group < 100 else { break }
                group *= 100
                state = .hundred
            } else if let scale = scales[w] {
                guard [.unit, .teen, .tens, .tensUnit, .hundred].contains(state), group > 0, lastScale.map({ scale < $0 }) ?? true else { break }
                total += Decimal(group) * scale
                group = 0
                lastScale = scale
                state = .scale
            } else if w == "and" {
                guard state == .hundred || state == .scale, nextIsNumberWord else { break }
                state = .and
            } else {
                break
            }
            j += 1
            if state != .and { end = j }
        }
        guard end > i else { return nil }
        let whole = total + Decimal(group)
        // "three point five", "twenty five point five zero"
        var k = end
        if k + 1 < tokens.count, tokens[k].isWord("point"), tokens[k + 1].kind == .word, units[tokens[k + 1].text] != nil || tokens[k + 1].text == "oh" {
            var digits = ""
            k += 1
            while k < tokens.count, tokens[k].kind == .word, let d = units[tokens[k].text] ?? (tokens[k].text == "oh" ? 0 : nil) {
                digits += String(d)
                k += 1
            }
            let text = "\(NSDecimalNumber(decimal: whole).stringValue).\(digits)"
            if let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) { return (value, digits.count, k) }
        }
        return (whole, 0, end)
    }

    // MARK: Phrases

    /// The words of `tokens[start...end]`, lowercased, numbers as "#", currency symbols as "#cur",
    /// separators as "|", padded with spaces so phrases match whole words.
    static func normalized(_ tokens: [VoiceToken], _ start: Int, _ end: Int) -> String {
        guard start <= end, start >= 0, end < tokens.count else { return " " }
        let words = tokens[start...end].map { t -> String in
            switch t.kind {
            case .word: t.text
            case .number: "#"
            case .symbol: "#cur"
            case .ordinal: "#ord"
            case .slashDate: "#date"
            case .separator: "|"
            }
        }
        return " " + words.joined(separator: " ") + " "
    }

    /// The first phrase found as whole words.
    static func firstPhrase(in text: String, _ phrases: [String]) -> String? {
        phrases.first { text.contains(" \($0) ") }
    }

    /// Words as the user said them, capitalized when they were all lowercase ("trader joe's" → "Trader Joe's").
    static func titled(_ words: [VoiceToken]) -> String {
        words.map { t in
            guard t.raw == t.raw.lowercased(), let first = t.raw.first else { return t.raw }
            return first.uppercased() + t.raw.dropFirst()
        }.joined(separator: " ")
    }
}
