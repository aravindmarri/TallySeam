import SwiftUI
import SwiftData

// Momentum Phase 10: the review of one payment a Shortcuts automation captured. Every value is a suggestion until the
// user settles it. "Confirm and Record" asks once whether the payment went through and shows the amount, currency,
// type and day being recorded; only then is anything recorded. The full editor opens only after the same question.

/// Opens a captured payment's review from the inbox or a list.
struct TallyTapReviewRequest: Identifiable, Hashable {
    let draftId: UUID
    var id: UUID { draftId }
}

struct TallyTapReviewView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    let draftId: UUID
    /// Shown on the finished screen when more captures are waiting in the same list.
    let onNext: (() -> Void)?
    /// False when pushed in a list, where the back button closes it.
    let showsClose: Bool
    @State private var tap: TallyTapReview?
    @State private var lookup: StoreCaptureLookup?
    @State private var missing = false

    init(draftId: UUID, onNext: (() -> Void)? = nil, showsClose: Bool = true) {
        self.draftId = draftId
        self.onNext = onNext
        self.showsClose = showsClose
    }

    var body: some View {
        Group {
            if let binding = Binding($tap) {
                TallyTapReviewForm(tap: binding, lookup: lookup, onNext: onNext, onDone: { dismiss() })
            } else if missing {
                ContentUnavailableView("Nothing to Review", systemImage: "checkmark.circle",
                                       description: Text("This payment capture was already recorded or discarded."))
            } else {
                ProgressView()
            }
        }
        .brandScreen()
        .navigationTitle("Review Payment")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsClose { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
        .task(id: draftId) { load() }
    }

    private func load() {
        guard tap == nil else { return }
        guard let draft = try? app.inboxDrafts.draft(id: draftId), draft.source.needsPaymentConfirmation else {
            missing = true
            return
        }
        let lookup = StoreCaptureLookup(context: app.persistence.context, suggester: app.categorySuggester)
        let calendar = app.finance.calendar
        var review = TallyTapReview.make(draft: draft, context: app.paymentCaptures.context(for: draftId),
                                         methods: (try? lookup.paymentMethods()) ?? [], categories: lookup.categoryOptions(),
                                         suggestion: { lookup.categorySuggestion(merchant: $0, kind: $1) }, now: .now, calendar: calendar)
        review.review.duplicates = TallyTapActions.duplicates(for: review, lookup: lookup, calendar: calendar)
        self.lookup = lookup
        tap = review
    }
}

