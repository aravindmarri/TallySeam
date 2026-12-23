import Foundation
import XCTest
@testable import TallySeam

/// Synthetic files and a throwaway hand-over folder for the "Share > TallySeam" tests.
final class ShareFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("ShareTests-\(UUID().uuidString)", isDirectory: true)
    var store: ShareHandover
    let now = Date(timeIntervalSince1970: 1_797_000_000)

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        store = ShareHandover(folder: root.appendingPathComponent("SharedFiles", isDirectory: true))
        store.freeSpace = { _ in 10_000_000_000 }
    }

    func remove() { try? FileManager.default.removeItem(at: root) }

    static let pngHead: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
    static let jpegHead: [UInt8] = [0xFF, 0xD8, 0xFF, 0xE0]

    static func png(_ text: String = "synthetic") -> Data { Data(pngHead) + Data(text.utf8) }
    static func jpeg(_ text: String = "synthetic") -> Data { Data(jpegHead) + Data(text.utf8) }
    static func heic() -> Data { Data([0, 0, 0, 0x18]) + Data("ftypheic".utf8) + Data(count: 16) }
    static let csv = Data("Date,Description,Amount\n12/01/2026,Corner Cafe,-12.40\n12/02/2026,Fresh Mart,-36.15\n".utf8)

    /// A file as iOS hands it to the extension.
    func file(_ name: String, _ data: Data) throws -> URL {
        let folder = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    func copy(_ name: String, _ data: Data) throws -> PreparedSharedFile {
        try store.copy(from: try file(name, data), name: name).get()
    }

    @discardableResult
    func share(_ name: String, _ data: Data, as kind: SharedFileKind? = nil, at date: Date? = nil) throws -> SharedFile {
        let copy = try copy(name, data)
        return try store.save(copy, as: kind ?? copy.suggestedKind, now: date ?? now).get()
    }

    var onDisk: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: store.folder.path)) ?? []).sorted() }

    func age(_ name: String, by seconds: TimeInterval) throws {
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-seconds)], ofItemAtPath: store.folder.appendingPathComponent(name).path)
    }
}

/// What is taken from the share sheet, and what isn't.
final class SharedFileRuleTests: XCTestCase {
    private func detect(_ name: String, _ data: Data, _ declared: SharedFileFormat? = nil) -> Result<SharedFileFormat, SharedFileProblem> {
        SharedFileFormat.detect(name: name, header: data.prefix(SharedFileFormat.headerBytes), declared: declared)
    }

    func testFormatsAreRecognizedByTheirContent() {
        XCTAssertEqual(detect("a.pdf", Data("%PDF-1.7".utf8)), .success(.pdf))
        XCTAssertEqual(detect("renamed.txt", Data("%PDF-1.7".utf8)), .success(.pdf))
        XCTAssertEqual(detect("a.png", ShareFixture.png()), .success(.image))
        XCTAssertEqual(detect("a", ShareFixture.jpeg()), .success(.image))
        XCTAssertEqual(detect("a.heic", ShareFixture.heic()), .success(.image))
        XCTAssertEqual(detect("a.webp", Data("RIFF\u{1}\u{1}\u{1}\u{1}WEBP".utf8)), .success(.image))
        XCTAssertEqual(detect("a.csv", ShareFixture.csv), .success(.csv))
        XCTAssertEqual(detect("a.tsv", Data("Date\tAmount\n".utf8)), .success(.csv))
        XCTAssertEqual(detect("a.txt", Data("Statement period".utf8)), .success(.text))
        XCTAssertEqual(detect("Shared", Data("Statement period".utf8), .text), .success(.text))
        XCTAssertEqual(detect("export.dat", ShareFixture.csv, .csv), .success(.csv))
        XCTAssertEqual(detect("utf16.csv", Data([0xFF, 0xFE, 0x44, 0x00, 0x61, 0x00])), .success(.csv))
    }

