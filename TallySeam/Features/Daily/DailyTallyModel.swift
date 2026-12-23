import Foundation
import Observation
import SwiftUI

/// Which day the Daily Tally review sheet shows.
struct DailyReviewRoute: Identifiable, Equatable {
    var day: DayKey
    var id: String { day.string }
}

/// Things worth a look on a day, when known. Counts only.
struct DailyOutstanding: Equatable, Sendable {
    /// Receipts waiting for review (anywhere, not only this day).
    var pendingReceipts = 0
    /// This day's records that are missing an amount or a category (the Tally Confidence rule).
    var recordsMissingDetails = 0

    var total: Int { pendingReceipts + recordsMissingDetails }

    static func make(records: [TransactionRecord], pendingReceiptCount: Int) -> DailyOutstanding {
        DailyOutstanding(pendingReceipts: max(0, pendingReceiptCount),
                         recordsMissingDetails: records.filter { !TallyConfidenceService.missingDetails($0).isEmpty }.count)
    }
}

/// Words for the success state. Neutral and calm; picked by day so it doesn't change on every redraw.
enum DailyTallyWording {
    static let closingMessages = [
        "Another day, another step toward clarity.",
        "Your records are up to date.",
        "Small habits. A clearer financial picture.",
    ]

    static func closingMessage(for day: DayKey) -> String {
        closingMessages[abs(day.year * 400 + day.month * 31 + day.day) % closingMessages.count]
    }

    static func dayTitle(_ day: DayKey, today: DayKey, calendar: Calendar) -> String {
        if day == today { return "Today" }
        if day == today.adding(days: -1) { return "Yesterday" }
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day()
        style.timeZone = calendar.timeZone
        return day.noon(in: calendar).formatted(style)
    }

    static func longDate(_ day: DayKey, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.weekday(.wide).month(.wide).day().year()
        style.timeZone = calendar.timeZone
        return day.noon(in: calendar).formatted(style)
    }

    static func recordCount(_ n: Int) -> String {
        switch n {
        case 0: "Nothing recorded"
        case 1: "1 transaction recorded"
        default: "\(n) transactions recorded"
        }
    }
}

/// Home card state: the current week (the same week the Daily Review ring measures, so the strip is
/// that ring's breakdown, not a second statistic). Recomputed on any save, with one date-range fetch
/// (about a week of records), never the whole history.
@MainActor
@Observable
final class DailyTallyModel {
    /// Bumped by any save, so the card refreshes after edits, deletes, undo and restores.
    var generation = 0
    private(set) var week: [DailyDaySummary] = []
    private(set) var status: DailyCardStatus = .notStarted
    private(set) var outstanding = DailyOutstanding()
    private(set) var today: DayKey?
    private(set) var todaySummary: DailyDaySummary?

    struct Key: Equatable {
        var generation: Int
        var day: DayKey
        var transactionCount: Int
        var firstWeekday: Int
    }

    func refresh(repository: DailyReviewRepository, calendar: Calendar, now: Date, pendingReceiptCount: Int, firstWeekday: Int) {
        let today = DayKey(now, calendar: calendar)
        let period = TallyRingsService.week(containing: today, firstWeekday: firstWeekday)
        let first = min(period.start, today.adding(days: -1))
        guard let summaries = try? repository.summaries(from: first, through: period.end, today: today, calendar: calendar) else { return }
        self.today = today
        week = (0..<7).compactMap { summaries[period.start.adding(days: $0)] }
        todaySummary = summaries[today]
        let hasHistory = (try? repository.hasReviewHistory()) ?? false
        status = DailyCardStatus.make(today: summaries[today]?.state ?? .notReviewed,
                                      yesterday: summaries[today.adding(days: -1)]?.state ?? .notReviewed, hasReviewHistory: hasHistory)
        outstanding = DailyOutstanding.make(records: summaries[today]?.records ?? [], pendingReceiptCount: pendingReceiptCount)
    }
}

/// The review sheet's state for one day.
@MainActor
@Observable
final class DailyReviewModel {
    let day: DayKey
    private(set) var summary: DailyDaySummary?
    private(set) var today: DayKey
    /// Set right after the user closes the day (drives the success state). Cleared by "Review Again".
    private(set) var justConfirmed: DailyDeclaration?
    /// Bumped on each confirmation (drives the success haptic).
    private(set) var confirmCount = 0
    var errorMessage: String?

