import XCTest
import UIKit

/// Captures the App Store screenshots from a Debug build filled with synthetic demo data
/// (TallySeam/App/ScreenshotDemo.swift). Run by .github/workflows/screenshots.yml; see
/// appstore/screenshots/README.md.
///
/// Each screen is saved twice as a test attachment: the plain screenshot ("01-home") and a
/// captioned App Store image ("01-home-captioned") at the same pixel size.
final class AppStoreScreenshotTests: EntryUITestCase {

    private struct Shot: Sendable {
        let name: String
        let headline: String
    }

    // Headlines must stay accurate: only what the app really does.
    private static let home = Shot(name: "01-home", headline: "Your money, only on your iPhone")
    private static let quickAdd = Shot(name: "02-quick-add", headline: "Add an expense in seconds")
    private static let allowance = Shot(name: "03-daily-allowance", headline: "Know what you can spend today")
    private static let statement = Shot(name: "04-statement", headline: "Check statements line by line")
    private static let bills = Shot(name: "05-bills", headline: "Stay ahead of every bill")
    private static let reports = Shot(name: "06-reports", headline: "See where your money goes")
    private static let netWorth = Shot(name: "07-net-worth", headline: "Track your net worth")
    private static let checkIns = Shot(name: "08-check-ins", headline: "A short check-in when it helps")
    private static let family = Shot(name: "09-family", headline: "Share only the totals you choose")
    private static let privacy = Shot(name: "10-privacy", headline: "Private by design. Works offline.")

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testCaptureAppStoreScreenshots() throws {
        var app = launch(nil)

        // 1. Home.
        waitForScreen("Home", in: app, timeout: 90)
        capture(Self.home)

        // 2. Quick Add, with an expense typed in and the keyboard put away.
        openTab("Transactions", in: app)
        app.buttons["Add transaction"].firstMatch.tap()
        let amount = app.textFields["quickAdd.amount"].firstMatch
        XCTAssertTrue(amount.waitForExistence(timeout: 15), "Quick Add did not open.")
        fill(amount, with: "24.80", in: app)
        let merchant = app.textFields["quickAdd.counterparty"].firstMatch
        XCTAssertTrue(reach(merchant, in: app))
        fill(merchant, with: "Corner Cafe", in: app)
        hideKeyboard(in: app)
        for _ in 0..<3 { swipeDown(app) }
        capture(Self.quickAdd)

        // 3. Today's allowance, opened from Budgets.
        app = launch(nil)
        waitForScreen("Home", in: app, timeout: 90)
        openTab("Settings", in: app)
        openRow("Budgets", in: app)
        waitForScreen("Budgets", in: app)
        openRow("Daily Allowance", in: app)
        waitForScreen("Daily Allowance", in: app)
        capture(Self.allowance)

        // 5. Recurring Bills.
        app = launch(nil)
        waitForScreen("Home", in: app, timeout: 90)
        openTab("Settings", in: app)
        openRow("Recurring Bills", in: app)
        waitForScreen("Recurring Bills", in: app)
        capture(Self.bills)
        goBack(to: "Settings", in: app)

        // 10. The Privacy screen, at the end of Settings.
        openRow("Privacy", in: app)
        waitForScreen("Privacy", in: app)
        capture(Self.privacy)

        // 6. Reports, over the last three months when the period menu can be changed.
        openTab("Reports", in: app)
        waitForScreen("Reports", in: app)
        showLastThreeMonths(in: app)
        XCTAssertTrue(reach(text("Monthly Income vs. Expenses", in: app), in: app))
        swipeUp(app)
        swipeUp(app)
        capture(Self.reports)

        // 7. Net Worth, from its card on Home.
        openTab("Home", in: app)
        let card = element("home.netWorth", in: app)
        XCTAssertTrue(reach(card, in: app))
        card.tap()
        waitForScreen("Net Worth", in: app)
        capture(Self.netWorth)

        // 4. A statement being reviewed, shared to TallySeam as a PDF.
        app = launch(nil, ["--tallyseam-share=statement"])
        waitForScreen("Shared with TallySeam", in: app, timeout: 90)
        settle()
        element("shared.review.0", in: app).tap()
        XCTAssertTrue(text("Document type", in: app).waitForExistence(timeout: 60), "The statement review did not open.")
        XCTAssertTrue(reach(text("EXAMPLE PAYROLL", in: app), in: app))
        swipeUp(app)
        capture(Self.statement)

        // 8. A check-in, as it appears over Home.
        app = launch(nil, ["--tallyseam-engagement=dailySome"])
        XCTAssertTrue(element("checkIn.title", in: app).waitForExistence(timeout: 90), "No check-in.")
        capture(Self.checkIns)

        // 9. What goes into a family snapshot.
        app = launch(nil)
        waitForScreen("Home", in: app, timeout: 90)
        openTab("Settings", in: app)
        openRow("Family Sharing", in: app)
        app.buttons["Share a Family Snapshot"].firstMatch.tap()
        waitForScreen("Share a Snapshot", in: app)
        capture(Self.family)
    }

