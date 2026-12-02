import SwiftUI
import XKit

enum LendFmt {
    static func q(_ n: Double, _ k: String) -> String { Format.group(n, digits: k == "BTC" ? 4 : n >= 1000 ? 0 : 2) + " " + k }
    static func pct(_ x: Double, _ d: Int = 1) -> String { String(format: "%.\(d)f%%", x * 100) }
    static func big(_ n: Double) -> String {
        n >= 1e9 ? String(format: "$%.2fB", n / 1e9) : n >= 1e6 ? String(format: "$%.2fM", n / 1e6) : n >= 1e3 ? String(format: "$%.2fk", n / 1e3) : Format.usd(n, digits: n < 10 ? 2 : 0)
    }
    static func h(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "None" }
}

extension X {
    static let inkLabel = Color(hex: 0xC9C7BF)
    static let inkOff = Color(hex: 0x3A3A3C)
    static let inkUp = Color(hex: 0x5FD39A)
    static let inkDown = Color(hex: 0xFF8A96)
}

struct Dots: View {
    let fraction: Double
    let count: Int
    var height: CGFloat = 10
    var onInk = false
    var body: some View {
        let on = Int((min(1, max(0, fraction)) * Double(count)).rounded())
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(i == on - 1 ? (onInk ? X.islandValue : X.accent) : i < on ? (onInk ? X.paper : X.ink) : (onInk ? X.inkOff : X.off))
                    .frame(height: height)
            }
        }
        .animation(X.easeOut, value: on)
        .accessibilityHidden(true)
    }
}

struct LendView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.portfolio
        let fresh = p.supplied.values.allSatisfy { $0 <= 1e-12 } && p.borrowed.values.allSatisfy { $0 <= 1e-12 }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !fresh && !model.lendMarkets.isEmpty { LendPortfolio().padding(.top, 6) }
                HStack(spacing: 8) { Text("Markets").font(.x(20, .heavy)); TestTag() }.frame(height: 26).padding(.top, fresh ? 6 : 22).padding(.bottom, 8)
                HStack(spacing: 10) {
                    Text("Asset").frame(maxWidth: .infinity, alignment: .leading)
                    Text("Earn APY").frame(width: 76, alignment: .trailing)
                    Text("Borrow APY").frame(width: 88, alignment: .trailing)
                }
                .font(.x(13, .bold)).foregroundStyle(X.muted).lineLimit(1)
                .padding(.horizontal, 16).padding(.bottom, 6)
                .accessibilityHidden(true)
                if model.lendMarkets.isEmpty {
                    ForEach(0..<6, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 8).fill(X.well).frame(height: 24).padding(.horizontal, 16).frame(height: 56)
                    }
                    .opacity(0.6)
                } else {
                    ForEach(model.lendMarkets) { MarketRowLD(market: $0) }
                }
                Color.clear.frame(height: 120)
            }
            .padding(.horizontal, 20)
            .padding(.top, 6)
        }
        .scrollIndicators(.hidden)
        .background(X.paper)
    }
}

