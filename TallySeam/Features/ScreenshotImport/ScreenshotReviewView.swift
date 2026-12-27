import SwiftUI
import SwiftData

// Momentum Phase 8: the review of one screenshot. Every value read from the image is shown with how
// sure the reading is and why. Nothing is saved until the user chooses Record, Save to Inbox or the full
// editor, and recording stays refused while the payment hadn't gone through, a high-impact field is
// unsettled, or a possible match hasn't been compared.

/// What happened to the screenshot just reviewed.
enum ScreenshotReviewOutcome: Equatable {
    case recorded(String)
    case recordedRows(Int)
    case savedToInbox
    case alreadyRecorded
    case removed

    var title: String {
        switch self {
        case .recorded, .recordedRows: "Recorded"
        case .savedToInbox: "Saved to Inbox"
        case .alreadyRecorded: "Already Recorded"
        case .removed: "Removed"
        }
    }

    var message: String {
        switch self {
        case .recorded(let name): "\(name) was saved as a transaction."
        case .recordedRows(let count): count == 1 ? "1 transaction was saved." : "\(count) transactions were saved."
        case .savedToInbox: "Saved as an unfinished entry in the Financial Inbox. It isn't counted until you finish it."
        case .alreadyRecorded: "Nothing was saved again."
        case .removed: "The screenshot was removed from this session. Nothing was saved."
        }
    }

    var systemImage: String {
        switch self {
        case .recorded, .recordedRows: "checkmark.circle.fill"
        case .savedToInbox: "tray.and.arrow.down.fill"
        case .alreadyRecorded: "checkmark.circle"
        case .removed: "trash"
        }
    }
}

struct ScreenshotReviewView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    let currency: String
    @State private var currentId: UUID
    @State private var outcome: ScreenshotReviewOutcome?
    /// The rows of a list screenshot are reviewed together unless the user prefers one at a time.
    @State private var singly = false
    @State private var rows: ScreenshotRowBatch?

    init(itemId: UUID, currency: String) {
        _currentId = State(initialValue: itemId)
        self.currency = currency
    }

    var body: some View {
        Group {
            if let outcome {
                outcomeView(outcome)
            } else if let item = app.screenshots.item(currentId), item.phase == .ready, let review = item.review {
                if review.extraction.isMultiTransaction && !singly {
                    if let rows {
                        ScreenshotRowsForm(item: item, initial: rows, onFinish: { outcome = $0 }, onReviewSingly: { singly = true })
                            .id(currentId)
                    } else {
                        ProgressView().task { rows = app.screenshots.rowBatch(for: currentId) }
                    }
                } else {
                    ScreenshotReviewForm(item: item, initial: review) { outcome = $0 }
                        .id(currentId)
                }
            } else {
                ContentUnavailableView("Nothing to Review", systemImage: "checkmark.circle",
                                       description: Text("This screenshot was already handled or removed."))
            }
        }
        .brandScreen()
        .navigationTitle("Review Screenshot")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func outcomeView(_ outcome: ScreenshotReviewOutcome) -> some View {
        let next = app.screenshots.next(after: nil)
        let left = app.screenshots.reviewIds.count
        return VStack(spacing: 16) {
            Image(systemName: outcome.systemImage)
                .font(.system(size: 48))
                .foregroundStyle(Theme.brand)
                .accessibilityHidden(true)
            Text(outcome.title).font(.title2.weight(.semibold))
            Text(outcome.message)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            if let next {
                Button {
                    currentId = next
                    rows = nil
                    singly = false
                    self.outcome = nil
                } label: {
                    Label(left == 1 ? "Review Next (1 left)" : "Review Next (\(left) left)", systemImage: "arrow.forward.circle.fill")
                }
                .buttonStyle(.tally(.primary))
            }
            Button { dismiss() } label: { Text("Back to List") }
                .buttonStyle(.tally(.secondary))
        }
        .resultScreen()
    }
}

