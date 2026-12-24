import SwiftUI
import SwiftData
import UniformTypeIdentifiers

/// App lock toggle. Turning it on or off requires the owner to authenticate.
struct SecuritySection: View {
    @Environment(AppContainer.self) private var app
    @Bindable var settings: AppSettings
    @State private var message: String?

    init(settings: AppSettings) { self.settings = settings }

    var body: some View {
        Section {
            Toggle(isOn: Binding(get: { settings.requireBiometricUnlock }, set: { change(to: $0) })) {
                Label("Require \(app.lock.biometryName)", systemImage: "lock")
            }
            .disabled(!app.lock.isAvailable)
        } header: {
            Text("Security")
        } footer: {
            Text(app.lock.isAvailable
                 ? "Locks the app when you leave it, so an entry you haven't saved is cleared. The app is always hidden in the app switcher."
                 : "Set up a passcode in the iPhone Settings app to use the app lock.")
        }
        .alert("App Lock", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(message ?? "") }
    }

    private func change(to enabled: Bool) {
        Task {
            if await app.lock.confirmChange() {
                settings.requireBiometricUnlock = enabled
                // Saved now, so closing the app at once can't lose the choice.
                do { try settings.modelContext?.saveOrRollBack() } catch { message = error.localizedDescription }
                // Widgets follow at once: with the lock on they may not keep a figure for another second.
                TallyGlanceWriter.refresh(app: app)
            } else {
                message = "The setting wasn't changed because authentication didn't succeed."
            }
        }
    }
}

/// An encrypted backup file handed to the system file exporter. The file is binary (not JSON),
/// so it is saved as plain data; import still accepts older `.json` backups.
struct BackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.data] }
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let d = configuration.file.regularFileContents else { throw BackupError.notABackup }
        data = d
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// A decoded backup and what restoring it would change.
private struct OpenedBackup: Sendable {
    var payload: BackupPayload
    var preflight: BackupRestorePreflight
}

struct DataManagementView: View {
    private enum PasswordPurpose: Identifiable {
        case export, importFile(Data)
        var id: String { if case .export = self { "export" } else { "import" } }
    }

    @Environment(AppContainer.self) private var app
    @Query private var receipts: [Receipt]
    @Query private var transactions: [MoneyTransaction]
    @State private var passwordPurpose: PasswordPurpose?
    @State private var exportDocument: BackupDocument?
    /// Receipts in the last export whose image file couldn't be found.
    @State private var exportMissingImages = 0
    @State private var exportIsRestorable = true
    @State private var showImporter = false
    /// Kept in the container, so nothing interrupts the work after this screen is left either.
    private var working: Bool {
        get { app.isWorkingOnData }
        nonmutating set { app.isWorkingOnData = newValue }
    }
    @State private var resultMessage: String?
    /// What Delete All Data had to leave behind, until trying again removed it.
    @State private var incompleteDeletion: DeleteAllDataResult?
    /// A backup with amounts above the limit, waiting for the user to confirm the restore.
    @State private var pendingRestore: OpenedBackup?
    @State private var confirmReceiptCleanup = false
    @State private var showDeleteAll = false
    @State private var confirmDeleteStatements = false
    @Query private var savedStatements: [ImportedStatement]
    @State private var csvExport: CSVDocument?
    @State private var showCSVImporter = false
    @State private var csvImport: CSVImportRequest?

    /// Reviewed receipts no transaction points to. Receipts saved for later are Financial Inbox items and
    /// are never counted or deleted here (the same rule as `BackupService.unattachedReceipts`).
    private var unattachedCount: Int {
        let used = Set(transactions.compactMap(\.receiptId))
        let pending = ReceiptReviewStatus.pending.rawValue
        return receipts.filter { !used.contains($0.id) && $0.reviewStatusRaw != pending }.count
    }

