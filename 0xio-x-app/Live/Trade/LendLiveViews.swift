import ActivityKit
import SwiftUI
import WidgetKit
import XKit

struct LendActivityLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: LendActivity.self) { ctx in
            LendLock(s: ctx.state)
                .activityBackgroundTint(T.dark)
                .activitySystemActionForegroundColor(L.paper)
                .widgetURL(LendLink.url(ctx.state))
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { LendExpanded(s: s) }
            } compactLeading: {
                LendCompactLeading(s: s)
            } compactTrailing: {
                LendCompactTrailing(s: s)
            } minimal: {
                LendMinimal(s: s)
            }
            .widgetURL(LendLink.url(s))
            .keylineTint(s.isLow ? T.red : T.up)
        }
    }
}

enum LendLink {
    static func url(_ s: LendLiveState) -> URL { T.url("lend", s.isLow && !s.job ? "repay/" + (s.liq?.symbol ?? s.symbol) : "") }
}

struct LendCompactLeading: View {
    let s: LendLiveState
    var body: some View {
        Group {
            if s.isLow {
                Text("Repay").font(.system(size: 14, weight: .bold)).foregroundStyle(T.risk)
            } else {
                Text(Format.percent(s.netAPY)).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(s.netAPY < 0 ? T.risk : T.up)
            }
        }
        .lineLimit(1).minimumScaleFactor(0.8)
        .frame(width: 62, alignment: .leading)
    }
}

struct LendCompactTrailing: View {
    let s: LendLiveState
    var body: some View {
        Pill(text: T.health(s.health), fill: s.isLow ? T.red : L.paper.opacity(0.14)).frame(width: 56, alignment: .trailing)
    }
}

struct LendMinimal: View {
    let s: LendLiveState
    var body: some View {
        if s.isLow {
            Text(Format.group(s.health ?? 0, digits: 1)).font(.system(size: 11, weight: .heavy)).monospacedDigit().foregroundStyle(T.risk).lineLimit(1).minimumScaleFactor(0.7)
        } else {
            Text((s.netAPY < 0 ? "-" : "+") + Format.group(abs(s.netAPY) * 100, digits: 1)).font(.system(size: 11, weight: .heavy)).monospacedDigit().foregroundStyle(s.netAPY < 0 ? T.risk : T.up).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}

struct LendSteps: View {
    let step: TxStep
    var dark = true
    var body: some View {
        let done = step == .confirmed ? 3 : step == .failed ? 2 : step.rawValue
        StepRow(names: ["Signed", "Sent", step == .confirmed ? "Confirmed" : "Confirming"], done: min(3, done), bad: step == .failed ? 2 : nil, dark: dark)
    }
}

struct LendExpanded: View {
    let s: LendLiveState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if s.job {
                HStack(spacing: 8) {
                    AssetLogo(symbol: s.symbol, size: 22)
                    Text(s.title).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    if s.step == .confirmed || s.step == .failed { EmptyView() } else { LoadDots() }
                }
                .frame(height: 30)
                LendSteps(step: s.step)
                HStack(spacing: 14) {
                    Pair(label: s.rateLabel, value: Format.apy(s.rate), color: s.rateLabel.hasPrefix("Earn") ? T.up : nil)
                    if let h = s.healthAfter { Pair(label: "Health after", value: T.health(h)) }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 8) {
                    Text("Earning " + Format.apy(s.netAPY)).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1)
                    Spacer(minLength: 8)
                    Text("Health " + T.health(s.health)).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(s.isLow ? T.risk : T.value).lineLimit(1).fixedSize()
                }
                .frame(height: 30)
                LiveDots(count: 30, lit: LiveDots.lit(LendLive.dial(s.health), 30), on: L.paper, off: L.paper.opacity(0.18))
                if let l = s.liq {
                    HStack(spacing: 14) {
                        Pair(label: "Liquidation at " + l.symbol, value: Format.price(l.price))
                        Pair(label: l.symbol + " now", value: Format.price(l.now))
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 6)
    }
}

struct LendLock: View {
    let s: LendLiveState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if s.job {
                HStack(spacing: 10) {
                    AssetLogo(symbol: s.symbol, size: 30)
                    Text(s.title).font(.system(size: 15, weight: .bold)).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 8)
                    Text(s.step == .confirmed ? "Confirmed" : s.step == .failed ? "Not sent" : "Confirming").font(.system(size: 13, weight: .bold))
                        .foregroundStyle(s.step == .failed ? T.risk : T.label).lineLimit(1).fixedSize()
                }
                .frame(height: 30)
                LendSteps(step: s.step)
                HStack(spacing: 16) {
                    Pair(label: s.rateLabel, value: Format.apy(s.rate))
                    if let h = s.healthAfter { Pair(label: "Health after", value: T.health(h)) }
                    Spacer(minLength: 0)
                }
            } else {
                HStack(spacing: 10) {
                    Dial(fraction: LendLive.dial(s.health), text: T.health(s.health), size: 44, font: 13)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Health " + T.health(s.health)).font(.system(size: 15, weight: .bold)).lineLimit(1)
                        if let l = s.liq {
                            Text("Liquidation if " + l.symbol + " reaches " + Format.price(l.price)).font(.system(size: 13)).foregroundStyle(T.label).lineLimit(1).minimumScaleFactor(0.85)
                        }
                    }
                    Spacer(minLength: 0)
                }
                LiveDots(count: 20, lit: LiveDots.lit(LendLive.dial(s.health), 20), on: L.paper, off: L.paper.opacity(0.18))
                HStack(spacing: 12) {
                    if let l = s.liq {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 14) {
                                Pair(label: l.symbol + " now", value: Format.price(l.now))
                                Pair(label: "Room", value: (l.price < l.now ? "-" : "+") + Format.group(l.room * 100, digits: 1) + "%")
                            }
                            Pair(label: "Room", value: (l.price < l.now ? "-" : "+") + Format.group(l.room * 100, digits: 1) + "%")
                        }
                    }
                    Spacer(minLength: 0)
                    Link(destination: LendLink.url(s)) {
                        Text("Repay").font(.system(size: 14, weight: .heavy)).foregroundStyle(L.ink).padding(.horizontal, 14).frame(height: 32).background(L.paper, in: Capsule())
                    }
                }
            }
        }
        .foregroundStyle(L.paper)
        .padding(.horizontal, 16).padding(.vertical, 14)
    }
}

