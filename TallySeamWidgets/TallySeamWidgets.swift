import SwiftUI
import WidgetKit

// TallySeam's widgets for the Home Screen and the Lock Screen, and its Control Center buttons. The widgets themselves are
// in SharedUI, shared with the Apple Watch complications and with the previews in Settings > Widgets.
//
// This extension reads one small file in the App Group (Shared/TallyGlance.swift) and nothing else.

@main
struct TallySeamWidgetBundle: WidgetBundle {
    var body: some Widget {
        DailyAllowanceWidget()
        TallyRingsWidget()
        if #available(iOS 18.0, *) {
            AddExpenseControl()
            AddIncomeControl()
            ScanReceiptControl()
            ReviewTodayControl()
            FinancialInboxControl()
            DailyAllowanceControl()
        }
    }
}
