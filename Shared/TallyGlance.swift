import Foundation

// Momentum Phase 12: what TallySeam's widgets may show, and where it is kept. Compiled into the app and into the
// widget extension, so it depends on Foundation only.
//
// Privacy rules (applied by the app when it builds a glance, and again by the widget when it reads one):
// - Every glance has a level (`WidgetPrivacyLevel`), and holds only what that level allows. What may not be shown isn't
//   marked as hidden: it is never written.
// - While TallySeam's app lock is on, a glance holds nothing but that fact until the user chooses otherwise for the time
//   the lock is on, and it never holds an amount then. Widgets offer actions.
// - Amounts appear only after the user chooses "Show Amounts", which needs the app lock to be off.
// - When TallySeam can't read whether its app lock is on, a glance says the same as with the lock on.
// - Never a merchant, title, note, account, category or transaction, nor an income, a balance or the net worth. Counts,
//   states, and at most three figures: today's allowance, what is left of it, and what is left of the month's budget.
// - The file is kept in the App Group container. An app signed without the App Group has no such container: nothing is
//   written anywhere then, and both Settings > Widgets and the widgets say so.
//
// A glance also holds the next two days, as TallySeam would show them on those mornings with nothing new recorded, so a
// widget moves on at midnight (and into a new month) without the app being opened. After that its figures are out of
// date and widgets ask to open TallySeam instead of showing them.

struct TallyGlance: Codable, Equatable, Sendable {
    static let currentVersion = 1

    struct Allowance: Codable, Equatable, Sendable {
        var currencyCode: String
        /// "onTrack", "overToday" or "budgetUsedUp".
        var status: String
        var daysLeft: Int
        /// nil unless amounts are shown.
        var leftTodayMinorUnits: Int64?
        /// nil unless amounts are shown.
        var dailyAllowanceMinorUnits: Int64?
        /// How many tenths of today's allowance are spent, rounded down, so it can't be turned back into an amount. 10 once
        /// nothing is left. nil in earlier versions.
        var spentTenths: Int?
    }

    /// Where today's Daily Tally stands, how many days in a row are reviewed, and a review of the last month or week that is
    /// ready to be read.
    struct Review: Codable, Equatable, Sendable {
        enum State: String, Codable, Sendable { case open, reviewed, changed }
        enum Ready: String, Codable, Sendable { case month, week }
        var state: State
        var streak: Int
        var ready: Ready?
    }

    /// What is coming up in the next seven days. How many, never which or how much.
    struct Outlook: Codable, Equatable, Sendable {
        var billsDue: Int
        var billsLate: Int
        /// Days until the first of them is due, late ones left out. nil when none is.
        var nextDueInDays: Int?
        var renewals: Int
        /// TallySeam expects that a statement can be imported. It knows nothing about the bank.
        var statementExpected: Bool
    }

    /// This month's overall budget.
    struct BudgetState: Codable, Equatable, Sendable {
        /// How many tenths are spent, rounded down, at most 10.
        var spentTenths: Int
        /// More was spent than the budget.
        var isOver: Bool
        /// nil unless amounts are shown. Negative when over.
        var leftMinorUnits: Int64?
        var currencyCode: String
    }

    struct Ring: Codable, Equatable, Sendable, Identifiable {
        var id: String
        var title: String
        var symbol: String
        /// nil when the ring isn't measured yet.
        var completed: Int?
        var total: Int?
        var isComplete: Bool

        var fraction: Double? {
            guard let completed, let total, total > 0 else { return nil }
            return min(1, max(0, Double(completed) / Double(total)))
        }
    }

    /// One of the coming days, worked out from what is recorded now.
    struct Day: Codable, Equatable, Sendable {
        /// yyyy-MM-dd
        var day: String
        var allowance: Allowance?
        var rings: [Ring]
        /// As in the glance itself.
        var allowanceUnavailable: Bool?
        var review: Review?
        var outlook: Outlook?
        var budget: BudgetState?

        /// Only what `level` allows, without what was switched off.
        func limited(to level: WidgetPrivacyLevel, without hidden: Set<GlanceDetail>) -> Day {
            var d = self
            if level < .progress || hidden.contains(.progress) {
                d.rings = []
                d.review = nil
            }
            d.rings = Array(d.rings.prefix(4))
            if let streak = d.review?.streak { d.review?.streak = max(0, min(streak, 9_999)) }
            if level < .status || hidden.contains(.status) {
                d.allowance = nil
                d.allowanceUnavailable = nil
                d.outlook = nil
                d.budget = nil
            }
            if d.allowanceUnavailable == true {
                d.allowance = nil
                d.budget = nil
            }
            if level < .amounts {
                d.allowance?.leftTodayMinorUnits = nil
                d.allowance?.dailyAllowanceMinorUnits = nil
                d.budget?.leftMinorUnits = nil
            }
            return d
        }
    }

