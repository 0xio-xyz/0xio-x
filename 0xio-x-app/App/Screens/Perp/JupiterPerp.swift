import SwiftUI
import XKit

extension JupiterIntent {
    func slippage(_ bps: UInt64) -> JupiterIntent {
        switch self {
        case let .open(m, s, c, l, _): .open(market: m, side: s, collateral: c, leverage: l, slippageBps: bps)
        case let .decrease(m, s, size, _): .decrease(market: m, side: s, sizeUsd: size, slippageBps: bps)
        case let .close(m, s, _): .close(market: m, side: s, slippageBps: bps)
        case .trigger, .cancel, .edit: self
        }
    }

    var usesSlippage: Bool {
        switch self {
        case .open, .decrease, .close: true
        case .trigger, .cancel, .edit: false
        }
    }
}

struct JupiterIntentSheet: Identifiable {
    let intent: JupiterIntent
    var id: String { "\(intent)" }
}

enum JupiterProblem {
    static func of(_ e: JupiterBuildError) -> String {
        switch e {
        case .unavailable: "Perps unavailable"
        case .closed: "Market closed"
        case .staleOracle: "Prices are stale right now"
        case .tooSmall: "At least $10 of collateral"
        case .noPosition: "No position to close"
        case .notEnoughUSDC: "Not enough USDC"
        case .notEnoughSOL: "Not enough SOL for the network fee"
        case .overLeverage: "Over " + Format.leverageShort(JupiterTrade.maxLeverage) + " leverage"
        case .overCapacity: "Over the market size limit"
        case .badTrigger: "Trigger is on the wrong side of the price"
        case .notCancellable: "This order cannot be cancelled yet"
        }
    }
}

struct JupiterReviewSheet: View {
    let intent: JupiterIntent
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var frozen: JupiterIntent?
    @State private var slippage: UInt64 = 100
    @State private var counter = UInt64.random(in: 1...UInt64.max)
    @State private var prepared: PreparedJupiter?
    @State private var problem: String?
    @State private var bound: Scope?
    @State private var stage: PerpReviewSheet.Stage = .review

    var store: JupiterStore { model.perps.jupiter }
    var current: JupiterIntent { (frozen ?? intent).slippage(slippage) }

    var body: some View {
        ZStack {
            switch stage {
            case .review: review.transition(.opacity)
            case .face: VStack(spacing: 14) { FaceGlyph(size: 72); Text("Face ID").font(.x(.display)) }.padding(.bottom, 120).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            case .result: JupiterResult { finish() }.transition(.opacity)
            }
        }
        .animation(X.fade, value: stage)
        .task(id: current) { await prepare() }
        .interactiveDismissDisabled(stage == .face || store.job?.state == .sending || store.job?.state == .keeper)
        .onAppear {
            if frozen == nil { frozen = intent }
            bound = model.scope
        }
    }

    var title: String {
        switch current {
        case let .open(_, side, _, _, _): side == .long ? "Review long" : "Review short"
        case .decrease, .close: "Review close"
        case let .trigger(_, _, kind, _): kind == .takeProfit ? "Take profit" : "Stop loss"
        case .cancel: "Cancel order"
        case .edit: "Review edit"
        }
    }

    var verb: String {
        switch current {
        case let .open(_, side, _, _, _): side == .long ? "Slide to long" : "Slide to short"
        case .decrease, .close: "Slide to close"
        case .trigger: "Slide to set"
        case .cancel: "Slide to cancel"
        case .edit: "Slide to update"
        }
    }