    func testWhatCantBeReadIsRefusedWithItsReason() {
        XCTAssertEqual(detect("a.pdf", Data()), .failure(.empty))
        XCTAssertEqual(detect("a.pdf", Data("<html>".utf8)), .failure(.damaged), "a download page saved as a PDF")
        XCTAssertEqual(detect("a.jpg", Data("not a picture".utf8)), .failure(.damaged))
        XCTAssertEqual(detect("a.csv", Data([0x44, 0x00, 0x01, 0x02])), .failure(.damaged))
        XCTAssertEqual(detect("a", Data("nothing".utf8), .image), .failure(.damaged))
        XCTAssertEqual(detect("a.xlsx", Data([0x50, 0x4B, 0x03, 0x04])), .failure(.unsupported))
        XCTAssertEqual(detect("a.ofx", Data("OFXHEADER:100".utf8)), .failure(.unsupported))
        XCTAssertEqual(detect("a.mov", Data([0, 0, 0, 0x14]) + Data("ftypqt  ".utf8)), .failure(.unsupported), "a video in the same container as HEIC")
        XCTAssertEqual(detect("a", Data("nothing".utf8)), .failure(.unsupported))
    }

    /// The app's own reader sees the same format in everything that is taken.
    func testTheAppRecognizesWhatWasTaken() {
        let expected: [SharedFileFormat: DocumentFormat] = [.pdf: .pdf, .csv: .csv, .text: .text, .image: .image]
        for (name, data) in [("a.pdf", Data("%PDF-1.7".utf8)), ("a.csv", ShareFixture.csv), ("a.txt", Data("Statement".utf8)), ("a.png", ShareFixture.png()),
                             ("a.jpg", ShareFixture.jpeg()), ("a.heic", ShareFixture.heic())] {
            guard case .success(let format) = detect(name, data) else { XCTFail(name); continue }
            XCTAssertEqual(DocumentFormatDetector.detect(filename: name, data: data), expected[format], name)
        }
    }

    func testLimitsAreThoseOfTheReadersInTheApp() {
        XCTAssertEqual(SharedFileFormat.image.maximumBytes, ScreenshotProcessor.maximumImageBytes)
        XCTAssertLessThanOrEqual(SharedFileFormat.image.maximumBytes, DocumentLimits.maximumFileBytes)
        XCTAssertEqual(SharedFileFormat.pdf.maximumBytes, DocumentLimits.maximumFileBytes)
        XCTAssertEqual(SharedFileFormat.csv.maximumBytes, CSVParser.maximumFileBytes)
        XCTAssertLessThanOrEqual(ShareLimits.maximumFilesPerShare, ScreenshotImportCenter.maximumPerImport)
        XCTAssertLessThanOrEqual(ShareLimits.maximumWaiting, ScreenshotImportCenter.maximumPerImport)
        XCTAssertEqual(ShareLimits.maximumAge, 7 * 86_400)
    }

    func testOnlyAnImageNeedsAChoiceAndItStartsSensibly() {
        XCTAssertEqual(SharedFileFormat.image.kinds, [.receipt, .screenshot, .undecided])
        for format in [SharedFileFormat.pdf, .csv, .text] {
            XCTAssertEqual(format.kinds, [.statement])
            XCTAssertEqual(format.suggestedKind(name: "receipt", header: Data()), .statement)
        }
        func kind(_ name: String, _ data: Data) -> SharedFileKind { SharedFileFormat.image.suggestedKind(name: name, header: data) }
        XCTAssertEqual(kind("IMG_0142.PNG", ShareFixture.png()), .screenshot)
        XCTAssertEqual(kind("IMG_0143.HEIC", ShareFixture.heic()), .receipt)
        XCTAssertEqual(kind("Screenshot 2026-12-01.jpg", ShareFixture.jpeg()), .screenshot)
        XCTAssertEqual(kind("Receipt.png", ShareFixture.png()), .receipt)
    }

    func testNamesAreSafeToShow() {
        XCTAssertEqual(SharedFile.displayName("December.pdf", format: .pdf), "December.pdf")
        XCTAssertEqual(SharedFile.displayName("../../Library/x.pdf", format: .pdf), "x.pdf")
        XCTAssertEqual(SharedFile.displayName("  \u{202E}fdp.exe\n", format: .pdf), "fdp.exe", "no characters that turn the text around")
        for empty in ["", "   ", "..", "/", "\u{0}"] { XCTAssertEqual(SharedFile.displayName(empty, format: .csv), "Shared CSV") }
        let long = SharedFile.displayName(String(repeating: "é", count: 500) + ".pdf", format: .pdf)
        XCTAssertEqual(long.unicodeScalars.count, ShareLimits.maximumNameLength)
        XCTAssertTrue(long.hasSuffix("….pdf"))
        XCTAssertEqual(SharedFile.displayName(long, format: .pdf), long)
    }