struct LendPortfolio: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.portfolio, px = model.prices, lend = model.lendMarkets
        if let c = model.catalog {
            let h = LendMath.health(p, px, c, lend), used = LendMath.used(p, px, c, lend), n = LendMath.netAPY(p, px, c, lend)
            Button { model.openLendPositions() } label: {
                let cells: [Cell] = [
                    Cell(label: "Deposited", value: Format.usd(LendMath.deposited(p, px, c))),
                    Cell(label: "Borrowed", value: Format.usd(LendMath.debt(p, px, c))),
                    Cell(label: "Net APY", value: (n < 0 ? "" : "+") + LendFmt.pct(n, 2), color: n < 0 ? X.inkDown : X.inkUp),
                    Cell(label: "Earned", value: "+" + Format.usd(p.lendEarned), color: X.inkUp),
                ] + (h.map { [Cell(label: "Health", value: LendFmt.h($0), dots: (min(1, max(0, ($0 - 1) / 2)), 20))] } ?? [])
                  + (p.collateral.isEmpty ? [] : [Cell(label: "Borrow capacity", value: LendFmt.pct(used, 0) + " used", dots: (used, 12))])
                Grid(alignment: .leading, horizontalSpacing: 4, verticalSpacing: 0) {
                    ForEach(Array(stride(from: 0, to: cells.count, by: 2)), id: \.self) { i in
                        GridRow {
                            cell(cells[i])
                            if i + 1 < cells.count { cell(cells[i + 1]) } else { Color.clear.gridCellUnsizedAxes([.horizontal, .vertical]) }
                        }
                    }
                }
                .padding(6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(InkShape(radius: 22))
            }
            .buttonStyle(PressStyle(scale: 0.99))
            .accessibilityHint("Opens positions")
        }
    }

    struct Cell {
        let label: String
        let value: String
        var color: Color = X.paper
        var dots: (Double, Int)? = nil
    }

    func cell(_ c: Cell) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(c.label).font(.x(12, .semibold)).foregroundStyle(X.inkLabel).lineLimit(1)
            HStack(spacing: 8) {
                Rolling(text: c.value, font: .x(17, .heavy), color: c.color).fixedSize()
                if let d = c.dots { Dots(fraction: d.0, count: d.1, height: 8, onInk: true).frame(maxWidth: 64) }
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct MarketRowLD: View {
    let market: LendMarket
    @Environment(AppModel.self) private var model

    var body: some View {
        let k = market.symbol, px = model.catalog?.isStable(k) == true ? 1 : model.prices[k]
        Button { model.openLendMarket(k) } label: {
            let price = Rolling(text: Format.usd(px, digits: px >= 1000 ? 0 : 2), font: .x(15, .semibold), tick: px).fixedSize()
            HStack(spacing: 10) {
                CoinIcon(symbol: k, size: 28)
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(k).font(.x(17, .heavy)).fixedSize()
                        price
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 0) {
                        Text(k).font(.x(16, .heavy)).truncationMode(.tail)
                        price
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(LendFmt.pct(market.earn)).font(.x(22, .heavy)).foregroundStyle(X.up).fixedSize().frame(width: 76, alignment: .trailing)
                Text(LendFmt.pct(market.borrow)).font(.x(22, .heavy)).fixedSize().frame(width: 88, alignment: .trailing)
            }
            .lineLimit(1)
            .foregroundStyle(X.ink)
            .padding(.horizontal, 16)
            .frame(height: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.98))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(k + " price " + Format.usd(px) + " Earn APY " + LendFmt.pct(market.earn) + " Borrow APY " + LendFmt.pct(market.borrow))
    }
}

struct LendNav: View {
    let back: String
    @Environment(AppModel.self) private var model
    var body: some View {
        HStack(spacing: 4) {
            Button { model.pop() } label: { XIcon(name: .back, size: 20).frame(width: 44, height: 44) }
                .pressable(0.9).accessibilityLabel("Back")
            Text(back).font(.x(17, .bold))
        }
        .frame(height: 44)
        .padding(.leading, -10)
    }
}

struct LiRow<Mid: View, After: View>: View {
    let label: String
    var value: String = ""
    var valueColor: Color = X.ink
    var onInk = false
    @ViewBuilder var mid: Mid
    @ViewBuilder var after: After

    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(.x(15, .semibold)).foregroundStyle(onInk ? X.inkLabel : X.muted).lineLimit(1).truncationMode(.tail)
            mid
            if !value.isEmpty {
                Spacer(minLength: 0)
                Text(value).font(.x(17, .heavy)).foregroundStyle(valueColor).lineLimit(1).fixedSize().monospacedDigit()
            }
            after
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 46)
    }
}

extension LiRow where Mid == EmptyView, After == EmptyView {
    init(label: String, value: String, valueColor: Color = X.ink, onInk: Bool = false) {
        self.label = label; self.value = value; self.valueColor = valueColor; self.onInk = onInk; mid = EmptyView(); after = EmptyView()
    }
}

