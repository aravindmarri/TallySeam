import Foundation

// Momentum Phase 12: what TallySeam's widgets may show, and where it is kept. Compiled into the app and into the
// widget extension, so it depends on Foundation only.
//
// Privacy rules (applied by the app when it builds a glance, and again by the widget when it reads one):
// - While TallySeam's app lock is on, a glance holds nothing but that fact, and widgets say "Locked".
// - Amounts appear only after the user turns on "Show amounts in widgets" (off by default). Otherwise widgets show
//   states and counts.
// - When TallySeam can't read whether its app lock is on, a glance says the same as with the lock on.
// - Never a merchant, title, note, account, category or transaction. Ring counts, an inbox count and at most two
//   allowance figures for today.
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
    }

    /// How many coming days a glance holds.
    static let upcomingDays = 2

    var version = TallyGlance.currentVersion
    var generatedAt: Date
    /// The day it describes, yyyy-MM-dd in the user's time zone.
    var day: String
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

    /// What a widget shows before TallySeam has written anything.
    static func placeholder(now: Date) -> TallyGlance {
        TallyGlance(generatedAt: now, day: "", appLockOn: false, amountsShown: false, allowance: nil, rings: [], inboxCount: nil)
    }

    /// The same glance with every rule applied, whatever was put in. The widget calls this on what it reads, so a
    /// file changed outside the app can't show more than the rules allow.
    func applyingPrivacyRules() -> TallyGlance {
        var g = self
        if g.appLockOn {
            g.allowance = nil
            g.rings = []
            g.inboxCount = nil
            g.amountsShown = false
            g.upcoming = nil
            g.allowanceUnavailable = nil
            return g
        }
        if g.allowanceUnavailable == true { g.allowance = nil }
        func allowed(_ allowance: Allowance?) -> Allowance? {
            guard !g.amountsShown, var a = allowance else { return allowance }
            a.leftTodayMinorUnits = nil
            a.dailyAllowanceMinorUnits = nil
            return a
        }
        g.allowance = allowed(g.allowance)
        g.rings = Array(g.rings.prefix(4))
        g.upcoming = g.upcoming.map { days in
            days.prefix(Self.upcomingDays).map {
                Day(day: $0.day, allowance: $0.allowanceUnavailable == true ? nil : allowed($0.allowance), rings: Array($0.rings.prefix(4)),
                    allowanceUnavailable: $0.allowanceUnavailable)
            }
        }
        if let count = g.inboxCount { g.inboxCount = max(0, min(count, 999)) }
        return g
    }

    /// The glance for `today` (yyyy-MM-dd): this one, or the same with that day's figures when it is one of the coming
    /// days. nil when it says nothing about that day, so its figures must not be shown. The app lock holds on any day.
    func on(_ today: String) -> TallyGlance? {
        if day == today || appLockOn { return self }
        guard let next = upcoming?.first(where: { $0.day == today }) else { return nil }
        var g = self
        g.day = next.day
        g.allowance = next.allowance
        g.rings = next.rings
        g.allowanceUnavailable = next.allowanceUnavailable
        return g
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
