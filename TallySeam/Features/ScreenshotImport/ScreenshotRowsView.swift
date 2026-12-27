import SwiftUI
import SwiftData

/// Every transaction of a list screenshot on one screen. The user checks each row, opens the ones to correct or to add a
/// description, and records the chosen ones with one confirmed tap. Rows that may already be recorded, have no date or
/// aren't clearly a purchase start off.
struct ScreenshotRowsForm: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]

    let item: ScreenshotImportItem
    let onFinish: (ScreenshotReviewOutcome) -> Void
    let onReviewSingly: () -> Void
    @State private var batch: ScreenshotRowBatch
    @State private var editing: ScreenshotRowRoute?
    @State private var showPreview = false
    @State private var confirmRecord = false
    @State private var confirmDiscard = false
    @State private var missingDate = Date.now
    @State private var savedCount: Int
    @State private var message: String?
    @State private var errorMessage: String?

    init(item: ScreenshotImportItem, initial: ScreenshotRowBatch, onFinish: @escaping (ScreenshotReviewOutcome) -> Void,
         onReviewSingly: @escaping () -> Void) {
        self.item = item
        self.onFinish = onFinish
        self.onReviewSingly = onReviewSingly
        _batch = State(initialValue: initial)
        _savedCount = State(initialValue: item.review?.finishedRows.count ?? 0)
    }

    private var center: ScreenshotImportCenter { app.screenshots }

    var body: some View {
        let chosen = batch.chosen.count
        BrandForm {
            previewSection
            sharedSection
            if !batch.withoutDate.isEmpty { missingDateSection }
            rowsSection
            recordSection(chosen)
            otherActionsSection
        }
        .onChange(of: batch) { _, newValue in center.update(item.id, rowBatch: newValue) }
        .onDisappear { center.finishedEditing() }
        .fullScreenCover(isPresented: $showPreview) { ScreenshotZoomView(data: item.previewJPEG) }
        .sheet(item: $editing, onDismiss: refreshMatches) { route in
            NavigationStack {
                ScreenshotRowEditor(batch: $batch, id: route.id, categories: categories, methods: methods, calendar: app.finance.calendar)
            }
        }
        .alert(chosen == 1 ? "Record 1 transaction?" : "Record \(chosen) transactions?", isPresented: $confirmRecord) {
            Button("Record") { record() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This confirms that they went through, in \(batch.currency), with the dates, amounts and types shown. You can edit or delete each one later.")
        }
        .alert("Can't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
        .alert("Remove this screenshot?", isPresented: $confirmDiscard) {
            Button("Remove Screenshot", role: .destructive) {
                center.remove(item.id)
                onFinish(.removed)
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The image and the rows you haven't recorded are forgotten. Transactions already recorded stay.")
        }
    }

    // MARK: Sections

    private var previewSection: some View {
        Section {
            Button { showPreview = true } label: {
                HStack(spacing: 16) {
                    ScreenshotThumbnail(data: item.previewJPEG, size: 60)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(batch.entries.count == 1 ? "1 transaction found" : "\(batch.entries.count) transactions found").font(.headline)
                        Text("Tap to zoom and compare with the list below.").font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(Theme.brand)
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the screenshot full screen. Pinch to zoom.")
            if let message {
                Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.income)
            }
        } footer: {
            Text("Read on this iPhone. If a transaction is missing here, for example because it was cut off, add it yourself.")
        }
    }

    private var sharedSection: some View {
        Section {
            Picker("Currency", selection: Binding(get: { batch.currency }, set: { batch.setCurrency($0); refreshMatches() })) {
                ForEach(currencyChoices, id: \.self) { c in Text("\(c) · \(ScreenshotCurrencies.displayName(c))").tag(c) }
            }
            Picker("Card or account", selection: Binding(get: { batch.paymentMethodId }, set: { batch.setPaymentMethod($0); refreshMatches() })) {
                Text("Not specified").tag(UUID?.none)
                ForEach(methods.filter { $0.isActive || $0.id == batch.paymentMethodId }) { (m: PaymentMethod) in
                    Text(m.lastFourDigits.map { "\(m.name) •••• \($0)" } ?? m.name).tag(UUID?.some(m.id))
                }
            }
        } header: {
            Text("For All of Them")
        } footer: {
            if let note = item.review?.paymentMethodNote { Text(note) }
        }
    }

    private var currencyChoices: [String] {
        let order = ["USD", "INR", "EUR", "GBP", "CAD", "AUD", "JPY", "KWD"]
        return order.contains(batch.currency) ? order : order + [batch.currency]
    }

    private var missingDateSection: some View {
        let count = batch.withoutDate.count
        return Section {
            DateRow("Date", date: $missingDate, in: ...Date.now)
            Button(count == 1 ? "Use for 1 Row Without a Date" : "Use for \(count) Rows Without a Date") {
                batch.setMissingDates(missingDate)
                refreshMatches()
            }
        } header: {
            Text("Date Not in the Screenshot")
        } footer: {
            Text("The date above these rows may be cut off. If they happened on different days, open each row and choose its date.")
        }
    }

    private var rowsSection: some View {
        Section {
            ForEach(batch.entries) { entry in
                ScreenshotRowLine(entry: entry, category: categories.first { $0.id == entry.review.draft.categoryId }?.name,
                                  onToggle: { toggle(entry) }, onOpen: { editing = ScreenshotRowRoute(id: entry.id) })
            }
        } header: {
            Text("Transactions")
        } footer: {
            Text("Tap a row to correct it or add a description, category or notes. Only rows with a checkmark are recorded, each as its own transaction.")
        }
    }

    private func recordSection(_ chosen: Int) -> some View {
        Section {
            Button { confirmRecord = true } label: {
                Label(chosen == 1 ? "Record 1 Transaction" : "Record \(chosen) Transactions", systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(.tally(.primary))
            .disabled(chosen == 0)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
    }

    private var otherActionsSection: some View {
        Section {
            if savedCount > 0 {
                Button("Done with This Screenshot") { finish() }
            }
            Button { onReviewSingly() } label: { Label("Review One at a Time Instead", systemImage: "list.bullet") }
            Button(role: .destructive) { confirmDiscard = true } label: { Label("Remove Screenshot", systemImage: "trash") }
        }
    }

    // MARK: Actions

    /// A row that still needs something opens instead of being chosen.
    private func toggle(_ entry: ScreenshotRowBatch.Entry) {
        if entry.isReady { batch.setChosen(entry.id, !entry.isChosen) } else { editing = ScreenshotRowRoute(id: entry.id) }
    }

    private func refreshMatches() {
        for e in batch.entries { batch.setDuplicates(e.id, center.rowDuplicates(e.review)) }
    }

    private func record() {
        do {
            // Something may have been recorded elsewhere since this list was opened.
            let before = batch.chosen.count
            refreshMatches()
            guard batch.chosen.count == before else {
                errorMessage = "Some of these may have been recorded in the meantime. Nothing was saved. Check the rows without a checkmark, then record again."
                return
            }
            let result = CaptureActions.record(batch, transactions: app.transactions, receipts: app.receipts,
                                               categoryKinds: try app.referenceData.categoryKinds())
            let count = result.recorded.count
            batch.remove(Set(result.recorded.keys))
            savedCount += count
            center.update(item.id, rowBatch: batch)
            center.markRowsRecorded(item.id, rows: result.recorded)
            if batch.entries.isEmpty {
                onFinish(.recordedRows(savedCount))
                return
            }
            if count > 0 {
                message = count == 1 ? "1 transaction recorded." : "\(count) transactions recorded."
                AccessibilityNotification.Announcement(message ?? "").post()
            }
            if let reason = result.failed.values.first {
                errorMessage = result.failed.count == 1 ? "1 row wasn't saved and is still in the list. \(reason)"
                    : "\(result.failed.count) rows weren't saved and are still in the list. \(reason)"
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func finish() {
        center.markRowsFinished(item.id)
        onFinish(.recordedRows(savedCount))
    }
}

struct ScreenshotRowRoute: Identifiable, Hashable {
    let id: Int
}

/// One row: whether it will be recorded, what was read, and what it still needs in words.
private struct ScreenshotRowLine: View {
    let entry: ScreenshotRowBatch.Entry
    let category: String?
    let onToggle: () -> Void
    let onOpen: () -> Void

    private var draft: TransactionDraft { entry.review.draft }
    private var name: String { draft.resolvedTitle.isEmpty ? "No name" : draft.resolvedTitle }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onToggle) {
                Image(systemName: entry.willBeRecorded ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(entry.willBeRecorded ? Theme.brand : Theme.textSecondary)
                    .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Record \(name)")
            .accessibilityValue(entry.willBeRecorded ? "On" : "Off")
            .accessibilityHint(entry.isReady ? "" : "Opens the row, because it needs something first.")
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 4) {
                    AdaptiveRow {
                        Text(name).titleLine()
                    } trailing: {
                        Text(amount).monospacedDigit().amountLine()
                    }
                    Text(details).font(.caption).foregroundStyle(Theme.textSecondary)
                    if let note {
                        Label(note, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(Theme.warning)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: Theme.minTapTarget, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens this transaction to correct it or add details.")
        }
    }

    private var amount: String {
        draft.amountMinorUnits.map { CurrencyMath.format($0, currencyCode: draft.currencyCode) } ?? entry.row.amount.printed
    }

    private var details: String {
        [entry.day?.formatted(date: .abbreviated, time: .omitted) ?? "No date",
         entry.review.event?.transactionType == nil ? nil : entry.review.event?.title, category].compactMap { $0 }.joined(separator: " · ")
    }

    private var note: String? {
        if let first = entry.blockers.first { return first.message }
        guard !entry.isChosen else { return nil }
        if entry.row.isNearEdge { return "At the edge of the screenshot, so it may be cut off. Compare it before you turn it on." }
        return entry.review.event == .expense ? nil : "Check the type before you turn it on."
    }
}

/// The details of one row, with the same sections as a single screenshot. Changes apply as they are made.
private struct ScreenshotRowEditor: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Binding var batch: ScreenshotRowBatch
    let id: Int
    let categories: [SpendingCategory]
    let methods: [PaymentMethod]
    let calendar: Calendar

    private var review: Binding<CaptureReview>? {
        guard let current = batch.entry(id)?.review else { return nil }
        return Binding(get: { batch.entry(id)?.review ?? current }, set: { batch.update(id, review: $0) })
    }

    var body: some View {
        BrandForm {
            if let review {
                if review.wrappedValue.extraction.status.value != .unknown {
                    CaptureStatusSection(review: review, choices: CapturePaymentStatus.allCases.filter { $0 != .planned })
                }
                nameSection(review)
                CaptureAmountSection(review: review)
                CaptureDateSection(review: review, calendar: calendar)
                CaptureTypeSection(review: review, choices: [.expense, .income, .refund, .internalTransfer, .cardRepayment])
                if review.wrappedValue.recordingDraft.type.categoryKind != nil { CaptureCategorySection(review: review, categories: categories) }
                CapturePaymentSection(review: review, methods: methods, footer: "Set for this transaction only.")
                Section {
                    TextField("Notes", text: review.draft.notes, axis: .vertical).lineLimit(1...4)
                } header: {
                    Text("Notes")
                }
                if review.wrappedValue.duplicates.needsDecision { matchSection(review) }
            }
        }
        .navigationTitle("Transaction")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        .onChange(of: review?.wrappedValue.event) { _, _ in clearMismatchedCategory() }
    }

    /// The description is the transaction's title. Until one is typed, it is the merchant's name.
    private func nameSection(_ review: Binding<CaptureReview>) -> some View {
        let draft = review.draft
        return Section {
            TextRow("Merchant") { stacked in
                TextField("Merchant", text: Binding(get: { draft.wrappedValue.merchant }, set: { new in
                    if draft.wrappedValue.title == draft.wrappedValue.merchant { draft.wrappedValue.title = new }
                    draft.wrappedValue.merchant = new
                }))
                .multilineTextAlignment(stacked ? .leading : .trailing)
            }
            TextRow("Description") { stacked in
                TextField("Optional", text: Binding(
                    get: { draft.wrappedValue.title == draft.wrappedValue.merchant ? "" : draft.wrappedValue.title },
                    set: { draft.wrappedValue.title = $0.isEmpty ? draft.wrappedValue.merchant : $0 }))
                .multilineTextAlignment(stacked ? .leading : .trailing)
                .accessibilityLabel("Description")
            }
        }
    }

    private func matchSection(_ review: Binding<CaptureReview>) -> some View {
        Section {
            ForEach(review.wrappedValue.duplicates.summaries, id: \.self) { line in
                Label(line, systemImage: "exclamationmark.triangle").foregroundStyle(Theme.warning)
            }
            ForEach(review.wrappedValue.duplicates.transactionMatches) { match in
                if let record = (try? app.transactions.fetch(id: match.transactionId))?.record {
                    LabeledContent {
                        Text(CurrencyMath.format(record.amountMinorUnits, currencyCode: record.currencyCode)).monospacedDigit()
                    } label: {
                        Text(record.title)
                        Text(record.transactionDate.formatted(date: .abbreviated, time: .omitted))
                    }
                }
            }
            if review.wrappedValue.duplicatesReviewed {
                Label("You said this is a different payment.", systemImage: "checkmark.circle").foregroundStyle(Theme.textSecondary)
            } else {
                Button("It's a Different Payment") { review.wrappedValue.markDifferentPayment() }
            }
        } header: {
            Text("Possible Match")
        } footer: {
            Text("If it's the same payment, leave this row without a checkmark. Nothing is recorded twice.")
        }
    }

    private func clearMismatchedCategory() {
        guard var r = batch.entry(id)?.review, let category = r.draft.categoryId,
              categories.first(where: { $0.id == category })?.kind != r.recordingDraft.type.categoryKind else { return }
        r.draft.categoryId = nil
        batch.update(id, review: r)
    }
}