struct CollateralSwitch: View {
    let symbol: String
    let on: Bool
    var onInk = false
    @Environment(AppModel.self) private var model
    var body: some View {
        Button { model.sheet = .confirm(.setCollateral(symbol: symbol, on: !on)) } label: {
            ZStack(alignment: on ? .trailing : .leading) {
                Capsule().fill(on ? AnyShapeStyle(onInk ? AnyShapeStyle(X.paper) : AnyShapeStyle(X.inkGradient)) : AnyShapeStyle(onInk ? X.inkOff : X.well)).frame(width: 36, height: 22)
                Circle().fill(on && onInk ? X.ink : X.raise).frame(width: 18, height: 18).shadow(color: X.shadow.opacity(0.3), radius: 1.5, y: 1).padding(2)
            }
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Use " + symbol + " as collateral")
        .accessibilityValue(on ? "On" : "Off")
        .accessibilityAddTraits(.isToggle)
    }
}

struct LendPositionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.portfolio, px = model.prices, lend = model.lendMarkets
        let c = model.catalog
        let bks = LendMath.borrowed(p).sorted { a, b in
            guard let c else { return a < b }
            return (LendMath.health(p, for: a, px, c, lend) ?? 9) < (LendMath.health(p, for: b, px, c, lend) ?? 9)
        }
        let dks = p.supplied.filter { $0.value > 1e-12 }.keys.sorted { (model.market($0)?.utilization ?? 0) > (model.market($1)?.utilization ?? 0) }
        let depV = c.map { LendMath.deposited(p, px, $0) } ?? 0
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                LendNav(back: "Lend")
                HStack(spacing: 8) { Text("Positions").font(.x(34, .heavy)).tracking(-0.7); TestTag() }.frame(height: 44).padding(.top, 4).padding(.bottom, 10)
                if bks.isEmpty && dks.isEmpty {
                    VStack(spacing: 22) {
                        MarkView(size: 64).frame(width: 112, height: 112).raised(30)
                        PrimaryButton(title: "Add cash", height: 52) { model.sheet = .cash }.frame(width: 180)
                    }
                    .frame(maxWidth: .infinity).padding(.top, 30)
                }
                if !bks.isEmpty, let c {
                    header("Borrows", "APY", "Interest")
                    VStack(spacing: 0) {
                        ForEach(bks, id: \.self) { k in
                            let hh = LendMath.health(p, for: k, px, c, lend)
                            Button { model.openLendMarket(k) } label: {
                                VStack(spacing: 0) {
                                    prow(LendFmt.q(p.borrowed[k] ?? 0, k), LendFmt.pct(model.market(k)?.borrow ?? 0), "-" + Format.usd(p.lendPaid), X.down)
                                    LiRow(label: "Health", value: LendFmt.h(hh)) { Dots(fraction: ((hh ?? 1) - 1) / 2, count: 20) } after: { EmptyView() }
                                }
                                .foregroundStyle(X.ink).contentShape(Rectangle())
                            }
                            .buttonStyle(RowStyle())
                        }
                    }
                    .padding(.vertical, 4).raised(20)
                }
                if !dks.isEmpty {
                    header("Deposits", "APY", "Earned")
                    VStack(spacing: 0) {
                        ForEach(dks, id: \.self) { k in
                            let v = (p.supplied[k] ?? 0) * (c?.isStable(k) == true ? 1 : px[k])
                            Button { model.openLendMarket(k) } label: {
                                prow(LendFmt.q(p.supplied[k] ?? 0, k), LendFmt.pct(model.market(k)?.earn ?? 0), "+" + Format.usd(depV > 0 ? p.lendEarned * v / depV : 0), X.up)
                                    .foregroundStyle(X.ink).contentShape(Rectangle())
                            }
                            .buttonStyle(RowStyle())
                            LiRow(label: "Use as collateral") { Spacer(minLength: 0) } after: { CollateralSwitch(symbol: k, on: p.collateral.contains(k)).padding(.trailing, -4) }
                        }
                    }
                    .padding(.vertical, 4).raised(20)
                }
                Color.clear.frame(height: 60)
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
    }

    func header(_ a: String, _ b: String, _ c: String) -> some View {
        HStack(spacing: 12) {
            Text(a).font(.x(17, .heavy)).foregroundStyle(X.ink).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).frame(width: 76, alignment: .trailing)
            Text(c).frame(width: 84, alignment: .trailing)
        }
        .font(.x(13, .bold)).foregroundStyle(X.muted).lineLimit(1)
        .padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 6)
    }

    func prow(_ a: String, _ b: String, _ c: String, _ color: Color) -> some View {
        HStack(spacing: 12) {
            Text(a).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
            Text(b).frame(width: 76, alignment: .trailing)
            Text(c).foregroundStyle(color).frame(width: 84, alignment: .trailing)
        }
        .font(.x(16, .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.85)
        .padding(.horizontal, 16).frame(minHeight: 50)
    }
}

