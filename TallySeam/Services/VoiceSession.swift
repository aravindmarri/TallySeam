import Foundation

// Momentum Phase 9: Tally Voice review. Each candidate from the sentence becomes its own Phase 8 capture
// review (the same blockers, duplicate checks and actions as a screenshot), with payment methods and
// categories matched only to what the user already has. Nothing here saves on its own; there is no
// "record all", and a payment already handled is never saved twice.

/// How spoken account words match the user's own payment methods. Never a guess among several, never
/// an archived method, never a new one.
enum VoiceMethodMatch: Equatable, Sendable {
    case none
    case one(CapturePaymentMethod)
    case several([CapturePaymentMethod])
    /// Only an archived (inactive) method matches. It isn't used.
    case archived(String)
}

enum VoicePaymentMethodMatcher {
    /// Other names people say for the same thing.
    static let aliases: [String: [String]] = [
        "amex": ["american express"], "american express": ["amex"], "bofa": ["bank of america"], "bank of america": ["bofa"],
        "capital one": ["capitalone", "cap one"], "chequing": ["checking"], "checking": ["chequing"], "mastercard": ["master card"],
    ]
    private static let filler: Set<String> = ["my", "the", "a", "our", "card", "account", "bank", "credit", "debit", "using", "with"]

    static func match(_ phrase: String, methods: [CapturePaymentMethod]) -> VoiceMethodMatch {
        let normalized = MerchantName.normalize(phrase)
        let words = normalized.split(separator: " ").map(String.init)
        let nameWords = words.filter { !filler.contains($0) }
        let typeHint: PaymentMethodType? = words.contains("credit") ? .creditCard : (words.contains("debit") ? .debitCard
            : (nameWords == ["cash"] ? .cash : nil))
        func found(in list: [CapturePaymentMethod]) -> [CapturePaymentMethod] {
            if nameWords.isEmpty || nameWords == ["cash"] {
                guard let typeHint else { return [] }
                return list.filter { $0.type == typeHint || (typeHint == .cash && MerchantName.containsPhrase(MerchantName.normalize($0.name), "cash")) }
            }
            let byName = list.filter { method in
                let name = MerchantName.normalize(method.name)
                let spoken = nameWords.joined(separator: " ")
                if MerchantName.containsPhrase(name, spoken) { return true }
                if let alternates = aliases[spoken], alternates.contains(where: { MerchantName.containsPhrase(name, $0) }) { return true }
                return nameWords.allSatisfy { word in
                    MerchantName.containsPhrase(name, word) || (aliases[word]?.contains { MerchantName.containsPhrase(name, $0) } ?? false)
                }
            }
            guard let typeHint else { return byName }
            let typed = byName.filter { $0.type == typeHint }
            return typed.isEmpty ? byName : typed
        }
        let active = found(in: methods.filter(\.isActive))
        if active.count == 1 { return .one(active[0]) }
        if active.count > 1 { return .several(active) }
        if let archived = found(in: methods.filter { !$0.isActive }).first { return .archived(archived.name) }
        return .none
    }

    /// A plain sentence for the review.
    static func note(_ match: VoiceMethodMatch, said: String) -> String? {
        let quotedSaid = "\u{201C}\(said)\u{201D}"
        switch match {
        case .none: return "No payment method matches \(quotedSaid). Choose one, or leave it blank."
        case .one(let m): return "\(quotedSaid) matches \(m.name)."
        case .several: return "More than one payment method matches \(quotedSaid). Choose the right one."
        case .archived(let name): return "\(quotedSaid) matches \(name), which is archived, so it isn't used. Choose another."
        }
    }
}

/// One candidate under review.
struct VoiceReviewItem: Equatable, Sendable, Identifiable {
    enum State: Equatable, Sendable {
        case open
        case recorded(UUID)
        case savedToInbox(UUID)
        case alreadyRecorded
        case discarded

        var isFinished: Bool { self != .open }

        var title: String {
            switch self {
            case .open: "To review"
            case .recorded: "Recorded"
            case .savedToInbox: "Saved to Inbox"
            case .alreadyRecorded: "Already recorded"
            case .discarded: "Discarded"
            }
        }
    }

    var id: Int { candidate.position }
    var candidate: VoiceCandidate
    var review: CaptureReview
    var state: State = .open

