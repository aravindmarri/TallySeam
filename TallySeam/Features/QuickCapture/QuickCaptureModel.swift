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
    /// A new bill or subscription, from their own screens.
    case newObligation(ObligationKind)
    /// A payment of a bill or subscription that is already set up, by its id.
    case payObligation(UUID)

    var id: String {
        switch self {
        case .new(let t): "new-\(t.rawValue)"
        case .repeating(let r): "repeat-\(r.id)"
        case .newOnDay(let t, let day): "day-\(day.string)-\(t.rawValue)"
        case .draft(let d): "draft-\(d.id)"
        case .newObligation(let k): "new-\(k.rawValue)"
        case .payObligation(let id): "pay-\(id)"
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
        /// Open loans and personal debts a transfer can pay (Quick Add 3.0).
        var loans: [MovementLoan] = []
        var debts: [MovementDebt] = []
        /// What a repeated transaction or a resumed inbox draft was for, by its id.
        var carried: [UUID: CarriedPurpose] = [:]
        /// The active bills and subscriptions a payment can belong to, and the subscription types (2.2).
        var obligations: [ObligationOption] = []
        var subscriptionTypes: [SubscriptionTypeOption] = []
    }

    static func load(context: ModelContext, limit: Int = historyLimit, carryingFor ids: [UUID] = []) throws -> Snapshot {
        var recent = FetchDescriptor<MoneyTransaction>(sortBy: [SortDescriptor(\.transactionDate, order: .reverse)])
        recent.fetchLimit = limit
        let categories = try context.fetch(FetchDescriptor<SpendingCategory>(sortBy: [SortDescriptor(\.displayOrder)])).map {
            QuickCaptureCategory(id: $0.id, name: $0.name, symbol: $0.symbol, colorIdentifier: $0.colorIdentifier, kind: $0.kind)
        }
        let methods = try context.fetch(FetchDescriptor<PaymentMethod>(sortBy: [SortDescriptor(\.createdAt)])).map {
            QuickCaptureMethod(id: $0.id, name: $0.name, type: $0.type, isActive: $0.isActive)
        }
        let records = try context.fetch(recent).map(\.record)
        // Loans and debts are a convenience here: without them Quick Add still records ordinary entries.
        let liabilities = (try? MovementLoader.load(context: context)) ?? (loans: [], debts: [])
        var carried: [UUID: CarriedPurpose] = [:]
        let repository = LiabilityRepository(context: context)
        for id in ids {
            if let c = try? InboxDraftPurposes.carried(draftId: id, context: context) {
                carried[id] = c
            } else if let c = try? repository.classification(transactionId: id),
                      let copy = CarriedPurpose.forCopy(of: c, payment: try? repository.payment(transactionId: id)) {
                carried[id] = copy
            }
        }
        return Snapshot(records: records, categories: categories, methods: methods, isComplete: records.count < limit,
                        loans: liabilities.loans, debts: liabilities.debts, carried: carried,
                        obligations: (try? ObligationRepository(context: context).options()) ?? [],
                        subscriptionTypes: (try? SubscriptionTypeOption.all(context: context)) ?? [])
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
        /// A bill or subscription was set up and nothing was paid, so there is no transaction.
        case scheduled(title: String, kind: ObligationKind)
    }

    private(set) var phase: Phase = .editing
    private(set) var draft: TransactionDraft
    private(set) var entry: AmountEntry
    private(set) var provenance = QuickCaptureProvenance()
    private(set) var suggestions: QuickCaptureSuggestions?
    private(set) var categories: [QuickCaptureCategory] = []
    private(set) var methods: [QuickCaptureMethod] = []
    var errorMessage: String?
    /// Set when the loan already has a payment of this amount on this day; the person confirms or cancels.
    var confirmDuplicateLoanPayment = false
    /// Set only by "Record Anyway" for the one save that follows.
    private var allowsSameDayDuplicate = false
    /// Bumped after each successful save (drives the success haptic).
    private(set) var savedCount = 0
    /// Bumped after an undo.
    private(set) var undoCount = 0

    private let saver: any TransactionSaving
    private let drafts: (any InboxDraftSaving)?
    /// Loan payments, purposes and personal debts (Quick Add 3.0). nil keeps Quick Add to ordinary entries.
    private let movements: (any MoneyMovementSaving)?
    /// Bills and subscriptions recorded with the entry (2.2). nil leaves them out.
    private let obligations: (any ObligationSaving)?

    // MARK: Bill and subscription state (2.2)

    /// The bill or subscription this entry creates or pays.
    private(set) var obligation: ObligationChoice = .none
    private(set) var obligationOptions: [ObligationOption] = []
    private(set) var subscriptionTypes: [SubscriptionTypeOption] = []
    /// A likely duplicate, asked about once before anything is saved.
    var pendingDuplicate: ObligationDuplicate?
    /// The duplicate questions the person answered for this entry.
    private var answers = ObligationAnswers()
    /// The bill whose values filled the entry in, so choosing another one replaces them.
    private var filledFrom: ObligationOption?
    /// What the last save did to a bill or subscription, for the saved screen and Undo.
    private(set) var lastObligation: ObligationReceipt?
    /// The entry's own id, so a repeated tap or a retry never records it twice.
    private(set) var entryId = UUID()
    /// True once a loan or card payment was chosen as what an expense is for: the choices stay in view.
    private(set) var kindChosen = false
    private var dismissedSuggestion: ObligationSuggestion?
    /// The bill set-up put aside while the entry is income or a transfer.
    private var obligationForExpense: ObligationChoice = .none
    private var pendingObligation: UUID?
    private var choosingLoan = false
    /// The Subscriptions category was filled in by choosing Subscription, not by the person.
    private var categoryFromKind = false
    /// The inbox draft a bill or subscription save finished, so Undo can put it back.
    private var finishedWithObligation: (InboxDraftRecord, CarriedPurpose?)?

    // MARK: Money movement state (Quick Add 3.0)

    private(set) var loans: [MovementLoan] = []
    private(set) var debts: [MovementDebt] = []
    /// Recent expenses a reimbursement can be linked to.
    private(set) var recentExpenses: [MovementExpense] = []
    /// Where a transfer's money went. nil until the person chooses.
    private(set) var destination: MovementDestination?
    /// The purpose the person chose. nil means ordinary (expense, income) or the destination's suggestion (transfer).
    private(set) var chosenPurpose: TransactionPurpose?
    /// The person for a personal payment, as typed. Saved as the purpose's counterparty, never as a merchant.
    private(set) var personName = ""
    /// The existing personal debt a payment adds to or settles.
    private(set) var debtId: UUID?
    /// The expense a reimbursement pays back.
    private(set) var linkedExpenseId: UUID?
    private(set) var loanPaymentKind: LoanPaymentKind = .regular
    /// The loan payment breakdown as typed. Used only when `addsBreakdownLater` is off.
    var allocationText = AllocationText()
    /// "I'll add the breakdown later": the cash is recorded, principal is not touched.
    private(set) var addsBreakdownLater = true
    /// Said when a selection put the entry in another currency, so a change of currency is never silent.
    private(set) var currencyNotice: String?
    /// The currency Quick Add opened with (Settings, or the record being repeated or finished).
    let baseCurrencyCode: String
    /// The entry's currency before a loan or debt moved it, to put back when that selection is undone.
    private var currencyBeforeSelection: String?
    private var lastReceipt: MovementReceipt?
    /// The inbox draft a money movement finished, so Undo can put it back.
    private var finishedThroughMovement: (InboxDraftRecord, CarriedPurpose?)?
    private let calendar: Calendar
    /// The inbox draft being finished, when opened from the Financial Inbox.
    private(set) var resumingDraft: InboxDraftRecord?
    /// The draft the last save confirmed, so Undo can put it back.
    private var confirmedDraft: InboxDraftRecord?
    /// Bumped after each save to the inbox.
    private(set) var inboxSavedCount = 0
    private var userChoseCategory = false
    private var userChoseMethod = false
    /// The merchant, description and note typed for each type in this form. Switching type takes them away (a shop's
    /// name never becomes the payer of income, or a transfer's description), and switching back brings them back.
    private var textByType: [TransactionType: TypedText] = [:]
    private struct TypedText { var merchant: String; var title: String; var notes: String }
    private var lastSaved: TransactionDraft?
    private var oldestLoadedDay: Date?

    init(route: QuickCaptureRoute, currencyCode: String, saver: any TransactionSaving, drafts: (any InboxDraftSaving)? = nil,
         movements: (any MoneyMovementSaving)? = nil, obligations: (any ObligationSaving)? = nil, calendar: Calendar = .current,
         now: Date = .now) {
        self.obligations = obligations
        self.saver = saver
        self.drafts = drafts
        self.movements = movements
        self.calendar = calendar
        switch route {
        case .repeating(let r): baseCurrencyCode = r.currencyCode
        case .draft(let r): baseCurrencyCode = r.currencyCode
        default: baseCurrencyCode = currencyCode
        }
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
        case .newObligation(let kind):
            draft = QuickCaptureDrafts.new(type: .expense, currencyCode: currencyCode, now: now)
            entry = AmountEntry(currencyCode: currencyCode)
            obligation = .create(ObligationSetup(kind: kind, isPaid: false))
        case .payObligation(let id):
            draft = QuickCaptureDrafts.new(type: .expense, currencyCode: currencyCode, now: now)
            entry = AmountEntry(currencyCode: currencyCode)
            pendingObligation = id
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
        loans = snapshot.loans
        debts = snapshot.debts
        obligationOptions = snapshot.obligations
        subscriptionTypes = snapshot.subscriptionTypes
        recentExpenses = snapshot.records.filter { $0.transactionType == .expense && !$0.isRefund }
            .sorted { ($1.transactionDate, $1.id.uuidString) < ($0.transactionDate, $0.id.uuidString) }
            .prefix(40)
            .map { MovementExpense(id: $0.id, title: $0.title, date: $0.transactionDate, amountMinorUnits: $0.amountMinorUnits, currencyCode: $0.currencyCode) }
        suggestions = QuickCaptureSuggestions(records: snapshot.records, categories: snapshot.categories.map(\.option),
                                              methods: snapshot.methods, now: now, calendar: calendar)
        oldestLoadedDay = snapshot.isComplete ? .distantPast : snapshot.records.map(\.transactionDate).min().map { calendar.startOfDay(for: $0) }
        if let r = pendingRepeat {
            pendingRepeat = nil
            applyRepeat(r, now: now)
            // Repeat keeps what it was for; the breakdown belongs to that one payment, so it is asked for again.
            if let c = snapshot.carried[r.id] { applyCarried(c, keepsBreakdownAndLink: false) }
        } else {
            if resumingDraft != nil { dropStaleDraftChoices() }
            suggestDefaultMethod()
            if let id = resumingDraft?.id, let c = snapshot.carried[id] { applyCarried(c, keepsBreakdownAndLink: true) }
            if case .create(let setup) = obligation { fitCategory(to: setup.kind) }
            if let id = pendingObligation {
                pendingObligation = nil
                payObligation(id)
            }
        }
    }

    /// The ids whose purpose the loader should read: the transaction being repeated, or the inbox draft being finished.
    var carryLookupIds: [UUID] { [pendingRepeat?.id, resumingDraft?.id].compactMap { $0 } }

    /// What this entry is for, as it would be saved: carried to the full editor and kept with Finish Later.
    var carriedPurpose: CarriedPurpose? {
        guard allowsAdvanced, let plan = movementPlan(from: draftForSaving) else { return nil }
        return CarriedPurpose(plan: plan) { id in debts.first { $0.id == id }?.direction }
    }

    /// The whole entry as it stands, for the full editor. A loan payment and money sent to a person are money out, so
    /// they are handed over as the expense they are saved as, not as a transfer between the person's own accounts.
    var composition: TransactionComposition {
        var d = draftForSaving
        let carried = carriedPurpose
        if carried != nil, let plan = movementPlan(from: d) {
            switch plan {
            case .loanPayment:
                d.type = .expense
                d.transferDestinationPaymentMethodId = nil
                d.categoryId = nil
            case .entry(let out, _, _), .newDebt(let out, _, _), .debtEntry(let out, _, _, _):
                d = out
            }
        }
        d.title = draft.title
        return TransactionComposition(entryId: entryId, draft: d, carried: carried, obligation: obligation, inboxDraftId: resumingDraft?.id)
    }

    /// Takes the entry back from the full editor with everything typed there. Details Quick Add doesn't show (the month
    /// it counts in, a receipt) stay on the entry.
    func adopt(_ c: TransactionComposition) {
        guard phase == .editing, c.draft.type != .adjustment else { return }
        entryId = c.entryId
        currencyBeforeSelection = nil
        resetMovement()
        draft = c.draft
        // The text as it was typed when Quick Add can show it; otherwise ("1,234.50") the same amount written its way.
        let code = c.draft.currencyCode
        let value = CurrencyMath.parseTyped(c.draft.amountText, currencyCode: code)
        let asTyped = AmountEntry(text: c.draft.amountText, currencyCode: code)
        entry = asTyped.flatMap { $0.minorUnits == value ? $0 : nil } ?? value.map { AmountEntry(minorUnits: $0, currencyCode: code) }
            ?? AmountEntry(currencyCode: code)
        let typed = entry
        obligation = c.obligation
        obligationForExpense = .none
        userChoseCategory = draft.categoryId != nil
        userChoseMethod = draft.paymentMethodId != nil
        provenance = QuickCaptureProvenance()
        syncDestinationFromDraft()
        if let carried = c.carried {
            applyCarried(carried, keepsBreakdownAndLink: true)
            // A purpose's own money direction is kept; a loan is paid from Quick Add as a transfer to it.
            if draft.currencyCode == typed.currencyCode { entry = typed }
        }
        kindChosen = destination.map { if case .loan = $0 { return true } else { return false } } ?? false
        draft.amountText = entry.text
    }

    /// Puts back what a repeated transaction or a saved draft was for. Only a loan or person that still exists (and
    /// is still open) is chosen again; otherwise the entry stays ordinary and the person chooses.
    func applyCarried(_ c: CarriedPurpose, keepsBreakdownAndLink: Bool) {
        guard phase == .editing else { return }
        if let kept = c.obligation, obligations != nil, draft.type == .expense {
            // A bill that was deleted or paused since can't be paid here: the entry stays ordinary.
            if case .payExisting(let id) = kept, !obligationOptions.contains(where: { $0.id == id }) { obligation = .none } else { obligation = kept }
        }
        switch c.purpose {
        case .loanPayment:
            guard let id = c.loanId, let loan = loans.first(where: { $0.id == id }) else { return }
            draft.type = .transfer
            draft.categoryId = nil
            draft.isRefund = false
            draft.transferDestinationPaymentMethodId = nil
            destination = .loan(id)
            chosenPurpose = nil
            useCurrency(loan.currencyCode, reason: loan.name)
            loanPaymentKind = c.loanPaymentKind ?? .regular
            if keepsBreakdownAndLink, let a = c.allocation {
                allocationText = AllocationText(a, currencyCode: draft.currencyCode)
                addsBreakdownLater = false
            }
        case .unclassified, .expense, .income:
            return
        default:
            if let id = c.personalDebtId {
                guard let debt = debts.first(where: { $0.id == id }) else { return }
                debtId = id
                personName = debt.counterparty
            } else {
                personName = c.counterparty ?? ""
            }
            chosenPurpose = c.purpose
            if keepsBreakdownAndLink { linkedExpenseId = c.linkedTransactionId }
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
    var canSave: Bool {
        phase == .editing && ((entry.minorUnits ?? 0) > 0 || needsNoAmount) && issues.isEmpty && obligationIssues.isEmpty && !needsHandOff
    }

    /// "Finish Later" is offered for expenses and income when the inbox is available.
    /// A loan payment can be finished later too: it is kept as an expense with the loan beside it, and becomes a payment
    /// of that loan again when the draft is opened.
    var offersSaveToInbox: Bool { drafts != nil && (InboxDraftRecord.allowedTypes.contains(draft.type) || activity == .loanPayment) }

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
        textByType[draft.type] = TypedText(merchant: draft.merchant, title: draft.title, notes: draft.notes)
        let kept = textByType[type] ?? TypedText(merchant: "", title: "", notes: "")
        draft.merchant = kept.merchant
        draft.title = kept.title
        draft.notes = kept.notes
        if draft.type == .expense { obligationForExpense = obligation }
        draft.type = type
        obligation = type == .expense ? obligationForExpense : .none
        kindChosen = false
        if let c = draft.categoryId, categoryKinds[c] != type.categoryKind {
            draft.categoryId = nil
            userChoseCategory = false
            provenance.categorySuggested = false
        }
        if type != .income && type != .expense { draft.isRefund = false }
        if type != .transfer { draft.transferDestinationPaymentMethodId = nil }
        resetMovement()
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
        // The source can never also be the destination.
        if let id, destination?.paymentMethodId == id { chooseDestination(nil) }
        userChoseMethod = true
        provenance.paymentMethodSuggested = false
    }

    /// A transfer to one of the person's own accounts, cards or investment accounts, by account id.
    func selectDestination(_ id: UUID?) {
        guard phase == .editing else { return }
        guard let id, let type = methodType(id) else { return chooseDestination(nil) }
        switch type {
        case .creditCard: chooseDestination(.card(id))
        case .investment: chooseDestination(.investmentAccount(id))
        default: chooseDestination(.account(id))
        }
    }

    func setMerchant(_ text: String) {
        guard phase == .editing else { return }
        draft.merchant = text
        if !userChoseCategory { applyMerchantCategory() }
    }

    func setNotes(_ text: String) { if phase == .editing { draft.notes = text } }
    /// The description (the transaction's title). Optional: a blank one is filled from the category or purpose.
    func setDescription(_ text: String) { if phase == .editing { draft.title = text } }
    func setRefund(_ on: Bool) { if phase == .editing, draft.type == .income || draft.type == .expense { draft.isRefund = on; if on { obligation = .none } } }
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
        obligation = .none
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
        obligation = .none
        draft = QuickCaptureDrafts.repeating(r, now: pinnedDate ?? now, categoryKinds: categoryKinds, activeMethodIds: Set(activeMethods.map(\.id)))
        entry = AmountEntry(minorUnits: r.amountMinorUnits, currencyCode: r.currencyCode)
        draft.amountText = entry.text
        userChoseCategory = draft.categoryId != nil
        userChoseMethod = draft.paymentMethodId != nil
        provenance = QuickCaptureProvenance()
        resetMovement()
        syncDestinationFromDraft()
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
            switch effectivePurpose {
            case .some(let p) where p != .internalTransfer && p != .creditCardRepayment && !isRepaymentTransfer: d.title = p.title
            default: d.title = isRepaymentTransfer ? "Card payment" : "Transfer"
            }
        }
        return QuickCaptureDrafts.withTitle(d, categoryName: d.type.categoryKind == nil ? nil : categoryName(d.categoryId))
    }

    /// Saves once. Repeated calls while a save runs, or after it succeeded, do nothing. On failure
    /// the form stays as it was so the user can fix it; success is shown only after the store saved.
    /// When finishing an inbox draft, the transaction is saved and the draft removed in one save.
    func save(now: Date = .now) {
        guard phase == .editing else { return }
        defer { allowsSameDayDuplicate = false }
        // Anything still missing is already shown inline; Save never reveals an unexplained error.
        if let first = issues.first {
            errorMessage = first.message
            return
        }
        if let first = obligationIssues.first {
            errorMessage = first.errorDescription
            return
        }
        guard !needsHandOff else { return }
        phase = .saving
        // A blank description and merchant are fine: the title comes from the category, the purpose or the type
        // (`TransactionDraft.makeRecord`), and the merchant is never made up.
        var toSave = draftForSaving
        toSave.newId = entryId
        do {
            if obligation != .none, let obligations {
                toSave = obligationDraft
                toSave.newId = entryId
                try saveObligation(toSave, with: obligations, now: now)
                return
            }
            let record: TransactionRecord
            if allowsAdvanced, let movements, let plan = movementPlan(from: toSave), !(resumingDraft != nil && plan.isPlainEntry) {
                // Finishing an inbox draft removes it in the same save, so it can never be recorded twice. A draft with
                // nothing beside it is finished by the inbox itself (below), as before.
                let carried = carriedPurpose
                let receipt = try movements.record(plan, finishingDraft: resumingDraft?.id, categoryKinds: categoryKinds, now: now)
                lastReceipt = receipt
                confirmedDraft = nil
                finishedThroughMovement = resumingDraft.map { ($0, carried) }
                if let id = resumingDraft?.id { drafts?.noteFinished(draftId: id, at: now) }
                record = receipt.transaction
            } else if let resuming = resumingDraft, let drafts {
                do {
                    record = try drafts.confirmDraft(id: resuming.id, as: toSave, categoryKinds: categoryKinds, now: now)
                } catch RepositoryError.notFound {
                    throw QuickCaptureInboxError.draftAlreadyGone
                }
                confirmedDraft = resuming
            } else {
                record = try saver.save(toSave, categoryKinds: categoryKinds, now: now)
                confirmedDraft = nil
                lastReceipt = nil
            }
            lastSaved = toSave
            suggestions?.recordSaved(record)
            savedCount += 1
            phase = .saved(record)
        } catch LiabilityError.possibleDuplicatePayment {
            phase = .editing
            confirmDuplicateLoanPayment = true
        } catch let duplicate as ObligationDuplicate {
            phase = .editing
            pendingDuplicate = duplicate
        } catch {
            phase = .editing
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "The transaction couldn't be saved. Nothing was changed."
        }
    }

    /// Records the loan payment after the person confirmed that a second one on the same day is intended.
    func saveConfirmingDuplicate(now: Date = .now) {
        allowsSameDayDuplicate = true
        save(now: now)
    }

    /// Saves the form to the Financial Inbox to finish later. Nothing is recorded or counted. Only
    /// shown as saved after the store saved; a failure leaves the form as it was.
    func saveToInbox(now: Date = .now) {
        guard canSaveToInbox, let drafts else { return }
        phase = .saving
        var d = draft
        d.amountText = entry.text
        var carried = carriedPurpose ?? (activity == .loanPayment
            ? selectedLoan.map { CarriedPurpose(purpose: .loanPayment, loanId: $0.id, loanPaymentKind: loanPaymentKind) } : nil)
        if obligation != .none { carried = keptPurpose }
        if let type = carried?.requiredType, d.type != type {
            d.type = type
            d.transferDestinationPaymentMethodId = nil
            d.categoryId = nil
        }
        do {
            let record = try drafts.saveDraft(d, carrying: carried, replacing: resumingDraft?.id, now: now)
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
        case .scheduled:
            draft = QuickCaptureDrafts.new(type: .expense, currencyCode: draft.currencyCode, now: .now)
            entry = AmountEntry(currencyCode: draft.currencyCode)
        default:
            return
        }
        startNewEntry()
        resumingDraft = nil
        confirmedDraft = nil
        lastReceipt = nil
        // Text typed for another type belonged to the entry just saved, never to the new one.
        textByType = [:]
        userChoseCategory = false
        provenance.categorySuggested = false
        resetMovement()
        syncDestinationFromDraft()
        phase = .editing
    }

    /// Deletes only the transaction this session just saved, through the repository's normal delete
    /// (which also tidies split and subscription links). Refused if a statement line has been
    /// confirmed against it since. The form comes back with the same details so it can be corrected.
    func undo(isMatchedToStatement: (UUID) -> Bool) {
        if case .scheduled = phase { return undoSchedule() }
        guard case .saved(let record) = phase, let last = lastSaved else { return }
        if isMatchedToStatement(record.id) {
            errorMessage = "This transaction is now matched to a statement line, so it can't be undone here. Edit or delete it from Transactions."
            return
        }
        do {
            if let receipt = lastObligation, let obligations {
                try undoObligation(receipt, with: obligations)
            } else if let receipt = lastReceipt, let movements {
                if let finished = finishedThroughMovement {
                    // The inbox draft it finished comes back, same draft and what it was for, in the same save.
                    try movements.undo(receipt, restoringDraft: finished.0, carrying: finished.1)
                    drafts?.forgetFinished(draftId: finished.0.id)
                    resumingDraft = finished.0
                } else {
                    try movements.undo(receipt)
                }
                lastReceipt = nil
                finishedThroughMovement = nil
            } else if let restored = confirmedDraft, let drafts {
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
            draft.newId = nil
            entryId = UUID()
            entry = AmountEntry(text: last.amountText, currencyCode: last.currencyCode) ?? AmountEntry(currencyCode: last.currencyCode)
            phase = .editing
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "The transaction couldn't be removed."
        }
    }

    // MARK: Money movement (Quick Add 3.0)

    /// Loan payments, purposes and personal debts are offered whenever they can be saved in one save. Finishing a
    /// Financial Inbox entry is included: the draft is removed in that same save (`record(_:finishingDraft:)`), so what
    /// it was kept for with Finish Later is recorded once, with its purpose.
    var allowsAdvanced: Bool { movements != nil }

    /// The purpose that will be saved: the person's choice, otherwise a transfer destination's suggestion.
    var effectivePurpose: TransactionPurpose? {
        if let chosenPurpose { return chosenPurpose }
        guard draft.type == .transfer, let destination else { return nil }
        return MovementPurposes.suggested(sourceType: methodType(draft.paymentMethodId), destination: destination,
                                          destinationType: methodType(destination.paymentMethodId))
    }

    var activity: MovementActivity { MovementActivity.resolve(type: draft.type, destination: destination, purpose: effectivePurpose) }
    var labels: MovementLabels { MovementLabels.of(activity) }

    var selectedLoan: MovementLoan? {
        guard case .loan(let id) = destination else { return nil }
        return loans.first { $0.id == id }
    }

    var selectedDebt: MovementDebt? { debtId.flatMap { id in debts.first { $0.id == id } } }

    func methodType(_ id: UUID?) -> PaymentMethodType? { id.flatMap { id in methods.first { $0.id == id }?.type } }

    var destinationGroups: [(group: DestinationGroup, options: [DestinationOption])] {
        let all = MovementCatalog.destinations(sourceId: draft.paymentMethodId, methods: methods, loans: loans, debts: debts,
                                               currencyCode: draft.currencyCode)
        guard allowsAdvanced else {
            // Nothing can be saved beside the transaction here: only the person's own accounts and cards.
            return all.filter { $0.group == .myAccounts || $0.group == .creditCards || $0.group == .investments }
                .map { (g, options) in (g, options.filter { $0.destination != .investmentTrade }) }
                .filter { !$0.options.isEmpty }
        }
        return all
    }

    func destinationTitle(_ d: MovementDestination?) -> String? {
        guard let d else { return nil }
        for (_, options) in destinationGroups { if let o = options.first(where: { $0.destination == d }) { return o.title } }
        return nil
    }

    /// Purposes the person may pick for this entry. Empty when nothing needs choosing.
    var purposeChoices: [TransactionPurpose] {
        guard allowsAdvanced else { return [] }
        switch draft.type {
        case .transfer: return destination.map(MovementPurposes.transferChoices) ?? []
        case .income, .expense: return draft.isRefund ? [] : MovementPurposes.choices(for: draft.type)
        case .adjustment: return []
        }
    }

    /// Existing personal debts this payment can belong to, in its currency first.
    var debtChoices: [MovementDebt] {
        guard case .personal(let p) = activity else { return [] }
        let candidates: [MovementDebt]
        switch p {
        case .moneyLent: candidates = debts.filter { $0.direction == .lent }
        case .loanRepaymentReceived: candidates = debts.filter { $0.direction == .lent && $0.remainingMinorUnits > 0 }
        case .moneyBorrowed: candidates = debts.filter { $0.direction == .borrowed }
        case .borrowedMoneyRepaid: candidates = debts.filter { $0.direction == .borrowed && $0.remainingMinorUnits > 0 }
        default: return []
        }
        return candidates.sorted { ($0.currencyCode == draft.currencyCode ? 0 : 1, $0.counterparty) < ($1.currencyCode == draft.currencyCode ? 0 : 1, $1.counterparty) }
    }

    /// Expenses a reimbursement can pay back: same currency, at least as large.
    var reimbursableExpenses: [MovementExpense] {
        guard effectivePurpose == .reimbursement else { return [] }
        let amount = entry.minorUnits ?? 0
        return recentExpenses.filter { $0.currencyCode == draft.currencyCode && $0.amountMinorUnits >= amount && $0.id != lastReceipt?.transaction.id }
    }

    /// The loan payment breakdown, or nil for "I'll add the breakdown later".
    var allocation: LoanAllocation? { addsBreakdownLater ? nil : allocationText.allocation(currencyCode: draft.currencyCode) }

    var movementInput: MovementInput {
        var i = MovementInput(type: draft.type, amountMinorUnits: entry.minorUnits, currencyCode: draft.currencyCode,
                              sourceId: draft.paymentMethodId, destination: destination, purpose: effectivePurpose)
        i.counterparty = personName
        i.debt = selectedDebt
        i.loan = selectedLoan
        if !addsBreakdownLater {
            i.allocation = allocationText.allocation(currencyCode: draft.currencyCode)
            i.allocationTextInvalid = i.allocation == nil
        }
        return i
    }

    /// What is still needed before Save, shown inline where it applies. Merchant, description and notes never are.
    var issues: [MovementIssue] {
        guard phase == .editing else { return [] }
        return MovementValidation.issues(movementInput)
    }

    /// What a bill or subscription still needs, shown with it.
    var obligationIssues: [ObligationIssue] {
        guard phase == .editing, obligation != .none else { return [] }
        return ObligationRules.issues(obligation, draft: obligationDraft, options: obligationOptions, now: .now, calendar: calendar)
    }

    /// International transfers and investment trades continue in their own forms (both currencies; shares and price).
    var needsHandOff: Bool { activity == .international || activity == .investmentTrade }

    var impact: [ImpactLine] {
        // A transfer says nothing about its effect until it knows where the money went.
        if draft.type == .transfer && destination == nil { return [] }
        return MovementImpact.preview(activity: activity, amountMinorUnits: entry.minorUnits, allocation: allocation, debt: selectedDebt,
                               destinationName: destinationTitle(destination))
    }

    /// Chooses where a transfer's money went. A loan or debt in another currency moves the entry to that currency,
    /// says so, and clears the amount so it is typed in that currency: an amount is never converted or reinterpreted.
    func chooseDestination(_ d: MovementDestination?) {
        guard phase == .editing, draft.type == .transfer else { return }
        if let id = d?.paymentMethodId, id == draft.paymentMethodId { return }
        destination = d
        chosenPurpose = nil
        draft.transferDestinationPaymentMethodId = d?.paymentMethodId
        debtId = nil
        linkedExpenseId = nil
        loanPaymentKind = .regular
        allocationText = AllocationText()
        addsBreakdownLater = true
        switch d {
        case .loan:
            if let loan = selectedLoan { useCurrency(loan.currencyCode, reason: loan.name) }
        case .borrowedFrom(let id):
            debtId = id
            if let debt = selectedDebt { useCurrency(debt.currencyCode, reason: "Money borrowed from \(debt.counterparty)") }
        default:
            restoreCurrency()
        }
    }

    /// The person's purpose. Choosing the ordinary one clears it.
    func choosePurpose(_ p: TransactionPurpose?) {
        guard phase == .editing else { return }
        let ordinary: Set<TransactionPurpose> = [.expense, .income, .unclassified]
        chosenPurpose = p.flatMap { ordinary.contains($0) ? nil : $0 }
        // Money between people and loans are saved their own way, never as a bill.
        if let chosenPurpose, chosenPurpose.needsPersonalDebt || chosenPurpose.needsLoan { obligation = .none }
        debtId = nil
        linkedExpenseId = nil
        if case .borrowedFrom(let id) = destination { debtId = id }
        if draft.type != .transfer, chosenPurpose != nil, MovementPurposes.isPersonal(chosenPurpose!) || chosenPurpose == .dividend || chosenPurpose == .investmentIncome || chosenPurpose == .investmentFee {
            // A category describes ordinary spending; a personal or investment purpose doesn't use one.
            if !userChoseCategory { draft.categoryId = nil; provenance.categorySuggested = false }
        }
        restoreCurrency()
    }

    func setPersonName(_ text: String) { if phase == .editing { personName = text } }

    /// An existing debt for this person. A debt in another currency moves the entry to it, said plainly.
    func selectDebt(_ id: UUID?) {
        guard phase == .editing else { return }
        debtId = id
        if let debt = selectedDebt {
            personName = debt.counterparty
            useCurrency(debt.currencyCode, reason: "That record")
        } else {
            restoreCurrency()
        }
    }

    func selectLinkedExpense(_ id: UUID?) { if phase == .editing { linkedExpenseId = id } }
    func setLoanPaymentKind(_ kind: LoanPaymentKind) { if phase == .editing { loanPaymentKind = kind } }
    func setBreakdownLater(_ later: Bool) { if phase == .editing { addsBreakdownLater = later } }

    /// Fills the loan's usual payment, only when the person asks.
    func useLoanPayment() {
        guard phase == .editing, let amount = selectedLoan?.paymentMinorUnits, amount > 0 else { return }
        entry = AmountEntry(minorUnits: amount, currencyCode: draft.currencyCode)
        draft.amountText = entry.text
    }

    /// A transfer copied from a record (repeat, Add Another) keeps its destination account.
    private func syncDestinationFromDraft() {
        guard draft.type == .transfer, destination == nil, let id = draft.transferDestinationPaymentMethodId,
              let type = methodType(id) else { return }
        switch type {
        case .creditCard: destination = .card(id)
        case .investment: destination = .investmentAccount(id)
        default: destination = .account(id)
        }
    }

    private func resetMovement() {
        destination = nil
        chosenPurpose = nil
        personName = ""
        debtId = nil
        linkedExpenseId = nil
        loanPaymentKind = .regular
        allocationText = AllocationText()
        addsBreakdownLater = true
        // Only a currency Quick Add switched to for a loan or debt is put back; a repeated or finished record keeps its own.
        restoreCurrency()
        currencyNotice = nil
    }

    /// Moves the entry to a loan's or debt's currency. The amount is cleared, never converted, and the change is said.
    private func useCurrency(_ code: String, reason: String) {
        guard code != draft.currencyCode else { return }
        if currencyBeforeSelection == nil { currencyBeforeSelection = draft.currencyCode }
        let hadAmount = !entry.isEmpty
        setEntryCurrency(code)
        currencyNotice = code == currencyBeforeSelection
            ? nil
            : "\(reason) is in \(code), so this is recorded in \(code)." + (hadAmount ? " Enter the amount in \(code)." : "")
        if code == currencyBeforeSelection { currencyBeforeSelection = nil }
    }

    /// Puts back the currency the entry had before a selection moved it, clearing the amount typed in the other one.
    private func restoreCurrency() {
        guard let code = currencyBeforeSelection else { return }
        currencyBeforeSelection = nil
        let hadAmount = !entry.isEmpty
        if code != draft.currencyCode { setEntryCurrency(code) }
        currencyNotice = hadAmount ? "Back to \(code). Enter the amount again." : nil
    }

    private func setEntryCurrency(_ code: String) {
        entry = AmountEntry(currencyCode: code)
        draft.currencyCode = code
        draft.amountText = ""
    }

    /// The plan for an entry that is more than an ordinary expense, income or transfer between the person's own
    /// accounts. nil keeps the ordinary save, so ordinary entries are saved exactly as before.
    func movementPlan(from toSave: TransactionDraft) -> MovementPlan? {
        let purpose = effectivePurpose
        switch activity {
        case .expense, .income:
            return nil
        case .internalTransfer:
            guard let p = purpose, p != .internalTransfer else { return nil }
            return .entry(toSave, purpose: classification(p), fallbackTitle: nil)
        case .cardRepayment, .investmentContribution, .investmentWithdrawal:
            guard let p = purpose else { return nil }
            return .entry(toSave, purpose: classification(p), fallbackTitle: nil)
        case .loanPayment:
            guard let loan = selectedLoan, let amount = entry.minorUnits else { return nil }
            var d = LoanPaymentDraft(loanId: loan.id, amountMinorUnits: amount, date: toSave.date, paymentMethodId: toSave.paymentMethodId,
                                     kind: loanPaymentKind, allocation: allocation)
            d.advancesSchedule = loanPaymentKind == .regular
            d.allowsSameDayDuplicate = allowsSameDayDuplicate
            d.title = draft.title
            d.notes = draft.notes
            return .loanPayment(d)
        case .international, .investmentTrade:
            return nil
        case .personal(let p):
            let out = moneyOutDraft(toSave, purpose: p)
            switch p {
            case .moneyLent, .moneyBorrowed:
                if let debt = selectedDebt { return .debtEntry(out, debtId: debt.id, kind: .increase, fallbackTitle: personalTitle(p)) }
                let debt = PersonalDebtRecord(direction: p == .moneyLent ? .lent : .borrowed, counterparty: personName,
                                              originalMinorUnits: entry.minorUnits ?? 0, currencyCode: draft.currencyCode, date: toSave.date,
                                              createdAt: toSave.date)
                return .newDebt(out, debt, fallbackTitle: personalTitle(p))
            case .loanRepaymentReceived, .borrowedMoneyRepaid:
                guard let debt = selectedDebt else { return nil }
                return .debtEntry(out, debtId: debt.id, kind: .repayment, fallbackTitle: personalTitle(p))
            default:
                return .entry(out, purpose: classification(p), fallbackTitle: personalTitle(p))
            }
        case .purposed(let p):
            return .entry(moneyOutDraft(toSave, purpose: p), purpose: classification(p), fallbackTitle: p.title)
        }
    }

    /// A transfer to a person or someone else's account leaves the person's accounts: it is recorded as money out
    /// (an expense the purpose keeps out of spending when it should), never as a transfer between their own accounts.
    private func moneyOutDraft(_ d: TransactionDraft, purpose: TransactionPurpose) -> TransactionDraft {
        guard d.type == .transfer else { return d }
        var out = d
        out.type = CashDirection.ofPurpose(purpose) == .moneyIn ? .income : .expense
        out.transferDestinationPaymentMethodId = nil
        out.categoryId = nil
        if [TransactionPurpose.giftGiven, .familySupport, .splitSettlement, .externalPayment, .reimbursableExpense, .moneyLent,
            .borrowedMoneyRepaid].contains(purpose), out.title == "Transfer" || out.title == purpose.title {
            out.title = ""
        }
        return out
    }

    private func personalTitle(_ p: TransactionPurpose) -> String {
        let name = (selectedDebt?.counterparty ?? personName).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return p.title }
        switch p {
        case .moneyLent: return "Lent to \(name)"
        case .moneyBorrowed: return "Borrowed from \(name)"
        case .loanRepaymentReceived: return "Repayment from \(name)"
        case .borrowedMoneyRepaid: return "Repayment to \(name)"
        case .giftGiven: return "Gift to \(name)"
        case .giftReceived: return "Gift from \(name)"
        case .reimbursement: return "Reimbursement from \(name)"
        default: return "\(p.title): \(name)"
        }
    }

    private func classification(_ p: TransactionPurpose) -> TransactionClassificationRecord {
        let name = personName.trimmingCharacters(in: .whitespacesAndNewlines)
        // The id is replaced by the saved transaction's id in the same save.
        return TransactionClassificationRecord(transactionId: UUID(), purpose: p, counterparty: name.isEmpty ? nil : name,
                                               linkedTransactionId: p == .reimbursement ? linkedExpenseId : nil, confirmedAt: .now)
    }
}

