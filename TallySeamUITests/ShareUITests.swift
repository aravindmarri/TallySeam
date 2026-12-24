import XCTest

/// Sharing into TallySeam on a Debug build with synthetic files: the real share sheet from Photos, the files waiting in
/// TallySeam, the review each one opens, a protected and a broken file, the app lock and the Financial Inbox. Every step also
/// takes its picture (`fc-…`). The waiting files come from TallySeam/App/ScreenshotDemoShare.swift and go through the same
/// hand-over as real ones, in a temporary folder. Run by hand through .github/workflows/ui-audit.yml (suite: visual).
final class ShareUITests: XCTestCase {
    private static let largest = ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"]
    private static let dark = ["--tallyseam-screenshots-dark"]

    override func setUpWithError() throws { continueAfterFailure = true }

    // MARK: The share sheet

    /// Photos > Share > TallySeam with one of the simulator's own sample pictures, up to "Saved". The installed extension and
    /// its App Group do the work here, so this also shows that both are part of the build.
    @MainActor func testSharingAPictureFromPhotos() throws {
        // Once, so the app and its extension are known to iOS.
        let app = launch(nil)
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        app.terminate()

        let photos = XCUIApplication(bundleIdentifier: "com.apple.mobileslideshow")
        photos.launch()
        settle(3)
        // What's New and similar first pages.
        for name in ["Continue", "Not Now", "Get Started"] {
            let button = photos.buttons[name].firstMatch
            if button.waitForExistence(timeout: 3), button.isHittable { button.tap(); settle(2) }
        }
        // iOS asks for Photos' own notifications, on top of the pictures.
        let refuse = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        if refuse.waitForExistence(timeout: 5) {
            // On a slow simulator the first tap can come while the question is still moving in.
            for _ in 0..<4 where refuse.exists { refuse.tap(); settle(3) }
        }
        let pictures = photos.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo' OR label BEGINSWITH 'Image' OR identifier BEGINSWITH 'PXG'"))
        XCTAssertTrue(pictures.firstMatch.waitForExistence(timeout: 60), "The simulator has sample pictures.")
        let share = photos.buttons["Share"].firstMatch
        // Photos moves its grid while it sorts the pictures, and shows its first pages and questions late on a busy simulator.
        for _ in 0..<8 where !share.exists {
            for name in ["Continue", "Not Now", "Get Started", "Close"] where photos.buttons[name].firstMatch.exists && photos.buttons[name].firstMatch.isHittable {
                photos.buttons[name].firstMatch.tap()
                settle(2)
            }
            if refuse.exists { refuse.tap(); settle(2) }
            let screen = photos.windows.firstMatch.frame.insetBy(dx: 0, dy: 120)
            // One in the middle of the screen, clear of the bars that lie over the grid.
            let visible = pictures.allElementsBoundByIndex.filter { $0.exists && $0.frame.width > 40 && screen.contains(CGPoint(x: $0.frame.midX, y: $0.frame.midY)) }
            guard let picture = visible.last(where: \.isHittable) ?? visible.last else { settle(3); continue }
            if picture.isHittable { picture.tap() } else { picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap() }
            _ = share.waitForExistence(timeout: 8)
        }
        guard share.exists else {
            capture("fc-24-photos-without-a-picture", photos)
            print("AUDIT|NOTE|" + photos.debugDescription.replacingOccurrences(of: "\n", with: " / ").prefix(6_000))
            return XCTFail("No picture can be opened in Photos.")
        }
        share.tap()
        settle(3)

        guard let tallySeam = findInShareSheet(photos) else {
            capture("fc-24-share-sheet-without-tallyseam", photos)
            return XCTFail("The share sheet doesn't offer TallySeam.")
        }
        capture("fc-24-share-sheet", photos)
        tallySeam.tap()

        let headline = element("share.headline", in: photos)
        guard headline.waitForExistence(timeout: 30) else { return XCTFail("TallySeam's share screen didn't open.") }
        let save = element("share.save", in: photos)
        XCTAssertTrue(save.waitForExistence(timeout: 20), headline.label)
        settle(2)
        XCTAssertTrue(save.isEnabled, headline.label)
        XCTAssertTrue(element("share.kind.0", in: photos).exists, "A picture can be a receipt or a screenshot.")
        capture("fc-24b-share-screen", photos)
        save.tap()
        let done = element("share.done", in: photos)
        XCTAssertTrue(done.waitForExistence(timeout: 15))
        XCTAssertTrue(headline.label.contains("Saved for TallySeam"), headline.label)
        capture("fc-24c-share-saved", photos)
        done.tap()
        XCTAssertTrue(gone(headline), "Back in Photos.")
    }

