import Foundation

// Momentum Phase 8: amounts as printed in financial screenshots. Every value is kept as an exact
// Decimal and becomes integer minor units only once its currency is settled (CurrencyMath). Binary
// floating point is never used, nothing is converted between currencies, and a number that can be
// read two ways is reported as two values instead of being guessed.

/// The currency a printed amount names, before it is settled.
enum ScreenshotCurrencyMarker: Equatable, Hashable, Sendable {
    /// An ISO code, or a symbol only one currency uses here (€, £, ₹, US$, C$, A$, KD, 円).
    case code(String)
    /// A bare "$". US, Canadian and Australian dollars (and others) all use it.
    case dollarSign
    /// "¥". Japanese yen, but Chinese yuan uses it too.
    case yenSign

    var printed: String {
        switch self {
        case .code(let c): c
        case .dollarSign: "$"
        case .yenSign: "¥"
        }
    }
}

enum ScreenshotCurrencies {
    /// What screenshot import reads in this version. Others are reported, never guessed.
    static let supported: Set<String> = ["USD", "INR", "EUR", "GBP", "CAD", "AUD", "JPY", "KWD"]
    /// Recognized only so a screenshot in another currency says so instead of being misread.
    static let recognizedOther: Set<String> = ["MXN", "CNY", "RMB", "SGD", "AED", "CHF", "NZD", "HKD", "SAR", "BHD", "OMR", "QAR", "PHP",
                                               "PKR", "BDT", "NGN", "ZAR", "SEK", "NOK", "DKK", "PLN", "BRL", "KRW", "THB", "MYR", "IDR",
                                               "LKR", "NPR", "VND", "TRY", "EGP", "KES", "GHS", "JOD", "ILS", "TWD", "CZK", "HUF"]
    static let allCodes: Set<String> = supported.union(recognizedOther)

    /// Symbols and short forms, longest first so "US$" wins over "$". Matched case-sensitively.
    static let symbols: [(text: String, marker: ScreenshotCurrencyMarker)] = [
        ("US$", .code("USD")), ("CA$", .code("CAD")), ("AU$", .code("AUD")), ("C$", .code("CAD")), ("A$", .code("AUD")),
        ("Rs.", .code("INR")), ("RS.", .code("INR")), ("Rs", .code("INR")), ("₹", .code("INR")), ("€", .code("EUR")),
        ("£", .code("GBP")), ("KD", .code("KWD")), ("円", .code("JPY")), ("￥", .yenSign), ("¥", .yenSign), ("$", .dollarSign),
    ]

    static func displayName(_ code: String) -> String {
        Locale.current.localizedString(forCurrencyCode: code) ?? code
    }
}

/// A number as printed, with every way it can be read.
struct ScreenshotNumber: Equatable, Hashable, Sendable {
    struct Reading: Equatable, Hashable, Sendable {
        var value: Decimal
        var fractionDigits: Int
    }

    /// Digits and separators as printed (spaces used as thousands separators removed).
    var printed: String
    /// One reading, except for a single separator followed by exactly three digits ("1,234",
    /// "12.345"): that is a thousands separator, or a decimal point in a three-decimal currency. Then
    /// the decimal reading comes first.
    var readings: [Reading]
    var ambiguousSeparator: Character?

    static let maximumDigits = 15