// MARK: - What an expense is for, bills and subscriptions (2.2)

/// A subscription type to choose from (decoupled from SwiftData).
struct SubscriptionTypeOption: Identifiable, Equatable, Hashable, Sendable {
    var id: UUID
    var name: String
    var symbol: String

    @MainActor
    static func all(context: ModelContext) throws -> [SubscriptionTypeOption] {
        try context.fetch(FetchDescriptor<SubscriptionType>(sortBy: [SortDescriptor(\.displayOrder)]))
            .map { SubscriptionTypeOption(id: $0.id, name: $0.name, symbol: $0.symbol) }
    }
}

extension QuickCaptureModel {
    /// The choices are offered for an expense, and stay in view after one of them turned it into a transfer.
    var showsExpenseKinds: Bool { (draft.type == .expense && !draft.isRefund) || kindChosen }

    var availableKinds: [ExpenseKind] {
        ExpenseKind.allCases.filter { k in
            switch k {
            case .regular, .cardPayment: true
            case .bill, .subscription: obligations != nil
            case .loanPayment, .moneyLent: allowsAdvanced
            }
        }
    }

    /// The choice in force, or nil when the entry has another purpose (chosen under "What was it for?").
    var expenseKind: ExpenseKind? {
        switch obligation {
        case .create(let s): return s.kind == .bill ? .bill : .subscription
        case .payExisting(let id):
            return obligationOptions.first { $0.id == id }?.kind == .subscription ? .subscription : .bill
        case .none: break
        }
        if draft.type == .transfer { return kindChosen ? (choosingLoan ? .loanPayment : .cardPayment) : nil }
        if chosenPurpose == .moneyLent { return .moneyLent }
        return chosenPurpose == nil ? .regular : nil
    }

