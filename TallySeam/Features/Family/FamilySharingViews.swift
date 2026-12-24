import SwiftData
import SwiftUI
import UniformTypeIdentifiers

// Secure Family Sharing (Momentum Phase 18). Optional and local-first: a sealed file the user passes on however they
// like, opened with a passphrase told separately. No account, no server, nothing automatic.

private extension Int64 {
    func money(_ code: String) -> String { CurrencyMath.format(self, currencyCode: code) }
}

struct FamilySharingView: View {
    @State private var received: [FamilySnapshot] = []
    @State private var composing = false
    @State private var importing = false
    @State private var reading = false
    @State private var pendingFile: PendingFamilyFile?
    @State private var errorMessage: String?
    /// The ones a swipe asked to remove and that are still there.
    @State private var notRemoved: [UUID] = []
    private let store = FamilySnapshotStore()

    var body: some View {
        BrandList {
            Section {
                Button { composing = true } label: { Label("Share a Family Snapshot", systemImage: "person.2.badge.key") }
                Button(action: choose) {
                    HStack {
                        Label("Open a Snapshot", systemImage: "lock.open")
                        if reading { Spacer(); ProgressView() }
                    }
                }
                .disabled(reading)
            } footer: {
                Text("Share a month's totals, spending by category, budgets, bills due soon or savings goals with someone you trust. You choose what goes in. It's sealed with a passphrase using the same encryption as your backups, and you pass the file on yourself. No account and no server. Transactions, merchants, notes and accounts are never included.\n\nTo open one, choose the file named “TallySeam Family” and the month.")
            }
            if !received.isEmpty {
                Section("Shared With You") {
                    ForEach(received) { s in
                        NavigationLink { FamilySnapshotView(snapshot: s) } label: { FamilySnapshotRow(snapshot: s) }
                    }
                    .onDelete { offsets in
                        remove(offsets.map { received[$0].id })
                    }
                }
            }
        }
        .brandScreen()
        .navigationTitle("Family Sharing")
        .onAppear(perform: reload)
        .sheet(isPresented: $composing) { FamilyShareComposerView() }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in read(result) }
        .sheet(item: $pendingFile, onDismiss: reload) { file in FamilyOpenView(file: file) }
        .alert("Couldn't Open", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(errorMessage ?? "")
        }
        .alert("Couldn't Remove", isPresented: Binding(get: { !notRemoved.isEmpty }, set: { if !$0 { notRemoved = [] } })) {
            Button("Try Again") { [ids = notRemoved] in remove(ids) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(FamilySnapshotStore.NotRemoved(files: notRemoved.count).errorDescription ?? "")
        }
    }

    private func reload() { received = store.all() }

    /// The list is read again afterwards, so one that couldn't be removed stays in it.
    private func remove(_ ids: [UUID]) {
        let left = ids.filter { id in
            do { try store.delete(id: id); return false } catch { return true }
        }
        reload()
        // After the alert that asked has closed, or it would close this one too.
        Task { notRemoved = left }
    }

    private func choose() {
        #if DEBUG
        // In the demo a made-up file stands in for Apple's file picker (ScreenshotDemoEntries.swift).
        if ScreenshotDemo.isRequested, let demo = try? DemoEntry.requested?.familyFile() { return read(.success(demo)) }
        #endif
        importing = true
    }

    private func read(_ result: Result<URL, any Error>) {
        let url: URL
        do { url = try result.get() } catch {
            errorMessage = FamilySharingService.readingError(error).errorDescription
            return
        }
        let scoped = url.startAccessingSecurityScopedResource()
        reading = true
        Task {
            // Off the main thread, because a file in iCloud Drive is downloaded first. Access ends once it has been read.
            let result = await Task.detached(priority: .userInitiated) { () -> Result<Data, FamilySharingError> in
                do { return .success(try FamilySharingService.readFile(at: url)) } catch { return .failure(FamilySharingService.readingError(error)) }
            }.value
            if scoped { url.stopAccessingSecurityScopedResource() }
            reading = false
            switch result {
            case .success(let data): pendingFile = PendingFamilyFile(data: data)
            case .failure(let e): errorMessage = e.errorDescription
            }
        }
    }
}