    func testEveryProblemSaysWhatHappened() {
        let problems: [SharedFileProblem] = [.unsupported, .empty, .damaged, .unreadable, .tooLarge(maximumBytes: 26_214_400), .tooManyFiles, .noSpace, .alreadyWaiting,
                                             .sameAsAnother, .tooManyWaiting, .unavailable, .cancelled]
        XCTAssertEqual(Set(problems.map(\.message)).count, problems.count)
        for p in problems { XCTAssertFalse(p.title.isEmpty) }
        XCTAssertTrue(SharedFileProblem.tooLarge(maximumBytes: 26_214_400).message.contains("25 MB"))
        XCTAssertEqual(problems.filter(\.isHarmless), [.alreadyWaiting, .sameAsAnother])
    }

    /// The widgets and the watch use another App Group, so what is shared can't be reached from there.
    func testTheHandoverHasItsOwnPlace() {
        XCTAssertEqual(ShareHandover.appGroupIdentifier, "group.io.github.aravindmarri.tallyseam.share")
        XCTAssertNotEqual(ShareHandover.appGroupIdentifier, TallyGlanceStore.appGroupIdentifier)
    }

    #if canImport(Darwin)
    /// The built extension's own rule, with the kinds of things people share. Runs only where the app is built.
    func testTheShareSheetOffersTallySeamOnlyForWhatItTakes() throws {
        let plugIns = try XCTUnwrap(Bundle.main.builtInPlugInsURL)
        let extensionBundle = try XCTUnwrap(Bundle(url: plugIns.appendingPathComponent("TallySeamShare.appex")), "the share extension is part of the app")
        let info = try XCTUnwrap(extensionBundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any])
        XCTAssertEqual(info["NSExtensionPointIdentifier"] as? String, "com.apple.share-services")
        XCTAssertEqual(info["NSExtensionPrincipalClass"] as? String, "TallySeamShare.ShareViewController")
        let rule = try XCTUnwrap((info["NSExtensionAttributes"] as? [String: Any])?["NSExtensionActivationRule"] as? String)
        let predicate = NSPredicate(format: rule)
        func offered(_ files: [[String]]) -> Bool {
            predicate.evaluate(with: ["extensionItems": [["attachments": files.map { ["registeredTypeIdentifiers": $0] }]]])
        }
        for type in ["public.jpeg", "public.png", "public.heic", "com.adobe.pdf", "public.comma-separated-values-text", "public.tab-separated-values-text", "public.plain-text"] {
            XCTAssertTrue(offered([[type]]), type)
        }
        XCTAssertTrue(offered(Array(repeating: ["public.png"], count: ShareLimits.maximumFilesPerShare)))
        XCTAssertFalse(offered(Array(repeating: ["public.png"], count: ShareLimits.maximumFilesPerShare + 1)))
        XCTAssertTrue(offered([["public.png"], ["com.adobe.pdf"]]))
        for type in ["public.url", "public.mpeg-4", "com.apple.quicktime-movie", "public.vcard", "public.zip-archive"] { XCTAssertFalse(offered([[type]]), type) }
        XCTAssertFalse(offered([["public.png"], ["public.mpeg-4"]]), "a mixed selection with something it can't take")
        XCTAssertFalse(offered([]))
    }
    #endif
}

/// The protected folder between the Share extension and TallySeam.
final class ShareHandoverTests: XCTestCase {
    private var f: ShareFixture!

    override func setUpWithError() throws { f = try ShareFixture() }
    override func tearDown() { f.remove(); super.tearDown() }

