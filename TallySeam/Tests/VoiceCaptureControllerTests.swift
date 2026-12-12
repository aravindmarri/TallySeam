import Foundation
import XCTest
@testable import TallySeam

/// A clock the test moves by hand.
private final class VoiceTestClock: @unchecked Sendable {
    var now: Date
    init(_ now: Date) { self.now = now }
}

/// Stands in for the microphone and the on-device recognizer: the test sends the events.
@MainActor
private final class VoiceFakeRecognizer: VoiceRecognizing {
    let kind: VoiceRecognizerKind
    var startError: VoiceCaptureError?
    /// Delivered as soon as the microphone is told to stop, like a recognizer that finishes at once.
    var finalOnFinish: String?
    private(set) var startCount = 0
    private(set) var finishCount = 0
    private(set) var cancelCount = 0
    private(set) var locale: Locale?
    private var onEvent: (@MainActor @Sendable (VoiceEngineEvent) -> Void)?

    init(kind: VoiceRecognizerKind, startError: VoiceCaptureError?, finalOnFinish: String?) {
        self.kind = kind
        self.startError = startError
        self.finalOnFinish = finalOnFinish
    }

    func start(locale: Locale, onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void) async throws {
        startCount += 1
        self.locale = locale
        if let startError { throw startError }
        self.onEvent = onEvent
    }

    func finish() {
        finishCount += 1
        if let finalOnFinish { onEvent?(.final(finalOnFinish)) }
    }

    /// The callback is kept, so the test can check that late events from a cancelled recording are ignored.
    func cancel() { cancelCount += 1 }

    func send(_ event: VoiceEngineEvent) { onEvent?(event) }
}

/// Permissions, availability and the language download, all synthetic. Counts every request.
@MainActor
private final class VoiceFakeServices: VoiceSpeechServices {
    var microphonePermission: VoicePermission
    var speechPermission: VoicePermission
    var microphoneAnswer = true
    var speechAnswer: VoicePermission = .granted
    var availabilityResult: VoiceAvailability = .ready(.speechAnalyzer)
    var downloadFails = false
    /// While true, the download waits (to check what can happen meanwhile).
    var holdDownload = false
    var startError: VoiceCaptureError?
    var finalOnFinish: String?
    private(set) var microphoneRequests = 0
    private(set) var speechRequests = 0
    private(set) var availabilityChecks = 0
    private(set) var downloads = 0
    private(set) var recognizers: [VoiceFakeRecognizer] = []

    init(microphone: VoicePermission = .granted, speech: VoicePermission = .granted) {
        microphonePermission = microphone
        speechPermission = speech
    }

    var recognizer: VoiceFakeRecognizer? { recognizers.last }

    func requestMicrophone() async -> Bool {
        microphoneRequests += 1
        microphonePermission = microphoneAnswer ? .granted : .denied
        return microphoneAnswer
    }

    func requestSpeech() async -> VoicePermission {
        speechRequests += 1
        speechPermission = speechAnswer
        return speechAnswer
    }

    func availability(for locale: Locale) async -> VoiceAvailability {
        availabilityChecks += 1
        return availabilityResult
    }

    func downloadLanguage(for locale: Locale) async throws {
        downloads += 1
        while holdDownload { try? await Task.sleep(nanoseconds: 5_000_000) }
        if downloadFails { throw VoiceCaptureError.unavailable }
        availabilityResult = .ready(.speechAnalyzer)
    }

    func makeRecognizer(_ kind: VoiceRecognizerKind) -> any VoiceRecognizing {
        let r = VoiceFakeRecognizer(kind: kind, startError: startError, finalOnFinish: finalOnFinish)
        recognizers.append(r)
        return r
    }
}

