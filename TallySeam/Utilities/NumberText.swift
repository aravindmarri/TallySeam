import Foundation

/// Numbers typed, pasted or imported in the digits of any script ("١٢٣٤٫٥٦", "१२३४.५६", "１２３４．５６"), rewritten with the
/// digits 0 to 9 that every amount, rate and date parser of TallySeam reads. Nothing is ever dropped or guessed: text that
/// can be read in two ways is refused, so that the person corrects it.
enum NumberText {
    /// "٫", the decimal separator, and "٬", the thousands separator, that go with Arabic digits. Unlike "." and "," neither
    /// has a second meaning.
    static let decimalSeparator: Character = "\u{066B}"
    static let groupSeparator: Character = "\u{066C}"
    /// "،" is the comma of Arabic text. Between digits it is a decimal separator for some and a thousands separator for others.
    private static let arabicComma: Character = "\u{060C}"

    /// The value of a digit in any script, and the script's own zero. nil for anything else, such as "½" or "五".
    private static func digit(_ c: Character) -> (value: Int, zero: UInt32)? {
        guard c.unicodeScalars.count == 1, let s = c.unicodeScalars.first else { return nil }
        if s.isASCII { return ("0"..."9").contains(s) ? (Int(s.value) - 48, 48) : nil }
        guard s.properties.generalCategory == .decimalNumber, let value = c.wholeNumberValue else { return nil }
        return (value, s.value - UInt32(value))
    }

    static func isDigit(_ c: Character) -> Bool { digit(c) != nil }

    /// `text` with the digits 0 to 9, "." as the decimal separator wherever "٫" stood, and without "٬". nil when
    /// - digits of two scripts are mixed,
    /// - "٫" comes twice, together with "." or ",", or before more than `fractionDigits` digits,
    /// - "٬" doesn't separate thousands, or
    /// - "،" stands between digits.
    ///
    /// "." and "," stay as they are, because what they mean is for the caller to decide, as with ordinary digits.
    static func western(_ text: String, fractionDigits: Int) -> String? {
        if text.utf8.allSatisfy({ $0 < 128 }) { return text }
        var scripts = Set<UInt32>(), out = "", explicit = 0, plain = 0, groups: [Int] = [], fraction: Int?
        let characters = Array(text)
        for (i, c) in characters.enumerated() {
            if let d = digit(c) {
                scripts.insert(d.zero)
                out.append(Character(String(d.value)))
                if fraction != nil { fraction! += 1 } else if groups.isEmpty { groups = [1] } else { groups[groups.count - 1] += 1 }
                continue
            }
            switch c {
            case decimalSeparator:
                explicit += 1
                fraction = 0
                out.append(".")
            case groupSeparator:
                // Only inside the whole part, and only after a digit.
                guard fraction == nil, let last = groups.last, last > 0 else { return nil }
                groups.append(0)
            case arabicComma:
                guard i == 0 || i == characters.count - 1 || digit(characters[i - 1]) == nil || digit(characters[i + 1]) == nil else { return nil }
                out.append(c)
            case ".", "\u{FF0E}":
                plain += 1
                // What follows isn't a thousands group any more.
                if groups.count > 1, fraction == nil { fraction = 0 }
                out.append(".")
            case ",", "\u{FF0C}":
                plain += 1
                guard groups.count <= 1 else { return nil }
                out.append(",")
            default:
                out.append(c)
            }
        }
        guard scripts.count <= 1, explicit <= 1, explicit == 0 || plain == 0 else { return nil }
        if explicit == 1, (fraction ?? 0) > fractionDigits { return nil }
        if groups.count > 1 {
            // "١٬٢٣٤٬٥٦٧", or the Indian "१٬२३٬४५६".
            guard let first = groups.first, (1...3).contains(first), groups.last == 3 else { return nil }
            let middle = groups.dropFirst().dropLast()
            guard middle.allSatisfy({ $0 == 3 }) || (first <= 2 && middle.allSatisfy { $0 == 2 }) else { return nil }
        }
        return out
    }

    /// A whole number a person typed: days, months, the last digits of a card. nil when scripts are mixed.
    static func wholeNumber(_ text: String) -> Int? {
        western(text.trimmingCharacters(in: .whitespacesAndNewlines), fractionDigits: 0).flatMap { Int($0) }
    }

    /// One line of a document, letter for letter: digits become 0 to 9, "٫" becomes "." and "٬" becomes ",". The readers of
    /// documents decide which parts are amounts, and ask about those that can mean two things.
    static func line(_ text: String) -> String {
        if text.utf8.allSatisfy({ $0 < 128 }) { return text }
        return String(text.map { c in
            if let d = digit(c) { return Character(String(d.value)) }
            switch c {
            case decimalSeparator, "\u{FF0E}": return "."
            case groupSeparator, "\u{FF0C}": return ","
            default: return c
            }
        })
    }
}