struct PendingFamilyFile: Identifiable {
    let id = UUID()
    let data: Data
}

struct FamilySnapshotRow: View {
    let snapshot: FamilySnapshot

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(snapshot.monthName).font(.headline)
            // Who it is from sets two snapshots of the same month apart.
            if let from = SharingAttribution.sharedBy(snapshot.senderName) { Text(from).font(.subheadline).fixedSize(horizontal: false, vertical: true) }
            Text(FamilyText.day(snapshot.createdAt)).font(.footnote).foregroundStyle(Theme.textSecondary)
        }
        .accessibilityElement(children: .combine)
    }
}

enum FamilyText {
    static func month(_ date: Date) -> String { date.formatted(.dateTime.month(.wide).year()) }
    static func day(_ date: Date) -> String { date.formatted(.dateTime.month(.abbreviated).day().year()) }
}

// MARK: Opening

struct FamilyOpenView: View {
    @Environment(\.dismiss) private var dismiss
    let file: PendingFamilyFile
    @State private var passphrase = ""
    @State private var opening: Task<Void, Never>?
    @State private var opened: FamilySnapshot?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if let opened {
                    FamilySnapshotView(snapshot: opened)
                } else {
                    BrandForm {
                        Section {
                            SecureField("Passphrase", text: $passphrase)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .submitLabel(.go)
                                .onSubmit(open)
                                .accessibilityIdentifier("family.open.passphrase")
                        } footer: {
                            Text("Ask the person who shared it. It's never in the file.")
                        }
                        if let errorMessage {
                            Section { Text(errorMessage).foregroundStyle(Theme.expense) }
                        }
                    }
                }
            }
            .navigationTitle(opened == nil ? "Open a Snapshot" : "Snapshot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(opened == nil ? "Cancel" : "Done") { dismiss() } }
                if opened == nil {
                    ToolbarItem(placement: .confirmationAction) {
                        if opening != nil { ProgressView() } else { Button("Open", action: open).disabled(passphrase.isEmpty) }
                    }
                }
            }
            .onDisappear {
                opening?.cancel()
                opening = nil
            }
        }
    }

    private func open() {
        guard !passphrase.isEmpty, opening == nil else { return }
        errorMessage = nil
        let data = file.data
        let typed = passphrase
        opening = Task {
            do {
                let snapshot = try await FamilySharingService.openAndKeep(data, passphrase: typed)
                opening = nil
                passphrase = ""
                opened = snapshot
            } catch is CancellationError {
                // Closed before it was opened. Nothing was kept.
            } catch {
                opening = nil
                let message = FamilySharingService.readingError(error).errorDescription
                errorMessage = message
                if let message { AccessibilityNotification.Announcement(message).post() }
            }
        }
    }
}

// MARK: Viewing

struct FamilySnapshotView: View {
    let snapshot: FamilySnapshot
    /// Shown to the sender before it is sealed.
    var isPreview = false

