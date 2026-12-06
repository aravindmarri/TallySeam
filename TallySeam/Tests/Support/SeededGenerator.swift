import Foundation
@testable import TallySeam

/// SplitMix64 with a fixed seed, so every fuzz run sees exactly the same inputs.
/// The helpers use their own bounded sampling instead of the standard library's
/// `random(in:using:)`, whose algorithm may change between toolchains. Synthetic data only.
struct SeededGenerator: RandomNumberGenerator {
    static let defaultSeed: UInt64 = 0x5EED_0001

    private(set) var state: UInt64

    init(seed: UInt64 = SeededGenerator.defaultSeed) {
        state = seed
    }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    // MARK: Numbers

    /// A value in `range`, by rejection sampling (no modulo bias).
    mutating func int64(in range: ClosedRange<Int64>) -> Int64 {
        let span = UInt64(bitPattern: range.upperBound &- range.lowerBound)
        if span == UInt64.max { return Int64(bitPattern: next()) }
        let bound = span + 1
        let threshold = (0 &- bound) % bound
        var r = next()
        while r < threshold { r = next() }
        return range.lowerBound &+ Int64(bitPattern: r % bound)
    }

    mutating func int(in range: ClosedRange<Int>) -> Int {
        Int(int64(in: Int64(range.lowerBound)...Int64(range.upperBound)))
    }

    mutating func bool() -> Bool {
        next() & 1 == 1
    }

    /// True `percent` times in 100.
    mutating func chance(_ percent: Int) -> Bool {
        int(in: 0...99) < percent
    }

    mutating func pick<T>(_ items: [T]) -> T {
        items[int(in: 0...(items.count - 1))]
    }

    /// A UUID made from two draws, so ids (and any sort that breaks ties on them) are reproducible.
    mutating func uuid() -> UUID {
        let a = next(), b = next()
        func byte(_ v: UInt64, _ i: UInt64) -> UInt8 { UInt8(truncatingIfNeeded: v >> (i * 8)) }
        return UUID(uuid: (byte(a, 0), byte(a, 1), byte(a, 2), byte(a, 3), byte(a, 4), byte(a, 5), byte(a, 6), byte(a, 7),
                           byte(b, 0), byte(b, 1), byte(b, 2), byte(b, 3), byte(b, 4), byte(b, 5), byte(b, 6), byte(b, 7)))
    }

    /// Values at and around the Int64 limits and the app's amount cap.
    static let limitValues: [Int64] = {
        let cap = CurrencyMath.maximumMinorUnits
        return [Int64.min, Int64.min + 1, -cap - 1, -cap, -cap + 1, -1, 0, 1, cap - 1, cap, cap + 1, Int64.max - 1, Int64.max]
    }()

    /// A limit value, a value a little away from one, a value within ±cap, or any Int64.
    mutating func int64NearLimits() -> Int64 {
        let cap = CurrencyMath.maximumMinorUnits
        switch int(in: 0...3) {
        case 0:
            return pick(Self.limitValues)
        case 1:
            let base = pick(Self.limitValues)
            let (moved, overflow) = base.addingReportingOverflow(int64(in: -1_000...1_000))
            return overflow ? base : moved
        case 2:
            return int64(in: -cap...cap)
        default:
            return Int64(bitPattern: next())
        }
    }

    // MARK: Text

    static let digitCharacters: [String] = ["0", "1", "2", "3", "4", "5", "6", "7", "8", "9"]

    static let plainCharacters: [String] = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789").map { String($0) }

    /// Characters that break naive parsers: delimiters, quotes, line breaks, control and format
    /// characters, a byte order mark, a bidi override, a lone combining mark and joiner, emoji,
    /// non-ASCII digits and minus signs, and formula prefixes.
    static let hostileCharacters: [String] = [
        ",", ";", "\t", "\"", "'", "\n", "\r", "\r\n", " ", "\u{00A0}", "\u{0000}", "\u{FEFF}", "\u{202E}", "\u{200B}",
        "\u{200D}", "\u{0301}", "\u{2028}", "\u{FFFD}", "=", "+", "-", "@", "(", ")", "$", "\u{20AC}", "\u{20B9}", "\u{00A5}",
        "%", ".", "\u{2212}", "\u{0663}", "\u{FF15}", "\u{00E9}", "\u{1F600}", "\u{1F469}\u{200D}\u{1F469}\u{200D}\u{1F467}",
        "\u{1F1FA}\u{1F1F8}", "\\", "/", "<", ">", "{", "}", "[", "]", ":", "#",
    ]

    mutating func string(from alphabet: [String], length: ClosedRange<Int>) -> String {
        var s = ""
        let count = int(in: length)
        for _ in 0..<count { s += pick(alphabet) }
        return s
    }

    /// Mostly letters and digits, with hostile characters mixed in.
    mutating func hostileString(maxLength: Int) -> String {
        var s = ""
        let count = int(in: 0...maxLength)
        for _ in 0..<count { s += chance(30) ? pick(Self.hostileCharacters) : pick(Self.plainCharacters) }
        return s
    }

