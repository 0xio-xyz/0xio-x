#if DEBUG
import ActivityKit
import SwiftUI
import XKit

enum TradeDemo {
    static let sol = 67.7838
    static let t = Int(Date().timeIntervalSince1970)
    static let predictID = "1hT4RUt8n2sawvHii5oKb1w2CuiYghenc5saioTFpHo"
    static let franceID = "8MYrCu6FnqTCW1UPxStJjEMmqQB8ATnoRq9bKqh7wJaw"
    static let hackID = "8zHWRgXmACoNMpxk3wpEN64uyY69umsnqer26aghSQr6"

    static var lend: LendSnap {
        LendSnap(health: 899.73 / (5 * sol), netAPY: (999.70 * 0.03765 - 5 * sol * 0.04372) / 999.70, perDay: (999.70 * 0.03765 - 5 * sol * 0.04372) / 365,
                 rows: [LendRow(symbol: "USDC", borrowed: false, value: 999.70, apy: 0.03765), LendRow(symbol: "SOL", borrowed: true, value: 5 * sol, apy: 0.04372)], liq: nil)
    }

    static func lendState(_ kind: String) -> LendLiveState {
        let l = lend
        switch kind {
        case "low":
            return LendLiveState(job: false, symbol: "SOL", health: 899.73 / (12 * sol), netAPY: l.netAPY, liq: LendLiq(symbol: "SOL", price: 899.73 / 12, now: sol), low: 1.2, amounts: true, asOf: t)
        case "job":
            return LendLiveState(job: true, verb: "Borrow", amount: 2, symbol: "SOL", step: .confirming, rateLabel: "Borrow APY", rate: 0.04372, healthAfter: 899.73 / (7 * sol),
                                 health: l.health, netAPY: l.netAPY, low: 1.2, amounts: true, asOf: t)
        case "deposit":
            return LendLiveState(job: true, verb: "Deposit", amount: 250, symbol: "USDC", step: .confirming, rateLabel: "Earn APY", rate: 0.03765, healthAfter: 1124.73 / (5 * sol),
                                 health: l.health, netAPY: l.netAPY, low: 1.2, amounts: true, asOf: t)
        default:
            return LendLiveState(job: false, symbol: "USDC", health: l.health, netAPY: l.netAPY, low: 1.2, amounts: true, asOf: t)
        }
    }

    static var perp: PerpRow {
        let entry = 66.10, size = 1000.0, col = 50.0, liq = entry * (1 - (col - size * 0.0006) / size)
        return PerpRow(id: "jupiter:demo:sol", symbol: "SOL", side: .long, leverage: 20, pnl: size * (sol / entry - 1), roe: size * (sol / entry - 1) / col, mark: sol, entry: entry,
                       liq: liq, distance: (sol - liq) / sol, tp: 72, sl: 64)
    }

    static func risk(_ risky: Bool) -> LiveRisk {
        let p = perp, liq = risky ? sol * (1 - 0.021) : p.liq
        return LiveRisk(title: "SOL-PERP 20x long", mark: sol, liquidation: liq, entry: p.entry, distance: (sol - liq) / sol, pnl: p.pnl, roe: p.roe, tp: 72, sl: 64, warn: 0.05, amounts: true)
    }

    static func keeper(_ step: KeeperStep) -> KeeperLiveState {
        KeeperLiveState(title: "Open SOL 20x long", symbol: "SOL", step: step, size: 1000, collateral: 50, maxPrice: 66.43, amounts: true, asOf: t)
    }

    static func predict(_ phase: PredictLivePhase) -> PredictLiveState {
        switch phase {
        case .won, .lost:
            return PredictLiveState(name: "Will France Score First ?", chance: 1, side: .yes, shares: 4.7, value: 4.7, endTS: Int64(t - 3600), phase: phase, winner: .yes, claim: 4.7, amounts: true, asOf: t)
        default:
            return PredictLiveState(name: "SOL +5% by Dec 4 16:00 UTC", chance: 0.3503, side: .yes, shares: 9.55, value: 9.55 * 0.3503, endTS: Int64(t + 79197), phase: phase,
                                    winner: nil, claim: 0, amounts: true, asOf: t)
        }
    }

    static var rows: [PredictRow] {
        [PredictRow(id: predictID, name: "SOL +5% by Dec 4 16:00 UTC", endTS: Int64(t + 79197), chance: 0.3503, side: .yes, shares: 9.55, value: 9.55 * 0.3503, phase: .open, claim: 0),
         PredictRow(id: franceID, name: "Will France Score First ?", endTS: Int64(t - 3600), chance: 1, side: .yes, shares: 4.7, value: 4.7, phase: .won, claim: 4.7),
         PredictRow(id: hackID, name: "Will Predict be hacked by the end of June", endTS: Int64(t - 86400), chance: 0.5, side: .yes, shares: 3.7, value: 1.85, phase: .waiting, claim: 0)]
    }