    /// How many coming days a glance holds.
    static let upcomingDays = 2

    var version = TallyGlance.currentVersion
    var generatedAt: Date
    /// The day it describes, yyyy-MM-dd in the user's time zone.
    var day: String
    /// The app lock is on, or can't be read, and nothing was chosen for that time. Then this fact is all there is.
    var appLockOn: Bool
    var amountsShown: Bool
    var allowance: Allowance?
    var rings: [Ring]
    var inboxCount: Int?
    /// The days after `day`, in order. nil in a glance written by an earlier version.
    var upcoming: [Day]?
    /// True when TallySeam couldn't read everything the allowance is worked out from. No allowance is given then: one worked
    /// out from a part of the records would promise money that is already spent. nil otherwise, and in earlier versions.
    var allowanceUnavailable: Bool?
    /// The level everything here keeps to. nil in earlier versions, whose glances were made for the status level or for amounts.
    var privacy: WidgetPrivacyLevel?
    /// What the Lock Screen may show: never more than progress. nil is actions only.
    var lockScreen: WidgetPrivacyLevel?
    /// The app lock is on and the person chose to show something all the same. Never with an amount.
    var lockIsOn: Bool?
    /// What was switched off within the level. nil when nothing was.
    var hidden: [GlanceDetail]?
    /// The action of a Quick Action widget that follows Settings. nil is Add Expense. It says nothing about the person.
    var quickAction: String?
    var review: Review?
    var outlook: Outlook?
    var budget: BudgetState?

    /// The level that counts, whatever was put in: the strictest of everything that has a say.
    var level: WidgetPrivacyLevel {
        guard !appLockOn else { return .maximum }
        let chosen = privacy ?? (amountsShown ? .amounts : .status)
        return amountsShown && lockIsOn != true ? chosen : min(chosen, .status)
    }

    func hides(_ detail: GlanceDetail) -> Bool { hidden?.contains(detail) ?? false }

    /// How the allowance and the budget are going may be said.
    var showsStatus: Bool { level >= .status && !hides(.status) }

    /// What a widget shows before TallySeam has written anything.
    static func placeholder(now: Date) -> TallyGlance {
        TallyGlance(generatedAt: now, day: "", appLockOn: false, amountsShown: false, allowance: nil, rings: [], inboxCount: nil)
    }

    /// The same glance with every rule applied, whatever was put in. The widget calls this on what it reads, so a
    /// file changed outside the app can't show more than the rules allow.
    func applyingPrivacyRules() -> TallyGlance { limited(to: .amounts) }

    /// The same glance for a place that may show no more than `cap`: a widget set to be stricter than Settings, or the Lock
    /// Screen. Never less strict than the glance itself.
    func limited(to cap: WidgetPrivacyLevel) -> TallyGlance {
        var g = self
        let allowed = min(level, cap)
        if privacy != nil || allowed < level { g.privacy = allowed }
        g.amountsShown = allowed == .amounts
        g.lockScreen = lockScreen.map { min($0, allowed, .progress) }
        if allowed == .maximum {
            g.lockScreen = nil
            g.lockIsOn = appLockOn ? nil : lockIsOn
            g.hidden = nil
            g.inboxCount = nil
            g.upcoming = nil
        }
        let off = Set(g.hidden ?? [])
        g.hidden = off.isEmpty ? nil : GlanceDetail.allCases.filter(off.contains)
        if off.contains(.counts) { g.inboxCount = nil }
        if let count = g.inboxCount { g.inboxCount = max(0, min(count, 999)) }
        g.take(today.limited(to: allowed, without: off))
        g.upcoming = g.upcoming.map { $0.prefix(Self.upcomingDays).map { $0.limited(to: allowed, without: off) } }
        return g
    }

    /// The glance for one widget. `cap` is what the person set for that widget alone. On the Lock Screen it shows no more than
    /// was allowed for the Lock Screen, which is nothing until they turn it on.
    func forWidget(limitedTo cap: WidgetPrivacyLevel = .amounts, onLockScreen: Bool) -> TallyGlance {
        limited(to: onLockScreen ? min(cap, lockScreen ?? .maximum) : cap)
    }

    /// The part that belongs to `day`.
    private var today: Day {
        Day(day: day, allowance: allowance, rings: rings, allowanceUnavailable: allowanceUnavailable, review: review, outlook: outlook, budget: budget)
    }

