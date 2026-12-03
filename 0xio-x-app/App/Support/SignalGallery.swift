#if DEBUG
import SwiftUI
import XKit

enum SignalDemo {
    static let board = try? SignalParse.odds(Data(SignalSamples.odds.utf8))
    static let flowBoard = try? SignalParse.flow(Data(SignalSamples.flow.utf8))
    static let crowdBoard = try? SignalParse.crowding(Data(SignalSamples.crowding.utf8))
    static let moodBoard = try? SignalParse.mood(Data(SignalSamples.mood.utf8))

    static func follow(_ level: String) -> OddsFollow {
        switch level {
        case "hi": OddsFollow(asset: "SOL", leverage: 25, side: .long)
        case "md": OddsFollow(asset: "SOL", leverage: 20, side: .long)
        default: OddsFollow(asset: "SOL", leverage: 10, side: .long)
        }
    }

    static func odds(_ f: OddsFollow) -> OddsState? { board?.assets[f.asset].flatMap { OddsState.of($0, leverage: f.leverage, asOf: board?.asOfSeconds ?? 0) } }

    static func risk(_ level: String) -> LiveRisk {
        let liq = ["hi": 70.4, "md": 68.9][level] ?? 67.4225, mark = 72.2
        let r = LiveRisk(title: "SOL-PERP 10x long", mark: mark, liquidation: liq, entry: 74.5, distance: PerpMath.distance(side: .long, mark: mark, liquidation: liq))
        return r.with(sigma: 0.0367, funding8hPct: 0.0012, side: .long, notional: 5000, thresholds: .standard, asOf: board?.asOfSeconds ?? 0)
    }

    static var flow: FlowState {
        FlowState(symbol: "SOL", mint: "So11111111111111111111111111111111111111112", kind: "token", direction: "in", spike: true, netM15: 75_978, netH1: 42_012, buyH1: 1_650_461, sellH1: 1_267_798, totalNetH1: 130_200, asOf: board?.asOfSeconds ?? 0)
    }

    static var crowd: CrowdingState {
        CrowdingState(score: 62, read: "leverage_short", label: "Crowded short", oiChange24h: 12.4, funding8h: 0.0012, priceChange24h: -2.02, asOf: board?.asOfSeconds ?? 0)
    }

    @MainActor static func startLive(_ kind: String, level: String) async {
        switch kind {
        case "live-odds", "live-position": break
        case "live-flow":
            _ = Islands.request(FlowActivity(network: "solana"), flow, channel: nil)
        case "live-crowding":
            _ = Islands.request(CrowdingActivity(asset: "SOL"), crowd, channel: nil)
        default: return
        }
        guard DebugScene.arg("-XLiveAlert") != nil else { return }
        try? await Task.sleep(for: .seconds(Double(DebugScene.arg("-XLiveAlert") ?? "8") ?? 8))
        let alert = ("Live", "Alert")
        switch kind {
        case "live-odds": if let s = odds(follow(level)) { _ = await Islands.update(OddsActivity.self, where: { _ in true }, s, alert: alert) }
        case "live-position": break
        case "live-flow": _ = await Islands.update(FlowActivity.self, where: { _ in true }, flow, alert: alert)
        default: _ = await Islands.update(CrowdingActivity.self, where: { _ in true }, crowd, alert: alert)
        }
    }
}

