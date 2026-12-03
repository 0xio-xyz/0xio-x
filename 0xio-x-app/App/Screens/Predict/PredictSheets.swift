import SwiftUI
import XKit

enum PredictSheetSize {
    static func bottom(_ compact: Bool) -> CGFloat { compact ? 16 : 8 }
    static func amount(compact: Bool) -> CGFloat { 492 + bottom(compact) }
    static func review(rows: Int, compact: Bool) -> CGFloat { 66 + CGFloat(rows) * 44 + 8 + 40 + 64 + bottom(compact) }
}

struct SheetTitle: View {
    let text: String
    var body: some View {
        Text(text).font(.x(20, .heavy)).tracking(-0.2).frame(maxWidth: .infinity).frame(height: 24).padding(.top, 28).padding(.bottom, 14)
    }
}

struct PredictBuySheet: View {
    let market: String
    let initial: Outcome
    @Environment(AppModel.self) private var model
    @State private var prepared: PreparedBuy?
    @State private var problem: String?
    @State private var bound: Scope?

    var store: PredictStore { model.predict }
    var draft: PredictDraft { store.draft ?? PredictDraft(market: market, side: initial, amount: "50", reviewing: false) }
    var total: UInt64 { PredictUnits.cents(AmountInput.value(draft.amount)) }
    var compact: Bool { UIScreen.main.bounds.height < 700 }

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

    enum Need { case usdc, sol }

    var need: Need? {
        if total > store.usdc ?? 0 { return .usdc }
        if (store.sol ?? 0) < PredictCosts.signatureFee + store.rentNeeded(market) { return .sol }
        return nil
    }

    var amount: some View {
        let side = draft.side, plan = store.estimate(market, side: side, total: total)
        return VStack(spacing: 0) {
            SheetTitle(text: "Buy " + side.label)
            BalanceChips().padding(.bottom, 6)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(draft.amount.isEmpty ? "0" : draft.amount).font(.x(44, .heavy)).tracking(-1.3).monospacedDigit()
                    .contentTransition(.numericText()).animation(X.fade, value: draft.amount)
                Text("USDC").font(.x(18, .bold)).foregroundStyle(X.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.5)
            .frame(height: 52)
            Group {
                switch need {
                case .usdc: Text("Not enough USDC").foregroundStyle(X.down)
                case .sol: Text("Not enough SOL for the fee and token account").foregroundStyle(X.down)
                case nil:
                    if total == 0 { Text(" ") }
                    else if let plan { Text("About " + PredictFormat.shares(plan.quote.output) + " " + side.label + " shares").foregroundStyle(X.muted) }
                    else { Text(store.config == nil ? "Predict unavailable" : "Trading closed").foregroundStyle(X.down) }
                }
            }
            .font(.x(14)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 20).padding(.top, 2)
            HStack(spacing: 6) {
                ForEach(["10", "25", "50", "max"], id: \.self) { q in
                    Button {
                        update { $0.amount = q == "max" ? AmountInput.floor(PredictUnits.usdc(store.usdc ?? 0), decimals: 2) : q }
                    } label: {
                        Text(q == "max" ? "Max" : "$" + q).font(.x(14, .bold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(X.card))
                    }
                    .pressable(0.96)
                }
            }
            .padding(.top, 10)
            Keypad(keyHeight: 46) { k in update { $0.amount = AmountInput.press(k, to: $0.amount, maxDecimals: 2) } }
                .padding(.top, 8)
            Group {
                switch need {
                case .some: InkKey(title: "Transfer in") { transferIn() }
                case nil: InkKey(title: "Review", fill: side == .yes ? X.up : X.down, enabled: total > 0 && plan != nil) { prepared = nil; problem = nil; update { $0.reviewing = true } }
                }
            }
            .padding(.top, 8)
        }
    }

    func transferIn() {
        model.sheet = nil
        model.openTransferIn()
    }

    var rowCount: Int {
        let p = prepared
        return 7 + ((p?.trade.appFee ?? store.estimate(market, side: draft.side, total: total)?.appFee ?? 0) > 0 ? 1 : 0) + ((p?.rent ?? store.rentNeeded(market)) > 0 ? 1 : 0)
    }

    var review: some View {
        let side = draft.side, est = store.estimate(market, side: side, total: total)
        let plan = prepared?.plan ?? est, appFee = prepared?.trade.appFee ?? est?.appFee ?? 0, rent = prepared?.rent ?? store.rentNeeded(market)
        let fee = Double(store.config?.feeBps ?? 0) / 100
        return VStack(spacing: 0) {
            SheetTitle(text: "Review buy")
            KVCard {
                KVRow("Side", side.label, color: side == .yes ? X.up : X.down)
                KVRow("USDC in", PredictFormat.usdc(plan?.total ?? total) + " USDC")
                KVRow("Market fee 2%", PredictFormat.usdc(plan?.quote.fee ?? 0) + " USDC")
                if appFee > 0 { KVRow("0xio fee " + Format.group(fee, digits: fee.rounded() == fee ? 0 : 1) + "%", PredictFormat.usdc(appFee) + " USDC") }
                KVRow("Minimum shares out", PredictFormat.shares(plan?.quote.minOutput ?? 0) + " " + side.label)
                KVRow("Network fee", PredictFormat.sol(PredictCosts.signatureFee) + " SOL")
                if rent > 0 { KVRow("Token account", PredictFormat.sol(rent) + " SOL") }
                KVRow("Market", PredictFormat.mid(market), mono: true)
                KVRow("Network", store.networkLabel)
            }
            .opacity(prepared == nil && problem == nil ? 0.5 : 1)
            .animation(X.fade, value: prepared != nil)
            Text(problem ?? " ").font(.x(14, .semibold)).foregroundStyle(X.down).lineLimit(1).minimumScaleFactor(0.8).frame(height: 26).padding(.top, 14)
            ZStack {
                if prepared != nil, problem == nil {
                    SlideToConfirm(label: "Slide to buy") { confirm() }.transition(.opacity)
                } else {
                    Text("Slide to buy").font(.x(17, .bold)).foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 64).well(32)
                }
            }
            .frame(height: 64)
        }
        .task(id: draft.amount) { await prepare() }
    }

