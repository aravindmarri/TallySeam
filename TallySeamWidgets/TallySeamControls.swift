import AppIntents
import SwiftUI
import WidgetKit

// TallySeam's Control Center buttons (iOS 18 and later). They also fit the Lock Screen's two corner buttons and the
// Action button. Each opens one screen, through the app lock and the same routes as App Shortcuts. None of them has a
// value: no amount, count or state is given to Control Center.
//
// On iOS 17 the same screens are in Shortcuts, Spotlight, Siri and the Action button (TallySeamAppShortcuts.swift).

@available(iOS 18.0, *)
struct AddExpenseControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TallySeamControl.addExpense") {
            ControlWidgetButton(action: OpenScreenIntent(.addExpense)) {
                Label(TallySeamScreen.addExpense.title, systemImage: TallySeamScreen.addExpense.symbol)
            }
        }
        .displayName("Add Expense")
        .description("Opens a new expense in TallySeam. Nothing is saved until you save it.")
    }
}

@available(iOS 18.0, *)
struct AddIncomeControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TallySeamControl.addIncome") {
            ControlWidgetButton(action: OpenScreenIntent(.addIncome)) {
                Label(TallySeamScreen.addIncome.title, systemImage: TallySeamScreen.addIncome.symbol)
            }
        }
        .displayName("Add Income")
        .description("Opens new income in TallySeam. Nothing is saved until you save it.")
    }
}

@available(iOS 18.0, *)
struct ScanReceiptControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TallySeamControl.scanReceipt") {
            ControlWidgetButton(action: OpenScreenIntent(.scanReceipt)) {
                Label(TallySeamScreen.scanReceipt.title, systemImage: TallySeamScreen.scanReceipt.symbol)
            }
        }
        .displayName("Scan Receipt")
        .description("Opens the camera in TallySeam to photograph a receipt.")
    }
}

@available(iOS 18.0, *)
struct ReviewTodayControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TallySeamControl.reviewToday") {
            ControlWidgetButton(action: OpenScreenIntent(.reviewToday)) {
                Label(TallySeamScreen.reviewToday.title, systemImage: TallySeamScreen.reviewToday.symbol)
            }
        }
        .displayName("Review Today")
        .description("Opens today's Daily Tally in TallySeam.")
    }
}

@available(iOS 18.0, *)
struct FinancialInboxControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TallySeamControl.inbox") {
            ControlWidgetButton(action: OpenScreenIntent(.inbox)) {
                Label(TallySeamScreen.inbox.title, systemImage: TallySeamScreen.inbox.symbol)
            }
        }
        .displayName("Open Financial Inbox")
        .description("Opens what is waiting for you in TallySeam.")
    }
}

@available(iOS 18.0, *)
struct DailyAllowanceControl: ControlWidget {
    var body: some ControlWidgetConfiguration {
        StaticControlConfiguration(kind: "TallySeamControl.allowance") {
            ControlWidgetButton(action: OpenScreenIntent(.allowance)) {
                Label(TallySeamScreen.allowance.title, systemImage: TallySeamScreen.allowance.symbol)
            }
        }
        .displayName("Daily Allowance")
        .description("Opens today's allowance in TallySeam. The amount is shown only inside the app.")
    }
}
