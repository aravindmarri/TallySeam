import AppIntents
import SwiftData
import SwiftUI

// How to add an entry with Siri, Shortcuts or the Action button. TallySeam can't start Siri or change the user's shortcuts,
// so this explains what to say and lets the user try a sentence in Tally Voice, which reads it by the same rules.

struct SiriEntryGuideView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Query private var settings: [AppSettings]
    let showsDoneButton: Bool
    @State private var isTrying = false

    init(showsDoneButton: Bool = false) { self.showsDoneButton = showsDoneButton }

    private struct Step: Hashable {
        var title: String
        var detail: String
    }

    private let steps: [Step] = [
        Step(title: "Say \u{201C}Add an entry in TallySeam\u{201D}", detail: "Or \u{201C}Tell TallySeam what I spent\u{201D}."),
        Step(title: "Answer in one sentence", detail: "Siri asks what you spent or received. If you leave out the amount, it asks for that too."),
        Step(title: "Check it in TallySeam", detail: "TallySeam opens, unlocks if you use the app lock, and shows what it understood. Record it, save it to the inbox, or discard it."),
    ]

    static let examples = [
        "Spent 25 dollars at Walmart",
        "Paid 120 dollars for electricity",
        "Received 2,500 dollars salary",
        "Spent 15 dollars on lunch yesterday",
        "Sent 500 dollars to my family",
        "Paid 20 dollars for a monthly subscription",
    ]

    var body: some View {
        // At the accessibility text sizes a step's number stands above its words.
        let layout = dynamicTypeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(alignment: .top, spacing: 12))
        BrandList {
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
                Text("Add with Siri")
            } footer: {
                Text("Nothing is recorded by Siri. An entry you don't check within five minutes is forgotten.")
            }
            Section {
                ForEach(Self.examples, id: \.self) { example in
                    Label(example, systemImage: "quote.opening").font(.subheadline)
                }
                Button { isTrying = true } label: { Label("Try a Sentence", systemImage: "text.bubble") }
                    .accessibilityIdentifier("siriGuide.try")
            } header: {
                Text("What You Can Say")
            } footer: {
                Text("Anything unclear, such as two amounts or an unknown currency, is left for you to choose. Nothing is made up.")
            }
            Section {
                ShortcutsLink()
                    .frame(maxWidth: .infinity)
            } header: {
                Text("Shortcuts and the Action Button")
            } footer: {
                Text("\u{201C}Add an Entry\u{201D} takes a sentence. \u{201C}Prepare an Entry\u{201D} takes a type, amount, name and date your shortcut already has. To use the Action button, choose Shortcut in iPhone Settings and pick Add an Entry.")
            }
            Section {
                Label("Siri never hears your balances, totals or past entries from TallySeam, and questions about them aren't answered.",
                      systemImage: "lock.shield")
                    .font(.footnote)
                Label("Apple turns your speech into text before TallySeam gets it. For speech that is only recognized on this iPhone, use Tally Voice.",
                      systemImage: "mic")
                    .font(.footnote)
            } header: {
                Text("Privacy")
            }
        }
        .brandScreen()
        .navigationTitle("Siri & Shortcuts")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if showsDoneButton { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .tallyVoice(isPresented: $isTrying, currency: settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode)
    }
}
