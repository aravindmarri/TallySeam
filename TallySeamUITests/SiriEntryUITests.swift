import XCTest

/// "Add an Entry" from the moment Siri or Shortcuts hands over: waiting behind the app lock, the review with what was
/// recognized, and what is left to the person. Each step takes its picture (`fc-28…`, `fc-29…`).
///
/// A UI test can't speak to Siri, so Siri's own screen is in none of these pictures. The app's own action is run with the
/// words Siri would have passed on; everything after that is the app as it is. `testTheActionInTheShortcutsApp` opens
/// Apple's real Shortcuts app, and is skipped where a simulator doesn't list the app's actions.
final class SiriEntryUITests: EntryUITestCase {
    // MARK: The hand-over

    /// What was said waits behind the lock and can't be read there. It opens once TallySeam is unlocked.
    @MainActor func testTheSentenceWaitsBehindTheLock() throws {
        let app = launch("siriLocked")
        XCTAssertTrue(app.staticTexts["TallySeam is Locked"].firstMatch.waitForExistence(timeout: 90))
        for words in ["Corner Cafe", "Spent", "lunch", "15"] { XCTAssertFalse(text(words, in: app).exists, "\(words) can't be read while locked.") }
        capture("fc-28a-handed-over-while-locked")
        XCTAssertTrue(app.navigationBars["Review Payment"].firstMatch.waitForExistence(timeout: 25), "After unlocking, at the review.")
        settle()
        capture("fc-28b-opens-after-unlocking")
    }

