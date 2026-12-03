import SwiftUI
import XKit

struct PSeg<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    var width: CGFloat? = nil
    var height: CGFloat = 30
    var font: Font = .x(13, .semibold)
    var onColor: (T) -> AnyShapeStyle = { _ in AnyShapeStyle(X.inkGradient) }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(items, id: \.0) { item in
                let on = item.0 == selection
                Button { withAnimation(X.press) { selection = item.0 } } label: {
                    Text(item.1).font(font).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(on ? X.paper : X.muted)
                        .frame(width: width, height: height)
                        .frame(maxWidth: width == nil ? .infinity : nil)
                        .background { if on { Capsule().fill(onColor(item.0)).shadow(color: X.ink.opacity(0.25), radius: 3, y: 2) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .well((height + 6) / 2)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

struct PerpView: View {
    @State var symbol: String
    @Environment(AppModel.self) private var model
    @State private var side: Side = .long
    @State private var type: OrderType = .market
    @State private var timeframe: Timeframe = .h1
    @State private var sizeText = ""
    @State private var limitText = ""
    @State private var leverage: Double = 5
    @State private var panel = "pos"
    @State private var mode = "perp"
    @State private var keypad: KeypadTarget?

    enum KeypadTarget: String, Identifiable { case size, limit; var id: String { rawValue } }

    var asset: Asset? { model.catalog?.asset(symbol) }
    var params: PerpParams? { model.catalog?.perps[symbol] }
    var mark: Double { model.prices[symbol] }
    var notional: Double { AmountInput.value(sizeText) }
    var entryPrice: Double { type == .limit && AmountInput.value(limitText) > 0 ? AmountInput.value(limitText) : mark }
    var digits: Int { Format.priceDigits(mark) }
    var action: MoneyAction { .perp(symbol: symbol, side: side, notional: notional, leverage: leverage, type: type, limit: type == .limit ? entryPrice : nil) }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - 32
            let narrow = w < 360
            let rightW = w - 200 - 8
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    marketRow(narrow: narrow)
                    statsRow
                    PerpChartP1(symbol: symbol, timeframe: timeframe, width: w, levels: levels).padding(.top, 8)
                    HStack(alignment: .top, spacing: 8) {
                        entry.frame(width: 200)
                        VStack(spacing: 0) {
                            PerpBookP1(symbol: symbol, narrow: rightW < 150) { p in type = .limit; limitText = AmountInput.floor(p, decimals: digits) }
                            FundingP1(symbol: symbol, width: rightW, narrow: rightW < 150).padding(.top, 14)
                            DataCredit().padding(.horizontal, 4).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(width: rightW)
                    }
                    .padding(.top, 16)
                    PSeg(items: [("pos", "Positions"), ("ord", "Orders"), ("his", "History")], selection: $panel, height: 34, font: .x(14, .semibold))
                        .padding(.top, 26)
                    panelView.padding(.top, 8)
                    Color.clear.frame(height: 24)
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            .safeAreaPadding(.bottom, 8)
        }
        .background(X.paper)
        .sheet(item: $keypad) { t in
            PerpKeypadSheet(title: t == .size ? "Size" : "Limit price", text: t == .size ? $sizeText : $limitText, prefix: "$", decimals: t == .size ? 2 : digits)
                .presentationDetents([.height(470)])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(38)
                .presentationBackground(X.sheet)
        }
        .onAppear {
            leverage = min(leverage, asset?.maxLeverage ?? leverage)
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-XLev"), i + 1 < args.count, let v = Double(args[i + 1]) { leverage = min(v, asset?.maxLeverage ?? v) }
            if args.contains("-XShort") { side = .short }
            if let i = args.firstIndex(of: "-XSize"), i + 1 < args.count { sizeText = args[i + 1] }
            #endif
        }
        .onChange(of: mode) { _, m in
            if m == "spot" {
                model.sheet = .spot(symbol, .buy)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { mode = "perp" }
            }
        }
    }

    var levels: [ChartLevel] {
        var out: [ChartLevel] = []
        if let p = model.perpPortfolio.positions.first(where: { $0.symbol == symbol }), let a = asset {
            out.append(ChartLevel(kind: .entry, name: "Entry", price: p.entry))
            if let l = PerpMath.liquidation(side: p.side, size: p.size, entry: p.entry, margin: p.margin + p.funding, maintenance: a.maintenance) {
                out.append(ChartLevel(kind: .liquidation, name: "Liq", price: l))
            }
        }
        if notional > 0, let l = model.perpQuotes?.perpLiquidation(symbol: symbol, side: side, notional: notional, leverage: leverage, price: entryPrice) {
            out.append(ChartLevel(kind: .newLiquidation, name: "New", price: l))
        }
        return out
    }

    var header: some View {
        HStack(spacing: 6) {
            BackButton { model.pop() }.padding(.leading, -12)
            Menu {
                ForEach(model.catalog?.assets ?? []) { a in
                    Button(a.symbol + "-PERP") { symbol = a.symbol; sizeText = ""; limitText = ""; leverage = min(leverage, a.maxLeverage) }
                }
            } label: {
                HStack(spacing: 8) {
                    CoinIcon(symbol: symbol, size: 24)
                    Text(symbol + "-PERP").font(.x(16, .semibold)).foregroundStyle(X.ink).lineLimit(1).minimumScaleFactor(0.8)
                    TestTag(small: true)
                    XIcon(name: .expand, size: 12, color: X.muted)
                }
                .padding(.leading, 8).padding(.trailing, 14)
                .frame(height: 40)
                .background(RaisedShape(radius: 20, small: true))
            }
            if model.practice { PracticeMark(size: 24).frame(height: 40) }
            Spacer(minLength: 4)
            PSeg(items: [("perp", "Perp"), ("spot", "Spot")], selection: $mode, width: 52)
        }
        .frame(height: 56)
    }

    func marketRow(narrow: Bool) -> some View {
        let ch = model.feed?.change(symbol) ?? 0
        return HStack(spacing: 12) {
            Rolling(text: Format.price(mark), font: .x(narrow ? 24 : 28, .semibold), tick: mark).tracking(-1).fixedSize().layoutPriority(2)
            Rolling(text: Format.percent(ch), font: .x(14, .medium), color: ch >= 0 ? X.up : X.down).minimumScaleFactor(0.7)
            Spacer(minLength: 4)
            PSeg(items: Timeframe.allCases.map { ($0, $0.rawValue) }, selection: $timeframe, width: narrow ? 32 : 38).fixedSize()
        }
        .frame(height: 50)
    }

    var statsRow: some View {
        let idx = mark * (1 + (params?.indexBps ?? 0) / 10000)
        let f = model.feed?.funding[symbol]?.last ?? params?.funding ?? 0
        let next = "\(params?.nextFundingMinutes ?? 0)m"
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) { stat("Index", Format.price(idx)); stat("Funding 1h", Format.funding(f)); stat("Next", next) }
            HStack(spacing: 10) { stat("Index", Format.price(idx)); stat("Funding", Format.funding(f)) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: 20)
    }

    func stat(_ l: String, _ v: String) -> some View {
        HStack(spacing: 4) {
            Text(l).font(.x(12, .medium)).foregroundStyle(X.muted)
            Rolling(text: v, font: .x(12, .semibold))
        }
        .lineLimit(1).fixedSize()
    }

    var entry: some View {
        let q = model.perpQuotes
        let check = q?.check(action) ?? .unsupported
        let fee = q?.perpFee(notional: notional, type: type) ?? 0
        let liq = notional > 0 ? q?.perpLiquidation(symbol: symbol, side: side, notional: notional, leverage: leverage, price: entryPrice) : nil
        return VStack(spacing: 6) {
            PSeg(items: [(Side.long, "Long"), (Side.short, "Short")], selection: $side, height: 30, font: .x(15, .semibold), onColor: { AnyShapeStyle($0 == .long ? X.upDot : X.downDot) })
            HStack {
                PSeg(items: [(OrderType.market, "Market"), (OrderType.limit, "Limit")], selection: $type, width: 62, height: 26)
                Spacer()
                Button {
                    let cash = model.perpPortfolio.cash, rate = model.catalog?.fees.perpTaker ?? 0
                    sizeText = AmountInput.floor(cash * leverage / (1 + rate * leverage), decimals: 2)
                } label: {
                    Text("Max").font(.x(13, .heavy)).foregroundStyle(X.ink).padding(.horizontal, 12).frame(height: 32)
                }
                .buttonStyle(DepthPress(radius: 16))
            }
            if type == .limit {
                Button { keypad = .limit } label: {
                    HStack {
                        Text("Price").font(.x(14, .medium)).foregroundStyle(X.muted)
                        Spacer()
                        Text(limitText.isEmpty ? "Set price" : "$" + limitText)
                            .font(.x(15, .medium)).foregroundStyle(limitText.isEmpty ? X.muted : X.ink)
                            .lineLimit(1).minimumScaleFactor(0.7).monospacedDigit()
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 38)
                    .well(14)
                }
                .buttonStyle(.plain)
                .transition(.opacity)
            }
            Button { keypad = .size } label: {
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        Text("Size").font(.x(14, .medium)).foregroundStyle(X.muted)
                        Spacer()
                        Text((notional > 0 && entryPrice > 0 ? Format.quantity(notional / entryPrice, digits: asset?.quantityDigits ?? 4) : "0") + " " + symbol)
                            .font(.x(12, .medium)).foregroundStyle(X.muted).lineLimit(1).monospacedDigit().frame(maxWidth: 110, alignment: .trailing)
                    }
                    HStack {
                        Text(sizeText.isEmpty ? "0" : "$" + sizeText)
                            .font(.x(22, .medium)).foregroundStyle(sizeText.isEmpty ? X.dim : X.ink).monospacedDigit()
                            .lineLimit(1).minimumScaleFactor(0.6)
                        Spacer()
                        HStack(spacing: 6) {
                            CoinIcon(symbol: "USDC", size: 22)
                            Text("USD").font(.x(14, .bold))
                        }
                        .padding(.horizontal, 8).frame(height: 32)
                        .background(RaisedShape(radius: 16, small: true))
                    }
                    .frame(height: 32)
                }
                .padding(.horizontal, 14)
                .frame(height: 74)
                .well(14)
            }
            .buttonStyle(.plain)
            LeverageBarP1(symbol: symbol, side: side, leverage: $leverage)
            VStack(spacing: 0) {
                row("Liquidation", liq.map { Format.usd($0, digits: digits) } ?? "None", accent: true)
                row("Margin", Format.usd(notional / leverage))
                row("Fee", Format.usd(fee))
            }
            .padding(.horizontal, 2)
            Button { model.sheet = .confirm(action) } label: {
                Text(check == .ok ? (side == .long ? "Review long" : "Review short") : check == .empty ? "Enter a size" : CheckText.of(check))
                    .font(.x(16, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(check == .ok ? X.paper : X.muted)
                    .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center).frame(height: 48)
                    .background { if check != .ok { WellShape(radius: 24) } }
            }
            .buttonStyle(DepthPress(radius: 24, ink: true, small: false, flat: check != .ok))
            .disabled(check != .ok)
            .padding(.top, 4)
        }
        .animation(X.easeOut, value: type)
    }

    func row(_ l: String, _ v: String, accent: Bool = false) -> some View {
        HStack {
            Text(l).font(.x(13, .medium)).foregroundStyle(X.muted)
            Spacer()
            Rolling(text: v, font: .x(13, .semibold), color: accent ? X.accent : X.ink)
        }
        .frame(height: 22)
    }

    @ViewBuilder var panelView: some View {
        let p = model.perpPortfolio
        VStack(alignment: .leading, spacing: 8) {
            switch panel {
            case "pos":
                PerpAccountTile()
                if p.positions.isEmpty { emptyCard("No positions") }
                ForEach(p.positions) { PerpPositionCard(position: $0) }
            case "ord":
                if p.orders.isEmpty { emptyCard("No open orders") }
                ForEach(p.orders) { o in
                    HStack(spacing: 12) {
                        CoinIcon(symbol: o.symbol, size: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((o.side == .long ? "Long " : "Short ") + o.symbol + "-PERP").font(.x(15, .bold)).lineLimit(1)
                            Text(Format.quantity(o.size, digits: 6) + " " + o.symbol + " at " + Format.price(o.price)).font(.x(13, .medium)).foregroundStyle(X.muted).lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Button { model.sheet = .confirm(.cancelOrder(id: o.id)) } label: {
                            Text("Cancel").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 12).frame(height: 32)
                        }
                        .buttonStyle(DepthPress(radius: 16))
                    }
                    .padding(14)
                    .raised(18)
                }
            default:
                if p.fills.isEmpty { emptyCard("Nothing here yet") }
                ForEach(p.fills) { f in
                    HStack(spacing: 12) {
                        CoinIcon(symbol: f.symbol, size: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((f.kind == .open ? "Open " : "Close ") + f.side.rawValue + " " + f.symbol + "-PERP").font(.x(15, .bold)).lineLimit(1)
                            Text(Format.hoursAgo(f.hoursAgo)).font(.x(13, .medium)).foregroundStyle(X.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(Format.quantity(f.size, digits: 6) + " " + f.symbol).font(.x(15, .medium))
                            HStack(spacing: 4) {
                                if let pnl = f.pnl { Text(Format.signedUSD(pnl)).foregroundStyle(pnl >= 0 ? X.up : X.down) }
                                Text(Format.price(f.price)).foregroundStyle(X.muted)
                            }
                            .font(.x(13, .medium))
                        }
                        .fixedSize()
                    }
                    .padding(14)
                    .raised(18)
                }
            }
        }
        .animation(X.fade, value: panel)
    }

    func emptyCard(_ t: String) -> some View {
        Text(t).font(.x(15, .medium)).foregroundStyle(X.muted).frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 64)
            .raised(18)
    }
}

struct PerpChartP1: View {
    let symbol: String
    let timeframe: Timeframe
    let width: CGFloat
    let levels: [ChartLevel]
    @Environment(AppModel.self) private var model

    var body: some View {
        let lw: CGFloat = width < 370 ? 58 : 64
        let cw = width - lw - 6
        let cols = max(20, Int((cw + 1) / 4))
        let px = (cw + 1) / CGFloat(cols)
        let all = model.feed?.candles[symbol]?[timeframe] ?? []
        let view = Array(all.suffix(cols - 2))
        let mark = model.prices[symbol]
        let digits = Format.priceDigits(mark)
        let g = Geometry(view: view, levels: levels, mark: mark)
        ZStack(alignment: .topLeading) {
            Canvas { ctx, _ in
                func cell(_ c: Int, _ y: CGFloat, _ color: Color, _ a: Double = 1) {
                    ctx.opacity = a
                    ctx.fill(Path(roundedRect: CGRect(x: CGFloat(c) * px, y: y, width: px - 1, height: 3), cornerRadius: 1), with: .color(color))
                }
                let vmax = view.map(\.volume).max() ?? 1
                for c in 0..<cols {
                    let k: Candle? = c < view.count ? view[c] : nil
                    for r in 0..<40 {
                        var color = X.off, a = 1.0
                        if let k {
                            let yo = g.yOf(k.open), yc = g.yOf(k.close), yh = g.yOf(k.high), yl = g.yOf(k.low)
                            let cc = k.close >= k.open ? X.upDot : X.downDot
                            if r >= min(yo, yc) && r <= max(yo, yc) { color = cc } else if r >= yh && r <= yl { color = cc; a = 0.4 }
                        } else if r == g.yOf(mark) { color = X.accent }
                        if color == X.off, let lc = g.levelRows[r], c % 2 == 0 { color = lc }
                        cell(c, CGFloat(r * 4), color, a)
                    }
                    let vh = k.map { max(1, Int(($0.volume / vmax * 10).rounded())) } ?? 0
                    for r in 0..<10 {
                        let lit = k != nil && 9 - r < vh
                        cell(c, CGFloat(167 + r * 4), lit ? ((k!.close >= k!.open) ? X.upDot : X.downDot) : X.off, lit ? 0.8 : 1)
                    }
                }
            }
            .frame(width: cw, height: 206)
            ForEach(Array(g.labels(digits: digits).enumerated()), id: \.offset) { _, l in
                label(l).offset(x: cw + 6, y: l.y - 9)
            }
        }
        .frame(width: width, height: 208, alignment: .topLeading)
        .accessibilityElement()
        .accessibilityLabel(symbol + " " + timeframe.rawValue + " candles, last " + Format.price(mark))
    }

    @ViewBuilder func label(_ l: (kind: ChartLabel.Kind, text: String, y: CGFloat)) -> some View {
        let f: Font = .x(width < 360 ? 10 : 11, l.kind == .last ? .semibold : l.kind == .axis ? .regular : .medium)
        switch l.kind {
        case .last:
            Text(l.text).font(f).monospacedDigit().foregroundStyle(.white).padding(.horizontal, 5).frame(height: 18).background(X.accent, in: RoundedRectangle(cornerRadius: 3)).lineLimit(1).fixedSize()
        case .liquidation, .newLiquidation:
            Text(l.text).font(f).monospacedDigit().foregroundStyle(X.accent).frame(height: 18).lineLimit(1).fixedSize()
        case .axis:
            Text(l.text).font(f).monospacedDigit().foregroundStyle(X.muted).frame(height: 18).lineLimit(1).fixedSize()
        default:
            Text(l.text).font(f).monospacedDigit().foregroundStyle(X.ink).frame(height: 18).lineLimit(1).fixedSize()
        }
    }

    struct Geometry {
        let hi: Double
        let lo: Double
        var levelRows: [Int: Color] = [:]
        var placed: [(ChartLevel, Int)] = []
        let mark: Double

        init(view: [Candle], levels: [ChartLevel], mark: Double) {
            self.mark = mark
            var hi = view.map(\.high).max() ?? mark, lo = view.map(\.low).min() ?? mark
            let sp0 = max(hi - lo, 1e-9)
            for l in levels where l.price <= hi + sp0 * 0.6 && l.price >= lo - sp0 * 0.6 { hi = max(hi, l.price); lo = min(lo, l.price) }
            let sp = max(hi - lo, 1e-9)
            self.hi = hi + sp * 0.04
            self.lo = lo - sp * 0.04
            var top = 0, bot = 39
            var rows: [(ChartLevel, Int)] = []
            for l in levels.sorted(by: { $0.price > $1.price }) {
                let r = Self.raw(l.price, self.hi, self.lo)
                if r < 0 { rows.append((l, top)); top += 5 } else if r <= 39 { rows.append((l, r)) }
            }
            for l in levels.sorted(by: { $0.price < $1.price }) where Self.raw(l.price, self.hi, self.lo) > 39 { rows.append((l, bot)); bot -= 5 }
            placed = rows
            for (l, r) in rows { levelRows[r] = l.kind == .liquidation || l.kind == .newLiquidation ? X.accent : X.ink }
        }

        static func raw(_ p: Double, _ hi: Double, _ lo: Double) -> Int { Int(((1 - (p - lo) / (hi - lo)) * 39).rounded()) }
        func yOf(_ p: Double) -> Int { max(0, min(39, Self.raw(p, hi, lo))) }

        func labels(digits: Int) -> [(kind: ChartLabel.Kind, text: String, y: CGFloat)] {
            var L: [(kind: ChartLabel.Kind, text: String, y: CGFloat, fix: Bool)] = []
            if placed.isEmpty { L.append((.axis, Format.group(hi, digits: digits), 2, false)) }
            for (l, r) in placed { L.append((l.kind, l.name + " " + Format.group(l.price, digits: digits), CGFloat(r * 4 + 2), true)) }
            L.append((.last, Format.group(mark, digits: digits), CGFloat(yOf(mark) * 4 + 2), false))
            L.sort { $0.y < $1.y }
            for i in 1..<max(1, L.count) where L[i].y < L[i - 1].y + 18 {
                if L[i].kind == .last || !L[i].fix { L[i].y = L[i - 1].y + 18 } else if !L[i - 1].fix { L[i - 1].y = L[i].y - 18 }
            }
            if let last = L.last, last.y > 154 { let over = last.y - 154; for i in L.indices { L[i].y -= over } }
            return L.map { ($0.kind, $0.text, $0.y) }
        }
    }
}

struct QuadRow: View {
    let lit: Int
    let quads: Int
    let color: Color
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<quads, id: \.self) { b in
                let n = max(0, min(4, lit - b * 4))
                Grid(horizontalSpacing: 1, verticalSpacing: 1) {
                    GridRow { dot(n > 0); dot(n > 1) }
                    GridRow { dot(n > 2); dot(n > 3) }
                }
            }
        }
        .animation(.easeOut(duration: 0.16), value: lit)
    }
    func dot(_ on: Bool) -> some View { RoundedRectangle(cornerRadius: 1).fill(on ? color : X.off).frame(width: 3, height: 3) }
}