    var body: some View {
        let code = snapshot.currencyCode
        BrandList {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(snapshot.monthName).font(.title2.weight(.bold))
                    Text("Monthly Financial Snapshot").font(.subheadline).foregroundStyle(Theme.textSecondary)
                    if let from = SharingAttribution.sharedBy(snapshot.senderName) {
                        Text(from).font(.headline).padding(.top, 4).fixedSize(horizontal: false, vertical: true)
                    }
                    Text(FamilyText.day(snapshot.createdAt)).font(.subheadline).foregroundStyle(Theme.textSecondary)
                    if !snapshot.message.isEmpty {
                        Text(snapshot.message).font(.body).padding(.top, 4)
                    }
                }
                .accessibilityElement(children: .combine)
            } footer: {
                Text(isPreview ? "This is everything the person who opens it sees."
                     : "Read-only. It isn't added to your own records or totals." + (snapshot.senderName.isEmpty ? "" : " The name is what the sender typed, so go by who sent you the file."))
            }
            if let t = snapshot.totals {
                Section("Totals") {
                    LabeledContent("Income", value: t.incomeMinorUnits.money(code))
                    LabeledContent("Spending", value: t.spendingMinorUnits.money(code))
                    LabeledContent("Cash Flow", value: t.incomeMinorUnits.subtractingClamped(t.spendingMinorUnits).money(code))
                }
            }
            if let lines = snapshot.categories, !lines.isEmpty {
                Section("Spending by Category") {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                        LabeledContent(line.name, value: line.spentMinorUnits.money(code))
                    }
                }
            }
            if let lines = snapshot.budgets, !lines.isEmpty {
                Section("Budgets") {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, b in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(b.name, value: "\(b.spentMinorUnits.money(code)) of \(b.limitMinorUnits.money(code))")
                            ProgressView(value: b.limitMinorUnits > 0 ? min(1, max(0, Double(b.spentMinorUnits) / Double(b.limitMinorUnits))) : 0)
                                .tint(b.spentMinorUnits > b.limitMinorUnits ? Theme.expense : Theme.brand)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let lines = snapshot.bills, !lines.isEmpty {
                Section("Bills Due Soon") {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, b in
                        LabeledContent(b.title, value: billText(b, code: code))
                    }
                }
            }
            if let lines = snapshot.goals, !lines.isEmpty {
                Section("Savings Goals") {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, g in
                        VStack(alignment: .leading, spacing: 4) {
                            LabeledContent(g.title, value: "\(g.savedMinorUnits.money(g.currencyCode)) of \(g.targetMinorUnits.money(g.currencyCode))")
                            ProgressView(value: g.targetMinorUnits > 0 ? min(1, max(0, Double(g.savedMinorUnits) / Double(g.targetMinorUnits))) : 0)
                                .tint(Theme.brand)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
        .brandScreen()
        .navigationTitle(isPreview ? "Preview" : "Family Snapshot")
    }

    private func billText(_ b: FamilySnapshot.BillLine, code: String) -> String {
        guard let amount = b.amountMinorUnits else { return snapshot.dueDay(of: b) }
        return snapshot.dueDay(of: b) + ", " + amount.money(code)
    }
}

// MARK: Sharing

struct FamilyShareComposerView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var transactions: [MoneyTransaction]
    @Query private var categories: [SpendingCategory]
    @Query private var budgets: [Budget]
    @Query private var bills: [RecurringBill]
    @Query private var goals: [SavingsGoal]
    @Query private var contributions: [GoalContribution]
    @Query private var settings: [AppSettings]
    @Query private var splitShares: [TransactionSplit]
    @Query private var splitLedger: [SplitLedgerEntry]
    @ReportingLedger private var reportingLedger
    @State private var options = FamilyShareOptions()
    /// For this snapshot only. Personal Profile stays as it is.
    @State private var name = SharingName()
    @State private var preview: FamilySnapshot?
    @State private var monthOffset = 0
    @State private var passphrase = FamilySharingService.generatePassphrase()
    @State private var sealing: Task<Void, Never>?
    @State private var fileURL: URL?
    @State private var errorMessage: String?

    private var calendar: Calendar { app.finance.calendar }
    private var month: Date { calendar.date(byAdding: .month, value: -monthOffset, to: .now) ?? .now }

    /// A figure from a part of the records would be wrong.
    private var cannotRead: Bool {
        RecordsRead.failed(_transactions.fetchError, _splitShares.fetchError, _splitLedger.fetchError, $reportingLedger)
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section("Month") {
                    Picker("Month", selection: $monthOffset) {
                        ForEach(0..<12, id: \.self) { offset in
                            Text(FamilyText.month(calendar.date(byAdding: .month, value: -offset, to: .now) ?? .now)).tag(offset)
                        }
                    }
                }
                Section {
                    Toggle("Income and Spending Totals", isOn: $options.includeTotals)
                    Toggle("Spending by Category", isOn: $options.includeCategories)
                    Toggle("Budgets", isOn: $options.includeBudgets)
                    Toggle("Bills Due in the Next 30 Days", isOn: $options.includeBills)
                    Toggle("Savings Goals", isOn: $options.includeGoals)
                } header: {
                    Text("What to Share")
                } footer: {
                    Text("Never included: transactions, merchants, notes, accounts, receipts or statements.")
                }
                Section {
                    SharingNameRows(name: $name)
                    TextField("A message (optional)", text: $options.message, axis: .vertical)
                } header: {
                    Text("From")
                } footer: {
                    Text("The name is sealed inside the file with the rest, never in the file's name. A change here is for this snapshot only.")
                }
                Section {
                    Button { preview = makeSnapshot() } label: { Label("Preview", systemImage: "eye") }
                        .disabled(!options.includesSomething)
                        .accessibilityIdentifier("family.preview")
                }
                FamilyPassphraseSection(passphrase: $passphrase)
                Section {
                    if let fileURL {
                        ShareLink(item: fileURL) { Label("Share the File", systemImage: "square.and.arrow.up") }
                    } else {
                        Button { seal() } label: {
                            if sealing != nil { ProgressView() } else { Label("Create the Sealed File", systemImage: "lock.doc") }
                        }
                        .disabled(sealing != nil || !options.includesSomething || !BackupCrypto.isAcceptable(password: passphrase))
                    }
                    if let errorMessage { Text(errorMessage).foregroundStyle(Theme.expense) }
                }
            }
            .unavailable(when: cannotRead)
            .navigationTitle("Share a Snapshot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .sheet(item: $preview) { snapshot in
                NavigationStack {
                    FamilySnapshotView(snapshot: snapshot, isPreview: true)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { preview = nil } } }
                }
            }
            .onAppear { options.senderName = name.value ?? "" }
            .onChange(of: name) { _, new in options.senderName = new.value ?? "" }
            .onChange(of: options) { _, _ in discardFile() }
            .onChange(of: monthOffset) { _, _ in discardFile() }
            .onChange(of: passphrase) { _, _ in discardFile() }
            .onDisappear { discardFile() }
        }
    }

    /// Removes the sealed file, or drops the one being made: it has the passphrase and the choices from before the change.
    private func discardFile() {
        sealing?.cancel()
        sealing = nil
        errorMessage = nil
        guard let url = fileURL else { return }
        fileURL = nil
        FamilySharingService.discardFile(url)
    }

    /// What the preview shows and what is sealed. nil when it can't be made, with the reason on screen.
    private func makeSnapshot() -> FamilySnapshot? {
        errorMessage = nil
        let currency = settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode
        let contributionRecords = contributions.map(\.record)
        let personal = SplitMath.personalRecords(transactions.map(\.record), splits: splitShares.map(\.value), ledger: splitLedger.map(\.value))
        let input = FamilyShareInput(
            records: LedgerReporting.reportingRecords(personal, ledger: reportingLedger),
            budgetRecords: LedgerReporting.reportingRecords(personal, ledger: reportingLedger, mode: .cashPlan),
            categoryNames: Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a }),
            budgets: budgets.map { FamilyBudgetInput(categoryId: $0.categoryId, amountMinorUnits: $0.amountMinorUnits, currencyCode: $0.currencyCode,
                                                     effectiveStartMonth: $0.effectiveStartMonth, isActive: $0.isActive) },
            bills: bills.map { FamilyBillInput(title: $0.title, dueDate: $0.nextDueDate, amountMinorUnits: $0.expectedAmountMinorUnits,
                                               currencyCode: $0.currencyCode, isActive: $0.isActive) },
            goals: goals.map { SavingsPlanService.progress($0.record, contributions: contributionRecords, now: .now, calendar: calendar) },
            currencyCode: currency, month: month, now: .now, calendar: calendar)
        do {
            return try FamilySharingService.make(options, input: input)
        } catch {
            errorMessage = (error as? FamilySharingError)?.errorDescription ?? "The snapshot couldn't be made."
            return nil
        }
    }

    private func seal() {
        guard let snapshot = makeSnapshot() else { return }
        let typed = passphrase
        let name = FamilySharingService.fileName(for: snapshot, calendar: calendar)
        sealing = Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, FamilySharingError> in
                do {
                    return .success(try FamilySharingService.writeFile(try FamilySharingService.seal(snapshot, passphrase: typed), named: name))
                } catch {
                    return .failure((error as? FamilySharingError) ?? .creationFailed)
                }
            }.value
            guard !Task.isCancelled else {
                if case .success(let url) = result { FamilySharingService.discardFile(url) }
                return
            }
            sealing = nil
            switch result {
            case .success(let url):
                fileURL = url
                AccessibilityNotification.Announcement("The sealed file is ready to share").post()
            case .failure(let e):
                errorMessage = e.errorDescription
                if let message = e.errorDescription { AccessibilityNotification.Announcement(message).post() }
            }
        }
    }
}