    var review: some View {
        VStack(spacing: 0) {
            SheetTitle(text: title)
            ScrollView {
                VStack(spacing: 10) {
                    KVCard { rows(prepared?.trade.review) }
                        .opacity(prepared == nil && problem == nil ? 0.5 : 1)
                        .animation(X.fade, value: prepared != nil)
                    if current.usesSlippage { slippageRow }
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

    var slippageRow: some View {
        HStack {
            Text("Max slippage").font(.x(.body, .regular)).foregroundStyle(X.muted)
            Spacer()
            PSeg(items: [(UInt64(50), "0.5%"), (UInt64(100), "1%"), (UInt64(200), "2%")], selection: $slippage, width: 54)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    func usd(_ v: UInt64) -> String { Format.usd(Double(v) / 1e6) }
    func usdc(_ v: UInt64) -> String { Format.group(Double(v) / 1e6, digits: 2) + " USDC" }
    func price(_ v: UInt64) -> String { Format.price(Double(v) / 1e6) }

    @ViewBuilder func rows(_ r: JupiterReview?) -> some View {
        if let r {
            let symbol = r.market
            KVRow("Venue", r.venue)
            KVRow("Market", symbol + "-PERP")
            switch r.kind {
            case .open:
                KVRow("Side", r.side == .long ? "Long" : "Short", color: r.side == .long ? X.up : X.down)
                KVRow("Pay", usdc(r.collateralIn))
                KVRow("Size", usd(r.sizeUsdDelta))
                if let l = r.leverage { KVRow("Leverage", Format.leverageShort((l * 100).rounded() / 100)) }
                KVRow("Order", "Market, filled by keeper")
                KVRow("Expected price", price(r.estimatedPrice))
                if let l = r.limitPrice { KVRow(r.side == .long ? "Max price" : "Min price", price(l)) }
                if let o = r.minimumOut, let d = store.custody(symbol)?.decimals { KVRow("Min " + symbol + " from swap", Format.quantity(Double(o) / pow(10, Double(d)), digits: 6) + " " + symbol) }
                KVRow("Open fee", usd(r.positionFee + r.impactFee))
                if r.swapFee > 0 { KVRow("Swap fee", usd(r.swapFee)) }
                if r.borrowFee > 0 { KVRow("Borrow fee due", usd(r.borrowFee)) }
                KVRow("Liquidation", r.liquidation.map(price) ?? "None", color: X.accent)
            case .decrease, .close:
                KVRow("Closing", r.side == .long ? "Long" : "Short", color: r.side == .long ? X.up : X.down)
                KVRow("Size", usd(r.sizeUsdDelta))
                if r.kind == .decrease { KVRow("Collateral out", usd(r.collateralUsdDelta)) }
                KVRow("Order", "Market, filled by keeper")
                KVRow("Expected price", price(r.estimatedPrice))
                if let l = r.limitPrice { KVRow(r.side == .long ? "Min price" : "Max price", price(l)) }
                KVRow("Close fee", usd(r.positionFee + r.impactFee))
                if r.borrowFee > 0 { KVRow("Borrow fee", usd(r.borrowFee)) }
                if r.swapFee > 0 { KVRow("Swap fee", usd(r.swapFee)) }
                if let p = r.pnl { KVRow("Expected P&L", Format.signedUSD(Double(p) / 1e6), color: p >= 0 ? X.up : X.down) }
                if let g = r.receive { KVRow("You get about", usdc(g)) }
                if let l = r.liquidation { KVRow("Liquidation after", price(l), color: X.accent) }
            case .takeProfit, .stopLoss:
                KVRow("Closing", r.side == .long ? "Long" : "Short", color: r.side == .long ? X.up : X.down)
                KVRow("Size", usd(r.sizeUsdDelta))
                KVRow("Trigger price", r.triggerPrice.map(price) ?? "")
                KVRow("Fills", "At market, whole position")
                KVRow("Close fee", usd(r.positionFee + r.impactFee))
                if let p = r.pnl { KVRow("P&L at trigger", Format.signedUSD(Double(p) / 1e6), color: p >= 0 ? X.up : X.down) }
                if let g = r.receive { KVRow("You get about", usdc(g)) }
            case .edit:
                if let e = r.edit {
                    EditCompare(edit: e, title: OrderEditText.kind(e.kind) + " " + symbol, size: { Format.usd($0) })
                    KVRow("Transaction", e.inPlace ? "Modify order" : "Cancel and replace")
                }
            case .cancel:
                if let side = r.side { KVRow("Side", side == .long ? "Long" : "Short") }
                if let t = r.triggerPrice { KVRow("Trigger price", price(t)) }
                if r.sizeUsdDelta > 0 { KVRow("Size", usd(r.sizeUsdDelta)) }
            }
            if r.rent > 0 { KVRow("Account rent", PredictFormat.sol(r.rent) + " SOL") }
            KVRow("Network fee", PredictFormat.sol(r.networkFee) + " SOL")
            KVRow("Network", model.perps.networkLabel)
            KVRow("Program", PredictFormat.mid(r.program), mono: true)
            KVRow("Request", PredictFormat.mid(r.request), mono: true)
        } else {
            ForEach(0..<8, id: \.self) { _ in KVRow(" ", " ") }
        }
    }

    func prepare() async {
        prepared = nil
        problem = nil
        do {
            prepared = try await store.prepare(current, counter: counter) { try await model.perps.blockedNow() }
        } catch _ where Task.isCancelled {
        } catch let e as JupiterBuildError {
            problem = JupiterProblem.of(e)
        } catch let e as OrderEditProblem {
            problem = OrderEditText.problem(e)
        } catch PerpPrepareError.blocked {
            problem = "Not available in your region"
        } catch {
            problem = "Could not reach Solana"
        }
    }

    func confirm() {
        guard let p = prepared else { return }
        stage = .face
        Task {
            guard await Biometrics.confirm(title) else { stage = .review; problem = "Not approved"; return }
            guard model.scope == bound else { stage = .review; problem = "Wallet changed"; return }
            stage = .result
            await store.submit(p, bound: bound)
        }
    }

    func finish() {
        store.job = nil
        dismiss()
    }
}

struct JupiterResult: View {
    let done: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        if let j = model.perps.jupiter.job { page(j) } else { Color.clear }
    }

    func title(_ j: JupiterJob) -> String {
        let words: (String, String, String) = {
            switch j.review.kind {
            case .open: ("Opening", "Opened", "Not opened")
            case .decrease, .close: ("Closing", "Closed", "Not closed")
            case .takeProfit, .stopLoss: ("Setting", "Set", "Not set")
            case .cancel: ("Cancelling", "Cancelled", "Not cancelled")
            case .edit: ("Updating", "Updated", "Not updated")
            }
        }()
        switch j.state {
        case .sending, .keeper: return words.0
        case .done: return words.1
        case .notDone: return words.2
        case .notConfirmed: return "Not confirmed"
        }
    }

    func page(_ j: JupiterJob) -> some View {
        let quiet = j.state == .notConfirmed || { if case .notDone = j.state { true } else { false } }()
        let keeper = j.review.kind == .open || j.review.kind == .decrease || j.review.kind == .close
        return VStack(spacing: 0) {
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                MarkView(size: 72).opacity(quiet ? 0.5 : 1)
                Text(title(j)).font(.x(.display)).tracking(-0.5).padding(.top, 14).contentTransition(.opacity)
                Text(j.review.market + "-PERP " + Format.usd(Double(j.review.sizeUsdDelta) / 1e6)).font(.x(.body, .regular)).foregroundStyle(X.muted).padding(.top, 6)
                Group {
                    switch j.state {
                    case .sending, .keeper:
                        HStack(spacing: 12) { Text(j.state == .keeper && keeper ? "Waiting for the keeper" : "Confirming on Solana"); LoadingDots() }
                            .font(.x(.body)).foregroundStyle(X.muted)
                            .frame(maxWidth: 320).frame(height: 44).background(Capsule().fill(X.card))
                    case .done(let s):
                        Text("Done in \(s) s").font(.x(.body)).foregroundStyle(X.paper)
                            .frame(maxWidth: 320).frame(height: 44).background(Capsule().fill(X.ink))
                    case .notDone(let why):
                        note(why == .slippage ? "The price moved past your limit. Nothing was spent." : why == .margin ? "Not enough collateral for this. Nothing was spent."
                             : why == .oracle ? "Jupiter prices are stale right now. Nothing was spent." : why == .onChain ? "It failed on Solana. Only the network fee was spent."
                             : why == .keeper ? "The keeper did not fill it. The request was closed and its funds returned." : "Nothing was spent.")
                    case .notConfirmed:
                        note("Could not check whether this went through. Check your positions before trying again.")
                    }
                }
                .frame(height: 64, alignment: .top)
                .padding(.top, 22)
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 8) {
                switch j.state {
                case .sending, .keeper: Color.clear.frame(height: 44)
                case .notDone, .notConfirmed: InkKey(title: "Done", action: done)
                case .done:
                    InkKey(title: "Done", action: done)
                    if let s = j.signature, let chain = model.perps.chain, let u = PredictNetwork.explorer(s, chain: chain) {
                        Button { UIApplication.shared.open(u) } label: { Text("View on Solscan").font(.x(.body)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 44) }.pressable(0.97)
                    }
                }
            }
            .frame(height: 104, alignment: .top)
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
        .animation(X.fade, value: j.state)
        .sensoryFeedback(.success, trigger: { if case .done = j.state { true } else { false } }())
    }

    func note(_ t: String) -> some View {
        Text(t).font(.x(.value, .regular)).foregroundStyle(X.down).multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 300).fixedSize(horizontal: false, vertical: true)
    }
}

struct JupiterCloseSheet: View {
    let position: Position
    let held: JupiterPosition
    @State private var fraction: Double = 1
    @State private var review = false

    var market: JupiterMarket? { JupiterMarket.of(custody: held.custody) }
    var sizeUsd: UInt64 { fraction >= 1 ? held.sizeUsd : UInt64((Double(held.sizeUsd) * fraction).rounded(.down)) }

    var body: some View {
        if review, let m = market {
            JupiterReviewSheet(intent: fraction >= 1 ? .close(market: m, side: held.side, slippageBps: 100) : .decrease(market: m, side: held.side, sizeUsd: sizeUsd, slippageBps: 100))
        } else {
            VStack(spacing: 0) {
                SheetTitle(text: "Close " + position.symbol + "-PERP")
                Text(Format.usd(Double(sizeUsd) / 1e6)).font(.x(.display)).tracking(-0.6).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(height: 34)
                Slider(value: $fraction, in: 0.01...1).tint(X.ink).padding(.top, 16)
                HStack(spacing: 6) {
                    ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { f in
                        Button { fraction = f } label: {
                            Text(f == 1 ? "Max" : "\(Int(f * 100))%").font(.x(.value, .semibold)).foregroundStyle(fraction == f ? X.paper : X.ink).frame(maxWidth: .infinity).frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fraction == f ? X.ink : X.card))
                        }
                        .pressable(0.96)
                    }
                }
                .padding(.top, 12)
                InkKey(title: "Review close") { withAnimation(X.fade) { review = true } }.padding(.top, 20)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .sensoryFeedback(.selection, trigger: fraction)
        }
    }
}

struct JupiterProtectSheet: View {
    let position: Position
    let held: JupiterPosition
    @Environment(AppModel.self) private var model
    @State private var takeProfit = true
    @State private var text = ""
    @State private var review: JupiterIntent?

    var body: some View {
        if let r = review {
            JupiterReviewSheet(intent: r).presentationDetents([.large])
        } else {
            VStack(spacing: 8) {
                SheetTitle(text: "Take profit and stop loss")
                PSeg(items: [(true, "Take profit"), (false, "Stop loss")], selection: $takeProfit, font: .x(.value))
                Text(text.isEmpty ? "$0" : Format.typedAmount(text, prefix: "$")).font(.x(.display)).tracking(-0.6).monospacedDigit().foregroundStyle(text.isEmpty ? X.dim : X.ink)
                    .lineLimit(1).minimumScaleFactor(0.5).frame(height: 34)
                ForEach(model.perps.jupiter.triggers(held), id: \.0) { k, r in
                    JupiterRequestRow(request: r, symbol: position.symbol) { review = .cancel(request: k, r) }
                }
                Keypad(allowDot: true) { k in text = AmountInput.press(k, to: text, maxDecimals: Format.priceDigits(position.entry)) }
                InkKey(title: "Review", enabled: AmountInput.value(text) > 0 && JupiterMarket.of(custody: held.custody) != nil) {
                    guard let m = JupiterMarket.of(custody: held.custody) else { return }
                    review = .trigger(market: m, side: held.side, kind: takeProfit ? .takeProfit : .stopLoss, price: UInt64((AmountInput.value(text) * 1e6).rounded()))
                }
            }
            .padding(.horizontal, 16)
            .fitSheet()
        }
    }
}

struct JupiterRequestRow: View {
    let request: JupiterPositionRequest
    let symbol: String
    let cancel: () -> Void

    var body: some View {
        let tp = request.triggerAbove == (request.side == .long)
        HStack(spacing: 12) {
            CoinIcon(symbol: symbol, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(request.type == .trigger ? (tp ? "Take profit " : "Stop loss ") + symbol + "-PERP" : "Pending " + symbol + "-PERP").font(.x(.body)).lineLimit(1)
                Text(request.triggerPrice.map { "At " + Format.price(Double($0) / 1e6) } ?? Format.usd(Double(request.sizeUsdDelta) / 1e6))
                    .font(.x(.value)).foregroundStyle(X.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: cancel) {
                Text("Cancel").font(.x(.value, .semibold)).foregroundStyle(X.ink).padding(.horizontal, 12).frame(height: 32)
            }
            .buttonStyle(DepthPress(radius: 16))
            .fixedSize()
        }
        .padding(14)
        .raised(18)
    }
}

struct JupiterMarketPanel: View {
    let symbol: String
    let narrow: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let j = model.perps.jupiter
        let c = j.custody(symbol)
        let p = j.price(symbol) ?? 0, d = Format.priceDigits(p)
        VStack(spacing: 0) {
            row("Venue", "Jupiter")
            row("Oracle", Format.group(p, digits: d))
            row("Borrow 1h", Format.funding(j.borrowRate(symbol)))
            row("Open fee", c.map { Format.group(Double($0.increaseBps) / 100, digits: 2) + "%" } ?? "")
            row("Close fee", c.map { Format.group(Double($0.decreaseBps) / 100, digits: 2) + "%" } ?? "")
            row("Max leverage", Format.leverageShort(j.maxLeverage(symbol)))
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    func row(_ l: String, _ v: String) -> some View {
        HStack(spacing: 4) {
            Text(l).font(.x(.caption, .regular)).foregroundStyle(X.muted).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Rolling(text: v, font: .x(narrow ? .caption : .value)).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
        }
        .frame(height: 30)
    }
}

extension MoneyAction {
    var isPerp: Bool {
        switch self {
        case .perp, .closePosition, .addMargin, .cancelOrder: true
        default: false
        }
    }
}

struct PerpUnavailableSheet: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(spacing: 0) {
            SheetTitle(text: "Perps unavailable")
            InkKey(title: "Done") { model.sheet = nil }.padding(.top, 12)
        }
        .padding(.horizontal, 16)
        .fitSheet()
    }
}