struct PerpBookP1: View {
    let symbol: String
    let narrow: Bool
    let pick: (Double) -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        let mark = model.prices[symbol], pp = model.catalog?.perps[symbol], seed = model.catalog?.asset(symbol)?.seed ?? 1
        let b = Book.make(mark: mark, step: pp?.bookStep ?? 0.0004, base: pp?.bookBase ?? 10, seed: seed, tick: model.tick, rows: 7)
        let d = Format.priceDigits(mark)
        VStack(spacing: 0) {
            ForEach(Array(b.asks.enumerated()), id: \.offset) { _, l in row(l, ask: true, max: b.maxSize, digits: d) }
            HStack(spacing: 6) {
                Rolling(text: Format.group(mark, digits: d), font: .x(13, .semibold), tick: mark).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Text(Format.group(b.spread, digits: d)).font(.x(11)).foregroundStyle(X.muted).monospacedDigit().lineLimit(1)
            }
            .padding(.horizontal, 4)
            .frame(height: 26)
            .well(8)
            ForEach(Array(b.bids.enumerated()), id: \.offset) { _, l in row(l, ask: false, max: b.maxSize, digits: d) }
        }
    }

    func row(_ l: BookLevel, ask: Bool, max: Double, digits: Int) -> some View {
        Button { pick(l.price) } label: {
            HStack(spacing: narrow ? 4 : 6) {
                Text(Format.group(l.price, digits: digits)).font(.x(narrow ? 11 : 12, .medium)).foregroundStyle(X.ink).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7).frame(width: narrow ? 46 : 60, alignment: .leading)
                QuadRow(lit: BookDots.lit(size: l.size, max: max, slots: 16), quads: 4, color: ask ? X.downDot : X.upDot)
                Text(Format.compact(l.size)).font(.x(narrow ? 11 : 12)).foregroundStyle(X.muted).monospacedDigit().lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 4)
            .frame(height: 18)
        }
        .buttonStyle(.plain)
    }
}

