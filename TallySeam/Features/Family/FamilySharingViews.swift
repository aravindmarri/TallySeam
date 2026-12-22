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
    @State private var pendingFile: PendingFamilyFile?
    @State private var errorMessage: String?
    private let store = FamilySnapshotStore()

    var body: some View {
        List {
            Section {
                Button { composing = true } label: { Label("Share a Family Snapshot", systemImage: "person.2.badge.key") }
                Button { importing = true } label: { Label("Open a Snapshot", systemImage: "lock.open") }
            } footer: {
                Text("Share a month's totals, spending by category, budgets, bills due soon or savings goals with someone you trust. You choose what goes in. It's sealed with a passphrase using the same encryption as your backups, and you pass the file on yourself. No account and no server. Transactions, merchants, notes and accounts are never included.")
            }
            if !received.isEmpty {
                Section("Shared With You") {
                    ForEach(received) { s in
                        NavigationLink { FamilySnapshotView(snapshot: s) } label: { FamilySnapshotRow(snapshot: s) }
                    }
                    .onDelete { offsets in
                        for i in offsets { store.delete(id: received[i].id) }
                        reload()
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
    }

    private func reload() { received = store.all() }

    private func read(_ result: Result<URL, any Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            if let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > FamilySharingService.maximumFileBytes {
                throw FamilySharingError.tooLarge
            }
            let data = try Data(contentsOf: url)
            guard data.count <= FamilySharingService.maximumFileBytes else { throw FamilySharingError.tooLarge }
            pendingFile = PendingFamilyFile(data: data)
        } catch {
            errorMessage = (error as? FamilySharingError)?.errorDescription ?? "The file couldn't be read."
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
            Text(FamilyText.month(snapshot.monthStart)).font(.headline)
            Text(snapshot.senderName.isEmpty ? "Shared \(FamilyText.day(snapshot.createdAt))" : "From \(snapshot.senderName), \(FamilyText.day(snapshot.createdAt))")
                .font(.footnote).foregroundStyle(.secondary)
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
    @State private var opening = false
    @State private var opened: FamilySnapshot?
    @State private var errorMessage: String?

    var body: some View {
        NavigationStack {
            Group {
                if let opened {
                    FamilySnapshotView(snapshot: opened)
                } else {
                    Form {
                        Section {
                            SecureField("Passphrase", text: $passphrase)
                                .textInputAutocapitalization(.characters)
                                .autocorrectionDisabled()
                                .submitLabel(.go)
                                .onSubmit(open)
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
                        if opening { ProgressView() } else { Button("Open", action: open).disabled(passphrase.isEmpty) }
                    }
                }
            }
        }
    }

    private func open() {
        guard !passphrase.isEmpty, !opening else { return }
        opening = true
        errorMessage = nil
        let data = file.data
        let typed = passphrase
        Task {
            // The key derivation is deliberately slow, so it runs off the main thread.
            let result = await Task.detached(priority: .userInitiated) { () -> Result<FamilySnapshot, FamilySharingError> in
                do { return .success(try FamilySharingService.open(data, passphrase: typed)) } catch let e as FamilySharingError {
                    return .failure(e)
                } catch { return .failure(.notASnapshot) }
            }.value
            opening = false
            switch result {
            case .success(let s):
                do {
                    try FamilySnapshotStore().save(s)
                    opened = s
                } catch {
                    errorMessage = "It opened, but couldn't be kept on this iPhone."
                }
            case .failure(let e):
                errorMessage = e.errorDescription
            }
        }
    }
}

// MARK: Viewing

struct FamilySnapshotView: View {
    let snapshot: FamilySnapshot

    var body: some View {
        let code = snapshot.currencyCode
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(FamilyText.month(snapshot.monthStart)).font(.title2.weight(.bold))
                    Text(snapshot.senderName.isEmpty ? "Shared on \(FamilyText.day(snapshot.createdAt))"
                         : "From \(snapshot.senderName), shared on \(FamilyText.day(snapshot.createdAt))")
                        .font(.subheadline).foregroundStyle(.secondary)
                    if !snapshot.message.isEmpty {
                        Text(snapshot.message).font(.body).padding(.top, 4)
                    }
                }
                .accessibilityElement(children: .combine)
            } footer: {
                Text("Read-only. It isn't added to your own records or totals.")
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
        .navigationTitle("Family Snapshot")
    }

    private func billText(_ b: FamilySnapshot.BillLine, code: String) -> String {
        guard let amount = b.amountMinorUnits else { return FamilyText.day(b.dueDate) }
        return FamilyText.day(b.dueDate) + ", " + amount.money(code)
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
    @State private var monthOffset = 0
    @State private var passphrase = FamilySharingService.generatePassphrase()
    @State private var sealing = false
    @State private var fileURL: URL?
    @State private var errorMessage: String?

    private var calendar: Calendar { app.finance.calendar }
    private var month: Date { calendar.date(byAdding: .month, value: -monthOffset, to: .now) ?? .now }

    var body: some View {
        NavigationStack {
            Form {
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
                Section("From") {
                    TextField("Your name (optional)", text: $options.senderName)
                    TextField("A message (optional)", text: $options.message, axis: .vertical)
                }
                Section {
                    HStack {
                        TextField("Passphrase", text: $passphrase)
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                        Button { passphrase = FamilySharingService.generatePassphrase() } label: { Image(systemName: "arrow.clockwise") }
                            .accessibilityLabel("Make a new passphrase")
                    }
                } header: {
                    Text("Passphrase")
                } footer: {
                    Text("Tell it to them in person or by phone, not in the same message as the file. Anyone with both can read the snapshot.")
                }
                Section {
                    if let fileURL {
                        ShareLink(item: fileURL) { Label("Share the File", systemImage: "square.and.arrow.up") }
                    } else {
                        Button { seal() } label: {
                            if sealing { ProgressView() } else { Label("Create the Sealed File", systemImage: "lock.doc") }
                        }
                        .disabled(sealing || !options.includesSomething || !BackupCrypto.isAcceptable(password: passphrase))
                    }
                    if let errorMessage { Text(errorMessage).foregroundStyle(Theme.expense) }
                }
            }
            .navigationTitle("Share a Snapshot")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } } }
            .onChange(of: options) { _, _ in discardFile() }
            .onChange(of: monthOffset) { _, _ in discardFile() }
            .onChange(of: passphrase) { _, _ in discardFile() }
            .onDisappear { discardFile() }
        }
    }

    /// Removes the sealed file and its private folder, so no shared copy stays in temporary storage.
    private func discardFile() {
        guard let url = fileURL else { return }
        fileURL = nil
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    private func seal() {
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
        let snapshot: FamilySnapshot
        do {
            snapshot = try FamilySharingService.make(options, input: input)
        } catch {
            errorMessage = (error as? FamilySharingError)?.errorDescription ?? "The snapshot couldn't be made."
            return
        }
        let typed = passphrase
        let name = FamilySharingService.fileName(for: snapshot, calendar: calendar)
        sealing = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<URL, FamilySharingError> in
                do {
                    let data = try FamilySharingService.seal(snapshot, passphrase: typed)
                    let folder = FamilySharingService.exportFolder
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let url = folder.appending(path: name)
                    try data.write(to: url, options: [.atomic, .completeFileProtection])
                    return .success(url)
                } catch let e as FamilySharingError {
                    return .failure(e)
                } catch {
                    return .failure(.tooLarge)
                }
            }.value
            sealing = false
            switch result {
            case .success(let url): fileURL = url
            case .failure(let e): errorMessage = e.errorDescription
            }
        }
    }
}
