import SwiftUI
import SwiftData

// Momentum Phase 9: the review of one payment found in what was said. The same sections, checks and actions as
// a screenshot review (Phase 8): recording stays refused while the payment hadn't gone through, a high-impact
// field is unsettled, or a possible match hasn't been compared. Each action is one user decision on this payment.

struct VoiceCandidateView: View {
    @Binding var session: VoiceSession
    let itemId: Int
    let lookup: (any CaptureLookup)?
    let onOpen: (Int) -> Void
    let onList: () -> Void
    let onRecordAnother: () -> Void
    let onDone: () -> Void

    var body: some View {
        Group {
            if let item = session.items.first(where: { $0.id == itemId }) {
                if item.state == .open {
                    VoiceCandidateForm(session: $session, item: item, lookup: lookup)
                        .id(item.id)
                } else {
                    outcome(item)
                }
            } else {
                ContentUnavailableView("Nothing to Review", systemImage: "checkmark.circle",
                                       description: Text("This payment was already handled."))
            }
        }
        .brandScreen()
        .navigationTitle(session.items.count > 1 ? "Payment \(itemId) of \(session.items.count)" : "Review Payment")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func outcome(_ item: VoiceReviewItem) -> some View {
        let next = session.openItems.first
        let left = session.openItems.count
        return VStack(spacing: 16) {
            Image(systemName: Self.symbol(item.state))
                .font(.system(size: 48))
                .foregroundStyle(Theme.brand)
                .accessibilityHidden(true)
            Text(item.state.title).font(.title2.weight(.semibold))
            Text(Self.message(item))
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            if let next {
                Button { onOpen(next.id) } label: {
                    Label(left == 1 ? "Review Next (1 left)" : "Review Next (\(left) left)", systemImage: "arrow.forward.circle.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .tint(Theme.brand)
            }
            if session.items.count > 1 {
                Button { onList() } label: { Text("Back to List").frame(maxWidth: .infinity) }
                    .buttonStyle(.quiet)
            }
            Button { onRecordAnother() } label: { Label("Record Another", systemImage: "mic.badge.plus").frame(maxWidth: .infinity) }
                .buttonStyle(.quiet)
            if next == nil {
                Button("Done") { onDone() }
            }
        }
        .padding(24)
        .frame(maxWidth: 480)
        .accessibilityElement(children: .contain)
        // The form is gone: VoiceOver moves to what became of it.
        .onAppear { AccessibilityNotification.ScreenChanged().post() }
    }

    static func symbol(_ state: VoiceReviewItem.State) -> String {
        switch state {
        case .open: "circle"
        case .recorded: "checkmark.circle.fill"
        case .savedToInbox: "tray.and.arrow.down.fill"
        case .alreadyRecorded: "checkmark.circle"
        case .discarded: "xmark.circle"
        }
    }

    static func message(_ item: VoiceReviewItem) -> String {
        switch item.state {
        case .open: ""
        case .recorded: "\(item.review.recordingDraft.resolvedTitle.isEmpty ? "The payment" : item.review.recordingDraft.resolvedTitle) was saved as a transaction."
        case .savedToInbox: "Saved as an unfinished entry in the Financial Inbox. It isn't counted until you finish it."
        case .alreadyRecorded: "Nothing was saved again."
        case .discarded: "Nothing was saved from it."
        }
    }
}

struct VoiceCandidateForm: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]

    @Binding var session: VoiceSession
    let item: VoiceReviewItem
    let lookup: (any CaptureLookup)?
    @State private var review: CaptureReview
    @State private var errorMessage: String?
    @State private var isSaving = false
    @State private var editorRoute: TransactionEditorRoute?
    @State private var editorOpenedAt: Date?
    @State private var confirmDiscard = false

    init(session: Binding<VoiceSession>, item: VoiceReviewItem, lookup: (any CaptureLookup)?) {
        _session = session
        self.item = item
        self.lookup = lookup
        _review = State(initialValue: item.review)
    }

    /// The values the duplicate check depends on. When one changes, matches are looked for again.
    private struct MatchKey: Hashable {
        var amount: Int64?
        var currency: String
        var day: Date?
        var event: CaptureEventKind?
        var account: UUID?
    }

    private var matchKey: MatchKey {
        MatchKey(amount: review.draft.amountMinorUnits, currency: review.draft.currencyCode,
                 day: review.isSettled(.date) ? app.finance.calendar.startOfDay(for: review.draft.date) : nil,
                 event: review.event, account: review.knownAccountId)
    }

    var body: some View {
        BrandForm {
            spokenSection
            CaptureStatusSection(review: $review, choices: CapturePaymentStatus.allCases)
            CaptureAmountSection(review: $review)
            CaptureCurrencySection(review: $review,
                                   footer: "Changing the currency reads the spoken number again with that currency's decimals. Nothing is converted.")
            CaptureTypeSection(review: $review, choices: [.expense, .familySupport, .income, .refund, .internalTransfer, .cardRepayment])
            CaptureDateSection(review: $review, calendar: app.finance.calendar)
            CaptureNameSection(review: $review, spokenText: session.transcript)
            if review.recordingDraft.type.categoryKind != nil { CaptureCategorySection(review: $review, categories: categories) }
            CapturePaymentSection(review: $review, methods: methods,
                                  footer: "Matched only to the names of your active payment methods. A payment method is never created or changed.")
            Section {
                TextField("Notes", text: $review.draft.notes, axis: .vertical).lineLimit(1...4)
            } header: {
                Text("Notes")
            } footer: {
                Text(session.isFromDetails ? "Add anything you want to remember." : "What you said isn't added to notes or kept anywhere.")
            }
            if !review.duplicates.isEmpty { duplicatesSection }
            actionsSection
        }
        .onChange(of: review) { _, newValue in sync(newValue) }
        .onChange(of: matchKey) { _, _ in refreshMatches() }
        .onChange(of: review.event) { _, _ in clearMismatchedCategory() }
        .onAppear { refreshMatches() }
        .sheet(item: $editorRoute, onDismiss: editorClosed) { TransactionEditorView(route: $0) }
        .alert("Can't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .alert("Discard this payment?", isPresented: $confirmDiscard) {
            Button("Discard", role: .destructive) { session.discard(item.id) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Nothing has been saved from it.")
        }
    }

    // MARK: What was said

    private var spokenSection: some View {
        Section {
            Text(session.isFromDetails ? item.candidate.spokenText : "“\(item.candidate.spokenText)”")
            if item.candidate.segmentationUnclear {
                Label("It isn't clear where this payment starts and ends in the sentence. Check the amount and name.",
                      systemImage: "exclamationmark.triangle")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
            if let hint = item.candidate.recurring {
                Label(hint == .subscription ? "Sounds like a subscription." : "Sounds like a bill.", systemImage: "repeat")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
                    .accessibilityHint("Record this payment, then open it in Transactions to convert it or link it.")
            }
        } header: {
            Text(session.isFromDetails ? "From Your Shortcut" : "From What You Said")
        } footer: {
            Text(spokenFooter)
        }
    }

    private var spokenFooter: String {
        let rules = session.isFromDetails ? "The values your shortcut gave. Anything marked for confirmation needs your decision."
            : "Understood on this iPhone by fixed rules. Anything marked for confirmation needs your decision."
        guard let hint = item.candidate.recurring else { return rules }
        let kind = hint == .subscription ? "subscription" : "bill"
        return rules + " To track the \(kind) too, record this payment, then open it in Transactions and choose Convert or Link."
    }

    // MARK: Possible duplicates

    private var duplicatesSection: some View {
        Section {
            ForEach(review.duplicates.summaries, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            }
            ForEach(review.duplicates.transactionMatches) { match in matchRow(match) }
            if review.duplicates.needsDecision {
                if review.duplicatesReviewed {
                    Label("You said this is a different payment.", systemImage: "checkmark.circle")
                        .foregroundStyle(Theme.textSecondary)
                } else {
                    Button("It's a Different Payment") { review.markDifferentPayment() }
                    if review.duplicates.transactionMatches.isEmpty {
                        Button("It's Already Recorded") { session.markAlreadyRecorded(item.id) }
                    }
                }
            }
        } header: {
            Text("Possible Match")
        } footer: {
            Text("Nothing is merged, changed or deleted. A repeat payment, like two coffees on the same day, is fine: say it's a different payment.")
        }
    }

    private func matchRow(_ match: FinancialInboxMatch) -> some View {
        let record = (try? app.transactions.fetch(id: match.transactionId))?.record
        return VStack(alignment: .leading, spacing: 6) {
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
            Button("Same Payment") { session.markAlreadyRecorded(item.id) }
                .buttonStyle(.quiet)
        }
        .padding(.vertical, 4)
    }

    // MARK: Actions

    private var actionsSection: some View {
        Section {
            ForEach(Array(review.blockers.enumerated()), id: \.offset) { _, blocker in
                Label(blocker.message, systemImage: "exclamationmark.circle")
                    .font(.footnote)
                    .foregroundStyle(Theme.warning)
            }
            Button { record() } label: {
                Label(review.recordActionTitle, systemImage: "checkmark.circle.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            .disabled(!review.canRecord || isSaving)
            .listRowBackground(Color.clear)

            Button { saveToInbox() } label: {
                Label("Save to Inbox", systemImage: "tray.and.arrow.down")
            }
            .disabled(review.inboxBlocker != nil || isSaving)
            if let blocker = review.inboxBlocker {
                Text(blocker.message).font(.caption).foregroundStyle(Theme.textSecondary)
            }

            Button { openEditor() } label: { Label("Open Full Editor", systemImage: "square.and.pencil") }
                .disabled(!review.editorBlockers.isEmpty || isSaving)

            Button(role: .destructive) { confirmDiscard = true } label: { Label("Discard This Payment", systemImage: "trash") }
                .disabled(isSaving)
        } footer: {
            Text("Recording uses the same checks as entering a transaction by hand. Unfinished entries aren't counted in totals, budgets or streaks.")
        }
    }

    private func sync(_ newValue: CaptureReview) {
        var updated = item
        updated.review = newValue
        session.update(updated)
    }

    private func record() {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        sync(review)
        do {
            let kinds = try app.referenceData.categoryKinds()
            _ = try VoiceActions.record(item.id, in: &session, transactions: app.transactions, receipts: app.receipts, categoryKinds: kinds)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func saveToInbox() {
        guard !isSaving else { return }
        isSaving = true
        defer { isSaving = false }
        sync(review)
        do {
            _ = try VoiceActions.saveToInbox(item.id, in: &session, drafts: app.inboxDrafts)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func openEditor() {
        sync(review)
        editorOpenedAt = .now
        editorRoute = .draft(review.recordingDraft)
    }

    /// The full editor saves on its own. If it saved a voice transaction while open, this payment is done;
    /// otherwise matches are checked again in case something changed.
    private func editorClosed() {
        defer { editorOpenedAt = nil }
        guard let opened = editorOpenedAt else { return }
        var descriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.createdAt >= opened },
                                                           sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 5
        let saved = (try? app.persistence.context.fetch(descriptor))?.first { $0.source == review.recordingDraft.source }
        if let saved {
            session.markRecorded(item.id, transactionId: saved.id)
        } else {
            refreshMatches()
        }
    }

    private func refreshMatches() {
        guard let lookup else { return }
        let fresh = VoiceActions.duplicates(for: review, lookup: lookup, calendar: app.finance.calendar)
        guard fresh != review.duplicates else { return }
        review.duplicates = fresh
        // New possible matches need a new decision.
        if fresh.needsDecision { review.duplicatesReviewed = false }
    }

    private func clearMismatchedCategory() {
        guard let id = review.draft.categoryId else { return }
        let kind = review.recordingDraft.type.categoryKind
        if categories.first(where: { $0.id == id })?.kind != kind { review.draft.categoryId = nil }
    }
}
