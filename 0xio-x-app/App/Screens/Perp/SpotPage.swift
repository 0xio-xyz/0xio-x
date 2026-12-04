import SwiftUI
import XKit

struct SpotPage: View {
    let symbol: String
    @Environment(AppModel.self) private var model
    @State private var side: SpotSide = .buy
    @State private var text = ""
    @State private var usd = true
    @State private var pair: SpotPair?
    @State private var pairFailed = false
    @State private var quote: SwapQuote?
    @State private var quoteFailed = false
    @State private var review: ReviewKey?

    struct ReviewKey: Identifiable, Equatable {
        let pair: SpotPair
        let side: SpotSide
        let amount: UInt64
        var id: String { "\(side)-\(pair.output.mint.base58)-\(amount)" }
    }

    struct QuoteKey: Equatable {
        let pair: SpotPair?
        let amount: UInt64
    }

    var store: SpotStore { model.spot }
    var price: Double { model.prices[symbol] }
    var balances: Portfolio { model.plainPortfolio }
    var cash: Double { balances.cash }
    var held: Double {
        let h = balances.holdings[symbol] ?? 0
        return symbol == "SOL" ? max(0, h - Double(SpotStore.keepLamports) / 1e9) : h
    }
    var typed: Double { AmountInput.value(text) }
    var usdIn: Double { usd ? typed : typed * price }
    var available: Double { side == .buy ? cash : held * price }
    var tokenDigits: Int { min(pair.map { side == .buy ? $0.output.decimals : $0.input.decimals } ?? 4, model.catalog?.asset(symbol)?.quantityDigits ?? 4) }

    var amount: UInt64 {
        guard let p = pair, price > 0 else { return 0 }
        let v = side == .buy ? usdIn : (usd ? typed / price : typed)
        let scaled = (v * pow(10, Double(p.input.decimals))).rounded(.down)
        return scaled.isFinite && scaled > 0 ? UInt64(scaled) : 0
    }

    var status: (title: String, enabled: Bool, cash: Bool) {
        let verb = side == .buy ? "Review buy" : "Review sell"
        if !store.usable || pairFailed { return (verb, false, false) }
        if side == .buy && cash <= 0 { return ("Add cash", true, true) }
        if side == .sell && held <= 0 { return ("No " + symbol + " to sell", false, false) }
        if usdIn <= 0 { return ("Enter an amount", false, false) }
        if usdIn > available * (1 + 1e-9) { return ("Not enough " + (side == .buy ? "USDC" : symbol), false, false) }
        return (verb, pair != nil, false)
    }

    var body: some View {
        GeometryReader { geo in
            let short = geo.size.height < 600
            VStack(spacing: 0) {
                PSeg(items: [(SpotSide.buy, "Buy"), (SpotSide.sell, "Sell")], selection: $side, onColor: { AnyShapeStyle($0 == .buy ? X.upDot : X.downDot) })
                amountRow.frame(height: short ? 52 : 64).padding(.top, 4)
                chips
                VStack(spacing: 0) {
                    row("Price") { Rolling(text: price > 0 ? Format.price(price) : " ", font: .x(.value, .semibold), tick: price) }
                    row(side == .buy ? "You get" : "You receive") { Text(getText).font(.x(.value, .semibold)).monospacedDigit().opacity(quote == nil && amount > 0 ? 0.5 : 1) }
                    row("0xio fee") { Text("None").font(.x(.value, .semibold)) }
                    row("Available") { Text(side == .buy ? Format.usd(cash) + " USDC" : Format.quantity(held, digits: tokenDigits) + " " + symbol).font(.x(.value, .semibold)) }
                }
                .padding(.top, 6)
                Text(problem ?? " ").font(.x(.value)).foregroundStyle(X.down).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading).frame(height: 24)
                strip.frame(maxHeight: .infinity)
                Keypad(allowDot: true) { press($0) }
                let s = status
                InkKey(title: s.title, fill: s.enabled && !s.cash ? (side == .buy ? X.upDot : X.downDot) : nil, enabled: s.enabled) {
                    if s.cash { model.sheet = .cash } else if let p = pair, amount > 0 { review = ReviewKey(pair: p, side: side, amount: amount) }
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, short ? 8 : 16)
        }
        .task(id: "\(symbol)-\(side)-\(model.lend.snapshot?.reserves.count ?? 0)") { await resolve() }
        .task(id: QuoteKey(pair: pair, amount: amount)) { await requote() }
        .onChange(of: side) { _, _ in text = ""; quote = nil }
        #if DEBUG
        .task {
            if let a = DebugScene.arg("-XSpotAmt") { text = a }
            if DebugScene.arg("-XSpotSell") != nil { side = .sell }
            guard DebugScene.arg("-XSpotReview") != nil else { return }
            for _ in 0..<40 {
                try? await Task.sleep(for: .seconds(1))
                if let p = pair, amount > 0, quote != nil { review = ReviewKey(pair: p, side: side, amount: amount); return }
            }
        }
        #endif
        .sheet(item: $review) { k in
            SpotReviewSheet(key: k, symbol: symbol)
                .presentationDetents([.large]).presentationDragIndicator(.hidden).presentationCornerRadius(38).presentationBackground(X.sheet)
                .environment(model)
        }
    }

