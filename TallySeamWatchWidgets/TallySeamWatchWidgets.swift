import SwiftUI
import WidgetKit

// TallySeam's complications for Apple Watch faces and the Smart Stack. The widgets are the same as on iPhone
// (SharedUI/GlanceWidgets.swift) and read the glance the watch app keeps in the watch's own App Group container, with the
// same privacy rules applied again on reading. Embedded in the watch app (docs/WATCH_SETUP.md).

@main
struct TallySeamWatchWidgetBundle: WidgetBundle {
    var body: some Widget {
        DailyAllowanceWidget()
        TallyRingsWidget()
    }
}
