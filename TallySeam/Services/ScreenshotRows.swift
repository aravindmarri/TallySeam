import Foundation

// The rows of a screenshot that lists several transactions: which name lines belong to each amount, which day each row
// belongs to, and whether the list says a row is still pending. Fixed rules and positions only. When a date or a name
// can't be tied to a row with certainty, the row says so and the user fills it in: nothing is carried over or guessed.

extension ScreenshotExtractor {
    /// Rows below this height are often partly covered by a tab bar.
    static let edgeOfScreen = 0.88

    private static let weekdayWords: Set<String> = [
        "mon", "monday", "tue", "tues", "tuesday", "wed", "wednesday", "thu", "thur", "thurs", "thursday", "fri", "friday",
        "sat", "saturday", "sun", "sunday", "today", "yesterday", "posted", "on",
    ]
    /// A date beside one of these words is about the account, not about a transaction.
    private static let accountDateWords = ["due", "closing", "closes", "statement", "payment due", "scheduled", "autopay", "through", "since",
                                           "last updated", "as of", "updated"]
    /// Headings that end a "Pending" group.
    private static let settledHeadings = ["posted", "completed", "recent", "recent activity", "recent transactions", "transactions",
                                          "posted transactions", "completed transactions", "past transactions", "history"]

    // MARK: Names

    /// Lines that could be part of a merchant name: no amount, no date, not a status or a heading.
    static func plainLines(_ lines: [ScreenshotTextLine], _ norm: [String], amountLines: Set<Int>, dates: [DateReading]) -> Set<Int> {
        let dated = Set(dates.map(\.lineIndex))
        return Set(lines.indices.filter { i in
            !amountLines.contains(i) && !dated.contains(i) && standaloneStatus(norm[i]) == nil
                && !settledHeadings.contains(norm[i].trimmingCharacters(in: .whitespaces))
        })
    }

    /// The name beside the amount. A long name printed on two lines is joined when the amount sits between the lines and
    /// both are in capitals, as card apps print merchants, or when a dash or "&" shows that it goes on. Any other second
    /// line ("Food & Drink", "Debit card") is left out.
    static func listedName(at index: Int, lines: [ScreenshotTextLine], plain: Set<Int>) -> String {
        let line = lines[index]
        let amountPiece = line.pieces.last { !ScreenshotMoneyScanner.tokens(in: $0.text).isEmpty }
        let namePiece = line.pieces.first { ScreenshotMoneyScanner.tokens(in: $0.text).isEmpty && !rowName($0.text).isEmpty }
        let own = rowName(line.text)
        let amountY = amountPiece?.midY ?? line.midY

        struct Part { var text: String; var y: Double; var x: Double; var height: Double }
        func neighbor(_ i: Int, near y: Double, x: Double?) -> Part? {
            guard lines.indices.contains(i), plain.contains(i), !rowName(lines[i].text).isEmpty else { return nil }
            let l = lines[i]
            // The piece that starts where the name does: an icon to its left can be read as a letter.
            let piece = x.flatMap { x in l.pieces.first { abs($0.minX - x) <= 0.03 } }
            let part = Part(text: piece?.text ?? l.text, y: piece?.midY ?? l.midY, x: piece?.minX ?? l.minX, height: piece?.height ?? l.height)
            guard abs(part.y - y) <= max(line.height, part.height) * 2.2 else { return nil }
            if let x, abs(part.x - x) > 0.03 { return nil }
            return part
        }
        func joined(_ a: Part, _ b: Part) -> String? {
            let first = a.text.trimmingCharacters(in: .whitespaces), second = b.text.trimmingCharacters(in: .whitespaces)
            let goesOn = ["-", "–", "—", "&", "/"].contains { second.hasPrefix($0) || first.hasSuffix($0) }
            let capitals = [first, second].allSatisfy { $0.contains(where: \.isLetter) && $0 == $0.uppercased() }
            let sameSize = min(a.height, b.height) >= max(a.height, b.height) * 0.7
            guard goesOn || (capitals && sameSize && isBetween(amountY, a.y, b.y)) else { return nil }
            let name = rowName("\(first) \(second)")
            return name.isEmpty ? nil : name
        }

        if own.isEmpty {
            // The amount is alone on its line: the name is just above it, and may go on just below.
            guard index > 0, plain.contains(index - 1) else { return "" }
            let above = rowName(lines[index - 1].text)
            guard let a = neighbor(index - 1, near: amountY, x: nil), let b = neighbor(index + 1, near: amountY, x: a.x) else { return above }
            return isBetween(amountY, a.y, b.y) ? joined(a, b) ?? above : above
        }
        guard let namePiece else { return own }
        let mine = Part(text: namePiece.text, y: namePiece.midY, x: namePiece.minX, height: namePiece.height)
        if let below = neighbor(index + 1, near: mine.y, x: mine.x), let name = joined(mine, below) { return name }
        if let above = neighbor(index - 1, near: mine.y, x: mine.x), isBetween(amountY, above.y, mine.y) {
            // The amount was read on the second line. Without a sign that the name goes on, the first line is the name.
            return joined(above, mine) ?? rowName(above.text)
        }
        return own
    }

