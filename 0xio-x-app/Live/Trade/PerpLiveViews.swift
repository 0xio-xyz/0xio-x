import ActivityKit
import SwiftUI
import WidgetKit
import XKit

struct KeeperLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: KeeperActivity.self) { ctx in
            KeeperLock(s: ctx.state)
                .activityBackgroundTint(T.dark)
                .activitySystemActionForegroundColor(L.paper)
                .widgetURL(T.url("position", ctx.state.symbol))
        } dynamicIsland: { ctx in
            let s = ctx.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) { KeeperExpanded(s: s) }
            } compactLeading: {
                PerpLead(symbol: s.symbol, text: s.title.split(separator: " ").first { $0.hasSuffix("x") }.map(String.init) ?? s.symbol)
            } compactTrailing: {
                if s.step == .rejected {
                    Pill(text: "Not filled", fill: T.red, ink: .white)
                } else if s.step == .filled {
                    Text("Filled").font(.system(size: 15, weight: .bold)).foregroundStyle(T.up).lineLimit(1).fixedSize()
                } else {
                    LoadDots()
                }
            } minimal: {
                AssetLogo(symbol: s.symbol, size: 22)
            }
            .widgetURL(T.url("position", s.symbol))
            .keylineTint(s.step == .rejected ? T.red : T.value)
        }
    }
}

struct PerpLead: View {
    let symbol: String
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            AssetLogo(symbol: symbol, size: 20)
            Text(text).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1).fixedSize()
        }
    }
}

struct KeeperSteps: View {
    let step: KeeperStep
    var dark = true
    var body: some View {
        let done = step == .filled ? 3 : step == .rejected ? 2 : step.rawValue + 1
        StepRow(names: ["Requested", "Keeper", step == .rejected ? "Rejected" : "Filled"], done: done, bad: step == .rejected ? 2 : nil, dark: dark)
    }
}

struct KeeperExpanded: View {
    let s: KeeperLiveState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AssetLogo(symbol: s.symbol, size: 22)
                Text(s.step == .rejected ? "Order not filled" : s.title).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1)
                Spacer(minLength: 8)
                if s.step == .rejected {
                    Text("Rejected").font(.system(size: 14, weight: .bold)).foregroundStyle(T.risk).fixedSize()
                } else if s.step != .filled { LoadDots() }
            }
            .frame(height: 30)
            KeeperSteps(step: s.step)
            ViewThatFits(in: .horizontal) {
                foot(collateral: true)
                foot(collateral: false)
            }
        }
        .padding(.horizontal, 6)
    }

    func foot(collateral: Bool) -> some View {
        let z: CGFloat = collateral ? 12 : 13
        return HStack(spacing: 10) {
            Pair(label: "Size", value: Format.usd(s.size, digits: s.size >= 1000 ? 0 : 2), size: z)
            if collateral { Pair(label: "Collateral", value: Format.usd(s.collateral, digits: s.collateral >= 1000 ? 0 : 2), size: z) }
            if let m = s.maxPrice { Pair(label: "Max price", value: Format.price(m), size: z) }
            Spacer(minLength: 0)
        }
    }
}

struct KeeperLock: View {
    let s: KeeperLiveState
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                AssetLogo(symbol: s.symbol, size: 30)
                Text(s.step == .rejected ? "Order not filled" : s.title).font(.system(size: 15, weight: .bold)).lineLimit(1)
                Spacer(minLength: 8)
                if s.step == .rejected {
                    Text("Rejected").font(.system(size: 13, weight: .bold)).foregroundStyle(T.risk).fixedSize()
                } else if s.step != .filled { LoadDots() }
            }
            .frame(height: 30)
            KeeperSteps(step: s.step)
            HStack(spacing: 16) {
                if s.amounts { Pair(label: "Size", value: Format.usd(s.size, digits: s.size >= 1000 ? 0 : 2)) }
                if let m = s.maxPrice { Pair(label: "Max price", value: Format.price(m)) }
                Spacer(minLength: 0)
            }
        }
        .foregroundStyle(L.paper)
        .padding(.horizontal, 16).padding(.vertical, 14)
    }
}