    mutating func digits(_ count: ClosedRange<Int>) -> String {
        string(from: Self.digitCharacters, length: count)
    }

    /// An amount cell as banks, users and OCR write them, often malformed: signs, parentheses,
    /// CR/DR, currency symbols and codes, grouping separators, 1 to 25 integer digits, extra
    /// fraction digits, and now and then non-ASCII digits or a stray character.
    mutating func amountCell() -> String {
        let prefixes = ["", "", "", "$", "\u{20AC}", "\u{20B9}", "USD ", "-", "+", "(", "\u{2212}", " ", "\u{00A0}", "-$", "$-"]
        let suffixes = ["", "", "", ")", "-", " CR", " DR", "CR", "dr", "%", " ", "\u{00A0}USD"]
        let separators = [",", ".", "'", " ", "\u{00A0}"]
        let stray = [" ", "\u{00A0}", "x", "%", "$", "'", "\u{200B}", ",", ".", "-", "+"]
        var number = ""
        let count = int(in: 1...25)
        for i in 0..<count {
            if i > 0, chance(15) { number += pick(separators) }
            number += chance(3) ? pick(["\u{0663}", "\u{FF15}"]) : pick(Self.digitCharacters)
        }
        if chance(60) { number += pick([".", ","]) + digits(0...4) }
        var s = pick(prefixes) + number + pick(suffixes)
        if chance(5) {
            let offset = int(in: 0...s.count)
            s.insert(contentsOf: pick(stray), at: s.index(s.startIndex, offsetBy: offset))
        }
        return s
    }

    /// Decimal text such as "-12345.678".
    mutating func decimalText(maxIntegerDigits: Int = 20, maxFractionDigits: Int = 4) -> String {
        let sign = chance(30) ? "-" : ""
        let integer = digits(1...maxIntegerDigits)
        let fractionCount = int(in: 0...maxFractionDigits)
        return fractionCount == 0 ? sign + integer : sign + integer + "." + digits(fractionCount...fractionCount)
    }

    mutating func decimalAmount(maxIntegerDigits: Int = 20, maxFractionDigits: Int = 4) -> Decimal {
        Decimal(string: decimalText(maxIntegerDigits: maxIntegerDigits, maxFractionDigits: maxFractionDigits),
                locale: Locale(identifier: "en_US_POSIX")) ?? 0
    }

    // MARK: Mutation

    /// `text` with one to four edits: an inserted hostile character, a deleted or duplicated range,
    /// or a character replaced by a quote, delimiter or line break.
    mutating func mutated(_ text: String) -> String {
        var chars = Array(text)
        let edits = int(in: 1...4)
        for _ in 0..<edits {
            switch int(in: 0...3) {
            case 0:
                let at = int(in: 0...chars.count)
                chars.insert(contentsOf: Array(pick(Self.hostileCharacters)), at: at)
            case 1:
                guard !chars.isEmpty else { continue }
                let start = int(in: 0...(chars.count - 1))
                let end = Swift.min(chars.count, start + int(in: 1...8))
                chars.removeSubrange(start..<end)
            case 2:
                guard !chars.isEmpty else { continue }
                let start = int(in: 0...(chars.count - 1))
                let end = Swift.min(chars.count, start + int(in: 1...16))
                let copy = Array(chars[start..<end])
                chars.insert(contentsOf: copy, at: end)
            default:
                guard !chars.isEmpty else { continue }
                let at = int(in: 0...(chars.count - 1))
                chars[at] = pick(["\"", ",", ";", "\n", "\r\n", "\t"] as [Character])
            }
        }
        return String(chars)
    }

    mutating func bytes(_ count: ClosedRange<Int>) -> Data {
        var out = [UInt8]()
        let n = int(in: count)
        for _ in 0..<n { out.append(UInt8(truncatingIfNeeded: next())) }
        return Data(out)
    }

    /// `data` with one to eight edits: a flipped bit, a deleted, duplicated or truncated range,
    /// or inserted random bytes.
    mutating func mutatedBytes(_ data: Data) -> Data {
        var b = [UInt8](data)
        let edits = int(in: 1...8)
        for _ in 0..<edits {
            guard !b.isEmpty else {
                b.append(UInt8(truncatingIfNeeded: next()))
                continue
            }
            let at = int(in: 0...(b.count - 1))
            switch int(in: 0...4) {
            case 0:
                b[at] ^= UInt8(1) << UInt8(int(in: 0...7))
            case 1:
                b.removeSubrange(at..<Swift.min(b.count, at + int(in: 1...16)))
            case 2:
                let copy = Array(b[at..<Swift.min(b.count, at + int(in: 1...16))])
                b.insert(contentsOf: copy, at: at)
            case 3:
                b.insert(contentsOf: [UInt8](bytes(1...8)), at: at)
            default:
                b.removeSubrange(at...)
            }
        }
        return Data(b)
    }
}