    func testASharedFileArrivesWhole() throws {
        // Several pieces and a bit.
        let data = ShareFixture.png(String(repeating: "0123456789abcdef", count: 60_000))
        XCTAssertGreaterThan(data.count, 3 * ShareLimits.chunkBytes)
        let copy = try f.copy("IMG_0142.png", data)
        XCTAssertEqual(copy.byteCount, data.count)
        XCTAssertEqual(copy.sha256, DocumentFingerprint.sha256(data), "the fingerprint the imports use")
        XCTAssertEqual(copy.suggestedKind, .screenshot)
        XCTAssertTrue(f.store.pending(now: f.now).isEmpty, "without its note it doesn't exist")

        let saved = try f.store.save(copy, as: .receipt, now: f.now).get()
        XCTAssertEqual(f.store.pending(now: f.now), [saved])
        XCTAssertEqual(saved.kind, .receipt)
        XCTAssertEqual(try f.store.read(saved).get(), data)
    }

    func testNamesOnDiskSayNothing() throws {
        try f.share("December statement 5678.pdf", Data("%PDF-1.7 synthetic".utf8))
        XCTAssertEqual(f.onDisk.count, 2)
        for name in f.onDisk {
            XCTAssertNotNil(UUID(uuidString: (name as NSString).deletingPathExtension), name)
            XCTAssertFalse(name.contains("5678"))
        }
    }