enum PerpText {
    static func lev(_ r: LiveRisk) -> String { r.title.split(separator: " ").first { $0.hasSuffix("x") }.map(String.init) ?? "" }
    static func pnl(_ v: Double?) -> String { Format.signedUSD(v ?? 0) }
    static func roe(_ v: Double?, digits: Int = 1) -> String { Format.percent(v ?? 0, digits: digits) }
    static func color(_ v: Double?, dark: Bool = true) -> Color { (v ?? 0) < 0 ? (dark ? T.risk : T.down) : (dark ? T.up : T.green) }
}

struct PositionCompactTrailing: View {
    let s: LiveRisk
    var body: some View {
        if s.risky {
            Pill(text: LiveRisk.percent(s.distance), fill: T.red, ink: .white)
        } else {
            Text(PerpText.pnl(s.pnl)).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(PerpText.color(s.pnl)).lineLimit(1).fixedSize()
        }
    }
}

struct PositionMinimal: View {
    let s: LiveRisk
    var body: some View {
        Text(Format.group(max(0, s.distance) * 100, digits: 0) + "%").font(.system(size: 12, weight: .heavy)).monospacedDigit()
            .foregroundStyle(s.risky ? T.risk : T.value).lineLimit(1).minimumScaleFactor(0.7)
    }
}

struct PerpMeter: View {
    let distance: Double
    var dark = true
    var cells = 20
    var height: CGFloat = 10
    var body: some View {
        let f = PerpLive.meter(distance, cells: cells)
        LiveDots(count: cells, lit: f, mark: f, on: dark ? L.paper : L.ink, off: dark ? L.paper.opacity(0.18) : L.off, markColor: dark ? T.value : L.accent, height: height)
    }
}

struct PositionExpandedNew: View {
    let s: LiveRisk
    let symbol: String
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                AssetLogo(symbol: symbol, size: 22)
                Text(s.symbolName).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1)
                Spacer(minLength: 8)
                Text(PerpText.pnl(s.pnl)).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(PerpText.color(s.pnl)).fixedSize()
            }
            .frame(height: 30)
            HStack(spacing: 14) {
                Pair(label: "Mark", value: Format.price(s.mark), size: 14)
                Pair(label: "Entry", value: Format.price(s.entry), size: 14)
                Pair(label: "ROE", value: PerpText.roe(s.roe), color: PerpText.color(s.roe), size: 14)
                Spacer(minLength: 0)
            }
            PerpMeter(distance: s.distance)
            HStack {
                Text(Format.price(s.liquidation)).foregroundStyle(T.value)
                Spacer()
                Text(LiveRisk.percent(s.distance))
                Spacer()
                Text(Format.price(s.entry))
            }
            .font(.system(size: 12, weight: .bold)).monospacedDigit().foregroundStyle(T.label).lineLimit(1)
        }
        .padding(.horizontal, 6)
    }
}

struct PositionLockNew: View {
    let s: LiveRisk
    let symbol: String
    var body: some View {
        let amounts = s.amounts ?? false
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Dial(fraction: PerpLive.ring(s.distance), text: LiveRisk.percent(s.distance), size: 52, font: 12)
                VStack(alignment: .leading, spacing: 1) {
                    Text(s.symbolName).font(.system(size: 15, weight: .bold)).lineLimit(1)
                    Text("Mark " + Format.price(s.mark) + " entry " + Format.price(s.entry)).font(.system(size: 13)).monospacedDigit().foregroundStyle(T.label).lineLimit(1).minimumScaleFactor(0.85)
                }
                .layoutPriority(-1)
                Spacer(minLength: 6)
                Text(amounts ? PerpText.pnl(s.pnl) : PerpText.roe(s.roe)).font(.system(size: 22, weight: .heavy)).monospacedDigit().tracking(-0.4)
                    .foregroundStyle(PerpText.color(s.pnl)).lineLimit(1).fixedSize()
            }
            ViewThatFits(in: .horizontal) {
                foot(true)
                foot(false)
            }
        }
        .foregroundStyle(L.paper)
        .padding(.horizontal, 16).padding(.vertical, 14)
    }

    func foot(_ all: Bool) -> some View {
        HStack(spacing: 10) {
            Pair(label: "ROE", value: PerpText.roe(s.roe), color: PerpText.color(s.roe))
            if let t = s.tp { Pair(label: "TP", value: Format.price(t)) }
            if let t = s.sl, all { Pair(label: "SL", value: Format.price(t)) }
            Pair(label: "Liq", value: Format.price(s.liquidation))
            Spacer(minLength: 0)
        }
    }
}

