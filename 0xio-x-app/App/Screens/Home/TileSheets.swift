import SwiftUI
import XKit

enum FlowSpan: String, CaseIterable, Hashable {
    case m5, m15, h1, h6, h24
    var label: String { switch self { case .m5: "5m"; case .m15: "15m"; case .h1: "1h"; case .h6: "6h"; case .h24: "24h" } }
    func of(_ w: FlowWindows) -> Double { switch self { case .m5: w.m5; case .m15: w.m15; case .h1: w.h1; case .h6: w.h6; case .h24: w.h24 } }
}

struct SheetPick: Hashable {
    var leverage = 20
    var side: Side = .long
    var span: FlowSpan = .h1
    var crowd = "SOL"
    var fund = "BTC"

    init(_ st: SignalSettings) {
        leverage = OddsMath.leverages.contains(st.oddsLeverage) ? st.oddsLeverage : 20
        side = st.oddsSide == .short ? .short : .long
        span = FlowSpan(rawValue: st.flowWindow.rawValue) ?? .h1
        crowd = st.crowdAssets.last ?? "SOL"
    }

    func variants(_ t: HomeTile) -> [SheetPick] {
        func with(_ f: (inout SheetPick) -> Void) -> SheetPick { var p = self; f(&p); return p }
        switch t {
        case .odds: return OddsMath.leverages.flatMap { l in [Side.long, .short].map { s in with { $0.leverage = l; $0.side = s } } }
        case .flow: return FlowSpan.allCases.map { s in with { $0.span = s } }
        case .crowding: return SignalChannel.assets.map { a in with { $0.crowd = a } }
        case .funding: return SignalChannel.assets.map { a in with { $0.fund = a } }
        default: return [self]
        }
    }
}

enum SheetNum {
    static func g(_ n: Double, _ d: Int) -> String { Format.group(n, digits: d) }
    static func signed(_ n: Double, _ d: Int) -> String { (n > 0 ? "+" : n < 0 ? "-" : "") + g(abs(n), d) }
    static func big(_ n: Double, sign: Bool = false) -> String {
        let a = abs(n), s = (n < 0 ? "-" : sign && n > 0 ? "+" : "") + "$"
        return a >= 1e9 ? s + g(a / 1e9, 1) + "B" : a >= 1e6 ? s + g(a / 1e6, 1) + "M" : a >= 1e3 ? s + g(a / 1e3, 1) + "K" : s + g(a, 0)
    }
    static func list(_ k: [String]) -> String { k.count < 2 ? k.joined() : k.dropLast().joined(separator: ", ") + " and " + k[k.count - 1] }
}

enum SheetCell {
    case text(String), strong(String), up(String), down(String), spark([Double])
    static func move(_ m: Double, _ s: String) -> SheetCell { m > 0 ? .up(s) : .down(s) }
}

struct SheetColumn {
    var width: CGFloat?
    var trailing = true
}

struct SheetPageModel {
    var title: String
    var definition: String
    var value: String
    var label: String
    var tone: Color = X.ink
    var columns: [SheetColumn]
    var head: [String]?
    var rows: [[SheetCell]]
    var credit = true
    var ready = true
}

struct TileDetailSheet: View {
    let tile: HomeTile
    @Environment(AppModel.self) private var model
    @State private var pick: SheetPick
    @State private var content: CGFloat = 0

    init(tile: HomeTile, settings: SignalSettings) {
        self.tile = tile
        _pick = State(initialValue: SheetPick(settings))
    }

