import SwiftUI
import XKit

enum PredictSheetSize {
    static func bottom(_ compact: Bool) -> CGFloat { compact ? 16 : 8 }
    static func amount(compact: Bool) -> CGFloat { 586 + bottom(compact) }
    static func review(rows: Int, compact: Bool) -> CGFloat { 66 + CGFloat(rows) * 44 + 8 + 40 + 64 + bottom(compact) }
}

struct SheetTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.x(20, .heavy)).tracking(-0.2).frame(maxWidth: .infinity).frame(height: 24).padding(.top, 28).padding(.bottom, 14)
    }
}

enum PredictProblem {
    static func of(_ e: PredictPrepareError) -> String {
        switch e {
        case .unavailable: "Predict unavailable"
        case .closed: "Trading closed"
        case .notEnoughUSDC: "Not enough USDC"
        case .notEnoughSOL: "Not enough SOL for the fee and token account"
        case .nothingToClaim: "Nothing to claim"
        case .notEnoughShares: "Not enough shares"
        case .nothingToRedeem: "Nothing to redeem"
        }
    }
}

extension AppModel {
    func buyPredict(_ id: String, _ o: Outcome) {
        predict.draft = PredictDraft(market: id, side: o, amount: "2", reviewing: false)
        sheet = .predict(id, o)
    }

    func tradePredict(_ id: String, _ action: PredictAction, _ side: Outcome) {
        let held = predict.holding(id).map { side == .yes ? $0.yes : $0.no } ?? 0
        predict.draft = PredictDraft(market: id, side: side, amount: AmountInput.floor(PredictUnits.usdc(held), decimals: 2), reviewing: false, action: action)
        sheet = .predictTrade(id, action, side)
    }
}

struct PredictTradeSheet: View {
    let market: String
    let action: PredictAction
    let initial: Outcome
    @Environment(AppModel.self) private var model
    @State private var buy: PreparedBuy?
    @State private var swap: PreparedSwap?
    @State private var problem: String?
    @State private var bound: Scope?

    var store: PredictStore { model.predict }
    var draft: PredictDraft { store.draft ?? PredictDraft(market: market, side: initial, amount: "2", reviewing: false, action: action) }
    var compact: Bool { UIScreen.main.bounds.height < 700 }
    var side: Outcome { draft.side }
    var held: UInt64 { store.holding(market).map { side == .yes ? $0.yes : $0.no } ?? 0 }
    var maxText: String { AmountInput.floor(PredictUnits.usdc(held), decimals: 2) }
    var units: UInt64 { action != .buy && draft.amount == maxText ? held : PredictUnits.cents(AmountInput.value(draft.amount)) }
    var t: Int64 { Int64(model.now.timeIntervalSince1970) }
    var listed: PredictListed? { store.listed(market) }
    var prepared: Bool { buy != nil || swap != nil }

