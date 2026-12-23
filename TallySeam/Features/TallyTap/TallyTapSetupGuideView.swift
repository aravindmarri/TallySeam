import SwiftUI
import SwiftData

// Momentum Phase 10: how to connect a Shortcuts payment automation to TallySeam, and a test with a made-up payment.
// TallySeam can't open, create or change automations (no private links into the Shortcuts app); the guide only explains.

struct TallyTapSetupGuideView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var enabled = TallyTapSettings().isEnabled

    init() {}

    private struct Step: Hashable {
        var title: String
        var detail: String
    }

    private let steps: [Step] = [
        Step(title: "Open the Shortcuts app", detail: "Go to the Automation tab and start a new personal automation."),
        Step(title: "Choose the payment trigger",
             detail: "Pick the trigger for tapping a card in Wallet. Apple calls it Transaction; newer versions of iOS may call it Wallet."),
        Step(title: "Choose your cards", detail: "Select the cards to watch. You can also limit it to some merchants or categories."),
        Step(title: "Choose how it runs", detail: "Run it right away, or have it ask you first. Either way TallySeam opens to save the draft."),
        Step(title: "Add the TallySeam action", detail: "Search for \u{201C}Capture Payment to TallySeam\u{201D} and add it."),
        Step(title: "Fill in the action",
             detail: "Set Amount to the Shortcut Input's amount and Merchant to its merchant. Set Card or Pass to the card's name if it's offered. Leave Currency Code empty unless all these payments use one currency."),
        Step(title: "Keep it to this one action",
             detail: "Other actions in the same automation (a notification, a message) can show or send the payment details. Add them only if you mean to."),
        Step(title: "Try it", detail: "Run Test Capture below. After your next payment with a chosen card, unlock TallySeam to review the draft."),
    ]

    var body: some View {
        // At the accessibility text sizes a step's number stands above its words.
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        BrandList {
            Section {
                TallyTapHeader()
                Text("You need Apple Pay set up in Wallet, the Shortcuts app, and Tally Tap turned on here.")
                    .font(.subheadline)
            }
            Section {
                if enabled {
                    Label("Tally Tap is on.", systemImage: "checkmark.circle.fill").foregroundStyle(Theme.brand)
                } else {
                    Button {
                        TallyTapSettings().setEnabled(true)
                        enabled = true
                    } label: {
                        Label("Turn On Tally Tap", systemImage: "power")
                    }
                }
            } footer: {
                Text("While it's off, the action captures nothing and says \u{201C}\(PaymentCaptureResponse.disabled.message)\u{201D}")
            }
            Section {
                ForEach(Array(steps.enumerated()), id: \.element) { index, step in
                    layout {
                        Image(systemName: "\(index + 1).circle.fill")
                            .font(.title2)
                            .foregroundStyle(Theme.brand)
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 3) {
                            Text(step.title).font(.subheadline.weight(.semibold))
                            Text(step.detail).font(.subheadline).foregroundStyle(Theme.textSecondary)
                        }
                    }
                    .padding(.vertical, 2)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Step \(index + 1). \(step.title). \(step.detail)")
                }
            } header: {
                Text("Set Up the Automation")
            } footer: {
                Text("The names of triggers and fields come from Apple's Shortcuts app and can change between iOS versions. TallySeam can't open, create or change your automations.")
            }
            Section {
                actionIllustration
            } header: {
                Text("What the Action Looks Like")
            } footer: {
                Text("An illustration of the action's fields, not a screenshot of the Shortcuts app.")
            }
            Section {
                NavigationLink { TallyTapTestCaptureView() } label: { Label("Test Capture", systemImage: "testtube.2") }
            } footer: {
                Text("Uses a made-up payment and saves nothing.")
            }
        }
        .brandScreen()
        .navigationTitle("Set Up Tally Tap")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var actionIllustration: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Capture Payment to TallySeam", systemImage: "wave.3.right.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Theme.brand)
            ForEach(["Amount: Shortcut Input (Amount)", "Merchant: Shortcut Input (Merchant)", "Card or Pass: Shortcut Input (card name)",
                     "Currency Code: optional"], id: \.self) { line in
                Text(line)
                    .font(.footnote)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 8))
                    .overlay { RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.stitch) }
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Illustration: the action with Amount, Merchant, Card or Pass and an optional Currency Code.")
    }
}

/// A made-up payment through the same checks as a real capture. Memory only: nothing is saved, queued or recorded.
struct TallyTapTestCaptureView: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    @Query private var settings: [AppSettings]
    @State private var methodId: UUID?
    @State private var result: TallyTapTestCapture.Result?

    init() {}

    var body: some View {
        BrandForm {
            Section {
                LabeledContent("Merchant", value: TallyTapTestCapture.merchant)
                LabeledContent("Amount", value: TallyTapTestCapture.amountText)
                LabeledContent("Currency", value: TallyTapTestCapture.currencyCode)
                LabeledContent("Day", value: "Today")
                Picker("Paid With", selection: $methodId) {
                    Text("Not chosen").tag(UUID?.none)
                    ForEach(methods.filter(\.isActive)) { m in Text(m.name).tag(UUID?.some(m.id)) }
                }
            } header: {
                Label("Test Payment", systemImage: "testtube.2")
            } footer: {
                Text("Made-up values. Nothing is saved, recorded or counted, and nothing reaches your inbox.")
            }
            Section {
                Button { run() } label: { Label("Run Test Capture", systemImage: "play.circle.fill").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.brand)
                    .listRowBackground(Color.clear)
            }
            if let result {
                Section {
                    Label("TEST: nothing was saved", systemImage: "testtube.2")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.brand)
                    ForEach(result.steps, id: \.self) { step in
                        Label(step, systemImage: "checkmark.circle").font(.subheadline)
                    }
                    if let state = result.state {
                        LabeledContent("A real draft would show", value: state.title)
                    }
                } header: {
                    Text("Result")
                }
            }
        }
        .brandScreen()
        .navigationTitle("Test Capture")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func run() {
        let options = methods.map { CapturePaymentMethod(id: $0.id, name: $0.name, type: $0.type, lastFour: $0.lastFourDigits, isActive: $0.isActive) }
        let tap = TallyTapSettings()
        result = TallyTapTestCapture.run(isEnabled: tap.isEnabled, paymentMethodId: methodId, methods: options,
                                         defaultCurrency: tap.defaultCurrency ?? settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode,
                                         now: .now, calendar: app.finance.calendar)
    }
}