    private mutating func take(_ d: Day) {
        day = d.day
        allowance = d.allowance
        rings = d.rings
        allowanceUnavailable = d.allowanceUnavailable
        review = d.review
        outlook = d.outlook
        budget = d.budget
    }

    /// The glance for `today` (yyyy-MM-dd): this one, or the same with that day's figures when it is one of the coming
    /// days. nil when it says nothing about that day, so its figures must not be shown. A glance with nothing but actions
    /// holds on any day.
    func on(_ today: String) -> TallyGlance? {
        if day == today || level == .maximum { return self }
        guard let next = upcoming?.first(where: { $0.day == today }) else { return nil }
        var g = self
        g.take(next)
        return g
    }

    /// Days left in the month of `day`, that day included. From the calendar alone.
    var daysLeftInMonth: Int? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0) ?? calendar.timeZone
        guard parts.count == 3, (1...12).contains(parts[1]), let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2])),
              // A day that doesn't exist would become one of the next month.
              calendar.component(.month, from: date) == parts[1],
              let days = calendar.range(of: .day, in: .month, for: date)?.count, (1...days).contains(parts[2]) else { return nil }
        return days - parts[2] + 1
    }

    /// True when both say the same, whenever they were made.
    func saysTheSame(as other: TallyGlance?) -> Bool {
        guard var other else { return false }
        other.generatedAt = generatedAt
        return self == other
    }

    /// True when it describes a day other than `today` (yyyy-MM-dd), so its figures are out of date.
    func isStale(today: String) -> Bool { day != today }

    /// yyyy-MM-dd for `date` in the time zone of `calendar`, the form `day` uses. Always the Gregorian day, as TallySeam
    /// writes it: an iPhone or a watch can be set to the Buddhist or Japanese calendar, whose year for 2026 is 2569 or 8.
    static func dayString(for date: Date, calendar: Calendar) -> String {
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = calendar.timeZone
        let c = gregorian.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// Reads and writes the glance in the App Group container. Without the container (a build signed without the App Group)
/// `isAvailable` is false, `write` says that nothing was written, and there is nothing to read or delete.
struct TallyGlanceStore: Sendable {
    static let appGroupIdentifier = "group.io.github.aravindmarri.tallyseam"
    static let fileName = "TallyGlance.json"
    /// Stands beside a glance that should be gone and couldn't be removed or replaced. While it is there nothing is read.
    static let withdrawnName = "TallyGlance.withdrawn"
    /// A glance file larger than this is never read.
    static let maximumBytes = 16 * 1024

    let folder: URL?

    init(folder: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TallyGlanceStore.appGroupIdentifier)) {
        self.folder = folder
    }

    var isAvailable: Bool { folder != nil }

    private var fileURL: URL? { folder?.appending(path: Self.fileName) }
    private var withdrawnURL: URL? { folder?.appending(path: Self.withdrawnName) }

    /// Writes atomically. Readable after the first unlock since restart, so Lock Screen widgets can show it; never
    /// readable before that, and never in the iPhone's own backup: TallySeam makes it again. False when there is no App
    /// Group container, so nothing was written.
    @discardableResult
    func write(_ glance: TallyGlance) throws -> Bool {
        guard let url = fileURL else { return false }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(glance.applyingPrivacyRules())
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        if let mark = withdrawnURL, Self.exists(mark) { try FileManager.default.removeItem(at: mark) }
        var file = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? file.setResourceValues(values)
        return true
    }

    /// The saved glance with the privacy rules applied again, or nil when there's none or it can't be read.
    func read() -> TallyGlance? {
        guard let url = fileURL, let mark = withdrawnURL, !Self.exists(mark),
              let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= Self.maximumBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let glance = try? decoder.decode(TallyGlance.self, from: data), glance.version == TallyGlance.currentVersion else { return nil }
        return glance.applyingPrivacyRules()
    }

    /// Takes the glance away, and says whether nothing can be read any more. When the file can't be removed it is emptied,
    /// or marked as withdrawn, so amounts that may no longer be shown don't come back with the next start.
    @discardableResult
    func delete() -> Bool {
        guard let url = fileURL, let mark = withdrawnURL else { return true }
        if !Self.exists(url) {
            try? FileManager.default.removeItem(at: mark)
            return true
        }
        try? FileManager.default.removeItem(at: url)
        if !Self.exists(url) { return true }
        if (try? Data().write(to: url)) != nil { return true }
        return (try? Data().write(to: mark)) != nil
    }

    private static func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }
}