    static func snapshot(_ s: Scope) -> LiveSnapshot {
        let eth = PerpRow(id: "jupiter:demo:eth", symbol: "ETH", side: .short, leverage: 5, pnl: -4.10, roe: -0.041, mark: 3010, entry: 2985, liq: 3558, distance: 0.182)
        return LiveSnapshot(scope: s.key, asOf: t, amounts: true, levels: LiveLevels(), lend: lend, perps: [perp, eth], predict: rows)
    }

    @MainActor static func start(_ kind: String, scope s: Scope) async {
        LiveSnapshotStore(suite: LiveCenter.group).save(snapshot(s), s)
        await Islands.end(PositionActivity.self)
        await Islands.end(LendActivity.self)
        await Islands.end(KeeperActivity.self)
        await Islands.end(PredictActivity.self)
        await Islands.end(OddsActivity.self)
        await Islands.end(ReadingActivity.self)
        switch kind {
        case "live-lend": _ = Islands.request(LendActivity(scope: s.key, kind: "health"), lendState(DebugScene.arg("-XState") ?? ""), channel: nil)
        case "live-keeper": _ = Islands.request(KeeperActivity(scope: s.key, request: "demo"), keeper(DebugScene.arg("-XState") == "rej" ? .rejected : .requested), channel: nil)
        case "live-predict": _ = (Islands.request(PredictActivity(scope: s.key, market: DebugScene.arg("-XState") == "won" ? franceID : predictID),
                                                 predict(DebugScene.arg("-XState") == "won" ? .won : .open), channel: nil))
        case "live-perp": _ = Islands.request(PositionActivity(scope: s.key, position: "demo", symbol: "SOL"), risk(DebugScene.arg("-XState") == "risk"), channel: nil)
        default: break
        }
    }
}