    var body: some View {
        Group {
            if draft.reviewing { review.transition(.opacity) } else { amount.transition(.opacity) }
        }
        .animation(X.fade, value: draft.reviewing)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 16)
        .onAppear { bound = model.scope; size() }
        .onChange(of: draft.reviewing) { size() }
        .onChange(of: rowCount) { size() }
    }

    func update(_ f: (inout PredictDraft) -> Void) {
        var d = draft
        f(&d)
        store.draft = d
    }

    func size() { model.predictSheetHeight = draft.reviewing ? PredictSheetSize.review(rows: rowCount, compact: compact) : PredictSheetSize.amount(compact: compact) }

    var buyPlan: PredictBuyPlan? { action == .buy ? store.estimate(market, side: side, total: units, now: model.now) : nil }
    var swapPlan: PredictSwapPlan? { action == .buy ? nil : store.estimateSwap(market, action, side: side, shares: units, now: model.now) }
    var quote: PredictQuote? { buy?.plan.quote ?? swap?.plan.quote ?? buyPlan?.quote ?? swapPlan?.quote }

    var error: String? {
        if action == .buy {
            if units > store.usdc ?? 0 { return "Not enough USDC" }
            if (store.sol ?? 0) < PredictCosts.signatureFee + store.rentNeeded(market) { return "Not enough SOL for the fee and token account" }
        } else if units > held {
            return "You hold " + PredictFormat.shares(held) + " " + side.label
        }
        return nil
    }

    var needsFunds: Bool { action == .buy && error != nil }

    var amount: some View {
        let q = quote, live = listed.map { $0.market.chance(at: t) } ?? 0.5
        let before = side == .yes ? live : 1 - live, after = q?.price(side).after ?? before
        let moved = q?.moveCents ?? 0
        return VStack(spacing: 0) {
            Group {
                if action == .buy {
                    HStack(spacing: 6) { sideKey(.yes, live); sideKey(.no, 1 - live) }
                        .padding(3).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(X.card))
                } else {
                    Text(action == .sell ? "Sell " + side.label : side.label + " to " + (side == .yes ? Outcome.no : .yes).label)
                        .font(.x(20, .heavy)).tracking(-0.2).frame(maxWidth: .infinity).frame(height: 44)
                }
            }
            .padding(.top, 24).padding(.bottom, 8)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.typedAmount(draft.amount.isEmpty ? "0" : draft.amount)).font(.x(44, .heavy)).tracking(-1.3).monospacedDigit()
                    .contentTransition(.numericText()).animation(X.fade, value: draft.amount)
                Text(action == .buy ? "USDC" : side.label).font(.x(18, .bold)).foregroundStyle(X.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.5).frame(height: 52)
            Group {
                if let error { Text(error).foregroundStyle(X.down) }
                else if units > 0, q == nil { Text(store.config == nil ? "Predict unavailable" : "Trading closed").foregroundStyle(X.down) }
                else if moved >= 5 { Text("Moves the price \(moved)¢").foregroundStyle(X.accent) }
                else if action == .switchSide { Text("No fee").foregroundStyle(X.muted) }
                else { Text(" ") }
            }
            .font(.x(14, .semibold)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 20).padding(.top, 2)
            KVCard {
                KVRow(label: "Price") {
                    HStack(spacing: 6) {
                        Text(PredictFormat.cents(before))
                        Image(systemName: "arrow.right").font(.system(size: 12, weight: .bold)).foregroundStyle(X.ink)
                        Text(PredictFormat.cents(after)).foregroundStyle(moved >= 5 ? X.accent : X.ink).fontWeight(moved >= 5 ? .heavy : .semibold)
                    }
                    .monospacedDigit()
                }
                KVRow("You get", get(q))
            }
            .padding(.top, 10)
            HStack(spacing: 6) {
                ForEach(action == .buy ? ["1", "2", "5", "max"] : ["25", "50", "max"], id: \.self) { k in
                    Button { quick(k) } label: {
                        Text(label(k)).font(.x(14, .bold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(X.card))
                    }
                    .pressable(0.96)
                }
            }
            .padding(.top, 10)
            Keypad(keyHeight: 44) { k in update { $0.amount = AmountInput.press(k, to: $0.amount, maxDecimals: 2) } }.padding(.top, 6)
            Group {
                if needsFunds { InkKey(title: "Transfer in") { model.sheet = nil; model.openTransferIn() } }
                else {
                    InkKey(title: "Review", fill: action == .buy ? (side == .yes ? X.up : X.down) : nil, enabled: units > 0 && q != nil && error == nil) {
                        buy = nil; swap = nil; problem = nil; update { $0.reviewing = true }
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    func sideKey(_ o: Outcome, _ p: Double) -> some View {
        Button { update { $0.side = o } } label: {
            Text(o.label + " " + PredictFormat.cents(p)).font(.x(15, .heavy)).foregroundStyle(side == o ? X.paper : X.muted)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(side == o ? (o == .yes ? X.up : X.down) : .clear))
                .contentShape(Rectangle())
        }
        .pressable(0.97)
        .animation(X.fade, value: side)
    }

    func label(_ k: String) -> String { k == "max" ? "Max" : action == .buy ? "$" + k : k + "%" }

    func quick(_ k: String) {
        update {
            if action == .buy { $0.amount = k == "max" ? AmountInput.floor(PredictUnits.usdc(store.usdc ?? 0), decimals: 2) : k }
            else { $0.amount = k == "max" ? maxText : AmountInput.floor(PredictUnits.usdc(held) * (Double(k) ?? 0) / 100, decimals: 2) }
        }
    }

    func get(_ q: PredictQuote?) -> String {
        guard let q else { return "0" }
        switch action {
        case .buy: return PredictFormat.shares(q.output) + " " + side.label
        case .sell: return PredictFormat.usd((swap?.plan ?? swapPlan)?.expectedNet ?? 0)
        default: return PredictFormat.shares(q.output) + " " + (side == .yes ? Outcome.no : .yes).label
        }
    }

    var rent: UInt64 { buy?.rent ?? swap?.rent ?? (action == .buy ? store.rentNeeded(market) : 0) }
    var appFee: UInt64 { buy?.trade.appFee ?? swap?.trade.appFee ?? buyPlan?.appFee ?? swapPlan?.appFee ?? 0 }
    var rowCount: Int {
        let base = action == .buy ? 8 : 7
        return base + (appFee > 0 && action != .switchSide ? 1 : 0) + (rent > 0 ? 1 : 0)
    }

    var feeLabel: String {
        let f = Double(store.config?.feeBps ?? 0) / 100
        return "0xio fee " + Format.group(f, digits: f.rounded() == f ? 0 : 1) + "%"
    }

    var review: some View {
        let q = quote, after = q?.price(side).after
        let other: Outcome = side == .yes ? .no : .yes
        return VStack(spacing: 0) {
            SheetTitle(text: action == .buy ? "Review buy" : action == .sell ? "Review sell" : "Review switch")
            KVCard {
                switch action {
                case .buy:
                    let plan = buy?.plan ?? buyPlan
                    KVRow("Side", side.label, color: side == .yes ? X.up : X.down)
                    KVRow("You pay", PredictFormat.usdc(plan?.total ?? units) + " USDC")
                    KVRow("Market fee 2%", PredictFormat.usdc(plan?.quote.fee ?? 0) + " USDC")
                    if appFee > 0 { KVRow(feeLabel, PredictFormat.usdc(appFee) + " USDC") }
                    KVRow("Minimum shares", PredictFormat.shares(plan?.quote.minOutput ?? 0) + " " + side.label)
                case .sell:
                    let plan = swap?.plan ?? swapPlan
                    KVRow("Sell", PredictFormat.shares(units) + " " + side.label)
                    KVRow("Market fee 2%", PredictFormat.usdc(plan?.quote.fee ?? 0) + " USDC")
                    if appFee > 0 { KVRow(feeLabel, PredictFormat.usdc(appFee) + " USDC") }
                    KVRow("Minimum out", PredictFormat.usdc(plan?.minimumNet ?? 0) + " USDC")
                default:
                    let plan = swap?.plan ?? swapPlan
                    KVRow("Give", PredictFormat.shares(units) + " " + side.label)
                    KVRow("Minimum get", PredictFormat.shares(plan?.quote.minOutput ?? 0) + " " + other.label)
                    KVRow("Fee", "None")
                }
                KVRow(side.label + " price after", after.map(PredictFormat.cents) ?? "")
                KVRow("Network fee", PredictFormat.sol(PredictCosts.signatureFee) + " SOL")
                if rent > 0 { KVRow("Token account", PredictFormat.sol(rent) + " SOL") }
                KVRow("Market", PredictFormat.mid(market), mono: true)
                KVRow("Network", store.networkLabel)
            }
            .opacity(!prepared && problem == nil ? 0.5 : 1)
            .animation(X.fade, value: prepared)
            Text(problem ?? " ").font(.x(14, .semibold)).foregroundStyle(X.down).lineLimit(1).minimumScaleFactor(0.8).frame(height: 26).padding(.top, 14)
            SlideSlot(label: action == .buy ? "Slide to buy" : action == .sell ? "Slide to sell" : "Slide to switch", ready: prepared && problem == nil) { confirm() }
        }
        .task(id: draft.amount + draft.side.rawValue) { await prepare() }
    }

    func prepare() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-XPredictHold") { return }
        #endif
        do {
            if action == .buy { buy = try await store.prepareBuy(market, side: side, total: units) }
            else { swap = try await store.prepareSwap(market, action, side: side, shares: units) }
            problem = nil
        } catch let e as PredictPrepareError {
            problem = PredictProblem.of(e)
        } catch {
            problem = "Could not reach Solana"
        }
    }

    func confirm() {
        let b = buy, s = swap
        guard b != nil || s != nil else { return }
        Task {
            guard await Biometrics.confirm(action == .buy ? "Buy " + side.label : action == .sell ? "Sell " + side.label : "Switch " + side.label) else { problem = "Not approved"; return }
            guard model.scope == bound else { problem = "Wallet changed"; return }
            model.sheet = nil
            model.openPredictResult()
            if let b { await store.submitBuy(b, bound: bound) } else if let s { await store.submitSwap(s, bound: bound) }
        }
    }
}

struct SlideSlot: View {
    let label: String
    let ready: Bool
    let action: () -> Void
    var body: some View {
        ZStack {
            if ready {
                SlideToConfirm(label: label) { action() }.transition(.opacity)
            } else {
                Text(label).font(.x(17, .bold)).foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 64).well(32)
            }
        }
        .frame(height: 64)
    }
}