    init?(printed raw: String) {
        let s = raw.filter { !$0.isWhitespace }
        let digitCount = s.filter(\.isNumber).count
        guard digitCount > 0, digitCount <= Self.maximumDigits, let first = s.first, let last = s.last, first.isNumber, last.isNumber,
              s.allSatisfy({ ($0.isASCII && $0.isNumber) || $0 == "." || $0 == "," }) else { return nil }
        printed = s
        ambiguousSeparator = nil
        let dots = s.filter { $0 == "." }.count
        let commas = s.filter { $0 == "," }.count

        if dots > 0 && commas > 0 {
            // Both: the last one is the decimal separator, and it appears once.
            guard let lastDot = s.lastIndex(of: "."), let lastComma = s.lastIndex(of: ",") else { return nil }
            let decimalSeparator: Character = lastDot > lastComma ? "." : ","
            let groupSeparator: Character = decimalSeparator == "." ? "," : "."
            guard s.filter({ $0 == decimalSeparator }).count == 1 else { return nil }
            let parts = s.split(separator: decimalSeparator, omittingEmptySubsequences: false).map(String.init)
            guard parts.count == 2, (1...3).contains(parts[1].count), Self.isValidGrouping(parts[0], separator: groupSeparator),
                  let reading = Self.reading(integer: parts[0].filter(\.isNumber), fraction: parts[1]) else { return nil }
            readings = [reading]
            return
        }
        if dots == 0 && commas == 0 {
            guard let reading = Self.reading(integer: s, fraction: "") else { return nil }
            readings = [reading]
            return
        }
        let separator: Character = dots > 0 ? "." : ","
        if dots + commas > 1 {
            // The same separator more than once: thousands (or Indian lakh) grouping, no decimals.
            guard Self.isValidGrouping(s, separator: separator), let reading = Self.reading(integer: s.filter(\.isNumber), fraction: "") else {
                return nil
            }
            readings = [reading]
            return
        }
        let parts = s.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, !parts[0].isEmpty, (1...3).contains(parts[1].count) else { return nil }
        if parts[1].count == 3, (1...3).contains(parts[0].count), parts[0].first != "0" {
            guard let decimal = Self.reading(integer: parts[0], fraction: parts[1]),
                  let grouped = Self.reading(integer: parts[0] + parts[1], fraction: "") else { return nil }
            readings = [decimal, grouped]
            ambiguousSeparator = separator
            return
        }
        guard let reading = Self.reading(integer: parts[0], fraction: parts[1]) else { return nil }
        readings = [reading]
    }

    /// The amount in minor units for `currencyCode`: usually one value; two when the printed number
    /// fits the currency both ways; none when it can't be an amount in that currency (too many
    /// decimals, zero, or above the app's limit). `unusual` asks for a second look: "12.345" in
    /// dollars reads as 12,345 because dollars have two decimals, but a dot is an unusual thousands
    /// separator there.
    func minorUnits(currencyCode: String) -> (values: [Int64], unusual: Bool) {
        let exponent = CurrencyMath.exponent(for: currencyCode)
        var candidates = readings
        var unusual = false
        if let separator = ambiguousSeparator, readings.count == 2 {
            let decimal = readings[0], grouped = readings[1]
            if exponent == 3 {
                candidates = separator == "." ? [decimal] : [decimal, grouped]
            } else if separator == "," || currencyCode == "EUR" {
                candidates = [grouped]
            } else {
                candidates = [grouped]
                unusual = true
            }
        }
        var values: [Int64] = []
        for r in candidates where r.fractionDigits <= exponent {
            if let v = CurrencyMath.minorUnits(from: r.value, currencyCode: currencyCode), v > 0, !values.contains(v) {
                values.append(v)
            }
        }
        return (values, unusual)
    }

    /// Groups after the first are three digits ("1,234,567"), or two digits then a final three for
    /// Indian lakh and crore grouping ("1,23,45,678").
    static func isValidGrouping(_ s: String, separator: Character) -> Bool {
        let groups = s.split(separator: separator, omittingEmptySubsequences: false).map(String.init)
        guard groups.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isNumber) }) else { return false }
        guard groups.count > 1 else { return true }
        guard let first = groups.first, (1...3).contains(first.count), first.first != "0" else { return false }
        let rest = groups.dropFirst()
        if rest.allSatisfy({ $0.count == 3 }) { return true }
        // Indian: first one or two digits, then pairs, then three.
        guard first.count <= 2, let lastGroup = rest.last, lastGroup.count == 3 else { return false }
        return rest.dropLast().allSatisfy { $0.count == 2 }
    }

    private static func reading(integer: String, fraction: String) -> Reading? {
        guard !integer.isEmpty, integer.allSatisfy(\.isNumber), fraction.allSatisfy(\.isNumber) else { return nil }
        let text = fraction.isEmpty ? integer : "\(integer).\(fraction)"
        guard let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")) else { return nil }
        return Reading(value: value, fractionDigits: fraction.count)
    }
}