    func prepare() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-XPredictHold") { return }
        #endif
        do {
            prepared = try await store.prepareBuy(market, side: draft.side, total: total)
            problem = nil
        } catch let e as PredictPrepareError {
            problem = PredictProblem.of(e)
        } catch {
            problem = "Could not reach Solana"
        }
    }

    func confirm() {
        guard let p = prepared else { return }
        Task {
            guard await Biometrics.confirm("Buy " + draft.side.label) else { problem = "Not approved"; return }
            guard model.scope == bound else { problem = "Wallet changed"; return }
            model.sheet = nil
            model.openPredictResult()
            await store.submitBuy(p, bound: bound)
        }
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
        }
    }
}

struct PredictClaimSheet: View {
    let market: String
    @Environment(AppModel.self) private var model
    @State private var prepared: PreparedClaim?
    @State private var problem: String?
    @State private var bound: Scope?

    var store: PredictStore { model.predict }
    var compact: Bool { UIScreen.main.bounds.height < 700 }

    var body: some View {
        let l = store.listed(market), w = l?.market.winner ?? .yes
        let h = store.holding(market), shares = prepared?.claim.shares ?? (w == .yes ? h?.yes : h?.no) ?? 0
        let rent = prepared?.rent ?? 0
        VStack(spacing: 0) {
            SheetTitle(text: "Review claim")
            KVCard {
                KVRow("Shares", PredictFormat.shares(shares) + " " + w.label)
                KVRow("You get", PredictFormat.usdc(shares) + " USDC")
                KVRow("Rate", "1 USDC a share")
                KVRow("Resolved by", "The market creator")
                KVRow("Network fee", PredictFormat.sol(PredictCosts.signatureFee) + " SOL")
                if rent > 0 { KVRow("Token account", PredictFormat.sol(rent) + " SOL") }
                KVRow("Network", store.networkLabel)
            }
            .opacity(prepared == nil && problem == nil ? 0.5 : 1)
            Text(problem ?? " ").font(.x(14, .semibold)).foregroundStyle(X.down).lineLimit(1).frame(height: 26).padding(.top, 14)
            ZStack {
                if prepared != nil, problem == nil {
                    SlideToConfirm(label: "Slide to claim") { confirm() }
                } else {
                    Text("Slide to claim").font(.x(17, .bold)).foregroundStyle(X.muted).frame(maxWidth: .infinity).frame(height: 64).well(32)
                }
            }
            .frame(height: 64)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.horizontal, 16)
        .onAppear { bound = model.scope; model.predictSheetHeight = PredictSheetSize.review(rows: 6, compact: compact) }
        .onChange(of: rent > 0) { model.predictSheetHeight = PredictSheetSize.review(rows: rent > 0 ? 7 : 6, compact: compact) }
        .task { await prepare() }
    }

    func prepare() async {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-XPredictHold") { return }
        #endif
        do { prepared = try await store.prepareClaim(market); problem = nil } catch let e as PredictPrepareError { problem = PredictProblem.of(e) } catch { problem = "Could not reach Solana" }
    }

    func confirm() {
        guard let p = prepared else { return }
        Task {
            guard await Biometrics.confirm("Claim") else { problem = "Not approved"; return }
            guard model.scope == bound else { problem = "Wallet changed"; return }
            model.sheet = nil
            model.openPredictResult()
            await store.submitClaim(p, bound: bound)
        }
    }
}
