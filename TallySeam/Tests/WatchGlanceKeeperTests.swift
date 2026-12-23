import Foundation
import XCTest
@testable import TallySeam

/// What the watch shows and the copy its complications read: they always say the same, also when a write fails. Synthetic
/// data only.
final class WatchGlanceKeeperTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() {
        for url in folders { try? FileManager.default.removeItem(at: url) }
        folders = []
        super.tearDown()
    }

    /// Not there yet: a write to it fails until it is made.
    private func missingFolder() -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "WatchGlance-\(UUID().uuidString)", directoryHint: .isDirectory)
        folders.append(url)
        return url
    }

    private func folder() throws -> URL {
        let url = missingFolder()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func glance(shown: Bool = true, lock: Bool = false) -> TallyGlance {
        let allowance = TallyGlance.Allowance(currencyCode: "USD", status: "onTrack", daysLeft: 2, leftTodayMinorUnits: shown ? 12_050 : nil,
                                              dailyAllowanceMinorUnits: shown ? 24_100 : nil)
        return TallyGlance(generatedAt: Date(timeIntervalSince1970: 1_800_000_000), day: "2027-01-15", appLockOn: lock, amountsShown: shown,
                           allowance: allowance, rings: [], inboxCount: 0).applyingPrivacyRules()
    }

    func testASavedGlanceIsThereAfterARestart() throws {
        let dir = try folder()
        var keeper = WatchGlanceKeeper(store: TallyGlanceStore(folder: dir))
        XCTAssertTrue(keeper.receive(glance()))
        XCTAssertFalse(keeper.isUnsaved)
        XCTAssertFalse(keeper.receive(glance()), "nothing new to draw")
        XCTAssertEqual(WatchGlanceKeeper(store: TallyGlanceStore(folder: dir)).glance, glance())
    }

    /// Hiding amounts, turning on the app lock and turning off sharing each take the amounts away, also after a restart.
    func testEveryPrivacyChangeTakesTheAmountsAway() throws {
        for (name, next) in [("hidden", glance(shown: false)), ("locked", glance(lock: true)), ("sharing off", nil)] as [(String, TallyGlance?)] {
            let dir = try folder()
            var keeper = WatchGlanceKeeper(store: TallyGlanceStore(folder: dir))
            _ = keeper.receive(glance())
            XCTAssertTrue(keeper.receive(next), name)
            XCTAssertFalse(keeper.isUnsaved, name)
            let restarted = WatchGlanceKeeper(store: TallyGlanceStore(folder: dir))
            XCTAssertEqual(restarted.glance, next, name)
            XCTAssertNil(restarted.glance?.allowance?.leftTodayMinorUnits, name)
        }
    }

    func testTheSameGlanceTriesAFailedWriteAgain() throws {
        let dir = missingFolder()
        var keeper = WatchGlanceKeeper(store: TallyGlanceStore(folder: dir))
        XCTAssertTrue(keeper.receive(glance(shown: false)))
        XCTAssertTrue(keeper.isUnsaved)
        XCTAssertEqual(keeper.glance, glance(shown: false), "the watch app itself shows it at once")
        XCTAssertTrue(keeper.receive(glance(shown: false)), "still failing, and still tried")
        XCTAssertTrue(keeper.isUnsaved)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertTrue(keeper.receive(glance(shown: false)), "the complications are drawn again")
        XCTAssertFalse(keeper.isUnsaved)
        XCTAssertFalse(keeper.receive(glance(shown: false)))
        XCTAssertEqual(TallyGlanceStore(folder: dir).read(), glance(shown: false))
    }

    func testAFailedWriteCanBeTriedAgainWithoutANewGlance() throws {
        let dir = missingFolder()
        var keeper = WatchGlanceKeeper(store: TallyGlanceStore(folder: dir))
        XCTAssertFalse(keeper.retry(), "nothing to do")
        _ = keeper.receive(glance())
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        XCTAssertTrue(keeper.retry())
        XCTAssertFalse(keeper.isUnsaved)
        XCTAssertFalse(keeper.retry())
    }

    /// The copy with amounts doesn't outlive a write that failed: no copy is better than that one.
    func testAFailedWriteLeavesNoOlderAmounts() throws {
        let dir = try folder()
        let store = TallyGlanceStore(folder: dir)
        var keeper = WatchGlanceKeeper(store: store)
        _ = keeper.receive(glance())
        // As left behind when the file could be neither removed nor emptied.
        let mark = dir.appending(path: TallyGlanceStore.withdrawnName)
        try Data().write(to: mark)
        XCTAssertNil(store.read(), "a withdrawn copy is never read")
        XCTAssertNil(WatchGlanceKeeper(store: store).glance, "nor after a restart")
        XCTAssertTrue(keeper.receive(glance(shown: false)))
        XCTAssertFalse(FileManager.default.fileExists(atPath: mark.path), "a good write takes the mark away")
        XCTAssertEqual(store.read(), glance(shown: false))
    }

    func testDeletingSaysWhetherItWorked() throws {
        let store = TallyGlanceStore(folder: try folder())
        XCTAssertTrue(store.delete(), "nothing there")
        try store.write(glance())
        XCTAssertTrue(store.delete())
        XCTAssertNil(store.read())
        XCTAssertTrue(TallyGlanceStore(folder: nil).delete())
    }
}