    // MARK: Entry

    /// Types and checks the result: a first key sent before the field has focus can be lost or doubled.
    @MainActor
    private func fill(_ field: XCUIElement, with words: String, in app: XCUIApplication) {
        field.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        for _ in 0..<3 {
            let value = (field.value as? String ?? "").replacingOccurrences(of: "$", with: "")
            if value.hasPrefix(words) { return }
            if !value.isEmpty, value != field.placeholderValue, value != "No amount" {
                field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: value.count))
            }
            field.typeText(words)
        }
        XCTAssertTrue((field.value as? String ?? "").contains(words), "The field holds \(String(describing: field.value)).")
    }

    @MainActor
    private func hideKeyboard(in app: XCUIApplication) {
        let done = app.buttons["quickAdd.keyboardDone"].firstMatch
        if done.exists, done.isHittable { done.tap() }
        settle()
    }

    // MARK: Navigation

    @MainActor
    private func waitForScreen(_ title: String, in app: XCUIApplication, timeout: TimeInterval = 30) {
        if app.navigationBars[title].waitForExistence(timeout: timeout) { return }
        XCTAssertTrue(app.staticTexts[title].firstMatch.waitForExistence(timeout: 5), "The \(title) screen did not appear.")
    }

    @MainActor
    private func openTab(_ name: String, in app: XCUIApplication) {
        let tab = app.tabBars.buttons[name]
        if tab.waitForExistence(timeout: 15) {
            tab.tap()
            return
        }
        let button = app.buttons[name].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 5), "There is no \(name) tab.")
        button.tap()
    }

    /// Taps a row in a list by its visible label. Waits for it first, then scrolls down the list
    /// to find it, and finally searches again from the top.
    @MainActor
    private func openRow(_ label: String, in app: XCUIApplication) {
        let button = app.buttons[label].firstMatch
        if button.waitForExistence(timeout: 5) && button.isHittable {
            button.tap()
            return
        }
        let text = app.staticTexts[label].firstMatch
        func tapIfHittable() -> Bool {
            for row in [button, text] where row.exists && row.isHittable {
                row.tap()
                return true
            }
            return false
        }
        // Scroll down the list (swipe up) while the row is missing or not hittable.
        for _ in 0..<12 {
            if tapIfHittable() { return }
            app.swipeUp()
        }
        // Not found further down: scroll back up to the top, checking on the way.
        for _ in 0..<12 {
            if tapIfHittable() { return }
            app.swipeDown()
        }
        if tapIfHittable() { return }
        XCTFail("There is no \(label) row.")
    }

    /// Goes back to `title` from a screen pushed on top of it.
    @MainActor
    private func goBack(to title: String, in app: XCUIApplication) {
        let destination = app.navigationBars[title]
        let candidates: [XCUIElement] = [
            app.navigationBars.buttons["BackButton"].firstMatch,
            app.navigationBars.buttons[title].firstMatch,
            app.navigationBars.firstMatch.buttons.element(boundBy: 0),
        ]
        for (index, back) in candidates.enumerated() {
            guard back.waitForExistence(timeout: index == 0 ? 5 : 2), back.isHittable else { continue }
            back.tap()
            if destination.waitForExistence(timeout: 5) {
                waitForScreen(title, in: app)
                return
            }
        }
        // The swipe-back gesture from the left edge of the screen.
        let edge = app.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5))
        edge.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.85, dy: 0.5)))
        if !destination.waitForExistence(timeout: 5) {
            // Very last resort, when `title` is also the current tab: tapping the selected tab
            // again returns to the top of its screen.
            openTab(title, in: app)
        }
        waitForScreen(title, in: app)
    }

    /// Best effort: if the period menu can't be found, the report stays on This Month.
    @MainActor
    private func showLastThreeMonths(in app: XCUIApplication) {
        // A menu-style Picker shows as one button whose label includes the current value, for example
        // "Period, This Month", so match on the value rather than the exact label.
        let current = NSPredicate(format: "label CONTAINS[c] %@", "This Month")
        var picker: XCUIElement = app.buttons.matching(current).firstMatch
        if !picker.waitForExistence(timeout: 5) {
            picker = app.buttons["Period"].firstMatch
        }
        guard picker.waitForExistence(timeout: 2), picker.isHittable else { return }
        picker.tap()
        // Menu items appear as buttons on recent iOS versions and as menu items on others.
        let wanted = NSPredicate(format: "label == %@", "Last 3 Months")
        let candidates: [XCUIElement] = [
            app.buttons.matching(wanted).firstMatch,
            app.menuItems.matching(wanted).firstMatch,
            app.cells.matching(wanted).firstMatch,
            app.staticTexts.matching(wanted).firstMatch,
        ]
        for option in candidates where option.waitForExistence(timeout: 3) && option.isHittable {
            option.tap()
            return
        }
        // Close the menu if it opened without the expected item.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.08)).tap()
    }

    // MARK: Capture

    @MainActor
    private func capture(_ shot: Shot) {
        // Lets charts and navigation animations finish.
        settle(3)
        let image: UIImage = XCUIScreen.main.screenshot().image
        guard let raw = Self.opaquePNG(image) else {
            XCTFail("Could not read the \(shot.name) screenshot.")
            return
        }
        attach(raw, name: shot.name)
        guard let captioned = Self.captionedPNG(image, headline: shot.headline) else {
            XCTFail("Could not make the captioned \(shot.name) image.")
            return
        }
        attach(captioned, name: shot.name + "-captioned")
    }

    @MainActor
    private func attach(_ png: Data, name: String) {
        let attachment = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    // MARK: Images

    /// 8-bit, opaque, one point per pixel: App Store screenshots must have no alpha channel.
    @MainActor
    private static func opaqueFormat() -> UIGraphicsImageRendererFormat {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        format.preferredRange = .standard
        return format
    }

    /// The screenshot redrawn at its exact pixel size without an alpha channel.
    @MainActor
    private static func opaquePNG(_ image: UIImage) -> Data? {
        guard let cgImage = image.cgImage else { return nil }
        let canvas = CGRect(x: 0, y: 0, width: CGFloat(cgImage.width), height: CGFloat(cgImage.height))
        let renderer = UIGraphicsImageRenderer(size: canvas.size, format: opaqueFormat())
        let flattened: UIImage = renderer.image { context in
            UIColor.black.setFill()
            context.fill(canvas)
            UIImage(cgImage: cgImage).draw(in: canvas)
        }
        return flattened.pngData()
    }

    /// A brand-colored App Store image: a white headline at the top and the screenshot below it,
    /// at up to 82% width with rounded corners. Same pixel size as the screenshot.
    @MainActor
    private static func captionedPNG(_ image: UIImage, headline: String) -> Data? {
        guard let cgImage = image.cgImage else { return nil }
        let width = CGFloat(cgImage.width)
        let height = CGFloat(cgImage.height)
        let canvas = CGRect(x: 0, y: 0, width: width, height: height)
        // Theme.brand in light mode: forest green (23, 78, 67).
        let brand = UIColor(red: 23.0 / 255.0, green: 78.0 / 255.0, blue: 67.0 / 255.0, alpha: 1)

        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let font = UIFont.systemFont(ofSize: (width * 0.07).rounded(), weight: .bold)
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font,
            .foregroundColor: UIColor.white,
            .paragraphStyle: paragraph,
        ]
        let text = NSAttributedString(string: headline, attributes: attributes)
        let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
        let textWidth = (width * 0.86).rounded()
        let measured = text.boundingRect(with: CGSize(width: textWidth, height: height), options: options, context: nil)
        let textRect = CGRect(x: ((width - textWidth) / 2).rounded(), y: (height * 0.06).rounded(),
                              width: textWidth, height: ceil(measured.height))

        // The screenshot is 82% of the width, made smaller when a two-line headline leaves less room,
        // so the whole phone screen and a bottom margin always fit on the image.
        let shotTop: CGFloat = textRect.maxY + (height * 0.035).rounded()
        let bottomMargin: CGFloat = (height * 0.035).rounded()
        let availableHeight: CGFloat = height - shotTop - bottomMargin
        var shotWidth: CGFloat = (width * 0.82).rounded()
        var shotHeight: CGFloat = (shotWidth * height / width).rounded()
        if shotHeight > availableHeight {
            shotHeight = availableHeight.rounded(.down)
            shotWidth = (shotHeight * width / height).rounded(.down)
        }
        let shotRect = CGRect(x: ((width - shotWidth) / 2).rounded(), y: shotTop,
                              width: shotWidth, height: shotHeight)
        let corner = (shotWidth * 0.07).rounded()
        let shadowColor: CGColor = UIColor.black.withAlphaComponent(0.3).cgColor

        let renderer = UIGraphicsImageRenderer(size: canvas.size, format: opaqueFormat())
        let composed: UIImage = renderer.image { context in
            let cg = context.cgContext
            brand.setFill()
            context.fill(canvas)
            text.draw(with: textRect, options: options, context: nil)

            let frame = UIBezierPath(roundedRect: shotRect, cornerRadius: corner)
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: (height * 0.006).rounded()), blur: (height * 0.02).rounded(),
                         color: shadowColor)
            UIColor.black.setFill()
            frame.fill()
            cg.restoreGState()

            cg.saveGState()
            frame.addClip()
            UIImage(cgImage: cgImage).draw(in: shotRect)
            cg.restoreGState()
        }
        return composed.pngData()
    }
}