    var selectedObligation: ObligationOption? {
        guard case .payExisting(let id) = obligation else { return nil }
        return obligationOptions.first { $0.id == id }
    }

    /// The saved bills or subscriptions to offer for this entry, best match first.
    func obligationChoices(_ kind: ObligationKind) -> [ObligationOption] {
        ObligationAdvisor.ranked(obligationOptions, kind: kind, merchant: draft.merchant, currencyCode: draft.currencyCode)
    }

    func chooseKind(_ kind: ExpenseKind) {
        guard phase == .editing, kind != expenseKind else { return }
        let text = TypedText(merchant: draft.merchant, title: draft.title, notes: draft.notes)
        // What was typed for a bill is still there after looking at another choice.
        if obligation.setup != nil { obligationForExpense = obligation }
        if kind != .subscription, categoryFromKind {
            draft.categoryId = nil
            userChoseCategory = false
        }
        categoryFromKind = false
        switch kind {
        case .regular, .bill, .subscription, .moneyLent:
            let kept = obligationForExpense
            setType(.expense)
            obligationForExpense = kept
            obligation = .none
            choosePurpose(kind == .moneyLent ? .moneyLent : nil)
            if kind == .bill { startObligation(.bill) }
            if kind == .subscription { startObligation(.subscription) }
            if kind == .regular, !userChoseCategory { applyMerchantCategory() }
        case .loanPayment, .cardPayment:
            setType(.transfer)
            obligationForExpense = .none
            kindChosen = true
            choosingLoan = kind == .loanPayment
            chooseDestination(nil)
            // Text typed for the expense describes the same payment.
            if draft.title.isEmpty { draft.title = text.title }
            if draft.notes.isEmpty { draft.notes = text.notes }
            // With a single loan or card there is nothing to choose.
            if kind == .loanPayment {
                let same = loans.filter { $0.currencyCode == draft.currencyCode }
                if same.count == 1, loans.count == 1 { chooseDestination(.loan(same[0].id)) }
            } else {
                let cards = activeMethods.filter { $0.type == .creditCard }
                if cards.count == 1 {
                    if draft.paymentMethodId == cards[0].id { draft.paymentMethodId = nil; provenance.paymentMethodSuggested = false }
                    chooseDestination(.card(cards[0].id))
                }
            }
        }
    }

