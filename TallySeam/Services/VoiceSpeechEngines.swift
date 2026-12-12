import AVFoundation
import Foundation
import Speech

// Momentum Phase 9: the system side of Tally Voice. Recognition runs on this iPhone only:
// - iOS 26 and later: SpeechAnalyzer with SpeechTranscriber, which is on-device by design. Apple's language files
//   are downloaded only after the user taps the download button.
// - Otherwise: SFSpeechRecognizer with `requiresOnDeviceRecognition`, used only where on-device recognition is
//   supported. There is never a server fallback; where neither works, the user types the sentence instead.
// Audio goes from the microphone into memory buffers for the recognizer and nowhere else: nothing is written to a
// file, kept, logged or sent. Nothing here is compiled or tested in this repository's workspace; CI compiles it.

@MainActor
final class SystemVoiceSpeechServices: VoiceSpeechServices {
    var microphonePermission: VoicePermission {
        switch AVAudioApplication.shared.recordPermission {
        case .granted: .granted
        case .denied: .denied
        case .undetermined: .notDetermined
        @unknown default: .denied
        }
    }

    var speechPermission: VoicePermission { Self.permission(SFSpeechRecognizer.authorizationStatus()) }

    nonisolated private static func permission(_ status: SFSpeechRecognizerAuthorizationStatus) -> VoicePermission {
        switch status {
        case .authorized: .granted
        case .denied: .denied
        case .restricted: .restricted
        case .notDetermined: .notDetermined
        @unknown default: .denied
        }
    }

    func requestMicrophone() async -> Bool { await Self.askForMicrophone() }

    func requestSpeech() async -> VoicePermission { Self.permission(await Self.askForSpeech()) }

    // The system answers on its own queue, so the callbacks are built outside the main actor.
    nonisolated private static func askForMicrophone() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in continuation.resume(returning: granted) }
        }
    }

    nonisolated private static func askForSpeech() async -> SFSpeechRecognizerAuthorizationStatus {
        await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in continuation.resume(returning: status) }
        }
    }

    func availability(for locale: Locale) async -> VoiceAvailability {
        var analyzer = VoiceAnalyzerAssets.unsupported
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) { analyzer = await SpeechAnalyzerSupport.assets(for: locale) }
        #endif
        let legacy: VoiceLegacyRecognizer
        if let recognizer = SFSpeechRecognizer(locale: locale) {
            legacy = recognizer.supportsOnDeviceRecognition ? .onDevice(isAvailable: recognizer.isAvailable) : .serverOnly
        } else {
            legacy = .noLanguage
        }
        return VoiceAvailability.resolve(analyzer: analyzer, legacy: legacy, languageID: locale.identifier)
    }

    func downloadLanguage(for locale: Locale) async throws {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            try await SpeechAnalyzerSupport.download(for: locale)
            return
        }
        #endif
        throw VoiceCaptureError.unavailable
    }

    func makeRecognizer(_ kind: VoiceRecognizerKind) -> any VoiceRecognizing {
        switch kind {
        case .speechAnalyzer:
            #if compiler(>=6.2)
            if #available(iOS 26.0, *) { return SpeechAnalyzerEngine() }
            #endif
            return UnavailableVoiceRecognizer()
        case .onDeviceSpeechRecognizer:
            return OnDeviceSpeechRecognizerEngine()
        }
    }
}

/// Stands in where a recognizer can't exist on this iOS version; starting it always fails.
@MainActor
final class UnavailableVoiceRecognizer: VoiceRecognizing {
    func start(locale: Locale, onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void) async throws {
        throw VoiceCaptureError.unavailable
    }
    func finish() {}
    func cancel() {}
}

// MARK: - Microphone

/// The microphone for one recording: the audio session, the input tap and the observers that stop the
/// recording when a call, Siri or another app takes the audio, or when the microphone goes away.
@MainActor
final class VoiceMicrophone {
    private var engine: AVAudioEngine?
    private var observers: [any NSObjectProtocol] = []
    private var sessionActive = false

