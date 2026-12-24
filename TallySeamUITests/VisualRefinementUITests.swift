import XCTest

/// The rules of the refined screens, checked on a Debug build with synthetic demo data: what Home shows and in which
/// order, controls that stay inside their cards, amounts that stay hidden, and achievements shared only when someone
/// asks. Run by hand through .github/workflows/ui-audit.yml (suite: visual). Nothing is sent anywhere.
final class VisualRefinementUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let extraLarge = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryXXXL"]
    private static let rightToLeft = ["-AppleTextDirection", "YES", "-NSForceRightToLeftWritingDirection", "YES"]
    private static let keepPrivacy = ["--tallyseam-screenshots-keep-privacy"]

    override func setUpWithError() throws { continueAfterFailure = true }

    // MARK: Home

    /// From the top: the month, the figures, recording, Today once, then the rest in the agreed order.
    @MainActor func testHomeShowsItsPartsOnceAndInOrder() throws {
        let app = launch()
        XCTAssertEqual(app.descendants(matching: .any).matching(identifier: "home.today.rings").count, 1, "Today is shown once.")
        let parts = [app.buttons["Previous month"], summary("Income", in: app), summary("Spent of Income", in: app), app.buttons["Add"],
                     element("home.today.rings", in: app), app.staticTexts["Budget Progress"], element("home.netWorth", in: app),
                     app.buttons["All bills"], app.staticTexts["Recent Transactions"], app.staticTexts["Spending Breakdown"],
                     app.staticTexts["Cash Flow"]]
        // The page is not a lazy one, so what is below the screen has its place already.
        var last: CGFloat = -.infinity
        for part in parts {
            guard part.firstMatch.waitForExistence(timeout: 5) else { XCTFail("Missing: \(part)"); continue }
            let y = part.firstMatch.frame.minY
            XCTAssertGreaterThanOrEqual(y, last, "\(part.firstMatch.label.prefix(40)) is out of order.")
            last = y
        }
    }

    @MainActor func testQuickActionsShareOneRowAndOpenWhatTheySay() throws {
        let app = launch()
        let buttons = quickActions(in: app)
        let screen = app.windows.firstMatch.frame
        for b in buttons {
            XCTAssertTrue(b.exists && b.isHittable, "\(b)")
            XCTAssertGreaterThanOrEqual(b.frame.height, 44)
            XCTAssertGreaterThanOrEqual(b.frame.width, 44)
            XCTAssertTrue(screen.contains(b.frame), "\(b.label) is inside the screen.")
        }
        XCTAssertLessThan((buttons.map(\.frame.midY).max() ?? 0) - (buttons.map(\.frame.midY).min() ?? 0), 2, "One row at the standard text size.")

        buttons[0].tap()
        XCTAssertTrue(app.textFields["quickAdd.amount"].firstMatch.waitForExistence(timeout: 10), "Add opens Quick Add.")
        leaveSheet(app)
        // The others open system pickers or ask for permission, so each gets a fresh launch.
        for (i, name) in [(1, "receipt"), (2, "screenshot"), (3, "speak")] {
            let fresh = launch()
            let b = quickActions(in: fresh)[i]
            b.tap()
            settle(3)
            XCTAssertFalse(b.exists && b.isHittable, "\(name) opens over Home.")
            capture("vr-opens-\(name)", fresh)
        }
    }

    @MainActor func testQuickActionsStayWholeAtLargerText() throws {
        for (extra, stacked) in [(Self.extraLarge, false), (Self.largest, true)] {
            let app = launch(extra)
            let buttons = quickActions(in: app)
            guard reach(buttons[3], in: app) else { continue }
            let screen = app.windows.firstMatch.frame
            for (i, b) in buttons.enumerated() {
                XCTAssertGreaterThanOrEqual(b.frame.minX, 0)
                XCTAssertLessThanOrEqual(b.frame.maxX, screen.maxX)
                XCTAssertGreaterThanOrEqual(b.frame.height, 44)
                for other in buttons[(i + 1)...] { XCTAssertTrue(b.frame.insetBy(dx: 1, dy: 1).intersection(other.frame).isNull, "They never overlap.") }
            }
            if stacked { XCTAssertEqual(Set(buttons.map { Int($0.frame.minX) }).count, 1, "One under the other.") }
            capture("vr-quick-actions-\(stacked ? "largest" : "extra-large")", app)
        }
    }

    // MARK: Forms

    @MainActor func testSubscriptionSwitchesStayInsideTheCard() throws { switchesStayInside([], "standard") }
    @MainActor func testSubscriptionSwitchesStayInsideTheCardAtTheLargestText() throws { switchesStayInside(Self.largest, "largest") }
    @MainActor func testSubscriptionSwitchesStayInsideTheCardRightToLeft() throws { switchesStayInside(Self.rightToLeft, "rtl") }

    @MainActor
    private func switchesStayInside(_ extra: [String], _ name: String) {
        let app = launch(extra)
        guard openSubscriptionForm(app) else { return }
        let screen = app.windows.firstMatch.frame
        let expected = ["Amount changes each time", "Paid automatically", "Remind me before it's due"]
        var seen = Set<String>()
        for page in 0..<12 {
            for s in app.switches.allElementsBoundByIndex where s.exists && s.isHittable {
                // 12 points on each side belong to the page and the card.
                XCTAssertGreaterThanOrEqual(s.frame.minX, 12, "\(s.label), \(name)")
                XCTAssertLessThanOrEqual(s.frame.maxX, screen.width - 12, "\(s.label), \(name)")
                seen.insert(s.label)
            }
            if page == 0 { capture("vr-switches-\(name)", app) }
            if seen.isSuperset(of: expected) { break }
            swipeUp(app)
        }
        for label in expected { XCTAssertTrue(seen.contains(label), "\(label) can be reached, \(name). Seen: \(seen.sorted())") }
        // Closing takes the rows away again.
        let more = element("obligation.more", in: app)
        guard reach(more, in: app, down: true) else { return }
        more.tap()
        settle()
        XCTAssertFalse(app.switches["Amount changes each time"].exists, "Closed again, \(name).")
    }

    /// The bar never covers a field that is scrolled up to it, with the keyboard shown and without.
    @MainActor func testTheKindsOfExpenseAreOneRowThatSlides() throws {
        for (name, extra) in [("standard", [String]()), ("largest", Self.largest)] {
            let app = launch(extra)
            let add = app.buttons["Add"].firstMatch
            guard reach(add, in: app) else { return }
            add.tap()
            XCTAssertTrue(app.textFields["quickAdd.amount"].firstMatch.waitForExistence(timeout: 10))
            let done = element("quickAdd.keyboardDone", in: app)
            if done.exists, done.isHittable { done.tap(); settle() }
            let kinds = ["regular", "bill", "subscription", "loanPayment", "cardPayment", "moneyLent"].map { element("quickAdd.kind.\($0)", in: app) }
            let line = kinds[0].frame.midY
            for k in kinds { XCTAssertEqual(k.frame.midY, line, accuracy: 1, "\(name): \(k.label) is in the same row.") }
            capture("vr-kinds-\(name)", app)
            guard slide(to: kinds[5], in: app) else { return }
            kinds[5].tap()
            settle()
            XCTAssertTrue(kinds[5].isSelected && kinds[5].isHittable, "\(name): the chosen one is in view.")
            capture("vr-kinds-end-\(name)", app)
        }
    }

    @MainActor func testTheBottomBarStaysClearOfTheForm() throws {
        for (extra, name) in [([String](), "standard"), (Self.largest, "largest")] {
            let app = launch(extra)
            guard openSubscriptionForm(app) else { continue }
            let save = element("quickAdd.save", in: app), later = element("quickAdd.later", in: app)
            let screen = app.windows.firstMatch.frame
            XCTAssertTrue(save.isHittable && later.isHittable, name)
            for b in [save, later] {
                XCTAssertTrue(screen.contains(b.frame), "\(b.label), \(name)")
                XCTAssertGreaterThanOrEqual(b.frame.height, 44)
            }
            XCTAssertTrue(save.frame.insetBy(dx: 1, dy: 1).intersection(later.frame).isNull, "Side by side or stacked, \(name).")
            for _ in 0..<16 { swipeUp(app, settling: 0.2) }
            settle()
            let end = element("obligation.effect", in: app)
            if end.exists { XCTAssertLessThanOrEqual(end.frame.maxY, min(save.frame.minY, later.frame.minY) + 1, "The end of the form clears the bar, \(name).") }
            capture("vr-bottom-bar-\(name)", app)
        }
    }

    // MARK: Hidden amounts

    @MainActor func testHidingIncomeLeavesNothingToWorkItOutFrom() throws {
        let app = launch()
        let income = try XCTUnwrap(money(in: summary("Income", in: app).label))
        let expenses = try XCTUnwrap(money(in: summary("Expenses", in: app).label))
        let net = try XCTUnwrap(money(in: summary("Net Cash Flow", in: app).label))
        element("home.hideIncome", in: app).tap()
        settle()
        XCTAssertEqual(element("home.hideIncome", in: app).label, "Income, hidden. Show income.")
        for name in ["Income", "Net Cash Flow", "Spent of Income"] { XCTAssertEqual(summary(name, in: app).label, "\(name), hidden") }
        XCTAssertEqual(money(in: summary("Expenses", in: app).label), expenses, "Expenses stay visible.")
        XCTAssertNotNil(money(in: element("home.netWorth", in: app).label), "Net worth is a separate choice.")
        capture("vr-income-hidden", app)
        for _ in 0..<7 {
            let read = everythingRead(app)
            XCTAssertFalse(read.contains(income), "The income is still said somewhere.")
            XCTAssertFalse(read.contains(net.replacingOccurrences(of: "-", with: "")), "The net cash flow is still said somewhere.")
            swipeUp(app)
        }
        let eye = element("home.hideIncome", in: app)
        guard reach(eye, in: app, down: true) else { return }
        eye.tap()
        settle()
        XCTAssertEqual(money(in: summary("Income", in: app).label), income, "The same income comes back.")
    }

    @MainActor func testHidingNetWorthCoversTheCardTheBreakdownAndTheScreen() throws {
        let app = launch()
        let card = element("home.netWorth", in: app)
        let shown = try XCTUnwrap(money(in: card.label))
        let breakdown = element("home.netWorth.breakdown", in: app)
        guard reach(breakdown, in: app) else { return }
        breakdown.tap()
        settle()
        XCTAssertEqual(breakdown.value as? String, "Expanded")
        XCTAssertTrue(app.navigationBars["Home"].exists, "Opening the parts stays on Home.")
        let eye = element("home.hideNetWorth", in: app)
        guard reach(eye, in: app, down: true) else { return }
        eye.tap()
        settle()
        XCTAssertTrue(app.navigationBars["Home"].exists, "The eye stays on Home.")
        XCTAssertEqual(eye.label, "Net worth, hidden. Show net worth.")
        XCTAssertNil(card.label.range(of: "$"), card.label)
        XCTAssertTrue(card.label.contains("Tracked Net Worth, hidden"))
        capture("vr-net-worth-hidden", app)
        guard reach(element("home.hideIncome", in: app), in: app, down: true) else { return }
        XCTAssertNotNil(money(in: summary("Income", in: app).label), "Income is a separate choice.")

        guard reach(card, in: app) else { return }
        card.tap()
        XCTAssertTrue(app.navigationBars["Net Worth"].waitForExistence(timeout: 10))
        for page in 0..<5 {
            // Home is still under this screen; only what is on this one counts.
            let read = app.staticTexts.allElementsBoundByIndex.filter(\.isHittable).map(\.label).joined(separator: "\n")
            XCTAssertNil(read.range(of: "$"), "Page \(page): \(read)")
            capture("vr-net-worth-details-hidden-\(page)", app)
            swipeUp(app)
        }
        let show = element("netWorth.hide", in: app)
        guard reach(show, in: app, down: true) else { return }
        show.tap()
        settle()
        XCTAssertEqual(money(in: element("netWorth.total", in: app).label), shown, "The same total comes back.")
    }

    /// The very first picture of the next launch already has the masks.
    @MainActor func testHiddenAmountsAreRememberedAcrossLaunches() throws {
        var app = launch()
        element("home.hideIncome", in: app).tap()
        settle()
        app.terminate()
        app = launch(Self.keepPrivacy)
        XCTAssertEqual(summary("Income", in: app).label, "Income, hidden")
        XCTAssertNotNil(money(in: element("home.netWorth", in: app).label))
        // Coming back from the background with the third choice on hides both.
        guard openSettings(app), reach(element("settings.hideInBackground", in: app), in: app) else { return }
        let background = app.switches["settings.hideInBackground"].firstMatch
        let income = app.switches["settings.hideIncome"].firstMatch, netWorth = app.switches["settings.hideNetWorth"].firstMatch
        // Three things have to be true first, each with its own message: the option is on, the amounts are shown, and TallySeam
        // really went to the background. A failure after them is the app's.
        guard flip(background, to: true), flip(income, to: false) else { return }
        XCTAssertEqual(background.value as? String, "1", "The option is still on before leaving.")
        XCTAssertEqual(netWorth.value as? String, "0", "Net worth is shown before leaving.")
        capture("vr-privacy-options", app)
        XCUIDevice.shared.press(.home)
        guard app.wait(for: .runningBackground, timeout: 15) else { return XCTFail("TallySeam didn't go to the background, so this says nothing about it.") }
        settle(2)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        settle(2)
        XCTAssertEqual(background.value as? String, "1", "The option stays on.")
        XCTAssertEqual(income.value as? String, "1", "Going to the background hides income.")
        XCTAssertEqual(netWorth.value as? String, "1", "Going to the background hides net worth.")
        app.tabBars.buttons["Home"].tap()
        settle()
        XCTAssertEqual(summary("Income", in: app).label, "Income, hidden")
        XCTAssertNil(element("home.netWorth", in: app).label.range(of: "$"))
    }

    // MARK: Sharing

    @MainActor func testAnEarnedAchievementOpensAPreviewAndNothingIsSentByItself() throws {
        let app = launch()
        guard openAchievements(app) else { return }
        let earned = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Getting Started, '")).firstMatch
        guard reach(earned, in: app) else { return }
        earned.tap()
        let share = element("achievement.share", in: app)
        XCTAssertTrue(share.waitForExistence(timeout: 10), "An earned achievement can be shared.")
        guard reach(share, in: app) else { return }
        share.tap()
        let preview = element("achievement.share.preview", in: app)
        XCTAssertTrue(preview.waitForExistence(timeout: 10), "The picture is shown first.")
        XCTAssertFalse(app.otherElements["ActivityListView"].exists, "Nothing is offered to other apps yet.")
        XCTAssertNil(preview.label.range(of: "$"))
        for (format, ratio) in [("Portrait", 1.25), ("Story", 16.0 / 9), ("Square", 1.0)] {
            app.buttons[format].firstMatch.tap()
            settle(1.5)
            XCTAssertEqual(Double(preview.frame.height / max(1, preview.frame.width)), ratio, accuracy: 0.03, format)
            capture("vr-share-\(format.lowercased())", app)
        }
        element("achievement.share.send", in: app).tap()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 20), "The system share sheet opens.")
        capture("vr-share-sheet", app)
        let close = app.buttons["Close"].firstMatch
        if close.exists, close.isHittable { close.tap() } else {
            // The half-height sheet closes with a tap on what is above it.
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            settle(1.5)
            if sheet.exists { sheet.swipeDown(velocity: .fast) }
        }
        settle(2)
        XCTAssertFalse(sheet.exists)
        XCTAssertTrue(preview.exists, "Closing the share sheet returns to the preview.")
        app.buttons["Done"].firstMatch.tap()
        settle()
        XCTAssertTrue(share.exists, "And Done returns to the achievement.")
    }

    @MainActor func testALockedAchievementHasNoShareButton() throws {
        let app = launch()
        guard openAchievements(app) else { return }
        let locked = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'A Year of Clarity, '")).firstMatch
        guard reach(locked, in: app, pages: 14) else { return }
        locked.tap()
        XCTAssertTrue(app.staticTexts["A Year of Clarity"].firstMatch.waitForExistence(timeout: 10))
        settle()
        XCTAssertFalse(element("achievement.share", in: app).exists)
        capture("vr-locked-achievement", app)
    }

    @MainActor func testACelebrationOffersSharingContinuingAndTheList() throws {
        let app = launch()
        guard let (replay, share, all) = replayCelebration(app, name: "standard") else { return }
        app.buttons["Continue"].firstMatch.tap()
        settle()
        XCTAssertFalse(share.exists, "Continue closes it.")
        replay.tap()
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        settle()
        all.tap()
        XCTAssertTrue(app.navigationBars["Achievements"].waitForExistence(timeout: 10), "See Achievements opens the list.")
    }

    /// The same at the largest text: the card scrolls when it is taller than the screen, so its last button can be reached.
    @MainActor func testACelebrationAtTheLargestText() throws {
        let app = launch(Self.largest)
        guard let (_, _, all) = replayCelebration(app, name: "largest") else { return }
        for _ in 0..<6 where !all.isHittable { swipeUp(app, x: 0.5) }
        XCTAssertTrue(all.isHittable, "The last button can be reached.")
        capture("vr-celebration-end-largest", app)
    }

    /// Opens an earned achievement and plays its celebration again: Replay, Share and See Achievements.
    @MainActor
    private func replayCelebration(_ app: XCUIApplication, name: String) -> (XCUIElement, XCUIElement, XCUIElement)? {
        guard openAchievements(app) else { return nil }
        // By its identifier: comparing the words of every element on this long page took longer than a query may.
        let earned = element("achievement.getting-started", in: app)
        guard reach(earned, in: app, pages: 20) else { return nil }
        earned.tap()
        settle()
        let replay = app.buttons["Replay Celebration"].firstMatch
        guard reach(replay, in: app, pages: 12) else { return nil }
        replay.tap()
        let share = element("celebration.share", in: app)
        XCTAssertTrue(share.waitForExistence(timeout: 10))
        settle()
        capture("vr-celebration-\(name)", app)
        XCTAssertTrue(app.buttons["Continue"].firstMatch.exists)
        let all = app.buttons["See Achievements"].firstMatch
        XCTAssertTrue(all.exists)
        return (replay, share, all)
    }

    // MARK: Getting Started and Family Sharing

    /// A card gets its own name, the name is still there after going back, and the card is in Payment Methods at the end.
    @MainActor func testGettingStartedAddsNamedCards() throws {
        for (name, extra) in [("standard", [String]()), ("largest", Self.largest)] {
            let app = launch(extra)
            let row = app.buttons["Getting Started"].firstMatch
            guard openSettings(app), reach(row, in: app, pages: 40) else { continue }
            row.tap()
            let start = app.buttons["Get started"].firstMatch
            guard start.waitForExistence(timeout: 10) else { XCTFail("The guide did not open, \(name)."); continue }
            start.tap()
            settle()
            // Only the cards are set up here.
            let payment = element("setup.choose.payment", in: app)
            guard reach(payment, in: app) else { continue }
            payment.tap()
            let primary = element("onboarding.primary", in: app)
            primary.tap()
            settle()
            XCTAssertFalse(element("onboarding.applePay", in: app).exists, "Apple Pay isn't a choice.")

            let another = element("onboarding.creditCard.add", in: app), field = element("onboarding.creditCard.name", in: app)
            guard reach(another, in: app) else { continue }
            another.tap()
            guard field.waitForExistence(timeout: 5) else { XCTFail("No name to fill in, \(name)."); continue }
            settle()
            if !app.keyboards.firstMatch.exists { field.tap() }
            field.typeText("Synthetic Gold")
            capture("vr-guide-typing-\(name)", app)
            field.typeText("\n")
            settle()
            XCTAssertTrue(primary.isHittable, "The buttons are back after typing, \(name).")

            app.navigationBars.buttons.firstMatch.tap()
            settle()
            primary.tap()
            settle()
            guard reach(field, in: app) else { continue }
            XCTAssertEqual(field.value as? String, "Synthetic Gold", "Kept while going back, \(name).")
            let screen = app.windows.firstMatch.frame
            let remove = element("onboarding.creditCard.remove", in: app)
            XCTAssertGreaterThanOrEqual(min(remove.frame.width, remove.frame.height), 44, name)
            for e in [field, remove] { XCTAssertTrue(e.frame.minX >= 12 && e.frame.maxX <= screen.width - 12, "\(e.label) is inside the card, \(name).") }
            capture("vr-guide-cards-\(name)", app)

            primary.tap()
            let home = app.buttons["Explore Home"].firstMatch
            guard home.waitForExistence(timeout: 10) else { XCTFail("No summary, \(name)."); continue }
            home.tap()
            let methods = app.buttons["Payment Methods"].firstMatch
            guard openSettings(app), reach(methods, in: app, pages: 40) else { continue }
            methods.tap()
            let saved = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Synthetic Gold'")).firstMatch
            settle()
            // At the largest text the card is below the first screen.
            XCTAssertTrue(reach(saved, in: app), "In Payment Methods at once, \(name).")
        }
    }

    /// Copy says that it copied, for a moment; a new passphrase takes back a file made with the one before.
    @MainActor func testThePassphraseCanBeCopiedAndRegenerated() throws {
        for (name, extra) in [("standard", [String]()), ("largest", Self.largest)] {
            let app = launch(extra)
            let row = app.buttons["Family Sharing"].firstMatch
            guard openSettings(app), reach(row, in: app, pages: 40) else { continue }
            row.tap()
            let share = app.buttons["Share a Family Snapshot"].firstMatch
            guard share.waitForExistence(timeout: 10), reach(share, in: app) else { continue }
            share.tap()
            settle()
            let copy = element("family.copyPassphrase", in: app), regenerate = element("family.regeneratePassphrase", in: app)
            let passphrase = element("family.passphrase", in: app)
            guard reach(regenerate, in: app), reach(copy, in: app) else { continue }
            let screen = app.windows.firstMatch.frame
            for b in [copy, regenerate] {
                XCTAssertGreaterThanOrEqual(b.frame.height, 44, name)
                XCTAssertTrue(b.frame.minX >= 12 && b.frame.maxX <= screen.width - 12, "\(b.label) is inside the card, \(name).")
            }
            XCTAssertTrue(copy.frame.insetBy(dx: 1, dy: 1).intersection(regenerate.frame).isNull, "They never overlap, \(name).")
            capture("vr-passphrase-\(name)", app)

            XCTAssertEqual(copy.label, "Copy Passphrase")
            copy.tap()
            XCTAssertTrue(app.buttons["Copied!"].firstMatch.waitForExistence(timeout: 1.5), name)
            capture("vr-passphrase-copied-\(name)", app)
            XCTAssertTrue(app.buttons["Copy Passphrase"].firstMatch.waitForExistence(timeout: 5), "Back after a moment, \(name).")

            let create = app.buttons["Create the Sealed File"].firstMatch, ready = app.buttons["Share the File"].firstMatch
            guard reach(create, in: app) else { continue }
            create.tap()
            XCTAssertTrue(ready.waitForExistence(timeout: 20), "The file is made, \(name).")
            guard reach(regenerate, in: app) else { continue }
            let before = passphrase.value as? String
            regenerate.tap()
            settle()
            XCTAssertNotEqual(passphrase.value as? String, before, name)
            XCTAssertFalse(ready.exists, "A file with the old passphrase can't be shared, \(name).")
        }
    }

    // MARK: Steps

    @MainActor
    private func launch(_ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "--tallyseam-screenshots-money", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"] + extra
        app.launch()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        settle()
        return app
    }

    @MainActor
    private func quickActions(in app: XCUIApplication) -> [XCUIElement] {
        ["Add", "Import Receipt", "Import Payment Screenshot", "Speak or Type an Entry"].map { app.buttons[$0].firstMatch }
    }

    @MainActor
    private func summary(_ name: String, in app: XCUIApplication) -> XCUIElement {
        // Only the card itself: "Expenses, last 6 months" is the chart's caption, and the eye starts with the same word.
        app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", "\(name), (hidden|—|[^ ]*[0-9][^ ]*)")).firstMatch
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// The kinds of expense are one row that slides sideways.
    @MainActor
    private func slide(to kind: XCUIElement, in app: XCUIApplication) -> Bool {
        let row = element("quickAdd.kinds", in: app)
        guard reach(row, in: app) else { return false }
        for _ in 0..<8 where !(kind.exists && kind.isHittable) { row.swipeLeft(velocity: .slow); settle() }
        XCTAssertTrue(kind.isHittable, "Slides into view: \(kind)")
        return kind.isHittable
    }

    @MainActor
    private func openSubscriptionForm(_ app: XCUIApplication) -> Bool {
        let add = app.buttons["Add"].firstMatch
        guard reach(add, in: app) else { return false }
        add.tap()
        let amount = app.textFields["quickAdd.amount"].firstMatch
        guard amount.waitForExistence(timeout: 10) else { XCTFail("Quick Add did not open."); return false }
        settle()
        amount.typeText("12.50")
        let done = element("quickAdd.keyboardDone", in: app)
        if done.exists, done.isHittable { done.tap(); settle() }
        let kind = element("quickAdd.kind.subscription", in: app)
        guard slide(to: kind, in: app) else { return false }
        kind.tap()
        settle()
        let more = element("obligation.more", in: app)
        guard reach(more, in: app, pages: 16) else { return false }
        more.tap()
        settle()
        return true
    }

    @MainActor
    private func openSettings(_ app: XCUIApplication) -> Bool {
        let tab = app.tabBars.buttons["Settings"].firstMatch
        guard tab.waitForExistence(timeout: 8) else { XCTFail("No Settings tab."); return false }
        tab.tap()
        settle()
        return true
    }

    @MainActor
    private func openAchievements(_ app: XCUIApplication) -> Bool {
        guard openSettings(app) else { return false }
        let row = app.buttons["Achievements"].firstMatch
        guard reach(row, in: app, pages: 14) else { return false }
        row.tap()
        return app.navigationBars["Achievements"].waitForExistence(timeout: 10)
    }

    /// The switch itself: a tap in the middle of the row can land on its label. A busy simulator can miss a tap altogether,
    /// so it is checked and tried once more; one that still doesn't move is a failure of its own.
    @MainActor
    private func flip(_ s: XCUIElement, to isOn: Bool) -> Bool {
        let wanted = isOn ? "1" : "0"
        for _ in 0..<2 where s.value as? String != wanted {
            s.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
            let moved = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", wanted), object: s)
            _ = XCTWaiter.wait(for: [moved], timeout: 4)
        }
        settle()
        let isThere = s.value as? String == wanted
        XCTAssertTrue(isThere, "The switch \(s.identifier) doesn't turn \(isOn ? "on" : "off").")
        return isThere
    }

    @MainActor
    private func leaveSheet(_ app: XCUIApplication) {
        for name in ["Cancel", "Close", "Done"] {
            let b = app.buttons[name].firstMatch
            if b.exists, b.isHittable { b.tap(); settle(); break }
        }
        let discard = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Discard'")).firstMatch
        if discard.exists, discard.isHittable { discard.tap(); settle() }
    }

    /// Scrolls until the element can be tapped clear of the bars.
    @MainActor
    private func reach(_ target: XCUIElement, in app: XCUIApplication, pages: Int = 24, down: Bool = false) -> Bool {
        let height = app.windows.firstMatch.frame.height
        func clear() -> Bool { target.exists && target.isHittable && target.frame.midY > 100 && target.frame.midY < height - 100 }
        // The last button of a page without a tab bar stays low, however far one scrolls. It counts once the page has stopped.
        var last = CGRect.null, isAtTheEnd = false
        for _ in 0..<pages where !clear() {
            let frame = target.exists ? target.frame : .null
            if !frame.isNull, frame == last, target.isHittable { isAtTheEnd = true; break }
            last = frame
            // Already past it: come back.
            let goesDown = target.exists && target.frame.height > 0 ? target.frame.midY < height / 2 : down
            if goesDown { swipeDown(app) } else { swipeUp(app) }
        }
        let found = clear() || (isAtTheEnd && target.isHittable)
        XCTAssertTrue(found, "Can't be reached: \(target)")
        return found
    }

    /// Along the margin: a drag that starts on a chart picks a month instead of scrolling.
    @MainActor
    private func swipeUp(_ app: XCUIApplication, settling: TimeInterval = 0.6, x: Double = 0.025) {
        app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.68))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: 0.32)))
        settle(settling)
    }

    @MainActor
    private func swipeDown(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.32))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: 0.68)))
        settle(0.6)
    }

    /// Every label and value VoiceOver could read, on and below the screen.
    @MainActor
    private func everythingRead(_ app: XCUIApplication) -> String {
        guard let root = try? app.snapshot() else { XCTFail("No accessibility snapshot."); return "" }
        var out: [String] = []
        func walk(_ s: XCUIElementSnapshot) {
            out += [s.label, s.title, "\(s.value ?? "")"]
            for child in s.children { walk(child) }
        }
        walk(root)
        return out.joined(separator: "\n")
    }

    private func money(in label: String) -> String? {
        label.range(of: #"-?\$[0-9,]+\.[0-9]{2}"#, options: .regularExpression).map { String(label[$0]) }
    }

    @MainActor
    private func capture(_ name: String, _ app: XCUIApplication) {
        let attachment = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    @MainActor
    private func settle(_ seconds: TimeInterval = 1) {
        let wait = XCTestExpectation(description: "settle")
        _ = XCTWaiter.wait(for: [wait], timeout: seconds)
    }
}