    private func startObligation(_ kind: ObligationKind) {
        guard obligations != nil else { return }
        var setup = obligationForExpense.setup ?? ObligationSetup(kind: kind)
        setup.kind = kind
        if kind == .subscription, setup.rule == .once { setup.rule = .monthly }
        obligation = .create(setup)
        obligationForExpense = .none
        fitCategory(to: kind)
        suggestSubscriptionType()
    }

    /// A subscription is a bill in the Subscriptions category, so choosing one fills it in. A bill leaves it, because
    /// there it would become a subscription.
    private func fitCategory(to kind: ObligationKind) {
        let subscriptions = categories.filter { SubscriptionMath.isSubscriptionCategory(name: $0.name, symbol: $0.symbol, kind: $0.kind) }.map(\.id)
        let isSubscription = draft.categoryId.map(subscriptions.contains) == true
        if kind == .subscription, !isSubscription, let id = subscriptions.first {
            draft.categoryId = id
            userChoseCategory = true
            categoryFromKind = true
            provenance.categorySuggested = false
        } else if kind == .bill, isSubscription {
            draft.categoryId = nil
            userChoseCategory = false
            provenance.categorySuggested = false
        }
    }

    private func suggestSubscriptionType() {
        guard case .create(var s) = obligation, s.kind == .subscription, s.typeId == nil,
              let name = SubscriptionMath.suggestedTypeName(for: s.resolvedName(for: draft)),
              let type = subscriptionTypes.first(where: { $0.name == name }) else { return }
        s.typeId = type.id
        obligation = .create(s)
    }