    /// The amount is centred beside two lines of text.
    private static func isBetween(_ y: Double, _ a: Double, _ b: Double) -> Bool {
        let gap = abs(b - a)
        return gap > 0 && abs((a + b) / 2 - y) <= gap * 0.35
    }

    // MARK: Amount

    /// The amount of one row on its own.
    static func rowAmount(_ row: ScreenshotRowCandidate, currency: String) -> CaptureField<CaptureAmountChoice> {
        let printed = row.amount.printed
        let read = row.amount.number.minorUnits(currencyCode: currency)
        let choices = read.values.map { CaptureAmountChoice(minorUnits: $0, label: "Read from “\(printed)”", printed: printed) }
        guard let first = choices.first else { return .notFound("“\(printed)” can't be an amount in \(currency). Enter it yourself.") }
        if choices.count > 1 { return .multiple(choices, reasons: ["“\(printed)” can be read two ways in \(currency). It isn't guessed."]) }
        if read.unusual {
            return .confirm(first, reasons: ["“\(printed)” was read as \(CurrencyMath.format(first.minorUnits, currencyCode: currency)). Check it."])
        }
        return .detected(first, reasons: ["Printed in the list as “\(printed)”"])
    }

    // MARK: Days and status

    static func withDaysAndStatus(_ rows: [ScreenshotRowCandidate], lines: [ScreenshotTextLine], norm: [String], amountLines: Set<Int>,
                                  dates: [DateReading]) -> [ScreenshotRowCandidate] {
        let days = rowDays(rows.map(\.lineIndex), lines: lines, norm: norm, amountLines: amountLines, dates: dates)
        let statuses = rowStatuses(rows.map(\.lineIndex), lines: lines, norm: norm, amountLines: amountLines)
        return rows.map { row in
            var r = row
            r.day = days[row.lineIndex]
            r.status = statuses[row.lineIndex]
            r.isNearEdge = lines[row.lineIndex].midY > edgeOfScreen
            return r
        }
    }

    private static func day(_ readings: [DateReading]) -> ScreenshotRowDay? {
        // "Today, Dec 26" on an older screenshot: the printed date wins over the word.
        guard let r = readings.first(where: { $0.relative == nil }) ?? readings.first else { return nil }
        return ScreenshotRowDay(options: r.dates.sorted(), printed: r.printed, isExact: r.hadYear && r.relative == nil)
    }

