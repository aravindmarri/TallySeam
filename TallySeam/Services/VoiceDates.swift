import Foundation

// Momentum Phase 9: the day a spoken payment happened. Relative words ("yesterday", "last Friday", "two
// days ago") are counted from the device's calendar, time zone and today. A day that can be read two ways
// offers both and waits for the user; a day after today is never treated as done without confirmation;
// and a spoken day is never replaced by today.

struct VoiceDateReading: Equatable, Sendable {
    var field: CaptureField<Date>
    /// The words that named the day ("last Friday").
    var said: String
    var isFuture: Bool
    /// Token positions of the words, so a day said before the first amount can apply to every payment.
    var start: Int
    var end: Int
}

enum VoiceDates {
    static func label(_ date: Date, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.abbreviated).month(.abbreviated).day()
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        return date.formatted(style)
    }

    private static func noon(_ date: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
    }

    private static func daysAgo(_ n: Int, now: Date, calendar: Calendar) -> Date {
        noon(calendar.date(byAdding: .day, value: -n, to: now) ?? now, calendar: calendar)
    }

    private static func quoted(_ s: String) -> String { "\u{201C}\(s)\u{201D}" }

    /// The first day named in `tokens[start...end]`, or nil when none is.
    static func read(_ tokens: [VoiceToken], from start: Int, to end: Int, now: Date, calendar: Calendar) -> VoiceDateReading? {
        guard start <= end, start >= 0, end < tokens.count else { return nil }
        func word(_ k: Int) -> String? { k >= 0 && k < tokens.count && tokens[k].kind == .word ? tokens[k].text : nil }
        func clear(_ date: Date, _ reason: String, _ s: Int, _ e: Int, said: String) -> VoiceDateReading {
            VoiceDateReading(field: .detected(date, reasons: [reason]), said: said, isFuture: false, start: s, end: e)
        }
        func future(_ date: Date, _ s: Int, _ e: Int, said: String) -> VoiceDateReading {
            VoiceDateReading(field: .confirm(date, reasons: ["You said \(quoted(said)): that day is after today."]), said: said, isFuture: true,
                             start: s, end: e)
        }
        let todayWeekday = calendar.component(.weekday, from: now)

        for k in start...end {
            let t = tokens[k]
            if t.kind == .slashDate, t.slash.count == 3 {
                return slashDate(t, at: k, now: now, calendar: calendar)
            }
            guard t.kind == .word else { continue }
            let x = t.text
            if x == "today" || x == "tonight" || (x == "this" && ["morning", "afternoon", "evening"].contains(word(k + 1) ?? ""))
                || (x == "just" && word(k + 1) == "now") || (x == "earlier" && word(k + 1) == "today") {
                let said = (x == "today" || x == "tonight") ? x : "\(x) \(word(k + 1) ?? "")"
                return clear(now, "You said \(quoted(said))", k, x == "today" || x == "tonight" ? k : k + 1, said: said)
            }
            if x == "yesterday" {
                let d = daysAgo(1, now: now, calendar: calendar)
                return clear(d, "You said \(quoted("yesterday")) (\(label(d, calendar: calendar)))", k, k, said: "yesterday")
            }
            if x == "day", word(k + 1) == "before", word(k + 2) == "yesterday" {
                let d = daysAgo(2, now: now, calendar: calendar)
                return clear(d, "You said \(quoted("the day before yesterday")) (\(label(d, calendar: calendar)))", k, k + 2,
                             said: "the day before yesterday")
            }
            if x == "last", word(k + 1) == "night" {
                let d = daysAgo(1, now: now, calendar: calendar)
                if calendar.component(.hour, from: now) < 5 {
                    return VoiceDateReading(field: .multiple([d, now], reasons: ["\(quoted("Last night")) could be today or yesterday this early. Choose the day."]),
                                            said: "last night", isFuture: false, start: k, end: k + 1)
                }
                return clear(d, "You said \(quoted("last night")) (\(label(d, calendar: calendar)))", k, k + 1, said: "last night")
            }
            if x == "tomorrow" {
                return future(noon(calendar.date(byAdding: .day, value: 1, to: now) ?? now, calendar: calendar), k, k, said: "tomorrow")
            }
            if x == "ago", let unit = word(k - 1), ["day", "days", "week", "weeks"].contains(unit) {
                let before = k - 2 >= 0 ? tokens[k - 2] : nil
                var count: Int?
                var exact = unit.hasPrefix("day")
                var countWords = before?.spoken ?? ""
                if let n = before?.wholeNumber, before?.kind == .number {
                    count = n
                } else if before?.isWord("a") == true {
                    count = 1
                } else if before?.isWord("couple") == true || (before?.isWord("of") == true && word(k - 3) == "couple") {
                    count = 2
                    exact = false
                    countWords = "a couple of"
                } else if before?.isWord("few") == true {
                    count = 3
                    exact = false
                    countWords = "a few"
                }
                if let count {
                    let days = count * (unit.hasPrefix("week") ? 7 : 1)
                    guard days <= 366 else { continue }
                    let d = daysAgo(days, now: now, calendar: calendar)
                    let said = "\(countWords) \(unit) ago"
                    let reason = "You said \(quoted(said)) (\(label(d, calendar: calendar)))"
                    if exact { return clear(d, reason, k - 2, k, said: said) }
                    return VoiceDateReading(field: .confirm(d, reasons: [reason, "That isn't an exact day. Check it."]), said: said, isFuture: false,
                                            start: k - 2, end: k)
                }
            }
            if x == "last", let next = word(k + 1), next == "week" || next == "month" {
                let d = next == "week" ? daysAgo(7, now: now, calendar: calendar)
                    : noon(calendar.date(byAdding: .month, value: -1, to: now) ?? now, calendar: calendar)
                return VoiceDateReading(field: .confirm(d, reasons: ["You said \(quoted("last \(next)")), which isn't a single day. Choose the day."]),
                                        said: "last \(next)", isFuture: false, start: k, end: k + 1)
            }
            if let target = VoiceText.weekdays[x] {
                return weekday(target, name: x, modifier: word(k - 1), at: k, todayWeekday: todayWeekday, now: now, calendar: calendar)
            }
            if let month = VoiceText.months[x], x != "may" || (k + 1 < tokens.count && [VoiceToken.Kind.number, .ordinal].contains(tokens[k + 1].kind)) {
                // "December 5", "December 5th, 2026", "December the 5th", "December fifth"
                var j = k + 1
                if word(j) == "the" { j += 1 }
                if j < tokens.count, let day = tokens[j].wholeNumber {
                    var e = j
                    var year: Int?
                    var y = j + 1
                    if y < tokens.count, tokens[y].kind == .separator, tokens[y].text == "," { y += 1 }
                    if y < tokens.count, tokens[y].kind == .number, let n = tokens[y].wholeNumber, (2000...2100).contains(n) {
                        year = n
                        e = y
                    }
                    return monthDay(month, day, year: year, said: "\(t.raw) \(tokens[j].spoken)", start: k, end: e, now: now, calendar: calendar)
                }
            }
            if x == "the", k + 1 < tokens.count, tokens[k + 1].kind == .ordinal, let day = tokens[k + 1].wholeNumber {
                if word(k + 2) == "of", let m = word(k + 3).flatMap({ VoiceText.months[$0] }) {
                    return monthDay(m, day, year: nil, said: "the \(tokens[k + 1].spoken) of \(tokens[k + 3].raw)", start: k, end: k + 3,
                                    now: now, calendar: calendar)
                }
                if let m = word(k + 2).flatMap({ VoiceText.months[$0] }) {
                    return monthDay(m, day, year: nil, said: "the \(tokens[k + 1].spoken) \(tokens[k + 2].raw)", start: k, end: k + 2,
                                    now: now, calendar: calendar)
                }
                return dayOfMonth(day, said: "the \(tokens[k + 1].spoken)", start: k, end: k + 1, now: now, calendar: calendar)
            }
        }
        // Day first: "5th December", "5 December", "5th of December"
        for k in start...end {
            let t = tokens[k]
            guard t.kind == .number || t.kind == .ordinal, let day = t.wholeNumber, day >= 1, day <= 31 else { continue }
            var j = k + 1
            if word(j) == "of" { j += 1 }
            if let m = word(j).flatMap({ VoiceText.months[$0] }) {
                var year: Int?
                var e = j
                if j + 1 < tokens.count, tokens[j + 1].kind == .number, let n = tokens[j + 1].wholeNumber, (2000...2100).contains(n) {
                    year = n
                    e = j + 1
                }
                return monthDay(m, day, year: year, said: "\(t.spoken) \(tokens[j].raw)", start: k, end: e, now: now, calendar: calendar)
            }
        }
        return nil
    }

    // MARK: Forms

    private static func weekday(_ target: Int, name: String, modifier: String?, at k: Int, todayWeekday: Int, now: Date,
                                calendar: Calendar) -> VoiceDateReading {
        let back = (todayWeekday - target + 7) % 7
        let modifierUsed = ["last", "this", "next", "past", "on"].contains(modifier ?? "") ? modifier : nil
        let start = modifierUsed == nil ? k : k - 1
        let said = modifierUsed.map { $0 == "on" ? name : "\($0) \(name)" } ?? name
        let day = name.prefix(1).uppercased() + name.dropFirst()
        switch modifierUsed {
        case "next"?:
            let forward = (target - todayWeekday + 7) % 7
            let d = noon(calendar.date(byAdding: .day, value: forward == 0 ? 7 : forward, to: now) ?? now, calendar: calendar)
            return VoiceDateReading(field: .confirm(d, reasons: ["You said \(quoted(said)): that day is after today."]), said: said, isFuture: true,
                                    start: start, end: k)
        case "this"?:
            let first = calendar.firstWeekday
            let todayPosition = (todayWeekday - first + 7) % 7
            let targetPosition = (target - first + 7) % 7
            if targetPosition == todayPosition {
                return VoiceDateReading(field: .detected(now, reasons: ["You said \(quoted(said)), which is today"]), said: said, isFuture: false,
                                        start: start, end: k)
            }
            let d = noon(calendar.date(byAdding: .day, value: targetPosition - todayPosition, to: now) ?? now, calendar: calendar)
            if targetPosition < todayPosition {
                return VoiceDateReading(field: .detected(d, reasons: ["You said \(quoted(said)) (\(label(d, calendar: calendar)))"]), said: said,
                                        isFuture: false, start: start, end: k)
            }
            return VoiceDateReading(field: .confirm(d, reasons: ["You said \(quoted(said)): that day is after today."]), said: said, isFuture: true,
                                    start: start, end: k)
        case "last"?, "past"?:
            let b = back == 0 ? 7 : back
            let d = daysAgo(b, now: now, calendar: calendar)
            if b <= 2 {
                let earlier = daysAgo(b + 7, now: now, calendar: calendar)
                return VoiceDateReading(field: .multiple([earlier, d], reasons: [
                    "\(quoted(said)) could mean \(label(d, calendar: calendar)) or \(label(earlier, calendar: calendar)). Choose the day.",
                ]), said: said, isFuture: false, start: start, end: k)
            }
            return VoiceDateReading(field: .detected(d, reasons: ["You said \(quoted(said)) (\(label(d, calendar: calendar)))"]), said: said,
                                    isFuture: false, start: start, end: k)
        default:
            if back == 0 {
                return VoiceDateReading(field: .multiple([daysAgo(7, now: now, calendar: calendar), now],
                                                         reasons: ["Today is \(day): choose today or a week ago."]),
                                        said: said, isFuture: false, start: start, end: k)
            }
            let d = daysAgo(back, now: now, calendar: calendar)
            return VoiceDateReading(field: .detected(d, reasons: ["You said \(quoted(said)) (\(label(d, calendar: calendar)))"]), said: said,
                                    isFuture: false, start: start, end: k)
        }
    }

    private static func monthDay(_ month: Int, _ day: Int, year: Int?, said: String, start: Int, end: Int, now: Date,
                                 calendar: Calendar) -> VoiceDateReading {
        let currentYear = calendar.forStoredYears.component(.year, from: now)
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        func reading(_ field: CaptureField<Date>, future: Bool = false) -> VoiceDateReading {
            VoiceDateReading(field: field, said: said, isFuture: future, start: start, end: end)
        }
        if let year {
            guard let d = ScreenshotExtractor.day(year: year, month: month, day: day, now: now, calendar: calendar) else {
                return reading(.notFound("\(quoted("\(said) \(year)")) isn't a date that can be used. Choose the day."))
            }
            if d >= startOfTomorrow {
                return reading(.confirm(d, reasons: ["You said \(quoted("\(said) \(year)")): that day is after today."]), future: true)
            }
            return reading(.detected(calendar.isDate(d, inSameDayAs: now) ? now : d, reasons: ["You said \(quoted("\(said) \(year)"))"]))
        }
        guard let thisYear = ScreenshotExtractor.day(year: currentYear, month: month, day: day, now: now, calendar: calendar) else {
            return reading(.notFound("\(quoted(said)) isn't a real date. Choose the day."))
        }
        if thisYear >= startOfTomorrow {
            guard let lastYear = ScreenshotExtractor.day(year: currentYear - 1, month: month, day: day, now: now, calendar: calendar) else {
                return reading(.notFound("\(quoted(said)) isn't a real date. Choose the day."))
            }
            return reading(.confirm(lastYear, reasons: ["You said \(quoted(said)). That day hasn't come yet this year, so last year's is suggested."]))
        }
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: thisYear), to: calendar.startOfDay(for: now)).day ?? 0
        if days > 183 {
            return reading(.confirm(thisYear, reasons: ["You said \(quoted(said)), more than six months ago. Check the year."]))
        }
        let value = calendar.isDate(thisYear, inSameDayAs: now) ? now : thisYear
        return reading(.detected(value, reasons: ["You said \(quoted(said)) (\(label(thisYear, calendar: calendar)))"]))
    }

    /// "the 5th" with no month: this month if that day has come, otherwise last month. Always confirmed.
    private static func dayOfMonth(_ day: Int, said: String, start: Int, end: Int, now: Date, calendar: Calendar) -> VoiceDateReading {
        let parts = calendar.forStoredYears.dateComponents([.year, .month, .day], from: now)
        var year = parts.year ?? 2000
        var month = parts.month ?? 1
        if day > (parts.day ?? 1) {
            month -= 1
            if month == 0 { month = 12; year -= 1 }
        }
        guard let d = ScreenshotExtractor.day(year: year, month: month, day: day, now: now, calendar: calendar) else {
            return VoiceDateReading(field: .notFound("\(quoted(said)) isn't a real date this month. Choose the day."), said: said, isFuture: false,
                                    start: start, end: end)
        }
        return VoiceDateReading(field: .confirm(d, reasons: ["You said \(quoted(said)) but no month, so \(label(d, calendar: calendar)) is suggested."]),
                                said: said, isFuture: false, start: start, end: end)
    }

    /// Typed "12/5" or "12/5/2026": both readings when the numbers allow it, never a guess.
    private static func slashDate(_ t: VoiceToken, at k: Int, now: Date, calendar: Calendar) -> VoiceDateReading {
        let a = t.slash[0], b = t.slash[1]
        let typedYear = t.slash[2]
        let year = typedYear == 0 ? calendar.forStoredYears.component(.year, from: now) : (typedYear < 100 ? 2000 + typedYear : typedYear)
        let pairs = a == b ? [(a, b)] : [(a, b), (b, a)]
        let options = pairs.compactMap { ScreenshotExtractor.day(year: year, month: $0.0, day: $0.1, now: now, calendar: calendar) }
        let startOfTomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) ?? now
        if options.count == 2 {
            return VoiceDateReading(field: .multiple(options, reasons: ["\(quoted(t.raw)) could mean either day: day and month aren't guessed."]),
                                    said: t.raw, isFuture: false, start: k, end: k)
        }
        guard let only = options.first else {
            return VoiceDateReading(field: .notFound("\(quoted(t.raw)) isn't a date that can be used. Choose the day."), said: t.raw, isFuture: false,
                                    start: k, end: k)
        }
        return VoiceDateReading(field: .confirm(only, reasons: ["Typed as \(quoted(t.raw))"]), said: t.raw, isFuture: only >= startOfTomorrow,
                                start: k, end: k)
    }
}