    /// Changes the bill or subscription being set up.
    func updateSetup(_ change: (inout ObligationSetup) -> Void) {
        guard phase == .editing, case .create(var s) = obligation else { return }
        change(&s)
        obligation = .create(s)
    }

    /// Back to setting up a new one.
    func createObligation(_ kind: ObligationKind) {
        guard phase == .editing, draft.type == .expense else { return }
        clearFilledValues()
        obligation = .none
        startObligation(kind)
    }

    /// The entry becomes a payment of a saved bill or subscription. Blank fields are filled from it; what was typed or
    /// chosen stays. Another currency is never converted: the amount is asked for again.
    func payObligation(_ id: UUID) {
        guard phase == .editing, obligations != nil, let o = obligationOptions.first(where: { $0.id == id }) else { return }
        if draft.type != .expense { setType(.expense) }
        choosePurpose(nil)
        clearFilledValues()
        filledFrom = o
        obligation = .payExisting(id)
        useCurrency(o.currencyCode, reason: o.title)
        if entry.isEmpty, let expected = o.expectedAmountMinorUnits {
            entry = AmountEntry(minorUnits: expected, currencyCode: o.currencyCode)
            draft.amountText = entry.text
        }
        if draft.merchant.isEmpty { draft.merchant = o.title }
        if !userChoseCategory, let c = o.categoryId, categoryKinds[c] == .expense {
            draft.categoryId = c
            provenance.categorySuggested = false
        }
        if !userChoseMethod, let m = o.paymentMethodId, activeMethods.contains(where: { $0.id == m }) {
            draft.paymentMethodId = m
            provenance.paymentMethodSuggested = false
        }
    }