struct TradeGallery: View {
    let kind: String

    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 14) {
                    switch kind {
                    case "trade-widgets": widgets(g.size.width)
                    case "trade-widgets2": accessories()
                    case "trade-settings": TradeAlerts().padding(.horizontal, 20)
                    case "trade-slide": VStack { Spacer(); SlideToConfirm(label: "Slide to long") {}.padding(.horizontal, 20).padding(.bottom, 24) }.background(X.sheet)
                    case "trade-lock": lock(g.size.width, page: 1)
                    case "trade-lock2": lock(g.size.width, page: 2)
                    case "trade-islands2": islands2()
                    default: islands()
                    }
                }
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .background(kind.hasPrefix("trade-islands") || kind == "trade-settings" || kind == "trade-slide" ? AnyShapeStyle(X.paper) : AnyShapeStyle(LinearGradient(colors: [Color(hex: 0x3B4250), Color(hex: 0x1D2230), Color(hex: 0x0F1117)], startPoint: .top, endPoint: .bottom)))
        .ignoresSafeArea(edges: .bottom)
    }

    func compact<A: View, B: View>(@ViewBuilder _ a: () -> A, @ViewBuilder _ b: () -> B) -> some View {
        HStack(spacing: 0) {
            a().fixedSize().padding(.leading, 8)
            Color(white: 0.16).frame(width: 126, height: 37).padding(.horizontal, 8)
            b().fixedSize().padding(.trailing, 12)
        }
        .frame(height: 37)
        .background(Color.black, in: Capsule())
    }

    func minimal<A: View>(@ViewBuilder _ a: () -> A) -> some View {
        a().frame(width: 37, height: 37).background(Color.black, in: Circle())
    }

    func expanded<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(spacing: 0) {
            Color.clear.frame(height: 44)
            c()
        }
        .padding(.horizontal, 14).padding(.bottom, 16)
        .frame(width: 371)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
        .overlay(alignment: .top) { Capsule().fill(Color(white: 0.16)).frame(width: 126, height: 37).padding(.top, 11) }
    }

    @ViewBuilder func islands() -> some View {
        let lo = TradeDemo.lendState(""), low = TradeDemo.lendState("low"), r = TradeDemo.risk(false), rr = TradeDemo.risk(true)
        HStack(spacing: 8) { compact { LendCompactLeading(s: lo) } _: { LendCompactTrailing(s: lo) }; minimal { LendMinimal(s: lo) } }
        HStack(spacing: 8) { compact { LendCompactLeading(s: low) } _: { LendCompactTrailing(s: low) }; minimal { LendMinimal(s: low) } }
        expanded { LendExpanded(s: TradeDemo.lendState("job")) }
        expanded { LendExpanded(s: lo) }
        HStack(spacing: 8) { compact { PerpLead(symbol: "SOL", text: "20x") } _: { PositionCompactTrailing(s: r) }; minimal { PositionMinimal(s: r) } }
        HStack(spacing: 8) { compact { PerpLead(symbol: "SOL", text: "20x") } _: { PositionCompactTrailing(s: rr) }; minimal { PositionMinimal(s: rr) } }
        expanded { PositionExpandedNew(s: r, symbol: "SOL") }
    }

    @ViewBuilder func islands2() -> some View {
        let po = TradeDemo.predict(.open), pw = TradeDemo.predict(.won)
        expanded { KeeperExpanded(s: TradeDemo.keeper(.requested)) }
        expanded { KeeperExpanded(s: TradeDemo.keeper(.rejected)) }
        HStack(spacing: 8) { compact { CoverArt(seed: TradeDemo.predictID, width: 22, height: 22, radius: 6) } _: { PredictCompactTrailing(s: po) }; minimal { CoverArt(seed: TradeDemo.predictID, width: 24, height: 24, round: true) } }
        HStack(spacing: 8) { compact { CoverArt(seed: TradeDemo.franceID, width: 22, height: 22, radius: 6) } _: { PredictCompactTrailing(s: pw) } }
        expanded { PredictExpanded(s: po, market: TradeDemo.predictID) }
        expanded { PredictExpanded(s: pw, market: TradeDemo.franceID) }
    }

    func banner<C: View>(_ width: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        c().frame(width: min(width - 22, 371)).background(T.dark, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder func lock(_ width: CGFloat, page: Int) -> some View {
        if page == 1 {
            banner(width) { LendLock(s: TradeDemo.lendState("job")) }
            banner(width) { LendLock(s: TradeDemo.lendState("low")) }
            banner(width) { PositionLockNew(s: TradeDemo.risk(false), symbol: "SOL") }
            banner(width) { KeeperLock(s: TradeDemo.keeper(.requested)) }
        } else {
            banner(width) { KeeperLock(s: TradeDemo.keeper(.rejected)) }
            banner(width) { PredictLock(s: TradeDemo.predict(.open), market: TradeDemo.predictID) }
            banner(width) { PredictLock(s: TradeDemo.predict(.won), market: TradeDemo.franceID) }
        }
    }

    func widget<C: View>(_ w: CGFloat, _ h: CGFloat, dark: Bool, pad: Bool = true, @ViewBuilder _ c: () -> C) -> some View {
        c().padding(pad ? 16 : 0).frame(width: w, height: h, alignment: .topLeading)
            .background { if dark { T.widgetDark } else { S.card } }
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    func accessory<C: View>(_ w: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        c().foregroundStyle(.white).padding(.horizontal, w > 80 ? 10 : 6).padding(.vertical, 8).frame(width: w, height: 76)
            .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: w > 80 ? 14 : 38, style: .continuous))
    }

    @ViewBuilder func widgets(_ width: CGFloat) -> some View {
        let z: (s: CGFloat, m: CGFloat) = width >= 430 ? (170, 364) : width >= 393 ? (158, 338) : (148, 321)
        let snap = TradeDemo.snapshot(Scope(network: "solana-mainnet", address: "demo")), now = Date()
        HStack(spacing: z.m - 2 * z.s) {
            widget(z.s, z.s, dark: true) { LendSmall(snap: snap.lend, now: now) }
            widget(z.s, z.s, dark: false) { PerpSmall(row: snap.nearest) }
        }
        widget(z.m, z.s, dark: true) { LendMedium(snap: snap.lend, now: now) }
        widget(z.m, z.s, dark: false) { PerpMedium(rows: snap.perps) }
        HStack(spacing: z.m - 2 * z.s) {
            widget(z.s, z.s, dark: true, pad: false) { PredictSmall(row: snap.ending) }
            Color.clear.frame(width: z.s, height: z.s)
        }
        widget(z.m, z.s, dark: true, pad: false) { PredictMedium(rows: snap.predict).padding(14) }
    }

    @ViewBuilder func accessories() -> some View {
        let snap = TradeDemo.snapshot(Scope(network: "solana-mainnet", address: "demo"))
        HStack(spacing: 10) { accessory(172) { LendRect(snap: snap.lend) }; accessory(76) { LendCircle(snap: snap.lend) } }
        HStack(spacing: 10) { accessory(172) { PerpRect(row: snap.nearest, amounts: true) }; accessory(76) { PerpCircle(row: snap.nearest) } }
        HStack(spacing: 10) { accessory(172) { PredictRect(row: snap.ending) }; accessory(76) { PredictCircle(row: snap.ending) } }
    }
}
#endif
