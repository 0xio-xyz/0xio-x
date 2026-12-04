import SwiftUI
import XKit

enum PerpFormat {
    static func usdt(_ v: Int64) -> String { Format.group(Double(v) / 1e6, digits: 2) + " USDT" }
    static func usdt(_ v: UInt64) -> String { usdt(Int64(clamping: v)) }
    static func price(_ v: Int64) -> String { Format.price(Double(v) / 1e6) }
    static func size(_ base: UInt64, _ market: String) -> String {
        let symbol = market.hasSuffix("-PERP") ? String(market.dropLast(5)) : market
        return Format.quantity(Double(base) / 1e9, digits: 4) + " " + symbol
    }
    static func feePercent(_ tenthBps: UInt16) -> String {
        let p = Double(tenthBps) / 1_000
        return Format.group(p, digits: p * 100 == (p * 100).rounded() ? (p * 10 == (p * 10).rounded() ? 1 : 2) : 3) + "%"
    }
}

struct PerpReviewSheet: View {
    let intent: VelocityIntent
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var frozen: VelocityIntent?
    @State private var slippage: Int64 = 100
    @State private var prepared: PreparedPerp?
    @State private var problem: String?
    @State private var bound: Scope?
    @State private var stage: Stage = .review

    enum Stage: Equatable { case review, face, result }

    var store: PerpStore { model.perps }
    var current: VelocityIntent { (frozen ?? intent).slippage(slippage) }

    var body: some View {
        ZStack {
            switch stage {
            case .review: review.transition(.opacity)
            case .face: VStack(spacing: 14) { FaceGlyph(size: 72); Text("Face ID").font(.x(.display)) }.padding(.bottom, 120).frame(maxWidth: .infinity, maxHeight: .infinity).transition(.opacity)
            case .result: PerpResult { finish() }.transition(.opacity)
            }
        }
        .animation(X.fade, value: stage)
        .task(id: current) { await prepare() }
        .interactiveDismissDisabled(stage == .face || store.job?.state == .pending || store.job?.state == .filling)
        .onAppear {
            if frozen == nil { frozen = intent }
            bound = model.scope
        }
    }

    var title: String {
        switch current {
        case let .open(_, side, _, _, _, limit, _, _): limit == nil ? (side == .long ? "Review long" : "Review short") : (side == .long ? "Review limit buy" : "Review limit sell")
        case .close: "Review close"
        case let .protect(_, _, tp): tp ? "Take profit" : "Stop loss"
        case .cancel: "Cancel order"
        case .cancelAll: "Cancel all orders"
        case .edit: "Review edit"
        case .deposit: "Add margin"
        case .withdraw: "Remove margin"
        }
    }

