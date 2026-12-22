import Foundation

// Secure Family Sharing (Momentum Phase 18): optional, local-first, no account and no server.
//
// The sender chooses what goes into a "family snapshot" of one month: totals, spending by category, budgets, bills
// due soon and savings goals. Never a transaction, merchant, note, account, receipt or statement. The snapshot is
// sealed into a file with the same established cryptography as TallySeam backups (PBKDF2-HMAC-SHA256 with 600,000
// iterations and a random salt, then AES-256-GCM with the header authenticated), under its own format tag so a
// snapshot can never be opened as a backup or the other way round. The sender passes the file on however they like
// (AirDrop, Messages, Files) and tells the family member the passphrase separately. The family member opens it in
// TallySeam with that passphrase; it's shown read-only and kept on their iPhone until they delete it.

struct FamilySnapshot: Codable, Equatable, Sendable, Identifiable {
    static let currentVersion = 1
    static let maximumNameLength = 40
    static let maximumMessageLength = 200
    static let maximumLines = 200
    static let maximumTextLength = 60

    struct Totals: Codable, Equatable, Sendable {
        var incomeMinorUnits: Int64
        var spendingMinorUnits: Int64
    }

    struct CategoryLine: Codable, Equatable, Sendable {
        var name: String
        var spentMinorUnits: Int64
    }

    struct BudgetLine: Codable, Equatable, Sendable {
        /// A category name, or "Overall".
        var name: String
        var limitMinorUnits: Int64
        var spentMinorUnits: Int64
    }

    struct BillLine: Codable, Equatable, Sendable {
        var title: String
        var dueDate: Date
        var amountMinorUnits: Int64?
    }

    struct GoalLine: Codable, Equatable, Sendable {
        var title: String
        var savedMinorUnits: Int64
        var targetMinorUnits: Int64
        var currencyCode: String
    }

    var version = FamilySnapshot.currentVersion
    var id: UUID
    var createdAt: Date
    var senderName: String
    var message: String
    var currencyCode: String
    /// The first moment of the month it covers, in the sender's calendar.
    var monthStart: Date
    var totals: Totals?
    var categories: [CategoryLine]?
    var budgets: [BudgetLine]?
    var bills: [BillLine]?
    var goals: [GoalLine]?
}

struct FamilyShareOptions: Equatable, Sendable {
    var includeTotals = true
    var includeCategories = true
    var includeBudgets = false
    var includeBills = false
    var includeGoals = false
    var senderName = ""
    var message = ""

    var includesSomething: Bool { includeTotals || includeCategories || includeBudgets || includeBills || includeGoals }
}

struct FamilyBudgetInput: Equatable, Sendable {
    var categoryId: UUID?
    var amountMinorUnits: Int64
    var currencyCode: String
    var effectiveStartMonth: Date
    var isActive: Bool
}

struct FamilyBillInput: Equatable, Sendable {
    var title: String
    var dueDate: Date
    var amountMinorUnits: Int64?
    var currencyCode: String
    var isActive: Bool
}

struct FamilyShareInput: Sendable {
    var records: [TransactionRecord]
    /// The same month as budgets count it (`ReportingMode.cashPlan`). nil uses `records`.
    var budgetRecords: [TransactionRecord]? = nil
    var categoryNames: [UUID: String]
    var budgets: [FamilyBudgetInput]
    var bills: [FamilyBillInput]
    var goals: [GoalProgress]
    var currencyCode: String
    var month: Date
    var now: Date
    var calendar: Calendar
}

enum FamilySharingError: Error, Equatable, LocalizedError {
    case nothingChosen, weakPassphrase, notASnapshot, wrongPassphraseOrDamaged, newerVersion, tooLarge, invalidContents