    /// The candidate as an editable review: the shared Phase 8 rules, with what was said as the title
    /// when no name was said, payment methods matched by name, and a category only from the user's own.
    static func make(_ candidate: VoiceCandidate, defaultCurrency: String, now: Date, calendar: Calendar, methods: [CapturePaymentMethod],
                     categories: [CategoryOption], fallback: (String?, CategoryKind) -> CategorySuggestion?) -> VoiceReviewItem {
        var review = CaptureReview.make(candidate.extraction, defaultCurrency: defaultCurrency, now: now, calendar: calendar)
        if candidate.extraction.counterparty.value == nil, let description = candidate.itemDescription {
            review.draft.title = description
        }
        applyMethods(candidate.accounts, to: &review, methods: methods)
        if let kind = review.recordingDraft.type.categoryKind {
            if let hint = candidate.categoryHint,
               let category = categories.first(where: { $0.kind == kind && $0.name.caseInsensitiveCompare(hint) == .orderedSame }) {
                review.suggestion = CategorySuggestion(categoryId: category.id, source: .spokenWords)
            } else {
                let name = candidate.extraction.counterparty.value ?? candidate.itemDescription
                review.suggestion = fallback(name, kind)
            }
            // Only a category the user still has, of the right kind.
            if let s = review.suggestion, categories.contains(where: { $0.id == s.categoryId && $0.kind == kind }) {
                review.draft.categoryId = s.categoryId
            } else {
                review.suggestion = nil
            }
        }
        return VoiceReviewItem(candidate: candidate, review: review)
    }

    private static func applyMethods(_ accounts: VoiceAccountPhrases, to review: inout CaptureReview, methods: [CapturePaymentMethod]) {
        var notes: [String] = []
        let isTransfer = review.event == .internalTransfer || review.event == .cardRepayment
        if isTransfer {
            if let source = accounts.source ?? accounts.method {
                let m = VoicePaymentMethodMatcher.match(source, methods: methods)
                if case .one(let method) = m { review.draft.paymentMethodId = method.id }
                if let note = VoicePaymentMethodMatcher.note(m, said: source) { notes.append(note) }
            }
            if let destination = accounts.destination {
                var m = VoicePaymentMethodMatcher.match(destination, methods: methods)
                if review.event == .cardRepayment, case .several(let found) = m {
                    let cards = found.filter { $0.type == .creditCard }
                    if cards.count == 1 { m = .one(cards[0]) }
                }
                if case .one(let method) = m { review.draft.transferDestinationPaymentMethodId = method.id }
                if let note = VoicePaymentMethodMatcher.note(m, said: destination) { notes.append(note) }
            }
        } else if let method = accounts.method {
            let m = VoicePaymentMethodMatcher.match(method, methods: methods)
            if case .one(let found) = m { review.draft.paymentMethodId = found.id }
            if let note = VoicePaymentMethodMatcher.note(m, said: method) { notes.append(note) }
        }
        review.paymentMethodNote = notes.isEmpty ? nil : notes.joined(separator: " ")
    }
}

/// Everything one capture produced. In memory only: cleared when the sheet closes or the app locks.
struct VoiceSession: Equatable, Sendable {
    /// The recognized or typed text, as the user last edited it. Never saved, logged or backed up.
    var transcript: String
    var items: [VoiceReviewItem]
    var notices: [String]
    /// Filled in by a Shortcuts action rather than said or typed as a sentence.
    var isFromDetails = false

    var openItems: [VoiceReviewItem] { items.filter { $0.state == .open } }
    var isFinished: Bool { !items.isEmpty && openItems.isEmpty }

    static func make(transcript: String, context: VoiceParseContext, methods: [CapturePaymentMethod], categories: [CategoryOption],
                     fallback: (String?, CategoryKind) -> CategorySuggestion?) -> VoiceSession {
        let result = VoiceTransactionParser.parse(transcript, context: context)
        let items = result.candidates.map {
            VoiceReviewItem.make($0, defaultCurrency: context.defaultCurrency, now: context.now, calendar: context.calendar, methods: methods,
                                 categories: categories, fallback: fallback)
        }
        return VoiceSession(transcript: transcript, items: items, notices: result.notices)
    }

