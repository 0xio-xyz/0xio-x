import SwiftUI
import WidgetKit

@main
struct XLiveBundle: WidgetBundle {
    var body: some Widget {
        PositionLive()
        LendActivityLive()
        KeeperLive()
        PredictActivityLive()
        OddsLive()
        CrowdingLive()
        FlowLive()
        ReadingLive()
        OddsWidget()
        FlowWidget()
        CrowdingWidget()
        MoodWidget()
        StocksWidget()
        LendWidget()
        PerpWidget()
        PredictWidget()
    }
}