struct LendMarketView: View {
    let symbol: String
    @Environment(AppModel.self) private var model
    @State private var history: RateHistory?
    @State private var scrub: Int?

    var body: some View {
        let k = symbol, p = model.portfolio, px = model.prices, lend = model.lendMarkets, m = model.market(k)
        let price = model.catalog?.isStable(k) == true ? 1 : px[k]
        let dep = p.supplied[k] ?? 0, bor = p.borrowed[k] ?? 0
        let fromPositions = model.pushes.count > 1
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    LendNav(back: fromPositions ? "Positions" : "Lend")
                    HStack(alignment: .center, spacing: 10) {
                        CoinIcon(symbol: k, size: 32)
                        Text(k).font(.x(34, .heavy)).tracking(-0.7).lineLimit(1)
                        Spacer(minLength: 4)
                        Rolling(text: Format.usd(price), font: .x(20, .bold), tick: price).fixedSize()
                    }
                    .frame(height: 44).padding(.top, 4).padding(.bottom, 10)
                    if (dep > 0 || bor > 0), let c = model.catalog {
                        let hh = LendMath.health(p, for: k, px, c, lend)
                        VStack(spacing: 0) {
                            if dep > 0 {
                                ViewThatFits(in: .horizontal) {
                                    LiRow(label: "Deposited", value: LendFmt.q(dep, k), valueColor: X.paper, onInk: true) { EmptyView() } after: { withdraw(k, wide: false) }
                                    VStack(spacing: 0) {
                                        LiRow(label: "Deposited", value: LendFmt.q(dep, k), valueColor: X.paper, onInk: true)
                                        withdraw(k, wide: true).padding(.horizontal, 16).padding(.bottom, 10)
                                    }
                                }
                            }
                            if bor > 0 { LiRow(label: "Borrowed", value: LendFmt.q(bor, k), valueColor: X.paper, onInk: true) }
                            if let hh { LiRow(label: "Health", value: LendFmt.h(hh), valueColor: X.paper, onInk: true) { Dots(fraction: (hh - 1) / 2, count: 20, onInk: true) } after: { EmptyView() } }
                            if dep > 0 { LiRow(label: "Use as collateral", onInk: true) { Spacer(minLength: 0) } after: { CollateralSwitch(symbol: k, on: p.collateral.contains(k), onInk: true).padding(.trailing, -4) } }
                        }
                        .padding(.vertical, 4)
                        .background(InkShape(radius: 20))
                        .padding(.bottom, 8)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            stat("Earn APY", m.map { LendFmt.pct($0.earn) } ?? " ", ink: true)
                            stat("Borrow APY", m.map { LendFmt.pct($0.borrow) } ?? " ", ink: false)
                        }
                        VStack(spacing: 8) {
                            stat("Earn APY", m.map { LendFmt.pct($0.earn) } ?? " ", ink: true)
                            stat("Borrow APY", m.map { LendFmt.pct($0.borrow) } ?? " ", ink: false)
                        }
                    }
                    .padding(.bottom, 8)
                    .opacity(m == nil ? 0.5 : 1)
                    RateChart(history: history, scrub: $scrub, market: m)
                        .padding(.bottom, 8)
                    VStack(spacing: 0) {
                        LiRow(label: "Total deposits", value: m.map { LendFmt.big($0.deposits * price) } ?? " ")
                        LiRow(label: "Total borrows", value: m.map { LendFmt.big($0.borrows * price) } ?? " ")
                        LiRow(label: "Available liquidity", value: m.map { LendFmt.big($0.available * price) } ?? " ")
                        LiRow(label: "Utilization", value: m.map { LendFmt.pct($0.utilization) } ?? " ") { Dots(fraction: m?.utilization ?? 0, count: 20) } after: { EmptyView() }
                        LiRow(label: "Liquidity fee", value: m.map { LendFmt.pct($0.fee, 0) } ?? " ")
                        LiRow(label: "Borrow up to", value: m.map { LendFmt.pct($0.ltv, 0) } ?? " ")
                        LiRow(label: "Liquidation at", value: m.map { LendFmt.pct($0.liquidationThreshold, 0) } ?? " ")
                    }
                    .padding(.vertical, 4).raised(20)
                    .opacity(m == nil ? 0.5 : 1)
                    Color.clear.frame(height: 150)
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            #if DEBUG
            #if DEBUG
            .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-XBottom") ? .bottom : .top)
            #endif
            #endif
            LendActionBar(symbol: k)
        }
        .task(id: k) {
            guard history == nil, let s = model.scope else { return }
            history = try? await model.lending.history(k, for: s)
        }
    }

    func withdraw(_ k: String, wide: Bool) -> some View {
        Button { model.sheet = .lend(.withdraw, k) } label: {
            Text("Withdraw").font(.x(15, .semibold)).foregroundStyle(X.paper).lineLimit(1).fixedSize()
                .padding(.horizontal, 16).frame(maxWidth: wide ? .infinity : nil, minHeight: 44)
                .background(X.paper.opacity(0.12), in: Capsule())
        }
        .pressable(0.96)
    }

    func stat(_ label: String, _ value: String, ink: Bool) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.x(13, .bold)).foregroundStyle(ink ? X.inkLabel : X.muted).lineLimit(1).fixedSize()
            Spacer(minLength: 0)
            Text(value).font(.x(24, .heavy)).foregroundStyle(ink ? X.inkUp : X.ink).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14)
        .frame(maxWidth: .infinity, minHeight: 56)
        .background { if ink { InkShape(radius: 18) } else { RaisedShape(radius: 18) } }
    }
}

