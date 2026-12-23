import SwiftUI
import SwiftData

/// A two-step guide for a fresh install, also opened from Settings → Getting Started.
/// It never asks for account numbers, balances, credentials or permissions, and adds no sample data.
struct OnboardingView: View {
    let mode: OnboardingMode
    let onFinish: (OnboardingOutcome) -> Void
    @State private var showPaymentStep = false
    /// Kept here, not in the payment step, so going back to the welcome page and forward again loses nothing.
    @State private var payment = OnboardingPaymentSelection()

    var body: some View {
        NavigationStack {
            OnboardingWelcomeStep(mode: mode,
                                  onContinue: { showPaymentStep = true },
                                  onSkip: { onFinish(.dashboard) })
                .navigationDestination(isPresented: $showPaymentStep) {
                    OnboardingPaymentStep(mode: mode, selection: $payment, onFinish: onFinish)
                }
        }
    }
}

private struct OnboardingWelcomeStep: View {
    let mode: OnboardingMode
    let onContinue: () -> Void
    let onSkip: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 20) {
                Image(systemName: "lock.shield.fill")
                    .font(.system(size: 64))
                    .foregroundStyle(Theme.brand)
                    .accessibilityHidden(true)
                    .padding(.top, 48)
                Text("Welcome to TallySeam")
                    .font(.largeTitle.bold())
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                Text("Track spending, scan receipts, and manage bills privately on your iPhone.")
                    .font(.title3)
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
        }
        .brandScreen()
        .toolbar(.hidden, for: .navigationBar)
        .safeAreaInset(edge: .bottom) {
            OnboardingActions(primary: "Get started", secondary: mode == .firstLaunch ? "Skip for now" : "Not now",
                              onPrimary: onContinue, onSecondary: onSkip)
        }
    }
}

private struct OnboardingPaymentStep: View {
    @Environment(AppContainer.self) private var app
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    let mode: OnboardingMode
    @Binding var selection: OnboardingPaymentSelection
    let onFinish: (OnboardingOutcome) -> Void

    @State private var isFinishing = false
    @State private var errorMessage: String?
    /// The card whose name is being typed.
    @FocusState private var typing: UUID?

    private func added(_ type: PaymentMethodType) -> [PaymentMethod] { methods.filter { $0.type == type && $0.isActive } }

    var body: some View {
        BrandList {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    // Wraps instead of being cut off ("How do you usually p…" on a 6.3-inch iPhone).
                    Text("How do you usually pay?")
                        .font(.largeTitle.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose any that apply, or none. You can add, rename or remove cards later in Settings > Payment Methods.")
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(Theme.textSecondary)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
            }
            Section {
                ForEach(OnboardingPaymentChoices.types) { type in
                    choiceRow(type)
                    if OnboardingPaymentChoices.isCard(type) { cardRows(type) }
                }
            } footer: {
                Text("Using Apple Pay? Add the card you normally use with it.\n\nTallySeam never asks for card numbers, balances or bank logins.")
            }
        }
        .brandScreen()
        .scrollDismissesKeyboard(.interactively)
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            // Out of the way while a name is typed: above the keyboard they would leave no room for the field.
            if typing == nil {
                OnboardingActions(primary: mode == .firstLaunch ? "Add my first expense" : "Add an expense",
                                  secondary: "Go to dashboard",
                                  onPrimary: { finish(.addExpense) }, onSecondary: { finish(.dashboard) })
                    .disabled(isFinishing)
            }
        }
        .alert("Can't Add", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    /// Chosen once and for all when it is already saved: more cards are then added below it.
    private func choiceRow(_ type: PaymentMethodType) -> some View {
        let saved = added(type)
        let on = !saved.isEmpty || selection.chosen.contains(type)
        return Button {
            typing = nil
            withMotion(.expand) { selection.toggle(type) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: type.symbol)
                    .foregroundStyle(Theme.brand)
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(type.displayName).foregroundStyle(Theme.textPrimary)
                    if !saved.isEmpty {
                        Text(OnboardingPaymentChoices.isCard(type) ? "Already added: \(saved.map(\.name).formatted(.list(type: .and)))" : "Already added")
                            .font(.footnote).foregroundStyle(Theme.textSecondary)
                    }
                }
                Spacer(minLength: 8)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Theme.brand : Theme.textSecondary)
                    .imageScale(.large)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .disabled(!saved.isEmpty)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("onboarding.\(type.rawValue)")
    }

