import Foundation
import SwiftData
import XCTest
@testable import TallySeam

/// When the next statement may be ready, and what TallySeam says about it. Synthetic accounts and dates only.
final class StatementPredictionTests: XCTestCase {
    private func day(_ text: String) -> DayKey {
        let p = text.split(separator: "-").compactMap { Int($0) }
        return DayKey(year: p[0], month: p[1], day: p[2])!
    }

    private func item(_ issued: String?, closed: String? = nil, imported: String? = nil, shared: String? = nil) -> StatementHistoryItem {
        StatementHistoryItem(issued: issued.map(day), closed: closed.map(day), imported: imported.map(day), sharedOn: shared.map(day))
    }

    private func next(_ issued: [String]) -> DayKey? { StatementPredictor.predict(issued.map { item($0) })?.next }

    /// The example the feature was asked for with.
    func testAStatementOfThe15thImportedOnThe17th() {
        let history = [item("2026-10-15", imported: "2026-10-17"), item("2026-11-15", imported: "2026-11-18"), item("2026-12-15", imported: "2026-12-17")]
        XCTAssertEqual(StatementPredictor.predict(history)?.next, day("2027-01-15"))
        XCTAssertEqual(StatementPredictor.usualDelay(history), 2)
        let account = StatementFollowUpAccount(id: UUID(), name: "Synthetic Card", schedule: StatementSchedule(isOn: true),
                                               statements: history.map { StatementFollowUpItem(history: $0, importedAt: .now, isReconciled: true) })
        let f = StatementFollowUpRules.followUp(account, waiting: [], today: day("2026-12-20"))
        XCTAssertEqual(f?.expected, StatementDate(day: day("2027-01-15"), source: .estimated))
        XCTAssertEqual(f?.remindOn, day("2027-01-17"))
        XCTAssertEqual(f?.status, .completed)
    }

    func testItSaysNothingWithoutEnoughToGoOn() {
        XCTAssertNil(next([]))
        XCTAssertNil(next(["2026-10-15", "2026-11-15"]))
        XCTAssertNil(next(["2026-10-02", "2026-10-19", "2026-12-28"]), "three days without a rhythm")
        XCTAssertNil(next(["2026-10-15", "2026-10-15", "2026-11-15"]), "one statement saved twice is one statement")
    }

    func testShortMonthsLeapYearsAndTheTurnOfTheYear() {
        XCTAssertEqual(next(["2026-10-31", "2026-11-30", "2026-12-31"]), day("2027-01-31"))
        XCTAssertEqual(next(["2026-11-30", "2026-12-31", "2027-01-31"]), day("2027-02-28"))
        XCTAssertEqual(next(["2027-11-30", "2027-12-31", "2028-01-31"]), day("2028-02-29"))
        XCTAssertEqual(next(["2026-12-31", "2027-01-31", "2027-02-28"]), day("2027-03-31"), "February doesn't move the rest of the year")
    }

    func testWeekendsAndHolidaysDontBreakTheRhythm() {
        XCTAssertEqual(next(["2026-09-15", "2026-10-15", "2026-11-13", "2026-12-15"]), day("2027-01-15"))
    }

    func testAMissingMonthQuarterlyAndFourWeeklyStatements() {
        XCTAssertEqual(next(["2026-08-10", "2026-09-10", "2026-11-10", "2026-12-10"]), day("2027-01-10"))
        XCTAssertEqual(next(["2026-03-20", "2026-06-20", "2026-09-20"]), day("2026-12-20"))
        XCTAssertEqual(next(["2026-07-03", "2026-07-31", "2026-08-28", "2026-09-25", "2026-10-23"]), day("2026-11-20"))
    }

    func testABankThatMovesItsDateIsFollowed() {
        XCTAssertEqual(next(["2026-07-05", "2026-08-05", "2026-09-05", "2026-10-22", "2026-11-22"]), day("2026-12-22"))
    }

    func testClosingDatesAndIssueDatesAreNeverMixed() {
        let closed = ["2026-10-10", "2026-11-10", "2026-12-10"].map { item(nil, closed: $0) }
        let p = StatementPredictor.predict(closed)
        XCTAssertEqual(p?.basis, .closed)
        XCTAssertEqual(p?.next, day("2027-01-10"))
        XCTAssertNil(StatementPredictor.predict([item("2026-10-15"), item(nil, closed: "2026-11-10"), item("2026-12-15")]))
    }