struct SignalGallery: View {
    let kind: String
    @Environment(AppModel.self) private var model
    var body: some View {
        GeometryReader { g in
            ScrollView {
                VStack(spacing: 18) {
                    switch kind {
                    case "widgets": widgets(g.size.width)
                    case "islands": islands(g.size.width)
                    case "islands-alerts": alerts(g.size.width)
                    case "mood": mood(g.size.width)
                    case "stocks": stocks(g.size.width)
                    default: lock(g.size.width)
                    }
                }
                .padding(.vertical, 24)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
        }
        .background(kind == "widgets" || kind == "mood" || kind == "stocks" ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xD9D6CD), Color(hex: 0xBFBCB3)], startPoint: .top, endPoint: .bottom)) : AnyShapeStyle(kind.hasPrefix("islands") ? X.paper : Color(hex: 0x1A1917)))
        .ignoresSafeArea(edges: .bottom)
    }

    func sizes(_ w: CGFloat) -> (s: CGFloat, m: CGFloat, l: CGFloat) { w >= 430 ? (170, 364, 382) : w >= 393 ? (158, 338, 354) : (148, 321, 324) }

    func widget<C: View>(_ w: CGFloat, _ h: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        c().padding(16).frame(width: w, height: h, alignment: .topLeading).background(S.card, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder func widgets(_ width: CGFloat) -> some View {
        let z = sizes(width), st = SignalSettings(), sol = SignalDemo.board?.assets["SOL"]
        HStack(spacing: z.m - 2 * z.s) {
            widget(z.s, z.s) { OddsWidgetView(asset: "SOL", leverage: 20, side: .both, data: sol, thresholds: st.thresholds) }
            widget(z.s, z.s) { CrowdingSmallView(asset: "SOL", crowd: SignalDemo.crowdBoard?.assets["SOL"]) }
        }
        widget(z.m, z.s) { CrowdingMediumView(assets: ["BTC", "ETH", "SOL"], board: SignalDemo.crowdBoard) }
        widget(z.m, z.l) {
            GeometryReader { g in FlowWidgetView(board: SignalDemo.flowBoard, window: .h1, scope: .all, rows: min(8, Int((g.size.height - 76) / 28))) }
        }
        widget(z.m, z.s) { FlowWidgetView(board: SignalDemo.flowBoard, window: .h1, scope: .all, rows: 3, hero: false) }
        HStack(spacing: 10) {
            ForEach(["lo", "hi"], id: \.self) { l in
                let f = SignalDemo.follow(l), r = sol?.result(leverage: f.leverage, side: .long)
                OddsLockWidget(title: f.label, odds: r?.odds ?? 0, level: r?.level ?? .lo, away: r?.away ?? 0)
                    .foregroundStyle(.white).padding(.horizontal, 10).padding(.vertical, 8)
                    .frame(width: 172, height: 76).background(Color.black.opacity(0.55), in: RoundedRectangle(cornerRadius: 18))
            }
        }
    }

    @ViewBuilder func mood(_ width: CGFloat) -> some View {
        let z = sizes(width), b = SignalDemo.moodBoard
        HStack(spacing: z.m - 2 * z.s) {
            widget(z.s, z.s) { MoodWidgetBody(kind: .small, board: b) }
            MoodTileCard(title: "Crypto mood", value: b?.value, start: b?.yesterday).frame(width: z.s)
        }
        widget(z.m, z.s) { MoodWidgetBody(kind: .medium, board: b) }
        HStack(spacing: 10) {
            MoodWidgetBody(kind: .circular, board: b).frame(width: 64, height: 64).padding(4).background(Color.white.opacity(0.14), in: Circle())
            MoodWidgetBody(kind: .rectangular, board: b).padding(.horizontal, 10).padding(.vertical, 6).frame(width: 172, height: 76)
                .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 18))
        }
        .padding(14).background(Color(hex: 0x1A1917), in: RoundedRectangle(cornerRadius: 24))
        HStack(spacing: 12) {
            MoodArc(value: Double(b?.value ?? 0), dots: 11, dot: 9, dark: true).frame(width: 30)
            Text("Mood entered " + MoodMath.word(b?.value ?? 0).lowercased()).font(.x(15, .bold)).foregroundStyle(X.paper).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            Text(String(b?.value ?? 0)).font(.x(15, .bold)).foregroundStyle(X.islandValue).monospacedDigit().fixedSize()
        }
        .padding(.horizontal, 18).frame(width: width - 24, height: 64).background(Color.black, in: RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    @ViewBuilder func stocks(_ width: CGFloat) -> some View {
        let z = sizes(width), m = model.stocksMood
        HStack(spacing: z.m - 2 * z.s) {
            widget(z.s, z.s) { MoodWidgetBody(kind: .small, board: model.signals.mood) }
            widget(z.s, z.s) { StocksWidgetBody(medium: false, mood: m) }
        }
        widget(z.m, z.s) { StocksWidgetBody(medium: true, mood: m) }
        widget(z.m, z.s) { StocksWidgetBody(medium: true, mood: m, moves: true) }
    }

    func compact<A: View, B: View>(@ViewBuilder _ a: () -> A, @ViewBuilder _ b: () -> B) -> some View {
        HStack(spacing: 0) {
            a().frame(width: 62, alignment: .leading).padding(.leading, 8)
            Color(white: 0.16).frame(width: 126, height: 37)
            b().frame(width: 62, alignment: .trailing).padding(.trailing, 8)
        }
        .frame(height: 37)
        .background(Color.black, in: Capsule())
    }

    func limit<C: View>(_ c: C) -> some View {
        c.frame(height: 160, alignment: .top)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.yellow).frame(height: 1) }
    }

    func expanded<T: View, B: View>(@ViewBuilder top: () -> T, @ViewBuilder bottom: () -> B) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Color.clear.frame(height: 37)
            top()
            bottom()
        }
        .padding(.horizontal, 18).padding(.bottom, 14)
        .frame(width: 371, height: 160, alignment: .top)
        .background(Color.black, in: RoundedRectangle(cornerRadius: 44, style: .continuous))
        .overlay(alignment: .top) { Capsule().fill(Color(white: 0.16)).frame(width: 126, height: 37).padding(.top, 11) }
    }

    @ViewBuilder func islands(_ width: CGFloat) -> some View {
        ForEach(["lo", "md", "hi"], id: \.self) { l in
            let f = SignalDemo.follow(l)
            if let s = SignalDemo.odds(f) {
                let lv = OddsLevel(s.long.level)
                HStack(spacing: 8) {
                    compact { OddsCompactLeading(asset: "SOL", text: "\(f.leverage)x") } _: { OddsCompactTrailing(odds: s.long.odds, level: lv) }
                    OddsMinimal(level: lv).frame(width: 37, height: 37).background(Color.black, in: Circle())
                }
            }
        }
        ForEach(["lo", "md", "hi"], id: \.self) { l in
            let f = SignalDemo.follow(l)
            if let s = SignalDemo.odds(f) {
                expanded { IslandTitle(key: "SOL", title: "Liq odds 24h") } bottom: {
                    OddsIslandBody(asset: "SOL", state: s, leverage: f.leverage, side: .long, thresholds: .standard)
                }
            }
        }
        ForEach(["lo", "md", "hi"], id: \.self) { l in
            let r = SignalDemo.risk(l), lv = OddsLevel(r.level)
            compact { OddsCompactLeading(asset: "SOL", text: "10x") } _: { OddsCompactTrailing(odds: r.odds ?? 0, level: lv) }
        }
    }

    @ViewBuilder func alerts(_ width: CGFloat) -> some View {
        ForEach(["md", "hi"], id: \.self) { l in
            let r = SignalDemo.risk(l)
            compact { OddsCompactLeading(asset: "SOL", text: "10x") } _: { OddsCompactTrailing(odds: r.odds ?? 0, level: OddsLevel(r.level)) }
            expanded { IslandTitle(key: "SOL", title: r.title.replacingOccurrences(of: "-PERP", with: "")) } bottom: { PositionOddsBody(symbol: "SOL", s: r) }
        }
        let f = SignalDemo.flow, c = SignalDemo.crowd
        let big = FlowState(symbol: "BRK.B", mint: f.mint, kind: "stock", direction: "out", spike: true, netM15: -1_250_000, netH1: -12_500_000, buyH1: 0, sellH1: 0, totalNetH1: -125_000_000, asOf: f.asOf)
        ForEach([f, big], id: \.symbol) { x in
            compact { OddsCompactLeading(asset: x.mint, text: x.symbol) } _: { Text(FlowMath.short(x.netM15)).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(x.netM15 < 0 ? S.pink : S.islandUp).lineLimit(1).fixedSize() }
            expanded { IslandTitle(key: x.mint, title: x.symbol + (x.netM15 < 0 ? " net sell spike" : " net buy spike")) } bottom: { FlowAlertBody(s: x) }
        }
        compact { OddsCompactLeading(asset: "SOL", text: "Lev") } _: { Text(String(c.score)).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(.white).lineLimit(1).fixedSize() }
        expanded { IslandTitle(key: "SOL", title: "SOL turned leverage-led") } bottom: { CrowdingAlertBody(s: c) }
        let r = SignalDemo.risk("lo")
        expanded {
            HStack(spacing: 6) {
                LiveTile(size: 20, radius: 5)
                Text(r.title).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1)
            }
            .frame(maxWidth: .infinity).frame(height: 22)
        } bottom: { ExpandedBottom(s: r, margin: URL(string: "oxiox://position/SOL")!) }
    }

    func banner<C: View>(_ width: CGFloat, red: Bool = false, @ViewBuilder _ c: () -> C) -> some View {
        limit(c().frame(width: min(width - 22, 361), alignment: .leading)
            .background(red ? S.red : S.banner, in: RoundedRectangle(cornerRadius: 24, style: .continuous)))
    }

    @ViewBuilder func lock(_ width: CGFloat) -> some View {
        ForEach(["lo", "hi"], id: \.self) { l in
            let f = SignalDemo.follow(l)
            if let s = SignalDemo.odds(f) {
                banner(width, red: OddsLevel(s.long.level) == .hi) { OddsBanner(a: OddsLink(asset: "SOL", leverage: f.leverage, side: .long), state: s, thresholds: .standard) }
            }
        }
        ForEach(["md", "hi"], id: \.self) { l in
            let r = SignalDemo.risk(l)
            banner(width, red: OddsLevel(r.level) == .hi) {
                VStack(alignment: .leading, spacing: 8) {
                    SignalTitle(key: "SOL", title: r.title.replacingOccurrences(of: "-PERP", with: ""))
                    PositionOddsBody(symbol: "SOL", s: r)
                    LiveCredit(hi: OddsLevel(r.level) == .hi)
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
            }
        }
        banner(width) {
            VStack(alignment: .leading, spacing: 8) {
                SignalTitle(key: SignalDemo.flow.mint, title: "SOL net buy spike")
                FlowAlertBody(s: SignalDemo.flow)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
        banner(width) {
            VStack(alignment: .leading, spacing: 8) {
                SignalTitle(key: "SOL", title: "SOL turned leverage-led")
                CrowdingAlertBody(s: SignalDemo.crowd)
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
    }
}
#endif
