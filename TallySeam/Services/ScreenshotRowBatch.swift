import Foundation

/// Every transaction of a screenshot that lists several, reviewed together and recorded with one decision. Each row is an
/// ordinary `CaptureReview` with its own amount, day, type and possible matches, so it follows the same rules as a payment
/// captured alone. The one decision confirms what the list can't say itself: that the payments went through, in the
/// currency shown. It never fills in a missing date or type, and never passes a possible match the user hasn't compared.
struct ScreenshotRowBatch: Equatable, Sendable {
    struct Entry: Equatable, Sendable, Identifiable {
        var id: Int { row.lineIndex }
        let row: ScreenshotRowCandidate
        /// The id its transaction is saved with, so recording it twice is impossible.
        let transactionId: UUID
        var review: CaptureReview
        /// The user's choice, or the suggestion. It counts only while nothing blocks the row.
        var isChosen: Bool

        /// The review as it is once the user confirms the whole list.
        var confirmed: CaptureReview {
            var r = review
            r.confirmCurrency()
            r.confirmDate()
            if r.status == .unknown { r.setStatus(.completed) }
            if let event = r.event, event.transactionType != nil { r.setEvent(event) }
            r.draft.newId = transactionId
            return r
        }

        /// What still needs the user on this row.
        var blockers: [CaptureRecordingBlocker] { confirmed.blockers }
        var isReady: Bool { blockers.isEmpty }
        var willBeRecorded: Bool { isChosen && isReady }
        /// The day shown for it. nil while the user still has to choose one.
        var day: Date? { review.settled.contains(.date) ? review.draft.date : review.extraction.date.value }
    }

    private(set) var entries: [Entry]
    private(set) var currency: String
    private(set) var paymentMethodId: UUID?

    init(review: CaptureReview) {
        currency = review.draft.currencyCode
        paymentMethodId = review.draft.paymentMethodId ?? review.draft.transferDestinationPaymentMethodId
        let events = Self.suggestedEvents(review.openRows)
        entries = []
        for row in review.openRows {
            let x = review.extraction.single(row, event: events[row.lineIndex])
            var r = CaptureReview.make(x, defaultCurrency: currency, now: review.draft.date, calendar: .current)
            if r.draft.currencyCode != currency { r.setCurrency(currency) }
            r.draft.paymentMethodId = paymentMethodId
            var entry = Entry(row: row, transactionId: UUID(), review: r, isChosen: false)
            Self.placeAccount(&entry.review, shared: paymentMethodId)
            // Only plain purchases start chosen. Money that came in, and a row that may be cut off, wait for a look.
            entry.isChosen = r.event == .expense && !row.isNearEdge && entry.isReady
            entries.append(entry)
        }
    }

    // MARK: State

    var chosen: [Entry] { entries.filter(\.willBeRecorded) }
    /// Rows whose date the screenshot doesn't show at all. One that can be read two ways is chosen on its own.
    var withoutDate: [Entry] { entries.filter { $0.day == nil && $0.review.extraction.date.options.isEmpty } }
    func entry(_ id: Int) -> Entry? { entries.first { $0.id == id } }

    // MARK: Edits