    func testBulkImportsDuplicatesAndRestoredOnesTeachNothingAboutHabits() {
        let bulk = [item("2026-08-15", imported: "2026-12-20"), item("2026-09-15", imported: "2026-12-20"), item("2026-12-15", imported: "2026-12-20")]
        XCTAssertNil(StatementPredictor.usualDelay(bulk))
        let restored = [item("2026-10-15"), item("2026-11-15"), item("2026-12-15")]
        XCTAssertNil(StatementPredictor.usualDelay(restored))
        XCTAssertNotNil(StatementPredictor.predict(restored), "their dates are still dates")
        let old = [item("2026-01-15", imported: "2026-12-01"), item("2026-10-15", imported: "2026-10-16"), item("2026-11-15", imported: "2026-11-16")]
        XCTAssertEqual(StatementPredictor.usualDelay(old), 1, "one from long ago isn't a habit")
        let shared = [item("2026-10-15", imported: "2026-10-25", shared: "2026-10-16"), item("2026-11-15", imported: "2026-11-25", shared: "2026-11-16")]
        XCTAssertEqual(StatementPredictor.usualDelay(shared), 1, "sharing the file was the moment they had it")
    }

    // MARK: Rules

    private func account(_ issued: [String], _ schedule: StatementSchedule = StatementSchedule(isOn: true), open: Int = 0, reconciled: Bool = true) -> StatementFollowUpAccount {
        StatementFollowUpAccount(id: UUID(), name: "Synthetic Card", schedule: schedule, statements: issued.enumerated().map { i, d in
            StatementFollowUpItem(history: item(d), importedAt: Date(timeIntervalSince1970: Double(i)), openLines: i == issued.count - 1 ? open : 0, lineCount: 3, isReconciled: reconciled)
        })
    }

    private let monthly = ["2026-10-15", "2026-11-15", "2026-12-15"]

    private func status(_ a: StatementFollowUpAccount, _ today: String, files: [StatementWaitingFile] = []) -> StatementFollowUpStatus? {
        StatementFollowUpRules.followUp(a, waiting: files, today: day(today))?.status
    }

    func testEveryStateFromUpcomingToWaiting() {
        let a = account(monthly)
        XCTAssertEqual(status(a, "2026-12-20"), .completed)
        XCTAssertEqual(status(a, "2027-01-05"), .upcoming)
        XCTAssertEqual(status(a, "2027-01-15"), .expected)
        XCTAssertEqual(status(a, "2027-01-17"), .waitingForImport)
        XCTAssertEqual(status(account(monthly, open: 3), "2026-12-20"), .reviewPending)
        XCTAssertEqual(status(account(monthly, reconciled: false), "2026-12-20"), .reconciliationPending)
        let file = StatementWaitingFile(id: UUID(), sharedOn: day("2027-01-16"))
        XCTAssertEqual(status(a, "2027-01-17", files: [file]), .fileReceived)
        XCTAssertEqual(status(a, "2027-01-17", files: [StatementWaitingFile(id: UUID(), sharedOn: day("2026-12-16"))]), .waitingForImport, "an older file is another statement")
        var snoozed = StatementSchedule(isOn: true)
        snoozed.snoozedUntil = day("2027-01-19")
        XCTAssertEqual(status(account(monthly, snoozed), "2027-01-17"), .snoozed)
        var skipped = StatementSchedule(isOn: true)
        skipped.skipped = day("2027-01-15")
        XCTAssertEqual(status(account(monthly, skipped), "2027-01-17"), .skipped)
    }

    func testTheCardIsThereOnlyWhileThereIsSomethingToDo() {
        func shows(_ a: StatementFollowUpAccount, _ today: String) -> Bool {
            StatementFollowUpRules.followUp(a, waiting: [], today: day(today)).map { StatementFollowUpRules.showsCard($0, today: day(today)) } ?? false
        }
        XCTAssertFalse(shows(account(monthly), "2027-01-05"))
        XCTAssertTrue(shows(account(monthly), "2027-01-12"))
        XCTAssertTrue(shows(account(monthly), "2027-01-17"))
        XCTAssertFalse(shows(account(monthly, StatementSchedule()), "2027-01-17"), "nobody asked to be reminded")
        XCTAssertFalse(shows(account(monthly), "2026-12-20"))
    }

    func testAnAccountThatIsNoLongerUsedGoesQuiet() {
        XCTAssertNil(StatementFollowUpRules.expectation(account(monthly), today: day("2027-07-01")))
    }