    var body: some View {
        BrandList {
            backupSection
            csvSection
            Section {
                LabeledContent("Unattached receipts", value: "\(unattachedCount)")
                Button("Delete Unattached Receipts", role: .destructive) { confirmReceiptCleanup = true }
                    .disabled(unattachedCount == 0)
            } header: {
                Text("Receipts")
            } footer: {
                Text("Receipts whose transaction was deleted. Their images still take up space on this iPhone.")
            }
            Section {
                LabeledContent("Saved statements", value: "\(savedStatements.count)")
                Button("Delete Saved Statements", role: .destructive) { confirmDeleteStatements = true }
                    .disabled(savedStatements.isEmpty)
            } header: {
                Text("Statements")
            } footer: {
                Text("Removes imported statements, their lines and match suggestions. Your transactions stay, including ones added from statements; they just show as not verified.")
            }
            Section {
                Button("Delete All Data", role: .destructive) { showDeleteAll = true }
            } footer: {
                Text("Permanently erases everything you recorded in TallySeam on this iPhone, including transactions, receipts, bills, budgets, loans and debts, splits, investments and goals.")
            }
        }
        .brandScreen()
        .navigationTitle("Backup & Data")
        .disabled(working)
        .overlay { if working { ProgressView("Working…").padding().background(.regularMaterial, in: .tally(Radius.field)) } }
        .sheet(item: $passwordPurpose) { purpose in
            switch purpose {
            case .export: BackupPasswordView(isExport: true) { password in export(password: password) }
            case .importFile(let data): BackupPasswordView(isExport: false) { password in importBackup(data, password: password) }
            }
        }
        .fileExporter(isPresented: Binding(get: { exportDocument != nil }, set: { if !$0 { exportDocument = nil } }),
                      document: exportDocument, contentType: .data, defaultFilename: Self.defaultFilename()) { result in
            if case .failure(let error) = result { resultMessage = error.localizedDescription }
            else {
                // Only a saved encrypted backup counts toward Data Guardian (never a cancelled export or a CSV).
                app.achievements.didExportEncryptedBackup(now: .now, calendar: app.finance.calendar)
                var message = "Backup saved. Keep the password safe: without it the backup can't be opened."
                if exportMissingImages > 0 {
                    message += "\n\n\(exportMissingImages) receipt image(s) couldn't be found on this iPhone, so they aren't in the backup."
                }
                if !exportIsRestorable {
                    message = "The backup was saved, but TallySeam found a record in it that it can't import, so don't rely on it. Keep your data on this iPhone, export your transactions as CSV too, and contact support from Settings > About."
                }
                resultMessage = message
            }
            exportDocument = nil
        }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json, .data]) { result in readImport(result) }
        .alert("Delete \(unattachedCount) unattached receipts?", isPresented: $confirmReceiptCleanup) {
            Button("Delete Receipts", role: .destructive) { run {
                let n = try app.backup.deleteUnattachedReceipts()
                return "Deleted \(n) receipts."
            } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This can't be undone. Transactions are not affected.") }
        .background {
            // A second exporter and importer on the same view conflict, so these live on a background view.
            Color.clear
                .fileExporter(isPresented: Binding(get: { csvExport != nil }, set: { if !$0 { csvExport = nil } }),
                              document: csvExport, contentType: .commaSeparatedText, defaultFilename: Self.csvFilename()) { result in
                    if case .failure(let error) = result { resultMessage = error.localizedDescription }
                    else { resultMessage = "Transactions exported. The CSV file isn't encrypted: store it somewhere private." }
                    csvExport = nil
                }
                .fileImporter(isPresented: $showCSVImporter, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .data]) { result in
                    readCSV(result)
                }
        }
        .sheet(item: $csvImport) { request in
            CSVImportView(table: request.table) { message in resultMessage = message }
        }
        .alert("Delete \(savedStatements.count) saved statements?", isPresented: $confirmDeleteStatements) {
            Button("Delete Statements", role: .destructive) { run {
                let n = try app.statements.deleteAllStatementData()
                return "Deleted \(n) statements. Your transactions were kept."
            } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("This can't be undone. Transactions are not affected.") }
        .sheet(isPresented: $showDeleteAll) {
            DeleteAllDataView { run {
                var result = try app.backup.deleteAllData()
                app.importCenter.clear()
                app.inboxDismissals.removeAll()
                CSVMappingStore().removeAll()
                app.catchUp.reset()
                app.achievements.reset()
                app.screenshots.clear()
                // Phase 10: Tally Tap's switch, default currency and card names, and anything waiting in memory.
                TallyTapSettings().removeAll()
                // Phase 11: daily allowance choices (carry-over, bills, Home card).
                AllowancePreferences().reset()
                // The weekly goal of Tally Rings and how many days apart a statement line may be from its transaction.
                UserDefaults.standard.removeObject(forKey: TallyRingsPreferences.weeklyGoalKey)
                UserDefaults.standard.removeObject(forKey: ReconciliationPreferences.windowKey)
                DisplayPrivacy().reset()
                // Apple Watch: its choices, the payments from it still waiting here, and the date before which nothing
                // noted on a watch is taken any more. Before the glance is erased, so the watch learns of it with that.
                WatchPreferences().eraseEverything(now: .now)
                // Files shared with TallySeam that were still waiting, payments from Tally Tap and the watch, and the
                // widgets' copy.
                result.remainingWaitingFiles = !removeWaitingFiles()
                WidgetPreferences().reset()
                AppShortcutRouter.shared.reset()
                // Smart Check-Ins: its choices, learned times and what was asked about.
                app.engagement.eraseEverything()
                // Personalization: the name, the goals and Home's list, and what was learned about statements.
                UserProfile().reset()
                PersonalizationStore().reset()
                app.statementFollowUps.erase()
                app.closeSetup()
                for feature in IntelligenceFeature.allCases { UserDefaults.standard.removeObject(forKey: feature.preferenceKey) }
                // Phase 18: family snapshots shared with this iPhone.
                result.remainingFamilyFiles = Self.removeFamilySnapshots()
                if result.canTryAgain {
                    incompleteDeletion = result
                    return nil
                }
                return result.message
            } }
        }
        .alert("Not Everything Was Deleted", isPresented: Binding(get: { incompleteDeletion != nil }, set: { if !$0 { incompleteDeletion = nil } }),
               presenting: incompleteDeletion) { result in
            Button("Try Again") { finishDeleting(result) }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.message) }
        .alert("Amounts Above the Limit", isPresented: Binding(get: { pendingRestore != nil }, set: { if !$0 { pendingRestore = nil } }),
               presenting: pendingRestore) { pending in
            Button("Restore at Limit") { Task { await restoreBackup(pending.payload, allowingLimitedAmounts: true) } }
            Button("Cancel", role: .cancel) {}
        } message: { pending in
            Text(Self.limitConfirmationMessage(pending.preflight))
        }
        .alert("Backup & Data", isPresented: Binding(get: { resultMessage != nil }, set: { if !$0 { resultMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(resultMessage ?? "") }
    }

    private var backupSection: some View {
        Section {
            Button { passwordPurpose = .export } label: { Label("Export Encrypted Backup", systemImage: "square.and.arrow.up") }
            Button { showImporter = true } label: { Label("Import Backup", systemImage: "square.and.arrow.down") }
        } header: {
            Text("Backup")
        } footer: {
            Text("Backups are encrypted with your password (AES-256-GCM) and include receipt images. You choose where the file is saved. Importing only adds items that aren't already on this iPhone. Settings such as currency, appearance, app lock and reminders aren't in the backup.")
        }
    }

    private var csvSection: some View {
        Section {
            Button { exportCSV() } label: { Label("Export Transactions (CSV)", systemImage: "tablecells") }
                .disabled(transactions.isEmpty)
            Button { showCSVImporter = true } label: { Label("Import Bank Statement (CSV)", systemImage: "doc.text") }
        } header: {
            Text("Spreadsheet")
        } footer: {
            Text("CSV files open in Excel, Numbers and Google Sheets. They aren't encrypted and don't include receipt images. Importing shows every row first and skips transactions that are already in the app.")
        }
    }

    nonisolated static func csvFilename(now: Date = .now, timeZone: TimeZone = .current) -> String {
        "TallySeam-Transactions-\(fileDate(now, timeZone: timeZone))"
    }

    /// The date in a file name, as year-month-day on the user's own calendar day.
    nonisolated static func fileDate(_ date: Date, timeZone: TimeZone) -> String {
        date.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
    }

    private func exportCSV() {
        do {
            let categories = try app.persistence.context.fetch(FetchDescriptor<SpendingCategory>())
            let methods = try app.persistence.context.fetch(FetchDescriptor<PaymentMethod>())
            let records = try app.transactions.allRecords()
            let categoryNames = Dictionary(categories.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            let paymentMethodNames = Dictionary(methods.map { ($0.id, $0.name) }, uniquingKeysWith: { a, _ in a })
            working = true
            Task {
                // The file text is built from plain records off the main actor.
                let text = await Task.detached(priority: .userInitiated) {
                    CSVTransactionExporter.csv(records: records, categoryNames: categoryNames,
                                               paymentMethodNames: paymentMethodNames, calendar: .current)
                }.value
                working = false
                csvExport = CSVDocument(text: text)
            }
        } catch {
            resultMessage = error.localizedDescription
        }
    }

    private func readCSV(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            resultMessage = error.localizedDescription
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            working = true
            Task {
                // Read and parsed off the main actor; access to the file ends once it has been read.
                let read = await Task.detached(priority: .userInitiated) { () -> Result<CSVTable, any Error> in
                    do {
                        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                        guard size <= CSVParser.maximumFileBytes else { throw CSVError.tooLarge }
                        return .success(try CSVParser.parse(try CSVParser.decode(try Data(contentsOf: url))))
                    } catch {
                        return .failure(error)
                    }
                }.value
                if scoped { url.stopAccessingSecurityScopedResource() }
                working = false
                switch read {
                case .success(let table): csvImport = CSVImportRequest(table: table)
                case .failure(let error): resultMessage = error.localizedDescription
                }
            }
        }
    }

    nonisolated static func defaultFilename(now: Date = .now, timeZone: TimeZone = .current) -> String {
        "TallySeam-Backup-\(fileDate(now, timeZone: timeZone))"
    }

    /// How many family snapshots are still there after trying to remove them all.
    static func removeFamilySnapshots(from store: FamilySnapshotStore = FamilySnapshotStore()) -> Int {
        do {
            try store.deleteAll()
            return 0
        } catch {
            return (error as? FamilySnapshotStore.NotRemoved)?.files ?? 1
        }
    }

    /// False when any of them is still there. All of them are tried.
    private func removeWaitingFiles() -> Bool {
        [app.sharedItems.erase(), app.paymentCaptures.reset(), WatchCaptureCenter.shared.reset(), TallyGlanceWriter.erase()].allSatisfy { $0 }
    }

    private func finishDeleting(_ before: DeleteAllDataResult) {
        var result = before
        result.remainingFamilyFiles = Self.removeFamilySnapshots()
        result.remainingWaitingFiles = !removeWaitingFiles()
        // After the alert that asked has closed, or it would close the next one too.
        Task {
            if result.canTryAgain { incompleteDeletion = result } else { resultMessage = result.message }
        }
    }

    private func run(_ action: () throws -> String?) {
        do { resultMessage = try action() } catch { resultMessage = error.localizedDescription }
    }

    private func export(password: String) {
        working = true
        do {
            let job = try app.backup.makeExportJob()
            Task {
                // Receipt images are read, and the backup encoded and encrypted, off the main actor.
                let result = await Task.detached(priority: .userInitiated) {
                    Result { try job.makeFile(password: password) }
                }.value
                working = false
                switch result {
                case .success(let file):
                    exportMissingImages = file.missingImages
                    exportIsRestorable = file.isRestorable
                    exportDocument = BackupDocument(data: file.data)
                case .failure(let error): resultMessage = error.localizedDescription
                }
            }
        } catch {
            working = false
            resultMessage = error.localizedDescription
        }
    }

    private func readImport(_ result: Result<URL, Error>) {
        switch result {
        case .failure(let error):
            resultMessage = error.localizedDescription
        case .success(let url):
            let scoped = url.startAccessingSecurityScopedResource()
            working = true
            Task {
                // Read off the main actor; access to the file ends once it has been read.
                let read = await Task.detached(priority: .userInitiated) {
                    Result { try BackupCrypto.readFile(at: url) }
                }.value
                if scoped { url.stopAccessingSecurityScopedResource() }
                working = false
                switch read {
                case .success(let data): passwordPurpose = .importFile(data)
                case .failure(let error): resultMessage = error.localizedDescription
                }
            }
        }
    }

    private func importBackup(_ file: Data, password: String) {
        working = true
        Task {
            // Decrypted, decoded and checked off the main actor. Nothing is written yet.
            let opened = await Task.detached(priority: .userInitiated) { () -> Result<OpenedBackup, any Error> in
                do {
                    let payload = try BackupService.decode(try BackupCrypto.decrypt(file, password: password))
                    let preflight = try BackupService.restorePreflight(for: payload)
                    return .success(OpenedBackup(payload: payload, preflight: preflight))
                } catch {
                    return .failure(error)
                }
            }.value
            switch opened {
            case .success(let backup):
                if backup.preflight.needsConfirmation {
                    // Amounts are changed only after the user confirms. Cancel imports nothing.
                    working = false
                    pendingRestore = backup
                } else {
                    await restoreBackup(backup.payload, allowingLimitedAmounts: false)
                }
            case .failure(let error):
                working = false
                resultMessage = error.localizedDescription
            }
        }
    }

    /// The restore itself runs on the main actor. The progress overlay is shown first and given a
    /// moment to draw, and stays up until the restore finishes.
    private func restoreBackup(_ payload: BackupPayload, allowingLimitedAmounts: Bool) async {
        working = true
        defer { working = false }
        try? await Task.sleep(for: .milliseconds(50))
        do {
            // Achievements found from restored records are saved as restored, without celebrations.
            app.achievements.prepareForRestore()
            let summary = try app.backup.restore(payload, allowingLimitedAmounts: allowingLimitedAmounts)
            resultMessage = Self.summaryMessage(summary)
        } catch {
            resultMessage = error.localizedDescription
        }
    }

    /// The question asked before a backup with amounts above the limit is restored.
    static func limitConfirmationMessage(_ preflight: BackupRestorePreflight) -> String {
        let count = preflight.limitedAmounts
        let amounts: String = count == 1 ? "1 amount in this backup is" : "\(count) amounts in this backup are"
        let restored: String = count == 1 ? "It will be restored" : "They will be restored"
        return "\(amounts) larger than the largest amount TallySeam accepts (100,000,000,000.00 in a currency with two decimal places). "
            + "\(restored) at that limit. Choose Cancel to import nothing."
    }

    /// The message shown after a restore.
    static func summaryMessage(_ s: ImportSummary) -> String {
        var lines: [String] = ["Added \(s.transactionsAdded) transactions, \(s.receiptsAdded) receipts, \(s.billsAdded) bills, \(s.budgetsAdded) budgets, \(s.paymentMethodsAdded) payment methods and \(s.categoriesAdded) categories."]
        if s.transactionsSkipped > 0 { lines.append("\(s.transactionsSkipped) transactions were already on this iPhone and were skipped.") }
        if s.statementsAdded > 0 { lines.append("Restored \(s.statementsAdded.counted("saved statement")) with their matches.") }
        if s.statementsSkipped > 0 { lines.append("Skipped \(s.statementsSkipped.counted("saved statement")) already on this iPhone.") }
        if s.budgetsPaused > 0 { lines.append("\(s.budgetsPaused) budgets were added as paused because a matching budget already exists.") }
        if s.investmentsAdded > 0 || s.snapshotsAdded > 0 {
            lines.append("Added \(s.investmentsAdded) investments and \(s.snapshotsAdded) monthly snapshots.")
        }
        if s.snapshotsSkipped > 0 {
            lines.append("\(s.snapshotsSkipped) monthly snapshots were skipped because this iPhone already has them or has one for the same month.")
        }
        if s.splitPeopleAdded > 0 || s.splitSharesAdded > 0 || s.settleUpEntriesAdded > 0 {
            lines.append("Added \(s.splitPeopleAdded) people, \(s.splitSharesAdded) split shares and \(s.settleUpEntriesAdded) settle-up entries.")
        }
        if s.subscriptionTypesAdded > 0 { lines.append("Added \(s.subscriptionTypesAdded) subscription types.") }
        if s.loansAdded > 0 || s.loanPaymentsAdded > 0 || s.personalDebtsAdded > 0 || s.purposesAdded > 0 {
            lines.append("Added \(s.loansAdded) loans, \(s.loanPaymentsAdded) loan payments, \(s.personalDebtsAdded) records of money lent or borrowed and \(s.purposesAdded) transaction purposes.")
        }
        if s.liabilityItemsSkipped > 0 {
            lines.append("\(s.liabilityItemsSkipped) loan, debt or purpose records were not added because they were already on this iPhone or belong to a record that was. Nothing already here was changed.")
        }
        if s.loansMissingPayments > 0 {
            let loans = s.loansMissingPayments == 1 ? "1 loan" : "\(s.loansMissingPayments) loans"
            lines.append("\(loans) came back without some payments, because those transactions were already on this iPhone. Check the balance in Loans & Debts and link the payments again.")
        }
        if s.receiptImagesSkipped > 0 {
            lines.append("\(s.receiptImagesSkipped) receipt images weren't restored because they weren't normal receipt photos or were too large. Those receipts show no image.")
        }
        if s.textFieldsShortened > 0 { lines.append("\(s.textFieldsShortened) very long text fields were shortened to fit.") }
        if s.amountsLimited > 0 {
            lines.append("\(s.amountsLimited) amounts in this backup were above the largest amount TallySeam accepts. They were restored at that limit where they were added.")
        }
        return lines.joined(separator: "\n\n")
    }
}

struct BackupPasswordView: View {
    @Environment(\.dismiss) private var dismiss
    let isExport: Bool
    let onSubmit: (String) -> Void
    @State private var password = ""
    @State private var confirmation = ""

    init(isExport: Bool, onSubmit: @escaping (String) -> Void) {
        self.isExport = isExport
        self.onSubmit = onSubmit
    }

    private var valid: Bool {
        isExport ? BackupCrypto.isAcceptable(password: password) && password == confirmation : !password.isEmpty
    }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    SecureField("Password", text: $password).textContentType(isExport ? .newPassword : .password)
                    if isExport { SecureField("Confirm password", text: $confirmation).textContentType(.newPassword) }
                } footer: {
                    Text(isExport
                         ? "At least \(BackupCrypto.minimumPasswordLength) characters. The password can't be recovered: if you forget it, the backup can't be opened."
                         : "Enter the password used when the backup was made.")
                }
                if isExport, !confirmation.isEmpty, password != confirmation {
                    Text("The passwords don't match.").foregroundStyle(Theme.warning)
                }
            }
            .brandScreen()
            .navigationTitle(isExport ? "Encrypt Backup" : "Open Backup")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(isExport ? "Export" : "Import") {
                        let p = password
                        dismiss()
                        onSubmit(p)
                    }
                    .disabled(!valid)
                }
            }
        }
    }
}

/// Requires typing DELETE before erasing everything.
struct DeleteAllDataView: View {
    @Environment(\.dismiss) private var dismiss
    let onConfirm: () -> Void
    @State private var typed = ""

    init(onConfirm: @escaping () -> Void) { self.onConfirm = onConfirm }

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    Text("This permanently erases everything you recorded: transactions, receipts and their images, bills, budgets, loans, money lent and borrowed, splits, investments, monthly check-ins, savings goals, statements, inbox drafts, shared files still waiting, payment methods and custom categories. It also resets currency, appearance, hidden amounts and your other choices, including those for widgets and Apple Watch. The app lock and your reminder and suggestion settings stay as they are. It can't be undone.")
                    Text("Export a backup first if you might need this data again.").foregroundStyle(Theme.textSecondary)
                }
                Section("Type DELETE to confirm") {
                    TextField("DELETE", text: $typed)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                }
                Section {
                    Button("Delete All Data", role: .destructive) {
                        dismiss()
                        onConfirm()
                    }
                    .disabled(typed != "DELETE")
                }
            }
            .brandScreen()
            .navigationTitle("Delete All Data")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