    var body: some View {
        let cap = UIScreen.main.bounds.height - IslandHost.mainTop - 2
        let fits = content <= cap
        ScrollView {
            ZStack(alignment: .top) {
                ForEach(Array(pick.variants(tile).enumerated()), id: \.offset) { _, p in
                    TilePage(tile: tile, pick: p, choose: { _ in }).hidden().accessibilityHidden(true)
                }
                TilePage(tile: tile, pick: pick) { p in withAnimation(X.fade) { pick = p } }
            }
            .padding(.horizontal, 20).padding(.top, 24).padding(.bottom, 16)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { content = $0 }
        }
        .scrollDisabled(fits)
        .scrollBounceBehavior(.basedOnSize)
        .scrollIndicators(.hidden)
        .ignoresSafeArea(.container, edges: fits ? .bottom : [])
        .presentationDetents([.height(content > 0 ? min(cap, content) : cap * 0.6)])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(X.sheet)
    }
}

struct TilePage: View {
    let tile: HomeTile
    let pick: SheetPick
    let choose: (SheetPick) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = page
        VStack(alignment: .leading, spacing: 0) {
            Text(m.title).font(.x(.title)).frame(height: 24)
            Text(m.definition).font(.x(.value, .regular)).foregroundStyle(X.muted).lineLimit(1).minimumScaleFactor(0.85).frame(height: 20)
            HStack(spacing: 12) {
                Text(m.value).font(.x(.display)).tracking(-0.6).monospacedDigit().foregroundStyle(m.tone).lineLimit(1).fixedSize()
                    .contentTransition(.numericText())
                Text(m.label).font(.x(.body, .medium)).lineSpacing(2).lineLimit(2).truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 62)
            .padding(.top, 10)
            visual.padding(.top, 6)
            switches
            Text("Computed from").font(.x(.value)).foregroundStyle(X.muted).frame(height: 18).padding(.top, 14)
            SheetTable(columns: m.columns, head: m.head, rows: m.rows).padding(.top, 4)
            if m.credit { DataCredit().frame(maxWidth: .infinity).frame(height: 18).padding(.top, 16) }
        }
        .foregroundStyle(X.ink)
        .opacity(m.ready ? 1 : 0.4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    var st: SignalSettings { model.signals.settings }

    @ViewBuilder var switches: some View {
        switch tile {
        case .odds:
            HStack(spacing: 8) {
                SheetChips(items: OddsMath.leverages, selected: pick.leverage, label: { "\($0)x" }) { v in var p = pick; p.leverage = v; choose(p) }
                SheetChips(items: [Side.long, .short], selected: pick.side, label: { $0.rawValue.capitalized }) { v in var p = pick; p.side = v; choose(p) }
            }
            .padding(.top, 12)
        case .flow:
            SheetChips(items: FlowSpan.allCases, selected: pick.span, label: \.label) { v in var p = pick; p.span = v; choose(p) }.padding(.top, 12)
        case .crowding:
            SheetChips(items: SignalChannel.assets, selected: pick.crowd, label: { $0 }) { v in var p = pick; p.crowd = v; choose(p) }.padding(.top, 12)
        case .funding:
            SheetChips(items: SignalChannel.assets, selected: pick.fund, label: { $0 }) { v in var p = pick; p.fund = v; choose(p) }.padding(.top, 12)
        default:
            EmptyView()
        }
    }

    @ViewBuilder var visual: some View {
        switch tile {
        case .odds:
            let r = oddsResult, p = r?.odds ?? 0
            DotMeter(fraction: min(1, p / 0.5), ends: ["Unlikely", "25%", "Likely"], tone: p >= st.thresholds.redIsland ? X.down : p >= st.thresholds.redNumber ? X.muted : X.ink)
        case .flow:
            let rows = flowRows, buy = rows.reduce(0) { $0 + pick.span.of($1.buy) }, sell = rows.reduce(0) { $0 + pick.span.of($1.sell) }
            DotMeter(fraction: buy + sell > 0 ? buy / (buy + sell) : 0.5, ends: ["Selling", "Even", "Buying"], center: true)
        case .crowding:
            DotMeter(fraction: Double(crowd?.score ?? 0) / 100, ends: ["Spot-led", "50", "Crowded"], marks: [12])
        case .mood:
            ArcScale(value: Double(model.signals.mood?.value ?? 0), width: 170)
        case .stocks:
            let s = model.stocksMood
            VStack(spacing: 0) {
                ArcScale(value: Double(s?.score ?? 0), width: 150)
                HStack {
                    Text("\(Text("\(s?.up ?? 0)").foregroundStyle(X.ink).bold()) up")
                    Spacer(minLength: 8)
                    Text("Average 24h \(Text(s.map { SheetNum.signed($0.average, 2) + "%" } ?? " ").foregroundStyle(X.ink).bold())")
                    Spacer(minLength: 8)
                    Text("\(Text("\(s?.down ?? 0)").foregroundStyle(X.ink).bold()) down")
                }
                .font(.x(.value, .regular)).foregroundStyle(X.muted).monospacedDigit().lineLimit(1).frame(height: 20).padding(.top, 8)
                BreadthBar(ups: s?.stocks.map(\.up) ?? [], height: 10).padding(.top, 6)
            }
        case .volatility:
            DotMeter(fraction: (volatility?.value ?? 0) / 120, ends: ["Calm", "60%", "Wild"])
        case .funding:
            DotMeter(fraction: 0.5 + max(-0.5, min(0.5, (funding(pick.fund) ?? 0) / 0.02)), ends: ["Shorts pay", "0", "Longs pay"], center: true)
        case .openInterest:
            DotMeter(fraction: 0.5 + max(-0.5, min(0.5, (oiChange ?? 0) / 20)), ends: ["Closing", "0", "Opening"], center: true)
        case .breadth:
            VStack(spacing: 6) {
                BreadthBar(ups: breadth.map { $0.1 > 0 }, height: 14).padding(.top, 2)
                SheetEnds(labels: ["All down", "All up"])
            }
        case .risk:
            DotMeter(fraction: Double(risk?.score ?? 0) / 100, ends: ["Low", "Medium", "High"])
        }
    }

    var oddsResult: OddsResult? { model.signals.asset(st.oddsAsset)?.result(leverage: pick.leverage, side: pick.side, thresholds: st.thresholds) }
    var flowRows: [FlowRow] { (model.signals.flow?.all ?? []).sorted { pick.span.of($0.net) > pick.span.of($1.net) } }
    var crowd: Crowd? { model.signals.crowding?.assets[pick.crowd] }
    var volatility: LiveMarket.Field? { model.signals.market?.volatility }
    var perps: [String: LiveMarket.Perp] { model.signals.market?.perps?.markets ?? [:] }
    func funding(_ k: String) -> Double? { perps[k].map { $0.funding * 100 } }
    var oiKeys: [String] { SignalChannel.assets.filter { perps[$0] != nil } }
    var oiChange: Double? {
        let tot = oiKeys.reduce(0) { $0 + (perps[$1]?.openInterest ?? 0) }
        guard tot > 0, model.signals.crowding != nil else { return nil }
        return oiKeys.reduce(0) { $0 + (perps[$1]?.openInterest ?? 0) * (model.signals.crowding?.assets[$1]?.oiChange24hPct ?? 0) } / tot
    }
    var breadth: [(String, Double)] {
        guard let c = model.catalog, let q = model.livePrices?.quotes else { return [] }
        return c.assets.compactMap { a in q[a.symbol].map { (a.symbol, $0.change * 100) } }.sorted { $0.1 > $1.1 }
    }
    func oiRow(_ k: String) -> [SheetCell] {
        let ch: String = model.signals.crowding?.assets[k]?.oiChange24hPct.map { SheetNum.signed($0, 2) + "%" } ?? " "
        return [.text(k), .text(SheetNum.big(perps[k]?.openInterest ?? 0)), .text(ch), .text(perps[k]?.venues.map(String.init) ?? " ")]
    }
    var risk: RiskScore? { model.catalog.map { RiskScore.of(model.plainPortfolio, prices: model.prices, catalog: $0, borrowHealth: model.lend.position.health, quotes: model.perps.quotes) } }

    var page: SheetPageModel {
        let g = SheetNum.g, sp = SheetNum.signed
        func big(_ n: Double, sign: Bool = false) -> String { SheetNum.big(n, sign: sign) }
        switch tile {
        case .odds:
            let k = st.oddsAsset, a = model.signals.asset(k), r = oddsResult, p = r?.odds ?? 0
            let price = a?.price ?? 0, liq = r?.liq ?? 0
            let pc = r == nil ? " " : p * 100 < 1 ? "<1%" : Format.apy(p, digits: 0)
            return SheetPageModel(title: "Leverage odds", definition: "Chance a leveraged position is liquidated in a day.", value: pc,
                                  label: "chance \(k) hits liquidation in 24h at \(pick.leverage)x \(pick.side.rawValue)",
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 112)], head: nil,
                                  rows: [[.text(k + " price"), .text(a.map { _ in Format.usd(price) } ?? " ")],
                                         [.text("Liquidation price"), .text(r.map { _ in Format.usd(liq) } ?? " ")],
                                         [.text("Distance"), .text(r.map { _ in g(abs(price - liq) / price * 100, 2) + "%" } ?? " ")],
                                         [.text("24h volatility"), .text(a?.sigmaDaily.map { g($0 * 100, 2) + "%" } ?? " ")],
                                         [.text("Distance in daily swings"), .text(r.map { g($0.away, 2) } ?? " ")],
                                         [.text("Funding per day"), .text(a?.funding8hPct.map { sp($0 * OddsMath.fundingsPerDay, 4) + "%" } ?? " ")]],
                                  ready: r != nil)
        case .flow:
            let w = pick.span, rows = flowRows, net = rows.reduce(0) { $0 + w.of($1.net) }
            let p = FlowMath.phrase(net, amount: big(abs(net)), "across \(rows.count) tokens on Solana in \(w.label)")
            return SheetPageModel(title: "Money flow", definition: "Dollars bought minus sold on Solana, per token.", value: rows.isEmpty ? " " : p.value,
                                  label: p.label, tone: rows.isEmpty || net == 0 ? X.ink : net > 0 ? X.up : X.down,
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 76), SheetColumn(width: 76), SheetColumn(width: 76)], head: ["Token", "Bought", "Sold", "Net"],
                                  rows: rows.map { r in [.text(r.symbol), .text(big(w.of(r.buy))), .text(big(w.of(r.sell))), w.of(r.net) >= 0 ? .up(big(w.of(r.net), sign: true)) : .down(big(w.of(r.net), sign: true))] },
                                  ready: !rows.isEmpty)
        case .crowding:
            let k = pick.crowd, c = crowd, oi = c?.oiChange24hPct ?? 0, f = c?.funding8hPct ?? 0
            let oiP = 50 * min(1, max(0, oi) / CrowdMath.oiFullPct), fP = 50 * min(1, abs(f) / CrowdMath.fundingFullPct)
            let cl = CrowdMath.classify(oiChange24hPct: c?.oiChange24hPct, funding8hPct: c?.funding8hPct, priceChange24hPct: c?.priceChange24hPct)
            return SheetPageModel(title: "Crowding", definition: "Is price moved by futures leverage or spot buying.", value: c == nil ? " " : String(cl.score),
                                  label: "of 100 leverage score, \(k) is \(cl.label.lowercased())",
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 92), SheetColumn(width: 80)], head: ["", "Reading", "Points"],
                                  rows: [[.text("Open interest 24h"), .text(c?.oiChange24hPct.map { sp($0, 2) + "%" } ?? " "), .text(g(oiP, 1) + " of 50")],
                                         [.text("Funding per 8h"), .text(c?.funding8hPct.map { sp($0, 4) + "%" } ?? " "), .text(g(fP, 1) + " of 50")],
                                         [.text("Price change 24h"), .text(c?.priceChange24hPct.map { sp($0, 2) + "%" } ?? " "), .text("")],
                                         [.text("Score"), .text(""), .strong("\(cl.score) of 100")]],
                                  ready: c != nil)
        case .mood:
            let b = model.signals.mood, x = b?.value ?? 0, d = b?.history(30) ?? []
            func read(_ v: Int?) -> SheetCell { .text(v.map { "\($0) " + MoodMath.word($0) } ?? " ") }
            return SheetPageModel(title: "Crypto mood", definition: "Fear and greed score for the crypto market, 0 to 100.", value: b?.value.map(String.init) ?? " ",
                                  label: MoodMath.word(x) + ", the crypto mood today",
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 132)], head: nil,
                                  rows: [[.text("Today"), read(b?.value)], [.text("Yesterday"), read(b?.yesterday)], [.text("7 days ago"), read(b?.daysAgo(7))],
                                         [.text("30 days"), .spark(d.map(Double.init))], [.text("30 day range"), .text(d.isEmpty ? " " : "\(d.min() ?? 0) to \(d.max() ?? 0)")]],
                                  ready: b?.value != nil)
        case .stocks:
            let s = model.stocksMood, n = s?.stocks.count ?? 0
            return SheetPageModel(title: "Stocks mood", definition: "From 24h moves of the tokenized stocks in the app.", value: s.map { String($0.score) } ?? " ",
                                  label: MoodMath.word(s?.score ?? 50) + ", the stocks mood today",
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 84), SheetColumn(width: 80)], head: ["", "Reading", "Points"],
                                  rows: [[.text("Up over 24h"), .text("\(s?.up ?? 0) of \(n)"), .text(g(s?.breadth ?? 0, 1) + " of 50")],
                                         [.text("Average 24h move"), .text(s.map { sp($0.average, 2) + "%" } ?? " "), .text(g(s?.move ?? 0, 1) + " of 50")]]
                                    + (s?.stocks ?? []).map { [.text($0.symbol), .move($0.change, sp($0.change, 2) + "%"), .text("")] },
                                  ready: s != nil)
        case .volatility:
            let v = volatility, pct = v?.value ?? 0
            return SheetPageModel(title: "BTC volatility", definition: "How much the BTC price swings, from 30 daily closes.", value: v == nil ? " " : g(pct, 1) + "%",
                                  label: "yearly swing of BTC from the last 30 daily closes",
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 120)], head: nil,
                                  rows: [[.text("30 day realized, yearly"), .text(v == nil ? " " : g(pct, 1) + "%")],
                                         [.text("Typical daily swing"), .text(v == nil ? " " : g(pct / 365.0.squareRoot(), 2) + "%")],
                                         [.text("Daily closes used"), .text(v?.closes.map(String.init) ?? " ")],
                                         [.text("30 day low"), .text(v?.low.map { Format.usd($0, digits: 0) } ?? " ")],
                                         [.text("30 day high"), .text(v?.high.map { Format.usd($0, digits: 0) } ?? " ")],
                                         [.text("Last close"), .text(v?.last.map { Format.usd($0, digits: 0) } ?? " ")]],
                                  ready: v != nil)
        case .funding:
            let k = pick.fund, f = funding(k)
            return SheetPageModel(title: "Funding", definition: "What longs pay shorts every 8h to hold perpetuals.", value: f.map { sp($0, 4) + "%" } ?? " ",
                                  label: k + " per 8h, " + ((f ?? 0) >= 0 ? "longs pay shorts" : "shorts pay longs"),
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 96), SheetColumn(width: 96)], head: ["Asset", "Per 8h", "Per year"],
                                  rows: SignalChannel.assets.map { a in
                                      let x = funding(a)
                                      return [.text(a), .text(x.map { sp($0, 4) + "%" } ?? " "), .text(x.map { sp($0 * OddsMath.fundingsPerDay * 365, 2) + "%" } ?? " ")]
                                  },
                                  ready: f != nil)
        case .openInterest:
            let ks = oiKeys, tot = ks.reduce(0) { $0 + (perps[$1]?.openInterest ?? 0) }, ch = oiChange
            let chs = ch.map { sp($0, 2) + "%" } ?? " "
            return SheetPageModel(title: "Open interest", definition: "Value of open perpetual futures across venues.", value: ks.isEmpty ? " " : big(tot),
                                  label: "open in \(SheetNum.list(ks.isEmpty ? SignalChannel.assets : ks)) perps, \(chs) in 24h",
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 84), SheetColumn(width: 76), SheetColumn(width: 56)], head: ["Asset", "Open", "24h", "Venues"],
                                  rows: ks.map(oiRow) + [[.strong("Total"), .strong(big(tot)), .text(chs), .text("")]],
                                  ready: !ks.isEmpty)
        case .breadth:
            let l = breadth, up = l.filter { $0.1 > 0 }.count
            return SheetPageModel(title: "Breadth", definition: "How many markets in the app rose over 24 hours.", value: l.isEmpty ? " " : "\(up) of \(l.count)",
                                  label: "markets in the app are up over 24h",
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 96)], head: ["Market", "24h"],
                                  rows: l.map { [.text($0.0), .move($0.1, sp($0.1, 2) + "%")] },
                                  ready: !l.isEmpty)
        case .risk:
            let r = risk, sc = r?.score ?? 0, w = sc < 34 ? "low" : sc < 67 ? "medium" : "high"
            let names = ["Average leverage", "Nearest liquidation", "Borrow health", "Largest holding"]
            let rows: [[SheetCell]] = (r?.drivers ?? []).enumerated().map { i, d in
                [.text(names[i]), .text(i == 1 ? d.value + " away" : d.value), .text(g(d.fraction * RiskScore.weights[i], 1) + " of " + g(RiskScore.weights[i], 0))]
            }
            return SheetPageModel(title: "Risk", definition: "How exposed your portfolio is to a sharp move.", value: r.map { String($0.score) } ?? " ",
                                  label: "of 100 risk on your portfolio, " + w,
                                  columns: [SheetColumn(trailing: false), SheetColumn(width: 80), SheetColumn(width: 80)], head: ["Driver", "Reading", "Points"],
                                  rows: rows + [[.text("Score"), .text(""), .strong("\(sc) of 100")]], credit: false, ready: r != nil)
        }
    }
}