struct FundingP1: View {
    let symbol: String
    let width: CGFloat
    let narrow: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let cols = max(12, min(36, Int((width - 8 + 1) / 4)))
        let hist = Array((model.feed?.funding[symbol] ?? []).suffix(cols))
        let mx = hist.map(abs).max() ?? 1
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Funding 1h").font(.x(narrow ? 12 : 13)).foregroundStyle(X.muted).lineLimit(1)
                Spacer(minLength: 4)
                Text(Format.funding(hist.last ?? 0)).font(.x(narrow ? 13 : 15, .semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(height: 22)
            Canvas { ctx, _ in
                for x in 0..<cols {
                    let v = x < hist.count ? hist[x] : 0
                    let h = mx > 0 ? Int((abs(v) / mx * 6).rounded()) : 0
                    for y in 0..<13 {
                        let on = v >= 0 ? (y < 6 && 6 - y <= h) : (y > 6 && y - 6 <= h)
                        let mid = y == 6
                        let color: Color = x == cols - 1 && (on || mid) ? X.accent : mid ? X.fundMid : on ? (v >= 0 ? X.fundPos : X.fundNeg) : X.off
                        ctx.fill(Path(roundedRect: CGRect(x: CGFloat(x) * 4, y: CGFloat(y) * 4, width: 3, height: 3), cornerRadius: 1), with: .color(color))
                    }
                }
            }
            .frame(width: CGFloat(cols) * 4 - 1, height: 51)
            HStack {
                Text("\(cols)h")
                Spacer()
                Text("Next \(model.catalog?.perps[symbol]?.nextFundingMinutes ?? 0)m")
            }
            .font(.x(12)).foregroundStyle(X.muted).frame(height: 16)
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }
}

struct LeverageBarP1: View {
    let symbol: String
    let side: Side
    @Binding var leverage: Double
    @Environment(AppModel.self) private var model
    let quads = 22