    /// Lists print the date on the row, under each row, or once above a group of rows. The spacing and the indent tell the
    /// last two apart. When they don't, no row gets a date.
    private static func rowDays(_ rows: [Int], lines: [ScreenshotTextLine], norm: [String], amountLines: Set<Int>,
                                dates: [DateReading]) -> [Int: ScreenshotRowDay] {
        let byLine = Dictionary(grouping: dates, by: \.lineIndex)
        var result: [Int: ScreenshotRowDay] = [:]
        for r in rows { if let own = byLine[r] { result[r] = day(own) } }

        let dateLines = byLine.keys.sorted().filter { !amountLines.contains($0) && !ScreenshotTextRules.contains(norm[$0], accountDateWords) }
        let headings = dateLines.filter { isOnlyADate(lines[$0].text, byLine[$0] ?? []) }
        let open = rows.filter { result[$0] == nil }
        guard !open.isEmpty, !dateLines.isEmpty else { return result }

        // For each date: how far it is from the row above it, and from the row below it.
        var below: [Double] = [], above: [Double] = [], indents: [Double] = []
        var dateUnder: [Int: Int] = [:]
        for d in dateLines {
            let previous = rows.last { $0 < d }, next = rows.first { $0 > d }
            if let previous {
                if dateUnder[previous] == nil { dateUnder[previous] = d }
                if let next {
                    below.append(lines[d].midY - lines[previous].midY)
                    above.append(lines[next].midY - lines[d].midY)
                }
            }
            if let near = next ?? previous { indents.append(lines[near].minX - lines[d].minX) }
        }
        func mean(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.reduce(0, +) / Double(v.count) }
        let isUnderRows = !below.isEmpty && mean(below) <= mean(above) * 0.6
        if isUnderRows {
            for r in open { if let d = dateUnder[r] { result[r] = day(byLine[d] ?? []) } }
            return result
        }
        let everyRowIsFollowed = rows.dropLast().allSatisfy { dateUnder[$0] != nil }
        let isHeading = !everyRowIsFollowed || mean(indents) > 0.05 || mean(above) < mean(below) * 0.75
            || (headings.first ?? .max) < (rows.first ?? 0)
        guard isHeading else { return result }
        for r in open {
            if let h = headings.last(where: { $0 < r }) { result[r] = day(byLine[h] ?? []) }
        }
        return result
    }

    /// "Dec 22", "Monday, Dec 22, 2025", "Today": a heading, with nothing else on the line.
    private static func isOnlyADate(_ text: String, _ readings: [DateReading]) -> Bool {
        var rest = text
        for r in readings { rest = rest.replacingOccurrences(of: r.printed, with: " ", options: .caseInsensitive) }
        return rest.lowercased().split(whereSeparator: { !$0.isLetter && !$0.isNumber }).allSatisfy { weekdayWords.contains(String($0)) }
    }

    /// A short line that only says a payment hasn't gone through, or didn't.
    private static func standaloneStatus(_ normalized: String) -> CapturePaymentStatus? {
        guard normalized.split(separator: " ").count <= 3 else { return nil }
        return unfinishedStatus(normalized)
    }

    private static func unfinishedStatus(_ normalized: String) -> CapturePaymentStatus? {
        guard let s = readStatus([normalized]).value, s.isWaiting || s.neverRecorded else { return nil }
        return s
    }

    /// On the row, just under it, or as the heading of a group ("Pending"), which lasts until a heading such as "Posted".
    private static func rowStatuses(_ rows: [Int], lines: [ScreenshotTextLine], norm: [String], amountLines: Set<Int>) -> [Int: CapturePaymentStatus] {
        var result: [Int: CapturePaymentStatus] = [:]
        var group: CapturePaymentStatus?
        for i in lines.indices {
            if rows.contains(i) {
                result[i] = unfinishedStatus(norm[i]) ?? group
                continue
            }
            guard !amountLines.contains(i) else { continue }
            if settledHeadings.contains(norm[i].trimmingCharacters(in: .whitespaces)) { group = nil; continue }
            guard let status = unfinishedStatus(norm[i]) else { continue }
            let isShort = standaloneStatus(norm[i]) != nil
            let previous = rows.last { $0 < i }, next = rows.first { $0 > i }
            let toPrevious = previous.map { lines[i].midY - lines[$0].midY } ?? .infinity
            let toNext = next.map { lines[$0].midY - lines[i].midY } ?? .infinity
            if let previous, toPrevious <= max(lines[i].height, lines[previous].height) * 3, toPrevious <= toNext {
                result[previous] = status
            } else if isShort {
                group = status
            }
        }
        return result
    }
}