struct SheetTable: View {
    let columns: [SheetColumn]
    let head: [String]?
    let rows: [[SheetCell]]

    var body: some View {
        VStack(spacing: 0) {
            if let head { line(head.map(SheetCell.text), header: true) }
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in line(r, header: false) }
        }
    }

    func line(_ cells: [SheetCell], header: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(Array(cells.enumerated()), id: \.offset) { i, c in
                let col = i < columns.count ? columns[i] : SheetColumn()
                if let w = col.width {
                    cell(c, first: false, header: header).fixedSize().frame(minWidth: w, alignment: col.trailing ? .trailing : .leading)
                } else {
                    cell(c, first: i == 0, header: header).frame(maxWidth: .infinity, alignment: col.trailing ? .trailing : .leading)
                }
            }
        }
        .frame(height: header ? 26 : 40)
    }

    @ViewBuilder func cell(_ c: SheetCell, first: Bool, header: Bool) -> some View {
        switch c {
        case .spark(let v): Spark(values: v).frame(width: 120, height: 22)
        default:
            let (s, color, bold): (String, Color, Bool) = switch c {
            case .text(let s): (s, header ? X.muted : first ? Color(hex: 0x3D3C38) : X.ink, false)
            case .strong(let s): (s, X.ink, true)
            case .up(let s): (s, X.up, true)
            case .down(let s): (s, X.down, true)
            case .spark: ("", X.ink, false)
            }
            Text(s).font(header ? .x(.caption) : .x(.value, bold ? .semibold : .regular)).monospacedDigit().foregroundStyle(color)
                .lineLimit(1).truncationMode(.tail).layoutPriority(first ? 0 : 1)
        }
    }
}