    func testOneReminderForEachStatementAndNeverInThePast() {
        let a = account(monthly)
        func reminder(_ today: String) -> DayKey? {
            StatementFollowUpRules.followUp(a, waiting: [], today: day(today)).flatMap { StatementFollowUpRules.reminderDay($0, today: day(today)) }
        }
        XCTAssertEqual(reminder("2026-12-20"), day("2027-01-17"))
        XCTAssertEqual(reminder("2027-01-17"), day("2027-01-17"))
        XCTAssertNil(reminder("2027-01-18"))
    }

    func testAMonthlyGuessNeedsTheirAgreement() {
        XCTAssertNil(StatementFollowUpRules.expectation(account(["2026-12-15"]), today: day("2026-12-17")))
        XCTAssertEqual(StatementFollowUpRules.suggestion(account(["2026-12-15"]), today: day("2026-12-17"))?.day, day("2027-01-15"))
        XCTAssertEqual(StatementFollowUpRules.suggestion(account(["2027-01-31"]), today: day("2027-02-01"))?.day, day("2027-02-28"))
    }

    func testTheWordsNeverPromiseAStatementIsReady() {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        let us = Locale(identifier: "en_US")
        var f = StatementFollowUp(accountId: UUID(), accountName: "Synthetic Card", status: .expected, expected: StatementDate(day: day("2027-01-15"), source: .estimated))
        XCTAssertEqual(StatementFollowUpText.detail(f, calendar: c, locale: us), "Statement expected around January 15")
        XCTAssertEqual(StatementFollowUpText.title(f), "Statement Check-In")
        f.status = .reviewPending
        f.openLines = 3
        XCTAssertEqual(StatementFollowUpText.detail(f, calendar: c, locale: us), "3 transactions need your attention.")
        XCTAssertEqual(StatementFollowUpText.title(f), "Statement Review")
    }

    // MARK: Reading the dates

    private func header(_ lines: [String]) -> StatementHeader {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return StatementHeaderExtractor.extract(lines: lines, kind: .creditCardStatement, defaultCurrency: "USD", calendar: c)
    }

    private func key(_ date: Date?) -> DayKey? {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Chicago")!
        return date.map { DayKey($0, calendar: c) }
    }

    func testTheStatementDateIsNotTheClosingOrThePaymentDate() {
        let h = header(["Synthetic Bank", "Opening/Closing Date 11/13/2026 - 12/12/2026", "Statement Date: 12/15/2026", "Payment Due Date 01/09/2027"])
        XCTAssertEqual(key(h.issueDate), day("2026-12-15"))
        XCTAssertEqual(key(h.paymentDueDate), day("2027-01-09"))
        let closing = header(["Synthetic Bank", "Closing Date 12/12/2026", "Payment Due Date 01/09/2027"])
        XCTAssertNil(closing.issueDate)
        XCTAssertEqual(key(closing.periodEnd), day("2026-12-12"))
        XCTAssertEqual(closing.periodEndSource, .extracted)
    }

    func testADateByItselfAtTheTopIsTheStatementDate() {
        let h = header(["Synthetic Bank", "November 6, 2026   Page 1 of 6"])
        XCTAssertEqual(key(h.issueDate), day("2026-11-06"))
        XCTAssertEqual(key(h.periodEnd), day("2026-11-06"))
        XCTAssertEqual(h.periodEndSource, .estimated)
        XCTAssertNil(header(["Synthetic Bank", "Payment Due Date 01/09/2027"]).issueDate)
    }
}

/// The follow-ups on real (in-memory) records: saving, answering, reminding, forgetting.
@MainActor
final class StatementFollowUpCenterTests: XCTestCase {
    private actor Scheduler: NotificationScheduling {
        private var status: ReminderAuthorization
        private let grants: Bool
        private(set) var pending: [String: PlannedReminder] = [:]
        private(set) var asked = 0
        init(_ status: ReminderAuthorization, grants: Bool) { self.status = status; self.grants = grants }
        func authorization() async -> ReminderAuthorization { status }
        func requestAuthorization() async -> Bool { asked += 1; status = grants ? .allowed : .denied; return grants }
        func pendingIdentifiers() async -> [String] { Array(pending.keys) }
        func removePending(_ identifiers: [String]) async { for id in identifiers { pending[id] = nil } }
        func deliveredIdentifiers() async -> [String] { [] }
        func removeDelivered(_ identifiers: [String]) async {}
        func add(_ reminder: PlannedReminder, calendar: Calendar) async throws { pending[reminder.id] = reminder }
    }

    private var suite = ""
    private var defaults: UserDefaults!
    private var app: AppContainer!
    private var scheduler: Scheduler!
    private var calendar: Calendar { app.finance.calendar }

