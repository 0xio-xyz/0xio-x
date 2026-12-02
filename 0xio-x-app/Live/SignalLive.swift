import ActivityKit
import SwiftUI
import WidgetKit
import XKit

enum SignalEnv {
    static var thresholds: OddsThresholds { SignalStore(suite: SignalLogos.group).activeSettings().thresholds }
    static var spikeUSD: Double { Double(SignalStore(suite: SignalLogos.group).activeSettings().spikeUSD) }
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
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        Coin(key: a.asset, size: 22)
                        Text("Liq odds 24h").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                    }
                    .frame(height: 28).padding(.leading, 6)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    OddsTabs(asset: a.asset, link: a.link.tab).frame(height: 28).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        OddsGrid(state: ctx.state, leverage: a.leverage, side: side, thresholds: SignalEnv.thresholds, island: lv, link: a.link.cell)
                        OddsFooter(asset: a.asset, state: ctx.state, leverage: a.leverage, side: side, island: lv)
                    }
                    .padding(.horizontal, lv == .hi ? 12 : 4).padding(.vertical, lv == .hi ? 8 : 0)
                    .background { if lv == .hi { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(S.red) } }
                }
            } compactLeading: {
                OddsCompactLeading(asset: a.asset, text: "\(a.leverage)x \(a.side)")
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
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        Coin(key: a, size: 22)
                        Text(a + (s.leverageLed ? " turned leverage-led" : " leverage")).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                    }
                    .frame(height: 28).padding(.leading, 6)
                    .dynamicIsland(verticalPlacement: .belowIfTooWide)
                }
                DynamicIslandExpandedRegion(.bottom) { CrowdingAlertBody(s: s).padding(.horizontal, 4) }
            } compactLeading: {
                OddsCompactLeading(asset: a, text: "Lev")
            } compactTrailing: {
                Text(String(s.score)).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(.white).fixedSize()
            } minimal: {
                Text(String(s.score)).font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(.white)
            }
            .keylineTint(.white)
        }
    }
}

struct FlowLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: FlowActivity.self) { ctx in
            VStack(alignment: .leading, spacing: 8) {
                SignalTitle(key: ctx.state.mint, title: ctx.state.symbol + (ctx.state.netM15 < 0 ? " net sell spike" : " net buy spike"))
                FlowAlertBody(s: ctx.state, spikeUSD: SignalEnv.spikeUSD)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
            .activityBackgroundTint(S.banner)
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 8) {
                        Coin(key: s.mint, size: 22)
                        Text(s.symbol + (s.netM15 < 0 ? " net sell spike" : " net buy spike")).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                    }
                    .frame(height: 28).padding(.leading, 6)
                    .dynamicIsland(verticalPlacement: .belowIfTooWide)
                }
                DynamicIslandExpandedRegion(.bottom) { FlowAlertBody(s: s, spikeUSD: SignalEnv.spikeUSD).padding(.horizontal, 4) }
            } compactLeading: {
                OddsCompactLeading(asset: s.mint, text: s.symbol)
            } compactTrailing: {
                Text(FlowMath.short(s.netM15)).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(s.netM15 < 0 ? S.pink : S.islandUp).fixedSize()
            } minimal: {
                Coin(key: s.mint, size: 22)
            }
            .keylineTint(.white)
        }
    }
}
