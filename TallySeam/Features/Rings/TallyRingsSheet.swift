import SwiftData
import SwiftUI

/// The Tally Rings on their own, opened from their widget or a shortcut. The same screen as from Home.
struct TallyRingsSheet: View {
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Query private var settings: [AppSettings]
    @AppStorage(TallyRingsPreferences.weeklyGoalKey) private var storedGoal = TallyRingsConfig.defaultWeeklyGoal
    @State private var rings = TallyRingsModel()
    @State private var days = DailyTallyModel()

    var body: some View {
        NavigationStack {
            TallyRingsDetailView(model: rings, week: days.week, today: days.today)
                .navigationDestination(for: UUID.self) { TransactionDetailView(transactionID: $0) }
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .task(id: rings.generation) { refresh() }
        .onReceive(NotificationCenter.default.publisher(for: ModelContext.didSave)) { _ in rings.generation &+= 1 }
        // A ring's next step can be a screen of its own. This one makes way for it.
        .onChange(of: app.dailyReview) { _, route in if route != nil { dismiss() } }
        .onChange(of: app.selectedTab) { _, _ in dismiss() }
    }

    private func refresh() {
        let calendar = app.finance.calendar
        let firstWeekday = settings.first?.firstDayOfWeek ?? calendar.firstWeekday
        let currency = settings.first?.preferredCurrencyCode ?? CurrencyMath.defaultCode
        days.refresh(repository: app.dailyReviews, calendar: calendar, now: .now, pendingReceiptCount: 0, firstWeekday: firstWeekday)
        let key = TallyRingsModel.Key(generation: rings.generation, day: DayKey(.now, calendar: calendar), transactionCount: 0,
                                      weeklyGoal: TallyRingsPreferences.goal(fromStored: storedGoal), firstWeekday: firstWeekday,
                                      preferredCurrency: currency)
        rings.refresh(key: key) {
            try? TallyRingsLoader.input(context: app.persistence.context, dailyReviews: app.dailyReviews, statementRepository: app.statements,
                                        now: .now, calendar: calendar, firstWeekday: key.firstWeekday, weeklyGoal: key.weeklyGoal,
                                        preferredCurrency: key.preferredCurrency)
        }
    }
}