struct RateChart: View {
    let history: RateHistory?
    @Binding var scrub: Int?
    let market: LendMarket?
    let rows = 20, cols = 26
    static let months = ["Dec", "Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov"]

    var body: some View {
        let e = history?.earn ?? [], b = history?.borrow ?? []
        let all = e + b, lo = (all.min() ?? 0) * 0.9, hi = max((all.max() ?? 1) * 1.05, lo + 1e-6)
        let y = { (v: Double) in Int(((v - lo) / (hi - lo) * Double(rows - 1)).rounded()) }
        let ea = e.isEmpty ? 0 : e.reduce(0, +) / Double(e.count), ba = b.isEmpty ? 0 : b.reduce(0, +) / Double(b.count)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                if let at = scrub, at < e.count {
                    Text(Self.months[min(11, at * 12 / cols)]).font(.x(17, .heavy))
                    kv("Earn", LendFmt.pct(e[at]), X.up)
                    kv("Borrow", LendFmt.pct(b[at]), X.ink)
                    Spacer(minLength: 0)
                } else {
                    legend("Earn APY", X.up)
                    legend("Borrow APY", X.ink)
                    Spacer(minLength: 0)
                    Text("Past year").font(.x(13, .semibold)).foregroundStyle(X.muted)
                }
            }
            .frame(minHeight: 22)
            HStack(alignment: .top, spacing: 4) {
                Canvas { g, size in
                    guard !e.isEmpty else { return }
                    let cw = (size.width - CGFloat(cols - 1) * 2) / CGFloat(cols), rh = (size.height - CGFloat(rows - 1) * 2) / CGFloat(rows)
                    for c in 0..<min(cols, e.count) {
                        for r in 0..<rows {
                            let rr = r
                            let color: Color? = y(b[c]) == rr ? X.ink : y(e[c]) == rr ? X.up : rr == y(ba) ? X.ink.opacity(0.16) : rr == y(ea) ? X.up.opacity(0.22) : c == scrub ? X.accent.opacity(0.22) : nil
                            guard let color else { continue }
                            let rect = CGRect(x: CGFloat(c) * (cw + 2), y: size.height - CGFloat(r + 1) * rh - CGFloat(r) * 2, width: cw, height: rh)
                            g.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                        }
                    }
                }
                .frame(height: 100)
                .overlay { GeometryReader { geo in Color.clear.contentShape(Rectangle()).gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    guard !e.isEmpty else { return }
                    let i = min(cols - 1, max(0, Int(v.location.x / geo.size.width * CGFloat(cols))))
                    if scrub != i { scrub = i }
                }.onEnded { _ in scrub = nil }) } }
                .sensoryFeedback(.selection, trigger: scrub)
                ZStack(alignment: .topTrailing) {
                    if let m = market, !e.isEmpty {
                        let yb = y(m.borrow), ye = min(y(m.earn), yb - 4)
                        Text(LendFmt.pct(m.borrow)).font(.x(15, .heavy)).fixedSize()
                            .position(x: 24, y: 100 - CGFloat(yb) / CGFloat(rows - 1) * 100)
                        Text(LendFmt.pct(m.earn)).font(.x(15, .heavy)).foregroundStyle(X.up).fixedSize()
                            .position(x: 24, y: 100 - CGFloat(max(0, ye)) / CGFloat(rows - 1) * 100)
                    }
                }
                .frame(width: 48, height: 100)
            }
            .accessibilityElement()
            .accessibilityLabel("Earn APY " + LendFmt.pct(market?.earn ?? 0) + " and Borrow APY " + LendFmt.pct(market?.borrow ?? 0) + " today, past year")
            Grid(alignment: .trailing, horizontalSpacing: 16, verticalSpacing: 2) {
                GridRow {
                    Color.clear.frame(height: 1).gridCellUnsizedAxes([.horizontal, .vertical])
                    Text("Low"); Text("Average"); Text("High")
                }
                .font(.x(12, .semibold)).foregroundStyle(X.muted)
                rangeRow("Earn", RateHistory.range(e), X.up)
                rangeRow("Borrow", RateHistory.range(b), X.ink)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 12)
        .raised(18)
        .opacity(history == nil ? 0.5 : 1)
    }

    func rangeRow(_ label: String, _ r: RateHistory.Range, _ color: Color) -> some View {
        GridRow {
            Text(label).font(.x(13, .semibold)).foregroundStyle(X.muted).frame(maxWidth: .infinity, alignment: .leading)
            Text(history == nil ? " " : LendFmt.pct(r.low))
            Text(history == nil ? " " : LendFmt.pct(r.average))
            Text(history == nil ? " " : LendFmt.pct(r.high))
        }
        .font(.x(15, .heavy)).foregroundStyle(color).monospacedDigit()
    }

    func legend(_ t: String, _ c: Color) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 9, height: 9)
            Text(t)
        }
        .font(.x(13, .semibold)).foregroundStyle(X.muted).lineLimit(1)
    }

    func kv(_ l: String, _ v: String, _ c: Color) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(l).font(.x(13, .semibold)).foregroundStyle(X.muted)
            Text(v).font(.x(17, .heavy)).foregroundStyle(c)
        }
    }
}

struct LendActionBar: View {
    let symbol: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let k = symbol, p = model.portfolio
        let limit = model.catalog.map { LendMath.limit(p, for: k, model.prices, $0, model.lendMarkets) } ?? 0
        let bor = (p.borrowed[k] ?? 0) > 1e-12
        let ready = model.market(k) != nil
        HStack(spacing: 8) {
            PrimaryButton(title: "Deposit", enabled: ready, height: 52) { model.sheet = .lend(.deposit, k) }
            if limit > 0 {
                PrimaryButton(title: "Borrow", enabled: ready, dark: false, height: 52) { model.sheet = .lend(.borrow, k) }
            } else {
                PrimaryButton(title: "Add collateral", enabled: ready, dark: false, height: 52) { model.sheet = .collateralPick(k) }
            }
            if bor { PrimaryButton(title: "Repay", dark: false, height: 52) { model.sheet = .lend(.repay, k) } }
        }
        .padding(.horizontal, 16).padding(.top, 18).padding(.bottom, 10)
        .background(LinearGradient(stops: [.init(color: X.paper.opacity(0), location: 0), .init(color: X.paper, location: 0.25)], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
    }
}