/// The passphrase, which can be edited, with a button to copy it and one to make another.
struct FamilyPassphraseSection: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Binding var passphrase: String
    @State private var feedback = FamilySharingService.CopyFeedback()

    var body: some View {
        Section {
            // Wraps at the dashes, so all of it can be read at every text size. A line break is never part of it.
            TextField("Passphrase", text: Binding(get: { passphrase }, set: { passphrase = $0.filter { !$0.isNewline } }), axis: .vertical)
                .font(.body.monospaced())
                .textInputAutocapitalization(.characters)
                .autocorrectionDisabled()
                .accessibilityLabel("Passphrase")
                .accessibilityIdentifier("family.passphrase")
            EvenButtons { copyButton; regenerateButton }
                .buttonStyle(.tally(.secondary))
            .padding(.vertical, 4)
            // On this row, not on the section, which would give them to every row.
            .onChange(of: passphrase) { _, _ in withMotion(.control) { feedback.clear() } }
            .task(id: feedback.copies) {
                guard feedback.isShown else { return }
                try? await Task.sleep(for: FamilySharingService.CopyFeedback.duration)
                guard !Task.isCancelled else { return }
                withMotion(.control) { feedback.clear() }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: feedback.copies)
        } header: {
            Text("Passphrase")
        } footer: {
            Text("Share the passphrase separately from the snapshot file. Anyone with both can read the snapshot. Once copied, it can be pasted on this iPhone for one minute.")
        }
    }

    private var copyButton: some View {
        Button {
            PassphraseClipboard.copy(passphrase)
            withMotion(.control) { feedback.copied() }
            AccessibilityNotification.Announcement("Passphrase copied").post()
        } label: {
            // Both labels keep their room, so nothing moves while "Copied!" is shown.
            ZStack {
                // The section is named "Passphrase", so the short name says enough where the long one would break inside the word.
                Label(dynamicTypeSize.isAccessibilitySize ? "Copy" : "Copy Passphrase", systemImage: "doc.on.doc").opacity(feedback.isShown ? 0 : 1)
                Label("Copied!", systemImage: "checkmark.circle.fill").opacity(feedback.isShown ? 1 : 0)
            }
            .frame(maxWidth: .infinity)
        }
        .disabled(passphrase.isEmpty)
        .accessibilityLabel(feedback.isShown ? "Copied!" : "Copy Passphrase")
        .accessibilityIdentifier("family.copyPassphrase")
    }

    private var regenerateButton: some View {
        Button { passphrase = FamilySharingService.generatePassphrase() } label: {
            Label("Regenerate", systemImage: "arrow.clockwise").frame(maxWidth: .infinity)
        }
        .accessibilityLabel("Regenerate passphrase")
        .accessibilityIdentifier("family.regeneratePassphrase")
    }
}
