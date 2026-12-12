import SwiftUI
import WidgetKit

// Momentum Phase 12: TallySeam widgets for the Home Screen and the Lock Screen. The widgets themselves are in
// SharedUI/GlanceWidgets.swift, shared with the Apple Watch complications (Phase 16).
//
// The extension is built by CI but not yet embedded in the app: embedding needs its own App ID, the App Group and a
// provisioning profile (see docs/WIDGETS_SETUP.md).

@main
struct TallySeamWidgetBundle: WidgetBundle {
    var body: some Widget {
        DailyAllowanceWidget()
        TallyRingsWidget()
    }
}
