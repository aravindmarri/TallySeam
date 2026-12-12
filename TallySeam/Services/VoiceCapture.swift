import Foundation
import Observation

// Momentum Phase 9: Tally Voice capture. One short, user-started recording at a time, recognized on this
// iPhone only. There is no background or continuous listening and no wake word. Audio stays in memory
// buffers for the length of the recording and is never written to a file, kept, logged or sent anywhere.
// The recognizers sit behind protocols so the flow is tested with synthetic transcripts and no microphone.

enum VoicePermission: String, Equatable, Sendable { case notDetermined, granted, denied, restricted }

/// Which on-device recognizer is used.
enum VoiceRecognizerKind: String, Equatable, Sendable {
    /// iOS 26 SpeechAnalyzer with SpeechTranscriber: on-device by design, with language assets from Apple.
    case speechAnalyzer
    /// SFSpeechRecognizer with `requiresOnDeviceRecognition`. Used only where on-device recognition is supported.
    case onDeviceSpeechRecognizer
}

/// Whether offline recognition can run for the language right now.
enum VoiceAvailability: Equatable, Sendable {
    case ready(VoiceRecognizerKind)
    /// The language can be recognized on this iPhone once Apple's on-device language files are downloaded.
    /// The download only starts when the user taps the button that says so.
    case needsLanguageDownload
    case downloading
    case unsupportedLanguage(String)
    /// This iPhone, iOS version or language has no on-device recognition. Nothing is ever sent to a server instead.
    case onDeviceUnavailable
    /// Recognition is temporarily unavailable (for example, the system is still setting it up).
    case temporarilyUnavailable
}

/// What the iOS 26 SpeechAnalyzer has for the language: nothing, files that can be downloaded, files on their way
/// or files ready on this iPhone.
enum VoiceAnalyzerAssets: Equatable, Sendable { case unsupported, downloadable, downloading, installed }

/// What the older recognizer offers for the language. Only on-device support counts.
enum VoiceLegacyRecognizer: Equatable, Sendable { case noLanguage, serverOnly, onDevice(isAvailable: Bool) }

extension VoiceAvailability {
    /// The order: SpeechAnalyzer with its files installed, then the older recognizer on-device, then offering
    /// Apple's language download. A server recognizer is never a fallback.
    static func resolve(analyzer: VoiceAnalyzerAssets, legacy: VoiceLegacyRecognizer, languageID: String) -> VoiceAvailability {
        if analyzer == .installed { return .ready(.speechAnalyzer) }
        if case .onDevice(isAvailable: true) = legacy { return .ready(.onDeviceSpeechRecognizer) }
        switch analyzer {
        case .downloadable: return .needsLanguageDownload
        case .downloading: return .downloading
        case .installed, .unsupported: break
        }
        switch legacy {
        case .onDevice: return .temporarilyUnavailable
        case .noLanguage: return .unsupportedLanguage(languageID)
        case .serverOnly: return .onDeviceUnavailable
        }
    }
}

/// Turns microphone samples into a 0...1 level for the waveform (-50 dB and quieter is 0).
enum VoiceLevelMeter {
    static let floorDecibels: Float = -50

    static func level(of samples: UnsafeBufferPointer<Float>) -> Float {
        guard !samples.isEmpty else { return 0 }
        var sum: Float = 0
        for sample in samples where sample.isFinite { sum += sample * sample }
        return level(rms: (sum / Float(samples.count)).squareRoot())
    }

    static func level(rms: Float) -> Float {
        guard rms.isFinite, rms > 0 else { return 0 }
        let decibels = 20 * log10(rms)
        return min(1, max(0, (decibels - floorDecibels) / -floorDecibels))
    }
}

enum VoiceEngineEvent: Equatable, Sendable {
    /// The text so far (replaces the previous partial text).
    case partial(String)
    /// The final text after the recording stopped.
    case final(String)
    /// Input level, 0...1, for the waveform.
    case level(Float)
    /// A call, Siri or another app took the audio.
    case interrupted
    /// The microphone in use went away (a headset unplugged, media services reset).
    case inputLost
    case failed
}

enum VoiceCaptureError: Error, Equatable, Sendable {
    case unavailable, onDeviceUnavailable, microphoneUnavailable, audioFormat
}

