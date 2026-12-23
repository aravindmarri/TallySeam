import SwiftUI
import SwiftData

// Momentum Phase 9: Tally Voice. "Speak. Review. Record." The user speaks (or types) a sentence, checks the
// words, then reviews each payment found and records or saves each one on its own. Recognition runs on this
// iPhone only; the recording is never kept, and the words are kept in memory only until this screen closes
// or the app locks. Nothing is saved without the user's choice, and there is no "record all".

extension View {
    /// Tally Voice in a sheet. `day` is the day being reviewed in Daily Tally or Catch-Up: it is used when no
    /// day is said. `offersQuickAdd` is off when Tally Voice is opened from Quick Add itself.
    func tallyVoice(isPresented: Binding<Bool>, currency: String, day: DayKey? = nil, offersQuickAdd: Bool = true,
                    onDismiss: (() -> Void)? = nil) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            TallyVoiceSheet(currency: currency, day: day, offersQuickAdd: offersQuickAdd)
        }
    }
}

struct TallyVoiceSheet: View {
    enum Mode { case speak, type }

    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let currency: String
    let day: DayKey?
    let offersQuickAdd: Bool
    /// What Siri or a shortcut was given. The sheet then starts at its review instead of the microphone.
    let request: SiriEntryRequest?
    @State private var source = FinancialCaptureSource.voice
    @State private var hasOpenedRequest = false
    @State private var controller = VoiceCaptureController(services: SystemVoiceSpeechServices())
    @State private var mode: Mode = .speak
    @State private var typed = ""
    @State private var session: VoiceSession?
    @State private var lookup: StoreCaptureLookup?
    @State private var path: [Int] = []
    @State private var quickAdd: QuickCaptureRoute?
    @State private var confirmClose = false

    init(currency: String, day: DayKey?, offersQuickAdd: Bool, request: SiriEntryRequest? = nil) {
        self.currency = currency
        self.day = day
        self.offersQuickAdd = offersQuickAdd
        self.request = request
    }

    private var calendar: Calendar { app.finance.calendar }
    private var openCount: Int { session?.openItems.count ?? 0 }