    /// A form that is open stays as it is, with what was typed. The review opens once the form is closed.
    @MainActor func testTheSentenceWaitsForAnOpenForm() throws {
        let app = launch("siriReturning")
        guard openSettings(app.buttons["Payment Methods"].firstMatch, in: app, page: "Payment Methods") else { return }
        app.buttons["Add payment method"].firstMatch.tap()
        let one = app.buttons["Add One"].firstMatch
        guard one.waitForExistence(timeout: 5) else { return XCTFail("No menu.") }
        one.tap()
        let nickname = app.textFields["Nickname (optional)"].firstMatch
        guard nickname.waitForExistence(timeout: 10), reach(nickname, in: app) else { return }
        nickname.tap()
        nickname.typeText("Synthetic")
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 10))
        app.activate()
        settle(4)
        XCTAssertFalse(app.navigationBars["Review Payment"].exists, "Nothing opens over the form.")
        XCTAssertEqual(nickname.value as? String, "Synthetic", "What was typed is still there.")
        app.navigationBars["New Payment Method"].buttons["Cancel"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Review Payment"].firstMatch.waitForExistence(timeout: 15), "The sentence wasn't lost.")
        XCTAssertTrue(text("Corner Cafe", in: app).exists)
    }

    @MainActor func testTheGuideSaysWhatToSay() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark), ("largest", Self.largest)] {
            let app = launch(nil, extra)
            guard openSettings(element("settings.siriShortcuts", in: app), in: app, page: "Siri & Shortcuts") else { continue }
            XCTAssertTrue(text("Add an entry in TallySeam", in: app).exists, name)
            capture("fc-28c-guide-\(name)")
            let trySentence = element("siriGuide.try", in: app)
            guard reach(trySentence, in: app) else { continue }
            capture("fc-28d-guide-examples-\(name)")
            trySentence.tap()
            XCTAssertTrue(app.navigationBars["Tally Voice"].firstMatch.waitForExistence(timeout: 10), "Tries it in Tally Voice, \(name).")
        }
    }

    /// Apple's own app, as far as a test can drive it. Not Siri.
    @MainActor func testTheActionInTheShortcutsApp() throws {
        // Opening TallySeam once lets iOS list its actions.
        let app = launch(nil)
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        settle(3)
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        shortcuts.launch()
        guard shortcuts.wait(for: .runningForeground, timeout: 30) else { throw XCTSkip("The Shortcuts app isn't on this simulator.") }
        settle(3)
        for label in ["Continue", "Get Started", "Not Now"] where shortcuts.buttons[label].firstMatch.exists { shortcuts.buttons[label].firstMatch.tap(); settle(2) }
        let action = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Add an Entry'")).firstMatch
        if !action.exists {
            let ours = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'TallySeam'")).firstMatch
            guard ours.waitForExistence(timeout: 15), ours.isHittable else { throw XCTSkip("This simulator doesn't list the app's shortcuts.") }
            ours.tap()
            settle(2)
        }
        guard action.waitForExistence(timeout: 10), action.isHittable else { throw XCTSkip("This simulator doesn't list Add an Entry.") }
        capture("fc-28e-shortcuts-app-real")
        action.tap()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for place in [springboard, shortcuts, app] where text("What did you spend or receive?", in: place).waitForExistence(timeout: 6) {
            capture("fc-28f-shortcuts-asks-real")
            break
        }
    }

    // MARK: The review

    /// Everything that was said is filled in, and nothing is recorded until the person does it.
    @MainActor func testTheReviewShowsWhatWasRecognized() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark), ("largest", Self.largest)] {
            let app = launch("siriSentence", extra)
            guard app.navigationBars["Review Payment"].firstMatch.waitForExistence(timeout: 90) else { XCTFail("No review, \(name)."); continue }
            settle()
            XCTAssertTrue(text("Corner Cafe", in: app).exists, "The sentence is at the top, \(name).")
            capture("fc-29a-review-\(name)")
            let amount = app.textFields["Amount"].firstMatch
            guard reach(amount, in: app) else { continue }
            XCTAssertTrue((amount.value as? String ?? "").contains("15"), "\(amount.value ?? ""), \(name)")
            capture("fc-29b-review-amount-\(name)")
            guard name == "light" else { continue }
            for page in 0..<4 { swipeUp(app); capture("fc-29c-review-\(page + 1)") }
            let save = app.buttons["Save to Inbox"].firstMatch
            guard reach(save, in: app) else { continue }
            save.tap()
            XCTAssertTrue(text("Saved to Inbox", in: app).waitForExistence(timeout: 10), "Finish later.")
            settle()
            capture("fc-29d-saved-to-inbox")
        }
    }

    /// Two amounts: both are offered and none is chosen, so it can't be recorded yet.
    @MainActor func testWhatIsUnclearIsLeftToThePerson() throws {
        let app = launch("siriUnclear")
        guard app.navigationBars["Review Payment"].firstMatch.waitForExistence(timeout: 90) else { return XCTFail("No review.") }
        settle()
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS '$20.00'")).firstMatch
        guard reach(first, in: app) else { return }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS '$25.00'")).firstMatch.exists)
        capture("fc-29e-two-amounts")
        // Not the "Record as" menu further up, which can always be used.
        let record = app.buttons["Record Expense"].firstMatch
        guard reach(record, in: app) else { return }
        XCTAssertFalse(record.isEnabled, "Not before an amount is chosen.")
    }

    /// "Prepare an Entry" with values a shortcut already has.
    @MainActor func testPreparedValuesOpenTheSameReview() throws {
        let app = launch("siriDetails")
        guard app.navigationBars["Review Payment"].firstMatch.waitForExistence(timeout: 90) else { return XCTFail("No review.") }
        settle()
        XCTAssertTrue(text("Synthetic Payroll", in: app).exists)
        capture("fc-29f-from-a-shortcut")
        let discard = app.buttons["Discard This Payment"].firstMatch
        guard reach(discard, in: app) else { return }
        discard.tap()
        let alert = app.alerts["Discard this payment?"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5))
        alert.buttons["Discard"].firstMatch.tap()
        XCTAssertTrue(text("Nothing was saved from it.", in: app).waitForExistence(timeout: 10))
    }
}