    var errorDescription: String? {
        switch self {
        case .nothingChosen: "Choose at least one thing to share."
        case .weakPassphrase: "Use a passphrase of at least \(BackupCrypto.minimumPasswordLength) characters, or the one TallySeam made."
        case .notASnapshot: "This isn't a TallySeam family snapshot."
        case .wrongPassphraseOrDamaged: "The passphrase doesn't match, or the file is damaged."
        case .newerVersion: "This snapshot was made by a newer version of TallySeam. Update TallySeam to open it."
        case .tooLarge: "This file is too large to be a family snapshot."
        case .invalidContents: "This snapshot holds something TallySeam would never write, so it wasn't opened."
        }
    }
}

enum FamilySharingService {
    static let format = "TallySeam-Family"
    static let maximumFileBytes = 256 * 1024
    static let fileExtension = "tallyfamily"
    /// Bills due within this many days of making the snapshot.
    static let billWindowDays = 30

    // MARK: Making

    static func make(_ options: FamilyShareOptions, input: FamilyShareInput, id: UUID = UUID()) throws -> FamilySnapshot {
        guard options.includesSomething else { throw FamilySharingError.nothingChosen }
        let calendar = input.calendar
        let month = calendar.monthRange(containing: input.month)
        let code = input.currencyCode
        var s = FamilySnapshot(id: id, createdAt: input.now, senderName: clip(options.senderName, FamilySnapshot.maximumNameLength),
                               message: clip(options.message, FamilySnapshot.maximumMessageLength), currencyCode: code,
                               monthStart: month.start)
        let inMonth = input.records.filter {
            $0.currencyCode == code && month.contains($0.reportingDate(in: calendar))
        }
        if options.includeTotals {
            var income: Int64 = 0
            var spending: Int64 = 0
            for r in inMonth {
                switch r.transactionType {
                case .income: income = income.addingClamped(r.clampedSignedMinorUnits)
                case .expense: spending = spending.addingClamped(r.clampedSignedMinorUnits)
                case .transfer, .adjustment: break
                }
            }
            s.totals = FamilySnapshot.Totals(incomeMinorUnits: income, spendingMinorUnits: spending)
        }
        var byCategory: [UUID?: Int64] = [:]
        for r in inMonth where r.transactionType == .expense {
            byCategory[r.categoryId] = (byCategory[r.categoryId] ?? 0).addingClamped(r.clampedSignedMinorUnits)
        }
        if options.includeCategories {
            s.categories = byCategory.compactMap { id, total -> FamilySnapshot.CategoryLine? in
                guard total != 0 else { return nil }
                return FamilySnapshot.CategoryLine(name: clip(id.flatMap { input.categoryNames[$0] } ?? "Uncategorised",
                                                              FamilySnapshot.maximumTextLength), spentMinorUnits: total)
            }
            .sorted { $0.spentMinorUnits != $1.spentMinorUnits ? $0.spentMinorUnits > $1.spentMinorUnits : $0.name < $1.name }
            .prefix(FamilySnapshot.maximumLines).map { $0 }
        }
        if options.includeBudgets {
            // The budget in effect for the month for each category (the latest that started by then).
            var current: [UUID?: FamilyBudgetInput] = [:]
            for b in input.budgets where b.isActive && b.currencyCode == code && b.effectiveStartMonth < month.end {
                if let existing = current[b.categoryId], existing.effectiveStartMonth >= b.effectiveStartMonth { continue }
                current[b.categoryId] = b
            }
            // Budgets count what left the plan, the same as the Budgets screen: a loan payment counts in full.
            var budgeted: [UUID?: Int64] = [:]
            for r in input.budgetRecords ?? input.records where r.transactionType == .expense && r.currencyCode == code
                && month.contains(r.reportingDate(in: calendar)) {
                budgeted[r.categoryId] = (budgeted[r.categoryId] ?? 0).addingClamped(r.clampedSignedMinorUnits)
            }
            let total = budgeted.values.reduce(Int64(0)) { $0.addingClamped($1) }
            s.budgets = current.compactMap { id, b -> FamilySnapshot.BudgetLine? in
                let name = id == nil ? "Overall" : id.flatMap { input.categoryNames[$0] }
                guard let name else { return nil }
                return FamilySnapshot.BudgetLine(name: clip(name, FamilySnapshot.maximumTextLength), limitMinorUnits: b.amountMinorUnits,
                                                 spentMinorUnits: id == nil ? total : (budgeted[id] ?? 0))
            }
            .sorted { ($0.name == "Overall" ? 0 : 1, $0.name) < ($1.name == "Overall" ? 0 : 1, $1.name) }
            .prefix(FamilySnapshot.maximumLines).map { $0 }
        }
        if options.includeBills {
            let start = calendar.startOfDay(for: input.now)
            let end = calendar.date(byAdding: .day, value: billWindowDays + 1, to: start) ?? start
            s.bills = input.bills.filter { $0.isActive && $0.currencyCode == code && $0.dueDate >= start && $0.dueDate < end }
                .sorted { $0.dueDate != $1.dueDate ? $0.dueDate < $1.dueDate : $0.title < $1.title }
                .prefix(FamilySnapshot.maximumLines)
                .map { FamilySnapshot.BillLine(title: clip($0.title, FamilySnapshot.maximumTextLength), dueDate: $0.dueDate,
                                               amountMinorUnits: $0.amountMinorUnits) }
        }
        if options.includeGoals {
            s.goals = input.goals.filter { $0.goal.archivedAt == nil }
                .prefix(FamilySnapshot.maximumLines)
                .map { FamilySnapshot.GoalLine(title: clip($0.goal.title, FamilySnapshot.maximumTextLength), savedMinorUnits: $0.savedMinorUnits,
                                               targetMinorUnits: $0.goal.targetMinorUnits, currencyCode: $0.goal.currencyCode) }
        }
        try validate(s)
        return s
    }