    /// `onBuffer` runs on the audio thread for every buffer; the buffers are never stored.
    func start(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
               onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void) throws {
        stop()
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.record, mode: .measurement, options: [])
            try session.setActive(true, options: .notifyOthersOnDeactivation)
        } catch {
            throw VoiceCaptureError.microphoneUnavailable
        }
        sessionActive = true
        guard session.isInputAvailable else {
            stop()
            throw VoiceCaptureError.microphoneUnavailable
        }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.sampleRate > 0, format.channelCount > 0 else {
            stop()
            throw VoiceCaptureError.microphoneUnavailable
        }
        input.installTap(onBus: 0, bufferSize: 4096, format: format, block: Self.tap(onBuffer: onBuffer, onEvent: onEvent))
        self.engine = engine
        engine.prepare()
        do {
            try engine.start()
        } catch {
            stop()
            throw VoiceCaptureError.microphoneUnavailable
        }
        observe(engine: engine, onEvent: onEvent)
    }

    /// Stops at once: the tap is removed, the engine stops and other apps' audio may resume.
    func stop() {
        let center = NotificationCenter.default
        for observer in observers { center.removeObserver(observer) }
        observers = []
        if let engine {
            engine.inputNode.removeTap(onBus: 0)
            engine.stop()
            self.engine = nil
        }
        if sessionActive {
            sessionActive = false
            try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func observe(engine: AVAudioEngine, onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void) {
        let center = NotificationCenter.default
        let session = AVAudioSession.sharedInstance()
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: session, queue: .main,
                               using: Self.interruptionHandler(onEvent)),
            center.addObserver(forName: AVAudioSession.routeChangeNotification, object: session, queue: .main,
                               using: Self.routeChangeHandler(onEvent)),
            center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main,
                               using: Self.inputLostHandler(onEvent)),
            // The system stops the engine itself when its configuration changes (for example a new input).
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main,
                               using: Self.inputLostHandler(onEvent)),
        ]
    }

    // The tap and the observers are built outside the main actor: the tap runs on the audio thread.

    nonisolated private static func tap(onBuffer: @escaping @Sendable (AVAudioPCMBuffer) -> Void,
                                        onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void) -> AVAudioNodeTapBlock {
        { buffer, _ in
            onBuffer(buffer)
            var level: Float = 0
            if let channels = buffer.floatChannelData, buffer.frameLength > 0 {
                level = VoiceLevelMeter.level(of: UnsafeBufferPointer(start: channels[0], count: Int(buffer.frameLength)))
            }
            let sample = level
            Task { @MainActor in onEvent(.level(sample)) }
        }
    }

    nonisolated private static func interruptionHandler(_ onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void)
        -> @Sendable (Notification) -> Void {
        { notification in
            let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            guard let raw, AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor in onEvent(.interrupted) }
        }
    }

    nonisolated private static func routeChangeHandler(_ onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void)
        -> @Sendable (Notification) -> Void {
        { notification in
            let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            guard let raw, AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            Task { @MainActor in onEvent(.inputLost) }
        }
    }

    nonisolated private static func inputLostHandler(_ onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void)
        -> @Sendable (Notification) -> Void {
        { _ in Task { @MainActor in onEvent(.inputLost) } }
    }
}

// MARK: - Older on-device recognizer

/// SFSpeechRecognizer, on-device only. If the language can't be recognized on this iPhone, it refuses to start
/// rather than using Apple's server recognition.
@MainActor
final class OnDeviceSpeechRecognizerEngine: VoiceRecognizing {
    private let microphone = VoiceMicrophone()
    private var recognizer: SFSpeechRecognizer?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var onEvent: (@MainActor @Sendable (VoiceEngineEvent) -> Void)?
    private var latest = ""
    private var ended = false

