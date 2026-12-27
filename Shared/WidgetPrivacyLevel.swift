import Foundation

// How much a widget may show, from nothing but actions up to a few amounts. Foundation only: the app decides the level
// (Services/GlancePrivacy.swift), and the widgets and the watch apply it once more to what they read
// (`TallyGlance.applyingPrivacyRules`).

/// The four levels of Settings > Widgets > Widget Privacy, from the strictest up. Each one contains what the ones before it
/// show.
enum WidgetPrivacyLevel: Int, CaseIterable, Comparable, Identifiable, Sendable {
    /// Actions only. Nothing about the person or their records.
    case maximum = 0
    /// Rings, finished reviews, streaks and counts of what waits. Nothing about money.
    case progress = 1
    /// How the budget and today's allowance are going, in words and bars. No amounts.
    case status = 2
    /// Today's allowance and what is left of the month's budget, in figures.
    case amounts = 3

    var id: Int { rawValue }

    static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

extension WidgetPrivacyLevel: Codable {
    /// A level this version doesn't know is the strictest one, never a guess.
    init(from decoder: any Decoder) throws {
        self = Self(rawValue: try decoder.singleValueContainer().decode(Int.self)) ?? .maximum
    }

    func encode(to encoder: any Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// What can be switched off by itself within a level.
enum GlanceDetail: String, CaseIterable, Codable, Sendable {
    /// Rings, reviews and streaks.
    case progress
    /// The allowance, the budget and what is coming up.
    case status
    /// How many entries wait in the Financial Inbox.
    case counts
    /// The friendlier wording of the Today widget.
    case messages
}