    // MARK: Checking

    /// Refuses anything TallySeam would never write: unknown versions, long text, too many lines, impossible amounts.
    static func validate(_ s: FamilySnapshot) throws {
        guard s.version <= FamilySnapshot.currentVersion else { throw FamilySharingError.newerVersion }
        guard s.version >= 1 else { throw FamilySharingError.invalidContents }
        let limit = CurrencyMath.maximumMinorUnits
        func amount(_ v: Int64, allowNegative: Bool = true) -> Bool { allowNegative ? (-limit...limit).contains(v) : (0...limit).contains(v) }
        func text(_ t: String, _ max: Int = FamilySnapshot.maximumTextLength) -> Bool { t.count <= max && !t.contains(where: \.isNewline) }
        func code(_ c: String) -> Bool { c.count == 3 && c.allSatisfy { $0.isASCII && $0.isUppercase } }
        func lines(_ n: Int?) -> Bool { (n ?? 0) <= FamilySnapshot.maximumLines }
        guard code(s.currencyCode), text(s.senderName, FamilySnapshot.maximumNameLength),
              s.message.count <= FamilySnapshot.maximumMessageLength,
              lines(s.categories?.count), lines(s.budgets?.count), lines(s.bills?.count), lines(s.goals?.count),
              s.totals.map({ amount($0.incomeMinorUnits) && amount($0.spendingMinorUnits) }) ?? true,
              (s.categories ?? []).allSatisfy({ text($0.name) && amount($0.spentMinorUnits) }),
              (s.budgets ?? []).allSatisfy({ text($0.name) && amount($0.limitMinorUnits, allowNegative: false) && amount($0.spentMinorUnits) }),
              (s.bills ?? []).allSatisfy({ text($0.title) && ($0.amountMinorUnits.map { amount($0, allowNegative: false) } ?? true) }),
              (s.goals ?? []).allSatisfy({ text($0.title) && code($0.currencyCode) && amount($0.savedMinorUnits)
                  && amount($0.targetMinorUnits, allowNegative: false) })
        else { throw FamilySharingError.invalidContents }
    }

    // MARK: Sealing and opening

    /// Where a sealed file waits to be shared. Emptied when TallySeam starts, in case it was closed while sharing.
    static var exportFolder: URL { FileManager.default.temporaryDirectory.appending(path: "FamilySnapshot", directoryHint: .isDirectory) }
    static func removeTemporaryFiles() { try? FileManager.default.removeItem(at: exportFolder) }