/// One recognizer for one recording.
@MainActor
protocol VoiceRecognizing: AnyObject {
    /// Starts the microphone and on-device recognition. Events are delivered on the main actor.
    func start(locale: Locale, onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void) async throws
    /// Stops the microphone at once; the final text follows as `.final`.
    func finish()
    /// Stops the microphone at once; nothing more is delivered.
    func cancel()
}

/// Permissions, availability and recognizers. The app uses the system implementation; tests use fakes.
@MainActor
protocol VoiceSpeechServices: AnyObject {
    var microphonePermission: VoicePermission { get }
    var speechPermission: VoicePermission { get }
    func requestMicrophone() async -> Bool
    func requestSpeech() async -> VoicePermission
    func availability(for locale: Locale) async -> VoiceAvailability
    /// Downloads Apple's on-device language files. Only ever called from the user's tap on "Download".
    func downloadLanguage(for locale: Locale) async throws
    func makeRecognizer(_ kind: VoiceRecognizerKind) -> any VoiceRecognizing
}

/// Why voice capture can't be used, in plain words, with the way forward (typing always works).
enum VoiceUnavailableReason: Equatable, Sendable {
    case microphoneDenied, speechDenied, speechRestricted, unsupportedLanguage(String), onDeviceUnavailable, temporarilyUnavailable
    case downloadFailed, microphoneUnavailable, failed

    var title: String {
        switch self {
        case .microphoneDenied: "Microphone Access Is Off"
        case .speechDenied: "Speech Recognition Is Off"
        case .speechRestricted: "Speech Recognition Isn't Allowed"
        case .unsupportedLanguage: "Language Not Available"
        case .onDeviceUnavailable: "Offline Recognition Isn't Available"
        case .temporarilyUnavailable: "Speech Recognition Isn't Ready"
        case .downloadFailed: "Download Didn't Finish"
        case .microphoneUnavailable: "No Microphone Available"
        case .failed: "Recording Stopped"
        }
    }

    var message: String {
        switch self {
        case .microphoneDenied:
            "You turned off microphone access for TallySeam. It isn't asked for again here. You can turn it on in Settings, or type the sentence instead."
        case .speechDenied:
            "You turned off speech recognition for TallySeam. It isn't asked for again here. You can turn it on in Settings, or type the sentence instead."
        case .speechRestricted:
            "Speech recognition is restricted on this iPhone (for example by Screen Time). Type the sentence instead."
        case .unsupportedLanguage(let id):
            "On-device recognition isn't available for your language (\(id)). TallySeam never sends audio to a server, so type the sentence instead."
        case .onDeviceUnavailable:
            "This iPhone or iOS version can't recognize speech offline for your language. TallySeam never sends audio to a server, so type the sentence instead."
        case .temporarilyUnavailable:
            "Speech recognition isn't ready on this iPhone right now. Try again in a moment, or type the sentence."
        case .downloadFailed:
            "Apple's on-device language files didn't finish downloading. Try again later, or type the sentence."
        case .microphoneUnavailable:
            "The microphone isn't available right now, perhaps because another app or a call is using it. Type the sentence instead."
        case .failed:
            "Recognition stopped unexpectedly. Nothing was saved. Try again, or type the sentence."
        }
    }

    /// Shown only where it can help: a denied permission is changed in Settings, never asked again in the app.
    var offersSettings: Bool { self == .microphoneDenied || self == .speechDenied }
}

/// Why a recording stopped. Cancel and lock discard the text; the others keep it for review.
enum VoiceStopReason: String, Equatable, Sendable {
    case user, timeLimit, interrupted, inputLost, appInactive, failed

    var message: String? {
        switch self {
        case .user: nil
        case .timeLimit: "Recording stops after \(Int(VoiceCaptureController.maximumDuration)) seconds. Check the text below."
        case .interrupted: "Recording stopped because a call, Siri or another app needed the audio."
        case .inputLost: "Recording stopped because the microphone changed."
        case .appInactive: "Recording stopped when TallySeam went to the background."
        case .failed: "Recognition stopped unexpectedly. Check the text, or try again."
        }
    }
}