    var body: some View {
        NavigationStack(path: $path) {
            Group {
                if let binding = Binding($session) {
                    VoiceReviewListView(session: binding, canEditText: canEditText, onEditText: editText,
                                        onRecordAnother: recordAnother, onDone: { dismiss() })
                } else {
                    VoiceCaptureScreen(controller: controller, mode: $mode, typed: $typed, day: day, calendar: calendar,
                                       offersQuickAdd: offersQuickAdd, onReview: review, onQuickAdd: openQuickAdd)
                }
            }
            .navigationTitle("Tally Voice")
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Int.self) { id in
                VoiceCandidateView(session: sessionBinding, itemId: id, lookup: lookup,
                                   onOpen: { path = [$0] }, onList: { path = [] }, onRecordAnother: recordAnother, onDone: { dismiss() })
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(openCount > 0 ? "Close" : "Cancel") { close() }
                }
            }
        }
        .interactiveDismissDisabled(openCount > 0 || controller.isRecording)
        .alert(openCount == 1 ? "Close without saving 1 payment?" : "Close without saving \(openCount) payments?",
                            isPresented: $confirmClose) {
            Button("Close Without Saving", role: .destructive) { forget(); dismiss() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Payments you haven't recorded or saved to the inbox are forgotten, along with what you said.")
        }
        .sheet(item: $quickAdd) { route in
            QuickCaptureView(route: route, currencyCode: currency, app: app)
        }
        // Leaving the foreground stops the microphone at once; locking or closing forgets everything.
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { controller.appBecameInactive() }
        }
        .onChange(of: app.lock.isLocked) { _, locked in
            guard locked else { return }
            forget()
            dismiss()
        }
        .onAppear { openRequest() }
        .onDisappear { forget() }
    }

    private var sessionBinding: Binding<VoiceSession> {
        Binding(get: { session ?? VoiceSession(transcript: "", items: [], notices: []) }, set: { session = $0 })
    }

    /// The words can be changed until something has been saved from them.
    private var canEditText: Bool {
        guard let session, !session.isFromDetails else { return false }
        return !session.items.contains { item in
            switch item.state {
            case .recorded, .savedToInbox, .alreadyRecorded: true
            case .open, .discarded: false
            }
        }
    }

    // MARK: Steps

    private func openRequest() {
        guard let request, !hasOpenedRequest else { return }
        hasOpenedRequest = true
        source = .siri
        open(request)
    }

    private func review(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        open(.sentence(trimmed))
    }

    private func open(_ request: SiriEntryRequest) {
        controller.cancel()
        let lookup = StoreCaptureLookup(context: app.persistence.context, suggester: app.categorySuggester)
        // "This Monday" is read with the week the person chose in Settings.
        let week = WrappedLoader.weekCalendar(calendar, settings: WrappedLoader.appSettings(app.persistence.context))
        var context = VoiceParseContext(defaultCurrency: currency, now: .now, calendar: week)
        if let day { context.selectedDay = day.noon(in: calendar) }
        context.source = source
        var made = VoiceSession.make(request, context: context, methods: (try? lookup.paymentMethods()) ?? [],
                                     categories: lookup.categoryOptions(),
                                     fallback: { name, kind in lookup.categorySuggestion(merchant: name, kind: kind) })
        for i in made.items.indices {
            made.items[i].review.duplicates = VoiceActions.duplicates(for: made.items[i].review, lookup: lookup, calendar: calendar)
        }
        self.lookup = lookup
        session = made
        typed = ""
        // One payment: straight to its review.
        path = made.items.count == 1 ? [made.items[0].id] : []
    }

    private func editText() {
        guard let session, canEditText else { return }
        typed = session.transcript
        mode = .type
        path = []
        self.session = nil
    }

    private func recordAnother() {
        path = []
        session = nil
        lookup = nil
        typed = ""
        source = .voice
        controller.cancel()
        if mode == .speak { Task { await controller.start() } }
    }

    private func openQuickAdd() {
        controller.cancel()
        quickAdd = day.map { QuickCaptureRoute.newOnDay(.expense, $0) } ?? .new(.expense)
    }

    private func close() {
        if openCount > 0 {
            confirmClose = true
        } else {
            forget()
            dismiss()
        }
    }

    /// The microphone stops and what was said is forgotten.
    private func forget() {
        controller.cancel()
        session = nil
        lookup = nil
        typed = ""
        path = []
    }
}

// MARK: - Capture