    static func seal(_ snapshot: FamilySnapshot, passphrase: String, iterations: Int = BackupCrypto.defaultIterations) throws -> Data {
        guard BackupCrypto.isAcceptable(password: passphrase) else { throw FamilySharingError.weakPassphrase }
        try validate(snapshot)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        encoder.outputFormatting = [.sortedKeys]
        do {
            return try BackupCrypto.encrypt(try encoder.encode(snapshot), password: passphrase, iterations: iterations, format: format,
                                            maximumBytes: maximumFileBytes)
        } catch BackupError.exportTooLarge {
            throw FamilySharingError.tooLarge
        }
    }

    static func open(_ file: Data, passphrase: String) throws -> FamilySnapshot {
        guard file.count <= maximumFileBytes else { throw FamilySharingError.tooLarge }
        let plaintext: Data
        do {
            plaintext = try BackupCrypto.decrypt(file, password: passphrase, formats: [format])
        } catch BackupError.wrongPasswordOrDamaged {
            throw FamilySharingError.wrongPassphraseOrDamaged
        } catch BackupError.unsupportedVersion {
            throw FamilySharingError.newerVersion
        } catch {
            throw FamilySharingError.notASnapshot
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        guard let snapshot = try? decoder.decode(FamilySnapshot.self, from: plaintext) else { throw FamilySharingError.invalidContents }
        try validate(snapshot)
        return snapshot
    }

    /// A random passphrase to read out or write down: 5 groups of 4 letters and digits that can't be confused
    /// (no 0/O, 1/I/L), about 100 bits, from the system's secure random generator.
    static func generatePassphrase() -> String {
        let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
        // The system generator is cryptographically secure on Apple platforms, and `random(in:using:)` is unbiased.
        var rng = SystemRandomNumberGenerator()
        let chars = (0..<20).map { _ in alphabet[Int.random(in: 0..<alphabet.count, using: &rng)] }
        return stride(from: 0, to: 20, by: 4).map { String(chars[$0..<$0 + 4]) }.joined(separator: "-")
    }

    static func fileName(for s: FamilySnapshot, calendar: Calendar) -> String {
        var style = Date.FormatStyle.dateTime.year().month(.twoDigits)
        style.calendar = calendar
        style.timeZone = calendar.timeZone
        let month = s.monthStart.formatted(style).replacingOccurrences(of: "/", with: "-")
        return "TallySeam Family \(month).\(fileExtension)"
    }

    private static func clip(_ text: String, _ max: Int) -> String {
        String(text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines).prefix(max))
    }
}

// MARK: Keeping received snapshots

/// Snapshots the user opened, kept in Application Support with complete file protection (readable only while the
/// iPhone is unlocked). Not in backups: the sender can always share again. Delete All Data removes them.
struct FamilySnapshotStore: Sendable {
    static let maximumKept = 50

    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "FamilySnapshots", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    func all() -> [FamilySnapshot] {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return files.filter { $0.pathExtension == "json" }.compactMap { url in
            guard let data = try? Data(contentsOf: url), data.count <= FamilySharingService.maximumFileBytes,
                  let s = try? decoder.decode(FamilySnapshot.self, from: data), (try? FamilySharingService.validate(s)) != nil else { return nil }
            return s
        }
        .sorted { $0.createdAt > $1.createdAt }
    }

    /// Keeps a snapshot. Opening the same one again replaces it. The oldest goes when more than `maximumKept`.
    func save(_ snapshot: FamilySnapshot) throws {
        try FamilySharingService.validate(snapshot)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.protectionKey: FileProtectionType.complete])
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode(snapshot).write(to: url(for: snapshot.id), options: [.atomic, .completeFileProtection])
        let kept = all()
        for old in kept.dropFirst(Self.maximumKept) { delete(id: old.id) }
    }

    func delete(id: UUID) {
        try? FileManager.default.removeItem(at: url(for: id))
    }

    func deleteAll() {
        try? FileManager.default.removeItem(at: folder)
    }

    private func url(for id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }
}