struct PredictSettleSheet: View {
    let market: String
    let action: PredictAction
    @Environment(AppModel.self) private var model
    @State private var claim: PreparedClaim?
    @State private var redeem: PreparedRedeem?
    @State private var problem: String?
    @State private var bound: Scope?

    var store: PredictStore { model.predict }
    var compact: Bool { UIScreen.main.bounds.height < 700 }
    var prepared: Bool { claim != nil || redeem != nil }

    var body: some View {
        let l = store.listed(market), w = l?.market.winner ?? .yes, h = store.holding(market)
        let rent = claim?.rent ?? redeem?.rent ?? 0
        let claimShares = claim?.claim.shares ?? (w == .yes ? h?.yes : h?.no) ?? 0
        let pairs = redeem?.redeem.pairs ?? min(h?.yes ?? 0, h?.no ?? 0)
        VStack(spacing: 0) {
            SheetTitle(text: action == .claim ? "Claim" : "Redeem pair")
            KVCard {
                if action == .claim {
                    KVRow("Winner", w.label, color: w == .yes ? X.up : X.down)
                    KVRow("Shares", PredictFormat.shares(claimShares) + " " + w.label)
                    KVRow("You get", PredictFormat.usdc(claimShares) + " USDC")
                } else {
                    KVRow("Give", PredictFormat.shares(pairs) + " YES")
                    KVRow("And", PredictFormat.shares(pairs) + " NO")
                    KVRow("You get", PredictFormat.usdc(pairs) + " USDC")
                    KVRow("Fee", "None")
                }
                KVRow("Network fee", PredictFormat.sol(PredictCosts.signatureFee) + " SOL")
                if rent > 0 { KVRow("Token account", PredictFormat.sol(rent) + " SOL") }
                KVRow("Market", PredictFormat.mid(market), mono: true)
                KVRow("Network", store.networkLabel)
            }
            .opacity(!prepared && problem == nil ? 0.5 : 1)
            Text(problem ?? " ").font(.x(14, .semibold)).foregroundStyle(X.down).lineLimit(1).frame(height: 26).padding(.top, 14)
            SlideSlot(label: action == .claim ? "Slide to claim" : "Slide to redeem", ready: prepared && problem == nil) { confirm() }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 16)
        .onAppear { bound = model.scope; size(rent) }
        .onChange(of: rent) { size(rent) }
        .task { await prepare() }
    }