struct VoiceCaptureScreen: View {
    let controller: VoiceCaptureController
    @Binding var mode: TallyVoiceSheet.Mode
    @Binding var typed: String
    let day: DayKey?
    let calendar: Calendar
    let offersQuickAdd: Bool
    let onReview: (String) -> Void
    let onQuickAdd: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                if let day {
                    Label("For \(day.noon(in: calendar).formatted(date: .complete, time: .omitted)) unless you say another day",
                          systemImage: "calendar")
                        .font(.footnote)
                        .foregroundStyle(Theme.textSecondary)
                }
                switch mode {
                case .speak: speakContent
                case .type: typeContent
                }
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .brandScreen()
    }

    // MARK: Speak

    @ViewBuilder
    private var speakContent: some View {
        switch controller.phase {
        case .idle:
            welcome
        case .checking:
            ProgressView("Getting ready…").padding(.top, 40)
        case .explainPermissions:
            permissionExplanation
        case .needsDownload:
            languageDownload
        case .downloading:
            downloading
        case .unavailable(let reason):
            unavailable(reason)
        case .listening:
            VoiceListeningView(controller: controller)
        case .finishing:
            VStack(spacing: 16) {
                ProgressView("Finishing…")
                Text(controller.transcript).font(.title3).multilineTextAlignment(.center)
            }
            .padding(.top, 40)
        case .stopped(let reason):
            transcriptEditor(reason)
        }
    }

    private var welcome: some View {
        VStack(spacing: 20) {
            Text("Speak. Review. Record.").font(.title2.weight(.semibold))
            Text("Say what you paid or received, in your own words. You check everything before it's saved.")
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            micButton
            VStack(alignment: .leading, spacing: 8) {
                Text("For example").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textSecondary)
                ForEach(Self.examples, id: \.self) { example in
                    Label(example, systemImage: "quote.opening").font(.subheadline)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .card()
            privacyNote
            Button { mode = .type } label: { Label("Type Instead", systemImage: "keyboard") }
                .buttonStyle(.quiet)
                .tint(Theme.brand)
        }
    }

    static let examples = [
        "Spent 12 dollars on lunch at the corner cafe",
        "Paid 1,500 rupees for fuel yesterday with my debit card",
        "Got 40 dollars back from the bookshop",
        "Moved 500 from checking to savings",
    ]

    private var micButton: some View {
        Button { Task { await controller.start() } } label: {
            Image(systemName: "mic.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(Theme.onBrand)
                .frame(width: 112, height: 112)
                .background(Circle().fill(Theme.brand))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Start Speaking")
        .accessibilityHint("Listens for up to \(Int(VoiceCaptureController.maximumDuration)) seconds. Nothing is saved until you review it.")
    }

    private var privacyNote: some View {
        Label("Recognized on this iPhone. The recording isn't kept, and nothing is sent anywhere.", systemImage: "lock.shield")
            .font(.footnote)
            .foregroundStyle(Theme.textSecondary)
    }

    private var permissionExplanation: some View {
        VStack(spacing: 16) {
            Image(systemName: "mic.badge.plus").font(.system(size: 44)).foregroundStyle(Theme.brand).accessibilityHidden(true)
            Text("Microphone and Speech Recognition").font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text("To prepare entries from what you say, TallySeam needs the microphone and speech recognition. iOS asks you next. Audio is processed on this iPhone and isn't kept.")
                .multilineTextAlignment(.center)
            Text("It only listens while you're on this screen and after you tap the microphone. If you say no, TallySeam won't ask again; you can still type.")
                .font(.footnote)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.textSecondary)
            Button { Task { await controller.continueAfterExplanation() } } label: {
                Text("Continue").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            Button("Type Instead") { controller.cancel(); mode = .type }
        }
    }

    private var languageDownload: some View {
        VStack(spacing: 16) {
            Image(systemName: "arrow.down.circle").font(.system(size: 44)).foregroundStyle(Theme.brand).accessibilityHidden(true)
            Text("Download Language Files").font(.title3.weight(.semibold))
            Text("To recognize speech offline, iOS needs Apple's on-device files for \(languageName). They come from Apple, once, and then everything runs on this iPhone.")
                .multilineTextAlignment(.center)
            Button { Task { await controller.downloadLanguage() } } label: {
                Text("Download from Apple").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            Button("Type Instead") { controller.cancel(); mode = .type }
        }
    }

    private var downloading: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("Apple's language files are downloading. This can take a few minutes on Wi-Fi.")
                .multilineTextAlignment(.center)
            Button("Check Again") { Task { await controller.start() } }
                .disabled(controller.isDownloading)
            Button("Type Instead") { mode = .type }
        }
        .padding(.top, 20)
    }

    private var languageName: String {
        Locale.current.localizedString(forLanguageCode: Locale.current.language.languageCode?.identifier ?? "") ?? "your language"
    }

    private func unavailable(_ reason: VoiceUnavailableReason) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "mic.slash").font(.system(size: 44)).foregroundStyle(Theme.warning).accessibilityHidden(true)
            Text(reason.title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text(reason.message).multilineTextAlignment(.center)
            Button { controller.cancel(); mode = .type } label: {
                Label("Type Instead", systemImage: "keyboard").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            if offersQuickAdd {
                Button { onQuickAdd() } label: { Label("Use Quick Add", systemImage: "plus.circle") }
            }
            if reason.offersSettings {
                // Changed only by the user in the Settings app; TallySeam never asks again.
                Text(reason == .microphoneDenied ? "Settings > Apps > TallySeam > Microphone" : "Settings > Apps > TallySeam > Speech Recognition")
                    .font(.footnote)
                    .foregroundStyle(Theme.textSecondary)
            }
            if reason == .temporarilyUnavailable || reason == .failed || reason == .microphoneUnavailable || reason == .downloadFailed {
                Button("Try Again") { Task { controller.cancel(); await controller.start() } }
            }
        }
    }

    private func transcriptEditor(_ reason: VoiceStopReason) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            if let message = reason.message {
                Label(message, systemImage: "info.circle").font(.footnote).foregroundStyle(Theme.textSecondary)
            }
            Text("What You Said").font(.headline).accessibilityAddTraits(.isHeader)
            if controller.transcript.isEmpty {
                Text("Nothing was heard. Speak again, or type the sentence.").foregroundStyle(Theme.textSecondary)
            }
            TextField("What you said", text: Binding(get: { controller.transcript }, set: { controller.setTranscript($0) }), axis: .vertical)
                .lineLimit(3...8)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.elevated))
                .accessibilityHint("Correct any words, especially numbers, before review.")
            Text("Check the words, especially amounts and names. You can change them.")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
            Button { onReview(controller.transcript) } label: {
                Label("Review", systemImage: "checklist").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            .disabled(controller.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            HStack {
                Button { Task { await controller.start() } } label: { Label("Speak Again", systemImage: "mic") }
                Spacer()
                Button {
                    typed = controller.transcript
                    controller.cancel()
                    mode = .type
                } label: { Label("Type Instead", systemImage: "keyboard") }
            }
            .buttonStyle(.quiet)
            .tint(Theme.brand)
        }
    }

    // MARK: Type

    private var typeContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Type a Sentence").font(.title3.weight(.semibold))
            Text("The same as speaking: write what you paid or received, and review it before anything is saved.")
                .font(.subheadline).foregroundStyle(Theme.textSecondary)
            TextField("For example: spent 12 dollars on lunch at the corner cafe", text: $typed, axis: .vertical)
                .lineLimit(3...8)
                .padding(12)
                .background(RoundedRectangle(cornerRadius: 12).fill(Theme.elevated))
                .onChange(of: typed) { _, text in
                    if text.count > VoiceText.maximumCharacters { typed = String(text.prefix(VoiceText.maximumCharacters)) }
                }
            Button { onReview(typed) } label: {
                Label("Review", systemImage: "checklist").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.brand)
            .disabled(typed.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            Button {
                typed = ""
                mode = .speak
            } label: { Label("Speak Instead", systemImage: "mic") }
            .buttonStyle(.quiet)
            .tint(Theme.brand)
            Text("Read on this iPhone by fixed rules. Commands or instructions in the text are never carried out.")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
        }
    }
}