    /// The names of a chosen kind of card, and a button for one more.
    @ViewBuilder
    private func cardRows(_ type: PaymentMethodType) -> some View {
        let cards = selection.cards(type)
        let isSaved = !added(type).isEmpty
        let kind = type == .debitCard ? "debit card" : "credit card"
        let outcomes = selection.outcomes(existing: methods.map(\.onboardingValue))
        ForEach(cards) { card in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    TextRow("Card name") { stacked in
                        TextField("Enter a name", text: Binding(get: { selection.name(of: card.id) }, set: { selection.rename(card.id, to: $0) }))
                            .multilineTextAlignment(stacked ? .leading : .trailing)
                            .textInputAutocapitalization(.words)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .focused($typing, equals: card.id)
                            .accessibilityLabel("Name of \(kind) \((cards.firstIndex(of: card) ?? 0) + 1), optional")
                            .accessibilityIdentifier("onboarding.\(type.rawValue).name")
                    }
                    // One card is taken away by not choosing the kind.
                    if cards.count > 1 || isSaved {
                        Button {
                            typing = nil
                            withMotion(.expand) { selection.removeCard(card.id) }
                        } label: {
                            Image(systemName: "minus.circle.fill").foregroundStyle(Theme.destructive)
                                .frame(minWidth: Theme.minTapTarget, minHeight: Theme.minTapTarget)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless)
                        .accessibilityLabel(card.name.isEmpty ? "Remove this \(kind)" : "Remove \(card.name)")
                        .accessibilityIdentifier("onboarding.\(type.rawValue).remove")
                    }
                }
                if let outcome = outcomes.first(where: { $0.cardId == card.id })?.outcome, let text = explanation(of: outcome, typed: card.name) {
                    Text(text).font(.footnote).foregroundStyle(Theme.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        if !cards.isEmpty {
            Text("For example, \(OnboardingPaymentChoices.examples(for: type).formatted(.list(type: .or))).")
                .font(.footnote).foregroundStyle(Theme.textSecondary)
        }
        if !cards.isEmpty || isSaved {
            Button {
                var id: UUID?
                withMotion(.expand) { id = selection.addCard(type) }
                // The field is there once the list has been drawn again.
                Task { [id] in typing = id }
            } label: {
                Label("Add another \(kind)", systemImage: "plus")
            }
            .accessibilityIdentifier("onboarding.\(type.rawValue).add")
        }
    }

    /// What will happen to a card, when that isn't simply adding it with the name typed.
    private func explanation(of outcome: OnboardingPaymentSelection.Outcome, typed: String) -> String? {
        let isUnnamed = AccountSetup.nameKey(typed).isEmpty
        switch outcome {
        case .add(let name): return isUnnamed ? "Optional. Without a name it's called “\(name)”." : nil
        case .turnOn(_, let name): return "“\(name)” is in your payment methods but turned off. It will be turned back on."
        case .alreadyAdded(let name): return "“\(name)” is already added. Use a different name to add another card."
        case .needsName: return "Enter a name to add this card."
        }
    }

    private func finish(_ outcome: OnboardingOutcome) {
        guard !isFinishing else { return }
        isFinishing = true
        do {
            try app.referenceData.addOnboardingPaymentMethods(selection)
            onFinish(outcome)
        } catch {
            isFinishing = false
            errorMessage = error.localizedDescription
        }
    }
}

/// The two buttons pinned to the bottom, so they stay reachable at any text size while the content scrolls.
private struct OnboardingActions: View {
    let primary: String
    let secondary: String
    let onPrimary: () -> Void
    let onSecondary: () -> Void

    var body: some View {
        VStack(spacing: 8) {
            Button(action: onPrimary) {
                // Dark text on the bright dark-mode teal; white in light mode (Theme.onBrand).
                Text(primary).frame(maxWidth: .infinity).foregroundStyle(Theme.onBrand)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            Button(action: onSecondary) {
                Text(secondary).frame(maxWidth: .infinity)
            }
            .buttonStyle(.quiet)
            .controlSize(.large)
        }
        .padding(.horizontal, 24)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .background(.bar)
    }
}

#Preview {
    let app = AppContainer.preview()
    return OnboardingView(mode: .firstLaunch) { _ in }
        .environment(app)
        .modelContainer(app.persistence.container)
}
