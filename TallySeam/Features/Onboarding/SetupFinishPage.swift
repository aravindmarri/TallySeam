import SwiftUI
import SwiftData

/// The last page: what was chosen, each line a way back to change it, and where to go now. The buttons here are what saves.
struct SetupFinishPage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Query(sort: \PaymentMethod.createdAt) private var methods: [PaymentMethod]
    let model: SetupModel
    let onFinish: (OnboardingOutcome) -> Void
    @State private var isShown = false
    @State private var celebrates = false

    private var name: String { PersonName.short(model.draft.name) }
    private var recommended: SetupNextAction { .recommended(goals: model.draft.goals, hasRecords: model.hasRecords) }
    private var others: [SetupNextAction] {
        SetupNextAction.allCases.filter { $0 != recommended && $0 != .exploreHome && !(model.hasRecords && $0 == .addExpense) }
    }

    var body: some View {
        BrandList {
            Section {
                VStack(spacing: Space.s) {
                    Image(systemName: "checkmark.seal.fill")
                        .font(.system(size: 52))
                        .foregroundStyle(Theme.brand)
                        .scaleEffect(isShown || reduceMotion ? 1 : 0.7)
                        .opacity(isShown || reduceMotion ? 1 : 0)
                        .accessibilityHidden(true)
                    Text(name.isEmpty ? "You're all set." : "You're all set, \(name).")
                        .font(Typography.screenTitle)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("setup.done")
                    Text("Your TallySeam is ready.").font(.title3).foregroundStyle(Theme.textSecondary)
                }
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .listRowBackground(Color.clear)
            }
            Section {
                ForEach(model.summary(existingMethods: methods.map(\.onboardingValue))) { line in
                    Button { model.edit(line.section) } label: {
                        AdaptiveRow {
                            Label(line.section.title, systemImage: line.section.systemImage).foregroundStyle(Theme.textPrimary)
                        } trailing: {
                            HStack(spacing: Space.xs) {
                                Text(line.value).foregroundStyle(Theme.textSecondary).monospacedDigit().multilineTextAlignment(.trailing)
                                Image(systemName: "chevron.forward").font(.footnote.weight(.semibold)).foregroundStyle(Theme.textDisabled).accessibilityHidden(true)
                            }
                        }
                        .frame(minHeight: Theme.minTapTarget)
                        .contentShape(Rectangle())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityHint("Goes back to change it.")
                    .accessibilityIdentifier("setup.summary.\(line.section.rawValue)")
                }
            } header: {
                Text("Your Choices")
            } footer: {
                Text("Tap one to change it. Your choices are saved when you leave this page with one of the buttons below.")
            }
            if !others.isEmpty {
                Section("Or Start With") {
                    ForEach(others) { action in
                        Button { finish(action) } label: {
                            Label(action.title, systemImage: action.systemImage).frame(maxWidth: .infinity, minHeight: Theme.minTapTarget, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .accessibilityIdentifier("setup.next.\(action.rawValue)")
                    }
                }
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            OnboardingActions(primary: recommended.title, secondary: recommended == .exploreHome ? nil : SetupNextAction.exploreHome.title,
                              isPrimaryEnabled: !model.isFinishing, onPrimary: { finish(recommended) }, onSecondary: { finish(.exploreHome) })
        }
        .onAppear {
            withMotion(.achievement) { isShown = true }
            celebrates = true
        }
        .sensoryFeedback(.success, trigger: celebrates)
    }

    private func finish(_ action: SetupNextAction) {
        if model.finish() { onFinish(action.outcome) }
    }
}
