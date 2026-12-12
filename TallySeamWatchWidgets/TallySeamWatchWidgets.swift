import SwiftUI
import WidgetKit

// Momentum Phase 16: TallySeam complications for Apple Watch faces and the Smart Stack. The widgets are the same as on
// iPhone (SharedUI/GlanceWidgets.swift) and read the glance the watch app keeps in its own App Group container, with
// the same privacy rules applied again on reading.
//
// Built by CI but not yet embedded: the watch app and this extension need their own App IDs, the App Group and
// provisioning profiles, which only the maintainer can create (docs/WATCH_SETUP.md).

@main
struct TallySeamWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        DailyAllowanceWidget()
        TallyRingsWidget()
    }
}
