import SwiftUI
import XKit

extension AppModel {
    func tradeWorld(_ ticker: String, _ kind: WorldTradeKind, _ side: Outcome) {
        let w = predict.world
        let held = w.holding(ticker, side)
        let pay: WorldPay = (w.cash ?? 0) == 0 && (w.usdc ?? 0) > 0 ? .usdc : .cash
        let amount = kind == .buy ? "1" : AmountInput.floor(PredictUnits.usdc(held), decimals: 2)
        w.draft = WorldDraft(ticker: ticker, kind: kind, side: side, pay: pay, amount: amount, reviewing: false)
        sheet = .worldTrade(ticker, kind, side)
    }
}

enum WorldSheetSize {
    static func amount(compact: Bool) -> CGFloat { 560 + PredictSheetSize.bottom(compact) }
}

struct WorldTradeSheet: View {
    let ticker: String
    let kind: WorldTradeKind
    let initial: Outcome
    @Environment(AppModel.self) private var model
    @State private var quote: WorldOrder?
    @State private var quoting = false
    @State private var quoteProblem: String?
    @State private var prepared: PreparedWorld?
    @State private var problem: String?
    @State private var attempt = 0
    @State private var bound: Scope?

    var store: WorldStore { model.predict.world }
    var draft: WorldDraft { store.draft ?? WorldDraft(ticker: ticker, kind: kind, side: initial, pay: .cash, amount: "1", reviewing: false) }
    var compact: Bool { UIScreen.main.bounds.height < 700 }
    var side: Outcome { draft.side }
    var held: UInt64 { store.holding(ticker, side) }
    var maxText: String { AmountInput.floor(PredictUnits.usdc(held), decimals: 2) }
    var units: UInt64 { kind == .sell && draft.amount == maxText ? held : PredictUnits.cents(AmountInput.value(draft.amount)) }
    var payLabel: String { draft.pay == .cash ? "CASH" : "USDC" }
    var market: WorldMarket? { store.listed(ticker) }
    var quoteKey: String { [draft.amount, side.rawValue, draft.pay.rawValue, String(units)].joined(separator: ":") }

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
        .task { await store.refreshBalances() }
    }

    func update(_ f: (inout WorldDraft) -> Void) {
        var d = draft
        f(&d)
        store.draft = d
    }

    func size() { model.predictSheetHeight = draft.reviewing ? PredictSheetSize.review(rows: rowCount, compact: compact) : WorldSheetSize.amount(compact: compact) }

    var error: String? {
        if kind == .buy {
            if units > store.balance(draft.pay) ?? 0 { return "Not enough " + payLabel }
        } else if units > held {
            return "You hold " + PredictFormat.shares(held) + " " + side.label
        }
        if (store.sol ?? 0) < WorldStore.keepLamports { return "Not enough SOL for the network fee" }
        return nil
    }

    func price(_ o: Outcome) -> Double? {
        guard let m = market else { return nil }
        let yes = store.yes(m)
        return yes.map { o == .yes ? $0 : 1 - $0 }
    }

    var amount: some View {
        let q = quote
        return VStack(spacing: 0) {
            Group {
                if kind == .buy {
                    HStack(spacing: 6) { sideKey(.yes); sideKey(.no) }
                        .padding(3).background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(X.card))
                } else {
                    Text("Sell " + side.label).font(.x(.title)).tracking(-0.2).frame(maxWidth: .infinity).frame(height: 44)
                }
            }
            .padding(.top, 24).padding(.bottom, 8)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(Format.typedAmount(draft.amount.isEmpty ? "0" : draft.amount)).font(.x(.display)).tracking(-0.6).monospacedDigit()
                    .contentTransition(.numericText()).animation(X.fade, value: draft.amount)
                Text(kind == .buy ? payLabel : side.label).font(.x(.title)).foregroundStyle(X.muted)
            }
            .lineLimit(1).minimumScaleFactor(0.5).frame(height: 34)
            Group {
                if let error { Text(error).foregroundStyle(X.down) }
                else if let quoteProblem, units > 0 { Text(quoteProblem).foregroundStyle(X.down) }
                else { Text(" ") }
            }
            .font(.x(.value)).lineLimit(1).minimumScaleFactor(0.8).frame(height: 20).padding(.top, 2)
            KVCard {
                KVRow("Average price", q.map { PredictFormat.cents(avg($0)) } ?? (price(side).map(PredictFormat.cents) ?? ""))
                KVRow("You get", q.map { kind == .buy ? PredictFormat.shares($0.outAmount) + " " + side.label : PredictFormat.usdc($0.outAmount) + " CASH" } ?? "0")
            }
            .opacity(quoting ? 0.5 : 1)
            .animation(X.fade, value: quoting)
            .padding(.top, 10)
            if kind == .buy {
                HStack(spacing: 6) { payKey(.cash); payKey(.usdc) }.padding(.top, 10)
            }
            HStack(spacing: 6) {
                ForEach(kind == .buy ? ["1", "5", "10", "max"] : ["25", "50", "max"], id: \.self) { k in
                    Button { quick(k) } label: {
                        Text(label(k)).font(.x(.value, .semibold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 36)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(X.card))
                    }
                    .pressable(0.96)
                }
            }
            .padding(.top, 10)
            Keypad { k in update { $0.amount = AmountInput.press(k, to: $0.amount, maxDecimals: 2) } }.padding(.top, 6)
            Group {
                if kind == .buy, error != nil, (store.balance(draft.pay) ?? 0) < units { InkKey(title: "Transfer in") { model.sheet = nil; model.openTransferIn() } }
                else {
                    InkKey(title: "Review", fill: kind == .buy ? (side == .yes ? X.up : X.down) : nil, enabled: units > 0 && q != nil && !quoting && error == nil && quoteProblem == nil) {
                        prepared = nil; problem = nil; update { $0.reviewing = true }
                    }
                }
            }
            .padding(.top, 8)
        }
        .task(id: quoteKey) { await requote() }
    }

    func requote() async {
        guard units > 0, error == nil, let r = store.request(draft, units: units) else { quote = nil; quoteProblem = nil; return }
        quoting = true
        try? await Task.sleep(for: .milliseconds(250))
        guard !Task.isCancelled else { return }
        do {
            let q = try await store.quote(r)
            guard !Task.isCancelled else { return }
            quote = q
            quoteProblem = nil
        } catch {
            guard !Task.isCancelled else { return }
            quote = nil
            quoteProblem = (error as? WorldProblem)?.text ?? "Could not reach World"
        }
        quoting = false
    }

    func avg(_ q: WorldOrder) -> Double {
        kind == .buy ? (q.outAmount == 0 ? 0 : Double(q.inAmount) / Double(q.outAmount)) : (q.inAmount == 0 ? 0 : Double(q.outAmount) / Double(q.inAmount))
    }

    func sideKey(_ o: Outcome) -> some View {
        Button { update { $0.side = o } } label: {
            Text(o.label + " " + (price(o).map(PredictFormat.cents) ?? "")).font(.x(.body)).foregroundStyle(side == o ? X.paper : X.muted)
                .frame(maxWidth: .infinity).frame(height: 38)
                .background(RoundedRectangle(cornerRadius: 11, style: .continuous).fill(side == o ? (o == .yes ? X.up : X.down) : .clear))
                .contentShape(Rectangle())
        }
        .pressable(0.97)
        .animation(X.fade, value: side)
    }

    func payKey(_ p: WorldPay) -> some View {
        let on = draft.pay == p, sym = p == .cash ? "CASH" : "USDC"
        return Button { update { $0.pay = p } } label: {
            HStack(spacing: 6) {
                TokenDot(symbol: sym, size: 18)
                Text(sym).font(.x(.value, .semibold))
                Spacer(minLength: 4)
                Text(store.balance(p).map(PredictFormat.usdc) ?? "0.00").font(.x(.value)).monospacedDigit().lineLimit(1).fixedSize()
            }
            .foregroundStyle(on ? X.paper : X.ink)
            .padding(.horizontal, 10).frame(maxWidth: .infinity).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(on ? X.ink : X.card))
            .contentShape(Rectangle())
        }
        .pressable(0.97)
        .animation(X.fade, value: on)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    func label(_ k: String) -> String { k == "max" ? "Max" : kind == .buy ? "$" + k : k + "%" }

    func quick(_ k: String) {
        update {
            if kind == .buy { $0.amount = k == "max" ? AmountInput.floor(PredictUnits.usdc(store.balance($0.pay) ?? 0), decimals: 2) : k }
            else { $0.amount = k == "max" ? maxText : AmountInput.floor(PredictUnits.usdc(held) * (Double(k) ?? 0) / 100, decimals: 2) }
        }
    }

    var rowCount: Int { 7 + ((prepared?.review.fee ?? quote?.platformFee?.amount ?? 0) > 0 ? 1 : 0) }

    var review: some View {
        let r = prepared?.review
        return VStack(spacing: 0) {
            SheetTitle(text: kind == .buy ? "Review buy" : "Review sell")
            KVCard {
                KVRow("Market", market?.label ?? ticker)
                KVRow("Side", side.label, color: side == .yes ? X.up : X.down)
                if kind == .buy {
                    KVRow("You pay", PredictFormat.usdc(r?.pay ?? units) + " " + payLabel)
                    KVRow("Shares you get", PredictFormat.shares(r?.get ?? 0) + " " + side.label)
                    KVRow("Average price", r.map { PredictFormat.cents($0.averagePrice) } ?? "")
                    KVRow("Minimum shares", PredictFormat.shares(r?.minimum ?? 0) + " " + side.label)
                } else {
                    KVRow("You sell", PredictFormat.shares(r?.pay ?? units) + " " + side.label)
                    KVRow("You get", PredictFormat.usdc(r?.get ?? 0) + " CASH")
                    KVRow("Average price", r.map { PredictFormat.cents($0.averagePrice) } ?? "")
                    KVRow("Minimum out", PredictFormat.usdc(r?.minimum ?? 0) + " CASH")
                }
                if let f = r?.fee ?? quote?.platformFee?.amount, f > 0 { KVRow("0xio fee", PredictFormat.usdc(f) + " CASH") }
                KVRow("Network fee", PredictFormat.sol(r?.networkFee ?? 2 * PredictCosts.signatureFee) + " SOL")
            }
            .opacity(prepared == nil && problem == nil ? 0.5 : 1)
            .animation(X.fade, value: prepared != nil)
            Text(problem ?? " ").font(.x(.value)).foregroundStyle(X.down).lineLimit(1).minimumScaleFactor(0.8).frame(height: 26).padding(.top, 14)
            SlideSlot(label: kind == .buy ? "Slide to buy" : "Slide to sell", ready: prepared != nil && problem == nil) { confirm() }
        }
        .task(id: quoteKey + ":\(attempt)") { await prepare() }
    }

    func prepare() async {
        prepared = nil
        do {
            let p = try await store.prepare(draft, units: units)
            guard !Task.isCancelled else { return }
            prepared = p
            problem = nil
        } catch let e as WorldProblem {
            problem = e.text
        } catch {
            guard !Task.isCancelled else { return }
            problem = "Could not reach Solana"
        }
    }

    func confirm() {
        guard let p = prepared else { return }
        Task {
            guard await Biometrics.confirm((kind == .buy ? "Buy " : "Sell ") + side.label) else { problem = "Not approved"; return }
            guard model.scope == bound, p.scope == bound else { problem = "Wallet changed"; return }
            guard Date().timeIntervalSince(p.at) < WorldStore.freshSeconds else { problem = nil; attempt += 1; return }
            model.sheet = nil
            model.openPredictResult()
            await store.submit(p, bound: bound)
        }
    }
}
