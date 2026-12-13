import Foundation
import Observation
import SwiftData

/// How Quick Capture was opened. Any screen, and later a widget, Siri or Shortcuts entry point, opens
/// it by setting `AppContainer.quickCapture` to one of these.
enum QuickCaptureRoute: Identifiable, Equatable {
    case new(TransactionType)
    case repeating(TransactionRecord)
    /// From a Daily Tally review: a new transaction dated on the day being reviewed.
    case newOnDay(TransactionType, DayKey)
    /// From the Financial Inbox: finish an unfinished entry. Saving records it and removes the draft.
    case draft(InboxDraftRecord)

    var id: String {
        switch self {
        case .new(let t): "new-\(t.rawValue)"
        case .repeating(let r): "repeat-\(r.id)"
        case .newOnDay(let t, let day): "day-\(day.string)-\(t.rawValue)"
        case .draft(let d): "draft-\(d.id)"
        }
    }

    /// The date a new transaction starts with: now for today, otherwise noon on the chosen day
    /// (in the device's time zone), so it can't slip into a neighbouring day.
    static func startDate(for day: DayKey, now: Date, calendar: Calendar) -> Date {
        DayKey(now, calendar: calendar) == day ? now : day.noon(in: calendar)
    }
}

enum QuickCaptureInboxError: Error, LocalizedError {
    case draftAlreadyGone
    var errorDescription: String? {
        "This entry was already finished or discarded, so it wasn't saved again. Close Quick Add and check your transactions."
    }
}

/// Saves and deletes through the existing repository, so every rule the editor follows applies.
@MainActor
protocol TransactionSaving: AnyObject {
    func save(_ draft: TransactionDraft, categoryKinds: [UUID: CategoryKind], now: Date) throws -> TransactionRecord
    func delete(id: UUID) throws
}

extension TransactionRepository: TransactionSaving {}

/// A category Quick Capture can show (decoupled from SwiftData).
struct QuickCaptureCategory: Identifiable, Equatable, Sendable {
    var id: UUID
    var name: String
    var symbol: String
    var colorIdentifier: String
    var kind: CategoryKind

    var option: CategoryOption { CategoryOption(id: id, name: name, kind: kind) }
}

/// One read when Quick Capture opens: the most recent transactions (not the whole history), the
/// categories and the payment methods. Nothing runs at app launch.
@MainActor
enum QuickCaptureLoader {
    static let historyLimit = 2_000

    struct Snapshot {
        var records: [TransactionRecord]
        var categories: [QuickCaptureCategory]
        var methods: [QuickCaptureMethod]
        /// True when `records` is the whole history (fewer than the limit came back).
        var isComplete: Bool
    }

    static func load(context: ModelContext, limit: Int = historyLimit) throws -> Snapshot {
        var recent = FetchDescriptor<MoneyTransaction>(sortBy: [SortDescriptor(\.transactionDate, order: .reverse)])
        recent.fetchLimit = limit
        let categories = try context.fetch(FetchDescriptor<SpendingCategory>(sortBy: [SortDescriptor(\.displayOrder)])).map {
            QuickCaptureCategory(id: $0.id, name: $0.name, symbol: $0.symbol, colorIdentifier: $0.colorIdentifier, kind: $0.kind)
        }
        let methods = try context.fetch(FetchDescriptor<PaymentMethod>(sortBy: [SortDescriptor(\.createdAt)])).map {
            QuickCaptureMethod(id: $0.id, name: $0.name, type: $0.type, isActive: $0.isActive)
        }
        let records = try context.fetch(recent).map(\.record)
        return Snapshot(records: records, categories: categories, methods: methods, isComplete: records.count < limit)
    }

