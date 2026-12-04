import ActivityKit
import SwiftUI
import WidgetKit
import XKit

enum SignalEnv {
    static var thresholds: OddsThresholds { SignalStore(suite: SignalLogos.group).activeSettings().thresholds }
}

extension OddsActivity {
    var link: OddsLink { OddsLink(asset: asset, leverage: leverage, side: Side(rawValue: side) ?? .long) }
    var sideValue: Side { Side(rawValue: side) ?? .long }
}

struct OddsLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: OddsActivity.self) { ctx in
            let lv = OddsLevel(ctx.state.side(ctx.attributes.sideValue).level)
            OddsBanner(a: ctx.attributes.link, state: ctx.state, thresholds: SignalEnv.thresholds)
                .activityBackgroundTint(lv == .hi ? S.red : S.banner)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let a = ctx.attributes, side = a.sideValue, st = ctx.state.side(side), lv = OddsLevel(st.level)
            return DynamicIsland {
                DynamicIslandExpandedRegion(.center) { IslandTitle(key: a.asset, title: "Liq odds 24h") }
                DynamicIslandExpandedRegion(.bottom) {
                    OddsIslandBody(asset: a.asset, state: ctx.state, leverage: a.leverage, side: side, thresholds: SignalEnv.thresholds).padding(.horizontal, 4)
                }
            } compactLeading: {
                OddsCompactLeading(asset: a.asset, text: "\(a.leverage)x")
            } compactTrailing: {
                OddsCompactTrailing(odds: st.odds, level: lv)
            } minimal: {
                OddsMinimal(level: lv)
            }
            .keylineTint(lv == .hi ? S.red : lv == .md ? S.pink : .white)
        }
    }
}

struct CrowdingLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CrowdingActivity.self) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                SignalTitle(key: ctx.attributes.asset, title: ctx.attributes.asset + (ctx.state.leverageLed ? " turned leverage-led" : " leverage"))
                CrowdingAlertBody(s: ctx.state)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .activityBackgroundTint(S.banner)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let a = ctx.attributes.asset, s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.center) { IslandTitle(key: a, title: a + (s.leverageLed ? " turned leverage-led" : " leverage")) }
                DynamicIslandExpandedRegion(.bottom) { CrowdingAlertBody(s: s).padding(.horizontal, 4) }
            } compactLeading: {
                OddsCompactLeading(asset: a, text: "Lev")
            } compactTrailing: {
                Text(String(s.score)).font(.ts(14, strong: true)).monospacedDigit().foregroundStyle(.white).lineLimit(1).fixedSize()
            } minimal: {
                Text(String(s.score)).font(.ts(13, strong: true)).monospacedDigit().foregroundStyle(.white).lineLimit(1).fixedSize()
            }
            .keylineTint(.white)
        }
    }
}

struct ReadingLead: View {
    let kind: String
    let state: ReadingState
    var body: some View {
        if let x = state.score {
            MoodArc(value: x, dots: 11, dot: 11, dark: true).frame(width: 26)
        } else {
            Text(kind == IslandKind.flow.rawValue ? "Flow" : IslandKind(rawValue: kind)?.name ?? "").font(.ts(13, strong: true)).foregroundStyle(.white).lineLimit(1).fixedSize()
        }
    }
}

struct ReadingValue: View {
    let state: ReadingState
    var size: CGFloat = 14
    var body: some View {
        Text(state.value).font(.ts(size, strong: true)).monospacedDigit().foregroundStyle(state.down ? S.pink : .white).lineLimit(1).fixedSize()
    }
}

struct ReadingBody: View {
    let state: ReadingState
    var body: some View {
        VStack(spacing: 6) {
            Text(state.line).font(.ts(13)).foregroundStyle(.white.opacity(0.74)).lineLimit(1).minimumScaleFactor(0.8).frame(maxWidth: .infinity)
            LiveCredit()
        }
    }
}

struct ReadingLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ReadingActivity.self) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    ReadingLead(kind: ctx.attributes.kind, state: ctx.state)
                    Text(ctx.state.title).font(.ts(15, strong: true)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 4)
                }
                .frame(height: 28)
                HeroRow(label: ctx.state.line, value: ctx.state.value, color: ctx.state.down ? S.pink : .white)
                LiveCredit()
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .activityBackgroundTint(S.banner)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let a = ctx.attributes, s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.center) {
                    Text(s.title).font(.ts(15, strong: true)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
                        .frame(maxWidth: .infinity).frame(height: 22)
                }
                DynamicIslandExpandedRegion(.bottom) { ReadingBody(state: s).padding(.horizontal, 4) }
            } compactLeading: {
                ReadingLead(kind: a.kind, state: s)
            } compactTrailing: {
                ReadingValue(state: s)
            } minimal: {
                ReadingValue(state: s, size: 13)
            }
            .keylineTint(.white)
        }
    }
}