struct PerpSmall: View {
    let row: PerpRow?
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if let r = row { AssetLogo(symbol: r.symbol, size: 20) } else { LiveTile(size: 20, radius: 5) }
                Text(row.map { $0.symbol + " " + $0.lev } ?? "Positions").font(.system(size: 13, weight: .bold)).lineLimit(1)
            }
            .frame(height: 20)
            Text(row.map { Format.signedUSD($0.pnl) } ?? "$0").font(.system(size: 26, weight: .heavy)).monospacedDigit().tracking(-0.6)
                .foregroundStyle(PerpText.color(row?.pnl, dark: false)).lineLimit(1).minimumScaleFactor(0.6).frame(height: 30)
            HStack {
                Text("ROE").foregroundStyle(L.muted)
                Spacer()
                Text(PerpText.roe(row?.roe)).foregroundStyle(PerpText.color(row?.roe, dark: false)).monospacedDigit()
            }
            .font(.system(size: 12, weight: .bold))
            Spacer(minLength: 0)
            PerpMeter(distance: row?.distance ?? 0, dark: false, height: 8)
            HStack {
                Text("To liquidation").foregroundStyle(L.muted).lineLimit(1)
                Spacer(minLength: 4)
                Text(row.map { LiveRisk.percent($0.distance) } ?? "0%").monospacedDigit().fixedSize()
            }
            .font(.system(size: 12, weight: .bold))
        }
        .foregroundStyle(L.ink)
    }
}

struct PerpMedium: View {
    let rows: [PerpRow]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                LiveTile(size: 20, radius: 5)
                Text("Positions").font(.system(size: 13, weight: .bold))
                Spacer(minLength: 6)
                Text("\(rows.count) open").font(.system(size: 13, weight: .bold)).foregroundStyle(L.muted).fixedSize()
            }
            .frame(height: 20)
            VStack(spacing: 6) {
                ForEach(rows.prefix(3)) { r in
                    HStack(spacing: 8) {
                        AssetLogo(symbol: r.symbol, size: 26)
                        Text(r.name).fontWeight(.bold).lineLimit(1).truncationMode(.tail).layoutPriority(-1)
                        Spacer(minLength: 4)
                        Text(Format.signedUSD(r.pnl)).fontWeight(.heavy).monospacedDigit().foregroundStyle(PerpText.color(r.pnl, dark: false)).fixedSize()
                        Text(LiveRisk.percent(r.distance)).font(.system(size: 12, weight: .heavy)).monospacedDigit().fixedSize()
                            .padding(.horizontal, 7).frame(height: 22).background(r.distance < 0.05 ? T.red.opacity(0.14) : T.dpill, in: Capsule())
                            .foregroundStyle(r.distance < 0.05 ? T.down : L.ink)
                    }
                    .font(.system(size: 13))
                    .frame(height: 30)
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)
        }
        .foregroundStyle(L.ink)
    }
}

struct PerpRect: View {
    let row: PerpRow?
    let amounts: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.map { amounts ? Format.signedUSD($0.pnl) : PerpText.roe($0.roe) } ?? "$0").font(.system(size: 15, weight: .heavy)).monospacedDigit().lineLimit(1)
            Text(row?.name ?? "No open position").font(.system(size: 13, weight: .semibold)).lineLimit(1).opacity(0.9)
            Text(row.map { LiveRisk.percent($0.distance) + " to liq" } ?? " ").font(.system(size: 13, weight: .semibold)).monospacedDigit().lineLimit(1).opacity(0.9)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PerpCircle: View {
    let row: PerpRow?
    var body: some View {
        VStack(spacing: 0) {
            Text(row?.symbol ?? "Perps").font(.system(size: 11, weight: .bold)).opacity(0.85).lineLimit(1)
            Text(PerpText.roe(row?.roe, digits: 0)).font(.system(size: 15, weight: .heavy)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 4)
    }
}
