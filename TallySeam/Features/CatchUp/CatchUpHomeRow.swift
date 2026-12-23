import SwiftUI

/// Catch-up's row inside "Your Daily Tally" (no new Home card). Shown only when it helps; it carries
/// the inbox counts while it shows, so no count appears twice. "Not now" hides it until tomorrow and
/// "Hide for a week" for seven days; neither touches any record.
struct CatchUpHomeRow: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let suggestion: CatchUpHomeSuggestion

    private var today: DayKey { DayKey(.now, calendar: app.finance.calendar) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 12) {
                if !dynamicTypeSize.isAccessibilitySize {
                    Image(systemName: suggestion.kind == .resume ? "play.circle" : "arrow.uturn.backward.circle")
                        .font(.title2).foregroundStyle(Theme.brand).accessibilityHidden(true)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(suggestion.title).font(.subheadline.weight(.semibold))
                    Text(suggestion.detail).font(.caption).foregroundStyle(Theme.textSecondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                Menu {
                    Button("Not Now") { app.catchUp.preferences.postpone(until: today.adding(days: 1)) }
                    Button("Hide for a Week") { app.catchUp.preferences.postpone(until: today.adding(days: 7)) }
                } label: {
                    // The name is on the label itself: on iOS 26 a label set only on the Menu can be lost, and
                    // VoiceOver then reads the button as nothing.
                    Label("Catch-up options", systemImage: "ellipsis").labelStyle(.iconOnly)
                        .frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityLabel("Catch-up options")
                .accessibilityIdentifier("home.catchUp.options")
            }
            .accessibilityElement(children: .contain)
            Button { app.presentCatchUp(CatchUpRoute(start: suggestion.kind == .resume ? .resume : .welcome)) } label: {
                Text(suggestion.actionTitle).font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.quiet)
            .tint(Theme.brand)
            .accessibilityHint(suggestion.kind == .resume ? "Opens your catch-up session where you left off." : "Opens Catch Up.")
        }
        .padding(12)
        .background(Theme.brand.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

extension TallyCatchUpModel {
    /// Rebuilds Home's catch-up state if anything it depends on changed. Reads only.
    func refresh(app: AppContainer, inbox: FinancialInboxSnapshot?, currency: String) {
        let calendar = app.finance.calendar
        let now = Date.now
        let today = DayKey(now, calendar: calendar)
        app.catchUp.load(today: today, now: now)
        let preferences = app.catchUp.preferences
        let key = Key(generation: generation, day: today, inbox: inbox.map(CatchUpInboxCounts.init)?.keyValue ?? 0,
                      preferences: preferences.version &+ app.catchUp.version)
        let context = app.persistence.context
        let reviews = app.dailyReviews
        refresh(key: key, session: app.catchUp.session, postponedUntil: preferences.postponedUntil) {
            try? TallyCatchUpLoader.input(context: context, dailyReviews: reviews, inbox: inbox, preferences: preferences, now: now,
                                          calendar: calendar, preferredCurrency: currency)
        } sessionDays: { session in
            try? TallyCatchUpLoader.days(in: session.range, dailyReviews: reviews, today: today, calendar: calendar)
        }
    }
}