@MainActor
@Observable
final class VoiceCaptureController {
    enum Phase: Equatable {
        case idle
        case checking
        /// Before the system asks: what the microphone and speech recognition are used for.
        case explainPermissions
        case needsDownload
        case downloading
        case unavailable(VoiceUnavailableReason)
        case listening
        case finishing(VoiceStopReason)
        case stopped(VoiceStopReason)
    }

    /// The longest recording. Short on purpose: one or a few payments per capture.
    static let maximumDuration: TimeInterval = 30
    /// Level samples kept for the waveform.
    static let maximumLevels = 48
    /// Waiting this long for the final text after stopping, then the text so far is used.
    static let finishTimeout: TimeInterval = 3

    private(set) var phase: Phase = .idle
    private(set) var transcript = ""
    private(set) var levels: [Float] = []
    private(set) var startedAt: Date?
    private(set) var stoppedAt: Date?
    private(set) var recognizerKind: VoiceRecognizerKind?

    private let services: any VoiceSpeechServices
    private let locale: Locale
    private let limit: TimeInterval
    private let clock: () -> Date
    private var recognizer: (any VoiceRecognizing)?
    private var timers: [Task<Void, Never>] = []
    /// Increases with every recording, so events from an older one are ignored.
    private var generation = 0
    /// True only while the download the user asked for is running.
    private(set) var isDownloading = false

    init(services: any VoiceSpeechServices, locale: Locale = .current, limit: TimeInterval = VoiceCaptureController.maximumDuration,
         clock: @escaping () -> Date = Date.init) {
        self.services = services
        self.locale = locale
        self.limit = limit
        self.clock = clock
    }

    var isRecording: Bool {
        if case .listening = phase { return true }
        if case .finishing = phase { return true }
        return false
    }

    /// Seconds recorded so far (or in total, once stopped).
    func elapsed(at now: Date? = nil) -> TimeInterval {
        guard let startedAt else { return 0 }
        return min(limit, max(0, (stoppedAt ?? now ?? clock()).timeIntervalSince(startedAt)))
    }

    // MARK: Start

    /// The user chose to speak. Nothing is asked of the system until they have seen why.
    func start() async {
        guard !isRecording, phase != .checking, !isDownloading else { return }
        let mic = services.microphonePermission
        let speech = services.speechPermission
        if mic == .denied || mic == .restricted { phase = .unavailable(.microphoneDenied); return }
        if speech == .denied { phase = .unavailable(.speechDenied); return }
        if speech == .restricted { phase = .unavailable(.speechRestricted); return }
        if mic == .notDetermined || speech == .notDetermined {
            phase = .explainPermissions
            return
        }
        await checkAndListen()
    }

    /// After the explanation: the system asks for the microphone, then for speech recognition. A "no"
    /// is final here; it is never asked again from TallySeam.
    func continueAfterExplanation() async {
        guard phase == .explainPermissions else { return }
        phase = .checking
        if services.microphonePermission == .notDetermined {
            guard await services.requestMicrophone() else { phase = .unavailable(.microphoneDenied); return }
        }
        if services.speechPermission == .notDetermined {
            switch await services.requestSpeech() {
            case .granted: break
            case .restricted: phase = .unavailable(.speechRestricted); return
            default: phase = .unavailable(.speechDenied); return
            }
        }
        await checkAndListen()
    }

    /// Only from the user's tap on the download button.
    func downloadLanguage() async {
        guard phase == .needsDownload, !isDownloading else { return }
        phase = .downloading
        isDownloading = true
        let current = generation
        do {
            try await services.downloadLanguage(for: locale)
        } catch {
            isDownloading = false
            if current == generation, phase == .downloading { phase = .unavailable(.downloadFailed) }
            return
        }
        isDownloading = false
        // Cancelled or closed meanwhile: the files stay installed, but nothing starts listening.
        guard current == generation, phase == .downloading else { return }
        await checkAndListen()
    }

    private func checkAndListen() async {
        phase = .checking
        let availability = await services.availability(for: locale)
        guard phase == .checking else { return } // cancelled meanwhile
        switch availability {
        case .ready(let kind): await listen(kind)
        case .needsLanguageDownload: phase = .needsDownload
        case .downloading: phase = .downloading
        case .unsupportedLanguage(let id): phase = .unavailable(.unsupportedLanguage(id))
        case .onDeviceUnavailable: phase = .unavailable(.onDeviceUnavailable)
        case .temporarilyUnavailable: phase = .unavailable(.temporarilyUnavailable)
        }
    }