    func start(locale: Locale, onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition else {
            throw VoiceCaptureError.onDeviceUnavailable
        }
        guard recognizer.isAvailable else { throw VoiceCaptureError.unavailable }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        // Belt and braces: never run a request that could go to a server.
        guard request.requiresOnDeviceRecognition else { throw VoiceCaptureError.onDeviceUnavailable }
        self.recognizer = recognizer
        self.request = request
        self.onEvent = onEvent
        latest = ""
        ended = false
        task = recognizer.recognitionTask(with: request, resultHandler: Self.resultHandler { [weak self] text, isFinal, failed in
            self?.receive(text: text, isFinal: isFinal, failed: failed)
        })
        do {
            try microphone.start(onBuffer: Self.feed(request), onEvent: onEvent)
        } catch {
            cancel()
            throw error
        }
    }

    func finish() {
        guard !ended else { return }
        ended = true
        microphone.stop()
        request?.endAudio()
    }

    func cancel() {
        ended = true
        onEvent = nil
        microphone.stop()
        task?.cancel()
        release()
        latest = ""
    }

    private func receive(text: String?, isFinal: Bool, failed: Bool) {
        guard let onEvent else { return }
        if let text { latest = text }
        if isFinal || (failed && ended) {
            self.onEvent = nil
            microphone.stop()
            release()
            onEvent(.final(latest))
        } else if failed {
            self.onEvent = nil
            microphone.stop()
            release()
            onEvent(.failed)
        } else if let text {
            onEvent(.partial(text))
        }
    }

    private func release() {
        task = nil
        request = nil
        recognizer = nil
    }

    nonisolated private static func feed(_ request: SFSpeechAudioBufferRecognitionRequest) -> @Sendable (AVAudioPCMBuffer) -> Void {
        let box = VoiceUncheckedBox(request)
        return { buffer in box.value.append(buffer) }
    }

    /// Results arrive on the recognizer's queue; only the text and two flags cross to the main actor.
    nonisolated private static func resultHandler(_ sink: @escaping @MainActor @Sendable (String?, Bool, Bool) -> Void)
        -> @Sendable (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        { result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let failed = error != nil && !isFinal
            Task { @MainActor in sink(text, isFinal, failed) }
        }
    }
}

/// Carries a non-Sendable system object that is safe to use from the audio thread (the recognition request's
/// `append` is designed to be called from an audio tap).
final class VoiceUncheckedBox<Value>: @unchecked Sendable {
    let value: Value
    init(_ value: Value) { self.value = value }
}

// MARK: - iOS 26 SpeechAnalyzer

/// Converts microphone buffers to the format SpeechAnalyzer asks for. Used only from the audio tap, one buffer
/// at a time.
final class VoiceBufferConverter: @unchecked Sendable {
    private let format: AVAudioFormat
    private var converter: AVAudioConverter?

    init(to format: AVAudioFormat) { self.format = format }

    func convert(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        if buffer.format == format { return buffer }
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: format)
            // Skips priming so the converted audio keeps its timing.
            converter?.primeMethod = .none
        }
        guard let converter, buffer.format.sampleRate > 0 else { return nil }
        let ratio = format.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up))
        guard capacity > 0, let output = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: capacity) else { return nil }
        var supplied = false
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { _, inputStatus in
            defer { supplied = true }
            inputStatus.pointee = supplied ? .noDataNow : .haveData
            return supplied ? nil : buffer
        }
        guard status != .error, error == nil, output.frameLength > 0 else { return nil }
        return output
    }
}

#if compiler(>=6.2)
@available(iOS 26.0, *)
enum SpeechAnalyzerSupport {
    static func transcriber(for locale: Locale) -> SpeechTranscriber {
        SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [.volatileResults], attributeOptions: [])
    }

    static func supportedLocale(for locale: Locale) async -> Locale? {
        guard SpeechTranscriber.isAvailable else { return nil }
        return await SpeechTranscriber.supportedLocale(equivalentTo: locale)
    }

    static func assets(for locale: Locale) async -> VoiceAnalyzerAssets {
        guard let supported = await supportedLocale(for: locale) else { return .unsupported }
        switch await AssetInventory.status(forModules: [transcriber(for: supported)]) {
        case .installed: return .installed
        case .downloading: return .downloading
        case .supported: return .downloadable
        default: return .unsupported
        }
    }

    /// Apple's on-device language files. Called only from the user's tap on the download button.
    static func download(for locale: Locale) async throws {
        guard let supported = await supportedLocale(for: locale) else { throw VoiceCaptureError.unavailable }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber(for: supported)]) {
            try await request.downloadAndInstall()
        }
    }
}