    var body: some View {
        let a = model.catalog?.asset(symbol), pp = model.catalog?.perps[symbol]
        let minL = pp?.minLeverage ?? 1, maxL = a?.maxLeverage ?? 10, step = pp?.leverageStep ?? 0.1
        let n = PerpMath.leverageFill(leverage, min: minL, max: maxL, units: quads * 4)
        DotBar(label: "Leverage", value: Format.leverage(leverage), fraction: Double(n) / Double(quads * 4),
               color: side == .long ? X.upDot : X.downDot, quads: quads,
               ends: (Format.leverageShort(minL), Format.leverageShort(maxL))) { f in
            let l = PerpMath.leverage(at: f, min: minL, max: maxL, step: step)
            if l != leverage { leverage = l }
        } adjust: { up in
            leverage = PerpMath.snap(leverage + (up ? 1 : -1), min: minL, max: maxL, step: step)
        }
        .frame(width: CGFloat(quads) * DotBar.pitch - 2)
    }
}

struct PerpAccountTile: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.perpPortfolio, px = model.prices
        let worst = p.positions.compactMap { pos -> (Double, Double)? in
            guard let a = model.catalog?.asset(pos.symbol) else { return nil }
            let mark = px[pos.symbol], pnl = PerpMath.pnl(side: pos.side, size: pos.size, entry: pos.entry, mark: mark)
            let ratio = PerpMath.marginRatio(size: pos.size, mark: mark, equity: pos.margin + pos.funding + pnl, maintenance: a.maintenance)
            let liq = PerpMath.liquidation(side: pos.side, size: pos.size, entry: pos.entry, margin: pos.margin + pos.funding, maintenance: a.maintenance)
            return (ratio, PerpMath.distance(side: pos.side, mark: mark, liquidation: liq))
        }.max { $0.0 < $1.0 }
        let used = p.positions.reduce(0) { $0 + $1.margin }
        let f = used + p.cash > 0 ? used / (used + p.cash) : 0
        VStack(spacing: 4) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Free margin").font(.x(13)).foregroundStyle(X.muted)
                    Rolling(text: Format.usd(p.cash) + " USDC", font: .x(20, .medium)).minimumScaleFactor(0.8)
                }
                Spacer()
                Button { model.sheet = .cash } label: {
                    Text("Add cash").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 14).frame(height: 36)
                }
                .buttonStyle(DepthPress(radius: 18))
                .fixedSize()
            }
            .padding(.horizontal, 16)
            .frame(height: 64)
            .raised(18)
            VStack(spacing: 0) {
                kv("Margin ratio", worst.map { "\(Int(($0.0 * 100).rounded()))%" } ?? "None")
                kv("To liquidation", worst.map { String(format: "%.1f%%", $0.1 * 100) } ?? "None")
                HStack(spacing: 8) {
                    Text("Margin used").font(.x(14)).foregroundStyle(X.muted).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 2) { ForEach(0..<18, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(Double(i) < f * 18 ? X.ink : X.off).frame(width: 6, height: 6) } }
                    Text("\(Int((f * 100).rounded()))%").font(.x(14, .medium)).monospacedDigit()
                }
                .frame(height: 30)
            }
            .padding(.horizontal, 6)
        }
    }

    func kv(_ l: String, _ v: String) -> some View {
        HStack { Text(l).font(.x(14)).foregroundStyle(X.muted); Spacer(); Rolling(text: v, font: .x(14, .medium)) }.frame(height: 30)
    }
}