    mutating func setChosen(_ id: Int, _ isChosen: Bool) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        entries[i].isChosen = isChosen && entries[i].isReady
    }

    /// The user's corrections to one row. Settling the last open question chooses the row.
    mutating func update(_ id: Int, review: CaptureReview) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].review != review else { return }
        let wasReady = entries[i].isReady
        let eventChanged = entries[i].review.event != review.event
        entries[i].review = review
        if eventChanged { Self.placeAccount(&entries[i].review, shared: paymentMethodId) }
        if !wasReady && entries[i].isReady { entries[i].isChosen = true }
    }

    /// The same printed numbers read again in the new currency. An amount the user typed stays as typed.
    mutating func setCurrency(_ code: String) {
        currency = code
        for i in entries.indices { entries[i].review.setCurrency(code) }
    }

    /// The card or account for every row that still has the shared one.
    mutating func setPaymentMethod(_ id: UUID?) {
        let old = paymentMethodId
        paymentMethodId = id
        for i in entries.indices {
            if entries[i].review.event == .cardRepayment {
                if entries[i].review.draft.transferDestinationPaymentMethodId == old { entries[i].review.draft.transferDestinationPaymentMethodId = id }
            } else if entries[i].review.draft.paymentMethodId == old {
                entries[i].review.draft.paymentMethodId = id
            }
        }
    }

    /// One day for every row that has none.
    mutating func setMissingDates(_ date: Date) {
        for e in withoutDate {
            var r = e.review
            r.setDate(date)
            update(e.id, review: r)
        }
    }

    /// New possible matches need a new decision, and turn the row off until the user compared them.
    mutating func setDuplicates(_ id: Int, _ report: CaptureDuplicateReport) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].review.duplicates != report else { return }
        entries[i].review.duplicates = report
        if report.needsDecision {
            entries[i].review.duplicatesReviewed = false
            entries[i].isChosen = false
        }
    }

    mutating func setSuggestion(_ id: Int, _ suggestion: CategorySuggestion?) {
        guard let i = entries.firstIndex(where: { $0.id == id }), entries[i].review.draft.categoryId == nil else { return }
        entries[i].review.suggestion = suggestion
        entries[i].review.draft.categoryId = suggestion?.categoryId
    }

    mutating func remove(_ ids: Set<Int>) { entries.removeAll { ids.contains($0.id) } }

    // MARK: Type

    /// A payment to the card goes to the shared account; everything else is paid with it.
    private static func placeAccount(_ r: inout CaptureReview, shared: UUID?) {
        guard let shared else { return }
        if r.event == .cardRepayment {
            if r.draft.paymentMethodId == shared { r.draft.paymentMethodId = nil }
            if r.draft.transferDestinationPaymentMethodId == nil { r.draft.transferDestinationPaymentMethodId = shared }
        } else if r.draft.paymentMethodId == nil, r.draft.transferDestinationPaymentMethodId == nil {
            r.draft.paymentMethodId = shared
        }
    }

    /// Words in a row's name that mean it may not be a purchase.
    private static let notAPurchase = ["payment", "transfer", "xfer", "deposit", "zelle", "venmo", "cash app", "paypal", "wire", "withdrawal", "atm",
                                       "credit", "interest", "cashback", "cash back", "reward", "rewards", "statement credit", "adjustment"]

    /// Suggestions only. Card apps print purchases without a sign and payments with "-"; bank apps print purchases with "-".
    /// The sign most rows have is taken as money spent, and a row with another sign waits for the user.
    private static func suggestedEvents(_ rows: [ScreenshotRowCandidate]) -> [Int: CaptureEventKind] {
        let unsigned = rows.filter { $0.direction == .unknown }.count
        let minus = rows.filter { $0.direction == .moneyOut }.count
        var result: [Int: CaptureEventKind] = [:]
        for row in rows {
            let name = ScreenshotTextRules.normalized(row.name)
            if ScreenshotTextRules.contains(name, ScreenshotExtractor.refundPhrases) { result[row.lineIndex] = .refund; continue }
            if CreditCardRepaymentDetector.textLooksLikeRepayment(title: row.name, merchant: nil) { result[row.lineIndex] = .cardRepayment; continue }
            if ScreenshotTextRules.contains(name, ScreenshotExtractor.incomePhrases), row.direction != .moneyOut {
                result[row.lineIndex] = .income
                continue
            }
            guard !ScreenshotTextRules.contains(name, notAPurchase) else { continue }
            switch row.direction {
            case .unknown where unsigned > minus: result[row.lineIndex] = .expense
            case .moneyOut where minus > unsigned: result[row.lineIndex] = .expense
            default: break
            }
        }
        return result
    }
}

extension CaptureExtraction {
    /// One row of the list as a capture of its own. Dates, names and statuses elsewhere on the screen aren't its evidence.
    func single(_ row: ScreenshotRowCandidate, event suggested: CaptureEventKind?) -> CaptureExtraction {
        var x = self
        x.rows = [row]
        x.amountCandidates = [row.amount]
        x.components = []
        x.amount = ScreenshotExtractor.rowAmount(row, currency: currency.value ?? currency.options.first ?? "USD")
        x.direction = row.direction
        x.counterparty = .confirm(row.name, reasons: ["Printed in the list. Check the name."])
        x.counterpartyRole = nil
        x.time = .notFound("No time is shown.")
        x.reference = nil
        x.notices = []
        if let day = row.day, let first = day.options.first {
            if day.options.count > 1 {
                x.date = .multiple(day.options, reasons: ["“\(day.printed)” could mean either day: day and month aren't guessed."])
            } else {
                x.date = .confirm(first, reasons: [day.isExact ? "Printed as “\(day.printed)”"
                                                               : "Printed as “\(day.printed)”, so the most recent such day is suggested."])
            }
        } else {
            x.date = .notFound("The screenshot doesn't show the date of this one. Choose the day it happened.")
        }
        if let status = row.status {
            x.status = .detected(status, reasons: ["The list says “\(status.title)”"])
        } else {
            x.status = CaptureField(value: .unknown, state: .notFound, reasons: ["The list doesn't say. Recording it confirms that it went through."])
        }
        x.event = suggested.map { .confirm($0, reasons: ["Suggested from its name and sign in the list"]) }
            ?? .notFound("It isn't clear what kind of payment this is. Choose it yourself.")
        return x
    }
}
