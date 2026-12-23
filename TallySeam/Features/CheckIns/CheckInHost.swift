import SwiftUI
import UIKit

/// The review of the last full week or month.
struct ReviewStoryRoute: Identifiable, Equatable {
    var id = UUID()
    var period: WrappedPeriod
}

/// Small screens a check-in can lead to that no other route opens.
enum CheckInRoute: String, Identifiable {
    case balances, reminderTime
    var id: String { rawValue }
}

/// What is on screen that the app's routes don't know about: a screen's own sheet or alert, a page opened inside Home, or
/// the keyboard. Read right before something would appear by itself, or because it was asked for from outside.
@MainActor
enum PresentationProbe {
    static var isClear: Bool {
        guard let window, let root = window.rootViewController else { return false }
        return !isShowingMore(root) && !isTyping(window)
    }

    /// Nothing covers the tabs: no sheet, camera or alert that a screen opened itself. iOS drops a second sheet over it without
    /// a word. A page inside a tab and the keyboard don't matter to a screen that was asked for.
    static var isUncovered: Bool { window?.rootViewController.map { !isCovered($0) } ?? true }

    /// Waits until nothing covers the tabs. One that is just opening or closing finishes first. False when the task was
    /// cancelled, because what it waited for has changed.
    static func uncovered() async -> Bool {
        repeat { try? await Task.sleep(for: .milliseconds(200)) } while !Task.isCancelled && !isUncovered
        return !Task.isCancelled
    }

    private static var window: UIWindow? {
        UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }?
            .windows.first(where: \.isKeyWindow)
    }

    private static func isCovered(_ controller: UIViewController) -> Bool {
        // An active search presents itself inside its own page, and only what is over the search counts.
        if let over = controller.presentedViewController, !(over is UISearchController) || isCovered(over) { return true }
        return controller.children.contains(where: isCovered)
    }

    private static func isShowingMore(_ controller: UIViewController) -> Bool {
        if controller.presentedViewController != nil { return true }
        // Tabs that aren't chosen keep their pages; only what is in the window counts.
        if let navigation = controller as? UINavigationController, navigation.viewControllers.count > 1, navigation.viewIfLoaded?.window != nil { return true }
        return controller.children.contains(where: isShowingMore)
    }

    private static func isTyping(_ view: UIView) -> Bool {
        (view.isFirstResponder && view is any UITextInput) || view.subviews.contains(where: isTyping)
    }
}

extension View {
    /// Smart Check-Ins on top of the tabs. `isIdle`: TallySeam is unlocked and in front, on Home, with nothing else on
    /// screen or waiting. `isBusy`: something from here is open.
    func smartCheckIns(isIdle: Bool, isBusy: Bool, isUsable: Bool) -> some View {
        modifier(CheckInHost(isIdle: isIdle, isBusy: isBusy, isUsable: isUsable))
    }
}

struct CheckInHost: ViewModifier {
    @Environment(AppContainer.self) private var app
    /// The latest value, for after a pause: a task keeps the one it started with.
    @State private var isStillIdle = false
    let isIdle: Bool
    let isBusy: Bool
    let isUsable: Bool

    init(isIdle: Bool, isBusy: Bool, isUsable: Bool) {
        self.isIdle = isIdle
        self.isBusy = isBusy
        self.isUsable = isUsable
    }

    func body(content: Content) -> some View {
        content
            .onChange(of: isIdle, initial: true) { _, idle in isStillIdle = idle }
            .onChange(of: isBusy, initial: true) { _, busy in if busy { app.engagement.startedSomething() } }
            .onChange(of: app.selectedTab) { old, _ in if old == .home { app.engagement.startedSomething() } }
            .task(id: isUsable) {
                guard isUsable else { return }
                app.engagement.opened(now: .now)
                app.engagement.becameUsable(now: .now)
                // Daily reminders are one-off and dated, so they are replanned whenever TallySeam comes back (after an
                // update and after unlocking too), skipping days already reviewed.
                app.engagement.refreshReminders()
                try? await Task.sleep(for: .seconds(EngagementSession.visitLength + 1))
                if !Task.isCancelled { app.engagement.noteVisit(now: .now) }
            }
            .task(id: isIdle) {
                guard isIdle else { return }
                // Home is read first; a celebration or a tapped reminder gets its turn too.
                try? await Task.sleep(for: .milliseconds(1_300))
                guard !Task.isCancelled else { return }
                app.engagement.becameUsable(now: .now)
                await app.engagement.look(now: .now) { isStillIdle && PresentationProbe.isClear }
            }
            .sheet(item: presented, onDismiss: { open(app.engagement.didLeaveScreen()) }) { CheckInSheet(checkIn: $0) }
            .fullScreenCover(item: Bindable(app).storyRoute) { ReviewStoryView(period: $0.period) }
            .sheet(item: Bindable(app).checkInRoute) { route in
                switch route {
                case .balances: MonthlyCheckInView()
                case .reminderTime: ReminderTimeView()
                }
            }
    }

    /// Swiping the sheet away sets it to nil.
    private var presented: Binding<CheckIn?> {
        Binding(get: { app.engagement.presented }, set: { if $0 == nil { app.engagement.closed() } })
    }

    private func open(_ next: CheckInFollowUp?) {
        guard let next else { return }
        switch next {
        case .addExpense: app.presentQuickCapture(.new(.expense))
        case .review(let day): app.presentDailyReview(day)
        case .inbox: app.presentInbox()
        case .catchUp(let resume): app.presentCatchUp(CatchUpRoute(start: resume ? .resume : .welcome))
        case .importStatement: app.selectedTab = .scan
        case .monthlyReview: app.presentStory(.month)
        case .weeklyReview: app.presentStory(.week)
        case .balances: app.checkInRoute = .balances
        case .chooseTime: app.checkInRoute = .reminderTime
        }
    }
}