    /// Takes back what the bill chosen before filled in, unless it was changed since.
    private func clearFilledValues() {
        guard let o = filledFrom else { return }
        filledFrom = nil
        if o.currencyCode == entry.currencyCode, let expected = o.expectedAmountMinorUnits, entry.minorUnits == expected {
            entry = AmountEntry(currencyCode: entry.currencyCode)
            draft.amountText = entry.text
        }
        if draft.merchant == o.title { draft.merchant = "" }
        if !userChoseCategory, draft.categoryId == o.categoryId { draft.categoryId = nil }
        if !userChoseMethod, draft.paymentMethodId == o.paymentMethodId { draft.paymentMethodId = nil }
    }

    /// The entry a bill is saved from: with its real name, never one made up from the category.
    private var obligationDraft: TransactionDraft {
        var d = draft
        d.amountText = entry.text
        return d
    }

    /// Something the merchant's name suggests, offered and never applied by itself.
    var obligationSuggestion: ObligationSuggestion? {
        guard phase == .editing, obligations != nil, draft.type == .expense, !draft.isRefund, obligation == .none, chosenPurpose == nil,
              let s = ObligationAdvisor.suggestion(merchant: draft.merchant, options: obligationOptions, currencyCode: draft.currencyCode),
              s != dismissedSuggestion else { return nil }
        return s
    }