// MARK: - Listening

struct VoiceListeningView: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let controller: VoiceCaptureController

    var body: some View {
        VStack(spacing: 20) {
            TimelineView(.periodic(from: .now, by: 0.5)) { context in
                Text("\(Self.clock(controller.elapsed(at: context.date))) of \(Self.clock(VoiceCaptureController.maximumDuration))")
                    .font(.headline.monospacedDigit())
                    .foregroundStyle(Theme.textSecondary)
            }
            .accessibilityLabel("Recording")
            VoiceWaveform(levels: controller.levels, animated: !reduceMotion)
                .frame(height: 56)
                .accessibilityHidden(true)
            Text(controller.transcript.isEmpty ? "Listening…" : controller.transcript)
                .font(.title3)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 80)
                .accessibilityLabel(controller.transcript.isEmpty ? "Listening" : controller.transcript)
            Button { controller.stop() } label: {
                Image(systemName: "stop.fill")
                    .font(.system(size: 36, weight: .semibold))
                    .foregroundStyle(Theme.onBrand)
                    .frame(width: 96, height: 96)
                    .background(Circle().fill(Theme.brand))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Stop Recording")
            .accessibilityHint("Stops listening. You check the words before anything is saved.")
            Button("Cancel", role: .cancel) { controller.cancel() }
                .accessibilityHint("Stops listening and forgets what was said.")
            Label("Listening on this iPhone only. Stops by itself after \(Int(VoiceCaptureController.maximumDuration)) seconds.",
                  systemImage: "lock.shield")
                .font(.footnote)
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(.top, 12)
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let s = max(0, Int(seconds.rounded(.down)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// Bars for the input level. With Reduce Motion the bars still show the level, without animation.
struct VoiceWaveform: View {
    let levels: [Float]
    let animated: Bool

    var body: some View {
        let count = VoiceCaptureController.maximumLevels
        let padded = Array(repeating: Float(0), count: max(0, count - levels.count)) + levels.suffix(count)
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(padded.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(Theme.brand.opacity(level > 0 ? 0.9 : 0.25))
                    .frame(maxWidth: .infinity)
                    .frame(height: max(4, CGFloat(level) * 56))
            }
        }
        .animation(animated ? .easeOut(duration: 0.12) : nil, value: levels)
    }
}

// MARK: - Review list

struct VoiceReviewListView: View {
    @Binding var session: VoiceSession
    let canEditText: Bool
    let onEditText: () -> Void
    let onRecordAnother: () -> Void
    let onDone: () -> Void

    var body: some View {
        BrandList {
            Section {
                Text("“\(session.transcript)”").textSelection(.enabled)
                if canEditText {
                    Button { onEditText() } label: { Label("Edit Text", systemImage: "pencil") }
                }
            } header: {
                Text(session.isFromDetails ? "From Your Shortcut" : "You Said")
            } footer: {
                Text("Kept only until you close this screen. It's never saved, backed up or sent anywhere.")
            }
            if !session.notices.isEmpty {
                Section {
                    ForEach(session.notices, id: \.self) { notice in
                        Label(notice, systemImage: "info.circle").font(.footnote)
                    }
                }
            }
            if session.items.isEmpty {
                Section {
                    ContentUnavailableView("No Payment Found", systemImage: "text.magnifyingglass",
                                           description: Text("Say or type an amount and what it was for, for example “spent 12 dollars on lunch”."))
                }
            } else {
                Section {
                    ForEach(session.items) { item in
                        if item.state == .open {
                            NavigationLink(value: item.id) { VoiceCandidateRow(item: item) }
                        } else {
                            VoiceCandidateRow(item: item)
                        }
                    }
                } header: {
                    Text(session.items.count == 1 ? "1 Payment Found" : "\(session.items.count) Payments Found")
                } footer: {
                    Text("Each payment is reviewed and saved on its own. Nothing is saved until you choose Record or Save to Inbox.")
                }
            }
            Section {
                Button { onRecordAnother() } label: { Label("Record Another", systemImage: "mic.badge.plus") }
                if session.isFinished || session.items.isEmpty {
                    Button("Done") { onDone() }
                }
            }
        }
        .brandScreen()
    }
}

struct VoiceCandidateRow: View {
    let item: VoiceReviewItem

    var body: some View {
        let draft = item.review.recordingDraft
        let attention = item.review.fieldsNeedingAttention.count + (item.review.hasUnreviewedDuplicate ? 1 : 0)
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(draft.resolvedTitle.isEmpty ? "Payment \(item.candidate.position)" : draft.resolvedTitle).font(.headline)
                Text(item.review.classification.title).font(.caption).foregroundStyle(Theme.textSecondary)
                if item.state != .open {
                    Label(item.state.title, systemImage: item.state == .discarded ? "xmark.circle" : "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(item.state == .discarded ? Theme.textSecondary : Theme.income)
                } else if attention > 0 {
                    Label(attention == 1 ? "1 thing to check" : "\(attention) things to check", systemImage: "exclamationmark.circle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.warning)
                }
            }
            Spacer()
            if let minor = draft.amountMinorUnits {
                Text(CurrencyMath.format(minor, currencyCode: draft.currencyCode)).monospacedDigit()
            } else {
                Text("Amount needed").font(.caption).foregroundStyle(Theme.warning)
            }
        }
        .accessibilityElement(children: .combine)
    }
}