    func size(_ rent: UInt64) { model.predictSheetHeight = PredictSheetSize.review(rows: (action == .claim ? 6 : 7) + (rent > 0 ? 1 : 0), compact: compact) }

    func prepare() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-XPredictHold") { return }
        #endif
        do {
            if action == .claim { claim = try await store.prepareClaim(market) } else { redeem = try await store.prepareRedeem(market) }
            problem = nil
        } catch let e as PredictPrepareError { problem = PredictProblem.of(e) } catch { problem = "Could not reach Solana" }
    }

    func confirm() {
        let c = claim, r = redeem
        Task {
            guard await Biometrics.confirm(action == .claim ? "Claim" : "Redeem pair") else { problem = "Not approved"; return }
            guard model.scope == bound else { problem = "Wallet changed"; return }
            model.sheet = nil
            model.openPredictResult()
            if let c { await store.submitClaim(c, bound: bound) } else if let r { await store.submitRedeem(r, bound: bound) }
        }
    }
}

struct PredictListSheet: View {
    let kind: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let board = model.predict.board(at: model.now), pos = model.predict.positions(at: model.now)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                SheetTitle(text: kind == "await" ? "Awaiting creator" : "My positions")
                if kind == "await" {
                    if board.awaiting.isEmpty { empty("None awaiting") }
                    ForEach(board.awaiting) { l in
                        PredictCard(listed: l).simultaneousGesture(TapGesture().onEnded { model.sheet = nil })
                    }
                } else {
                    if pos.isEmpty { empty("No positions") }
                    VStack(spacing: 8) { ForEach(pos) { PredictPositionRow(item: $0) } }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            let n = kind == "await" ? board.awaiting.count : pos.count
            let each: CGFloat = kind == "await" ? 180 : 60
            model.predictSheetHeight = min(UIScreen.main.bounds.height - 80, 66 + max(1, CGFloat(n)) * each + 32)
        }
    }

    func empty(_ t: String) -> some View {
        Text(t).font(.x(15, .bold)).foregroundStyle(X.muted).padding(.horizontal, 16).frame(maxWidth: .infinity, alignment: .leading).frame(height: 56)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(X.well))
    }
}