    func acceptSuggestion() {
        switch obligationSuggestion {
        case .payExisting(let o)?: payObligation(o.id)
        case .setUp(let kind)?: chooseKind(kind == .bill ? .bill : .subscription)
        case nil: break
        }
    }

    func dismissSuggestion() { dismissedSuggestion = obligationSuggestion }

    /// A bill whose amount changes can be scheduled without one.
    var needsNoAmount: Bool { obligation.recordsNoPayment && obligation.setup?.amountVaries == true }

    /// What saving a bill or subscription does, in one or two sentences.
    var obligationEffect: String? {
        guard obligationIssues.isEmpty else { return nil }
        return ObligationText.effect(of: obligation, draft: obligationDraft, options: obligationOptions, now: .now, calendar: calendar)
    }

    /// The person answered the duplicate question with "record it anyway".
    func saveAllowing(_ d: ObligationDuplicate, now: Date = .now) {
        pendingDuplicate = nil
        answers.allow(d.check, draft: obligationDraft, choice: obligation)
        save(now: now)
    }

    /// The bill or subscription with this name exists: this entry becomes its payment.
    func payInstead(_ d: ObligationDuplicate) {
        guard case .nameAlreadyUsed(let id, _, _) = d else { return }
        pendingDuplicate = nil
        payObligation(id)
    }

