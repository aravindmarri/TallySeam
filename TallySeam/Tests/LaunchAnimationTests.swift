import SwiftUI
import UIKit
import XCTest
@testable import TallySeam

/// The launch animation: when it plays, how long it takes, that it draws the icon's T exactly, and that
/// the static launch screen uses the same colour it starts on.
@MainActor
final class LaunchAnimationTests: XCTestCase {
    // MARK: When it plays

    func testPlaysOnceThenNeverAgainInTheSameProcess() {
        let gate = LaunchSplashGate()
        XCTAssertTrue(gate.claim(arguments: ["TallySeam"]), "a cold launch plays the animation")
        XCTAssertFalse(gate.claim(arguments: ["TallySeam"]), "returning to the app must not play it again")
        XCTAssertFalse(gate.claim(arguments: ["TallySeam"]))
    }

    func testNeverPlaysInTheScreenshotMode() {
        XCTAssertFalse(LaunchSplashGate.isAllowed(arguments: ["TallySeam", ScreenshotDemo.launchArgument]))
        XCTAssertTrue(LaunchSplashGate.isAllowed(arguments: ["TallySeam"]))
        let gate = LaunchSplashGate()
        XCTAssertFalse(gate.claim(arguments: ["TallySeam", ScreenshotDemo.launchArgument]))
        XCTAssertFalse(gate.claim(arguments: ["TallySeam"]), "the one launch was used up, even though nothing played")
    }

    func testNeverPlaysOverTheStartupErrorScreen() {
        XCTAssertTrue(LaunchSplashRules.plays(claimed: true, opened: true))
        XCTAssertFalse(LaunchSplashRules.plays(claimed: true, opened: false), "a failed start shows its error at once")
        XCTAssertFalse(LaunchSplashRules.plays(claimed: false, opened: true), "not on return from the background")
    }

    func testDissolvesOnlyWhenRevealIsCompleteAndTheAppHasAppeared() {
        XCTAssertTrue(LaunchSplashRules.shouldDismiss(revealFinished: true, contentAppeared: true))
        XCTAssertFalse(LaunchSplashRules.shouldDismiss(revealFinished: false, contentAppeared: true))
        XCTAssertFalse(LaunchSplashRules.shouldDismiss(revealFinished: true, contentAppeared: false),
                       "the completed logo stays until the app underneath is there")
    }

    func testSlowStartShowsTheFinishedLogoInsteadOfDrawingIt() {
        XCTAssertFalse(LaunchSplashRules.isSlowStart(.milliseconds(120)))
        XCTAssertTrue(LaunchSplashRules.isSlowStart(.milliseconds(800)))
        XCTAssertEqual(LaunchSplashRules.timeline(reduceMotion: false, slowStart: false), .standard)
        XCTAssertEqual(LaunchSplashRules.timeline(reduceMotion: false, slowStart: true), .reducedMotion)
        XCTAssertEqual(LaunchSplashRules.timeline(reduceMotion: true, slowStart: false), .reducedMotion)
    }

    // MARK: The lock

    func testFaceIDPromptWaitsForTheAnimationButTheAppStaysLocked() {
        XCTAssertFalse(LaunchSplashRules.mayPromptForUnlock(launchAnimationVisible: true, isLocked: true),
                       "no prompt while the animation covers the lock screen")
        XCTAssertTrue(LaunchSplashRules.mayPromptForUnlock(launchAnimationVisible: false, isLocked: true),
                      "the prompt comes as soon as the animation has gone")
        XCTAssertFalse(LaunchSplashRules.mayPromptForUnlock(launchAnimationVisible: false, isLocked: false))
        // The wait never unlocks anything: the lock controller is untouched until Face ID succeeds.
        let lock = AppLockController(isEnabled: true, authenticator: StubAuthenticator())
        XCTAssertTrue(lock.isLocked)
        XCTAssertFalse(LaunchSplashRules.mayPromptForUnlock(launchAnimationVisible: true, isLocked: lock.isLocked))
        XCTAssertTrue(lock.isLocked)
    }

    func testWithoutTheAnimationTheEnvironmentLetsThePromptComeAtOnce() {
        XCTAssertFalse(EnvironmentValues().launchAnimationVisible)
    }

    // MARK: Timing