    /// Transactions on one day, for duplicate hints when the user picks a date older than the loaded history.
    static func records(onDayOf date: Date, calendar: Calendar, context: ModelContext) throws -> [TransactionRecord] {
        let day = calendar.dayRange(containing: date)
        let start = day.start, end = day.end
        return try context.fetch(FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.transactionDate >= start && $0.transactionDate < end }))
            .map(\.record)
    }

    /// True when a statement line is confirmed against this transaction. Undo refuses then.
    static func isMatchedToStatement(_ id: UUID, context: ModelContext) -> Bool {
        let target: UUID? = id
        let n = (try? context.fetchCount(FetchDescriptor<StatementTransaction>(predicate: #Predicate { $0.matchedTransactionId == target }))) ?? 1
        return n > 0
    }
}

/// Quick Capture's state and actions. Everything is in memory until Save; Save goes through
/// `TransactionSaving` (the repository) exactly once per entry.
@MainActor
@Observable
final class QuickCaptureModel {
    enum Phase: Equatable {
        case editing
        /// A save is running. Every other save request is ignored until it finishes.
        case saving
        /// Saved and stored. Shown only after the repository returned.
        case saved(TransactionRecord)
        /// Saved to the Financial Inbox as an unfinished entry. Not a transaction, not in any total.
        case savedToInbox(InboxDraftRecord)
    }

    private(set) var phase: Phase = .editing
    private(set) var draft: TransactionDraft
    private(set) var entry: AmountEntry
    private(set) var provenance = QuickCaptureProvenance()
    private(set) var suggestions: QuickCaptureSuggestions?
    private(set) var categories: [QuickCaptureCategory] = []
    private(set) var methods: [QuickCaptureMethod] = []
    var errorMessage: String?
    /// Bumped after each successful save (drives the success haptic).
    private(set) var savedCount = 0
    /// Bumped after an undo.
    private(set) var undoCount = 0

    private let saver: any TransactionSaving
    private let drafts: (any InboxDraftSaving)?
    private let calendar: Calendar
    /// The inbox draft being finished, when opened from the Financial Inbox.
    private(set) var resumingDraft: InboxDraftRecord?
    /// The draft the last save confirmed, so Undo can put it back.
    private var confirmedDraft: InboxDraftRecord?
    /// Bumped after each save to the inbox.
    private(set) var inboxSavedCount = 0
    private var userChoseCategory = false
    private var userChoseMethod = false
    private var lastSaved: TransactionDraft?
    private var oldestLoadedDay: Date?

    init(route: QuickCaptureRoute, currencyCode: String, saver: any TransactionSaving, drafts: (any InboxDraftSaving)? = nil,
         calendar: Calendar = .current, now: Date = .now) {
        self.saver = saver
        self.drafts = drafts
        self.calendar = calendar
        switch route {
        case .new(let type):
            let t: TransactionType = type == .adjustment ? .expense : type
            draft = QuickCaptureDrafts.new(type: t, currencyCode: currencyCode, now: now)
            entry = AmountEntry(currencyCode: currencyCode)
        case .repeating(let r):
            // Filled in properly in `load`, once categories and methods are known.
            draft = QuickCaptureDrafts.new(type: r.transactionType, currencyCode: r.currencyCode, now: now)
            entry = AmountEntry(currencyCode: r.currencyCode)
            pendingRepeat = r
        case .newOnDay(let type, let day):
            let t: TransactionType = type == .adjustment ? .expense : type
            let date = QuickCaptureRoute.startDate(for: day, now: now, calendar: calendar)
            draft = QuickCaptureDrafts.new(type: t, currencyCode: currencyCode, now: date)
            entry = AmountEntry(currencyCode: currencyCode)
            pinnedDate = date
        case .draft(let r):
            var d = r.transactionDraft(now: now)
            let e = r.amountMinorUnits.map { AmountEntry(minorUnits: $0, currencyCode: r.currencyCode) } ?? AmountEntry(currencyCode: r.currencyCode)
            d.amountText = e.text
            draft = d
            entry = e
            resumingDraft = r
            userChoseCategory = r.categoryId != nil
            userChoseMethod = r.paymentMethodId != nil
        }
    }

    /// Set when opened for a particular day (Daily Tally): repeating a recent transaction keeps this
    /// date instead of moving to today. The user can still change the date under More details.
    private(set) var pinnedDate: Date?

    private var pendingRepeat: TransactionRecord?

    // MARK: Loading

    func load(_ snapshot: QuickCaptureLoader.Snapshot, now: Date = .now) {
        categories = snapshot.categories
        methods = snapshot.methods
        suggestions = QuickCaptureSuggestions(records: snapshot.records, categories: snapshot.categories.map(\.option),
                                              methods: snapshot.methods, now: now, calendar: calendar)
        oldestLoadedDay = snapshot.isComplete ? .distantPast : snapshot.records.map(\.transactionDate).min().map { calendar.startOfDay(for: $0) }
        if let r = pendingRepeat {
            pendingRepeat = nil
            applyRepeat(r, now: now)
        } else {
            if resumingDraft != nil { dropStaleDraftChoices() }
            suggestDefaultMethod()
        }
    }

    /// A saved draft's category and payment method are hints: dropped when they no longer exist or no
    /// longer fit (a deleted category, a paused account), never silently replaced by another choice.
    private func dropStaleDraftChoices() {
        if let c = draft.categoryId, categoryKinds[c] == nil || categoryKinds[c] != draft.type.categoryKind {
            draft.categoryId = nil
            userChoseCategory = false
        }
        if let m = draft.paymentMethodId, !activeMethods.contains(where: { $0.id == m }) {
            draft.paymentMethodId = nil
            userChoseMethod = false
        }
    }

    /// Whether the duplicate hints already know every transaction on `date`'s day.
    func needsDayRecords(for date: Date) -> Bool {
        guard let oldest = oldestLoadedDay else { return false }
        return calendar.startOfDay(for: date) < oldest
    }

    /// Adds one day's records to the duplicate hints (after `needsDayRecords`).
    func includeDayRecords(_ records: [TransactionRecord]) {
        suggestions?.include(records)
    }

    // MARK: Derived

    var categoryKinds: [UUID: CategoryKind] { Dictionary(categories.map { ($0.id, $0.kind) }, uniquingKeysWith: { a, _ in a }) }
    var activeMethods: [QuickCaptureMethod] { methods.filter(\.isActive) }
    var isEditing: Bool { phase == .editing }
    /// A payment a Shortcuts automation captured (Phase 10). It is finished only in the Tally Tap review, which asks
    /// whether it went through; the inbox never opens it here, and saving or the full editor refuse it if it arrives.
    var isCapturedPayment: Bool { resumingDraft?.source.needsPaymentConfirmation == true }
    var canSave: Bool { phase == .editing && (entry.minorUnits ?? 0) > 0 }

    /// "Finish Later" is offered for expenses and income when the inbox is available.
    var offersSaveToInbox: Bool { drafts != nil && InboxDraftRecord.allowedTypes.contains(draft.type) }

    /// Something worth keeping: an amount, a name or a note.
    var canSaveToInbox: Bool {
        guard phase == .editing, offersSaveToInbox else { return false }
        let hasText = [draft.title, draft.merchant, draft.notes].contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        return (entry.minorUnits ?? 0) > 0 || hasText
    }

    /// Category shortcuts: the most used ones for this type, topped up from the rest in their usual
    /// order, plus the selected category if it isn't already there.
    func categoryShortcuts(limit: Int = 8) -> [QuickCaptureCategory] {
        guard let kind = draft.type.categoryKind else { return [] }
        let ofKind = categories.filter { $0.kind == kind }
        let frequent = (suggestions?.frequentCategories(for: draft.type, limit: limit) ?? []).compactMap { id in ofKind.first { $0.id == id } }
        var result = frequent
        for c in ofKind where result.count < limit && !result.contains(c) { result.append(c) }
        if let selected = draft.categoryId, !result.contains(where: { $0.id == selected }), let c = ofKind.first(where: { $0.id == selected }) {
            result.insert(c, at: 0)
        }
        return result
    }

    func allCategories() -> [QuickCaptureCategory] {
        guard let kind = draft.type.categoryKind else { return [] }
        return categories.filter { $0.kind == kind }
    }

    /// Active methods, recently used first, then the rest in the order they were added.
    var methodChoices: [QuickCaptureMethod] {
        let recent = suggestions?.recentPaymentMethods(for: draft.type, limit: 8) ?? []
        let active = activeMethods
        let first = recent.compactMap { id in active.first { $0.id == id } }
        return first + active.filter { m in !first.contains(m) }
    }

    func categoryName(_ id: UUID?) -> String? { id.flatMap { id in categories.first { $0.id == id }?.name } }
    func methodName(_ id: UUID?) -> String? { id.flatMap { id in methods.first { $0.id == id }?.name } }

    var favorites: [QuickCaptureFavorite] { suggestions?.favorites ?? [] }
    var recent: [TransactionRecord] { suggestions?.recent ?? [] }

    func merchantSuggestions() -> [String] { suggestions?.merchants(matching: draft.merchant) ?? [] }

    /// "Usually paid with …": a method seen with this merchant that isn't the one selected. Offered, never applied.
    var merchantMethodHint: UUID? {
        guard draft.type != .transfer, let m = suggestions?.paymentMethod(forMerchant: draft.merchant), m != draft.paymentMethodId else { return nil }
        return m
    }

    var possibleDuplicates: [TransactionRecord] {
        guard phase == .editing else { return [] }
        return suggestions?.possibleDuplicates(type: draft.type, amountMinorUnits: entry.minorUnits, currencyCode: draft.currencyCode,
                                               date: draft.date, merchant: draft.merchant, paymentMethodId: draft.paymentMethodId) ?? []
    }

    var showsRepaymentWarning: Bool {
        CreditCardRepaymentDetector.shouldWarn(type: draft.type, title: draft.title, merchant: draft.merchant, categoryName: categoryName(draft.categoryId))
    }

    var isRepaymentTransfer: Bool {
        let dest = draft.transferDestinationPaymentMethodId.flatMap { id in methods.first { $0.id == id }?.type }
        return CreditCardRepaymentDetector.isRepaymentTransfer(type: draft.type, destinationType: dest)
    }

    // MARK: Editing

    @discardableResult
    func press(_ key: AmountEntry.Key) -> Bool {
        guard phase == .editing, entry.press(key) else { return false }
        draft.amountText = entry.text
        return true
    }

    /// Text typed in the amount field (system decimal pad). Applied only when the whole text is an
    /// amount the currency allows; otherwise the amount stays as it was and false is returned.
    @discardableResult
    func setAmountInput(_ typed: String, decimalSeparator: String) -> Bool {
        guard phase == .editing,
              let next = AmountEntry(typed: typed, currencyCode: draft.currencyCode, decimalSeparator: decimalSeparator) else { return false }
        entry = next
        draft.amountText = entry.text
        return true
    }

    func setType(_ type: TransactionType) {
        guard phase == .editing, type != draft.type, type != .adjustment else { return }
        draft.type = type
        if let c = draft.categoryId, categoryKinds[c] != type.categoryKind {
            draft.categoryId = nil
            userChoseCategory = false
            provenance.categorySuggested = false
        }
        if type != .income && type != .expense { draft.isRefund = false }
        if type != .transfer { draft.transferDestinationPaymentMethodId = nil }
        if !userChoseMethod { draft.paymentMethodId = nil; suggestDefaultMethod() }
        if !userChoseCategory { applyMerchantCategory() }
    }

    func selectCategory(_ id: UUID?) {
        guard phase == .editing else { return }
        draft.categoryId = id
        userChoseCategory = id != nil
        provenance.categorySuggested = false
    }

    func selectMethod(_ id: UUID?) {
        guard phase == .editing else { return }
        draft.paymentMethodId = id
        userChoseMethod = true
        provenance.paymentMethodSuggested = false
    }

    func selectDestination(_ id: UUID?) {
        guard phase == .editing else { return }
        draft.transferDestinationPaymentMethodId = id
    }

    func setMerchant(_ text: String) {
        guard phase == .editing else { return }
        draft.merchant = text
        if !userChoseCategory { applyMerchantCategory() }
    }

    func setNotes(_ text: String) { if phase == .editing { draft.notes = text } }
    func setRefund(_ on: Bool) { if phase == .editing, draft.type == .income || draft.type == .expense { draft.isRefund = on } }
    func setDate(_ date: Date) { if phase == .editing { draft.date = date } }

    /// Keeps the digits when they fit the new currency, otherwise clears the amount. Never converts.
    func setCurrency(_ code: String) {
        guard phase == .editing, code != draft.currencyCode else { return }
        entry = entry.changingCurrency(to: code)
        draft.currencyCode = code
        draft.amountText = entry.text
    }

    func convertToTransfer() {
        guard phase == .editing else { return }
        setType(.transfer)
    }

    func applyFavorite(_ f: QuickCaptureFavorite, now: Date = .now) {
        guard phase == .editing else { return }
        let keepAmount = f.currencyCode == entry.currencyCode ? entry : AmountEntry(currencyCode: f.currencyCode)
        var d = QuickCaptureDrafts.from(f, now: now)
        d.date = draft.date
        d.amountText = keepAmount.text
        draft = d
        entry = keepAmount
        userChoseCategory = d.categoryId != nil
        provenance.categorySuggested = false
        userChoseMethod = d.paymentMethodId != nil
        provenance.paymentMethodSuggested = false
        if d.paymentMethodId == nil { suggestDefaultMethod() }
        if !userChoseCategory { applyMerchantCategory() }
    }

    /// Fills in the favorite's last amount, only when the user asks.
    func useAmount(_ minorUnits: Int64) {
        guard phase == .editing else { return }
        entry = AmountEntry(minorUnits: minorUnits, currencyCode: draft.currencyCode)
        draft.amountText = entry.text
    }

    func applyRepeat(_ r: TransactionRecord, now: Date = .now) {
        guard phase == .editing else { return }
        draft = QuickCaptureDrafts.repeating(r, now: pinnedDate ?? now, categoryKinds: categoryKinds, activeMethodIds: Set(activeMethods.map(\.id)))
        entry = AmountEntry(minorUnits: r.amountMinorUnits, currencyCode: r.currencyCode)
        draft.amountText = entry.text
        userChoseCategory = draft.categoryId != nil
        userChoseMethod = draft.paymentMethodId != nil
        provenance = QuickCaptureProvenance()
    }

    private func suggestDefaultMethod() {
        guard draft.paymentMethodId == nil, let id = suggestions?.defaultPaymentMethod(for: draft.type) else {
            provenance.paymentMethodSuggested = false
            return
        }
        draft.paymentMethodId = id
        provenance.paymentMethodSuggested = true
    }

    private func applyMerchantCategory() {
        if let s = suggestions?.category(forMerchant: draft.merchant, type: draft.type) {
            draft.categoryId = s.categoryId
            provenance.categorySuggested = true
        } else if provenance.categorySuggested {
            draft.categoryId = nil
            provenance.categorySuggested = false
        }
    }

    // MARK: Saving

    /// The draft that would be saved (or handed to the full editor), with the typed amount.
    var draftForSaving: TransactionDraft {
        var d = draft
        d.amountText = entry.text
        if d.type == .transfer && d.resolvedTitle.isEmpty {
            d.title = isRepaymentTransfer ? "Card payment" : "Transfer"
        }
        return QuickCaptureDrafts.withTitle(d, categoryName: d.type.categoryKind == nil ? nil : categoryName(d.categoryId))
    }

    /// Saves once. Repeated calls while a save runs, or after it succeeded, do nothing. On failure
    /// the form stays as it was so the user can fix it; success is shown only after the store saved.
    /// When finishing an inbox draft, the transaction is saved and the draft removed in one save.
    func save(now: Date = .now) {
        guard phase == .editing else { return }
        phase = .saving
        var toSave = draftForSaving
        // With no title, merchant or category, the type names it ("Income"), as "Transfer" does, so Save never
        // stops at a title field Quick Add doesn't show. The merchant is never made up. The full editor isn't
        // given this title: there the person can type one.
        if toSave.resolvedTitle.isEmpty {
            toSave.title = toSave.type == .income ? "Income" : (toSave.isRefund ? "Refund" : "Expense")
        }
        do {
            let record: TransactionRecord
            if let resuming = resumingDraft, let drafts {
                do {
                    record = try drafts.confirmDraft(id: resuming.id, as: toSave, categoryKinds: categoryKinds, now: now)
                } catch RepositoryError.notFound {
                    throw QuickCaptureInboxError.draftAlreadyGone
                }
                confirmedDraft = resuming
            } else {
                record = try saver.save(toSave, categoryKinds: categoryKinds, now: now)
                confirmedDraft = nil
            }
            lastSaved = toSave
            suggestions?.recordSaved(record)
            savedCount += 1
            phase = .saved(record)
        } catch {
            phase = .editing
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "The transaction couldn't be saved. Nothing was changed."
        }
    }

    /// Saves the form to the Financial Inbox to finish later. Nothing is recorded or counted. Only
    /// shown as saved after the store saved; a failure leaves the form as it was.
    func saveToInbox(now: Date = .now) {
        guard canSaveToInbox, let drafts else { return }
        phase = .saving
        var d = draft
        d.amountText = entry.text
        do {
            let record = try drafts.saveDraft(d, replacing: resumingDraft?.id, now: now)
            resumingDraft = record
            inboxSavedCount += 1
            phase = .savedToInbox(record)
        } catch {
            phase = .editing
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "It couldn't be saved to the inbox. Nothing was changed."
        }
    }

    /// After a save: a fresh entry with the same type, currency, date and account(s).
    func addAnother() {
        switch phase {
        case .saved:
            guard let last = lastSaved else { return }
            draft = QuickCaptureDrafts.next(after: last)
            entry = AmountEntry(currencyCode: last.currencyCode)
        case .savedToInbox(let r):
            draft = QuickCaptureDrafts.new(type: r.type, currencyCode: r.currencyCode, now: r.date ?? .now)
            entry = AmountEntry(currencyCode: r.currencyCode)
        default:
            return
        }
        resumingDraft = nil
        confirmedDraft = nil
        userChoseCategory = false
        provenance.categorySuggested = false
        phase = .editing
    }

    /// Deletes only the transaction this session just saved, through the repository's normal delete
    /// (which also tidies split and subscription links). Refused if a statement line has been
    /// confirmed against it since. The form comes back with the same details so it can be corrected.
    func undo(isMatchedToStatement: (UUID) -> Bool) {
        guard case .saved(let record) = phase, let last = lastSaved else { return }
        if isMatchedToStatement(record.id) {
            errorMessage = "This transaction is now matched to a statement line, so it can't be undone here. Edit or delete it from Transactions."
            return
        }
        do {
            if let restored = confirmedDraft, let drafts {
                // Finishing a draft is undone by deleting that transaction and putting the draft back.
                try drafts.undoConfirmation(transactionId: record.id, restoring: restored)
                confirmedDraft = nil
            } else {
                try saver.delete(id: record.id)
            }
            suggestions?.recordRemoved(record)
            undoCount += 1
            draft = last
            draft.editingId = nil
            entry = AmountEntry(text: last.amountText, currencyCode: last.currencyCode) ?? AmountEntry(currencyCode: last.currencyCode)
            phase = .editing
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "The transaction couldn't be removed."
        }
    }
}