    func testTheFolderStaysOutOfBackupsAndIsProtected() throws {
        try f.share("a.csv", ShareFixture.csv)
        #if canImport(Darwin)
        XCTAssertEqual(try f.store.folder.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
        #endif
        #if canImport(Darwin) && !targetEnvironment(simulator)
        for name in f.onDisk {
            let attributes = try FileManager.default.attributesOfItem(atPath: f.store.folder.appendingPathComponent(name).path)
            XCTAssertEqual(attributes[.protectionKey] as? FileProtectionType, .complete, name)
        }
        #endif
    }

    // MARK: Interrupted, stopped, no room

    func testAnInterruptedCopyIsIgnoredAndLaterDeleted() throws {
        let copy = try f.copy("a.csv", ShareFixture.csv)
        let partial = "\(UUID().uuidString).partial"
        try Data("half".utf8).write(to: f.store.folder.appendingPathComponent(partial))
        let kept = try f.share("b.csv", ShareFixture.csv + Data("x".utf8))
        XCTAssertEqual(f.store.pending(now: f.now).map(\.id), [kept.id])

        for name in f.onDisk { try f.age(name, by: 60) }
        f.store.cleanUp(now: f.now)
        XCTAssertTrue(f.onDisk.contains(partial), "the extension may still be copying it")
        XCTAssertTrue(f.onDisk.contains("\(copy.id.uuidString).shared"))

        for name in f.onDisk { try f.age(name, by: ShareLimits.abandonedAfter + 1) }
        f.store.cleanUp(now: f.now)
        XCTAssertEqual(f.onDisk, ["\(kept.id.uuidString).json", "\(kept.id.uuidString).shared"], "only what was handed over is left")
        XCTAssertEqual(try f.store.read(kept).get(), ShareFixture.csv + Data("x".utf8))
    }

    func testCancelLeavesNothing() throws {
        let stop = ShareCancellation()
        stop.cancel()
        let source = try f.file("a.png", ShareFixture.png())
        XCTAssertEqual(f.store.copy(from: source, name: "a.png", cancellation: stop), .failure(.cancelled))
        XCTAssertEqual(f.onDisk, [])
    }

    func testLowStorageIsSaidAndLeavesNothing() throws {
        let source = try f.file("a.png", ShareFixture.png())
        f.store.freeSpace = { _ in ShareLimits.freeSpaceReserve }
        XCTAssertEqual(f.store.copy(from: source, name: "a.png"), .failure(.noSpace))
        XCTAssertEqual(f.onDisk, [])
        f.store.freeSpace = { _ in nil }
        XCTAssertNoThrow(try f.store.copy(from: source, name: "a.png").get(), "iOS doesn't always say; the copy itself then decides")
    }

    // MARK: Limits

    func testAFileOverTheLimitIsRefusedWithoutACopy() throws {
        let large = ShareFixture.csv + Data(repeating: 0x20, count: SharedFileFormat.csv.maximumBytes)
        let source = try f.file("large.csv", large)
        XCTAssertEqual(f.store.copy(from: source, name: "large.csv"), .failure(.tooLarge(maximumBytes: SharedFileFormat.csv.maximumBytes)))
        XCTAssertEqual(f.onDisk, [])
        let fits = try f.file("fits.csv", large.prefix(SharedFileFormat.csv.maximumBytes))
        XCTAssertEqual(try f.store.copy(from: fits, name: "fits.csv").get().byteCount, SharedFileFormat.csv.maximumBytes)
    }

    func testAMissingOrUnsupportedFileIsRefused() throws {
        XCTAssertEqual(f.store.copy(from: f.root.appendingPathComponent("gone.pdf"), name: "gone.pdf"), .failure(.unreadable))
        XCTAssertEqual(f.store.copy(from: try f.file("a.zip", Data([0x50, 0x4B, 3, 4])), name: "a.zip"), .failure(.unsupported))
        XCTAssertEqual(f.store.copy(from: try f.file("a.pdf", Data()), name: "a.pdf"), .failure(.empty))
        XCTAssertEqual(f.onDisk, [])
    }

    func testOnlySoManyWait() throws {
        for i in 0..<ShareLimits.maximumWaiting { try f.share("\(i).csv", ShareFixture.csv + Data("\(i)".utf8), at: f.now.addingTimeInterval(Double(i))) }
        let later = f.now.addingTimeInterval(100)
        let oneMore = try f.copy("more.csv", ShareFixture.csv + Data("more".utf8))
        XCTAssertEqual(f.store.save(oneMore, as: .statement, now: later), .failure(.tooManyWaiting))
        let waiting = f.store.pending(now: later)
        XCTAssertEqual(waiting.map(\.name), (0..<ShareLimits.maximumWaiting).map { "\($0).csv" }, "oldest first, and none lost")
        f.store.remove(waiting[0].id)
        XCTAssertNoThrow(try f.store.save(oneMore, as: .statement, now: later).get())
    }

    // MARK: Time

    func testFilesExpireAfterSevenDays() throws {
        let file = try f.share("a.csv", ShareFixture.csv)
        XCTAssertEqual(f.store.pending(now: f.now.addingTimeInterval(ShareLimits.maximumAge - 1)).count, 1)
        XCTAssertEqual(file.expiresAt, f.now.addingTimeInterval(7 * 86_400))
        XCTAssertEqual(f.store.pending(now: file.expiresAt).count, 0)
        XCTAssertEqual(f.onDisk, [], "the copy goes with its note")
    }

    func testAnImpossibleDateIsRefused() throws {
        try f.share("a.csv", ShareFixture.csv, at: f.now.addingTimeInterval(ShareLimits.maximumClockSkew + 60))
        XCTAssertEqual(f.store.pending(now: f.now).count, 0)
        XCTAssertEqual(f.onDisk, [])
    }

    // MARK: Nothing in the folder is trusted

    private func note(_ file: SharedFile) -> URL { f.store.folder.appendingPathComponent("\(file.id.uuidString).json") }

    private func rewrite(_ file: SharedFile, _ change: (inout [String: Any]) -> Void) throws {
        var note = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(contentsOf: self.note(file))) as? [String: Any])
        change(&note)
        try JSONSerialization.data(withJSONObject: note).write(to: self.note(file))
    }

    func testANoteThatDoesntPassIsDeletedWithItsFile() throws {
        let changes: [(String, (inout [String: Any]) -> Void)] = [
            ("version", { $0["version"] = 99 }), ("id", { $0["id"] = UUID().uuidString }), ("size", { $0["byteCount"] = 1 }),
            ("format", { $0["format"] = "exe" }), ("kind", { $0["kind"] = "receipt" }), ("fingerprint", { $0["sha256"] = "../../x" }),
            ("missing", { $0["sharedAt"] = nil }),
        ]
        for (what, change) in changes {
            let file = try f.share("a.csv", ShareFixture.csv)
            try rewrite(file, change)
            XCTAssertEqual(f.store.pending(now: f.now), [], what)
            XCTAssertEqual(f.onDisk, [], what)
        }
        let file = try f.share("a.csv", ShareFixture.csv)
        try Data(repeating: 0x20, count: ShareLimits.maximumNoteBytes + 1).write(to: note(file))
        XCTAssertEqual(f.store.pending(now: f.now), [], "too large for a note")
        for name in ["notes.json", "../elsewhere.json"] {
            XCTAssertNoThrow(try Data("{}".utf8).write(to: f.store.folder.appendingPathComponent(name)))
        }
        try Data("x".utf8).write(to: f.store.folder.appendingPathComponent(".hidden"))
        XCTAssertEqual(f.store.pending(now: f.now), [])
        XCTAssertEqual(f.onDisk, [".hidden"], "a note without an id is deleted")
        try f.age(".hidden", by: ShareLimits.abandonedAfter + 1)
        f.store.cleanUp(now: f.now)
        XCTAssertEqual(f.onDisk, [], "and anything else that doesn't belong here")
        XCTAssertTrue(FileManager.default.fileExists(atPath: f.root.appendingPathComponent("elsewhere.json").path), "never outside its folder")
    }

    func testAnUnsafeNameIsCleanedAgain() throws {
        let file = try f.share("a.csv", ShareFixture.csv)
        try rewrite(file) { $0["name"] = "../../Library/\u{202E}secret.csv" }
        XCTAssertEqual(f.store.pending(now: f.now).map(\.name), ["secret.csv"])
    }

    func testAChangedCopyIsNeverUsed() throws {
        let file = try f.share("a.csv", ShareFixture.csv)
        var other = ShareFixture.csv
        other[other.count - 2] = 0x39
        try other.write(to: f.store.location(of: file))
        XCTAssertEqual(f.store.read(file), .failure(.damaged))
        try Data("short".utf8).write(to: f.store.location(of: file))
        XCTAssertEqual(f.store.read(file), .failure(.unreadable))
    }

    func testALinkIsNeverFollowed() throws {
        let file = try f.share("a.csv", ShareFixture.csv)
        let elsewhere = try f.file("elsewhere.csv", ShareFixture.csv)
        try FileManager.default.removeItem(at: f.store.location(of: file))
        try FileManager.default.createSymbolicLink(at: f.store.location(of: file), withDestinationURL: elsewhere)
        XCTAssertEqual(f.store.pending(now: f.now), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: elsewhere.path))
    }

    // MARK: Changes and erasing

    func testAChangedKindIsKeptAndAGoneFileStaysGone() throws {
        var file = try f.share("a.png", ShareFixture.png(), as: .undecided)
        file.kind = .receipt
        file.shownAt = f.now
        f.store.update(file)
        XCTAssertEqual(f.store.pending(now: f.now), [file])
        f.store.remove(file.id)
        f.store.update(file)
        XCTAssertEqual(f.onDisk, [])
    }

    func testDeleteAllDataRemovesTheFolderAlsoDuringAShare() throws {
        try f.share("a.csv", ShareFixture.csv)
        let copying = try f.copy("b.png", ShareFixture.png())
        f.store.removeAll()
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.store.folder.path))
        XCTAssertEqual(f.store.save(copying, as: .receipt, now: f.now), .failure(.unreadable), "nothing comes back")
        XCTAssertEqual(f.store.pending(now: f.now), [])
        f.store.cleanUp(now: f.now)
        XCTAssertNoThrow(try f.share("c.csv", ShareFixture.csv), "sharing works again afterwards")
    }
}

