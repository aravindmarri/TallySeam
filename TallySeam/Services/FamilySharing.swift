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

    /// The month and the due days as the sender sees them, whatever time zone the snapshot is opened in. `monthStart` is
    /// the sender's midnight, so it lies at most 14 hours before and 12 hours after midnight UTC, and says which time
    /// zone that is.
    var monthName: String { Self.style(.gmt).month(.wide).year().format(monthStart.addingTimeInterval(14 * 3_600)) }

    func dueDay(of bill: BillLine) -> String {
        Self.style(senderTimeZone).month(.abbreviated).day().year().format(bill.dueDate)
    }

    private var senderTimeZone: TimeZone {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        let offset = utc.monthRange(containing: monthStart.addingTimeInterval(14 * 3_600)).start.timeIntervalSince(monthStart)
        // A month of another calendar (Islamic, Hebrew) starts on another day, and says nothing about the time zone.
        guard abs(offset) <= 14 * 3_600 else { return .current }
        return TimeZone(secondsFromGMT: Int(offset)) ?? .current
    }

    private static func style(_ timeZone: TimeZone) -> Date.FormatStyle { Date.FormatStyle(timeZone: timeZone) }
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
    // Making the file.
    case nothingChosen, weakPassphrase, snapshotTooLarge, creationFailed
    // Reading the file someone chose.
    case notASnapshot, backupChosen, tooLarge, fileUnavailable, readFailed
    // Opening it.
    case wrongPassphraseOrDamaged, newerVersion, invalidContents, notKept

    private static var limit: String { "\(FamilySharingService.maximumFileBytes / 1024) KB" }

    var errorDescription: String? {
        switch self {
        case .nothingChosen: "Choose at least one thing to share."
        case .weakPassphrase: "Use a passphrase of at least \(BackupCrypto.minimumPasswordLength) characters, or the one TallySeam made."
        case .snapshotTooLarge: "This snapshot would be larger than \(Self.limit), the most TallySeam can open, so the file wasn't made. Turn off a part you don't need, then try again."
        case .creationFailed: "The file couldn't be created. Check that this iPhone has free space, then try again."
        case .notASnapshot: "This file isn't a TallySeam family snapshot. Choose the one named “TallySeam Family” and the month."
        case .backupChosen: "This file is a TallySeam backup, not a family snapshot. Choose the one named “TallySeam Family” and the month. To restore a backup, go to Settings > Backup & Data."
        case .tooLarge: "This snapshot is larger than \(Self.limit), the most TallySeam ever writes, so the file was changed after it was made. Ask for a new one."
        case .fileUnavailable: "This file isn't on this iPhone right now. If it's in iCloud Drive or another cloud folder, download it in the Files app, then try again."
        case .readFailed: "The file couldn't be read. In the Files app, save a copy to On My iPhone, then choose that copy."
        case .wrongPassphraseOrDamaged: "The passphrase doesn't match, or the file is damaged. Check every letter and dash. If it still doesn't open, ask for a new file."
        case .newerVersion: "This snapshot was made by a newer version of TallySeam. Update TallySeam to open it."
        case .invalidContents: "This snapshot holds something TallySeam would never write, so it wasn't opened."
        case .notKept: "It opened, but couldn't be kept on this iPhone. Check that it has free space, then try again."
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
        var s = FamilySnapshot(id: id, createdAt: input.now, senderName: PersonName.clean(options.senderName),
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
                .map { FamilySnapshot.BillLine(title: clip($0.title, FamilySnapshot.maximumTextLength),
                                               // Noon: far from both ends of the day, whatever the clocks do before it's due.
                                               dueDate: calendar.date(bySettingHour: 12, minute: 0, second: 0, of: $0.dueDate) ?? $0.dueDate,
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
            throw FamilySharingError.snapshotTooLarge
        } catch {
            throw FamilySharingError.creationFailed
        }
    }

    /// Says what is wrong with a file before a passphrase is asked for. What the file is comes first and its size second:
    /// a photo or a backup is the wrong file, not a snapshot that is too large.
    static func check(_ file: Data) throws {
        guard let label = BackupCrypto.label(of: file) else { throw FamilySharingError.notASnapshot }
        guard label.format == format else {
            throw BackupCrypto.readableFormats.contains(label.format) ? FamilySharingError.backupChosen : .notASnapshot
        }
        guard label.version <= BackupCrypto.version else { throw FamilySharingError.newerVersion }
        guard file.count <= maximumFileBytes else { throw FamilySharingError.tooLarge }
    }

    static func open(_ file: Data, passphrase: String) throws -> FamilySnapshot {
        try check(file)
        var unsealed: Data?
        for form in passphraseForms(passphrase) where unsealed == nil {
            do {
                unsealed = try BackupCrypto.decrypt(file, password: form, formats: [format])
            } catch BackupError.unsupportedVersion {
                throw FamilySharingError.newerVersion
            } catch {
                // `check` has read the label, so whatever else fails is the passphrase or a damaged file.
                continue
            }
        }
        guard let plaintext = unsealed else { throw FamilySharingError.wrongPassphraseOrDamaged }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        // A newer snapshot may hold parts this version can't decode, so its version is read by itself first.
        struct Version: Decodable { var version: Int }
        if let v = try? decoder.decode(Version.self, from: plaintext), v.version > FamilySnapshot.currentVersion {
            throw FamilySharingError.newerVersion
        }
        guard let snapshot = try? decoder.decode(FamilySnapshot.self, from: plaintext) else { throw FamilySharingError.invalidContents }
        try validate(snapshot)
        return snapshot
    }

    /// What was typed or pasted, exactly, and then the same passphrase without what a message adds to it: spaces and line
    /// breaks around it, and for one that TallySeam made also small letters and missing or curly dashes. The file still
    /// opens only with its own passphrase; every letter and digit of it has to be right.
    static func passphraseForms(_ typed: String) -> [String] {
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let separators = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "-\u{2010}\u{2011}\u{2012}\u{2013}\u{2014}\u{2212}"))
        let made = Array(trimmed.uppercased().unicodeScalars.filter { !separators.contains($0) }.map(Character.init))
        let isMade = made.count == passphraseLength && made.allSatisfy(passphraseAlphabet.contains)
        let tidy = isMade ? grouped(made) : trimmed
        return tidy == typed || tidy.isEmpty ? [typed] : [typed, tidy]
    }

    /// Opens a file and keeps what is in it. Closing the screen first cancels the task, and then nothing is kept.
    static func openAndKeep(_ file: Data, passphrase: String, in store: FamilySnapshotStore = FamilySnapshotStore()) async throws -> FamilySnapshot {
        // The key derivation is deliberately slow, so it runs off the main thread.
        let result = await Task.detached(priority: .userInitiated) { () -> Result<FamilySnapshot, FamilySharingError> in
            do { return .success(try open(file, passphrase: passphrase)) } catch { return .failure(readingError(error)) }
        }.value
        try Task.checkCancellation()
        let snapshot = try result.get()
        do { try store.save(snapshot) } catch { throw FamilySharingError.notKept }
        return snapshot
    }

    // MARK: The file

    /// Where sealed files wait to be shared, each in a folder of its own. Emptied when TallySeam starts, in case it was
    /// closed while sharing.
    static var exportFolder: URL { FileManager.default.temporaryDirectory.appending(path: "FamilySnapshot", directoryHint: .isDirectory) }
    static func removeTemporaryFiles() { try? FileManager.default.removeItem(at: exportFolder) }

    /// Writes a sealed file to share, and reads it back, so a file that was cut short is never handed over.
    static func writeFile(_ sealed: Data, named name: String, in parent: URL = exportFolder) throws -> URL {
        let folder = parent.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let url = folder.appending(path: name)
            try sealed.write(to: url, options: [.atomic, .completeFileProtection])
            guard try contents(of: url) == sealed else { throw FamilySharingError.creationFailed }
            return url
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw FamilySharingError.creationFailed
        }
    }

    /// Removes a file made by `writeFile` with its folder.
    static func discardFile(_ url: URL) { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

    /// Reads the file the user chose and checks that it is a snapshot. A file coordinator reads it, so one in iCloud Drive
    /// or another cloud folder is downloaded first. The size is what was read, never what the file system says: that can
    /// be wrong for a file that isn't on the iPhone yet.
    static func readFile(at url: URL) throws -> Data {
        var read: Result<Data, any Error> = .failure(FamilySharingError.readFailed)
        var coordination: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordination) { actual in
            read = Result { try contents(of: actual) }
        }
        let file: Data
        do {
            if let coordination { throw coordination }
            file = try read.get()
        } catch {
            throw readingError(error)
        }
        try check(file)
        return file
    }

    /// At most one byte more than a snapshot can have, so a large file chosen by mistake is never loaded in full.
    private static func contents(of url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var data = Data()
        while data.count <= maximumFileBytes, let more = try handle.read(upToCount: maximumFileBytes + 1 - data.count), !more.isEmpty {
            data.append(more)
        }
        return data
    }

    /// Why the file couldn't be read: not here (deleted, or in the cloud and out of reach), or something else.
    static func readingError(_ error: any Error) -> FamilySharingError {
        if let known = error as? FamilySharingError { return known }
        let e = error as NSError
        let missing: [CocoaError.Code] = [.fileNoSuchFile, .fileReadNoSuchFile, .ubiquitousFileUnavailable, .ubiquitousFileUbiquityServerNotAvailable]
        let isAway = switch e.domain {
        case NSCocoaErrorDomain: missing.contains { $0.rawValue == e.code }
        case NSPOSIXErrorDomain: e.code == Int(ENOENT) || e.code == Int(ETIMEDOUT)
        case "NSFileProviderErrorDomain", NSURLErrorDomain: true
        default: false
        }
        if isAway { return .fileUnavailable }
        guard let cause = e.userInfo[NSUnderlyingErrorKey] as? NSError else { return .readFailed }
        return readingError(cause)
    }

    /// "Copied!" after Copy Passphrase: shown for a moment, and gone at once when the passphrase is no longer the one copied.
    struct CopyFeedback: Equatable, Sendable {
        static let duration: Duration = .seconds(2)
        /// How many times it was copied. Each copy restarts the moment.
        private(set) var copies = 0
        private(set) var isShown = false

        mutating func copied() { copies += 1; isShown = true }
        mutating func clear() { isShown = false }
    }

    /// A random passphrase to read out or write down: 5 groups of 4 letters and digits that can't be confused
    /// (no 0/O, 1/I/L), about 100 bits, from the system's secure random generator.
    static func generatePassphrase() -> String {
        // The system generator is cryptographically secure on Apple platforms, and `random(in:using:)` is unbiased.
        var rng = SystemRandomNumberGenerator()
        return grouped((0..<passphraseLength).map { _ in passphraseAlphabet[Int.random(in: 0..<passphraseAlphabet.count, using: &rng)] })
    }

    private static let passphraseAlphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    private static let passphraseLength = 20

    private static func grouped(_ letters: [Character]) -> String {
        stride(from: 0, to: letters.count, by: 4).map { String(letters[$0..<min($0 + 4, letters.count)]) }.joined(separator: "-")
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

    /// What the person is told when a snapshot is still there after it was to be removed.
    struct NotRemoved: Error, Equatable, LocalizedError {
        /// Files still on this iPhone.
        var files: Int

        var errorDescription: String? {
            files == 1 ? "1 family snapshot is still on this iPhone because its file couldn't be removed. Try again."
                : "\(files) family snapshots are still on this iPhone because their files couldn't be removed. Try again."
        }
    }

    let folder: URL
    /// Tests put a remover that fails in its place.
    private let remove: @Sendable (URL) throws -> Void

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "FamilySnapshots", directoryHint: .isDirectory),
         remove: @escaping @Sendable (URL) throws -> Void = { try FileManager.default.removeItem(at: $0) }) {
        self.folder = folder
        self.remove = remove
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
        // One that can't be removed now goes with the next save. The new one is kept either way.
        for old in kept.dropFirst(Self.maximumKept) { try? delete(id: old.id) }
    }

    /// Removes one, and looks whether it is really gone. One that wasn't there any more counts as removed.
    func delete(id: UUID) throws {
        let file = url(for: id)
        try? remove(file)
        if FileManager.default.fileExists(atPath: file.path) { throw NotRemoved(files: 1) }
    }

    /// Removes the folder with every file in it, also ones that can't be opened. When that fails, each file by itself, so as
    /// little as possible is left. Throws with how many are still there. Safe to call again.
    func deleteAll() throws {
        try? remove(folder)
        guard FileManager.default.fileExists(atPath: folder.path) else { return }
        for file in files() ?? [] { try? remove(file) }
        guard let left = files() else { throw NotRemoved(files: 1) }
        if !left.isEmpty { throw NotRemoved(files: left.count) }
    }

    /// Everything in the folder. Empty when there is no folder, nil when it is there and can't be read.
    private func files() -> [URL]? {
        guard FileManager.default.fileExists(atPath: folder.path) else { return [] }
        return try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
    }

    private func url(for id: UUID) -> URL { folder.appending(path: "\(id.uuidString).json") }
}