struct TallyTapReviewForm: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]

    @Binding var tap: TallyTapReview
    let lookup: (any CaptureLookup)?
    let onNext: (() -> Void)?
    let onDone: () -> Void

    private enum Purpose: Identifiable { case record, editor; var id: Self { self } }
    @State private var confirming: Purpose?
    @State private var confirmDiscard = false
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var editorRoute: TransactionEditorRoute?
    @State private var editorOpenedAt: Date?
    @State private var rememberedCard = false

    init(tap: Binding<TallyTapReview>, lookup: (any CaptureLookup)?, onNext: (() -> Void)?, onDone: @escaping () -> Void) {
        _tap = tap
        self.lookup = lookup
        self.onNext = onNext
        self.onDone = onDone
    }

    /// The values the duplicate check depends on. When one changes, matches are looked for again.
    private struct MatchKey: Hashable {
        var amount: Int64?
        var currency: String
        var day: Date
        var event: CaptureEventKind?
        var account: UUID?
    }

    private var matchKey: MatchKey {
        MatchKey(amount: tap.review.draft.amountMinorUnits, currency: tap.review.draft.currencyCode,
                 day: app.finance.calendar.startOfDay(for: tap.review.draft.date), event: tap.review.event, account: tap.review.knownAccountId)
    }

    var body: some View {
        Group {
            if tap.outcome == .open { form } else { outcome }
        }
        .sheet(item: $editorRoute, onDismiss: editorClosed) { TransactionEditorView(route: $0) }
        .alert("Can't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    // MARK: Form

    private var form: some View {
        BrandForm {
            stateSection
            statusSection
            CaptureAmountSection(review: $tap.review)
            CaptureCurrencySection(review: $tap.review,
                                   footer: "Changing the currency reads the captured number again with that currency's decimals. Nothing is converted.")
            CaptureTypeSection(review: $tap.review, choices: [.expense, .refund])
            CaptureDateSection(review: $tap.review, calendar: app.finance.calendar)
            CaptureNameSection(review: $tap.review)
            if tap.review.recordingDraft.type.categoryKind != nil { CaptureCategorySection(review: $tap.review, categories: categories) }
            CapturePaymentSection(review: $tap.review, methods: methods,
                                  footer: "Suggested only from a card name you remembered, or one matching a payment method's name. A payment method is never created or changed.")
            if let label = tap.context?.cardLabel, let methodId = tap.review.draft.paymentMethodId { rememberSection(label: label, methodId: methodId) }
            Section {
                TextField("Notes", text: $tap.review.draft.notes, axis: .vertical).lineLimit(1...4)
            } header: {
                Text("Notes")
            } footer: {
                Text("Your own notes. TallySeam never reads them as a status.")
            }
            if !tap.review.extraction.notices.isEmpty { noticesSection }
            if !tap.review.duplicates.isEmpty { duplicatesSection }
            actionsSection
        }
        .onChange(of: matchKey) { _, _ in refreshMatches() }
        .onChange(of: tap.review.event) { _, _ in clearMismatchedCategory() }
        .alert(confirmTitle, isPresented: Binding(get: { confirming != nil }, set: { if !$0 { confirming = nil } }), presenting: confirming) { purpose in
            Button(purpose == .record ? "It Went Through: Record" : "It Went Through: Continue") { proceed(purpose) }
            Button("Not Yet", role: .cancel) {}
        } message: { _ in
            Text(confirmMessage)
        }
        .alert("Discard this draft?", isPresented: $confirmDiscard) {
            Button("Discard Draft", role: .destructive) { discard() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It was never recorded, so no total changes. This can't be undone.")
        }
    }

    private var stateSection: some View {
        let state = tap.state
        return Section {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(state.title).font(.headline)
                    Text(state.explanation).font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
            } icon: {
                Image(systemName: state.systemImage).foregroundStyle(state == .possibleMatch || state == .missingInformation ? Theme.warning : Theme.brand)
            }
            .accessibilityElement(children: .combine)
            LabeledContent("Captured", value: tap.capturedAt.formatted(date: .abbreviated, time: .shortened))
        } header: {
            Text("Tally Tap")
        } footer: {
            Text("From your Shortcuts payment automation. A draft isn't in any total, budget, ring or streak until you confirm it.")
        }
    }

    private var statusSection: some View {
        Section {
            Label("Status: \(tap.review.status.title)", systemImage: tap.review.status.systemImage)
                .foregroundStyle(tap.review.status.neverRecorded ? Theme.warning : Theme.textPrimary)
            Text(TallyTapReview.statusReason).font(.footnote).foregroundStyle(Theme.textSecondary)
            if tap.review.status != .unknown, let explanation = tap.review.status.explanation {
                Text(explanation).font(.footnote)
            }
            Menu {
                ForEach(TallyTapReview.statusChoices, id: \.self) { status in
                    Button { tap.review.setStatus(status) } label: { Label(status.title, systemImage: status.systemImage) }
                }
            } label: {
                // Its symbol goes at the largest text sizes, where the words need the whole row.
                Label("Change Status", systemImage: "slider.horizontal.3").labelStyle(.cardTitle)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } header: {
            Text("Did It Go Through?")
        } footer: {
            Text("A tip, a hold (fuel, hotels, rentals) or a currency conversion can change the final amount. Check your card if you're unsure.")
        }
    }

    private func rememberSection(label: String, methodId: UUID) -> some View {
        let settings = TallyTapSettings()
        let key = MerchantName.normalize(label)
        let already = settings.cardMappings.first { $0.key == key }?.paymentMethodId == methodId
        let name = methods.first { $0.id == methodId }?.name ?? "this payment method"
        return Section {
            if already || rememberedCard {
                Label("\u{201C}\(label)\u{201D} is set to \(name).", systemImage: "checkmark.circle").foregroundStyle(Theme.textSecondary)
            } else {
                Button { remember(label: label, methodId: methodId) } label: {
                    Label("Use \(name) for \u{201C}\(label)\u{201D} Next Time", systemImage: "link")
                }
            }
        } footer: {
            Text("Only the card's name is remembered, on this iPhone, never a number. Change it in Settings > Tally Tap.")
        }
    }

    private var noticesSection: some View {
        Section("Good to Know") {
            ForEach(tap.review.extraction.notices, id: \.self) { Text($0).font(.footnote).foregroundStyle(Theme.textSecondary) }
        }
    }

    // MARK: Possible match

    private var duplicatesSection: some View {
        Section {
            ForEach(tap.review.duplicates.summaries, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            }
            ForEach(tap.review.duplicates.transactionMatches) { match in matchRow(match) }
            if tap.review.duplicates.needsDecision {
                if tap.review.duplicatesReviewed {
                    Label("You said this is a different payment.", systemImage: "checkmark.circle").foregroundStyle(Theme.textSecondary)
                } else {
                    Button("It's a Different Payment") { tap.review.markDifferentPayment() }
                }
            }
        } header: {
            Text("Review Possible Match")
        } footer: {
            Text("Nothing is merged, changed or deleted. Two coffees on the same day are fine: say it's a different payment. An automation can also run twice for one payment.")
        }
    }

    private func matchRow(_ match: FinancialInboxMatch) -> some View {
        let record = (try? app.transactions.fetch(id: match.transactionId))?.record
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(record?.title ?? "A recorded transaction").font(.subheadline.weight(.semibold))
                Spacer()
                if let record {
                    Text(CurrencyMath.format(record.amountMinorUnits, currencyCode: record.currencyCode)).monospacedDigit()
                }
            }
            if let record {
                Text(record.transactionDate.formatted(date: .abbreviated, time: .omitted)).font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Text(match.strength.title).font(.caption.weight(.semibold)).foregroundStyle(Theme.brand)
            ForEach(match.reasons, id: \.self) { reason in
                Text("• \(reason)").font(.caption).foregroundStyle(Theme.textSecondary)
            }
            Button("Same Payment: Discard This Draft") { discardAsRecorded() }
                .buttonStyle(.quiet)
        }
        .padding(.vertical, 4)
    }

    // MARK: Actions

    /// The main button stands on its own: in one section with the rows, their card would have square corners beside it.
    @ViewBuilder
    private var actionsSection: some View {
        if !tap.confirmationBlockers.isEmpty {
            Section {
                ForEach(Array(tap.confirmationBlockers.enumerated()), id: \.offset) { _, blocker in
                    Label(blocker.message, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.warning)
                }
            }
        }
        Section {
            Button { confirming = .record } label: {
                Label("Confirm and Record", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(.tally(.primary))
            .disabled(!tap.canConfirm || isSaving)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            Button { keep() } label: { Label("Keep in Inbox", systemImage: "tray.and.arrow.down") }
                .disabled(tap.keepBlocker != nil || isSaving)
            if let reason = tap.keepBlocker {
                Text(reason).font(.caption).foregroundStyle(Theme.textSecondary)
            }

            Button { confirming = .editor } label: { Label("Open Full Editor", systemImage: "square.and.pencil") }
                .disabled(!tap.editorBlockers.isEmpty || isSaving)

            Button(role: .destructive) { confirmDiscard = true } label: { Label("Discard Draft", systemImage: "trash") }
                .disabled(isSaving)
        } footer: {
            Text("Recording uses the same checks as entering a transaction by hand. Kept drafts stay unconfirmed and you'll be asked again.")
        }
    }

    private var confirmTitle: String { "Did this payment go through?" }

    private var confirmMessage: String {
        let r = tap.review
        let amount = r.draft.amountMinorUnits.map { CurrencyMath.format($0, currencyCode: r.draft.currencyCode) } ?? "No amount"
        let name = r.draft.resolvedTitle.isEmpty ? "" : " at \(r.draft.resolvedTitle)"
        let kind = r.event == .refund ? "Refund" : "Purchase"
        let day = r.draft.date.formatted(date: .abbreviated, time: .omitted)
        return "\(kind) of \(amount) (\(r.draft.currencyCode))\(name), \(day). Confirm only if it went through and this is the final amount."
    }

    private func proceed(_ purpose: Purpose) {
        tap.confirmWentThrough()
        switch purpose {
        case .record: record()
        case .editor: openEditor()
        }
    }

    private func record() {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            let kinds = try app.referenceData.categoryKinds()
            try TallyTapActions.record(&tap, drafts: app.inboxDrafts, transactions: app.transactions, categoryKinds: kinds)
            app.paymentCaptures.forget(draftId: tap.draftId)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func keep() {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        do {
            try TallyTapActions.keep(&tap, drafts: app.inboxDrafts)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func discard() {
        do {
            try TallyTapActions.discard(&tap, drafts: app.inboxDrafts)
            app.paymentCaptures.forget(draftId: tap.draftId)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func discardAsRecorded() {
        do {
            try TallyTapActions.discardAsAlreadyRecorded(&tap, drafts: app.inboxDrafts)
            app.paymentCaptures.forget(draftId: tap.draftId)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func remember(label: String, methodId: UUID) {
        do {
            try TallyTapSettings().remember(label: label, paymentMethodId: methodId)
            rememberedCard = true
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openEditor() {
        editorOpenedAt = .now
        editorRoute = .draft(tap.review.recordingDraft)
    }

    /// The full editor saves on its own. If it saved a captured-payment transaction while open, this draft is finished
    /// and removed; otherwise matches are checked again in case something changed.
    private func editorClosed() {
        defer { editorOpenedAt = nil }
        guard let opened = editorOpenedAt else { return }
        var descriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.createdAt >= opened },
                                                           sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 5
        guard let saved = (try? app.persistence.context.fetch(descriptor))?.first(where: { $0.source == .shortcutsPayment }) else {
            refreshMatches()
            return
        }
        do {
            try TallyTapActions.finishedInEditor(&tap, transactionId: saved.id, drafts: app.inboxDrafts)
        } catch {
            errorMessage = error.localizedDescription
        }
        app.paymentCaptures.forget(draftId: tap.draftId)
    }

    private func refreshMatches() {
        guard let lookup else { return }
        let fresh = TallyTapActions.duplicates(for: tap, lookup: lookup, calendar: app.finance.calendar)
        guard fresh != tap.review.duplicates else { return }
        tap.review.duplicates = fresh
        if fresh.needsDecision { tap.review.duplicatesReviewed = false }
    }

    private func clearMismatchedCategory() {
        guard let id = tap.review.draft.categoryId else { return }
        let kind = tap.review.recordingDraft.type.categoryKind
        if categories.first(where: { $0.id == id })?.kind != kind { tap.review.draft.categoryId = nil }
    }

    // MARK: Outcome

    private var outcome: some View {
        VStack(spacing: 16) {
            Image(systemName: outcomeSymbol)
                .font(.system(size: 48))
                .foregroundStyle(Theme.brand)
                .accessibilityHidden(true)
            Text(outcomeTitle).font(.title2.weight(.semibold))
            Text(outcomeMessage)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            if let onNext {
                Button { onNext() } label: { Label("Review Next", systemImage: "arrow.forward.circle.fill") }
                    .buttonStyle(.tally(.primary))
            }
            Button("Done") { onDone() }
        }
        .resultScreen()
    }

    private var outcomeSymbol: String {
        switch tap.outcome {
        case .recorded: "checkmark.circle.fill"
        case .kept: "tray.and.arrow.down.fill"
        case .discarded: "xmark.circle"
        case .open: "circle"
        }
    }

    private var outcomeTitle: String {
        switch tap.outcome {
        case .recorded: "Payment Recorded"
        case .kept: "Kept in the Inbox"
        case .discarded: "Draft Discarded"
        case .open: ""
        }
    }

    private var outcomeMessage: String {
        switch tap.outcome {
        case .recorded: "Saved as a transaction after you confirmed it went through."
        case .kept: "It stays unconfirmed and isn't counted anywhere. You'll be asked whether it went through when you finish it."
        case .discarded: "Nothing was recorded from it."
        case .open: ""
        }
    }
}