/// The extension's screen: what it says about each file and when it saves.
final class ShareIntakeTests: XCTestCase {
    private var f: ShareFixture!

    override func setUpWithError() throws { f = try ShareFixture() }
    override func tearDown() { f.remove(); super.tearDown() }

    private func result(_ name: String, _ data: Data) throws -> Result<PreparedSharedFile, SharedFileProblem> {
        f.store.copy(from: try f.file(name, data), name: name)
    }

    func testFromCopyingToSaved() throws {
        var intake = ShareIntake(names: ["IMG_1", "Statement"])
        XCTAssertEqual(intake.phase, .copying)
        XCTAssertFalse(intake.canSave)
        XCTAssertNil(intake.finished(0, try result("IMG_1.png", ShareFixture.png())))
        XCTAssertEqual(intake.phase, .copying, "not before every file has arrived")
        XCTAssertNil(intake.finished(1, try result("Statement.pdf", Data("%PDF-1.7".utf8))))
        XCTAssertTrue(intake.canSave)
        XCTAssertEqual(intake.rows.map(\.name), ["IMG_1.png", "Statement.pdf"])
        XCTAssertEqual(intake.rows[0].choices, [.receipt, .screenshot, .undecided])
        XCTAssertEqual(intake.rows[1].choices, [], "a statement needs no choice")
        intake.choose(.receipt, for: 1)
        intake.choose(.statement, for: 0)
        XCTAssertEqual(intake.rows.map(\.kind), [.screenshot, .statement], "only what fits the file")
        intake.choose(.undecided, for: 0)
        XCTAssertTrue(f.store.pending(now: f.now).isEmpty, "nothing is handed over before Save")

        intake.save(to: f.store, now: f.now)
        XCTAssertEqual(intake.phase, .saved)
        XCTAssertEqual(Set(f.store.pending(now: f.now).map(\.kind)), [.undecided, .statement])
        XCTAssertEqual(intake.outcome.title, "2 files saved for TallySeam")
        XCTAssertTrue(intake.outcome.detail.contains("Nothing is recorded until you do."))
        intake.save(to: f.store, now: f.now)
        XCTAssertEqual(f.store.pending(now: f.now).count, 2, "once")
    }