    var verb: String {
        switch current {
        case let .open(_, side, _, _, _, limit, _, _): limit == nil ? (side == .long ? "Slide to long" : "Slide to short") : "Slide to place"
        case .close: "Slide to close"
        case .protect: "Slide to set"
        case .cancel, .cancelAll: "Slide to cancel"
        case .edit: "Slide to update"
        case .deposit: "Slide to add"
        case .withdraw: "Slide to remove"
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
                    Text(verb).font(.x(.body)).foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 44).well(22)
                }
            }
            .frame(height: 44)
            .padding(.bottom, 16)
        }
        .padding(.horizontal, 16)
    }

    var slippageRow: some View {
        HStack {
            Text("Max slippage").font(.x(.body, .regular)).foregroundStyle(X.muted)
            Spacer()
            PSeg(items: [(Int64(50), "0.5%"), (Int64(100), "1%"), (Int64(200), "2%")], selection: $slippage, width: 54)
        }
        .padding(.horizontal, 16)
        .frame(height: 52)
    }

    @ViewBuilder func rows(_ r: VelocityReview?) -> some View {
        let label = store.networkLabel
        if let r {
            switch r.kind {
            case .open, .close:
                KVRow("Market", r.market)
                KVRow(r.kind == .close ? "Closing" : "Side", (r.side == .long ? "Long" : "Short"), color: r.side == .long ? X.up : X.down)
                KVRow("Size", PerpFormat.size(r.base, r.market))
                if let l = r.leverage { KVRow("Leverage", Format.leverageShort(l)) }
                KVRow("Order", r.resting ? (r.postOnly ? "Limit, post only" : "Limit") : "Market")
                if r.reduceOnly { KVRow("Reduce only", "Yes") }
                if !r.resting { KVRow("Expected price", PerpFormat.price(r.estimatedPrice)) }
                KVRow(r.resting ? "Limit price" : buys(r) ? "Max price" : "Min price", PerpFormat.price(r.limitPrice))
                if r.expires != nil { KVRow("Unfilled part expires", "In \(VelocityTrade.marketSeconds) s") }
                if r.deposit > 0 { KVRow("From wallet", PerpFormat.usdt(r.deposit)) }
                KVRow("Trading fee", Format.usd(Double(r.exchangeFee) / 1e6))
                if r.builderFee > 0 { KVRow("0xio fee " + PerpFormat.feePercent(r.builderTenthBps), Format.usd(Double(r.builderFee) / 1e6)) } else if r.builderSkipped { KVRow("0xio fee", "None") }
                if let a = r.approvesBuilder { KVRow("Approve 0xio fee", "Up to " + PerpFormat.feePercent(a)) }
                if let p = r.pnl { KVRow("Expected P&L", Format.signedUSD(Double(p) / 1e6), color: p >= 0 ? X.up : X.down) }
                if r.kind == .open { KVRow("Liquidation", r.liquidation.map(PerpFormat.price) ?? "None", color: X.accent) }
                if r.kind == .close, let l = r.liquidation { KVRow("Liquidation after", PerpFormat.price(l), color: X.accent) }
            case .protect:
                KVRow("Market", r.market)
                KVRow("Closing", r.side == .long ? "Long" : "Short", color: r.side == .long ? X.up : X.down)
                KVRow("Size", PerpFormat.size(r.base, r.market))
                KVRow("Trigger price", r.triggerPrice.map(PerpFormat.price) ?? "")
                KVRow("Fills", "At market, reduce only")
                KVRow("Trading fee", Format.usd(Double(r.exchangeFee) / 1e6))
                if let p = r.pnl { KVRow("P&L at trigger", Format.signedUSD(Double(p) / 1e6), color: p >= 0 ? X.up : X.down) }
            case .cancel:
                KVRow("Market", r.market)
                if r.cancels.count == 1 {
                    if let side = r.side { KVRow("Side", side == .long ? "Long" : "Short") }
                    KVRow("Size", PerpFormat.size(r.base, r.market))
                    if let t = r.triggerPrice { KVRow("Trigger price", PerpFormat.price(t)) } else { KVRow("Limit price", PerpFormat.price(r.limitPrice)) }
                } else {
                    KVRow("Orders", "\(r.cancels.count)")
                }
            case .edit:
                if let e = r.edit {
                    let symbol = r.market.hasSuffix("-PERP") ? String(r.market.dropLast(5)) : r.market
                    EditCompare(edit: e, title: OrderEditText.kind(e.kind) + " " + symbol, size: { Format.quantity($0, digits: 4) + " " + symbol })
                    KVRow("Transaction", "Modify order")
                    if r.reduceOnly { KVRow("Reduce only", "Yes") }
                }
            case .deposit:
                KVRow("Add", PerpFormat.usdt(r.deposit))
                if let l = r.liquidation { KVRow("Liquidation after", PerpFormat.price(l), color: X.accent) }
            case .withdraw:
                KVRow("Withdraw", r.reduceOnly ? "All" : PerpFormat.usdt(r.withdraw ?? 0))
                if r.reduceOnly { KVRow("About", PerpFormat.usdt(r.withdraw ?? 0)) }
                ForEach(r.settles, id: \.self) { KVRow("Settle P&L", $0) }
                if let l = r.liquidation { KVRow("Liquidation after", PerpFormat.price(l), color: X.accent) }
            }
            if r.expiryFee > 0 { KVRow("Keeper fee if unfilled", "Up to " + PerpFormat.usdt(r.expiryFee)) }
            if r.rent > 0 { KVRow("Account setup", PredictFormat.sol(r.rent) + " SOL") }
            KVRow("Network fee", PredictFormat.sol(r.networkFee) + " SOL")
            KVRow("Network", label)
            KVRow("Program", PredictFormat.mid(r.program), mono: true)
        } else {
            ForEach(0..<6, id: \.self) { _ in KVRow(" ", " ") }
        }
    }

    func buys(_ r: VelocityReview) -> Bool { r.kind == .open ? r.side == .long : r.side == .short }

    func prepare() async {
        prepared = nil
        problem = nil
        do {
            prepared = try await store.prepare(current)
        } catch _ where Task.isCancelled {
        } catch let e as VelocityBuildError {
            problem = PerpProblem.of(e)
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

enum PerpProblem {
    static func of(_ e: VelocityBuildError) -> String {
        switch e {
        case .unavailable: "Perps unavailable"
        case .closed: "Market closed"
        case .tooSmall: "Below the minimum size"
        case .noOrder: "No open order"
        case .wrongSide: "Trigger is on the wrong side of the price"
        case .noPosition: "No position to close"
        case .notEnoughUSDT: "Not enough USDT"
        case .notEnoughSOL: "Not enough SOL for the network fee"
        case .nothingToWithdraw: "Nothing to withdraw"
        case .overMargin: "Over your available margin"
        case .depositsPaused: "Velocity has paused deposits"
        case .withdrawalsPaused: "Velocity has paused withdrawals"
        }
    }
}

struct PerpResult: View {
    let done: () -> Void
    @Environment(AppModel.self) private var model

    var body: some View {
        if let j = model.perps.job { page(j) } else { Color.clear }
    }

    func title(_ j: PerpJob) -> String {
        let r = j.review
        let words: (String, String, String) = {
            switch r.kind {
            case .open: r.resting ? ("Placing", "Placed", "Not placed") : ("Opening", "Opened", "Not opened")
            case .close: ("Closing", "Closed", "Not closed")
            case .protect: ("Setting", "Set", "Not set")
            case .cancel: ("Cancelling", "Cancelled", "Not cancelled")
            case .edit: ("Updating", "Updated", "Not updated")
            case .deposit: ("Adding margin", "Margin added", "Not added")
            case .withdraw: ("Removing margin", "Withdrawn", "Not withdrawn")
            }
        }()
        switch j.state {
        case .pending, .filling: return words.0
        case .confirmed: return words.1
        case .unfilled(let part): return part ? "Partly filled" : "Not filled"
        case .failed: return words.2
        case .notConfirmed: return "Not confirmed"
        }
    }

    func subtitle(_ r: VelocityReview) -> String {
        switch r.kind {
        case .open, .close, .protect: PerpFormat.size(r.base, r.market)
        case .cancel: r.market
        case .edit: r.edit.map { OrderEditText.kind($0.kind) + " at " + Format.price($0.price) } ?? r.market
        case .deposit: PerpFormat.usdt(r.deposit)
        case .withdraw: PerpFormat.usdt(r.withdraw ?? 0)
        }
    }

    func page(_ j: PerpJob) -> some View {
        let quiet = j.state == .notConfirmed || { if case .failed = j.state { true } else { false } }()
        return VStack(spacing: 0) {
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 0) {
                MarkView(size: 72).opacity(quiet ? 0.5 : 1)
                Text(title(j)).font(.x(.display)).tracking(-0.5).padding(.top, 14).contentTransition(.opacity)
                Text(subtitle(j.review)).font(.x(.body, .regular)).foregroundStyle(X.muted).padding(.top, 6)
                Group {
                    switch j.state {
                    case .pending, .filling:
                        HStack(spacing: 12) { Text(j.state == .filling ? "Waiting for a fill" : "Confirming on Solana"); LoadingDots() }
                            .font(.x(.body)).foregroundStyle(X.muted)
                            .frame(maxWidth: 320).frame(height: 44).background(Capsule().fill(X.card))
                    case .confirmed(let s):
                        Text("Confirmed in \(s) s").font(.x(.body)).foregroundStyle(X.paper)
                            .frame(maxWidth: 320).frame(height: 44).background(Capsule().fill(X.ink))
                    case .failed(let why):
                        note(why == .slippage ? "The price moved past your limit. Nothing was spent." : why == .margin ? "Not enough margin for this. Nothing was spent."
                             : why == .oracle ? "Velocity prices are stale right now. Nothing was spent." : why == .onChain ? "It failed on Solana. Only the network fee was spent." : "Nothing was spent.")
                    case .notConfirmed:
                        note("Could not check whether this went through. Check your positions before trying again.")
                    case .unfilled:
                        note("The order expired before it filled in full. Unfilled size was not traded.")
                    }
                }
                .frame(height: 64, alignment: .top)
                .padding(.top, 22)
            }
            .padding(.horizontal, 16)
            Spacer(minLength: 0).frame(maxHeight: .infinity)
            VStack(spacing: 8) {
                switch j.state {
                case .pending, .filling: Color.clear.frame(height: 44)
                case .failed, .notConfirmed, .unfilled: InkKey(title: "Done", action: done)
                case .confirmed:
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
        .sensoryFeedback(.success, trigger: { if case .confirmed = j.state { true } else { false } }())
    }

    func note(_ t: String) -> some View {
        Text(t).font(.x(.value, .regular)).foregroundStyle(X.down).multilineTextAlignment(.center).lineSpacing(3).frame(maxWidth: 300).fixedSize(horizontal: false, vertical: true)
    }
}