struct PerpPositionCard: View {
    let position: Position
    @Environment(AppModel.self) private var model

    var body: some View {
        let a = model.catalog?.asset(position.symbol), mark = model.prices[position.symbol], mmr = a?.maintenance ?? 0.05
        let pnl = PerpMath.pnl(side: position.side, size: position.size, entry: position.entry, mark: mark)
        let liq = PerpMath.liquidation(side: position.side, size: position.size, entry: position.entry, margin: position.margin + position.funding, maintenance: mmr)
        let ratio = min(1, max(0, PerpMath.marginRatio(size: position.size, mark: mark, equity: position.margin + position.funding + pnl, maintenance: mmr)))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CoinIcon(symbol: position.symbol, size: 28)
                Text(position.symbol + "-PERP").font(.x(16, .bold)).lineLimit(1)
                if model.practice { PracticeMark(size: 16) }
                Spacer(minLength: 4)
                Text((position.side == .long ? "Long " : "Short ") + Format.leverageShort((position.leverage * 10).rounded() / 10))
                    .font(.x(12, .medium)).padding(.horizontal, 8).frame(height: 22).background(X.paper, in: Capsule())
            }
            .frame(height: 32)
            HStack(alignment: .firstTextBaseline) {
                Rolling(text: Format.signedUSD(pnl), font: .x(28, .medium), color: pnl >= 0 ? X.up : X.down).tracking(-0.8)
                Spacer()
                Rolling(text: Format.percent(position.margin > 0 ? pnl / position.margin : 0), font: .x(14), color: X.muted)
            }
            .frame(height: 40)
            .padding(.top, 4)
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow { kv("Size", Format.quantity(position.size, digits: a?.quantityDigits ?? 4) + " " + position.symbol); kv("Entry", Format.price(position.entry)); kv("Mark", Format.price(mark)) }
                GridRow { kv("Liquidation", liq.map(Format.price) ?? "None", accent: true); kv("Margin", Format.usd(position.margin)); kv("Ratio", "\(Int((ratio * 100).rounded()))%") }
            }
            HStack(spacing: 8) {
                HStack(spacing: 2) { ForEach(0..<12, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(Double(i) < ratio * 12 ? X.ink : X.off).frame(width: 6, height: 6) } }
                Spacer()
                Button { model.sheet = .confirm(.closePosition(id: position.id)) } label: {
                    Text("Close").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 14).frame(height: 36)
                }
                .buttonStyle(DepthPress(radius: 18))
            }
            .frame(height: 36)
            .padding(.top, 10)
        }
        .padding(16)
        .raised(X.r1)
    }

    func kv(_ l: String, _ v: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l).font(.x(12)).foregroundStyle(X.muted)
            Rolling(text: v, font: .x(14, .medium), color: accent ? X.accent : X.ink).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PerpKeypadSheet: View {
    let title: String
    @Binding var text: String
    let prefix: String
    let decimals: Int
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.x(17, .bold)).foregroundStyle(X.muted).padding(.top, 26)
            Text(text.isEmpty ? prefix + "0" : Format.typedAmount(text, prefix: prefix))
                .font(.x(54, .heavy)).tracking(-1.6).monospacedDigit()
                .foregroundStyle(text.isEmpty ? X.dim : X.ink)
                .lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .animation(X.easeOut, value: text)
                .frame(height: 72)
                .padding(.horizontal, 20)
            Keypad(allowDot: decimals > 0, keyHeight: 52) { k in text = AmountInput.press(k, to: text, maxDecimals: decimals) }
                .padding(.horizontal, 16)
            PrimaryButton(title: "Done") { dismiss() }.padding(.horizontal, 20)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}
