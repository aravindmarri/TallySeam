import Foundation

// Momentum Phase 12: what TallySeam's widgets may show, and where it is kept. Compiled into the app and into the
// widget extension, so it depends on Foundation only.
//
// Privacy rules (applied by the app when it builds a glance, and again by the widget when it reads one):
// - While TallySeam's app lock is on, a glance holds nothing but that fact, and widgets say "Locked".
// - Amounts appear only after the user turns on "Show amounts in widgets" (off by default). Otherwise widgets show
//   states and counts.
// - Never a merchant, title, note, account, category or transaction. Ring counts, an inbox count and at most two
//   allowance figures for today.
// - The file is kept in the App Group container only while that container exists (it needs the App Group
//   entitlement, which the widget setup adds). Without it nothing is written anywhere.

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

    var version = TallyGlance.currentVersion
    var generatedAt: Date
    /// The day it describes, yyyy-MM-dd in the user's time zone.
    var day: String
    var appLockOn: Bool
    var amountsShown: Bool
    var allowance: Allowance?
    var rings: [Ring]
    var inboxCount: Int?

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
            return g
        }
        if !g.amountsShown, var a = g.allowance {
            a.leftTodayMinorUnits = nil
            a.dailyAllowanceMinorUnits = nil
            g.allowance = a
        }
        g.rings = Array(g.rings.prefix(4))
        if let count = g.inboxCount { g.inboxCount = max(0, min(count, 999)) }
        return g
    }

    /// True when it describes a day other than `today` (yyyy-MM-dd), so its figures are out of date.
    func isStale(today: String) -> Bool { day != today }

    /// yyyy-MM-dd for `date` in `calendar`, the form `day` uses.
    static func dayString(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }
}

/// Reads and writes the glance in the App Group container. Every method does nothing when the container isn't
/// available, which is the case until the App Group entitlement is added with the widget setup.
struct TallyGlanceStore: Sendable {
    static let appGroupIdentifier = "group.io.github.aravindmarri.tallyseam"
    static let fileName = "TallyGlance.json"
    /// A glance file larger than this is never read.
    static let maximumBytes = 16 * 1024

    let folder: URL?

    init(folder: URL? = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: TallyGlanceStore.appGroupIdentifier)) {
        self.folder = folder
    }

    var isAvailable: Bool { folder != nil }

    private var fileURL: URL? { folder?.appending(path: Self.fileName) }

    /// Writes atomically. Readable after the first unlock since restart, so Lock Screen widgets can show it; never
    /// readable before that.
    func write(_ glance: TallyGlance) throws {
        guard let url = fileURL else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(glance.applyingPrivacyRules())
        try data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    /// The saved glance with the privacy rules applied again, or nil when there's none or it can't be read.
    func read() -> TallyGlance? {
        guard let url = fileURL,
              let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize, size <= Self.maximumBytes,
              let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let glance = try? decoder.decode(TallyGlance.self, from: data), glance.version == TallyGlance.currentVersion else { return nil }
        return glance.applyingPrivacyRules()
    }

    func delete() {
        guard let url = fileURL else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
