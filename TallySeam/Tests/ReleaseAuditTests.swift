import XCTest
@testable import TallySeam

/// Defects found in the 2.4 release audit (docs/release/PRODUCTION_AUDIT.md), each with the test that failed before its fix.
/// Synthetic data only.
@MainActor
final class ReleaseAuditTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        folders = []
        super.tearDown()
    }

    private func folder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "ReleaseAudit-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(url)
        return url
    }

    private func calendar(_ zone: String, _ identifier: Calendar.Identifier = .gregorian) -> Calendar {
        var c = Calendar(identifier: identifier)
        c.timeZone = TimeZone(identifier: zone)!
        return c
    }

    // MARK: Widgets and Apple Watch with another calendar

    /// TallySeam writes 2027-03-30. An iPhone set to the Buddhist calendar asked for 2570-03-30, and its widgets said
    /// "Open TallySeam to update" for good.
    func testTheWidgetsFollowAnIPhoneWithAnotherCalendar() {
        let gregorian = calendar("Asia/Bangkok")
        let now = gregorian.date(from: DateComponents(year: 2027, month: 3, day: 30, hour: 15))!
        let glance = TallyGlance(generatedAt: now, day: DayKey(now, calendar: gregorian).string, appLockOn: false, amountsShown: false, allowance: nil, rings: [],
                                 inboxCount: nil, upcoming: [.init(day: "2027-03-31", allowance: nil, rings: [])])
        for identifier in [Calendar.Identifier.gregorian, .buddhist, .japanese, .islamicUmmAlQura, .hebrew, .persian] {
            let c = calendar("Asia/Bangkok", identifier)
            XCTAssertEqual(TallyGlance.dayString(for: now, calendar: c), "2027-03-30", "\(identifier)")
            XCTAssertTrue(GlanceState.at(now, glance: glance, isAvailable: true, calendar: c).isReady, "\(identifier)")
            let plan = GlanceTimeline.plan(glance: glance, isAvailable: true, now: now, calendar: c)
            XCTAssertEqual(plan.moments.map(\.state.isReady), [true, true, false], "\(identifier): today, tomorrow, then TallySeam is asked for")
        }
    }

    // MARK: A family snapshot in another time zone

    private func snapshot(madeIn zone: String, month: Int, billDay: Int, billHour: Int = 0) throws -> FamilySnapshot {
        let c = calendar(zone)
        let now = c.date(from: DateComponents(year: 2027, month: month, day: 10, hour: 9))!
        let due = c.date(from: DateComponents(year: 2027, month: month, day: billDay, hour: billHour))!
        return try FamilySharingService.make(FamilyShareOptions(includeTotals: true, includeCategories: false, includeBills: true), input: FamilyShareInput(
            records: [], categoryNames: [:], budgets: [],
            bills: [FamilyBillInput(title: "Synthetic rent", dueDate: due, amountMinorUnits: 150_000, currencyCode: "USD", isActive: true)],
            goals: [], currencyCode: "USD", month: now, now: now, calendar: c))
    }

    /// The month began at midnight where it was made. Read in the reader's own time zone it was the month before.
    func testAFamilySnapshotNamesTheSendersMonthAndDaysEverywhere() throws {
        func text(_ month: Int, _ day: Int) -> (month: String, day: String) {
            let c = calendar("GMT"), date = c.date(from: DateComponents(year: 2027, month: month, day: day, hour: 12))!
            let style = Date.FormatStyle(timeZone: .gmt)
            return (style.month(.wide).year().format(date), style.month(.abbreviated).day().year().format(date))
        }
        for zone in ["Pacific/Kiritimati", "Asia/Kolkata", "Europe/London", "America/New_York", "Pacific/Pago_Pago", "Etc/GMT+12"] {
            // March, so the clocks change between the start of the month and the bill in several of them.
            for hour in [0, 12, 23] {
                let s = try snapshot(madeIn: zone, month: 3, billDay: 31, billHour: hour)
                XCTAssertEqual(s.monthName, text(3, 1).month, zone)
                XCTAssertEqual(s.dueDay(of: try XCTUnwrap(s.bills?.first)), text(3, 31).day, "\(zone), due at \(hour)")
            }
        }
    }

    // MARK: Delete All Data

    func testDeleteAllDataNeverClaimsSuccessWhileWaitingFilesRemain() {
        var result = DeleteAllDataResult(remainingImageFiles: 0)
        let clean = result.message
        XCTAssertFalse(result.canTryAgain)
        result.remainingWaitingFiles = true
        XCTAssertFalse(result.isComplete)
        XCTAssertTrue(result.canTryAgain)
        XCTAssertNotEqual(result.message, clean)
    }

    func testRemovingWaitingFilesSaysWhetherTheyAreGone() throws {
        let watch = WatchCaptureStaging(folder: folder()), tap = TallyTapStaging(folder: folder()), shared = ShareHandover(folder: folder())
        XCTAssertTrue(watch.removeAll(), "nothing was there")
        XCTAssertEqual(watch.receive(WatchCapture(createdAt: .now, isIncome: false, amountText: "5", currencyCode: "USD", note: "Synthetic"), now: .now), .received)
        try tap.stage(PaymentCaptureInput(amountText: "5"), id: UUID(), capturedAt: .now)
        try FileManager.default.createDirectory(at: shared.folder, withIntermediateDirectories: true)
        for (url, removeAll) in [(watch.folder, watch.removeAll), (tap.folder, tap.removeAll), (shared.folder, shared.removeAll)] {
            XCTAssertTrue(removeAll())
            XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        }
    }

    // MARK: A payment that can't be read yet

    /// The iPhone can be locked again while TallySeam looks at what waits. The file is there but can't be read, and it was
    /// deleted as damaged. A link to nothing stands in for it: it exists, and reading it fails.
    func testAWaitingPaymentThatCannotBeReadRightNowIsKept() throws {
        for (folder, pending) in [(self.folder(), { (url: URL) in _ = WatchCaptureStaging(folder: url).pending(now: .now) }),
                                  (self.folder(), { (url: URL) in _ = TallyTapStaging(folder: url).pending(now: .now) })] {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            let file = folder.appending(path: "\(UUID().uuidString).json")
            try FileManager.default.createSymbolicLink(at: file, withDestinationURL: folder.appending(path: "nothing"))
            pending(folder)
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), [file.lastPathComponent])
        }
    }

    // MARK: A return on a card statement

    /// Some cards list a return among the purchases, with a minus. It was read as another purchase.
    func testAReturnAmongTheCardsPurchasesIsMoneyBack() {
        let lines = ["Synthetic Bank Credit Card", "Statement period 03/01/2027 - 03/31/2027", "Previous balance $0.00", "New balance $75.00",
                     "Minimum payment due $25.00", "Purchases", "03/05 SYNTHETIC SHOP 100.00", "03/09 SYNTHETIC SHOP -25.00"]
        let preview = StatementImportService.preview(text: DocumentText(pages: [DocumentPage(index: 0, lines: lines, source: .plainText)]), format: .text,
                                                     defaultCurrency: "USD", calendar: calendar("America/New_York"),
                                                     now: calendar("America/New_York").date(from: DateComponents(year: 2027, month: 4, day: 2))!)
        XCTAssertEqual(preview.kind, .creditCardStatement)
        XCTAssertEqual(preview.parse.lines.map(\.direction), [.moneyOut, .moneyIn])
        XCTAssertEqual(preview.parse.lines.last?.kind, .refund)
        XCTAssertNotNil(preview.parse.lines.last?.note, "it is pointed out in the review")
    }

    // MARK: Dates printed on paper, whatever calendar the iPhone uses

    /// A receipt or a statement prints a Gregorian day. An iPhone set to the Islamic, Persian or Hebrew calendar numbers
    /// the same day differently: the receipt lost its date and every statement line was refused.
    func testPrintedDatesAreReadWithEveryCalendar() throws {
        let gregorian = calendar("Asia/Riyadh")
        func day(_ month: Int, _ day: Int) -> Date { gregorian.date(from: DateComponents(year: 2027, month: month, day: day, hour: 12))! }
        let now = day(4, 2)
        let lines = ["Synthetic Bank Credit Card", "Statement period 03/01/2027 - 03/31/2027", "Previous balance $0.00", "New balance $125.00",
                     "Minimum payment due $25.00", "Purchases", "03/05 SYNTHETIC SHOP 100.00", "03/31 SYNTHETIC CAFE 25.00"]
        let text = DocumentText(pages: [DocumentPage(index: 0, lines: lines, source: .plainText)])
        for identifier in [Calendar.Identifier.gregorian, .buddhist, .japanese, .islamicUmmAlQura, .hebrew, .persian, .indian, .coptic] {
            let c = calendar("Asia/Riyadh", identifier)
            let preview = StatementImportService.preview(text: text, format: .text, defaultCurrency: "USD", calendar: c, now: now)
            XCTAssertEqual(preview.parse.lines.map(\.transactionDate), [day(3, 5), day(3, 31)], "\(identifier): statement")
            let receipts = ReceiptParserService(calendar: c, referenceDate: now)
            for written in ["2027-03-31", "03/31/2027", "Mar 31, 2027", "31 Mar 2027"] {
                XCTAssertEqual(receipts.parse(lines: ["CORNER MARKET", written, "TOTAL 12.34"], defaultCurrency: "USD").date?.value, day(3, 31),
                               "\(identifier): receipt, \(written)")
            }
            XCTAssertNil(receipts.parse(lines: ["CORNER MARKET", "02/30/2027", "TOTAL 12.34"], defaultCurrency: "USD").date, "\(identifier): no such day")
            XCTAssertEqual(CSVDateParser.parse("2027-03-31", order: .yearMonthDay, calendar: c), day(3, 31), "\(identifier): CSV")
        }
    }

    // MARK: A loan estimate in money

    func testAPaymentBelowTheInterestIsExplainedInMoney() {
        let problem = AmortizationProblem.paymentDoesNotCoverInterest(interestMinorUnits: 4_500)
        XCTAssertTrue(problem.message(currencyCode: "USD").contains(CurrencyMath.format(4_500, currencyCode: "USD")))
        XCTAssertTrue(problem.message(currencyCode: "JPY").contains(CurrencyMath.format(4_500, currencyCode: "JPY")))
        XCTAssertFalse(problem.message(currencyCode: "USD").contains("smallest"))
    }

    // MARK: Everything a backup holds

    /// The payload as text, with every list in one order and categories and subscription types by name: a restore
    /// matches the built-in ones to the ones already there, which have other ids.
    private func canonical(_ payload: BackupPayload) throws -> [String: [String]] {
        var text = String(decoding: try BackupService.encode(payload), as: UTF8.self)
        for c in payload.categories { text = text.replacingOccurrences(of: c.id.uuidString, with: "category \(c.name)") }
        for t in payload.subscriptions?.types ?? [] { text = text.replacingOccurrences(of: t.id.uuidString, with: "type \(t.name)") }
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any])
        func line(_ value: Any) throws -> String {
            String(decoding: try JSONSerialization.data(withJSONObject: value, options: [.sortedKeys, .fragmentsAllowed]), as: UTF8.self)
        }
        var result: [String: [String]] = [:]
        func walk(_ value: Any, _ path: String) throws {
            if let list = value as? [Any] {
                result[path] = try list.map(line).sorted()
            } else if let section = value as? [String: Any] {
                for (key, inner) in section { try walk(inner, path + "." + key) }
            } else {
                result[path] = [try line(value)]
            }
        }
        for (key, value) in object where key != "exportedAt" { try walk(value, key) }
        // The built-in types were made at another moment on each iPhone.
        result["subscriptions.types"] = payload.subscriptions?.types.map { "\($0.name) \($0.symbol) \($0.displayOrder)" }.sorted()
        return result
    }

    #if DEBUG
    /// Varied demo records, a backup, a new iPhone, and a backup of that one: both say the same, field by field.
    func testABackupOfARestoredBackupIsTheSame() throws {
        let now = calendar("America/New_York").date(from: DateComponents(year: 2027, month: 3, day: 15, hour: 12))!
        let first = try ScreenshotDemo.makeContainer(now: now, engagement: nil)
        let original = try first.backup.makePayload(now: now)
        XCTAssertGreaterThan(original.transactions.count, 20)
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        let second = BackupService(context: persistence.context, storage: ReceiptStorageService(rootURL: folder()))
        _ = try second.restore(try BackupService.decode(try BackupService.encode(original)))
        let before = try canonical(original), after = try canonical(try second.makePayload(now: now))
        for section in Set(before.keys).union(after.keys).sorted() {
            XCTAssertEqual(after[section], before[section], section)
        }
    }
    #endif

    // MARK: Shared expenses in another currency

    /// Splits said "settled" beside a person who still owed money in another currency than the main one.
    func testMoneyOwedInAnotherCurrencyIsNotSettled() {
        let alex = UUID(), sam = UUID()
        func expense(_ minor: Int64, _ code: String) -> TransactionRecord {
            TransactionRecord(transactionDate: .now, amountMinorUnits: minor, currencyCode: code, title: "Synthetic dinner", transactionType: .expense)
        }
        let dollars = expense(6_000, "USD"), euros = expense(5_000, "EUR"), yen = expense(3_000, "JPY")
        let splits = [SplitShare(transactionId: dollars.id, personId: sam, shareMinorUnits: 2_000),
                      SplitShare(transactionId: euros.id, personId: alex, shareMinorUnits: 2_500),
                      SplitShare(transactionId: euros.id, personId: sam, shareMinorUnits: 1_000),
                      SplitShare(transactionId: yen.id, personId: alex, shareMinorUnits: 1_500)]
        let ledger = [SplitLedgerValue(id: UUID(), personId: alex, kind: .theyPaidMe, amountMinorUnits: 1_500, currencyCode: "JPY", linkedTransactionId: nil)]

        let open = SplitMath.openBalances(splits: splits, ledger: ledger, transactions: [dollars, euros, yen], mainCode: "USD")

        XCTAssertEqual(open[alex], [SplitBalance(minorUnits: 2_500, currencyCode: "EUR")], "the paid yen are settled, the euros aren't")
        XCTAssertEqual(open[sam], [SplitBalance(minorUnits: 2_000, currencyCode: "USD"), SplitBalance(minorUnits: 1_000, currencyCode: "EUR")],
                       "the main currency first, and never added up")
    }

    // MARK: A page that can't be read

    func testAStatementWithAnUnreadPageIsNeverComplete() {
        let page = DocumentPage(index: 0, lines: StatementFixtures.bankLines, source: .plainText)
        func issues(_ unread: [Int]) -> [StatementParseIssue] {
            StatementImportService.preview(text: DocumentText(pages: [page], unreadPages: unread), format: .pdf, defaultCurrency: "USD",
                                           calendar: calendar("America/Chicago")).parse.issues
        }
        let before = issues([])
        XCTAssertFalse(before.contains(where: \.isWholePage))
        let after = issues([1])
        XCTAssertEqual(after.count, before.count + 1, "it counts as unread, so the balance can't be called proven")
        XCTAssertEqual(after.filter(\.isWholePage).map(\.page), [2])
    }

    // MARK: Exchange rates

    /// The number pad of a German or French iPhone has a comma and no point, so a rate could not be typed at all.
    func testARateCanBeTypedWithTheCommaOfTheNumberPad() {
        let german = Locale(identifier: "de_DE"), american = Locale(identifier: "en_US")
        XCTAssertEqual(ExchangeRateRules.parseRate(ExchangeRateRules.typed("83,25", locale: german)), Decimal(8325) / 100)
        XCTAssertNil(ExchangeRateRules.parseRate(ExchangeRateRules.typed("1.234,5", locale: german)))
        XCTAssertNil(ExchangeRateRules.parseRate(ExchangeRateRules.typed("1,234", locale: american)), "never read as 1.234")
        XCTAssertEqual(ExchangeRateRules.parseRate(ExchangeRateRules.typed("83.25", locale: american)), Decimal(8325) / 100)
    }
}
