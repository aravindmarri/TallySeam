import SwiftUI
import SwiftData

// Momentum Phase 10: Settings > Tally Tap. Off unless the user turns it on. Everything here is a device preference:
// not backed up, removed by Delete All, and none of it is an amount, a merchant or a card number.

struct TallyTapSettingsView: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var appSettings: [AppSettings]
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    let showsDoneButton: Bool
    @State private var enabled: Bool
    @State private var defaultCurrency: String?
    @State private var mappings: [PaymentCardMapping]
    @State private var addingMapping = false

    init(showsDoneButton: Bool = false) {
        self.showsDoneButton = showsDoneButton
        let settings = TallyTapSettings()
        _enabled = State(initialValue: settings.isEnabled)
        _defaultCurrency = State(initialValue: settings.defaultCurrency)
        _mappings = State(initialValue: settings.cardMappings)
    }

    private var appCurrency: String { appSettings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode }

    var body: some View {
        BrandForm {
            Section {
                TallyTapHeader()
            }
            Section {
                Toggle("Capture Payments from Shortcuts", isOn: $enabled)
            } footer: {
                Text(enabled
                     ? "Your automation can prepare unconfirmed drafts. Nothing is recorded until you confirm each one in TallySeam."
                     : "Off: the action answers \u{201C}\(PaymentCaptureResponse.disabled.message)\u{201D} and captures nothing. Drafts already captured stay in the Financial Inbox.")
            }
            Section("Set Up") {
                NavigationLink { TallyTapSetupGuideView() } label: { Label("Setup Guide", systemImage: "list.number") }
                NavigationLink { TallyTapTestCaptureView() } label: { Label("Test Capture", systemImage: "testtube.2") }
            }
            Section {
                Picker("Default Currency", selection: $defaultCurrency) {
                    Text("Same as the App (\(appCurrency))").tag(String?.none)
                    ForEach(CurrencyMath.choices(including: "KWD"), id: \.self) { code in
                        Text(code).tag(String?.some(code))
                    }
                }
            } header: {
                Text("Currency")
            } footer: {
                Text("Suggested only when your automation doesn't send a currency. You confirm the currency before anything is recorded.")
            }
            mappingsSection
            let waiting = app.paymentCaptures.waiting.count
            if waiting > 0 {
                Section {
                    Label(waiting == 1 ? "1 capture is waiting to be saved." : "\(waiting) captures are waiting to be saved.", systemImage: "clock")
                } footer: {
                    Text("Captures wait in memory until TallySeam is unlocked, then become drafts. If TallySeam closes first, they are lost: record those payments by hand.")
                }
            }
            Section("Help") {
                NavigationLink { TallyTapPrivacyView() } label: { Label("Privacy", systemImage: "lock.shield") }
                NavigationLink { TallyTapTroubleshootingView() } label: { Label("Troubleshooting", systemImage: "wrench.and.screwdriver") }
            }
        }
        .brandScreen()
        .navigationTitle("Tally Tap")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .onChange(of: enabled) { _, on in TallyTapSettings().setEnabled(on) }
        .onChange(of: defaultCurrency) { _, code in TallyTapSettings().setDefaultCurrency(code) }
        .onReceive(NotificationCenter.default.publisher(for: TallyTapSettings.didChange)) { _ in reload() }
        .sheet(isPresented: $addingMapping) { TallyTapMappingEditor() }
    }

    private var mappingsSection: some View {
        Section {
            ForEach(mappings) { m in
                VStack(alignment: .leading, spacing: 2) {
                    Text("\u{201C}\(m.label)\u{201D}").font(.subheadline.weight(.semibold))
                    Text(status(of: m)).font(.caption).foregroundStyle(isUsable(m) ? Theme.textSecondary : Theme.warning)
                }
                .accessibilityElement(children: .combine)
            }
            .onDelete { offsets in
                let settings = TallyTapSettings()
                for i in offsets { settings.forget(key: mappings[i].key) }
            }
            Button { addingMapping = true } label: { Label("Add Card Name", systemImage: "plus") }
                .disabled(mappings.count >= TallyTapSettings.maximumMappings || methods.allSatisfy { !$0.isActive })
        } header: {
            Text("Card Names")
        } footer: {
            Text("Match the card or pass name your automation sends to one of your payment methods. Only the name is kept, on this iPhone. A paused or deleted payment method is never used.")
        }
    }

    private func isUsable(_ m: PaymentCardMapping) -> Bool { methods.contains { $0.id == m.paymentMethodId && $0.isActive } }

    private func status(of m: PaymentCardMapping) -> String {
        guard let method = methods.first(where: { $0.id == m.paymentMethodId }) else { return "Payment method deleted: not used. Remove or set again." }
        return method.isActive ? method.name : "\(method.name) is paused: not used."
    }

    private func reload() {
        let settings = TallyTapSettings()
        if enabled != settings.isEnabled { enabled = settings.isEnabled }
        if defaultCurrency != settings.defaultCurrency { defaultCurrency = settings.defaultCurrency }
        mappings = settings.cardMappings
    }
}

/// The teal mark and the promise in one line.
struct TallyTapHeader: View {
    init() {}

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "wave.3.right.circle.fill")
                .font(.system(size: 40))
                .foregroundStyle(Theme.brand)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text("Tap. Capture. Review.").font(.headline)
                Text("When you pay by tapping a card in Wallet, a Shortcuts automation you set up can prepare a draft here. You check it and confirm it went through. Nothing is recorded on its own.")
                    .font(.subheadline)
                    .foregroundStyle(Theme.textSecondary)
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }
}

