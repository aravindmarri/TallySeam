import Foundation

/// The one web address the app may write on what is shared. The app never opens a connection itself.
enum AppLinks {
    /// The public App Store page. Stays nil, and nothing shared has a link, until that page exists and was checked: a link
    /// that leads nowhere helps nobody. Change it here, and only here.
    static let appStore: String? = nil
}

/// The sizes a card can be shared in. A card is laid out 360 points wide and drawn at three pixels per point.
enum AchievementShareFormat: String, CaseIterable, Identifiable, Sendable {
    case square, portrait, story

    var id: String { rawValue }

    var title: String {
        switch self {
        case .square: "Square"
        case .portrait: "Portrait"
        case .story: "Story"
        }
    }

    static let scale = 3
    var width: Int { 360 }
    var height: Int {
        switch self {
        case .square: 360
        case .portrait: 450
        case .story: 640
        }
    }

    var pixelWidth: Int { width * Self.scale }
    var pixelHeight: Int { height * Self.scale }
}

/// Everything a shared card and its caption can say. It can only be made from an achievement in the catalog that was
/// earned, or from a streak milestone, and every word comes from this file or from the catalog's name and medal. It has
/// no way to receive an amount, a merchant, an account, a note or a date, so none can end up on a card. The one thing the
/// person adds is their own name, when they want it there.
struct AchievementShareContent: Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let message: String
    let artwork: TallyMedalArtwork
    /// The current streak in days, when the person added it.
    private(set) var streakDays: Int?
    /// The name they put on it, if any.
    private(set) var name: String?
    /// Set for a streak milestone.
    private var milestone: Int?

    static let eyebrow = "Achievement earned"
    static let brand = "TallySeam"
    static let tagline = "Small habits. A clearer picture."
    static let credit = "Tracked with TallySeam"

    /// The days in a row worth a card of their own.
    static let streakMilestones = [3, 7, 14, 30, 60, 100, 180, 365]

    /// nil for an achievement that isn't earned.
    init?(_ progress: TallyAchievementProgress) {
        guard progress.isEarned else { return nil }
        id = progress.id.rawValue
        title = progress.definition.name
        message = Self.message(progress.id)
        artwork = progress.definition.artwork
        milestone = nil
    }

    /// The highest milestone a streak of this many days has passed; nil before the first one.
    init?(streakOf days: Int) {
        guard let reached = Self.streakMilestones.last(where: { $0 <= days }) else { return nil }
        id = "streak-\(reached)"
        title = "\(reached) Days in a Row"
        message = "Every day looked over, \(reached) days running."
        milestone = reached
        artwork = TallyMedalArtwork(id: "streak-\(reached)", shape: .rosette, tone: reached >= 100 ? .gold : .teal, symbol: "flame.fill", glyph: "\(reached)")
    }

    /// The same card with the current streak on it. A single day isn't a streak.
    func withStreak(_ days: Int?) -> AchievementShareContent {
        var copy = self
        copy.streakDays = days.flatMap { $0 >= 2 ? $0 : nil }
        return copy
    }

    /// The same card with a name on it, or without one.
    func withName(_ name: String?) -> AchievementShareContent {
        var copy = self
        copy.name = name.map(PersonName.clean).flatMap { $0.isEmpty ? nil : $0 }
        return copy
    }

    /// Whose it is: "Aravind completed a 30-day tracking streak." or "Shared by Aravind".
    var nameLine: String? {
        guard let name else { return nil }
        return milestone.map { "\(name) completed a \($0)-day tracking streak." } ?? SharingAttribution.sharedBy(name)
    }

    var streakLine: String? { streakDays.map { "\($0)-day streak" } }

    /// Every line printed on the card, in reading order.
    var lines: [String] {
        [Self.brand, Self.eyebrow, title, message, streakLine, nameLine, Self.tagline, Self.credit, AppLinks.appStore].compactMap { $0 }
    }

    /// The text offered beside the picture. The person can change it before it goes anywhere.
    var caption: String {
        ["\(Self.eyebrow): \(title). \(message) I keep my records with TallySeam, privately on my iPhone.", AppLinks.appStore].compactMap { $0 }.joined(separator: " ")
    }

    /// What the picture shows, for VoiceOver.
    var pictureDescription: String {
        (["Card with a medal", title, message, streakLine, nameLine].compactMap { $0 }).joined(separator: ". ")
    }

    /// One line for each achievement, written for other people: about the habit, never about money.
    static func message(_ id: TallyAchievementID) -> String {
        switch id {
        case .firstStitch: "The first day is looked over. Every good habit starts with one."
        case .gettingStarted: "Three days looked over, and it's starting to stick."
        case .momentum: "Seven days looked over. That's momentum."
        case .steadySteps: "Thirty days looked over, one steady step at a time."
        case .centuryClub: "One hundred days looked over."
        case .halfwayThere: "Half a year of days looked over."
        case .yearOfClarity: "A whole year of days looked over."
        case .weeklyRhythm: "I set a weekly goal and reached it."
        case .inTheGroove: "Four weeks, four goals reached."
        case .unstoppable: "Twelve weeks of goals reached."
        case .theComeback: "Back after a break, and all caught up."
        case .backOnTrack: "I went back for a second look. It counts."
        case .perfectMatch: "Checked line by line, and everything matches."
        case .reconciliationPro: "Ten times checked, ten times matched."
        case .financialClarity: "My first monthly check-in is done."
        case .monthlyMomentum: "Six monthly check-ins, six clear pictures."
        case .dataGuardian: "My records are backed up and encrypted."
        case .fullTally: "Daily, weekly, monthly and backed up. The full tally."
        }
    }
}
