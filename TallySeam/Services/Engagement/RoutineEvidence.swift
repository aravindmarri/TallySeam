import Foundation

/// The times of day Smart Timing works from. What is saved anyway comes first: when days were reviewed and when something
/// was recorded, the clearest signs of a good moment. The times TallySeam was opened are added only while Learn My
/// Routine is on. A day on which a reminder was tapped is left out: it says when the reminder came, not what suits.
enum RoutineEvidence {
    /// - Parameters:
    ///   - recordedAt: when transactions were entered (not the dates on them).
    ///   - remindedDays: days on which a reminder was tapped.
    static func observations(reviews: [DailyReviewRecord], recordedAt: [Date], routine: LearnedRoutine, remindedDays: Set<DayKey> = [],
                             learns: Bool, calendar: Calendar) -> [RoutineObservation] {
        var found = Set<RoutineObservation>()
        for review in reviews where review.status == .reviewed {
            // The wall clock of where the day was reviewed, so a trip doesn't move the routine.
            var local = calendar
            if let zone = TimeZone(identifier: review.timeZoneIdentifier) { local.timeZone = zone }
            for date in [review.firstReviewedAt, review.reviewedAt].compactMap({ $0 }) { found.insert(RoutineObservation(date, kind: .reviewed, calendar: local)) }
        }
        for date in recordedAt { found.insert(RoutineObservation(date, kind: .recorded, calendar: calendar)) }
        let saved = found.filter { !remindedDays.contains($0.day) }
        let all = routine.usable(Array(saved) + (learns ? routine.visits : []))
        return all.sorted { ($0.day, $0.minute, $0.kind.rawValue) < ($1.day, $1.minute, $1.kind.rawValue) }
    }
}

extension EngagementHistory {
    var remindedDays: Set<DayKey> { Set(events.filter { $0.outcome == .reminderOpened }.map(\.day)) }
}