    var problem: String? {
        if !store.usable { return "Spot trades run on Solana mainnet" }
        if pairFailed { return symbol + " cannot be traded right now" }
        if quoteFailed { return "No route for this amount" }
        return nil
    }

    var getText: String {
        guard amount > 0, let p = pair else { return side == .buy ? "0 " + symbol : "$0.00 USDC" }
        if let q = quote {
            let out = Double(q.outAmount) / pow(10, Double(p.output.decimals))
            return side == .buy ? Format.quantity(out, digits: tokenDigits) + " " + symbol : Format.usd(out) + " USDC"
        }
        return side == .buy ? Format.quantity(price > 0 ? usdIn / price : 0, digits: tokenDigits) + " " + symbol : Format.usd(usdIn) + " USDC"
    }

    var amountRow: some View {
        HStack(spacing: 10) {
            Text(text.isEmpty ? (usd ? "$0" : "0") : (usd ? Format.typedAmount(text, prefix: "$") : text))
                .font(.x(.display)).tracking(-0.6).monospacedDigit().foregroundStyle(text.isEmpty ? X.dim : X.ink).lineLimit(1).minimumScaleFactor(0.5)
            Button { flip() } label: {
                Text(usd ? "USD" : symbol).font(.x(.value, .semibold)).foregroundStyle(X.ink).padding(.horizontal, 10).frame(height: 28)
            }
            .buttonStyle(DepthPress(radius: 14))
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }

    var chips: some View {
        HStack(spacing: 6) {
            ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { f in
                Button { fill(f) } label: {
                    Text(f == 1 ? "Max" : "\(Int(f * 100))%").font(.x(.value, .semibold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 28)
                }
                .buttonStyle(DepthPress(radius: 12))
            }
        }
    }

    func row<V: View>(_ label: String, @ViewBuilder _ value: () -> V) -> some View {
        HStack {
            Text(label).font(.x(.value, .regular)).foregroundStyle(X.muted).lineLimit(1)
            Spacer(minLength: 8)
            value().lineLimit(1)
        }
        .frame(height: 26)
    }

    var strip: some View {
        GeometryReader { g in
            if g.size.height >= 80 {
                VStack(alignment: .leading, spacing: 6) {
                    let ch = model.feed?.change(symbol) ?? 0
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(symbol).font(.x(.caption)).foregroundStyle(X.muted)
                        Rolling(text: Format.price(price), font: .x(.value, .semibold), tick: price)
                        Text(Format.percent(ch)).font(.x(.value, .semibold)).foregroundStyle(ch >= 0 ? X.up : X.down)
                    }
                    SpotDots(values: model.feed?.series[symbol] ?? []).frame(maxHeight: 110)
                }
                .frame(maxHeight: .infinity, alignment: .bottom)
                .padding(.bottom, 8)
            }
        }
    }

    func press(_ k: String) {
        text = AmountInput.press(k, to: text, maxDecimals: usd ? 2 : tokenDigits)
    }

    func flip() {
        let v = usdIn
        usd.toggle()
        text = v > 0 && price > 0 ? AmountInput.floor(usd ? v : v / price, decimals: usd ? 2 : tokenDigits) : ""
    }

    func fill(_ f: Double) {
        guard price > 0 else { return }
        let v = available * f
        text = v > 0 ? AmountInput.floor(usd ? v : (side == .buy ? v / price : held * f), decimals: usd ? 2 : tokenDigits) : ""
    }

    func resolve() async {
        pair = nil
        pairFailed = false
        guard store.usable, let c = model.catalog else { return }
        let reserves = model.lend.snapshot?.reserves ?? []
        func raw(_ s: String) -> (PublicKey, Int?)? {
            if let r = reserves.first(where: { $0.name == s }) { return (r.mint, r.decimals) }
            if s == "SOL" { return (SwapProgram.wrappedSOL, 9) }
            return c.asset(s)?.mint.flatMap(PublicKey.init(base58:)).map { ($0, nil) }
        }
        guard let u = raw(ChainPortfolio.cashSymbol), let t = raw(symbol) else { pairFailed = true; return }
        do {
            let cashMint = try await store.mint(u.0, decimals: u.1), token = try await store.mint(t.0, decimals: t.1)
            guard !Task.isCancelled else { return }
            pair = side == .buy ? SpotPair(input: cashMint, output: token) : SpotPair(input: token, output: cashMint)
        } catch where !Task.isCancelled {
            pairFailed = true
        } catch {}
    }

    func requote() async {
        quoteFailed = false
        guard let p = pair, amount > 0 else { quote = nil; return }
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        do {
            let q = try await store.quote(p, amount: amount)
            guard !Task.isCancelled else { return }
            quote = q
        } catch where !Task.isCancelled {
            quote = nil
            quoteFailed = true
        } catch {}
    }
}

struct SpotDots: View {
    let values: [Double]
    var body: some View {
        Canvas { ctx, size in
            guard values.count > 1, let lo = values.min(), let hi = values.max() else { return }
            let pitch: CGFloat = 5, cols = Int(size.width / pitch), rows = Int(size.height / pitch)
            guard cols > 1, rows > 1 else { return }
            for c in 0..<cols {
                let v = values[min(values.count - 1, c * values.count / cols)]
                let r = Int(((v - lo) / max(hi - lo, 1e-9)) * Double(rows - 1))
                let up = values.last ?? 0 >= values.first ?? 0
                for k in 0...r {
                    let rect = CGRect(x: CGFloat(c) * pitch, y: size.height - CGFloat(k + 1) * pitch, width: 3, height: 3)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: 0.7), with: .color(k == r ? (c == cols - 1 ? X.accent : X.ink) : (up ? X.upDot : X.downDot).opacity(0.18)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}

struct SpotReviewSheet: View {
    let key: SpotPage.ReviewKey
    let symbol: String
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var slippage: UInt16 = 50
    @State private var prepared: PreparedSpot?
    @State private var problem: String?
    @State private var bound: Scope?
    @State private var stage: Stage = .review

    enum Stage: Equatable { case review, face, result }

    var store: SpotStore { model.spot }
    var buy: Bool { key.side == .buy }
    var title: String { buy ? "Review buy" : "Review sell" }
    var verb: String { buy ? "Slide to buy" : "Slide to sell" }

    var body: some View {
        ZStack {
            switch stage {
            case .review: review.transition(.opacity)
            case .face: VStack(spacing: 14) { FaceGlyph(size: 72); Text("Face ID").font(.x(.display)) }.padding(.bottom, 120).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            case .result: SpotResult(symbol: symbol) { store.job = nil; dismiss() }.transition(.opacity)
            }
        }
        .animation(X.fade, value: stage)
        .task(id: slippage) { await prepare() }
        .interactiveDismissDisabled(stage == .face || store.job?.state == .sending)
        .onAppear { bound = model.scope }
    }

    func amount(_ raw: UInt64, _ m: SwapMint) -> Double { Double(raw) / pow(10, Double(m.decimals)) }
    func text(_ raw: UInt64, _ m: SwapMint) -> String {
        m.mint == key.pair.output.mint && buy || m.mint == key.pair.input.mint && !buy
            ? Format.quantity(amount(raw, m), digits: min(m.decimals, 6)) + " " + symbol
            : Format.group(amount(raw, m), digits: 2) + " USDC"
    }

    var review: some View {
        VStack(spacing: 0) {
            SheetTitle(text: title)
            ScrollView {
                VStack(spacing: 10) {
                    KVCard { rows }
                        .opacity(prepared == nil && problem == nil ? 0.5 : 1)
                        .animation(X.fade, value: prepared != nil)
                    HStack {
                        Text("Max slippage").font(.x(.body, .regular)).foregroundStyle(X.muted)
                        Spacer()
                        PSeg(items: [(UInt16(50), "0.5%"), (UInt16(100), "1%"), (UInt16(200), "2%")], selection: $slippage, width: 54)
                    }
                    .padding(.horizontal, 16).frame(height: 44)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            Text(problem ?? " ").font(.x(.value)).foregroundStyle(X.down).lineLimit(2).minimumScaleFactor(0.8).multilineTextAlignment(.center).frame(height: 40).padding(.top, 6)
            ZStack {
                if prepared != nil, problem == nil {
                    SlideToConfirm(label: verb) { confirm() }.transition(.opacity)
                } else {
                    Text(verb).font(.x(.title)).foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 64).well(32)
                }
            }
            .frame(height: 64)
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder var rows: some View {
        if let p = prepared {
            let r = p.review, i = key.pair.input, o = key.pair.output
            KVRow("You pay", text(r.inAmount, i))
            KVRow(buy ? "You get" : "You receive", text(r.quotedOut, o))
            KVRow("Minimum received", text(r.minimumOut, o))
            KVRow("Slippage", Format.group(Double(r.slippageBps) / 100, digits: r.slippageBps % 100 == 0 ? 0 : 1) + "%")
            if p.quote.priceImpact >= 0.0001 { KVRow("Price impact", Format.group(p.quote.priceImpact * 100, digits: 2) + "%") }
            KVRow("Route", p.quote.route.prefix(2).joined(separator: " and "))
            KVRow("Route fee", "In the price")
            KVRow("0xio fee", "None")
            if p.rent > 0 { KVRow("Token account", PredictFormat.sol(p.rent) + " SOL") }
            KVRow("Network fee", PredictFormat.sol(r.networkFee) + " SOL")
            KVRow("Network", PredictNetwork.label(JupiterBook.network))
            KVRow("Program", PredictFormat.mid(SwapProgram.id.base58), mono: true)
        } else {
            ForEach(0..<8, id: \.self) { _ in KVRow(" ", " ") }
        }
    }

    func prepare() async {
        prepared = nil
        problem = nil
        do {
            prepared = try await store.prepare(key.pair, side: key.side, symbol: symbol, amount: key.amount, slippageBps: slippage, sol: model.predict.sol ?? 0)
        } catch _ where Task.isCancelled {
        } catch let e as SwapError {
            problem = SpotProblem.of(e)
        } catch {
            problem = "Could not reach Solana"
        }
    }

    func confirm() {
        guard let p = prepared else { return }
        guard Date().timeIntervalSince(p.at) < SpotStore.freshSeconds - 5 else {
            Task { await prepare() }
            return
        }
        stage = .face
        Task {
            guard await Biometrics.confirm(title) else { stage = .review; problem = "Not approved"; return }
            guard model.scope == bound else { stage = .review; problem = "Wallet changed"; return }
            stage = .result
            await store.submit(p, bound: bound)
        }
    }
}

enum SpotProblem {
    static func of(_ e: SwapError) -> String {
        switch e {
        case .unavailable: "Spot unavailable"
        case .badQuote: "No route for this amount"
        case .badMint: "This token could not be checked"
        case .notEnough: "Not enough balance"
        case .notEnoughSOL: "Not enough SOL for the network fee"
        case .fee: "The route adds a fee we did not approve"
        case .badTransaction, .wrongPayer, .unknownProgram, .wrongAccount, .mismatch: "The swap did not match the quote"
        }
    }
}

struct SpotResult: View {
    let symbol: String
    let done: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        if let j = model.spot.job { page(j) } else { Color.clear }
    }

    func page(_ j: SpotJob) -> some View {
        let buy = j.prepared.side == .buy
        let quiet: Bool = { if case .failed = j.state { true } else { j.state == .notConfirmed } }()
        let title: String = switch j.state {
        case .sending: buy ? "Buying" : "Selling"
        case .confirmed: buy ? "Bought" : "Sold"
        case .failed: buy ? "Not bought" : "Not sold"
        case .notConfirmed: "Not confirmed"
        }
        return VStack(spacing: 0) {
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                MarkView(size: 72).opacity(quiet ? 0.5 : 1)
                Text(title).font(.x(.display)).tracking(-0.5).padding(.top, 14).contentTransition(.opacity)
                Text(symbol).font(.x(.body, .regular)).foregroundStyle(X.muted).padding(.top, 6)
                Group {
                    switch j.state {
                    case .sending:
                        HStack(spacing: 12) { Text("Confirming on Solana"); LoadingDots() }
                            .font(.x(.body)).foregroundStyle(X.muted).frame(maxWidth: 320).frame(height: 44).background(Capsule().fill(X.card))
                    case .confirmed(let s):
                        Text("Confirmed in \(s) s").font(.x(.body)).foregroundStyle(X.paper).frame(maxWidth: 320).frame(height: 44).background(Capsule().fill(X.ink))
                    case .failed(let why):
                        note(why == .slippage ? "The price moved past your limit. Nothing was spent." : why == .onChain ? "It failed on Solana. Only the network fee was spent."
                             : why == .funds ? "Not enough balance for this. Nothing was spent." : "Nothing was spent.")
                    case .notConfirmed:
                        note("Could not check whether this went through. Check your balance before trying again.")
                    }
                }
                .frame(height: 64, alignment: .top).padding(.top, 22)
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 8) {
                if j.state == .sending { Color.clear.frame(height: 44) } else { InkKey(title: "Done", action: done) }
                if case .confirmed = j.state, let s = j.signature, let u = PredictNetwork.explorer(s, chain: JupiterBook.network) {
                    Button { UIApplication.shared.open(u) } label: { Text("View on Solscan").font(.x(.body)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 44) }.pressable(0.97)
                }
            }
            .frame(height: 104, alignment: .top).padding(.horizontal, 16).padding(.bottom, 8)
        }
        .animation(X.fade, value: j.state)
        .sensoryFeedback(.success, trigger: { if case .confirmed = j.state { true } else { false } }())
    }

    func note(_ t: String) -> some View {
        Text(t).font(.x(.value, .regular)).foregroundStyle(X.down).multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 300).fixedSize(horizontal: false, vertical: true)
    }
}