/// An amount found in a line: the number, any currency printed next to it, and its sign.
struct ScreenshotMoneyToken: Equatable, Sendable {
    enum Sign: String, Equatable, Sendable { case none, negative, positive }

    var number: ScreenshotNumber
    var marker: ScreenshotCurrencyMarker?
    var sign: Sign
    /// Where the number starts in its line (UTF-16 offset), for ordering only.
    var offset: Int
    /// The text the token covers, marker and sign included.
    var printed: String
}

/// Finds amounts in one line. Dates, times, percentages, masked card or account numbers, phone
/// numbers and reference or order numbers are removed first, so none of them can become an amount.
enum ScreenshotMoneyScanner {
    private static let maskPatterns: [NSRegularExpression] = [
        // Numeric dates: 12/10/2026, 10-12-26, 10.12.2026, 2026-12-10.
        try! NSRegularExpression(pattern: #"(?<![\d.,])\d{1,4}[/\-.]\d{1,2}[/\-.]\d{2,4}(?![\d])"#),
        // Month-name dates: Dec 10, 2026 / 10 December 2026 / Dec 10.
        try! NSRegularExpression(pattern: #"\b(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b\.?\s+\d{1,2}(?:st|nd|rd|th)?\b(?![.,]\d)(?:,?\s+\d{4}\b)?"#,
                                 options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"(?<![\d.,])\d{1,2}(?:st|nd|rd|th)?\s+(?:jan(?:uary)?|feb(?:ruary)?|mar(?:ch)?|apr(?:il)?|may|june?|july?|aug(?:ust)?|sep(?:t(?:ember)?)?|oct(?:ober)?|nov(?:ember)?|dec(?:ember)?)\b\.?(?:,?\s+\d{4}\b)?"#,
                                 options: [.caseInsensitive]),
        // Times: 3:42 PM, 15:42:10.
        try! NSRegularExpression(pattern: #"\b\d{1,2}:\d{2}(?::\d{2})?(?:\s?[ap]\.?m\.?)?"#, options: [.caseInsensitive]),
        // Percentages and rates: 2.5%, 18 % APR.
        try! NSRegularExpression(pattern: #"\d+(?:[.,]\d+)?\s?%"#),
        // Masked card and account numbers: •••• 1234, **1234, XX1234, ...1234, ending in 1234.
        try! NSRegularExpression(pattern: #"(?:[•*·●]{2,}|[xX]{2,}|\.{3,}|…)\s?\d{2,6}\b(?![.,]\d)"#),
        try! NSRegularExpression(pattern: #"\b(?:ending(?:\s+in)?|ends\s+in|last\s+(?:4|four)(?:\s+digits)?|acct|account|a/c|card|no)\.?\s*[:#]?\s*\d{2,6}\b(?![.,]\d)"#,
                                 options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"\b(?:visa|mastercard|amex|discover|rupay|debit|credit|checking|savings)\s+(?:card\s+)?\d{4}\b(?![.,]\d)"#,
                                 options: [.caseInsensitive]),
        // Reference, order, invoice and transaction numbers: a keyword, then a code with a digit in it.
        try! NSRegularExpression(pattern: #"\b(?:ref(?:erence)?|txn|transaction|trans|order|invoice|inv|confirmation|conf|utr|rrn|upi\s+ref|id|tracking|receipt)\.?\s*(?:no\.?|number|num|id|#)?\s*[:#]?\s*(?=[A-Z0-9\-]*\d)[A-Z0-9][A-Z0-9\-]{3,}+(?![.,]\d)"#,
                                 options: [.caseInsensitive]),
        try! NSRegularExpression(pattern: #"#\s?[A-Z0-9][A-Z0-9\-]{2,}"#, options: [.caseInsensitive]),
        // Phone numbers and long digit runs (references, full account numbers).
        try! NSRegularExpression(pattern: #"\+?\d{1,3}[\s\-]?[(]?\d{3}[)]?[\s\-]\d{3}[\s\-]\d{4}\b"#),
        try! NSRegularExpression(pattern: #"\b(?:\d{4}[\s\-]){3}\d{1,4}\b"#),
        try! NSRegularExpression(pattern: #"\b\d{9,}\b"#),
    ]

    /// A number with optional thousands grouping (commas, dots or spaces) and an optional decimal part.
    private static let numberPattern = try! NSRegularExpression(
        pattern: #"(?<![\d.,])(?:\d{1,3}(?:[.,\u0020\u00A0]\d{2,3})+(?:[.,]\d{1,3})?|\d+(?:[.,]\d{1,3})?)(?![\d])"#)
    /// "Rs.500": the dot belongs to the currency, not the number.
    private static let rupeeAbbreviation = try! NSRegularExpression(pattern: #"\bR[sS]\.(?=\s?\d)"#)

    /// Narrow and thin spaces become plain spaces, and "Rs." becomes "Rs " (same length).
    static func prepared(_ line: String) -> String {
        let spaced = NumberText.line(line).replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{2009}", with: " ")
        let text = NSMutableString(string: spaced)
        for m in rupeeAbbreviation.matches(in: spaced, range: NSRange(location: 0, length: text.length)).reversed() {
            text.replaceCharacters(in: m.range, with: "Rs ")
        }
        return text as String
    }

    /// The line with every non-amount number blanked out, same length so offsets still line up.
    static func masked(_ line: String) -> String {
        let text = NSMutableString(string: line)
        for pattern in maskPatterns {
            let matches = pattern.matches(in: text as String, range: NSRange(location: 0, length: text.length))
            for m in matches.reversed() {
                text.replaceCharacters(in: m.range, with: String(repeating: " ", count: m.range.length))
            }
        }
        return text as String
    }

    static func tokens(in line: String) -> [ScreenshotMoneyToken] {
        let source = prepared(line) as NSString
        let text = masked(source as String) as NSString
        var result: [ScreenshotMoneyToken] = []
        for m in numberPattern.matches(in: text as String, range: NSRange(location: 0, length: text.length)) {
            let run = text.substring(with: m.range)
            var runs = [m.range]
            // Spaces group thousands only in a number that ends with decimals ("1 234,56"). Otherwise
            // "12 345" is two numbers, never one.
            if run.contains(" ") || run.contains("\u{00A0}"), run.range(of: #"[.,]\d{2}$"#, options: .regularExpression) == nil {
                runs = splitOnSpaces(m.range, in: text)
            }
            for r in runs {
                if let token = token(at: r, in: source) { result.append(token) }
            }
        }
        return result
    }

    private static func splitOnSpaces(_ range: NSRange, in text: NSString) -> [NSRange] {
        var parts: [NSRange] = []
        var start = range.location
        let end = range.location + range.length
        var i = range.location
        while i <= end {
            if i == end || text.character(at: i) == 0x20 || text.character(at: i) == 0xA0 {
                if i > start { parts.append(NSRange(location: start, length: i - start)) }
                start = i + 1
            }
            i += 1
        }
        return parts
    }

    private static func isSpace(_ c: Character) -> Bool { c == " " || c == "\u{00A0}" }
    private static func isMinus(_ c: Character) -> Bool { c == "-" || c == "\u{2212}" || c == "\u{2013}" }

    /// Reads the currency and sign around one number. A letter glued to the number ("A320", "12th",
    /// "x3") means it isn't an amount, unless the letters are a currency ("USD45.00", "45KWD").
    private static func token(at range: NSRange, in source: NSString) -> ScreenshotMoneyToken? {
        let digits = source.substring(with: range)
        guard let number = ScreenshotNumber(printed: digits) else { return nil }
        let before = Array(source.substring(to: range.location))
        let after = Array(source.substring(from: range.location + range.length))
        var sign = ScreenshotMoneyToken.Sign.none
        var marker: ScreenshotCurrencyMarker?

        // Right of the number: [spaces] [marker] [spaces] [")"], or a trailing minus ("45.00-").
        var j = 0
        while j < after.count, isSpace(after[j]) { j += 1 }
        var suffixMarker: (length: Int, marker: ScreenshotCurrencyMarker)?
        if let found = markerStarting(after, at: j) {
            suffixMarker = found
            j += found.length
            while j < after.count, isSpace(after[j]) { j += 1 }
        } else if j == 0, let first = after.first, first.isLetter {
            return nil
        }
        let closesParenthesis = j < after.count && after[j] == ")"
        if let first = after.first, isMinus(first), after.count == 1 || !after[1].isNumber { sign = .negative }

        // Left of the number: ["-", "+" or "("] [spaces] [marker] [spaces] ["-"] number.
        var i = before.count
        if i > 0, isMinus(before[i - 1]) {
            sign = .negative
            i -= 1
        }
        var k = i
        while k > 0, isSpace(before[k - 1]) { k -= 1 }
        if let found = markerEnding(before, at: k) {
            marker = found.marker
            k -= found.length
            while k > 0, isSpace(before[k - 1]) { k -= 1 }
        } else if k == i, k > 0, before[k - 1].isLetter {
            return nil
        }
        if marker == nil { marker = suffixMarker?.marker }
        if sign == .none, k > 0 {
            let c = before[k - 1]
            if isMinus(c) {
                sign = .negative
            } else if c == "+" {
                sign = .positive
            } else if c == "(", closesParenthesis, marker != nil || (number.readings.first?.fractionDigits ?? 0) > 0 {
                // "(12.50)" is a negative amount; "(3)" is a count, as in "Items (3)".
                sign = .negative
            }
        }
        let printed = (sign == .negative ? "-" : (sign == .positive ? "+" : "")) + (marker?.printed ?? "") + number.printed
        return ScreenshotMoneyToken(number: number, marker: marker, sign: sign, offset: range.location, printed: printed)
    }

    private static func markerEnding(_ chars: [Character], at end: Int) -> (length: Int, marker: ScreenshotCurrencyMarker)? {
        guard end > 0 else { return nil }
        for (text, marker) in ScreenshotCurrencies.symbols {
            let t = Array(text)
            guard end >= t.count, Array(chars[(end - t.count)..<end]) == t else { continue }
            // A letter symbol ("Rs", "KD") must start a word.
            if t.first?.isLetter == true, end - t.count > 0, chars[end - t.count - 1].isLetter { continue }
            return (t.count, marker)
        }
        if end >= 3 {
            let code = String(chars[(end - 3)..<end])
            let startsWord = end == 3 || !chars[end - 4].isLetter
            if startsWord, code.allSatisfy({ $0.isASCII && $0.isUppercase }), ScreenshotCurrencies.allCodes.contains(code) {
                return (3, .code(code))
            }
        }
        return nil
    }

    private static func markerStarting(_ chars: [Character], at start: Int) -> (length: Int, marker: ScreenshotCurrencyMarker)? {
        guard start < chars.count else { return nil }
        for (text, marker) in ScreenshotCurrencies.symbols {
            let t = Array(text)
            guard start + t.count <= chars.count, Array(chars[start..<(start + t.count)]) == t else { continue }
            if t.last?.isLetter == true, start + t.count < chars.count, chars[start + t.count].isLetter { continue }
            return (t.count, marker)
        }
        if start + 3 <= chars.count {
            let code = String(chars[start..<(start + 3)])
            let endsWord = start + 3 == chars.count || !chars[start + 3].isLetter
            if endsWord, code.allSatisfy({ $0.isASCII && $0.isUppercase }), ScreenshotCurrencies.allCodes.contains(code) {
                return (3, .code(code))
            }
        }
        return nil
    }
}
