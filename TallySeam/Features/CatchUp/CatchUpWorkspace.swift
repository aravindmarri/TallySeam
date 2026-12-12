import SwiftUI
import SwiftData
import Observation

/// Screens inside Catch-Up.
enum CatchUpScreen: Hashable {
    case ranges
    case session
    case calendar
    /// One day on its own, outside a session (from the calendar).
    case day(DayKey)
}

/// What the Catch-Up screens show, read from the store. Rebuilt only when its key changes: a save
/// anywhere, the inbox, a catch-up preference, the session, or a new day. Reads only.
@MainActor
@Observable
final class CatchUpWorkspace {
    struct Key: Hashable {
        var generation: Int
        var day: DayKey
        var inbox: FinancialInboxModel.Key?
        var preferences: Int
        var session: Int
    }

    /// The same Financial Inbox the inbox screen shows: the source of truth for waiting items.
    let inbox = FinancialInboxModel()
    /// Bumped on every database save and preference change.
    var generation = 0
    /// Home's window (tracking start or 30 days back, through yesterday).
    private(set) var overview: CatchUpSnapshot?
    /// The session's range, when a session exists.
    private(set) var sessionSnapshot: CatchUpSnapshot?
    private(set) var statements: [CatchUpStatementInput] = []
    /// Statements with lines in (or a period overlapping) the session's range, or Home's window.
    private(set) var coverage: [CatchUpStatementCoverage] = []
    private(set) var statementsByDay: [DayKey: CatchUpDayStatementLines] = [:]
    private(set) var loadFailed = false
    private var lastKey: Key?

    var sessionDays: [CatchUpDay] { sessionSnapshot?.days ?? [] }

    /// Changes whenever anything the screens depend on may have changed.
    func token(_ app: AppContainer) -> Int {
        var h = Hasher()
        h.combine(generation)
        h.combine(inbox.key(app))
        h.combine(app.catchUp.preferences.version)
        h.combine(app.catchUp.version)
        h.combine(DayKey(.now, calendar: app.finance.calendar))
        return h.finalize()
    }

    func refresh(app: AppContainer, currency: String) {
        let calendar = app.finance.calendar
        let now = Date.now
        let today = DayKey(now, calendar: calendar)
        inbox.refresh(app: app)
        app.catchUp.load(today: today, now: now)
        let key = Key(generation: generation, day: today, inbox: inbox.lastKey, preferences: app.catchUp.preferences.version,
                      session: app.catchUp.version)
        guard key != lastKey else { return }
        let context = app.persistence.context
        do {
            let input = try TallyCatchUpLoader.input(context: context, dailyReviews: app.dailyReviews, inbox: inbox.snapshot,
                                                     preferences: app.catchUp.preferences, now: now, calendar: calendar, preferredCurrency: currency)
            overview = TallyCatchUpService.snapshot(input)
            statements = input.statements
            var coveredRange = overview?.range
            if let session = app.catchUp.session {
                var sessionInput = input
                sessionInput.range = session.range
                sessionInput.days = try TallyCatchUpLoader.days(in: session.range, dailyReviews: app.dailyReviews, today: today, calendar: calendar)
                sessionSnapshot = TallyCatchUpService.snapshot(sessionInput)
                coveredRange = session.range
            } else {
                sessionSnapshot = nil
            }
            if let range = coveredRange {
                let found = try TallyCatchUpLoader.statementCoverage(context: context, statements: input.statements, range: range, calendar: calendar)
                statementsByDay = found.byDay
                coverage = found.statements
            } else {
                statementsByDay = [:]
                coverage = []
            }
            loadFailed = false
            lastKey = key
        } catch {
            loadFailed = true
        }
    }

    func invalidate() { lastKey = nil }

    /// Starts a session over `range`. Nothing is marked reviewed: the session only remembers which
    /// days were chosen. What was waiting is noted in memory so the summary can say what was done.
    func startSession(_ range: CatchUpRange, app: AppContainer) {
        let calendar = app.finance.calendar
        let now = Date.now
        let today = DayKey(now, calendar: calendar)
        let id = UUID()
        let days = (try? TallyCatchUpLoader.days(in: range, dailyReviews: app.dailyReviews, today: today, calendar: calendar)) ?? []
        let baseline = try? TallyCatchUpLoader.baseline(sessionId: id, context: app.persistence.context, inbox: inbox.snapshot, range: range,
                                                        dailyReviews: app.dailyReviews, startedAt: now, calendar: calendar)
        app.catchUp.start(range: range, days: days, baseline: baseline, now: now, id: id)
        invalidate()
    }
}

/// Catch-Up, presented over the tabs inside the app lock and privacy shield. Closing it pauses a
/// session in progress; nothing is lost.
struct CatchUpSheet: View {
    let route: CatchUpRoute
    @Environment(AppContainer.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var workspace = CatchUpWorkspace()
    @State private var path: [CatchUpScreen] = []
    @State private var openedResume = false

    var body: some View {
        NavigationStack(path: $path) {
            CatchUpWelcomeView(workspace: workspace, path: $path)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                }
                .navigationDestination(for: CatchUpScreen.self) { screen in
                    switch screen {
                    case .ranges: CatchUpRangePicker(workspace: workspace, path: $path)
                    case .session: CatchUpSessionView(workspace: workspace, path: $path)
                    case .calendar: CatchUpCalendarView(workspace: workspace, path: $path)
                    case .day(let day): CatchUpStandaloneDayView(day: day, workspace: workspace)
                    }
                }
        }
        .onAppear {
            guard !openedResume else { return }
            openedResume = true
            let today = DayKey(.now, calendar: app.finance.calendar)
            app.catchUp.load(today: today, now: .now)
            if route.start == .resume, app.catchUp.session != nil {
                app.catchUp.resume()
                path = [.session]
            }
        }
    }
}