    // MARK: Waiting in TallySeam

    /// Everything that waits is listed once, nothing is decided for the person, and Later is respected.
    @MainActor func testSharedFilesWaitForAReview() throws {
        let app = launch("several")
        guard waiting(app) else { return }
        XCTAssertTrue(text("4 files are waiting", in: app).exists)
        capture("fc-shared-files", app)
        XCTAssertTrue(element("shared.review.0", in: app).isEnabled)

        // The picture nobody described needs a choice first.
        let review = element("shared.review.3", in: app)
        guard reach(review, in: app) else { return }
        XCTAssertFalse(review.isEnabled, "Say what it is first.")
        capture("fc-shared-files-choose", app)
        element("shared.kind.3", in: app).tap()
        let receipt = app.buttons["Receipt"].firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        receipt.tap()
        settle()
        XCTAssertTrue(review.isEnabled)

        element("shared.close", in: app).tap()
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 10))
        settle(5)
        XCTAssertFalse(app.navigationBars["Shared with TallySeam"].exists, "Later means later.")
    }

    @MainActor func testASharedReceiptOpensTheReceiptReview() throws {
        let app = launch("receipt")
        guard waiting(app) else { return }
        capture("fc-25a-shared-receipt", app)
        element("shared.review.0", in: app).tap()
        guard app.navigationBars["Review Receipt"].waitForExistence(timeout: 60) else { return XCTFail("The receipt review didn't open.") }
        settle(2)
        capture("fc-25-shared-receipt-review", app)
        // Opening the review kept it as a receipt in the inbox, so it is no longer a shared file and can be left there.
        let later = app.buttons["Leave for Later"].firstMatch
        guard reach(later, in: app) else { return }
        later.tap()
        XCTAssertTrue(gone(app.navigationBars["Review Receipt"].firstMatch))
        XCTAssertTrue(text("Nothing else is waiting here", in: app).waitForExistence(timeout: 10))
        capture("fc-25b-shared-receipt-kept", app)
    }

    @MainActor func testASharedScreenshotOpensTheScreenshotReview() throws {
        let app = launch("screenshot")
        guard waiting(app) else { return }
        element("shared.review.0", in: app).tap()
        guard app.navigationBars["Screenshots"].waitForExistence(timeout: 15) else { return XCTFail("The screenshot list didn't open.") }
        let next = app.buttons["Review Next"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 60), "Read on this iPhone.")
        settle()
        capture("fc-26a-shared-screenshot-list", app)
        next.tap()
        XCTAssertTrue(app.navigationBars["Review Screenshot"].waitForExistence(timeout: 15))
        settle(2)
        capture("fc-26-shared-screenshot-review", app)
    }

    @MainActor func testASharedStatementOpensTheStatementReview() throws {
        let app = launch("statement")
        guard waiting(app) else { return }
        XCTAssertFalse(element("shared.kind.0", in: app).exists, "A PDF is a statement; there is nothing to ask.")
        element("shared.review.0", in: app).tap()
        guard text("Document type", in: app).waitForExistence(timeout: 60) else { return XCTFail("The statement review didn't open.") }
        settle(2)
        capture("fc-27-shared-statement-review", app)
        guard reach(text("Save & Find Matches", in: app), in: app) else { return }
        capture("fc-27b-shared-statement-save", app)
        // Going back leaves it waiting, opened.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Shared with TallySeam"].waitForExistence(timeout: 10))
        XCTAssertTrue(text("Opened, not finished", in: app).waitForExistence(timeout: 5))
    }

    @MainActor func testASharedCSVFileOpensTheCSVImport() throws {
        let app = launch("csv")
        guard waiting(app) else { return }
        element("shared.review.0", in: app).tap()
        XCTAssertTrue(app.navigationBars["Import CSV"].waitForExistence(timeout: 30))
        settle()
        capture("fc-27c-shared-csv", app)
    }

    /// A wrong password says so; the right one opens the statement. Nothing about the password is kept.
    @MainActor func testAProtectedPDFAsksForItsPassword() throws {
        let app = launch("protected")
        guard waiting(app) else { return }
        for (password, opens) in [("wrong", false), ("demo", true)] {
            element("shared.review.0", in: app).tap()
            let field = app.secureTextFields["PDF password"].firstMatch
            guard field.waitForExistence(timeout: 30) else { return XCTFail("No password is asked for.") }
            field.tap()
            field.typeText(password)
            if opens { capture("fc-shared-password", app) }
            app.navigationBars["Open PDF"].buttons["Open"].firstMatch.tap()
            if opens {
                XCTAssertTrue(text("Document type", in: app).waitForExistence(timeout: 60), "Opened.")
            } else {
                let alert = app.alerts.firstMatch
                XCTAssertTrue(alert.waitForExistence(timeout: 15), "A wrong password is said.")
                capture("fc-shared-password-wrong", app)
                alert.buttons["OK"].firstMatch.tap()
                XCTAssertTrue(gone(alert))
                settle()
            }
        }
    }

    /// A file that can't be read says why, stays listed, and is removed only after asking.
    @MainActor func testABrokenFileSaysSo() throws {
        let app = launch("damaged")
        guard waiting(app) else { return }
        element("shared.review.0", in: app).tap()
        settle(4)
        XCTAssertTrue(app.navigationBars["Shared with TallySeam"].exists, "It stays here.")
        XCTAssertTrue(element("shared.review.0", in: app).isEnabled, "It can be tried again.")
        capture("fc-shared-damaged", app)
        element("shared.remove.0", in: app).tap()
        let alert = app.alerts["Remove This File?"].firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 5), "Asks first.")
        capture("fc-shared-remove", app)
        alert.buttons["Cancel"].firstMatch.tap()
        settle()
        XCTAssertTrue(element("shared.remove.0", in: app).exists)
        element("shared.remove.0", in: app).tap()
        app.alerts["Remove This File?"].buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(text("Nothing else is waiting here", in: app).waitForExistence(timeout: 10))
    }

    /// Behind the app lock nothing that was shared is shown; afterwards it comes before any check-in.
    @MainActor func testALockedAppShowsNothingThatWasShared() throws {
        let app = launch("receipt", ["--tallyseam-engagement=locked"])
        let locked = app.staticTexts["TallySeam is Locked"].firstMatch
        XCTAssertTrue(locked.waitForExistence(timeout: 90))
        XCTAssertFalse(app.navigationBars["Shared with TallySeam"].exists)
        XCTAssertFalse(text("Fresh Mart receipt", in: app).exists)
        XCTAssertTrue(app.navigationBars["Shared with TallySeam"].waitForExistence(timeout: 30), "After unlocking.")
        XCTAssertFalse(element("checkIn.title", in: app).exists, "One thing at a time.")
        settle()
        capture("fc-shared-after-unlocking", app)
    }

    // MARK: Financial Inbox

    @MainActor func testTheInboxShowsSharedFilesAndTheNewWaysToAdd() throws {
        let app = launch("seen")
        XCTAssertTrue(app.navigationBars["Home"].waitForExistence(timeout: 90))
        settle(5)
        XCTAssertFalse(app.navigationBars["Shared with TallySeam"].exists, "Seen before, so it doesn't come again by itself.")
        let inbox = app.buttons["Financial Inbox"].firstMatch
        guard reach(inbox, in: app) else { return }
        inbox.tap()
        guard app.navigationBars["Financial Inbox"].waitForExistence(timeout: 15) else { return XCTFail("The inbox didn't open.") }
        settle(2)
        XCTAssertTrue(text("Shared file", "Fresh Mart receipt", in: app).exists)
        capture("fc-38-inbox-capture-sources", app)
        app.buttons["Add to Inbox"].firstMatch.tap()
        let share = app.buttons["Share from Photos or Files"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 5))
        settle()
        capture("fc-38b-inbox-add-menu", app)
        share.tap()
        XCTAssertTrue(app.navigationBars["Share to TallySeam"].waitForExistence(timeout: 10))
        settle()
        capture("fc-38c-share-guide", app)
        element("shareGuide.review", in: app).tap()
        XCTAssertTrue(app.navigationBars["Shared with TallySeam"].waitForExistence(timeout: 10))
    }

    // MARK: Appearance and text size

    @MainActor func testDarkAndTheLargestText() throws {
        var app = launch("several", Self.dark)
        if waiting(app) { capture("fc-shared-files-dark", app) }
        app = launch("several", Self.largest)
        guard waiting(app) else { return }
        capture("fc-shared-files-largest", app)
        for id in ["shared.kind.0", "shared.review.0", "shared.remove.0"] {
            let control = element(id, in: app)
            guard reach(control, in: app) else { continue }
            XCTAssertGreaterThanOrEqual(control.frame.minX, 0, id)
            XCTAssertLessThanOrEqual(control.frame.maxX, app.windows.firstMatch.frame.maxX, id)
        }
        XCTAssertTrue(element("shared.close", in: app).isHittable, "Later never scrolls away.")
    }

    /// Apple's own accessibility audit on the list of shared files. Every finding is written down; none is hidden.
    @MainActor func testAccessibilityAudit() throws {
        for (name, extra) in [("light", [String]()), ("dark", Self.dark)] {
            let a = Auditor(test: self, prefix: "share-a11y-\(name)", arguments: [])
            defer { a.attachLog() }
            let app = launch("several", extra)
            guard waiting(app) else { continue }
            do {
                try app.performAccessibilityAudit(for: .all) { issue in
                    let who = issue.element.map { "\($0.elementType.rawValue) '\($0.label.prefix(60))' \(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "no element"
                    a.log(.note, "Shared with TallySeam: Apple audit type \(issue.auditType.rawValue): \(issue.compactDescription). \(who)")
                    return true
                }
            } catch {
                a.log(.issue, "Shared with TallySeam: the accessibility audit could not run: \(error.localizedDescription)")
            }
        }
    }

    // MARK: Steps

    /// `state` nil: nothing was shared.
    @MainActor
    private func launch(_ state: String?, _ extra: [String] = []) -> XCUIApplication {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["--tallyseam-screenshots", "-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
            + (state.map { ["--tallyseam-share=\($0)"] } ?? []) + extra
        app.launch()
        return app
    }

    /// The sheet came by itself.
    @MainActor
    private func waiting(_ app: XCUIApplication) -> Bool {
        let open = app.navigationBars["Shared with TallySeam"].waitForExistence(timeout: 90)
        XCTAssertTrue(open, "What was shared is shown.")
        settle(1.5)
        return open
    }

    /// TallySeam in the row of apps, after looking further along the row and under More.
    @MainActor
    private func findInShareSheet(_ host: XCUIApplication) -> XCUIElement? {
        let named = host.descendants(matching: .any).matching(NSPredicate(format: "label == 'TallySeam'"))
        func hit() -> XCUIElement? { named.allElementsBoundByIndex.first(where: \.isHittable) }
        for _ in 0..<5 {
            if let found = hit() { return found }
            let more = host.cells["More"].firstMatch
            if more.exists, more.isHittable {
                more.tap()
                settle(2)
                return hit()
            }
            // Along the row that has the other apps.
            guard let neighbor = ["Messages", "Mail", "Reminders", "AirDrop"].map({ host.cells[$0].firstMatch }).first(where: { $0.exists && $0.isHittable }) else {
                settle(2)
                continue
            }
            let y = neighbor.frame.midY / max(host.windows.firstMatch.frame.height, 1)
            host.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: y)).press(forDuration: 0.05, thenDragTo: host.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: y)))
            settle(1.5)
        }
        return hit()
    }

    @MainActor
    private func element(_ identifier: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)[identifier].firstMatch
    }

    /// Something that contains these words.
    @MainActor
    private func text(_ words: String, _ more: String = "", in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", words, more.isEmpty ? words : more)).firstMatch
    }

    @MainActor
    private func gone(_ element: XCUIElement) -> Bool {
        let left = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: element)
        return XCTWaiter.wait(for: [left], timeout: 10) == .completed
    }

    /// Scrolls until the element can be tapped clear of the bars.
    @MainActor
    private func reach(_ target: XCUIElement, in app: XCUIApplication, margin: CGFloat = 100) -> Bool {
        let height = app.windows.firstMatch.frame.height
        func clear() -> Bool { target.exists && target.isHittable && target.frame.minY > margin && target.frame.maxY < height - margin + 60 }
        for _ in 0..<18 where !clear() {
            let goesDown = target.exists && target.frame.height > 0 && target.frame.midY < height / 2
            let (from, to) = goesDown ? (0.4, 0.68) : (0.68, 0.36)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: from)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.025, dy: to)))
            settle(0.6)
        }
        XCTAssertTrue(target.exists && target.isHittable, "Can't be reached: \(target)")
        return target.exists && target.isHittable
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
