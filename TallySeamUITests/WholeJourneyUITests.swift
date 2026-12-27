import XCTest

/// Two journeys from their first tap to their last (`wj-…`), on synthetic data: a statement until it is reconciled, and an
/// encrypted backup until everything is back after Delete All Data.
final class WholeJourneyUITests: EntryUITestCase {
    // MARK: A statement

    /// A PDF is read, saved, and each of its lines settled. The balance on it adds up, so at the end it is reconciled.
    @MainActor func testAStatementIsReconciledLineByLine() throws {
        let app = launch(nil, ["--tallyseam-share=statement"])
        XCTAssertTrue(app.navigationBars["Shared with TallySeam"].waitForExistence(timeout: 90))
        settle()
        element("shared.review.0", in: app).tap()
        guard text("Document type", in: app).waitForExistence(timeout: 60) else { return XCTFail("The statement review didn't open.") }
        let save = app.buttons["Save & Find Matches"].firstMatch
        guard reach(save, in: app) else { return }
        if !save.isEnabled {
            // No account matches by itself: choose the first one offered.
            let picker = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Statement account'")).firstMatch
            guard reach(picker, in: app) else { return }
            picker.tap()
            let choice = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Checking' OR label CONTAINS 'Debit' OR label CONTAINS 'Bank'")).firstMatch
            guard choice.waitForExistence(timeout: 5) else { capture("wj-statement-no-account"); return XCTFail("No account to choose.") }
            choice.tap()
            settle()
        }
        XCTAssertTrue(save.isEnabled, "The statement can be saved.")
        save.tap()
        guard text("0 of 4 lines reviewed", in: app).waitForExistence(timeout: 60) else { capture("wj-statement-not-saved"); return XCTFail("The saved statement didn't open.") }
        capture("wj-statement-saved")

        let lines = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'statement.line.'"))
        guard reach(lines.firstMatch, in: app) else { return }
        // Rows leave the list of elements while they are off the screen, so their names are kept.
        var names: [String] = []
        for _ in 0..<4 where names.count < 4 {
            for id in lines.allElementsBoundByIndex.map(\.identifier) where !names.contains(id) { names.append(id) }
            if names.count < 4 { swipeUp(app) }
        }
        XCTAssertEqual(names.count, 4, "\(names)")
        for (i, name) in names.enumerated() {
            let line = element(name, in: app)
            guard reach(line, in: app) else { return }
            line.tap()
            guard app.navigationBars["Review Line"].waitForExistence(timeout: 10) else { return XCTFail("\(name) didn't open.") }
            let confirm = app.buttons["Confirm Match"].firstMatch
            if confirm.waitForExistence(timeout: 2), confirm.isHittable {
                confirm.tap()
            } else {
                let add = app.buttons["Add as New Transaction"].firstMatch
                guard reach(add, in: app) else { return }
                add.tap()
                let record = app.buttons["Add Transaction"].firstMatch
                guard record.waitForExistence(timeout: 10), reach(record, in: app) else { return }
                record.tap()
            }
            let settled = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Confirmed' OR label == 'Added as a new transaction'")).firstMatch
            XCTAssertTrue(settled.waitForExistence(timeout: 10), "\(name) is settled.")
            if i == 0 { capture("wj-statement-line") }
            app.navigationBars["Review Line"].buttons["Done"].firstMatch.tap()
            XCTAssertTrue(gone(app.navigationBars["Review Line"].firstMatch))
            settle()
        }
        let reconciled = text("Reconciled: every line reviewed and the balance verified", in: app)
        guard reach(reconciled, in: app, down: true) else { capture("wj-statement-not-reconciled"); return }
        capture("wj-statement-reconciled")
        // The count stands above it, and leaves the list of elements while it is off the screen.
        let count = text("4 of 4 lines reviewed", in: app)
        for _ in 0..<4 where !count.exists { swipeDown(app) }
        XCTAssertTrue(count.exists, "Every line is counted.")
    }

    // MARK: A backup

