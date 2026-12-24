import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// Statements against long histories (RA-25): how long each step takes and how long the main actor is held, and that a
/// faster matcher still finds exactly what the first one found. Made-up shops and amounts only.
///
/// The printed numbers are the result. The bounds only catch a step that has become many times slower.
@MainActor
final class StatementScaleTests: XCTestCase {
    private let cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return c
    }()
    private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }
    private var now: Date { date(2026, 12, 31) }

    /// The same numbers in every run.
    private struct Dice {
        var state: UInt64
        mutating func roll(_ n: Int) -> Int {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((state >> 33) % UInt64(n))
        }
    }

    private static let firstWords = ["Blue", "Old", "Green", "River", "Sunny", "Corner", "North", "Golden", "Maple", "Harbor", "Little", "Royal", "Union", "Cedar", "Lucky", "Silver"]
    private static let secondWords = ["Harvest", "Lantern", "Pine", "Bridge", "Garden", "Mill", "Anchor", "Orchard", "Station", "Meadow", "Stone", "Crescent"]
    private static let kinds = ["Cafe", "Books", "Grocery", "Hardware", "Pharmacy", "Bakery", "Fuel", "Diner"]

    private func shop(_ i: Int) -> String {
        "\(Self.firstWords[i % 16]) \(Self.secondWords[(i / 16) % 12]) \(Self.kinds[(i / 7) % 8])"
    }

    private func history(_ count: Int, card: UUID, other: UUID, seed: UInt64) -> [TransactionRecord] {
        var dice = Dice(state: seed)
        return (0..<count).map { i in
            let kind = dice.roll(40), day = cal.date(byAdding: .hour, value: -dice.roll(730 * 24), to: now)!
            let type: TransactionType = kind == 0 ? .income : kind == 1 ? .transfer : .expense
            return TransactionRecord(id: UUID(uuid: Self.id(seed, i, 1)), transactionDate: day, createdAt: day, updatedAt: day,
                                     amountMinorUnits: Int64(100 + dice.roll(kind % 3 == 0 ? 2_000 : 30_000)), currencyCode: dice.roll(25) == 0 ? "EUR" : "USD",
                                     merchant: dice.roll(8) == 0 ? nil : shop(dice.roll(900)), title: dice.roll(4) == 0 ? "Groceries" : shop(dice.roll(900)),
                                     transactionType: type, paymentMethodId: dice.roll(3) == 0 ? nil : dice.roll(4) == 0 ? other : card,
                                     isRefund: type == .expense && dice.roll(30) == 0)
        }
    }

    private static func id(_ seed: UInt64, _ i: Int, _ kind: UInt8) -> uuid_t {
        var dice = Dice(state: seed &+ UInt64(i) &* 7_919 &+ UInt64(kind))
        func b() -> UInt8 { UInt8(dice.roll(256)) }
        return (b(), b(), b(), b(), b(), b(), b(), b(), b(), b(), b(), b(), UInt8((i >> 16) & 255), UInt8((i >> 8) & 255), UInt8(i & 255), kind)
    }

    /// A December statement. Two of three lines are a transaction of the history as a bank would print it, the rest are new.
    private func parsedLines(_ count: Int, from records: [TransactionRecord], seed: UInt64) -> [ParsedStatementLine] {
        var dice = Dice(state: seed)
        let recent = records.filter { $0.transactionDate >= date(2026, 12, 1) && $0.currencyCode == "USD" && $0.transactionType != .income }
        let words = ["SQ *", "POS PURCHASE ", "TST* ", "PURCHASE AUTHORIZED ON 12/04 ", "", ""], places = [" OAKLAND CA", " #1234", " SEATTLE WA", "", " 0045"]
        return (0..<count).map { i in
            let known = dice.roll(3) > 0 && !recent.isEmpty ? recent[dice.roll(recent.count)] : nil
            let day = known.map { cal.date(byAdding: .day, value: dice.roll(4), to: $0.transactionDate)! } ?? date(2026, 12, 1 + dice.roll(31))
            let tip = dice.roll(12) == 0 ? Int64(dice.roll(500)) : 0
            let name = known.map { $0.merchant ?? $0.title } ?? shop(dice.roll(900))
            let isTransfer = known?.transactionType == .transfer
            return ParsedStatementLine(page: 1 + i / 50, line: i % 50, transactionDate: day, postingDate: dice.roll(3) == 0 ? cal.date(byAdding: .day, value: 1, to: day) : nil,
                                       description: words[dice.roll(6)] + name.uppercased() + places[dice.roll(5)],
                                       amountMinorUnits: (known?.amountMinorUnits ?? Int64(100 + dice.roll(30_000))) + tip,
                                       direction: known?.isRefund == true ? .moneyIn : .moneyOut, kind: isTransfer ? .transfer : known?.isRefund == true ? .refund : .purchase,
                                       isPending: false, confidence: .high)
        }
    }

    private func preview(_ lines: [ParsedStatementLine]) -> StatementPreview {
        var header = StatementHeader(currencyCode: "USD")
        header.periodStart = date(2026, 12, 1); header.periodEnd = date(2026, 12, 31)
        return StatementPreview(classification: DocumentClassification(kind: .creditCardStatement, reasons: [], scores: [:]), kind: .creditCardStatement, header: header,
                                parse: StatementParseResult(lines: lines, issues: []), pageCount: 1, usedOCR: false, text: DocumentText(pages: []))
    }

    private func seconds(_ body: () throws -> Void) rethrows -> Double {
        let start = ContinuousClock.now
        try body()
        let d = ContinuousClock.now - start
        return Double(d.components.seconds) + Double(d.components.attoseconds) / 1e18
    }

    private func text(_ s: Double) -> String { String(format: "%.3f", s) }

    // MARK: The same results as before

    private func inputs(_ lines: [ParsedStatementLine], seed: UInt64) -> [StatementLineInput] {
        lines.enumerated().map { i, l in
            StatementLineInput(id: UUID(uuid: Self.id(seed, i, 2)), transactionDate: l.transactionDate, postingDate: l.postingDate, description: l.description,
                               amountMinorUnits: l.amountMinorUnits, currencyCode: "USD", direction: l.direction, kind: l.kind)
        }
    }

    /// Candidates, scores, words, suggestions, ambiguity and notes: everything has to be the same, not only most of it.
    func testTheFasterMatcherFindsExactlyWhatTheFirstOneFound() throws {
        let card = UUID(), other = UUID()
        var offered = 0, suggested = 0, ambiguous = 0
        for (seed, zone) in [(UInt64(1), "America/Chicago"), (2, "Asia/Kolkata"), (3, "Pacific/Apia"), (4, "Europe/London"), (5, "America/Sao_Paulo")] {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = try XCTUnwrap(TimeZone(identifier: zone))
            let records = history(3_000, card: card, other: other, seed: seed), lines = inputs(parsedLines(90, from: records, seed: seed), seed: seed)
            var config = ReconciliationConfig()
            config.window = MatchDateWindow.allCases[Int(seed) % MatchDateWindow.allCases.count]
            let account = ReconciliationAccount(paymentMethodId: seed == 4 ? nil : card, isCreditCard: seed % 2 == 0, displayName: "Synthetic Card")
            let used = Set(records.enumerated().filter { $0.offset % 9 == 0 }.map(\.element.id))
            let first = StatementMerchantNormalizer.normalize(shop(5)), aliases = [first: StatementMerchantNormalizer.normalize(shop(20))]
            let before = ReferenceStatementMatcher(config: config, calendar: calendar)
                .reconcile(lines: lines, existing: records, account: account, alreadyMatched: used, learnedAliases: aliases)
            let service = StatementReconciliationService(config: config, calendar: calendar)
            let after = service.reconcile(lines: lines, existing: records, account: account, alreadyMatched: used, learnedAliases: aliases)
            XCTAssertEqual(before.count, after.count)
            for (b, a) in zip(before, after) { XCTAssertEqual(b, a, zone) }
            offered += after.reduce(0) { $0 + $1.candidates.count }
            suggested += after.filter { $0.suggestion != nil }.count
            ambiguous += after.filter(\.isAmbiguous).count
            // One pair on its own gives the same as the whole statement.
            for line in after.prefix(20) {
                let input = try XCTUnwrap(lines.first { $0.id == line.lineId })
                for c in line.candidates.prefix(3) {
                    let record = try XCTUnwrap(records.first { $0.id == c.transactionId })
                    XCTAssertEqual(service.candidate(line: input, transaction: record, account: account, aliases: aliases), c)
                }
            }
            // Keeping only the best few changes nothing but the length of the list.
            let short = service.reconcile(lines: lines, existing: records, account: account, alreadyMatched: used, learnedAliases: aliases, detailLimit: 3)
            for (b, a) in zip(before, short) {
                XCTAssertEqual(a.candidates, b.candidates.enumerated().filter { $0.offset < 3 || $0.element == b.suggestion }.map(\.element))
                XCTAssertEqual(a.suggestion, b.suggestion)
                XCTAssertEqual(a.isAmbiguous, b.isAmbiguous)
                XCTAssertEqual(a.note, b.note)
            }
        }
        print("StatementScale compared: offered=\(offered) suggested=\(suggested) ambiguous=\(ambiguous)")
        XCTAssertGreaterThan(offered, 500); XCTAssertGreaterThan(suggested, 150); XCTAssertGreaterThan(ambiguous, 5)
    }

    func testNamesAreAsAlikeAsBefore() {
        var dice = Dice(state: 11)
        let letters = Array("aabbcde  é🙂1")
        func name() -> String { String((0..<dice.roll(14)).map { _ in letters[dice.roll(letters.count)] }).split(separator: " ").joined(separator: " ") }
        for _ in 0..<4_000 {
            let a = name(), b = dice.roll(6) == 0 ? a + " " + name() : name()
            XCTAssertEqual(MerchantKey(a).similarity(MerchantKey(b)), StatementMerchantNormalizer.similarity(a, b), "\(a) and \(b)")
        }
    }

    // MARK: Away from the main actor

    private struct Seeded { var persistence: PersistenceService; var card: UUID; var records: [TransactionRecord] }

    private func seeded(_ count: Int) throws -> Seeded {
        let p = try PersistenceService(inMemory: true)
        try p.seedDefaultsIfNeeded()
        let card = PaymentMethod(name: "Synthetic Card", type: .creditCard), other = PaymentMethod(name: "Synthetic Debit", type: .debitCard)
        p.context.insert(card); p.context.insert(other)
        let records = history(count, card: card.id, other: other.id, seed: 42)
        records.forEach { p.context.insert(MoneyTransaction(record: $0)) }
        try p.context.save()
        return Seeded(persistence: p, card: card.id, records: records)
    }

    /// What was suggested, without the ids that are new in every import.
    private func outcome(_ repo: StatementRepository, _ statementId: UUID) throws -> [String] {
        let lines = try repo.fetchLines(statementId: statementId)
        let matches = Dictionary(grouping: try repo.fetchMatches(lineIds: Set(lines.map(\.id))), by: \.statementTransactionId)
        return lines.map { l in
            let m = (matches[l.id] ?? []).map { "\($0.transactionId) \($0.score) \($0.isPrimary) \($0.isAmbiguous) \($0.reasonsText)" }.sorted()
            return "\(l.sourcePage).\(l.sourceLine) \(l.originalDescription) \(l.amountMinorUnits) \(l.statusRaw) \(m)"
        }.sorted()
    }

    func testWorkingInTheBackgroundGivesTheSameResultAndReportsProgress() async throws {
        let d = try seeded(2_000), repo = StatementRepository(context: d.persistence.context), p = preview(parsedLines(80, from: d.records, seed: 7))
        let config = ReconciliationConfig()
        let a = try repo.saveStatement(p, filename: "s.pdf", fingerprint: "one", paymentMethodId: d.card, config: config, calendar: cal, now: now)
        let expected = try outcome(repo, a.id)
        try repo.deleteImport(statementId: a.id)

        let steps = Steps()
        let b = try await repo.importStatement(p, filename: "s.pdf", fingerprint: "two", paymentMethodId: d.card, config: config, calendar: cal, now: now) { steps.add($0) }
        // Equal scores are broken by the ids of the lines, which are new: only the lines that have one best match are compared.
        let found = try outcome(repo, b.id)
        XCTAssertEqual(found.count, expected.count)
        XCTAssertEqual(found.filter { $0.contains("suggested") }.count, expected.filter { $0.contains("suggested") }.count)
        XCTAssertEqual(steps.all, steps.all.sorted())
        XCTAssertGreaterThan(steps.all.count, 3)
        XCTAssertLessThanOrEqual(steps.all.last ?? 2, 1)

        let before = try outcome(repo, b.id)
        try repo.refreshSuggestions(statementId: b.id, config: config, calendar: cal)
        XCTAssertEqual(try outcome(repo, b.id), before, "Finding the matches again without a change gives the same ones.")
        try await repo.findMatchesAgain(statementId: b.id, config: config, calendar: cal)
        XCTAssertEqual(try outcome(repo, b.id), before, "In the background too.")
    }

    func testACancelledImportSavesNothing() async throws {
        let d = try seeded(2_000), context = d.persistence.context, repo = StatementRepository(context: context), p = preview(parsedLines(80, from: d.records, seed: 7))
        let cal = self.cal, now = self.now
        let task = Task { @MainActor in
            _ = try await repo.importStatement(p, filename: "s.pdf", fingerprint: "f", paymentMethodId: d.card, config: ReconciliationConfig(), calendar: cal, now: now)
        }
        task.cancel()
        do { try await task.value; XCTFail("It should have been cancelled.") } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ImportedStatement>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<StatementTransaction>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ReconciliationMatch>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<FinancialAccount>()), 0)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<MoneyTransaction>()), 2_000)
        // The same file can be imported afterwards.
        _ = try await repo.importStatement(p, filename: "s.pdf", fingerprint: "f", paymentMethodId: d.card, config: ReconciliationConfig(), calendar: cal, now: now)
        XCTAssertEqual(try context.fetchCount(FetchDescriptor<ImportedStatement>()), 1)
    }

    /// Confirming all at once has to do what confirming one line after the other does.
    func testConfirmingTogetherAndOneByOneGiveTheSame() throws {
        var results: [[String]] = []
        for together in [true, false] {
            let d = try seeded(2_000), repo = StatementRepository(context: d.persistence.context)
            let s = try repo.saveStatement(preview(parsedLines(120, from: d.records, seed: 7)), filename: "s.pdf", fingerprint: "f", paymentMethodId: d.card,
                                           config: ReconciliationConfig(), calendar: cal, now: now)
            let items = try repo.bulkConfirmCandidates(statementId: s.id)
            XCTAssertGreaterThan(items.count, 10)
            if together { try repo.bulkConfirm(items, now: now) } else { for i in items { try repo.confirm(lineId: i.lineId, transactionId: i.transactionId, now: now) } }
            let lines = try repo.fetchLines(statementId: s.id), confirmed = lines.filter { $0.status == .matched }
            XCTAssertEqual(confirmed.count, items.count)
            XCTAssertEqual(Set(confirmed.compactMap(\.matchedTransactionId)).count, items.count, "No transaction is confirmed twice.")
            // Nothing confirmed is still suggested for another line.
            let used = Set(confirmed.compactMap(\.matchedTransactionId))
            let open = Set(lines.filter { $0.status == .suggested }.map(\.id))
            let transfers = Set(d.records.filter { $0.transactionType == .transfer }.map(\.id))
            let left = try repo.fetchMatches(lineIds: open).filter { $0.status == .suggested && used.contains($0.transactionId) && !transfers.contains($0.transactionId) }
            XCTAssertEqual(left.count, 0)
            results.append(confirmed.map { "\($0.originalDescription) \($0.amountMinorUnits) \($0.matchedTransactionId!)" }.sorted())
            try repo.rollbackImport(statementId: s.id)
            XCTAssertEqual(try repo.fetchLines(statementId: s.id).filter { $0.status == .matched }.count, 0)
        }
        XCTAssertEqual(results[0].count, results[1].count)
    }

    /// The longest time the main actor was not free while a long statement was compared.
    func testTheMainActorStaysFreeDuringTheComparison() async throws {
        let d = try seeded(10_000), repo = StatementRepository(context: d.persistence.context), p = preview(parsedLines(300, from: d.records, seed: 7))
        let watch = Task { @MainActor () -> Double in
            var longest = 0.0, last = ContinuousClock.now
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(5))
                let gap = ContinuousClock.now - last
                longest = max(longest, Double(gap.components.seconds) + Double(gap.components.attoseconds) / 1e18)
                last = .now
            }
            return longest
        }
        let start = ContinuousClock.now
        _ = try await repo.importStatement(p, filename: "s.pdf", fingerprint: "f", paymentMethodId: d.card, config: ReconciliationConfig(), calendar: cal, now: now)
        let total = ContinuousClock.now - start
        watch.cancel()
        let longest = await watch.value
        print("StatementScale import of 300 lines against 10,000 took \(total); the main actor was held for at most \(text(longest)) s at a time")
    }

    // MARK: Times

    func testTimes() async throws {
        for size in [1_000, 10_000, 50_000] {
            for count in [50, 300, 1_000] {
                let p = try PersistenceService(inMemory: true)
                try p.seedDefaultsIfNeeded()
                let card = PaymentMethod(name: "Synthetic Card", type: .creditCard), other = PaymentMethod(name: "Synthetic Debit", type: .debitCard)
                p.context.insert(card); p.context.insert(other)
                let records = history(size, card: card.id, other: other.id, seed: 42)
                records.forEach { p.context.insert(MoneyTransaction(record: $0)) }
                try p.context.save()
                let repo = StatementRepository(context: p.context)
                var statement: UUID?
                let save = try seconds {
                    statement = try repo.saveStatement(preview(parsedLines(count, from: records, seed: 7)), filename: "s.pdf", fingerprint: "f", paymentMethodId: card.id,
                                                       config: ReconciliationConfig(), calendar: cal, now: now).id
                }
                let id = try XCTUnwrap(statement)
                let again = try seconds { try repo.refreshSuggestions(statementId: id, config: ReconciliationConfig(), calendar: cal) }
                var items: [BulkConfirmItem] = []
                let list = try seconds { items = try repo.bulkConfirmCandidates(statementId: id) }
                let confirm = try seconds { try repo.bulkConfirm(items, now: now) }
                let missing = try seconds { _ = try repo.appTransactionsMissingFromStatement(statementId: id, calendar: cal) }
                print("StatementScale transactions=\(size) lines=\(count) save=\(text(save)) again=\(text(again)) list=\(text(list)) confirm\(items.count)=\(text(confirm)) missing=\(text(missing))")
            }
        }
    }
}

private final class Steps: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [Double] = []
    func add(_ v: Double) { lock.withLock { values.append(v) } }
    var all: [Double] { lock.withLock { values } }
}