    func testStandardAnimationTakesAboutOneSecond() {
        let t = LaunchTimeline.standard
        XCTAssertGreaterThanOrEqual(t.total, 0.8)
        XCTAssertLessThanOrEqual(t.total, 1.2)
        XCTAssertGreaterThan(t.dissolve, 0, "it dissolves into the app instead of cutting")
    }

    func testStandardAnimationDrawsInOrder() {
        let t = LaunchTimeline.standard
        XCTAssertEqual(t.bar.delay, 0, "drawing starts at once; nothing waits")
        XCTAssertGreaterThan(t.stem.delay, t.bar.delay)
        XCTAssertLessThan(t.stem.delay, t.bar.end, "the stem starts while the bar is still growing")
        XCTAssertGreaterThanOrEqual(t.barSeam.delay, t.bar.end, "the bar is stitched only once it is complete")
        XCTAssertGreaterThanOrEqual(t.stemSeam.delay, t.stem.end, "the stem is stitched only once it is complete")
        XCTAssertGreaterThan(t.title.delay, t.barSeam.delay)
        XCTAssertGreaterThan(t.tagline.delay, t.title.delay)
        XCTAssertGreaterThan(t.rise, 0)
        XCTAssertLessThanOrEqual(t.rise, 16, "a gentle rise, not a jump")
    }

    func testReduceMotionMovesNothingAndIsNoLonger() {
        let t = LaunchTimeline.reducedMotion
        XCTAssertEqual(t.rise, 0, "nothing moves with Reduce Motion")
        for step in [t.bar, t.stem, t.barSeam, t.stemSeam, t.title, t.tagline] {
            XCTAssertEqual(step.duration, 0, "nothing is drawn with Reduce Motion; it is shown complete")
        }
        XCTAssertGreaterThan(t.fadeIn.duration, 0, "the finished logo fades in rather than popping")
        XCTAssertLessThanOrEqual(t.total, LaunchTimeline.standard.total)
        XCTAssertGreaterThan(t.dissolve, 0)
    }

    // MARK: The logo

    func testLogoKeepsTheIconsProportions() {
        XCTAssertEqual(LaunchLogo.Icon.width, 524)
        XCTAssertEqual(LaunchLogo.Icon.height, 530)
        XCTAssertEqual(LaunchLogo.height / LaunchLogo.width, 530.0 / 524.0, accuracy: 1e-9)
    }

    func testCompletedShapeIsTheIconsT() {
        // At icon scale (one point per icon pixel) the finished T fills exactly the T's box.
        let rect = CGRect(x: 0, y: 0, width: 524, height: 530)
        let path = StitchedTShape(bar: 1, stem: 1).path(in: rect)
        XCTAssertEqual(path.boundingRect.minX, 0, accuracy: 0.001)
        XCTAssertEqual(path.boundingRect.minY, 0, accuracy: 0.001)
        XCTAssertEqual(path.boundingRect.maxX, 524, accuracy: 0.001)
        XCTAssertEqual(path.boundingRect.maxY, 530, accuracy: 0.001)
        // Bar and stem, as in tools/make_app_icon.py: the bar is 130 tall, the stem 130 wide and centred.
        XCTAssertTrue(path.contains(CGPoint(x: 10 + 34, y: 65)), "inside the bar")
        XCTAssertFalse(path.contains(CGPoint(x: 100, y: 300)), "beside the stem is background")
        XCTAssertTrue(path.contains(CGPoint(x: 262, y: 520)), "bottom of the stem")
        XCTAssertFalse(path.contains(CGPoint(x: 262 - 66, y: 300)), "just outside the stem's left edge")
        XCTAssertTrue(path.contains(CGPoint(x: 262 - 64, y: 300)), "just inside the stem's left edge")
    }

    func testNothingIsDrawnBeforeTheAnimationStarts() {
        let rect = CGRect(x: 0, y: 0, width: 524, height: 530)
        XCTAssertTrue(StitchedTShape(bar: 0, stem: 0).path(in: rect).isEmpty)
        // Half-way, the bar is centred and half as wide.
        let half = StitchedTShape(bar: 0.5, stem: 0).path(in: rect).boundingRect
        XCTAssertEqual(half.minX, 131, accuracy: 0.001)
        XCTAssertEqual(half.maxX, 393, accuracy: 0.001)
        XCTAssertEqual(half.height, 130, accuracy: 0.001)
    }