    private func saveObligation(_ toSave: TransactionDraft, with obligations: any ObligationSaving, now: Date) throws {
        let c = TransactionComposition(entryId: entryId, draft: toSave, carried: carriedPurpose, obligation: obligation,
                                       inboxDraftId: resumingDraft?.id)
        let receipt = try obligations.record(c, allowing: answers.allowed(draft: obligationDraft, choice: obligation), categoryKinds: categoryKinds, now: now)
        if let id = resumingDraft?.id { drafts?.noteFinished(draftId: id, at: now) }
        lastReceipt = nil
        confirmedDraft = nil
        finishedThroughMovement = nil
        lastObligation = receipt
        finishedWithObligation = resumingDraft.map { ($0, keptPurpose) }
        lastSaved = toSave
        savedCount += 1
        if let record = receipt.transaction {
            suggestions?.recordSaved(record)
            phase = .saved(record)
        } else {
            phase = .scheduled(title: receipt.billTitle, kind: receipt.kind)
        }
    }

    /// The entry's purpose and its bill, as an inbox draft keeps them.
    private var keptPurpose: CarriedPurpose? {
        guard obligation != .none else { return carriedPurpose }
        var kept = carriedPurpose ?? CarriedPurpose(purpose: .expense)
        kept.obligation = obligation
        return kept
    }

    private func undoObligation(_ receipt: ObligationReceipt, with obligations: any ObligationSaving) throws {
        try obligations.undo(receipt, restoringDraft: finishedWithObligation?.0, carrying: finishedWithObligation?.1)
        if let id = finishedWithObligation?.0.id { drafts?.forgetFinished(draftId: id) }
        finishedWithObligation = nil
        lastObligation = nil
        answers = ObligationAnswers()
        refreshObligationOptions()
    }

    /// The bills as they are after a save or an undo: due dates have moved and a finished one is gone.
    private func refreshObligationOptions() {
        if let current = try? obligations?.options() { obligationOptions = current }
    }

    private func undoSchedule() {
        guard let receipt = lastObligation, let obligations, let last = lastSaved else { return }
        do {
            try undoObligation(receipt, with: obligations)
            undoCount += 1
            draft = last
            draft.newId = nil
            entryId = UUID()
            phase = .editing
        } catch {
            errorMessage = (error as? LocalizedError)?.errorDescription ?? "It couldn't be removed."
        }
    }

    private func startNewEntry() {
        entryId = UUID()
        obligation = .none
        obligationForExpense = .none
        kindChosen = false
        categoryFromKind = false
        lastObligation = nil
        finishedWithObligation = nil
        answers = ObligationAnswers()
        filledFrom = nil
        refreshObligationOptions()
        dismissedSuggestion = nil
    }
}