/// Momentum Phase 9: the recording flow with fake permissions and a fake recognizer (no microphone, no audio,
/// synthetic text). Nothing is asked of the system before the user has seen why, a "no" is never asked again,
/// recognition is on this iPhone only and Apple's language files download only from the user's tap, recording
/// stops at the time limit, on interruptions, a lost microphone or leaving the app, cancel forgets the text,
/// and events from an earlier recording are ignored.
@MainActor
final class VoiceCaptureControllerTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 1_797_000_000)

    private func controller(_ services: VoiceFakeServices, limit: TimeInterval = VoiceCaptureController.maximumDuration,
                            clock: VoiceTestClock? = nil) -> VoiceCaptureController {
        let clock = clock ?? VoiceTestClock(start)
        return VoiceCaptureController(services: services, locale: Locale(identifier: "en_US"), limit: limit, clock: { clock.now })
    }

    private func waitFor(timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() && Date() < deadline { try? await Task.sleep(nanoseconds: 10_000_000) }
    }

    /// A controller that is listening, with its fake recognizer.
    private func listening(_ services: VoiceFakeServices = VoiceFakeServices(), limit: TimeInterval = VoiceCaptureController.maximumDuration,
                           clock: VoiceTestClock? = nil) async throws -> (VoiceCaptureController, VoiceFakeRecognizer) {
        let c = controller(services, limit: limit, clock: clock)
        await c.start()
        XCTAssertEqual(c.phase, .listening)
        return (c, try XCTUnwrap(services.recognizer))
    }

    // MARK: Permissions

    func testNothingIsAskedOfTheSystemBeforeTheUserHasSeenWhy() async {
        let services = VoiceFakeServices(microphone: .notDetermined, speech: .notDetermined)
        let c = controller(services)
        await c.start()
        XCTAssertEqual(c.phase, .explainPermissions)
        XCTAssertEqual(services.microphoneRequests, 0)
        XCTAssertEqual(services.speechRequests, 0)
        XCTAssertEqual(services.availabilityChecks, 0)
        XCTAssertTrue(services.recognizers.isEmpty, "the microphone isn't touched")

        await c.continueAfterExplanation()
        XCTAssertEqual(services.microphoneRequests, 1)
        XCTAssertEqual(services.speechRequests, 1)
        XCTAssertEqual(c.phase, .listening)
        XCTAssertEqual(services.recognizer?.locale?.identifier, "en_US")
    }

    func testAPermissionTheUserTurnedDownIsNeverAskedAgain() async {
        let services = VoiceFakeServices(microphone: .notDetermined, speech: .notDetermined)
        services.microphoneAnswer = false
        let c = controller(services)
        await c.start()
        await c.continueAfterExplanation()
        XCTAssertEqual(c.phase, .unavailable(.microphoneDenied))
        XCTAssertEqual(services.speechRequests, 0, "speech isn't asked for after the microphone was turned down")
        await c.start()
        await c.continueAfterExplanation()
        XCTAssertEqual(c.phase, .unavailable(.microphoneDenied))
        XCTAssertEqual(services.microphoneRequests, 1, "asked once, never again")
        XCTAssertTrue(VoiceUnavailableReason.microphoneDenied.offersSettings)
        XCTAssertTrue(VoiceUnavailableReason.microphoneDenied.message.contains("type the sentence"))

        let speech = VoiceFakeServices(microphone: .granted, speech: .notDetermined)
        speech.speechAnswer = .denied
        let s = controller(speech)
        await s.start()
        await s.continueAfterExplanation()
        XCTAssertEqual(s.phase, .unavailable(.speechDenied))
        await s.start()
        XCTAssertEqual(speech.speechRequests, 1)
        XCTAssertEqual(speech.microphoneRequests, 0, "a microphone already allowed isn't asked for")
        XCTAssertTrue(speech.recognizers.isEmpty)
    }

    func testDeniedAndRestrictedPermissionsExplainWithoutAsking() async {
        let cases: [(VoicePermission, VoicePermission, VoiceUnavailableReason)] = [
            (.denied, .granted, .microphoneDenied), (.restricted, .granted, .microphoneDenied),
            (.granted, .denied, .speechDenied), (.granted, .restricted, .speechRestricted),
            (.denied, .notDetermined, .microphoneDenied),
        ]
        for (mic, speech, reason) in cases {
            let services = VoiceFakeServices(microphone: mic, speech: speech)
            let c = controller(services)
            await c.start()
            XCTAssertEqual(c.phase, .unavailable(reason), "\(mic) \(speech)")
            XCTAssertEqual(services.microphoneRequests + services.speechRequests, 0)
            XCTAssertTrue(services.recognizers.isEmpty)
        }
        XCTAssertFalse(VoiceUnavailableReason.speechRestricted.offersSettings, "Settings can't change a restriction")
        let restricted = VoiceFakeServices(microphone: .granted, speech: .notDetermined)
        restricted.speechAnswer = .restricted
        let c = controller(restricted)
        await c.start()
        await c.continueAfterExplanation()
        XCTAssertEqual(c.phase, .unavailable(.speechRestricted))
    }

    func testContinuingWithoutTheExplanationDoesNothing() async {
        let services = VoiceFakeServices(microphone: .notDetermined, speech: .notDetermined)
        let c = controller(services)
        await c.continueAfterExplanation()
        XCTAssertEqual(c.phase, .idle)
        XCTAssertEqual(services.microphoneRequests, 0)
    }

    // MARK: On-device recognition only

    func testRecognitionIsAlwaysOnThisIPhoneAndNeverAServer() {
        typealias Row = (VoiceAnalyzerAssets, VoiceLegacyRecognizer, VoiceAvailability)
        let rows: [Row] = [
            (.installed, .serverOnly, .ready(.speechAnalyzer)),
            (.installed, .onDevice(isAvailable: true), .ready(.speechAnalyzer)),
            (.unsupported, .onDevice(isAvailable: true), .ready(.onDeviceSpeechRecognizer)),
            (.downloadable, .onDevice(isAvailable: true), .ready(.onDeviceSpeechRecognizer)),
            (.downloadable, .serverOnly, .needsLanguageDownload),
            (.downloadable, .noLanguage, .needsLanguageDownload),
            (.downloading, .noLanguage, .downloading),
            (.unsupported, .onDevice(isAvailable: false), .temporarilyUnavailable),
            (.unsupported, .noLanguage, .unsupportedLanguage("xx_YY")),
            (.unsupported, .serverOnly, .onDeviceUnavailable),
        ]
        for (analyzer, legacy, expected) in rows {
            XCTAssertEqual(VoiceAvailability.resolve(analyzer: analyzer, legacy: legacy, languageID: "xx_YY"), expected, "\(analyzer) \(legacy)")
        }
        for analyzer in [VoiceAnalyzerAssets.unsupported, .downloadable, .downloading, .installed] {
            let result = VoiceAvailability.resolve(analyzer: analyzer, legacy: .serverOnly, languageID: "xx_YY")
            XCTAssertNotEqual(result, .ready(.onDeviceSpeechRecognizer), "a server-only recognizer is never used")
        }
        XCTAssertTrue(VoiceUnavailableReason.onDeviceUnavailable.message.contains("never sends audio to a server"))
    }

    func testTheOlderRecognizerIsUsedOnlyWhenItRunsOnDevice() async {
        let services = VoiceFakeServices()
        services.availabilityResult = .ready(.onDeviceSpeechRecognizer)
        let c = controller(services)
        await c.start()
        XCTAssertEqual(c.phase, .listening)
        XCTAssertEqual(c.recognizerKind, .onDeviceSpeechRecognizer)
        XCTAssertEqual(services.recognizer?.kind, .onDeviceSpeechRecognizer)
    }

    func testWhenRecognitionCantRunTheReasonIsShownAndNothingListens() async {
        let rows: [(VoiceAvailability, VoiceCaptureController.Phase)] = [
            (.onDeviceUnavailable, .unavailable(.onDeviceUnavailable)),
            (.unsupportedLanguage("xx_YY"), .unavailable(.unsupportedLanguage("xx_YY"))),
            (.temporarilyUnavailable, .unavailable(.temporarilyUnavailable)),
            (.downloading, .downloading),
        ]
        for (availability, phase) in rows {
            let services = VoiceFakeServices()
            services.availabilityResult = availability
            let c = controller(services)
            await c.start()
            XCTAssertEqual(c.phase, phase)
            XCTAssertTrue(services.recognizers.isEmpty, "\(availability)")
            XCTAssertEqual(services.downloads, 0)
        }
        XCTAssertTrue(VoiceUnavailableReason.unsupportedLanguage("xx_YY").message.contains("xx_YY"))
    }

    // MARK: Apple's language files

    func testTheLanguageDownloadStartsOnlyFromTheUsersTap() async {
        let services = VoiceFakeServices()
        services.availabilityResult = .needsLanguageDownload
        let c = controller(services)
        await c.start()
        XCTAssertEqual(c.phase, .needsDownload)
        await c.start()
        XCTAssertEqual(services.downloads, 0, "opening or retrying never downloads")
        XCTAssertTrue(services.recognizers.isEmpty)

        await c.downloadLanguage()
        XCTAssertEqual(services.downloads, 1)
        XCTAssertFalse(c.isDownloading)
        XCTAssertEqual(c.phase, .listening, "listening starts once the files are on this iPhone")

        let idle = controller(VoiceFakeServices())
        await idle.downloadLanguage()
        XCTAssertEqual(idle.phase, .idle, "no download unless it was offered")
    }

    func testNothingElseStartsWhileTheDownloadRunsAndCancelStopsListeningAfterIt() async {
        let services = VoiceFakeServices()
        services.availabilityResult = .needsLanguageDownload
        services.holdDownload = true
        let c = controller(services)
        await c.start()
        let task = Task { await c.downloadLanguage() }
        await waitFor { c.isDownloading }
        XCTAssertEqual(c.phase, .downloading)
        let checks = services.availabilityChecks
        await c.start()
        await c.downloadLanguage()
        XCTAssertEqual(services.availabilityChecks, checks, "start waits for the download")
        XCTAssertEqual(services.downloads, 1, "one download at a time")

        c.cancel()
        services.holdDownload = false
        await task.value
        XCTAssertFalse(c.isDownloading)
        XCTAssertEqual(c.phase, .idle, "the files stay installed, but nothing starts listening")
        XCTAssertTrue(services.recognizers.isEmpty)
    }

    func testAFailedDownloadSaysSo() async {
        let services = VoiceFakeServices()
        services.availabilityResult = .needsLanguageDownload
        services.downloadFails = true
        let c = controller(services)
        await c.start()
        await c.downloadLanguage()
        XCTAssertEqual(c.phase, .unavailable(.downloadFailed))
        XCTAssertFalse(c.isDownloading)
        XCTAssertEqual(VoiceUnavailableReason.downloadFailed.title, "Download Didn't Finish")
    }

    // MARK: Recording

    func testTheLiveTextAndWaveformFollowTheRecording() async throws {
        let (c, r) = try await listening()
        r.send(.partial("Spent 12"))
        XCTAssertEqual(c.transcript, "Spent 12")
        r.send(.partial("Spent 12 dollars at Starbucks"))
        XCTAssertEqual(c.transcript, "Spent 12 dollars at Starbucks", "each partial replaces the last")
        for i in 0..<60 { r.send(.level(i % 3 == 0 ? 1.5 : (i % 3 == 1 ? -0.2 : 0.4))) }
        XCTAssertEqual(c.levels.count, VoiceCaptureController.maximumLevels)
        XCTAssertTrue(c.levels.allSatisfy { (0...1).contains($0) })

        c.stop()
        XCTAssertEqual(c.phase, .finishing(.user))
        XCTAssertEqual(r.finishCount, 1, "the microphone stops at once")
        let levels = c.levels.count
        r.send(.level(0.5))
        XCTAssertEqual(c.levels.count, levels, "no more waveform after stopping")
        r.send(.final("Spent 12 dollars at Starbucks."))
        XCTAssertEqual(c.phase, .stopped(.user))
        XCTAssertEqual(c.transcript, "Spent 12 dollars at Starbucks.")
        XCTAssertTrue(c.levels.isEmpty)
        XCTAssertNil(VoiceStopReason.user.message)
    }

    func testStartingAgainWhileRecordingDoesNothing() async throws {
        let services = VoiceFakeServices()
        let (c, r) = try await listening(services)
        await c.start()
        XCTAssertEqual(services.recognizers.count, 1)
        XCTAssertEqual(r.startCount, 1)
        XCTAssertEqual(c.phase, .listening)
    }

    func testTheClockShowsTheTimeRecorded() async throws {
        let clock = VoiceTestClock(start)
        let (c, r) = try await listening(clock: clock)
        clock.now = start.addingTimeInterval(12)
        XCTAssertEqual(c.elapsed(), 12, accuracy: 0.001)
        c.stop()
        clock.now = start.addingTimeInterval(40)
        XCTAssertEqual(c.elapsed(), 12, accuracy: 0.001, "the clock stops with the recording")
        r.send(.final("Coffee 5 dollars"))
        XCTAssertEqual(c.elapsed(), 12, accuracy: 0.001)
    }

    func testRecordingStopsAtTheTimeLimit() async throws {
        XCTAssertEqual(VoiceCaptureController.maximumDuration, 30)
        let services = VoiceFakeServices()
        services.finalOnFinish = "Coffee 5 dollars"
        let clock = VoiceTestClock(start)
        let (c, r) = try await listening(services, limit: 0.1, clock: clock)
        clock.now = start.addingTimeInterval(45)
        await waitFor { c.phase == .stopped(.timeLimit) }
        XCTAssertEqual(c.phase, .stopped(.timeLimit))
        XCTAssertEqual(r.finishCount, 1)
        XCTAssertEqual(c.transcript, "Coffee 5 dollars", "the text is kept for review")
        XCTAssertEqual(c.elapsed(), 0.1, accuracy: 0.001, "never more than the limit")
        XCTAssertTrue(VoiceStopReason.timeLimit.message?.contains("30 seconds") == true)
    }

    func testInterruptionsAndALostMicrophoneStopAndKeepTheText() async throws {
        for (event, reason) in [(VoiceEngineEvent.interrupted, VoiceStopReason.interrupted), (.inputLost, .inputLost)] {
            let (c, r) = try await listening()
            r.send(.partial("Lunch 15 dollars"))
            r.send(event)
            XCTAssertEqual(c.phase, .finishing(reason))
            XCTAssertEqual(r.finishCount, 1)
            r.send(.final(""))
            XCTAssertEqual(c.phase, .stopped(reason))
            XCTAssertEqual(c.transcript, "Lunch 15 dollars", "an empty final keeps the text so far")
            XCTAssertNotNil(reason.message)
        }
    }

    func testLeavingTheAppStopsRecordingAtOnce() async throws {
        let (c, r) = try await listening()
        r.send(.partial("Uber 18 dollars"))
        c.appBecameInactive()
        XCTAssertEqual(c.phase, .finishing(.appInactive))
        XCTAssertEqual(r.finishCount, 1)
        r.send(.final("Uber 18 dollars"))
        XCTAssertEqual(c.phase, .stopped(.appInactive))
        c.appBecameInactive()
        XCTAssertEqual(c.phase, .stopped(.appInactive), "a stopped recording stays for review")

        let asking = controller(VoiceFakeServices(microphone: .notDetermined, speech: .notDetermined))
        await asking.start()
        asking.appBecameInactive()
        XCTAssertEqual(asking.phase, .idle, "the explanation closes rather than asking later")
    }

    func testTheRecognizerEndingByItselfStopsTheMicrophone() async throws {
        let (c, r) = try await listening()
        r.send(.partial("Uber 18"))
        r.send(.final("Uber 18 dollars"))
        XCTAssertEqual(c.phase, .stopped(.user))
        XCTAssertEqual(c.transcript, "Uber 18 dollars")
        XCTAssertEqual(r.cancelCount, 1, "the microphone stops too")
        XCTAssertNotNil(c.stoppedAt)
    }

    func testAFailureKeepsTheTextForReview() async throws {
        let (c, r) = try await listening()
        r.send(.partial("Groceries 40 dollars"))
        r.send(.failed)
        XCTAssertEqual(c.phase, .stopped(.failed))
        XCTAssertEqual(c.transcript, "Groceries 40 dollars")
        XCTAssertEqual(r.cancelCount, 1)

        let (c2, r2) = try await listening()
        r2.send(.partial("Gas 30"))
        r2.send(.interrupted)
        r2.send(.failed)
        XCTAssertEqual(c2.phase, .stopped(.interrupted), "the first reason is kept")
        XCTAssertEqual(c2.transcript, "Gas 30")
    }

    func testAFinalTextThatNeverComesFallsBackToTheTextSoFar() async throws {
        XCTAssertEqual(VoiceCaptureController.finishTimeout, 3)
        let (c, r) = try await listening()
        r.send(.partial("Gas 30 dollars"))
        c.stop()
        XCTAssertEqual(c.phase, .finishing(.user))
        await waitFor(timeout: 8) { c.phase == .stopped(.user) }
        XCTAssertEqual(c.phase, .stopped(.user))
        XCTAssertEqual(c.transcript, "Gas 30 dollars")
    }

    func testAMicrophoneThatCantStartSaysSo() async {
        let busy = VoiceFakeServices()
        busy.startError = .microphoneUnavailable
        let c = controller(busy)
        await c.start()
        XCTAssertEqual(c.phase, .unavailable(.microphoneUnavailable))
        XCTAssertEqual(busy.recognizer?.cancelCount, 1)

        let broken = VoiceFakeServices()
        broken.startError = .unavailable
        let b = controller(broken)
        await b.start()
        XCTAssertEqual(b.phase, .unavailable(.failed))
    }

    // MARK: Forgetting

    func testCancelForgetsEverythingAndIgnoresLateEvents() async throws {
        let (c, r) = try await listening()
        r.send(.partial("Rent 1200 dollars"))
        r.send(.level(0.5))
        c.cancel()
        XCTAssertEqual(c.phase, .idle)
        XCTAssertEqual(c.transcript, "")
        XCTAssertTrue(c.levels.isEmpty)
        XCTAssertNil(c.startedAt)
        XCTAssertEqual(r.cancelCount, 1)
        r.send(.partial("late"))
        r.send(.final("late"))
        r.send(.interrupted)
        XCTAssertEqual(c.transcript, "")
        XCTAssertEqual(c.phase, .idle)
    }

    func testEventsFromAnEarlierRecordingAreIgnored() async throws {
        let services = VoiceFakeServices()
        let (c, first) = try await listening(services)
        c.cancel()
        await c.start()
        let second = try XCTUnwrap(services.recognizer)
        XCTAssertFalse(first === second)
        first.send(.partial("old"))
        first.send(.interrupted)
        XCTAssertEqual(c.transcript, "")
        XCTAssertEqual(c.phase, .listening)
        second.send(.partial("new"))
        XCTAssertEqual(c.transcript, "new")
    }

    func testTheTextIsCappedAndCanBeEdited() async throws {
        let (c, r) = try await listening()
        r.send(.partial(String(repeating: "coffee ", count: 300)))
        XCTAssertEqual(c.transcript.count, VoiceText.maximumCharacters)
        r.send(.final(""))
        c.setTranscript("Coffee 5 dollars at Blue Bottle")
        XCTAssertEqual(c.transcript, "Coffee 5 dollars at Blue Bottle")
        c.setTranscript(String(repeating: "x", count: 5_000))
        XCTAssertEqual(c.transcript.count, VoiceText.maximumCharacters)
    }

    // MARK: Waveform level

    func testTheLevelMeter() {
        XCTAssertEqual(VoiceLevelMeter.level(rms: 1), 1, accuracy: 0.0001)
        XCTAssertEqual(VoiceLevelMeter.level(rms: 0.1), 0.6, accuracy: 0.0001, "-20 dB")
        XCTAssertEqual(VoiceLevelMeter.level(rms: 2), 1, "louder than full scale is still 1")
        XCTAssertEqual(VoiceLevelMeter.level(rms: 0.001), 0, "-60 dB is below the floor")
        XCTAssertEqual(VoiceLevelMeter.level(rms: 0), 0)
        XCTAssertEqual(VoiceLevelMeter.level(rms: .nan), 0)
        XCTAssertEqual(VoiceLevelMeter.level(rms: .infinity), 0)

        let half: [Float] = [0.5, -0.5, 0.5, -0.5]
        XCTAssertEqual(half.withUnsafeBufferPointer { VoiceLevelMeter.level(of: $0) }, 0.8796, accuracy: 0.001)
        let empty: [Float] = []
        XCTAssertEqual(empty.withUnsafeBufferPointer { VoiceLevelMeter.level(of: $0) }, 0)
        let noisy: [Float] = [.nan, 1, -1, .infinity]
        let level = noisy.withUnsafeBufferPointer { VoiceLevelMeter.level(of: $0) }
        XCTAssertTrue(level.isFinite && (0...1).contains(level), "bad samples are skipped")
    }
}