    func testSeamsSitWhereTheIconsSeamsAre() {
        let rect = CGRect(x: 0, y: 0, width: 524, height: 530)
        let bar = SeamLineShape(seam: .bar).path(in: rect).boundingRect
        XCTAssertEqual(bar.minX, 35, accuracy: 0.001)
        XCTAssertEqual(bar.maxX, 489, accuracy: 0.001)
        XCTAssertEqual(bar.midY, 65, accuracy: 0.001)
        let stem = SeamLineShape(seam: .stem).path(in: rect).boundingRect
        XCTAssertEqual(stem.midX, 262, accuracy: 0.001)
        XCTAssertEqual(stem.minY, 160, accuracy: 0.001)
        XCTAssertEqual(stem.maxY, 500, accuracy: 0.001)
        let stitch = SeamLineShape.stitch(scale: 1)
        XCTAssertEqual(stitch.lineWidth, 18)
        XCTAssertEqual(stitch.dash, [46, 34])
        XCTAssertEqual(stitch.lineCap, .round)
    }

    func testScalesUniformly() {
        let rect = CGRect(x: 20, y: 40, width: 112, height: 112 * 530 / 524)
        let path = StitchedTShape(bar: 1, stem: 1).path(in: rect).boundingRect
        XCTAssertEqual(path.minX, 20, accuracy: 0.001)
        XCTAssertEqual(path.minY, 40, accuracy: 0.001)
        XCTAssertEqual(path.width, 112, accuracy: 0.001)
        XCTAssertEqual(path.height, rect.height, accuracy: 0.001)
    }

    // MARK: Static launch screen

    func testLaunchScreenIsTheBrandColourAlone() throws {
        let bundle = Bundle(for: AppContainer.self)
        let launch = try XCTUnwrap(bundle.object(forInfoDictionaryKey: "UILaunchScreen") as? [String: Any])
        XCTAssertEqual(launch["UIColorName"] as? String, LaunchPalette.colorName)
        XCTAssertNil(launch["UIImageName"], "the animation draws the logo; the static screen has none")
    }

    func testGeneratedInfoPlistKeysAreStillThere() {
        // TallySeam/Info.plist is merged with the generated keys; check a few made it.
        let bundle = Bundle(for: AppContainer.self)
        XCTAssertEqual(bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String, "TallySeam")
        XCTAssertNotNil(bundle.object(forInfoDictionaryKey: "NSFaceIDUsageDescription"))
        XCTAssertNotNil(bundle.object(forInfoDictionaryKey: "UIApplicationSceneManifest"))
    }

    func testLaunchColourIsTheIconTealAndDarkerInDarkMode() throws {
        let bundle = Bundle(for: AppContainer.self)
        let lightTraits = UITraitCollection(userInterfaceStyle: .light)
        let darkTraits = UITraitCollection(userInterfaceStyle: .dark)
        let light = try XCTUnwrap(UIColor(named: LaunchPalette.colorName, in: bundle, compatibleWith: lightTraits))
            .resolvedColor(with: lightTraits)
        let dark = try XCTUnwrap(UIColor(named: LaunchPalette.colorName, in: bundle, compatibleWith: darkTraits))
            .resolvedColor(with: darkTraits)
        assertColor(light, red: 15, green: 118, blue: 110)
        assertColor(dark, red: 10, green: 70, blue: 65)
    }

    private func assertColor(_ color: UIColor, red: Int, green: Int, blue: Int,
                             file: StaticString = #filePath, line: UInt = #line) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        XCTAssertTrue(color.getRed(&r, green: &g, blue: &b, alpha: &a), file: file, line: line)
        XCTAssertEqual(Int((r * 255).rounded()), red, file: file, line: line)
        XCTAssertEqual(Int((g * 255).rounded()), green, file: file, line: line)
        XCTAssertEqual(Int((b * 255).rounded()), blue, file: file, line: line)
        XCTAssertEqual(a, 1, file: file, line: line)
    }
}

/// A device that has a passcode set up and never authenticates in tests.
private struct StubAuthenticator: DeviceAuthenticating {
    func canAuthenticate() -> Bool { true }
    func authenticate(reason: String) async -> Bool { false }
    var biometryName: String { "Face ID" }
}