@available(iOS 26.0, *)
@MainActor
final class SpeechAnalyzerEngine: VoiceRecognizing {
    private let microphone = VoiceMicrophone()
    private var analyzer: SpeechAnalyzer?
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var resultsTask: Task<Void, Never>?
    private var onEvent: (@MainActor @Sendable (VoiceEngineEvent) -> Void)?
    private var finalized = ""
    private var volatile = ""
    private var ended = false

    func start(locale: Locale, onEvent: @escaping @MainActor @Sendable (VoiceEngineEvent) -> Void) async throws {
        guard let supported = await SpeechAnalyzerSupport.supportedLocale(for: locale) else { throw VoiceCaptureError.unavailable }
        let transcriber = SpeechAnalyzerSupport.transcriber(for: supported)
        // Recognizes only with installed files; it never downloads by itself.
        guard await AssetInventory.status(forModules: [transcriber]) == .installed else { throw VoiceCaptureError.unavailable }
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw VoiceCaptureError.audioFormat
        }
        guard !ended else { throw CancellationError() }
        self.onEvent = onEvent
        let analyzer = SpeechAnalyzer(modules: [transcriber])
        self.analyzer = analyzer
        let (stream, continuation) = AsyncStream.makeStream(of: AnalyzerInput.self)
        input = continuation
        resultsTask = Task { [weak self] in
            do {
                for try await result in transcriber.results {
                    self?.receive(String(result.text.characters), isFinal: result.isFinal)
                }
                self?.resultsEnded(failed: false)
            } catch {
                self?.resultsEnded(failed: true)
            }
        }
        do {
            try await analyzer.start(inputSequence: stream)
            guard !ended else { throw CancellationError() }
            try microphone.start(onBuffer: Self.feed(continuation, converter: VoiceBufferConverter(to: format)), onEvent: onEvent)
        } catch {
            cancel()
            throw error
        }
    }

    func finish() {
        guard !ended else { return }
        ended = true
        microphone.stop()
        input?.finish()
        input = nil
        guard let analyzer else {
            resultsEnded(failed: false)
            return
        }
        // The results end once the last audio is finalized; the final text follows from `resultsEnded`.
        Task { try? await analyzer.finalizeAndFinishThroughEndOfInput() }
    }

    func cancel() {
        ended = true
        onEvent = nil
        microphone.stop()
        input?.finish()
        input = nil
        resultsTask?.cancel()
        resultsTask = nil
        if let analyzer { Task { try? await analyzer.cancelAndFinishNow() } }
        analyzer = nil
        finalized = ""
        volatile = ""
    }

    private var text: String { (finalized + volatile).trimmingCharacters(in: .whitespacesAndNewlines) }

    private func receive(_ piece: String, isFinal: Bool) {
        if isFinal {
            finalized += piece
            volatile = ""
        } else {
            volatile = piece
        }
        onEvent?(.partial(text))
    }

    private func resultsEnded(failed: Bool) {
        guard let onEvent else { return }
        self.onEvent = nil
        microphone.stop()
        analyzer = nil
        onEvent(failed && text.isEmpty ? .failed : .final(text))
    }

    nonisolated private static func feed(_ continuation: AsyncStream<AnalyzerInput>.Continuation,
                                         converter: VoiceBufferConverter) -> @Sendable (AVAudioPCMBuffer) -> Void {
        { buffer in
            guard let converted = converter.convert(buffer) else { return }
            continuation.yield(AnalyzerInput(buffer: converted))
        }
    }
}
#endif