    override func setUp() async throws {
        suite = "StatementFollowUpCenterTests-\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
        try make()
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        app = nil
    }

    private func make(_ status: ReminderAuthorization = .notDetermined, grants: Bool = true) throws {
        let persistence = try PersistenceService(inMemory: true)
        try persistence.seedDefaultsIfNeeded()
        scheduler = Scheduler(status, grants: grants)
        app = AppContainer(persistence: persistence, receiptStorage: ReceiptStorageService(rootURL: FileManager.default.temporaryDirectory.appending(path: suite)),
                           notificationScheduler: scheduler, reminderDefaults: defaults)
    }

    private var center: StatementFollowUpCenter { app.statementFollowUps }

    private func at(_ year: Int, _ month: Int, _ day: Int) -> Date { calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))! }
    private func key(_ year: Int, _ month: Int, _ day: Int) -> DayKey { DayKey(year: year, month: month, day: day)! }

    private func account(_ name: String) throws -> UUID {
        let a = FinancialAccount(institutionName: "Synthetic Bank", nickname: name, accountType: .creditCard, lastFourDigits: nil, currencyCode: "USD", linkedPaymentMethodId: nil)
        app.persistence.context.insert(a)
        try app.persistence.context.save()
        return a.id
    }

    @discardableResult
    private func add(_ account: UUID, issued: Date?, end: Date?, imported: Date, shared: Date? = nil, followed: Bool = true) throws -> ImportedStatement {
        let s = ImportedStatement(sessionId: UUID(), accountId: account, originalFilename: "synthetic.pdf", fingerprint: UUID().uuidString, documentKind: .creditCardStatement,
                                  currencyCode: "USD", importedAt: imported)
        s.periodEnd = end
        app.persistence.context.insert(s)
        try app.persistence.context.save()
        if followed { center.statementSaved(s, issueDate: issued, periodEndSource: .extracted, sharedAt: shared, now: imported) }
        return s
    }

    func testTheDatesOfAStatementStayApart() throws {
        let a = try account("Card")
        let shared = at(2026, 12, 16)
        let s = try add(a, issued: at(2026, 12, 15), end: at(2026, 12, 12), imported: at(2026, 12, 18), shared: shared)
        let times = try XCTUnwrap(center.times(s.id))
        XCTAssertEqual(times.issued, StatementDate(day: key(2026, 12, 15), source: .extracted))
        XCTAssertEqual(times.sharedAt, shared)
        XCTAssertEqual(times.importedAt, at(2026, 12, 18))
        XCTAssertEqual(s.periodEnd, at(2026, 12, 12))
        let guessed = try add(a, issued: nil, end: at(2026, 11, 12), imported: at(2026, 12, 19))
        XCTAssertEqual(center.times(guessed.id)?.issued?.source, .estimated)
        XCTAssertNil(center.account(a)?.statements.first { $0.history.id == guessed.id }?.history.issued, "a guess isn't learned from")
    }

    func testEachAccountIsAskedOnceAndNothingIsOnBeforeThat() async throws {
        let card = try account("Card"), bank = try account("Bank")
        try add(card, issued: at(2026, 12, 15), end: nil, imported: at(2026, 12, 17))
        try add(bank, issued: at(2026, 12, 3), end: nil, imported: at(2026, 12, 17))
        XCTAssertEqual(center.question(for: card, now: at(2026, 12, 17))?.suggestion?.day, key(2027, 1, 15))
        XCTAssertEqual(center.question(for: bank, now: at(2026, 12, 17))?.suggestion?.day, key(2027, 1, 3))
        XCTAssertTrue(center.followUps.allSatisfy { $0.expected == nil })
        var asked = await scheduler.asked
        XCTAssertEqual(asked, 0, "importing never asks for permission")

        let comes = await center.turnOn(card, now: at(2026, 12, 17))
        XCTAssertTrue(comes)
        center.turnOff(bank, now: at(2026, 12, 17))
        XCTAssertNil(center.question(for: card, now: at(2026, 12, 17)))
        XCTAssertNil(center.question(for: bank, now: at(2026, 12, 17)))
        XCTAssertEqual(center.followUps.first { $0.accountId == card }?.expected?.day, key(2027, 1, 15))
        XCTAssertNil(center.followUps.first { $0.accountId == bank }?.expected)
        asked = await scheduler.asked
        XCTAssertEqual(asked, 1)
        XCTAssertEqual(Array(center.reminderDays(now: at(2026, 12, 17)).keys), [key(2027, 1, 17)])
    }

    func testTheNotificationSaysNothingPrivateAndGoesWhenTheStatementIsHere() async throws {
        let card = try account("Secret Gold Card")
        try add(card, issued: at(2026, 12, 15), end: nil, imported: at(2026, 12, 17))
        await center.turnOn(card, now: at(2026, 12, 17))
        await app.dailyReminders.refresh(now: at(2026, 12, 17)).value
        var pending = await scheduler.pending
        XCTAssertEqual(pending.count, 1, "the daily reminder is off; this one was asked for")
        for r in pending.values {
            XCTAssertFalse((r.title + r.body + r.id).localizedCaseInsensitiveContains("gold"))
            XCTAssertNil((r.title + r.body).range(of: #"\d"#, options: .regularExpression))
            XCTAssertFalse(r.id.contains(card.uuidString))
        }
        try add(card, issued: at(2027, 1, 15), end: nil, imported: at(2027, 1, 17))
        await app.dailyReminders.refresh(now: at(2027, 1, 17)).value
        pending = await scheduler.pending
        XCTAssertEqual(pending.values.map { DayKey($0.fireDate, calendar: calendar) }, [key(2027, 2, 17)])
    }

    func testWithoutPermissionHomeStillHasTheCard() async throws {
        try make(.notDetermined, grants: false)
        let card = try account("Card")
        try add(card, issued: at(2026, 12, 15), end: nil, imported: at(2026, 12, 17))
        let comes = await center.turnOn(card, now: at(2026, 12, 17))
        XCTAssertFalse(comes)
        center.refresh(now: at(2027, 1, 16))
        let f = try XCTUnwrap(center.followUps.first)
        XCTAssertEqual(f.status, .expected)
        XCTAssertTrue(StatementFollowUpRules.showsCard(f, today: key(2027, 1, 16)))
    }

    func testLaterSkipAndAChosenDate() async throws {
        let card = try account("Card")
        try add(card, issued: at(2026, 12, 15), end: nil, imported: at(2026, 12, 17))
        await center.turnOn(card, chosenDay: key(2027, 1, 20), now: at(2026, 12, 17))
        XCTAssertEqual(center.followUps.first?.expected, StatementDate(day: key(2027, 1, 20), source: .entered))
        center.snooze(card, now: at(2027, 1, 22))
        XCTAssertEqual(center.followUps.first?.status, .snoozed)
        center.refresh(now: at(2027, 1, 24))
        XCTAssertEqual(center.followUps.first?.status, .waitingForImport)
        center.skip(card, now: at(2027, 1, 24))
        XCTAssertNotEqual(center.followUps.first?.expected?.day, key(2027, 1, 20))
    }

    func testFinishingAReviewIsWrittenDownOnce() throws {
        let card = try account("Card")
        let s = try add(card, issued: at(2026, 12, 15), end: nil, imported: at(2026, 12, 17))
        s.reconciliationStatus = .reconciled
        try app.persistence.context.save()
        center.refresh(now: at(2026, 12, 18))
        center.refresh(now: at(2026, 12, 25))
        XCTAssertEqual(center.times(s.id)?.reconciledAt, at(2026, 12, 18))
        XCTAssertEqual(center.followUps.first?.status, .completed)
    }

    func testDeletedStatementsRestoredOnesAndDeleteAllData() async throws {
        let card = try account("Card")
        let s = try add(card, issued: at(2026, 12, 15), end: nil, imported: at(2026, 12, 17))
        await center.turnOn(card, now: at(2026, 12, 17))
        let id = s.id
        app.persistence.context.delete(s)
        try app.persistence.context.save()
        center.refresh(now: at(2026, 12, 18))
        XCTAssertNil(center.times(id))
        // From a backup: there, without a day of import to learn from.
        try add(card, issued: nil, end: at(2026, 11, 12), imported: at(2026, 12, 18), followed: false)
        XCTAssertNil(center.account(card)?.statements.first?.history.imported)
        center.erase()
        XCTAssertFalse(center.schedule(card).isOn)
        XCTAssertNil(defaults.data(forKey: StatementFollowUpStore.key))
        XCTAssertTrue(center.reminderDays(now: at(2026, 12, 18)).isEmpty)
    }

    func testDamagedNotesAreDroppedNotTrusted() {
        defaults.set(Data("not json".utf8), forKey: StatementFollowUpStore.key)
        XCTAssertEqual(StatementFollowUpStore(defaults: defaults).state, StatementFollowUpState())
        XCTAssertNil(defaults.data(forKey: StatementFollowUpStore.key))
    }
}
