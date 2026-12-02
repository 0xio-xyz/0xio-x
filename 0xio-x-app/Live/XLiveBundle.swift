import SwiftUI
import WidgetKit

@main
struct XLiveBundle: WidgetBundle {
    var body: some Widget {
        PositionLive()
        OddsLive()
        CrowdingLive()
        FlowLive()
        OddsWidget()
        FlowWidget()
        CrowdingWidget()
        MoodWidget()
    }
}