/// The editable review itself. It keeps its own copy of the review and writes every change back to the
/// session list, so leaving and coming back keeps the user's corrections.
struct ScreenshotReviewForm: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \SpendingCategory.displayOrder) private var categories: [SpendingCategory]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]

    let item: ScreenshotImportItem
    let onFinish: (ScreenshotReviewOutcome) -> Void
    @State private var review: CaptureReview
    @State private var showPreview = false
    @State private var editorRoute: TransactionEditorRoute?
    @State private var editorOpenedAt: Date?
    @State private var errorMessage: String?
    @State private var confirmDiscard = false
    @State private var lastRecordedId: UUID?
    @State private var rowMessage: String?

    init(item: ScreenshotImportItem, initial: CaptureReview, onFinish: @escaping (ScreenshotReviewOutcome) -> Void) {
        self.item = item
        self.onFinish = onFinish
        _review = State(initialValue: initial)
    }

    private var center: ScreenshotImportCenter { app.screenshots }
    private var code: String { review.draft.currencyCode }

    /// The values the duplicate check depends on. When one changes, matches are looked for again.
    private struct MatchKey: Hashable {
        var amount: Int64?
        var currency: String
        var day: Date?
        var event: CaptureEventKind?
        var account: UUID?
    }

    private var matchKey: MatchKey {
        MatchKey(amount: review.draft.amountMinorUnits, currency: code,
                 day: review.isSettled(.date) ? app.finance.calendar.startOfDay(for: review.draft.date) : nil,
                 event: review.event, account: review.knownAccountId)
    }

    var body: some View {
        BrandForm {
            previewSection
            CaptureStatusSection(review: $review, choices: CapturePaymentStatus.allCases.filter { $0 != .planned })
            if review.extraction.isMultiTransaction { rowsSection }
            CaptureAmountSection(review: $review, showsChoices: review.selectedRow == nil)
            CaptureCurrencySection(review: $review,
                                   footer: "Changing the currency reads the same printed number again with that currency's decimals. Nothing is converted.")
            CaptureTypeSection(review: $review, choices: [.expense, .income, .refund, .internalTransfer, .cardRepayment])
            CaptureDateSection(review: $review, calendar: app.finance.calendar)
            CaptureNameSection(review: $review)
            if review.recordingDraft.type.categoryKind != nil { CaptureCategorySection(review: $review, categories: categories) }
            CapturePaymentSection(review: $review, methods: methods,
                                  footer: "Matched only by the last four digits you saved for a payment method. Full card and account numbers are never read or kept.")
            detailsSection
            if !review.duplicates.isEmpty { duplicatesSection }
            keepImageSection
            actionsSection
        }
        .onChange(of: review) { _, newValue in center.update(item.id, review: newValue) }
        .onDisappear { center.finishedEditing() }
        .onChange(of: matchKey) { _, _ in refreshMatches() }
        .onChange(of: review.event) { _, _ in clearMismatchedCategory() }
        .fullScreenCover(isPresented: $showPreview) { ScreenshotZoomView(data: item.previewJPEG) }
        .sheet(item: $editorRoute, onDismiss: editorClosed) { TransactionEditorView(route: $0) }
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
            Text("Nothing has been saved from it. The image and what was read are forgotten.")
        }
    }

    // MARK: Preview and status

    private var previewSection: some View {
        Section {
            Button { showPreview = true } label: {
                HStack(spacing: 16) {
                    ScreenshotThumbnail(data: item.previewJPEG, size: 60)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Screenshot \(item.position)").font(.headline)
                        Text("Tap to zoom and compare with the fields below.")
                            .font(.caption).foregroundStyle(Theme.textSecondary)
                        if let format = review.extraction.primaryFormat {
                            Text("Layout looks like \(format.displayName)")
                                .font(.caption2).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.left.and.arrow.down.right").foregroundStyle(Theme.brand)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Screenshot \(item.position)")
            .accessibilityHint("Opens the screenshot full screen. Pinch to zoom.")
        } footer: {
            Text("Read on this iPhone. Check each value against the screenshot: anything marked for confirmation needs your decision.")
        }
    }

    // MARK: Rows of a list screenshot

    private var rowsSection: some View {
        Section {
            if let rowMessage {
                Label(rowMessage, systemImage: "checkmark.circle.fill").foregroundStyle(Theme.income)
            }
            ForEach(review.openRows) { row in
                Button { review.selectRow(row) } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name.isEmpty ? "Unnamed row" : row.name)
                            Text(row.direction == .moneyIn ? "Money in" : (row.direction == .moneyOut ? "Money out" : "Direction not shown"))
                                .font(.caption).foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                        Text(row.amount.printed).monospacedDigit()
                        if review.selectedRow == row.lineIndex {
                            Image(systemName: "checkmark").foregroundStyle(Theme.brand)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(review.selectedRow == row.lineIndex ? .isSelected : [])
            }
            if lastRecordedId != nil || !review.finishedRows.isEmpty {
                Button("Done with This Screenshot") { finishScreenshot() }
            }
        } header: {
            Text(review.extraction.rows.count == 1 ? "1 Transaction Listed" : "\(review.extraction.rows.count) Transactions Listed")
        } footer: {
            Text("Pick one row at a time. Rows are never added together and nothing is saved automatically.")
        }
    }

    // MARK: Details

    private var detailsSection: some View {
        let x = review.extraction
        return Section {
            if let time = x.time.value { LabeledContent("Time", value: time.display) }
            ForEach(x.accountLastFour, id: \.self) { last in
                LabeledContent("Card or account", value: "•••• \(last)")
            }
            if let hint = x.paymentMethodHint.value { LabeledContent("Paid using", value: hint) }
            if let reference = x.reference {
                LabeledContent("Reference", value: reference)
                if !review.draft.notes.contains(reference) {
                    Button("Add Reference to Notes") {
                        review.draft.notes = review.draft.notes.isEmpty ? "Ref \(reference)" : "\(review.draft.notes)\nRef \(reference)"
                    }
                }
            }
            ForEach(x.notices, id: \.self) { notice in
                Label(notice, systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            TextField("Notes", text: $review.draft.notes, axis: .vertical)
                .lineLimit(1...4)
        } header: {
            Text("Details")
        }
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
                        Button("It's Already Recorded") {
                            center.markAlreadyRecorded(item.id)
                            onFinish(.alreadyRecorded)
                        }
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
            HStack {
                Button("Same Payment") {
                    center.markAlreadyRecorded(item.id)
                    onFinish(.alreadyRecorded)
                }
                .buttonStyle(.quiet)
                if record?.receiptId == nil, item.previewJPEG != nil {
                    Button("Same, Keep Screenshot") { attach(to: match.transactionId) }
                        .buttonStyle(.quiet)
                }
            }
        }
        .padding(.vertical, 4)
    }

    // MARK: Keep image and actions

    private var keepImageSection: some View {
        Section {
            Toggle("Keep Screenshot with Transaction", isOn: $review.keepImage)
                .disabled(item.previewJPEG == nil)
        } footer: {
            Text("Off unless you turn it on. If kept, it's saved re-encoded without location or other metadata, in TallySeam's protected storage. The text read from it isn't kept.")
        }
    }

    /// The main button stands on its own: in one section with the rows, their card would have square corners beside it.
    @ViewBuilder
    private var actionsSection: some View {
        if !review.blockers.isEmpty {
            Section {
                ForEach(Array(review.blockers.enumerated()), id: \.offset) { _, blocker in
                    Label(blocker.message, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Theme.warning)
                }
            }
        }
        Section {
            Button { record() } label: {
                Label(review.recordActionTitle, systemImage: "checkmark.circle.fill")
            }
            .buttonStyle(.tally(.primary))
            .disabled(!review.canRecord)
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets())
        }
        Section {
            Button { saveToInbox() } label: {
                Label("Save to Inbox", systemImage: "tray.and.arrow.down")
            }
            .disabled(review.inboxBlocker != nil)
            if let blocker = review.inboxBlocker {
                Text(blocker.message).font(.caption).foregroundStyle(Theme.textSecondary)
            }

            Button { openEditor() } label: { Label("Open Full Editor", systemImage: "square.and.pencil") }
                .disabled(!review.editorBlockers.isEmpty)

            Button(role: .destructive) { confirmDiscard = true } label: { Label("Remove Screenshot", systemImage: "trash") }
        } footer: {
            Text("Recording uses the same checks as entering a transaction by hand. Unfinished entries aren't counted in totals, budgets or streaks.")
        }
    }

    // MARK: Actions (each one is a single user decision)

    private func record() {
        do {
            let kinds = try app.referenceData.categoryKinds()
            let saved = try CaptureActions.record(review, image: item.previewJPEG, fingerprint: item.fingerprint,
                                                     transactions: app.transactions, receipts: app.receipts, categoryKinds: kinds)
            rowFinishedOrDone(transactionId: saved.id, outcome: .recorded(saved.title))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// The message is at the top of the rows, away from the button that was used, and can be the same twice.
    private func announceRow() {
        if let rowMessage { AccessibilityNotification.Announcement(rowMessage).post() }
    }

    private func saveToInbox() {
        do {
            _ = try CaptureActions.saveToInbox(review, drafts: app.inboxDrafts)
            if review.extraction.isMultiTransaction, review.selectedRow != nil, review.finishSelectedRow() {
                rowMessage = "Saved to the inbox. Pick another row, or finish."
                announceRow()
                center.update(item.id, review: review)
                return
            }
            if let lastRecordedId {
                center.markRecorded(item.id, transactionId: lastRecordedId)
            } else {
                center.markSavedToInbox(item.id)
            }
            onFinish(.savedToInbox)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func attach(to transactionId: UUID) {
        guard let image = item.previewJPEG else { return }
        do {
            try CaptureActions.attach(image: image, fingerprint: item.fingerprint, to: transactionId, receipts: app.receipts)
            center.markRecorded(item.id, transactionId: transactionId)
            onFinish(.alreadyRecorded)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    /// For a screenshot listing several transactions, the review stays open for the next row.
    private func rowFinishedOrDone(transactionId: UUID, outcome: ScreenshotReviewOutcome) {
        lastRecordedId = transactionId
        if review.extraction.isMultiTransaction, review.selectedRow != nil, review.finishSelectedRow() {
            rowMessage = "Recorded. Pick another row, or finish."
            announceRow()
            center.update(item.id, review: review)
            return
        }
        center.markRecorded(item.id, transactionId: transactionId)
        onFinish(outcome)
    }

    private func finishScreenshot() {
        if let lastRecordedId = lastRecordedId ?? item.lastRowTransactionId {
            center.markRecorded(item.id, transactionId: lastRecordedId)
            onFinish(.recorded("The rows you picked"))
        } else {
            center.markSavedToInbox(item.id)
            onFinish(.savedToInbox)
        }
    }

    private func openEditor() {
        var draft = review.recordingDraft
        draft.source = .screenshot
        editorOpenedAt = .now
        editorRoute = .draft(draft)
    }

    /// The full editor saves on its own. If it saved a screenshot transaction while open, this screenshot
    /// is done; otherwise matches are checked again in case something changed.
    private func editorClosed() {
        defer { editorOpenedAt = nil }
        guard let opened = editorOpenedAt else { return }
        var descriptor = FetchDescriptor<MoneyTransaction>(predicate: #Predicate { $0.createdAt >= opened },
                                                           sortBy: [SortDescriptor(\.createdAt, order: .reverse)])
        descriptor.fetchLimit = 5
        let saved = (try? app.persistence.context.fetch(descriptor))?.first { $0.source == .screenshot }
        if let saved {
            rowFinishedOrDone(transactionId: saved.id, outcome: .recorded(saved.record.title))
        } else {
            refreshMatches()
        }
    }

    private func refreshMatches() {
        let before = review.duplicates
        center.update(item.id, review: review)
        center.refreshDuplicates(item.id)
        guard let fresh = center.item(item.id)?.review?.duplicates, fresh != before else { return }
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

/// The screenshot full screen: pinch or double-tap to zoom, drag to move. VoiceOver zoom actions too.
struct ScreenshotZoomView: View {
    @Environment(\.dismiss) private var dismiss
    let data: Data?
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var baseScale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var baseOffset: CGSize = .zero

    var body: some View {
        NavigationStack {
            ZStack {
                Color.black.ignoresSafeArea()
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFit()
                        .scaleEffect(scale)
                        .offset(offset)
                        .gesture(magnify.simultaneously(with: drag))
                        .onTapGesture(count: 2) { toggleZoom() }
                        .accessibilityLabel("Screenshot")
                        .accessibilityHint("Pinch or double-tap to zoom.")
                        .accessibilityZoomAction { action in
                            switch action.direction {
                            case .zoomIn: setScale(scale * 1.5)
                            case .zoomOut: setScale(scale / 1.5)
                            @unknown default: break
                            }
                        }
                } else if data == nil {
                    Text("The preview isn't available.").foregroundStyle(.white)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .toolbarBackground(.visible, for: .navigationBar)
            .task {
                guard let data else { return }
                let decoded = await Task.detached(priority: .userInitiated) {
                    ImageNormalizer.thumbnail(data, maxPixel: 3_200).map(DecodedImage.init)
                }.value
                image = decoded.map { UIImage(cgImage: $0.cgImage) }
            }
        }
    }

    private var magnify: some Gesture {
        MagnifyGesture()
            .onChanged { value in scale = min(max(baseScale * value.magnification, 1), 6) }
            .onEnded { _ in setScale(scale) }
    }

    private var drag: some Gesture {
        DragGesture()
            .onChanged { value in
                guard scale > 1 else { return }
                offset = CGSize(width: baseOffset.width + value.translation.width, height: baseOffset.height + value.translation.height)
            }
            .onEnded { _ in baseOffset = offset }
    }

    private func setScale(_ value: CGFloat) {
        scale = min(max(value, 1), 6)
        baseScale = scale
        if scale == 1 {
            offset = .zero
            baseOffset = .zero
        }
    }

    private func toggleZoom() {
        withMotion(.control) { setScale(scale > 1 ? 1 : 2.5) }
    }
}
