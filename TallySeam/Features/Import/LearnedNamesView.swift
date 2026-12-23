import SwiftData
import SwiftUI

/// The statement spellings TallySeam learned from matches the person confirmed ("Wm Supercenter" means Walmart), and
/// the way to forget them. Opened from Saved Statements on the Import tab.
struct LearnedNamesView: View {
    @Environment(AppContainer.self) private var app
    /// Only to follow changes; the names come from the repository, sorted and readable.
    @Query private var rows: [MerchantAlias]
    @State private var pendingDelete: LearnedMerchantName?
    @State private var confirmForgetAll = false
    @State private var failure: String?

    private var names: [LearnedMerchantName] { rows.isEmpty ? [] : ((try? app.statements.learnedNames()) ?? []) }

    var body: some View {
        let names = self.names
        BrandList {
            Section {
                if names.isEmpty {
                    Text("Nothing learned yet. When you confirm that a statement line is one of your transactions and the names differ, TallySeam remembers it here.")
                        .foregroundStyle(Theme.textSecondary)
                }
                ForEach(names) { name in
                    VStack(alignment: .leading, spacing: 2) {
                        Text(name.merchant)
                        Text("On statements as \(name.statementName) · \(name.detail)").font(.caption).foregroundStyle(Theme.textSecondary)
                    }
                    .accessibilityElement(children: .combine)
                    .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                        AskFirstDeleteButton { pendingDelete = name }
                    }
                }
            } footer: {
                if !names.isEmpty {
                    Text("Used only to suggest matches for statement lines on this iPhone. Remove one that is wrong: matches you already confirmed, statements and transactions stay as they are.")
                }
            }
            if names.count > 1 {
                Section {
                    Button("Forget All Learned Names", role: .destructive) { confirmForgetAll = true }
                        .accessibilityIdentifier("learnedNames.forgetAll")
                }
            }
        }
        .brandScreen()
        .navigationTitle("Learned Names")
        .navigationBarTitleDisplayMode(.inline)
        .deleteFailureNotice($failure)
        .askFirstDelete("Forget This Name?", item: $pendingDelete, actionTitle: "Forget") { name in
            "\(name.statementName) is no longer read as \(name.merchant). Nothing you confirmed changes."
        } perform: { name in
            forget([name.id])
        }
        .alert("Forget All Learned Names?", isPresented: $confirmForgetAll) {
            Button("Forget All", role: .destructive) { forget(Set(names.map(\.id))) }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Suggestions for new statements start again without them. Nothing you confirmed changes.")
        }
    }

    private func forget(_ ids: Set<UUID>) {
        do { try app.statements.forgetLearnedNames(ids) } catch { failure = "This couldn't be deleted. Nothing changed." }
    }
}
