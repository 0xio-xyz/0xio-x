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
    @State private var liveSheet: PerpIntentSheet?
    @State private var jupiterSheet: JupiterIntentSheet?
    @State private var quote: Quote?
    @State private var marketPick = false
    #if DEBUG
    @State private var debugTool: AnyView?
    #endif

    enum KeypadTarget: String, Identifiable { case size, limit; var id: String { rawValue } }

    var asset: Asset? { model.catalog?.asset(symbol) }
    var params: PerpParams? { model.catalog?.perps[symbol] }
    var velocity: VelocityPerpMarket? { model.perps.venue == .velocity ? model.perps.market(symbol) : nil }
    var jupiter: JupiterCustody? { model.perps.venue == .jupiter ? model.perps.jupiter.custody(symbol) : nil }
    var live: Bool { velocity != nil || jupiter != nil }
    var mark: Double { (velocity != nil ? model.perps.mark(symbol) : jupiter != nil ? model.perps.jupiter.price(symbol) : nil) ?? model.prices[symbol] }
    var notional: Double { AmountInput.value(sizeText) }
    var entryPrice: Double { type == .limit && AmountInput.value(limitText) > 0 ? AmountInput.value(limitText) : mark }
    var digits: Int { Format.priceDigits(mark) }
    var orderType: OrderType { jupiter != nil ? .market : type }
    var action: MoneyAction { .perp(symbol: symbol, side: side, notional: notional, leverage: leverage, type: orderType, limit: orderType == .limit ? entryPrice : nil) }
    var maxLeverage: Double { jupiter != nil ? model.perps.jupiter.maxLeverage(symbol) : velocity.map(VMath.maxLeverage) ?? asset?.maxLeverage ?? 10 }

    struct QuoteKey: Equatable {
        let velocity: VelocityIntent?
        let jupiter: JupiterIntent?
        let revision: [Int]
    }

    struct Quote {
        let key: QuoteKey
        let velocity: Result<VelocityReview, Error>?
        let jupiter: Result<JupiterReview, Error>?
    }

    var quoteKey: QuoteKey {
        QuoteKey(velocity: velocity != nil && notional > 0 ? model.perps.intent(for: action) : nil,
                 jupiter: jupiter != nil && notional > 0 ? model.perps.jupiter.intent(for: action) : nil,
                 revision: [model.perps.revision, model.perps.jupiter.revision])
    }

    var estimate: Result<VelocityReview, Error>? { quote?.velocity }
    var jupiterEstimate: Result<JupiterReview, Error>? { quote?.jupiter }

    func requote(_ key: QuoteKey) async {
        guard key.velocity != nil || key.jupiter != nil else { quote = nil; return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        let v = key.velocity.map(model.perps.estimator), j = key.jupiter.map(model.perps.jupiter.estimator)
        let r = await Task.detached(priority: .userInitiated) { (v?(), j?()) }.value
        guard !Task.isCancelled else { return }
        quote = Quote(key: key, velocity: r.0, jupiter: r.1)
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - 32
            let narrow = w < 360
            let rightW = Geo.length(w - 200 - 8)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    marketRow(narrow: narrow)
                    statsRow
                    PerpChartP1(symbol: symbol, timeframe: timeframe, width: w, levels: levels).equatable().padding(.top, 8)
                    HStack(alignment: .top, spacing: 8) {
                        entry.frame(width: 200)
                        VStack(spacing: 0) {
                            if let m = velocity {
                                VelocityBookView(market: m, narrow: rightW < 150) { p in type = .limit; limitText = AmountInput.floor(p, decimals: digits) }
                            } else if jupiter != nil {
                                JupiterMarketPanel(symbol: symbol, narrow: rightW < 150)
                            } else {
                                PerpBookP1(symbol: symbol, narrow: rightW < 150) { p in type = .limit; limitText = AmountInput.floor(p, decimals: digits) }
                                FundingP1(symbol: symbol, width: rightW, narrow: rightW < 150).padding(.top, 14)
                                DataCredit().padding(.horizontal, 4).padding(.top, 8).frame(maxWidth: .infinity, alignment: .leading)
                            }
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
        #if DEBUG
        .sheet(isPresented: Binding(get: { debugTool != nil }, set: { if !$0 { debugTool = nil } })) {
            debugTool.presentationDragIndicator(.hidden).presentationCornerRadius(38).presentationBackground(X.sheet).environment(model)
        }
        #endif
        .sheet(item: $liveSheet) { s in
            PerpReviewSheet(intent: s.intent)
                .presentationDetents([.large]).presentationDragIndicator(.hidden).presentationCornerRadius(38).presentationBackground(X.sheet)
                .environment(model)
        }
        .sheet(item: $jupiterSheet) { s in
            JupiterReviewSheet(intent: s.intent)
                .presentationDetents([.large]).presentationDragIndicator(.hidden).presentationCornerRadius(38).presentationBackground(X.sheet)
                .environment(model)
        }
        .sheet(isPresented: $marketPick) {
            PerpMarketPick(selected: symbol) { a in
                symbol = a.symbol; sizeText = ""; limitText = ""
                leverage = min(leverage, model.perps.market(a.symbol).map(VMath.maxLeverage) ?? a.maxLeverage)
            }
            .presentationDetents([.height(PerpMarketPick.height(model.catalog?.assets.count ?? 0))])
            .presentationDragIndicator(.hidden).presentationCornerRadius(38).presentationBackground(X.sheet)
            .environment(model)
        }
        .sheet(item: $keypad) { t in
            PerpKeypadSheet(title: t == .size ? "Size" : "Limit price", text: t == .size ? $sizeText : $limitText, prefix: "$", decimals: t == .size ? 2 : digits)
                .presentationDetents([.height(470)])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(38)
                .presentationBackground(X.sheet)
        }
        .onAppear {
            leverage = min(leverage, maxLeverage)
            #if DEBUG
            let args = ProcessInfo.processInfo.arguments
            if let i = args.firstIndex(of: "-XLev"), i + 1 < args.count, let v = Double(args[i + 1]) { leverage = min(v, maxLeverage) }
            if args.contains("-XShort") { side = .short }
            if let i = args.firstIndex(of: "-XSize"), i + 1 < args.count { sizeText = args[i + 1] }
            if let i = args.firstIndex(of: "-XLimit"), i + 1 < args.count { type = .limit; limitText = args[i + 1] }
            if let i = args.firstIndex(of: "-XPanel"), i + 1 < args.count { panel = args[i + 1] }
            if args.contains("-XMarketPick") { Task { try? await Task.sleep(for: .seconds(12)); marketPick = true } }
            if args.contains("-XPerpReview") {
                Task {
                    for _ in 0..<60 {
                        try? await Task.sleep(for: .seconds(1))
                        if live, notional > 0 { model.sheet = .confirm(action); return }
                    }
                }
            }
            if let i = args.firstIndex(of: "-XPerpTool"), i + 1 < args.count {
                let tool = args[i + 1]
                Task {
                    for _ in 0..<60 {
                        try? await Task.sleep(for: .seconds(1))
                        guard let (p, _) = model.perps.entries.first(where: { $0.0.symbol == symbol }) else { continue }
                        if let jp = model.perps.jupiter.position(p.id) {
                            debugTool = tool == "close" ? AnyView(JupiterCloseSheet(position: p, held: jp).presentationDetents([.large])) : AnyView(JupiterProtectSheet(position: p, held: jp))
                            return
                        }
                        if let m = model.perps.market(symbol) {
                            debugTool = tool == "close" ? AnyView(PerpCloseSheet(position: p, market: m.index, step: Double(m.stepSize) / 1e9).presentationDetents([.large])) : AnyView(PerpProtectSheet(position: p, market: m.index))
                            return
                        }
                    }
                }
            }
            #endif
        }
        .task(id: quoteKey) { await requote(quoteKey) }
        .onChange(of: live) { _, on in
            if on { leverage = min(leverage, maxLeverage) }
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
        if live {
            for (p, q) in model.perps.entries where p.symbol == symbol {
                out.append(ChartLevel(kind: .entry, name: "Entry", price: p.entry))
                if let l = q.liquidation { out.append(ChartLevel(kind: .liquidation, name: "Liq", price: l)) }
            }
            if case .success(let r) = estimate, let l = r.liquidation { out.append(ChartLevel(kind: .newLiquidation, name: "New", price: Double(l) / 1e6)) }
            if case .success(let r) = jupiterEstimate, let l = r.liquidation { out.append(ChartLevel(kind: .newLiquidation, name: "New", price: Double(l) / 1e6)) }
            return out
        }
        guard AppConfig.mockData else { return out }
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
            Button { marketPick = true } label: {
                HStack(spacing: 8) {
                    CoinIcon(symbol: symbol, size: 24)
                    Text(symbol + "-PERP").font(.x(16, .semibold)).foregroundStyle(X.ink).lineLimit(1).minimumScaleFactor(0.8)
                    if !live { TestTag(small: true) }
                    XIcon(name: .expand, size: 12, color: X.muted)
                }
                .padding(.leading, 8).padding(.trailing, 14)
                .frame(height: 40)
                .background(RaisedShape(radius: 20, small: true))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(symbol + "-PERP")
            .accessibilityHint("Choose market")
            if model.practice && !live { PracticeMark(size: 24).frame(height: 40) }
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

    @ViewBuilder var statsRow: some View {
        let o = model.perps.oracle(symbol)
        let idx = o ?? mark * (1 + (params?.indexBps ?? 0) / 10000)
        let f = velocity.map { $0.fundingRate(price: Int64(((o ?? mark) * 1e6).rounded())) } ?? model.feed?.funding[symbol]?.last ?? params?.funding ?? 0
        let next = "\(velocity.map { Int(($0.nextFunding(at: Int64(model.now.timeIntervalSince1970)) + 59) / 60) } ?? params?.nextFundingMinutes ?? 0)m"
        Group {
            if jupiter != nil {
                HStack(spacing: 14) { stat("Index", Format.price(mark)); stat("Borrow 1h", Format.funding(model.perps.jupiter.borrowRate(symbol))) }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) { stat("Index", Format.price(idx)); stat("Funding 1h", Format.funding(f)); stat("Next", next) }
                    HStack(spacing: 10) { stat("Index", Format.price(idx)); stat("Funding", Format.funding(f)) }
                }
            }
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
        let q = AppConfig.mockData ? model.perpQuotes : nil
        let est = estimate
        let jest = jupiterEstimate
        let check = live ? (notional > 0 ? .ok : .empty) : q?.check(action) ?? .unsupported
        let liveProblem: String? = {
            guard live else { return AppConfig.mockData ? nil : "Perps unavailable" }
            if model.perps.blocked { return "Not available in your region" }
            if case .failure(let e) = est { return (e as? VelocityBuildError).map(PerpProblem.of) ?? "Perps unavailable" }
            if case .failure(let e) = jest, e as? JupiterBuildError != .notEnoughUSDC { return (e as? JupiterBuildError).map(JupiterProblem.of) ?? "Perps unavailable" }
            return nil
        }()
        let short = { () -> Bool in
            if case .failure(let e) = est, e as? VelocityBuildError == .notEnoughUSDT { return true }
            if case .failure(let e) = jest, e as? JupiterBuildError == .notEnoughUSDC { return true }
            return false
        }()
        let stale = live && notional > 0 && self.quote?.key != quoteKey
        let ready = check == .ok && liveProblem == nil && !short
        let review = { () -> VelocityReview? in if case .success(let r) = est { r } else { nil } }()
        let jreview = { () -> JupiterReview? in if case .success(let r) = jest { r } else { nil } }()
        let fee = jupiter != nil ? Double((jreview?.positionFee ?? 0) + (jreview?.impactFee ?? 0) + (jreview?.swapFee ?? 0)) / 1e6
            : live ? Double((review?.exchangeFee ?? 0) + (review?.builderFee ?? 0)) / 1e6 : q?.perpFee(notional: notional, type: type) ?? 0
        let liq = jupiter != nil ? jreview?.liquidation.map { Double($0) / 1e6 } : live ? review?.liquidation.map { Double($0) / 1e6 }
            : notional > 0 ? q?.perpLiquidation(symbol: symbol, side: side, notional: notional, leverage: leverage, price: entryPrice) : nil
        let quote = jupiter != nil ? "USDC" : "USDT"
        return VStack(spacing: 6) {
            PSeg(items: [(Side.long, "Long"), (Side.short, "Short")], selection: $side, height: 30, font: .x(15, .semibold), onColor: { AnyShapeStyle($0 == .long ? X.upDot : X.downDot) })
            HStack {
                PSeg(items: jupiter != nil ? [(OrderType.market, "Market")] : [(OrderType.market, "Market"), (OrderType.limit, "Limit")], selection: $type, width: 62, height: 26)
                Spacer()
                Button {
                    if jupiter != nil {
                        sizeText = AmountInput.floor(model.perps.jupiter.wallet * leverage / (1 + 0.0012 * leverage) * 0.99, decimals: 2)
                    } else if live {
                        let cash = max(0, model.perps.free + model.perps.wallet), rate = 0.0015
                        sizeText = AmountInput.floor(cash * leverage / (1 + rate * leverage) * 0.98, decimals: 2)
                    } else {
                        let cash = model.perpPortfolio.cash, rate = model.catalog?.fees.perpTaker ?? 0
                        sizeText = AmountInput.floor(cash * leverage / (1 + rate * leverage), decimals: 2)
                    }
                } label: {
                    Text("Max").font(.x(13, .heavy)).foregroundStyle(X.ink).padding(.horizontal, 12).frame(height: 32)
                }
                .buttonStyle(DepthPress(radius: 16))
            }
            if orderType == .limit {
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
                if live {
                    @Bindable var perps = model.perps
                    HStack(spacing: 6) {
                        flag("Post only", on: $perps.postOnly)
                        flag("Reduce only", on: $perps.reduceOnly)
                    }
                    .transition(.opacity)
                }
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
                            CoinIcon(symbol: live ? quote : "USDC", size: 22)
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
            LeverageBarP1(symbol: symbol, side: side, leverage: $leverage, maxOverride: jupiter != nil ? maxLeverage : velocity.map(VMath.maxLeverage))
            VStack(spacing: 0) {
                row("Liquidation", liq.map { Format.usd($0, digits: digits) } ?? "None", accent: true)
                if let j = jreview {
                    row("Margin", Format.usd(Double(j.collateralIn) / 1e6))
                } else {
                    row(live && (review?.deposit ?? 0) > 0 ? "From wallet" : "Margin", live && (review?.deposit ?? 0) > 0 ? Format.usd(Double(review?.deposit ?? 0) / 1e6) : Format.usd(notional / leverage))
                }
                row("Fee", Format.usd(fee))
                if live { row(quote + " in wallet", Format.usd(jupiter != nil ? model.perps.jupiter.wallet : model.perps.wallet)) }
            }
            .padding(.horizontal, 2)
            .opacity(stale ? 0.5 : 1)
            .animation(X.fade, value: stale)
            Button { if short { model.openTransferIn() } else { model.sheet = .confirm(action) } } label: {
                Text(short ? "Transfer in " + quote : ready ? (side == .long ? "Review long" : "Review short") : check == .empty ? "Enter a size" : liveProblem ?? CheckText.of(check))
                    .font(.x(16, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(ready || short ? X.paper : X.muted)
                    .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center).frame(height: 48)
                    .background { if !ready && !short { WellShape(radius: 24) } }
            }
            .buttonStyle(DepthPress(radius: 24, ink: true, small: false, flat: !ready && !short))
            .disabled((!ready && !short) || stale)
            .padding(.top, 4)
        }
        .animation(X.easeOut, value: orderType)
    }

    func flag(_ title: String, on: Binding<Bool>) -> some View {
        Button { on.wrappedValue.toggle() } label: {
            Text(title).font(.x(12, .bold)).foregroundStyle(on.wrappedValue ? X.paper : X.ink).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 28)
                .background(Capsule().fill(on.wrappedValue ? AnyShapeStyle(X.inkGradient) : AnyShapeStyle(X.card)))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on.wrappedValue ? .isSelected : [])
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
        if live { livePanel } else { mockPanel }
    }

    @ViewBuilder var livePanel: some View {
        let store = model.perps
        VStack(alignment: .leading, spacing: 8) {
            switch panel {
            case "pos":
                if store.venue == .velocity { VelocityAccountTile() }
                if store.entries.isEmpty { emptyCard("No positions") }
                ForEach(store.entries, id: \.0.id) { PerpPositionCard(position: $0.0, quote: $0.1) }
            case "ord":
                if store.orders.isEmpty && store.jupiter.requests.isEmpty { emptyCard("No open orders") }
                ForEach(store.orders) { o in
                    PerpOrderRow(order: o, name: store.book?.perp[o.market]?.name ?? "") { liveSheet = PerpIntentSheet(intent: .cancel(order: o.id)) }
                }
                ForEach(store.jupiter.requests, id: \.0) { k, r in
                    JupiterRequestRow(request: r, symbol: JupiterMarket.of(custody: r.custody)?.rawValue ?? "") { jupiterSheet = JupiterIntentSheet(intent: .cancel(request: k, r)) }
                }
                if let m = velocity, !store.orders(symbol).isEmpty {
                    Button { liveSheet = PerpIntentSheet(intent: .cancelAll(market: m.index)) } label: {
                        Text("Cancel all " + m.name).font(.x(14, .bold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 44).background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(X.card))
                    }
                    .pressable(0.97)
                }
            default:
                if store.history.isEmpty { emptyCard("Nothing here yet") }
                if store.funding != 0 {
                    HStack { Text("Funding paid and received").font(.x(14)).foregroundStyle(X.muted); Spacer(); Text(Format.signedUSD(store.funding)).font(.x(14, .medium)).foregroundStyle(store.funding >= 0 ? X.up : X.down) }
                        .frame(height: 30).padding(.horizontal, 6)
                }
                ForEach(store.history) { f in
                    HStack(spacing: 12) {
                        CoinIcon(symbol: f.symbol, size: 28)
                        VStack(alignment: .leading, spacing: 3) {
                            Text((f.close ? "Close " : "Open ") + f.side.rawValue + " " + f.symbol + "-PERP").font(.x(15, .bold)).lineLimit(1)
                            Text(Format.hoursAgo(model.now.timeIntervalSince(f.at) / 3600)).font(.x(13, .medium)).foregroundStyle(X.muted)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        VStack(alignment: .trailing, spacing: 3) {
                            Text(Format.quantity(f.size, digits: 4) + " " + f.symbol).font(.x(15, .medium))
                            HStack(spacing: 4) { if let p = f.pnl { Text(Format.signedUSD(p)).foregroundStyle(p >= 0 ? X.up : X.down) }; Text(Format.price(f.price)).foregroundStyle(X.muted) }.font(.x(13, .medium))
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

    @ViewBuilder var mockPanel: some View {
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

struct PerpChartP1: View, Equatable {
    let symbol: String
    let timeframe: Timeframe
    let width: CGFloat
    let levels: [ChartLevel]
    @Environment(AppModel.self) private var model

    static func == (a: Self, b: Self) -> Bool { a.symbol == b.symbol && a.timeframe == b.timeframe && a.width == b.width && a.levels == b.levels }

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
                    let vh = k.map { vmax > 0 && $0.volume.isFinite ? max(1, Int((min(1, $0.volume / vmax) * 10).rounded())) : 1 } ?? 0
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

        static func raw(_ p: Double, _ hi: Double, _ lo: Double) -> Int {
            let f = (p - lo) / (hi - lo)
            return f.isFinite ? Int(((1 - min(11, max(-10, f))) * 39).rounded()) : 20
        }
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
                    let h = mx > 0 ? Int((Geo.unit(abs(v) / mx) * 6).rounded()) : 0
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
    var maxOverride: Double? = nil
    @Environment(AppModel.self) private var model
    let quads = 22

    var body: some View {
        let a = model.catalog?.asset(symbol), pp = model.catalog?.perps[symbol]
        let minL = pp?.minLeverage ?? 1, maxL = maxOverride ?? a?.maxLeverage ?? 10, step = pp?.leverageStep ?? 0.1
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
                kv("Margin ratio", worst.map { Format.apy($0.0, digits: 0) } ?? "None")
                kv("To liquidation", worst.map { String(format: "%.1f%%", $0.1 * 100) } ?? "None")
                HStack(spacing: 8) {
                    Text("Margin used").font(.x(14)).foregroundStyle(X.muted).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 2) { ForEach(0..<18, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(Double(i) < f * 18 ? X.ink : X.off).frame(width: 6, height: 6) } }
                    Text(Format.apy(f, digits: 0)).font(.x(14, .medium)).monospacedDigit()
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
    var quote: PositionQuote? = nil
    @Environment(AppModel.self) private var model
    @State private var tool: Tool?

    enum Tool: String, Identifiable { case close, protect; var id: String { rawValue } }

    var jupiter: JupiterPosition? { quote == nil ? nil : model.perps.jupiter.position(position.id) }

    var body: some View {
        let a = model.catalog?.asset(position.symbol), mark = quote?.mark ?? model.prices[position.symbol], mmr = a?.maintenance ?? 0.05
        let pnl = quote?.pnl ?? PerpMath.pnl(side: position.side, size: position.size, entry: position.entry, mark: mark)
        let liq = quote.map(\.liquidation) ?? PerpMath.liquidation(side: position.side, size: position.size, entry: position.entry, margin: position.margin + position.funding, maintenance: mmr)
        let ratio = min(1, max(0, quote?.marginRatio ?? PerpMath.marginRatio(size: position.size, mark: mark, equity: position.margin + position.funding + pnl, maintenance: mmr)))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                CoinIcon(symbol: position.symbol, size: 28)
                Text(position.symbol + "-PERP").font(.x(16, .bold)).lineLimit(1)
                if model.practice && quote == nil { PracticeMark(size: 16) }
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
                GridRow { kv("Liquidation", liq.map(Format.price) ?? "None", accent: true); kv("Margin", Format.usd(position.margin)); kv("Ratio", Format.apy(ratio, digits: 0)) }
            }
            if let jp = jupiter {
                let triggers = model.perps.jupiter.triggers(jp)
                if !triggers.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(triggers, id: \.0) { _, r in
                            let tp = r.triggerAbove == (jp.side == .long)
                            Text((tp ? "TP " : "SL ") + Format.price(Double(r.triggerPrice ?? 0) / 1e6)).font(.x(13, .semibold)).foregroundStyle(tp ? X.up : X.down).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 22).padding(.top, 8)
                }
            } else if quote != nil, let m = model.perps.market(position.symbol) {
                let triggers = model.perps.orders.filter { $0.market == m.index && ($0.kind == .triggerMarket || $0.kind == .triggerLimit) }
                if !triggers.isEmpty {
                    HStack(spacing: 12) {
                        ForEach(triggers) { o in
                            Text((o.takesProfit ? "TP " : "SL ") + Format.price(Double(o.triggerPrice) / 1e6)).font(.x(13, .semibold)).foregroundStyle(o.takesProfit ? X.up : X.down).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                    .frame(height: 22).padding(.top, 8)
                }
            }
            HStack(spacing: 8) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 2) { ForEach(0..<12, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(Double(i) < ratio * 12 ? X.ink : X.off).frame(width: 6, height: 6) } }
                    Color.clear.frame(width: 0, height: 6)
                }
                Spacer(minLength: 0)
                if quote != nil, jupiter == nil {
                    Button { model.sheet = .margin(position.id) } label: {
                        Text("Add").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 14).frame(height: 36)
                    }
                    .buttonStyle(DepthPress(radius: 18))
                    .fixedSize()
                }
                if quote != nil {
                    Button { tool = .protect } label: {
                        Text("TP/SL").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 14).frame(height: 36)
                    }
                    .buttonStyle(DepthPress(radius: 18))
                    .fixedSize()
                }
                Button { if quote != nil { tool = .close } else { model.sheet = .confirm(.closePosition(id: position.id)) } } label: {
                    Text("Close").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 14).frame(height: 36)
                }
                .buttonStyle(DepthPress(radius: 18))
                .fixedSize()
            }
            .frame(height: 36)
            .padding(.top, 10)
        }
        .padding(16)
        .raised(X.r1)
        .sheet(item: $tool) { t in
            Group {
                if let jp = jupiter {
                    switch t {
                    case .close: JupiterCloseSheet(position: position, held: jp).presentationDetents([.large])
                    case .protect: JupiterProtectSheet(position: position, held: jp)
                    }
                } else if let m = model.perps.market(position.symbol) {
                    switch t {
                    case .close: PerpCloseSheet(position: position, market: m.index, step: Double(m.stepSize) / 1e9).presentationDetents([.large])
                    case .protect: PerpProtectSheet(position: position, market: m.index)
                    }
                }
            }
            .presentationDragIndicator(.hidden).presentationCornerRadius(38).presentationBackground(X.sheet)
            .environment(model)
        }
    }

    func kv(_ l: String, _ v: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l).font(.x(12)).foregroundStyle(X.muted)
            Rolling(text: v, font: .x(14, .medium), color: accent ? X.accent : X.ink).minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct PerpMarketPick: View {
    let selected: String
    let pick: (Asset) -> Void
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    static let rowHeight: CGFloat = 56
    static func height(_ n: Int) -> CGFloat { min(30 + 26 + 12 + CGFloat(n) * rowHeight + 20, UIScreen.main.bounds.height * 0.85) }

    func live(_ s: String) -> Double? {
        let p = model.perps
        switch p.venue {
        case .velocity: return p.market(s) != nil ? p.mark(s) : nil
        case .jupiter: return p.jupiter.custody(s) != nil ? p.jupiter.price(s) : nil
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Markets").font(.x(22, .heavy)).lineLimit(1).frame(height: 26).padding(.top, 30)
            let rows = (model.catalog?.assets ?? []).map { a in
                let px = live(a.symbol).flatMap { $0 > 0 ? $0 : nil }
                return (asset: a, price: px ?? model.prices[a.symbol], open: AppConfig.mockData || px != nil)
            }
            let ordered = rows.filter(\.open) + rows.filter { !$0.open }
            ScrollView {
                VStack(spacing: 0) {
                    ForEach(ordered, id: \.asset.id) { r in row(r.asset, price: r.price, open: r.open) }
                }
                .animation(X.easeOut, value: ordered.map(\.asset.symbol))
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
            .scrollClipDisabled()
        }
        .padding(.horizontal, 20)
        .frame(maxHeight: .infinity, alignment: .top)
        .background { Button("") { dismiss() }.keyboardShortcut(.cancelAction).opacity(0).accessibilityHidden(true) }
    }

    func row(_ a: Asset, price: Double, open: Bool) -> some View {
        let on = a.symbol == selected
        return Button { pick(a); dismiss() } label: {
            let name = Text(a.symbol + "-PERP").font(.x(16, .bold)).foregroundStyle(on ? X.paper : X.ink).lineLimit(1).truncationMode(.tail)
            let tag = Text("Unavailable").font(.x(12, .semibold)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
                .padding(.horizontal, 8).frame(height: 22).background(on ? X.card : X.well, in: Capsule())
            HStack(spacing: 12) {
                CoinIcon(symbol: a.symbol, size: 28)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        name.fixedSize().frame(maxWidth: .infinity, alignment: .leading)
                        if !open { tag }
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        name.frame(maxWidth: .infinity, alignment: .leading)
                        if !open { tag }
                    }
                }
                Text(price > 0 ? Format.price(price) : "").font(.x(15, .semibold)).monospacedDigit().foregroundStyle(on ? X.paper : X.ink)
                    .lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 14)
            .frame(height: Self.rowHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle(ink: on))
        .opacity(open || on ? 1 : 0.5)
        .disabled(!open)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityValue(open ? Format.price(price) : "Unavailable")
    }
}

struct PerpKeypadSheet: View {
    let title: String
    @Binding var text: String
    let prefix: String
    let decimals: Int
    @Environment(\.dismiss) private var dismiss
    @State private var typed: String?

    var shown: String { typed ?? text }

    var body: some View {
        VStack(spacing: 10) {
            Text(title).font(.x(17, .bold)).foregroundStyle(X.muted).padding(.top, 26)
            Text(shown.isEmpty ? prefix + "0" : Format.typedAmount(shown, prefix: prefix))
                .font(.x(54, .heavy)).tracking(-1.6).monospacedDigit()
                .foregroundStyle(shown.isEmpty ? X.dim : X.ink)
                .lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(.numericText())
                .animation(X.easeOut, value: shown)
                .frame(height: 72)
                .padding(.horizontal, 20)
            Keypad(allowDot: decimals > 0, keyHeight: 52) { press($0) }
                .padding(.horizontal, 16)
            PrimaryButton(title: "Done") { flush(); dismiss() }.padding(.horizontal, 20)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        // The trade screen behind re-renders on every write, so keys land here first and reach it once typing pauses.
        .task(id: typed) {
            guard typed != nil else { return }
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { flush() }
        }
        .onDisappear { flush() }
    }

    func press(_ k: String) { typed = AmountInput.press(k, to: shown, maxDecimals: decimals) }
    func flush() { if let t = typed, t != text { text = t } }
}
