import XCTest

/// The cards of Getting Started (`fc-35…`), copying a passphrase and sealing a snapshot (`fc-36…`), and opening one
/// (`fc-37…`), with synthetic demo data. For opening, a made-up file stands in for Apple's file picker; one test tries the
/// whole way through the real share sheet and picker, and is skipped where the simulator doesn't offer them.
final class CardsAndFamilyUITests: EntryUITestCase {
    // MARK: Getting Started

    @MainActor func testSeveralCardsAreNamedCorrectedAndRemoved() throws {
        let app = launch(nil)
        guard openGuide(app) else { return }
        XCTAssertFalse(element("onboarding.applePay", in: app).exists, "No account for Apple Pay is asked for.")
        let debit = names("debitCard", in: app), credit = names("creditCard", in: app)

        guard addCard("debitCard", "Synthetic Travel Debit", in: app), addCard("debitCard", "everyday debit", in: app) else { return }
        XCTAssertTrue(text("is already added. Use a different name", in: app).waitForExistence(timeout: 5), "A name that is taken says so.")
        capture("fc-35a-a-name-that-is-taken")
        // Corrected in place.
        let second = debit.element(boundBy: 1)
        guard reach(second, in: app) else { return }
        type("Synthetic Joint Debit", into: second)
        // Return puts the keyboard away: a drag that starts on its keys doesn't scroll the page.
        second.typeText("\n")
        settle()
        XCTAssertFalse(text("is already added. Use a different name", in: app).exists)

        guard addCard("creditCard", "Synthetic Gold", in: app), addCard("creditCard", "Synthetic Store", in: app),
              addCard("creditCard", "Synthetic Mistake", in: app) else { return }
        XCTAssertEqual(credit.count, 3)
        let remove = app.buttons["Remove Synthetic Mistake"].firstMatch
        guard reach(remove, in: app) else { return }
        remove.tap()
        settle()
        XCTAssertEqual(credit.count, 2, "Only that card is taken away.")
        capture("fc-35b-several-named-cards")

        guard finishGuide(app, expecting: "4 added") else { return }
        let methods = app.buttons["Payment Methods"].firstMatch
        guard openSettings(methods, in: app, page: "Payment Methods") else { return }
        for name in ["Synthetic Travel Debit", "Synthetic Joint Debit", "Synthetic Gold", "Synthetic Store", "Everyday Debit", "Rewards Credit Card"] {
            XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).count, 1, "\(name) is there once.")
        }
        XCTAssertFalse(text("Synthetic Mistake", in: app).exists)
        capture("fc-35c-in-payment-methods")
        app.navigationBars.buttons.firstMatch.tap()
        settle()

        // Opened again: what is there is named, and leaving without choosing changes nothing.
        guard openGuide(app) else { return }
        XCTAssertTrue(text("Synthetic Joint Debit", in: app).exists)
        XCTAssertEqual(debit.count, 0)
        capture("fc-35d-opened-again")
        guard finishGuide(app, expecting: "already set up") else { return }
        XCTAssertTrue(app.tabBars.buttons["Settings"].firstMatch.waitForExistence(timeout: 10))
    }

    @MainActor func testTheGuideCanBeSkipped() throws {
        let app = launch(nil)
        guard openSettings(app.buttons["Getting Started"].firstMatch, in: app, page: nil) else { return }
        let skip = app.buttons["Not now"].firstMatch
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        skip.tap()
        XCTAssertTrue(app.tabBars.buttons["Settings"].firstMatch.waitForExistence(timeout: 10), "Straight back to the app.")
    }

    // MARK: Family Sharing: making one

    @MainActor func testThePassphraseIsCopiedAndTheFileIsSealed() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark), ("largest", Self.largest)] {
            let app = launch(nil, extra)
            guard openComposer(app) else { continue }
            let copy = element("family.copyPassphrase", in: app)
            guard reach(copy, in: app) else { continue }
            capture("fc-36a-passphrase-\(name)")
            copy.tap()
            XCTAssertTrue(app.buttons["Copied!"].firstMatch.waitForExistence(timeout: 1.5), name)
            capture("fc-36b-copied-\(name)")
            XCTAssertTrue(app.buttons["Copy Passphrase"].firstMatch.waitForExistence(timeout: 5), "Back after a moment, \(name).")
            let create = app.buttons["Create the Sealed File"].firstMatch
            guard reach(create, in: app) else { continue }
            create.tap()
            XCTAssertTrue(app.buttons["Share the File"].firstMatch.waitForExistence(timeout: 30), name)
            settle()
            capture("fc-36c-sealed-\(name)")
        }
    }

    // MARK: Family Sharing: opening one

    @MainActor func testAWrongPassphraseSaysSoAndTheRightOneOpensIt() throws {
        let app = launch("familySnapshot")
        guard openFamily(app) else { return }
        app.buttons["Open a Snapshot"].firstMatch.tap()
        let field = element("family.open.passphrase", in: app)
        guard field.waitForExistence(timeout: 15) else { return XCTFail("No passphrase is asked for.") }
        let open = app.navigationBars.buttons["Open"].firstMatch
        XCTAssertFalse(open.isEnabled, "Nothing to open it with yet.")
        type("WRONG-PASS-WRONG", into: field)
        open.tap()
        XCTAssertTrue(text("The passphrase doesn't match", in: app).waitForExistence(timeout: 30))
        capture("fc-37a-wrong-passphrase")

        // Small letters and a space after it, as out of a message.
        type("demx-pass-fkrp-ctur-esxx ", into: field)
        open.tap()
        XCTAssertTrue(app.navigationBars["Family Snapshot"].firstMatch.waitForExistence(timeout: 30) || app.navigationBars["Snapshot"].firstMatch.exists)
        XCTAssertTrue(text("Shared by Sam", in: app).waitForExistence(timeout: 5))
        XCTAssertTrue(text("It isn't added to your own records", in: app).exists)
        settle()
        capture("fc-37b-opened")
        swipeUp(app)
        capture("fc-37c-opened-lower")
        app.buttons["Done"].firstMatch.tap()

        let kept = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Shared by Sam'")).firstMatch
        XCTAssertTrue(kept.waitForExistence(timeout: 10), "Kept to look at again.")
        settle()
        capture("fc-37d-shared-with-you")
        kept.tap()
        XCTAssertTrue(text("Beach trip", in: app).waitForExistence(timeout: 5) || reach(text("Beach trip", in: app), in: app))
    }

    @MainActor func testFilesThatDoNotOpenSayWhy() throws {
        for (state, words) in [("familyTooLarge", "was changed after it was made"), ("familyNewer", "newer version of TallySeam"), ("familyBackup", "is a TallySeam backup")] {
            let app = launch(state)
            guard openFamily(app) else { continue }
            app.buttons["Open a Snapshot"].firstMatch.tap()
            let alert = app.alerts["Couldn't Open"].firstMatch
            XCTAssertTrue(alert.waitForExistence(timeout: 15), state)
            XCTAssertTrue(text(words, in: app).exists, state)
            capture("fc-37e-\(state)")
            alert.buttons["OK"].firstMatch.tap()
        }
        let app = launch("familyCutShort")
        guard openFamily(app) else { return }
        app.buttons["Open a Snapshot"].firstMatch.tap()
        let field = element("family.open.passphrase", in: app)
        guard field.waitForExistence(timeout: 15) else { return XCTFail("No passphrase is asked for.") }
        type("DEMX-PASS-FKRP-CTUR-ESXX", into: field)
        app.navigationBars.buttons["Open"].firstMatch.tap()
        XCTAssertTrue(text("or the file is damaged", in: app).waitForExistence(timeout: 30))
        capture("fc-37e-familyCutShort")
    }

    /// Made, saved with the real share sheet, and opened again with the real file picker.
    @MainActor func testMyOwnSnapshotGoesThroughFilesAndBack() throws {
        let app = launch(nil)
        guard openComposer(app) else { return }
        let passphrase = element("family.passphrase", in: app)
        guard reach(passphrase, in: app), let words = passphrase.value as? String else { return XCTFail("No passphrase.") }
        let create = app.buttons["Create the Sealed File"].firstMatch, share = app.buttons["Share the File"].firstMatch
        guard reach(create, in: app) else { return }
        create.tap()
        XCTAssertTrue(share.waitForExistence(timeout: 30))
        guard reach(share, in: app) else { return }
        share.tap()
        settle(3)
        XCTAssertFalse(text(words, in: app).exists, "The passphrase isn't in what is shared.")
        capture("fc-36d-share-sheet-real")
        let save = app.descendants(matching: .any).matching(NSPredicate(format: "label == 'Save to Files'")).firstMatch
        if !save.exists { app.swipeUp(); settle() }
        guard save.waitForExistence(timeout: 5), save.isHittable else { throw XCTSkip("This simulator's share sheet doesn't offer Files.") }
        save.tap()
        let confirm = app.navigationBars.buttons["Save"].firstMatch
        guard confirm.waitForExistence(timeout: 15), confirm.isEnabled else { throw XCTSkip("Files has no place to save on this simulator.") }
        confirm.tap()
        settle(2)
        let replace = app.buttons["Replace"].firstMatch
        if replace.exists { replace.tap(); settle(2) }
        app.navigationBars.buttons["Done"].firstMatch.tap()
        settle()

        let open = app.buttons["Open a Snapshot"].firstMatch
        guard open.waitForExistence(timeout: 10), reach(open, in: app) else { return }
        open.tap()
        let file = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'TallySeam Family'")).firstMatch
        guard file.waitForExistence(timeout: 15), file.isHittable else { throw XCTSkip("The file picker doesn't show the saved file.") }
        file.tap()
        let field = element("family.open.passphrase", in: app)
        guard field.waitForExistence(timeout: 20) else { return XCTFail("The file wasn't read.") }
        type(words, into: field)
        app.navigationBars.buttons["Open"].firstMatch.tap()
        XCTAssertTrue(text("It isn't added to your own records", in: app).waitForExistence(timeout: 30), "My own snapshot opens on the same iPhone.")
        capture("fc-37f-my-own-snapshot")
    }

    // MARK: Steps

    @MainActor
    private func openGuide(_ app: XCUIApplication) -> Bool {
        guard openSettings(app.buttons["Getting Started"].firstMatch, in: app, page: nil) else { return false }
        let start = app.buttons["Get started"].firstMatch
        guard start.waitForExistence(timeout: 10) else { XCTFail("The guide did not open."); return false }
        start.tap()
        settle()
        // Only the cards are set up here.
        let payment = element("setup.choose.payment", in: app)
        guard reach(payment, in: app) else { return false }
        payment.tap()
        element("onboarding.primary", in: app).tap()
        let isOpen = text("How do you usually pay?", in: app).waitForExistence(timeout: 10)
        XCTAssertTrue(isOpen, "The cards come next.")
        settle()
        return isOpen
    }

    /// Continues to the summary, checks its line about the cards, and saves by going to Home.
    @MainActor
    private func finishGuide(_ app: XCUIApplication, expecting words: String) -> Bool {
        element("onboarding.primary", in: app).tap()
        let line = element("setup.summary.payment", in: app)
        guard line.waitForExistence(timeout: 10) else { XCTFail("No summary."); return false }
        XCTAssertTrue(line.label.contains(words), line.label)
        let home = app.buttons["Explore Home"].firstMatch
        guard home.waitForExistence(timeout: 5) else { XCTFail("No way to Home."); return false }
        home.tap()
        settle()
        return true
    }

    @MainActor
    private func names(_ kind: String, in app: XCUIApplication) -> XCUIElementQuery {
        app.textFields.matching(identifier: "onboarding.\(kind).name")
    }

    /// Adds one more card with this name. The field for it takes the keyboard by itself.
    @MainActor
    private func addCard(_ kind: String, _ name: String, in app: XCUIApplication) -> Bool {
        let another = element("onboarding.\(kind).add", in: app)
        guard reach(another, in: app) else { return false }
        let fields = names(kind, in: app), before = fields.count
        another.tap()
        settle()
        // A busy simulator can miss the tap. The new field takes the keyboard, so without a keyboard nothing was added.
        if fields.count == before, !app.keyboards.firstMatch.exists, another.isHittable { another.tap(); settle() }
        XCTAssertEqual(fields.count, before + 1, "One more \(kind).")
        guard fields.count > before else { return false }
        let field = fields.element(boundBy: before)
        if !app.keyboards.firstMatch.exists { field.tap() }
        field.typeText("\(name)\n")
        settle()
        XCTAssertEqual(field.value as? String, name)
        return true
    }

    /// Replaces what is in a field.
    @MainActor
    private func type(_ words: String, into field: XCUIElement) {
        _ = replaceText(in: field, with: words, app: XCUIApplication())
        settle()
    }

    @MainActor
    private func openFamily(_ app: XCUIApplication) -> Bool {
        openSettings(app.buttons["Family Sharing"].firstMatch, in: app, page: "Family Sharing")
    }

    @MainActor
    private func openComposer(_ app: XCUIApplication) -> Bool {
        guard openFamily(app) else { return false }
        app.buttons["Share a Family Snapshot"].firstMatch.tap()
        let open = app.navigationBars["Share a Snapshot"].firstMatch.waitForExistence(timeout: 10)
        XCTAssertTrue(open)
        settle()
        return open
    }
}