/// Remembers one card or pass name for a payment method.
struct TallyTapMappingEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    @State private var label = ""
    @State private var methodId: UUID?
    @State private var errorMessage: String?

    init() {}

    var body: some View {
        NavigationStack {
            BrandForm {
                Section {
                    TextField("Card or pass name", text: $label)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                } footer: {
                    Text("As your automation shows it, for example the name of the card in Wallet. Never type a card number.")
                }
                Section {
                    Picker("Payment Method", selection: $methodId) {
                        Text("Choose").tag(UUID?.none)
                        ForEach(methods.filter(\.isActive)) { m in Text(m.name).tag(UUID?.some(m.id)) }
                    }
                }
            }
            .brandScreen()
            .navigationTitle("Card Name")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .disabled(methodId == nil || label.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .alert("Can't Save", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(errorMessage ?? "") }
        }
    }

    private func save() {
        guard let methodId else { return }
        do {
            try TallyTapSettings().remember(label: label, paymentMethodId: methodId)
            dismiss()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// One line of Tally Tap help: an icon or a question, and the text.
struct TallyTapHelpLine: Hashable {
    var key: String
    var text: String
}

/// What Tally Tap does and doesn't do with information.
struct TallyTapPrivacyView: View {
    init() {}

    private let points: [TallyTapHelpLine] = [
        TallyTapHelpLine(key: "iphone", text: "Everything happens on this iPhone. Tally Tap uses no network, server, bank connection or account."),
        TallyTapHelpLine(key: "wallet.pass", text: "TallySeam doesn't read Apple Wallet or Apple Pay. It only receives what your own automation passes to the action."),
        TallyTapHelpLine(key: "creditcard.trianglebadge.exclamationmark", text: "No card numbers, security codes, passwords, one-time codes or tokens are asked for or kept. A card name that looks like it holds a number is dropped."),
        TallyTapHelpLine(key: "tray", text: "A capture becomes an unconfirmed draft once TallySeam is unlocked. Only the cleaned amount, currency, merchant, day and any matched payment method and category are kept, never what was sent in full."),
        TallyTapHelpLine(key: "text.bubble", text: "The action answers with a short sentence that never names the merchant, amount or card."),
        TallyTapHelpLine(key: "lock", text: "The action needs this iPhone unlocked, and TallySeam's own lock still applies before anything is saved or shown."),
        TallyTapHelpLine(key: "doc.text.magnifyingglass", text: "Nothing about captures is written to TallySeam's diagnostics."),
        TallyTapHelpLine(key: "exclamationmark.triangle", text: "Other actions you add to the same automation (for example a notification or a message) can show or send what your automation passes. TallySeam can't see or control those."),
        TallyTapHelpLine(key: "externaldrive", text: "Drafts are included in your backups like other unfinished entries and stay unconfirmed when restored. Tally Tap settings and card names are not backed up; Delete All removes them."),
    ]

    var body: some View {
        BrandList {
            ForEach(points, id: \.self) { point in
                Label { Text(point.text) } icon: { Image(systemName: point.key).foregroundStyle(Theme.brand) }
            }
        }
        .brandScreen()
        .navigationTitle("Tally Tap Privacy")
        .navigationBarTitleDisplayMode(.inline)
    }
}

/// When the automation doesn't do what was expected.
struct TallyTapTroubleshootingView: View {
    init() {}

    private let items: [TallyTapHelpLine] = [
        TallyTapHelpLine(key: "TallySeam didn't open after I paid",
                         text: "Check the automation in the Shortcuts app: the trigger, the cards it watches, and whether it runs immediately or asks first. Payment automations may not run for every payment, and they only run on a real iPhone."),
        TallyTapHelpLine(key: "The automation ran for a declined payment",
                         text: "That can happen: automations run when you tap, before the payment is final. Choose Declined in the review and discard the draft."),
        TallyTapHelpLine(key: "\u{201C}Tally Tap is disabled.\u{201D}", text: "Turn on Capture Payments from Shortcuts in Settings > Tally Tap."),
        TallyTapHelpLine(key: "\u{201C}Payment capture needs more information.\u{201D}",
                         text: "The action received no amount or merchant it could use, a currency TallySeam doesn't support, or a currency code that disagrees with the amount's symbol. Check which Shortcut Input fields go into the action."),
        TallyTapHelpLine(key: "\u{201C}Payment capture couldn't be saved.\u{201D}", text: "Too many captures were waiting. Open and unlock TallySeam so they are saved, then try again."),
        TallyTapHelpLine(key: "A capture never appeared",
                         text: "Captures wait in memory until TallySeam is unlocked. If TallySeam was closed before that, the capture is gone: record the payment by hand."),
        TallyTapHelpLine(key: "The amount is different from my card statement", text: "Tips, holds and currency conversion can change the final amount. Correct it in the review before you confirm."),
        TallyTapHelpLine(key: "The same payment appears twice",
                         text: "An automation can run more than once. The review shows the other entry as a possible match: discard the extra draft. Two real payments with the same amount are fine."),
        TallyTapHelpLine(key: "The wrong payment method is suggested", text: "Change it in the review, or fix the card name under Settings > Tally Tap > Card Names."),
        TallyTapHelpLine(key: "The inbox is full", text: "The Financial Inbox keeps up to \(InboxDraftRecord.maximumDrafts) unfinished entries. Finish or discard some."),
    ]

    var body: some View {
        BrandList {
            ForEach(items, id: \.self) { item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.key).font(.subheadline.weight(.semibold))
                    Text(item.text).font(.subheadline).foregroundStyle(Theme.textSecondary)
                }
                .padding(.vertical, 2)
                .accessibilityElement(children: .combine)
            }
        }
        .brandScreen()
        .navigationTitle("Troubleshooting")
        .navigationBarTitleDisplayMode(.inline)
    }
}