struct SheetChips<T: Hashable>: View {
    let items: [T]
    let selected: T
    let label: (T) -> String
    let pick: (T) -> Void

    var body: some View {
        HStack(spacing: 6) {
            ForEach(items, id: \.self) { i in
                let on = i == selected
                Button { pick(i) } label: {
                    Text(label(i)).font(.x(.value)).foregroundStyle(on ? X.paper : X.ink).lineLimit(1).fixedSize()
                        .padding(.horizontal, 12).frame(height: 32)
                        .background(on ? X.ink : X.card, in: Capsule())
                        .frame(minHeight: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .frame(height: 32)
        .sensoryFeedback(.selection, trigger: selected)
    }
}

struct SheetEnds: View {
    let labels: [String]
    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(labels.enumerated()), id: \.offset) { i, l in
                Text(l).lineLimit(1).fixedSize()
                if i < labels.count - 1 { Spacer(minLength: 8) }
            }
        }
        .font(.x(.caption)).foregroundStyle(X.muted).frame(height: 18)
    }
}

struct DotMeter: View {
    let fraction: Double
    let ends: [String]
    var center = false
    var marks: [Int] = []
    var tone: Color = X.ink
    static let count = 25

    var body: some View {
        let n = Self.count, on = Int((max(0, min(1, fraction.isFinite ? fraction : 0)) * Double(n - 1)).rounded()), mid = n / 2
        VStack(spacing: 6) {
            HStack(spacing: 3) {
                ForEach(0..<n, id: \.self) { i in
                    let lit = center ? (i >= mid && i <= on) || (i <= mid && i >= on) : i <= on
                    RoundedRectangle(cornerRadius: 3)
                        .fill(lit ? tone : marks.contains(i) ? Color(hex: 0xB9B5AA) : X.off)
                        .frame(height: 12)
                        .scaleEffect(x: 1, y: i == on ? 1.6 : 1)
                }
            }
            .frame(height: 20)
            .animation(X.fade, value: on)
            SheetEnds(labels: ends)
        }
        .accessibilityElement()
        .accessibilityLabel(ends.first.map { $0 + " to " + (ends.last ?? "") } ?? "")
        .accessibilityValue("\(Int((Geo.unit(fraction) * 100).rounded())) percent")
    }
}

struct ArcScale: View {
    let value: Double
    let width: CGFloat
    var body: some View {
        VStack(spacing: 2) {
            MoodArc(value: value).frame(width: width).animation(MoodSpring.animation, value: value)
            SheetEnds(labels: ["Extreme fear", "Extreme greed"]).frame(width: 220)
        }
        .frame(maxWidth: .infinity)
    }
}

struct BreadthBar: View {
    let ups: [Bool]
    var height: CGFloat = 10
    var body: some View {
        HStack(spacing: 4) {
            if ups.isEmpty { RoundedRectangle(cornerRadius: 3).fill(X.off) }
            ForEach(Array(ups.enumerated()), id: \.offset) { _, u in RoundedRectangle(cornerRadius: 3).fill(u ? X.up : X.down) }
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

struct Spark: View {
    let values: [Double]
    var body: some View {
        Canvas { g, size in
            guard values.count > 1, let lo = values.min(), let hi = values.max() else { return }
            var p = Path()
            for (i, v) in values.enumerated() {
                let pt = CGPoint(x: Double(i) / Double(values.count - 1) * size.width, y: size.height - 2 - (v - lo) / max(hi - lo, 1) * (size.height - 4))
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
            g.stroke(p, with: .color(X.ink), style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}