    func testEveryFileSaysWhatHappenedToIt() throws {
        let waiting = try f.share("Before.csv", ShareFixture.csv)
        var intake = ShareIntake(names: ["a", "b", "c", "d"], waiting: [waiting.sha256])
        XCTAssertNil(intake.finished(0, try result("a.png", ShareFixture.png())))
        let twice = try XCTUnwrap(intake.finished(1, try result("b.png", ShareFixture.png())), "the second copy isn't needed")
        let again = try XCTUnwrap(intake.finished(2, try result("c.csv", ShareFixture.csv)))
        for copy in [twice, again] { f.store.discard(copy.id) }
        XCTAssertNil(intake.finished(3, try result("d.zip", Data([0x50, 0x4B, 3, 4]))))
        XCTAssertEqual(intake.rows.map(\.state).dropFirst(), [.problem(.sameAsAnother), .problem(.alreadyWaiting), .problem(.unsupported)])
        intake.save(to: f.store, now: f.now)
        XCTAssertEqual(intake.outcome.title, "Saved for TallySeam")
        XCTAssertTrue(intake.outcome.detail.contains("3 files weren't added."), intake.outcome.detail)
        XCTAssertEqual(f.onDisk.count, 4, "two files with their notes, and no leftovers")
    }

    func testItNeverClaimsSuccessWhenNothingWasSaved() throws {
        var intake = ShareIntake(names: ["a"])
        XCTAssertNil(intake.finished(0, .failure(.tooLarge(maximumBytes: 10))))
        XCTAssertFalse(intake.canSave)
        XCTAssertEqual(intake.outcome.title, "Nothing was saved")
        var known = ShareIntake(names: ["a"], waiting: [DocumentFingerprint.sha256(ShareFixture.csv)])
        _ = known.finished(0, try result("a.csv", ShareFixture.csv))
        XCTAssertEqual(known.outcome.title, "Already in TallySeam")
        let none = ShareIntake(unavailable: ["a", "b"])
        XCTAssertEqual(none.phase, .choosing)
        XCTAssertFalse(none.canSave)
        XCTAssertEqual(none.outcome.title, "Nothing was saved")
    }

    func testAFileThatCantBeHandedOverLeavesNothing() throws {
        var intake = ShareIntake(names: ["a"])
        let copy = try result("a.png", ShareFixture.png())
        _ = intake.finished(0, copy)
        f.store.removeAll()
        intake.save(to: f.store, now: f.now)
        XCTAssertEqual(intake.rows[0].state, .problem(.unreadable))
        XCTAssertEqual(intake.outcome.title, "Nothing was saved")
    }

    func testCancelKeepsNothing() throws {
        var intake = ShareIntake(names: ["a", "b"])
        _ = intake.finished(0, try result("a.png", ShareFixture.png()))
        intake.discard(from: f.store)
        XCTAssertEqual(f.onDisk, [])
    }

    func testMoreThanTheMaximumIsSaid() {
        let intake = ShareIntake(names: (0...ShareLimits.maximumFilesPerShare).map { "\($0)" })
        XCTAssertEqual(intake.rows.last?.state, .problem(.tooManyFiles))
        XCTAssertEqual(intake.rows.filter { $0.state == .copying }.count, ShareLimits.maximumFilesPerShare)
    }
}