struct LendSmall: View {
    let snap: LendSnap?
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                LiveTile(size: 20, radius: 5)
                Text("Earned today").font(.system(size: 13, weight: .bold)).lineLimit(1)
            }
            .frame(height: 20)
            Text(Format.signedUSD4(LendLive.earnedToday(perDay: snap?.perDay ?? 0, now: now)))
                .font(.system(size: 26, weight: .heavy)).monospacedDigit().tracking(-0.6).foregroundStyle((snap?.perDay ?? 0) < 0 ? T.risk : T.up).lineLimit(1).minimumScaleFactor(0.6)
                .frame(height: 30)
            Spacer(minLength: 0)
            row("Net APY", Format.percent(snap?.netAPY ?? 0))
            row("Health", T.health(snap?.health))
        }
        .foregroundStyle(L.paper)
    }

    func row(_ k: String, _ v: String) -> some View {
        HStack {
            Text(k).foregroundStyle(T.label)
            Spacer(minLength: 4)
            Text(v).monospacedDigit().fixedSize()
        }
        .font(.system(size: 12, weight: .bold)).lineLimit(1)
    }
}

struct LendMedium: View {
    let snap: LendSnap?
    let now: Date
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                LiveTile(size: 20, radius: 5)
                Text("Lend").font(.system(size: 13, weight: .bold))
                Spacer(minLength: 6)
                Text("Health " + T.health(snap?.health)).font(.system(size: 13, weight: .bold)).monospacedDigit().foregroundStyle(T.label).fixedSize()
            }
            .frame(height: 20)
            VStack(spacing: 6) {
                ForEach(Array((snap?.rows ?? []).prefix(2).enumerated()), id: \.offset) { _, r in
                    HStack(spacing: 8) {
                        AssetLogo(symbol: r.symbol, size: 26)
                        Text(r.borrowed ? "Borrowed" : "Supplied").foregroundStyle(T.label).lineLimit(1).layoutPriority(-1)
                        Text(Format.usd(r.value)).fontWeight(.heavy).monospacedDigit().lineLimit(1).fixedSize()
                        Spacer(minLength: 4)
                        Text((r.borrowed ? "-" : "+") + Format.apy(r.apy)).fontWeight(.heavy).monospacedDigit().foregroundStyle(r.borrowed ? L.paper : T.up).fixedSize()
                    }
                    .font(.system(size: 13))
                    .frame(height: 30)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
            HStack {
                Text("Earned today").foregroundStyle(T.label)
                Spacer()
                Text(Format.signedUSD(LendLive.earnedToday(perDay: snap?.perDay ?? 0, now: now))).monospacedDigit().foregroundStyle((snap?.perDay ?? 0) < 0 ? T.risk : T.up)
            }
            .font(.system(size: 13, weight: .bold)).lineLimit(1)
        }
        .foregroundStyle(L.paper)
    }
}

struct LendRect: View {
    let snap: LendSnap?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Health " + T.health(snap?.health)).font(.system(size: 15, weight: .heavy)).monospacedDigit().lineLimit(1)
            LiveDots(count: 14, lit: LiveDots.lit(LendLive.dial(snap?.health), 14), on: .white, off: .white.opacity(0.3), height: 6)
            Text("Net " + Format.percent(snap?.netAPY ?? 0)).font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).opacity(0.9)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct LendCircle: View {
    let snap: LendSnap?
    var body: some View {
        ZStack {
            DotRing(fraction: LendLive.dial(snap?.health), count: 24, on: .white, off: .white.opacity(0.3), dot: 3)
            Text(T.health(snap?.health)).font(.system(size: 15, weight: .heavy)).monospacedDigit().minimumScaleFactor(0.6).padding(.horizontal, 8)
        }
    }
}
