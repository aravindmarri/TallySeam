import XCTest

/// The launch animation on a real cold launch (TallySeam/App/LaunchAnimation.swift): it gets out of the
/// way within a few seconds, leaves the app usable, and does not play again when the app returns from
/// the background. Runs with the screenshot UI test in .github/workflows/screenshots.yml, on a normal
/// Debug launch (no demo data), so a fresh simulator shows the getting-started guide underneath.
final class LaunchAnimationUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    @MainActor
    func testPlaysOnColdLaunchOnlyAndLeavesTheAppUsable() {
        XCUIDevice.shared.orientation = .portrait
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()

        let splash = app.descendants(matching: .any)["launch.splash"]
        XCTAssertTrue(splash.waitForNonExistence(timeout: 5),
                      "the launch animation is still covering the app after 5 seconds")
        // Something of the app itself (the guide, the tabs or the lock screen) is on screen and usable.
        XCTAssertTrue(app.buttons.firstMatch.waitForExistence(timeout: 10), "no app content after the launch animation")
        XCTAssertTrue(app.buttons.firstMatch.isHittable, "the app underneath can't be used after the launch animation")

        // Back from the background: the animation must not play again.
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 10))
        XCTAssertFalse(splash.waitForExistence(timeout: 2),
                       "the launch animation played again after returning from the background")
        XCTAssertTrue(app.buttons.firstMatch.isHittable)
    }
}
