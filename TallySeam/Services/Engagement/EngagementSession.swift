import Foundation

/// One use of TallySeam, from opening it until it has been left alone for a while. Decides when a check-in may appear at
/// all, and what counts as using TallySeam by choice. Pure: the times are passed in, and nothing here is stored.
///
/// A check-in appears only at the start of a session, before the person has begun doing something, and never twice in
/// one. Coming back within ten minutes is the same session, so switching apps or unlocking again brings nothing new.
struct EngagementSession: Equatable, Sendable {
    /// Away for this long, and the next opening is a new session.
    static let gap: TimeInterval = 10 * 60
    /// After this long on screen someone has settled into what they came for.
    static let openingWindow: TimeInterval = 20
    /// Opened for less than this is a glance or an accident, not a visit.
    static let visitLength: TimeInterval = 20

    private(set) var isActive = false
    /// When TallySeam was last left.
    private(set) var leftAt: Date?
    /// Since when it is unlocked and in front, without a break.
    private(set) var usableSince: Date?
    /// Nothing is shown any more in this session.
    private(set) var isQuiet = false
    /// The one look at what might be useful has happened.
    private(set) var hasLooked = false
    /// Opened by the person, not by a reminder, Siri or a shortcut.
    private(set) var isVoluntary = true
    private(set) var isVisitNoted = false

    /// In front of the person, locked or not.
    mutating func opened(now: Date) {
        guard !isActive else { return }
        if let leftAt, now >= leftAt, now.timeIntervalSince(leftAt) < Self.gap {
            isActive = true
            self.leftAt = nil
        } else {
            self = EngagementSession()
            isActive = true
        }
    }

    /// In the background.
    mutating func left(now: Date) {
        guard isActive else { return }
        isActive = false
        leftAt = now
        usableSince = nil
    }

    /// Unlocked and in front.
    mutating func becameUsable(now: Date) {
        if isActive, usableSince == nil { usableSince = now }
    }

    /// Something was opened, tapped or celebrated: from now on TallySeam doesn't interrupt.
    mutating func startedSomething() { isQuiet = true }

    /// A tapped reminder or a shortcut decides what is on screen.
    mutating func openedOnRequest() {
        isQuiet = true
        isVoluntary = false
    }

    func mayLook(now: Date) -> Bool {
        guard isActive, !isQuiet, !hasLooked, let usableSince else { return false }
        return (0...Self.openingWindow).contains(now.timeIntervalSince(usableSince))
    }

    mutating func looked() { hasLooked = true }

    /// True once in a session, when it has become a visit worth learning from.
    mutating func noteVisit(now: Date) -> Bool {
        guard isActive, isVoluntary, !isVisitNoted, let usableSince, now.timeIntervalSince(usableSince) >= Self.visitLength else { return false }
        isVisitNoted = true
        return true
    }
}