    private func listen(_ kind: VoiceRecognizerKind) async {
        generation += 1
        let current = generation
        transcript = ""
        levels = []
        stoppedAt = nil
        recognizerKind = kind
        let recognizer = services.makeRecognizer(kind)
        self.recognizer = recognizer
        do {
            try await recognizer.start(locale: locale) { [weak self] event in self?.receive(event, generation: current) }
        } catch {
            recognizer.cancel()
            self.recognizer = nil
            guard current == generation else { return }
            phase = .unavailable(error as? VoiceCaptureError == .microphoneUnavailable ? .microphoneUnavailable : .failed)
            return
        }
        guard current == generation, phase == .checking else {
            recognizer.cancel()
            return
        }
        startedAt = clock()
        phase = .listening
        let limit = self.limit
        timers.append(Task { [weak self] in
            try? await Task.sleep(for: .seconds(limit))
            guard !Task.isCancelled else { return }
            self?.stop(.timeLimit, generation: current)
        })
    }

    // MARK: Events

    private func receive(_ event: VoiceEngineEvent, generation current: Int) {
        guard current == generation else { return }
        switch event {
        case .partial(let text):
            if isRecording { transcript = Self.capped(text) }
        case .final(let text):
            guard isRecording else { return }
            transcript = Self.capped(text.isEmpty ? transcript : text)
            switch phase {
            case .finishing(let reason): complete(reason)
            default:
                // The recognizer ended by itself (for example after a long silence): the microphone stops too.
                stoppedAt = clock()
                recognizer?.cancel()
                complete(.user)
            }
        case .level(let value):
            guard phase == .listening else { return }
            levels.append(min(1, max(0, value)))
            if levels.count > Self.maximumLevels { levels.removeFirst(levels.count - Self.maximumLevels) }
        case .interrupted: stop(.interrupted, generation: current)
        case .inputLost: stop(.inputLost, generation: current)
        case .failed:
            // Nothing more will come: stop at once and keep any text so far for review.
            switch phase {
            case .listening:
                stoppedAt = clock()
                recognizer?.cancel()
                complete(.failed)
            case .finishing(let reason):
                recognizer?.cancel()
                complete(reason)
            default: break
            }
        }
    }

    private static func capped(_ text: String) -> String { String(text.prefix(VoiceText.maximumCharacters)) }

    // MARK: Stop

    /// Stop, keeping the text for review: the microphone stops now, the final text follows.
    func stop(_ reason: VoiceStopReason = .user) { stop(reason, generation: generation) }

    private func stop(_ reason: VoiceStopReason, generation current: Int) {
        guard current == generation, phase == .listening else { return }
        stoppedAt = clock()
        phase = .finishing(reason)
        recognizer?.finish()
        let timeout = Self.finishTimeout
        timers.append(Task { [weak self] in
            try? await Task.sleep(for: .seconds(timeout))
            guard !Task.isCancelled, let self, current == self.generation, case .finishing(let r) = self.phase else { return }
            self.complete(r)
        })
    }

    private func complete(_ reason: VoiceStopReason) {
        recognizer = nil
        cancelTimers()
        levels = []
        phase = .stopped(reason)
    }

    /// Cancel, the app locking, or the screen closing: the microphone stops and the text is forgotten.
    func cancel() {
        generation += 1
        recognizer?.cancel()
        recognizer = nil
        cancelTimers()
        transcript = ""
        levels = []
        startedAt = nil
        stoppedAt = nil
        phase = .idle
    }

    /// The app left the foreground: recording stops at once. The text so far stays only until the app
    /// locks or the screen closes.
    func appBecameInactive() {
        switch phase {
        case .listening: stop(.appInactive)
        case .checking, .explainPermissions: cancel()
        default: break
        }
    }

    /// The text the user edited, before review.
    func setTranscript(_ text: String) { transcript = Self.capped(text) }

    private func cancelTimers() {
        timers.forEach { $0.cancel() }
        timers = []
    }
}