    /// The review for what a Siri or Shortcuts action was given. The same rules as a sentence said to Tally Voice.
    static func make(_ request: SiriEntryRequest, context: VoiceParseContext, methods: [CapturePaymentMethod], categories: [CategoryOption],
                     fallback: (String?, CategoryKind) -> CategorySuggestion?) -> VoiceSession {
        switch request {
        case .sentence(let words):
            return make(transcript: words, context: context, methods: methods, categories: categories, fallback: fallback)
        case .details(let details):
            let item = VoiceReviewItem.make(details.candidate(context: context), defaultCurrency: context.defaultCurrency, now: context.now,
                                            calendar: context.calendar, methods: methods, categories: categories, fallback: fallback)
            return VoiceSession(transcript: details.summary(calendar: context.calendar), items: [item], notices: [], isFromDetails: true)
        }
    }

    mutating func update(_ item: VoiceReviewItem) {
        guard let i = items.firstIndex(where: { $0.id == item.id }), items[i].state == .open else { return }
        items[i] = item
    }

    mutating func discard(_ id: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].state == .open else { return }
        items[i].state = .discarded
    }

    /// Saved from the full editor, which validates and saves on its own.
    mutating func markRecorded(_ id: Int, transactionId: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].state == .open else { return }
        items[i].state = .recorded(transactionId)
    }

    mutating func markAlreadyRecorded(_ id: Int) {
        guard let i = items.firstIndex(where: { $0.id == id }), items[i].state == .open else { return }
        items[i].state = .alreadyRecorded
    }
}

/// The only ways a voice review changes stored data: each one user action on one candidate, through
/// the shared capture actions and their validation.
@MainActor
enum VoiceActions {
    static let alreadyHandled = "This payment was already handled. Nothing was saved again."

    static func record(_ id: Int, in session: inout VoiceSession, transactions: TransactionRepository, receipts: ReceiptRepository,
                       categoryKinds: [UUID: CategoryKind], now: Date = .now) throws -> TransactionRecord {
        guard let i = session.items.firstIndex(where: { $0.id == id }), session.items[i].state == .open else {
            throw CaptureActionError.notReady(alreadyHandled)
        }
        var review = session.items[i].review
        review.keepImage = false
        let saved = try CaptureActions.record(review, image: nil, fingerprint: nil, transactions: transactions, receipts: receipts,
                                              categoryKinds: categoryKinds, now: now)
        session.items[i].state = .recorded(saved.id)
        return saved
    }

    static func saveToInbox(_ id: Int, in session: inout VoiceSession, drafts: InboxDraftRepository, now: Date = .now) throws -> InboxDraftRecord {
        guard let i = session.items.firstIndex(where: { $0.id == id }), session.items[i].state == .open else {
            throw CaptureActionError.notReady(alreadyHandled)
        }
        let saved = try CaptureActions.saveToInbox(session.items[i].review, drafts: drafts, now: now)
        session.items[i].state = .savedToInbox(saved.id)
        return saved
    }

    /// Possible matches among recorded transactions near the day and unfinished drafts. Reads only.
    static func duplicates(for review: CaptureReview, lookup: any CaptureLookup, calendar: Calendar) -> CaptureDuplicateReport {
        let day = review.isSettled(.date) ? review.draft.date : (review.extraction.date.value ?? review.draft.date)
        let transactions = (try? lookup.transactions(around: day, radiusDays: CaptureDuplicateFinder.searchRadiusDays(), calendar: calendar)) ?? []
        let drafts = (try? lookup.drafts()) ?? []
        return CaptureDuplicateFinder.report(for: review, itemId: UUID(), fileHash: nil, fingerprint: nil, seenFiles: [:], session: [],
                                             receipts: [], transactions: transactions, drafts: drafts, calendar: calendar)
    }
}

/// A suggestion from an on-device model (when the user turned it on) is used only if every word of it
/// was said. It can tidy a name; it can never set an amount, currency, date, status, type or account.
enum VoiceAssistValidator {
    static let maximumLength = 60

    static func acceptsName(_ suggested: String, transcript: String) -> Bool {
        let trimmed = suggested.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maximumLength, !trimmed.contains(where: \.isNumber),
              !trimmed.contains("://"), !trimmed.contains("@"), !trimmed.contains("\n") else { return false }
        let said = " \(MerchantName.normalize(transcript)) "
        let words = MerchantName.normalize(trimmed).split(separator: " ")
        guard !words.isEmpty else { return false }
        return words.allSatisfy { said.contains(" \($0) ") }
    }
}