    /// Made, saved with the real file picker, everything deleted, and restored from the file: the same records are back.
    @MainActor func testABackupBringsEverythingBack() throws {
        let app = launch(nil)
        let before = figures(app)
        XCTAssertFalse(before.isEmpty, "Home shows amounts.")
        guard openData(app) else { return }
        app.buttons["Export Encrypted Backup"].firstMatch.tap()
        let password = app.secureTextFields["Password"].firstMatch, again = app.secureTextFields["Confirm password"].firstMatch
        XCTAssertTrue(password.waitForExistence(timeout: 10))
        // Made up here, for this file only.
        let words = "synthetic-backup-2041"
        password.tap(); password.typeText(words)
        again.tap(); again.typeText(words)
        let export = app.navigationBars["Encrypt Backup"].buttons["Export"].firstMatch
        XCTAssertTrue(export.isEnabled)
        export.tap()
        let save = app.navigationBars.buttons.matching(NSPredicate(format: "label == 'Save' OR label == 'Move'")).firstMatch
        guard save.waitForExistence(timeout: 60), save.isEnabled else { capture("wj-backup-no-place"); return XCTFail("Files offers no place to save.") }
        capture("wj-backup-save")
        save.tap()
        let replace = app.buttons["Replace"].firstMatch
        if replace.waitForExistence(timeout: 3) { replace.tap() }
        guard answer(app, containing: "Backup saved") else { return }

        let delete = app.buttons["Delete All Data"].firstMatch
        guard reach(delete, in: app) else { return }
        delete.tap()
        let field = app.textFields["DELETE"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        // The empty field shows the word to type, so its value says nothing. The button below is only enabled by the typed word.
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "The keyboard opens.")
        // Return closes the keyboard, which covers the button.
        field.typeText("DELETE\n")
        XCTAssertTrue(gone(app.keyboards.firstMatch), "The keyboard closes.")
        settle()
        let sure = app.buttons.matching(NSPredicate(format: "label == 'Delete All Data'")).allElementsBoundByIndex.last { $0.exists && $0.isEnabled && $0.isHittable }
        guard let sure else { capture("wj-backup-no-delete"); return XCTFail("Delete All Data can't be tapped.") }
        sure.tap()
        let ok = app.alerts.buttons["OK"].firstMatch
        if ok.waitForExistence(timeout: 20) { ok.tap(); settle() }
        // The welcome guide of an empty app.
        let skip = app.buttons["Skip for now"].firstMatch
        if skip.waitForExistence(timeout: 8) { skip.tap(); settle(2) }
        app.tabBars.buttons["Transactions"].firstMatch.tap()
        settle(2)
        XCTAssertFalse(text("Fresh Mart", in: app).exists, "Everything is deleted.")
        capture("wj-backup-deleted")

        if !app.buttons["Import Backup"].firstMatch.exists { guard openData(app) else { return } }
        app.buttons["Import Backup"].firstMatch.tap()
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'TallySeam' AND label CONTAINS[c] 'backup'")).firstMatch
        if !file.waitForExistence(timeout: 10) {
            // Files can open on its recent files, which don't list the new one yet.
            let browse = app.buttons["Browse"].firstMatch
            if browse.exists { browse.tap(); settle(2) }
            let phone = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'On My iPhone'")).firstMatch
            if !file.exists, phone.waitForExistence(timeout: 5), phone.isHittable { phone.tap() }
        }
        guard file.waitForExistence(timeout: 20) else { capture("wj-backup-no-file"); return XCTFail("The file picker doesn't show the backup.") }
        file.tap()
        let open = app.navigationBars["Open Backup"]
        XCTAssertTrue(open.waitForExistence(timeout: 20))
        password.tap(); password.typeText(words)
        open.buttons["Import"].firstMatch.tap()
        guard answer(app, containing: "Added ") else { return }
        capture("wj-backup-restored")
        app.tabBars.buttons["Home"].firstMatch.tap()
        settle(3)
        XCTAssertEqual(figures(app), before, "Home shows the same amounts as before.")
        capture("wj-backup-home")
    }

    /// The month's income, expenses and net on Home.
    @MainActor
    private func figures(_ app: XCUIApplication) -> [String] {
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        settle(3)
        return ["Income", "Expenses", "Net Cash Flow"].compactMap { name in
            let card = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS '$'", name)).firstMatch
            return card.waitForExistence(timeout: 5) ? card.label : nil
        }
    }

    @MainActor
    private func openData(_ app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Settings"].firstMatch
        tab.tap()
        settle()
        if app.buttons["Import Backup"].firstMatch.exists { return true }
        // Still open from the step before, but scrolled to its end.
        if app.navigationBars["Backup & Data"].exists { return reach(app.buttons["Import Backup"].firstMatch, in: app, down: true) }
        let row = app.buttons["Backup & Data"].firstMatch
        guard reach(row, in: app) else { return false }
        row.tap()
        return app.buttons["Import Backup"].firstMatch.waitForExistence(timeout: 10)
    }

    /// Reads the message TallySeam shows at the end of a step and closes it.
    @MainActor
    private func answer(_ app: XCUIApplication, containing words: String) -> Bool {
        let alert = app.alerts.firstMatch
        guard alert.waitForExistence(timeout: 90) else { capture("wj-no-answer"); XCTFail("No message with \"\(words)\"."); return false }
        let said = alert.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ")
        XCTAssertTrue(said.contains(words), said)
        alert.buttons["OK"].firstMatch.tap()
        settle()
        return said.contains(words)
    }
}
