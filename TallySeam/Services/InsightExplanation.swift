import Foundation
import Observation
#if canImport(FoundationModels)
import FoundationModels
#endif

// Tally Intelligence (Momentum Phase 13): an optional plain-language summary of the insights, written on the iPhone by
// Apple's on-device model (iOS 26 with Apple Intelligence). Off until the user turns it on.
//
// Guard rails:
// - The model gets only short facts with **no amounts, percentages, dates or counts** (`InsightExplanationFacts`).
// - Its reply is shown only if it contains no digit and no currency symbol (`InsightExplanationFilter`), so it can't
//   state an amount at all. Every figure on the screen comes from `TallyInsightsService`.
// - Nothing leaves the iPhone; the summary isn't saved.

enum InsightExplanationFacts {
    /// Plain sentences with no numbers in them, from the deterministic report.
    static func facts(_ r: TallyInsightsReport, categoryName: (UUID?) -> String) -> [String] {
        var facts: [String] = []
        let w = r.week
        if w.spentMinorUnits > 0 || w.previousWeekMinorUnits > 0 {
            let base = max(1, w.previousWeekMinorUnits)
            let ratio = Double(w.changeFromPreviousWeek) / Double(base)
            if w.previousWeekMinorUnits == 0 { facts.append("Last week had spending and the week before had none.") }
            else if ratio > 0.05 { facts.append("Last week's spending was higher than the week before.") }
            else if ratio < -0.05 { facts.append("Last week's spending was lower than the week before.") }
            else { facts.append("Last week's spending was about the same as the week before.") }
        }
        if let average = w.fourWeekAverageMinorUnits, average > 0 {
            facts.append(w.spentMinorUnits > average ? "Last week was above the average of the four weeks before it."
                         : "Last week was at or below the average of the four weeks before it.")
        }
        if let top = w.topCategories.first { facts.append("The biggest category last week was \(clean(categoryName(top.categoryId))).") }
        for t in r.trends.prefix(3) {
            let name = clean(categoryName(t.categoryId))
            if t.change == nil { facts.append("\(name) has spending this month and had none on the same days last month.") }
            else if let change = t.change {
                let size = abs(change) >= 0.5 ? "a lot" : "somewhat"
                facts.append("\(name) is \(t.differenceMinorUnits > 0 ? "up" : "down") \(size) this month compared with the same days last month.")
            }
        }
        for u in r.unusual.prefix(2) { facts.append("There was an unusually large expense in \(clean(categoryName(u.categoryId))).") }
        for c in r.recurring.prefix(2) { facts.append("Charges at \(clean(c.merchant)) look \(c.cadence.rawValue) and aren't a bill yet.") }
        for p in r.priceIncreases.prefix(2) { facts.append("The price of \(clean(p.title)) went up.") }
        return facts
    }

    /// Names typed by the user, without digits (so no number reaches the model) and kept short.
    static func clean(_ name: String) -> String {
        let kept = String(name.filter { !$0.isNumber && !$0.isCurrencySymbol }.prefix(40)).trimmingCharacters(in: .whitespacesAndNewlines)
        return kept.isEmpty ? "one category" : kept
    }
}

enum InsightExplanationFilter {
    static let maximumLength = 600

    /// The reply if it is safe to show: not empty, not too long, and without any digit or currency symbol.
    static func accept(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximumLength else { return nil }
        guard !trimmed.contains(where: { $0.isNumber || $0.isCurrencySymbol }) else { return nil }
        return trimmed
    }
}

@MainActor
@Observable
final class InsightExplainer {
    enum State: Equatable {
        case idle, working, ready(String), failed
    }

    static let preferenceKey = "insights.explanations"
    static let instructions = """
    You turn facts about a person's own spending into two or three short, friendly sentences in plain English. \
    Use only the facts given. Never write a number, amount, percentage, date or currency. \
    Don't give investment, tax or legal advice; at most suggest reviewing the items mentioned.
    """

    private(set) var state: State = .idle

    /// True on iOS 26 or later when Apple's on-device model is ready on this iPhone.
    static var isSupported: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    func reset() { state = .idle }

    func explain(_ facts: [String]) async {
        guard !facts.isEmpty else { state = .failed; return }
        #if canImport(FoundationModels)
        guard #available(iOS 26.0, *) else { state = .failed; return }
        state = .working
        do {
            let session = LanguageModelSession(instructions: Self.instructions)
            let response = try await session.respond(to: facts.joined(separator: "\n"))
            state = InsightExplanationFilter.accept(response.content).map(State.ready) ?? .failed
        } catch {
            state = .failed
        }
        #else
        state = .failed
        #endif
    }
}
