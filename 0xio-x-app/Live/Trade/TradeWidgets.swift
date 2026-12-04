import SwiftUI
import WidgetKit
import XKit

struct TradeEntry: TimelineEntry {
    let date: Date
    let snap: LiveSnapshot?
}

struct TradeTimeline: TimelineProvider {
    static var snap: LiveSnapshot? { LiveSnapshotStore(suite: WidgetEnv.value("XAppGroup")).active() }

    func placeholder(in context: Context) -> TradeEntry { TradeEntry(date: Date(), snap: nil) }
    func getSnapshot(in context: Context, completion: @escaping (TradeEntry) -> Void) { completion(TradeEntry(date: Date(), snap: Self.snap)) }

    func getTimeline(in context: Context, completion: @escaping (Timeline<TradeEntry>) -> Void) {
        let now = Date(), s = Self.snap
        let entries = (0..<8).map { TradeEntry(date: now.addingTimeInterval(Double($0) * 900), snap: s) }
        completion(Timeline(entries: entries, policy: .atEnd))
    }
}

struct LendWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "x.lend", provider: TradeTimeline()) { e in LendWidgetView(e: e) }
            .configurationDisplayName("Lend")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

struct LendWidgetView: View {
    let e: TradeEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let l = e.snap?.lend
        switch family {
        case .accessoryRectangular: LendRect(snap: l).containerBackground(for: .widget) { AccessoryWidgetBackground() }.widgetURL(T.url("lend"))
        case .accessoryCircular: LendCircle(snap: l).containerBackground(for: .widget) { AccessoryWidgetBackground() }.widgetURL(T.url("lend"))
        case .systemMedium: LendMedium(snap: l, now: e.date).containerBackground(T.widgetDark, for: .widget).widgetURL(T.url("lend"))
        default: LendSmall(snap: l, now: e.date).containerBackground(T.widgetDark, for: .widget).widgetURL(T.url("lend"))
        }
    }
}

struct PerpWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "x.perps", provider: TradeTimeline()) { e in PerpWidgetView(e: e) }
            .configurationDisplayName("Positions")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
    }
}

struct PerpWidgetView: View {
    let e: TradeEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let rows = e.snap?.perps ?? [], top = e.snap?.nearest, link = T.url("position", top?.symbol ?? "")
        switch family {
        case .accessoryRectangular: PerpRect(row: top, amounts: e.snap?.amounts ?? false).containerBackground(for: .widget) { AccessoryWidgetBackground() }.widgetURL(link)
        case .accessoryCircular: PerpCircle(row: top).containerBackground(for: .widget) { AccessoryWidgetBackground() }.widgetURL(link)
        case .systemMedium: PerpMedium(rows: rows.sorted { $0.distance < $1.distance }).containerBackground(S.card, for: .widget).widgetURL(link)
        default: PerpSmall(row: top).containerBackground(S.card, for: .widget).widgetURL(link)
        }
    }
}

struct PredictWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "x.predict", provider: TradeTimeline()) { e in PredictWidgetView(e: e) }
            .configurationDisplayName("Predict")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular, .accessoryCircular])
            .contentMarginsDisabled()
    }
}

struct PredictWidgetView: View {
    let e: TradeEntry
    @Environment(\.widgetFamily) private var family
    var body: some View {
        let end = e.snap?.ending, link = T.url("predict", end?.id ?? "")
        switch family {
        case .accessoryRectangular: PredictRect(row: end).containerBackground(for: .widget) { AccessoryWidgetBackground() }.widgetURL(link)
        case .accessoryCircular: PredictCircle(row: end).containerBackground(for: .widget) { AccessoryWidgetBackground() }.widgetURL(link)
        case .systemMedium: PredictMedium(rows: e.snap?.predict ?? []).padding(14).containerBackground(T.widgetDark, for: .widget).widgetURL(T.url("predict"))
        default: PredictSmall(row: end).containerBackground(T.widgetDark, for: .widget).widgetURL(link)
        }
    }
}
