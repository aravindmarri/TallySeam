import SwiftUI
import SwiftData

/// "How do you usually pay?": cash and as many named cards as someone has. Never a card number, a balance or a login.
struct SetupPaymentPage: View {
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    @Bindable var model: SetupModel
    /// The card whose name is being typed.
    @FocusState private var typing: UUID?

    private func added(_ type: PaymentMethodType) -> [PaymentMethod] { methods.filter { $0.type == type && $0.isActive } }

    var body: some View {
        SetupPage(model: model, section: .payment, title: "How do you usually pay?",
                  text: "Choose any that apply, or none. You can add, rename or remove cards later in Settings > Payment Methods.", isTyping: typing != nil) {
            Section {
                ForEach(OnboardingPaymentChoices.types) { type in
                    choiceRow(type)
                    if OnboardingPaymentChoices.isCard(type) { cardRows(type) }
                }
            } footer: {
                Text("Using Apple Pay? Add the card you normally use with it.\n\nTallySeam never asks for card numbers, balances or bank logins.")
            }
        }
    }

    /// Chosen once and for all when it is already saved: more cards are then added below it.
    private func choiceRow(_ type: PaymentMethodType) -> some View {
        let saved = added(type)
        let on = !saved.isEmpty || model.draft.payment.chosen.contains(type)
        return Button {
            typing = nil
            withMotion(.expand) { model.draft.payment.toggle(type) }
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
        let cards = model.draft.payment.cards(type)
        let isSaved = !added(type).isEmpty
        let kind = type == .debitCard ? "debit card" : "credit card"
        let outcomes = model.draft.payment.outcomes(existing: methods.map(\.onboardingValue))
        ForEach(cards) { card in
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    TextRow("Card name") { stacked in
                        TextField("Enter a name", text: Binding(get: { model.draft.payment.name(of: card.id) }, set: { model.draft.payment.rename(card.id, to: $0) }))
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
                            withMotion(.expand) { model.draft.payment.removeCard(card.id) }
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
                withMotion(.expand) { id = model.draft.payment.addCard(type) }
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
}