    init(day: DayKey, today: DayKey) {
        self.day = day
        self.today = today
    }

    var isFuture: Bool { day > today }
    var allowedDeclarations: [DailyDeclaration] {
        guard let summary, !isFuture else { return [] }
        return DailyReviewRules.allowedDeclarations(for: summary.activity)
    }

    func load(repository: DailyReviewRepository, calendar: Calendar, now: Date) {
        today = DayKey(now, calendar: calendar)
        do {
            summary = try repository.summary(for: day, today: today, calendar: calendar)
        } catch {
            errorMessage = "This day couldn't be loaded. Nothing was changed."
        }
    }

    /// Records the user's statement. Never creates, edits or deletes a transaction. Returns the day
    /// and how it was shown just before (Tally Achievements counts a changed day reviewed again), or
    /// nil when nothing was saved.
    @discardableResult
    func confirm(_ declaration: DailyDeclaration, repository: DailyReviewRepository, calendar: Calendar, now: Date) -> DailyConfirmation? {
        let previous = summary?.state
        do {
            try repository.confirm(declaration, day: day, today: DayKey(now, calendar: calendar), calendar: calendar, now: now)
            justConfirmed = declaration
            confirmCount += 1
            load(repository: repository, calendar: calendar, now: now)
            return DailyConfirmation(day: day, previous: previous)
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "The review couldn't be saved. Nothing was changed."
            load(repository: repository, calendar: calendar, now: now)
            return nil
        }
    }

    /// "Review later": the day shows as started. Nothing else changes.
    func reviewLater(repository: DailyReviewRepository, calendar: Calendar, now: Date) {
        try? repository.markStarted(day: day, today: DayKey(now, calendar: calendar), calendar: calendar, now: now)
    }

    /// Back from the success state to the day, to look again or change the answer.
    func reviewAgain() { justConfirmed = nil }
}

/// How a day looks in the week strip and the calendar. Calm colours: a missed day is grey, never red.
struct DailyDayStyle {
    var systemImage: String
    var tint: Color
    var filled: Bool

    init(_ state: DailyDayState) {
        switch state {
        case .reviewed(.noActivity): self.init(systemImage: "moon.fill", tint: Theme.brand, filled: false)
        // An outlined tick, so a no-spending day is told apart from "everything is recorded" by shape too.
        case .reviewed(.noSpending): self.init(systemImage: "checkmark", tint: Theme.brand, filled: false)
        case .reviewed: self.init(systemImage: "checkmark", tint: Theme.brand, filled: true)
        case .needsAnotherReview: self.init(systemImage: "arrow.triangle.2.circlepath", tint: Theme.warning, filled: false)
        case .inProgress: self.init(systemImage: "circle.lefthalf.filled", tint: Theme.textSecondary, filled: false)
        case .notReviewed: self.init(systemImage: "", tint: Theme.textSecondary, filled: false)
        case .future: self.init(systemImage: "", tint: Theme.textSecondary.opacity(0.4), filled: false)
        }
    }

    private init(systemImage: String, tint: Color, filled: Bool) {
        self.systemImage = systemImage; self.tint = tint; self.filled = filled
    }
}

/// One day's circle, shared by the week strip and the month calendar.
struct DailyDayMark: View {
    let state: DailyDayState
    let isToday: Bool
    var size: CGFloat = 30

    var body: some View {
        let style = DailyDayStyle(state)
        ZStack {
            if style.filled {
                Circle().fill(style.tint)
            } else if case .notReviewed = state {
                Circle().strokeBorder(Theme.stitch, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            } else if case .future = state {
                Circle().strokeBorder(Theme.textSecondary.opacity(0.2), lineWidth: 1)
            } else {
                Circle().strokeBorder(style.tint, lineWidth: 1.5)
            }
            if !style.systemImage.isEmpty {
                Image(systemName: style.systemImage)
                    .font(.system(size: size * 0.42, weight: .bold))
                    .foregroundStyle(style.filled ? Theme.onBrand : style.tint)
            }
        }
        .frame(width: size, height: size)
        .padding(3)
        .overlay {
            if isToday { Circle().strokeBorder(Theme.brand, lineWidth: 2) }
        }
        .accessibilityHidden(true)
    }
}
