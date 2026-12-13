import SwiftUI
import SwiftData

/// A two-step guide for a fresh install, also opened from Settings → Getting Started.
/// It never asks for account numbers, balances, credentials or permissions, and adds no sample data.
struct OnboardingView: View {
    let mode: OnboardingMode
    let onFinish: (OnboardingOutcome) -> Void
    @State private var showPaymentStep = false

    var body: some View {
        NavigationStack {
            OnboardingWelcomeStep(mode: mode,
                                  onContinue: { showPaymentStep = true },
                                  onSkip: { onFinish(.dashboard) })
                .navigationDestination(isPresented: $showPaymentStep) {
                    OnboardingPaymentStep(mode: mode, onFinish: onFinish)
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
                    .foregroundStyle(.secondary)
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
    let onFinish: (OnboardingOutcome) -> Void

    @State private var selected: Set<PaymentMethodType> = []
    @State private var isFinishing = false
    @State private var errorMessage: String?

    private func isAdded(_ type: PaymentMethodType) -> Bool { methods.contains { $0.type == type && $0.isActive } }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    // Wraps instead of being cut off ("How do you usually p…" on a 6.3-inch iPhone).
                    Text("How do you usually pay?")
                        .font(.largeTitle.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)
                    Text("Choose any that apply, or none. You can add bank names later in Settings → Payment Methods.")
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(.secondary)
                }
                .listRowBackground(Color.clear)
                .listRowInsets(EdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4))
            }
            Section {
                ForEach(OnboardingPaymentChoices.types) { type in
                    choiceRow(type)
                }
            } footer: {
                Text("TallySeam never asks for card numbers, balances or bank logins.")
            }
        }
        .brandScreen()
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            OnboardingActions(primary: mode == .firstLaunch ? "Add my first expense" : "Add an expense",
                              secondary: "Go to dashboard",
                              onPrimary: { finish(.addExpense) }, onSecondary: { finish(.dashboard) })
                .disabled(isFinishing)
        }
        .alert("Can't Add", isPresented: Binding(get: { errorMessage != nil }, set: { if !$0 { errorMessage = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(errorMessage ?? "") }
    }

    private func choiceRow(_ type: PaymentMethodType) -> some View {
        let added = isAdded(type)
        let on = added || selected.contains(type)
        return Button {
            if selected.contains(type) { selected.remove(type) } else { selected.insert(type) }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: type.symbol)
                    .foregroundStyle(Theme.brand)
                    .frame(minWidth: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(type.displayName).foregroundStyle(.primary)
                    if added { Text("Already added").font(.footnote).foregroundStyle(.secondary) }
                }
                Spacer(minLength: 8)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Theme.brand : .secondary)
                    .imageScale(.large)
                    .accessibilityHidden(true)
            }
            .contentShape(Rectangle())
        }
        .disabled(added)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func finish(_ outcome: OnboardingOutcome) {
        guard !isFinishing else { return }
        isFinishing = true
        do {
            try app.referenceData.addOnboardingPaymentMethods(selected)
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
            .buttonStyle(.bordered)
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
