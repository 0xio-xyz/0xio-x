import Foundation

public enum EngineError: Error, Equatable { case refused(Check), unavailable }

#if DEBUG
public enum MockLedger {
    public static func apply(_ a: MoneyAction, to p0: Portfolio, quotes q: Quotes, id: String) throws -> Portfolio {
        let c = q.check(a)
        guard c == .ok else { throw EngineError.refused(c) }
        var p = p0
        let prices = q.prices
        func add(_ s: String, _ v: Double) { if s == "USDC" { p.cash += v } else if !q.catalog.isStable(s) { p.holdings[s, default: 0] += v } }
        switch a {
        case let .spot(s, side, usd):
            let qty = q.spotQuantity(symbol: s, usd: usd)
            if side == .buy { p.cash -= usd; p.holdings[s, default: 0] += qty } else { p.holdings[s, default: 0] -= qty; p.cash += usd - usd * (q.catalog.fees?.spot ?? 0) }
        case let .perp(s, side, n, lev, type, limit):
            let fee = q.perpFee(notional: n, type: type)
            if type == .limit, let l = limit {
                p.orders.insert(PerpOrder(id: id, symbol: s, side: side, size: n / l, price: l, leverage: lev), at: 0)
                p.cash -= n / lev
            } else {
                let px = prices[s]
                p.cash -= n / lev + fee
                p.positions.insert(Position(id: id, symbol: s, side: side, size: n / px, entry: px, margin: n / lev), at: 0)
                p.fills.insert(Fill(id: id, symbol: s, side: side, kind: .open, size: n / px, price: px, fee: fee, pnl: nil, hoursAgo: 0), at: 0)
            }
        case let .closePosition(pid):
            guard let i = p.positions.firstIndex(where: { $0.id == pid }) else { break }
            let x = p.positions[i], mark = prices[x.symbol]
            let pnl = PerpMath.pnl(side: x.side, size: x.size, entry: x.entry, mark: mark), fee = x.size * mark * (q.catalog.fees?.perpTaker ?? 0)
            p.cash += max(0, x.margin + x.funding + pnl - fee)
            p.positions.remove(at: i)
            p.fills.insert(Fill(id: id, symbol: x.symbol, side: x.side, kind: .close, size: x.size, price: mark, fee: fee, pnl: pnl, hoursAgo: 0), at: 0)
        case let .addMargin(pid, v):
            guard let i = p.positions.firstIndex(where: { $0.id == pid }) else { break }
            p.cash -= v
            p.positions[i].margin += v
        case let .cancelOrder(oid):
            guard let i = p.orders.firstIndex(where: { $0.id == oid }) else { break }
            let o = p.orders[i]
            p.cash += o.size * o.price / o.leverage
            p.orders.remove(at: i)
        case let .deposit(s, v, col):
            p.supplied[s, default: 0] += v; add(s, -v)
            if col && !p.collateral.contains(s) { p.collateral.append(s) }
        case let .setCollateral(s, on):
            if on { if !p.collateral.contains(s) { p.collateral.append(s) } } else { p.collateral.removeAll { $0 == s } }
        case let .borrow(s, v):
            p.borrowed[s, default: 0] += v; add(s, v)
        case let .withdraw(s, v):
            p.supplied[s, default: 0] -= v; add(s, v)
            if (p.supplied[s] ?? 0) < 1e-9 { p.supplied[s] = nil; p.collateral.removeAll { $0 == s } }
        case let .repay(s, v):
            p.borrowed[s, default: 0] -= v; add(s, -v)
            if (p.borrowed[s] ?? 0) < 1e-9 { p.borrowed[s] = nil }
        case let .cashOut(_, v, _):
            p.cash -= v
        case let .cash(code, v, _, toPrivate):
            guard let f = q.catalog.fiat(code) else { break }
            let got = (v - v * (q.catalog.fees?.ramp ?? 0)) / f.perUSDC
            if toPrivate {
                p.privateBalances["USDC", default: 0] += got
                p.privateHistory.insert(PrivateEntry(id: id, kind: .madePrivate, symbol: "USDC", amount: got, counterparty: "", when: "Now"), at: 0)
            } else { p.cash += got }
        case let .shield(kind, s, v, r):
            switch kind {
            case .makePrivate: add(s, -v); p.privateBalances[s, default: 0] += v
            case .makePublic: p.privateBalances[s, default: 0] -= v; add(s, v)
            case .send: p.privateBalances[s, default: 0] -= v
            }
            let k: PrivateEntry.Kind = kind == .makePrivate ? .madePrivate : kind == .makePublic ? .madePublic : (r?.hasPrivateBalance == false ? .sentPublic : .sentPrivately)
            p.privateHistory.insert(PrivateEntry(id: id, kind: k, symbol: s, amount: v, counterparty: kind == .send ? (r?.name ?? "") : "", when: "Now"), at: 0)
        case .exportWallet:
            break
        case let .predict(mid, side, v):
            guard let t = q.predictQuote(mid, side, usdc: v) else { break }
            p.cash -= v
            if let i = p.predictions.firstIndex(where: { $0.market == mid && $0.side == side && !$0.settled }) {
                p.predictions[i].shares += t.shares
                p.predictions[i].cost += v
            } else {
                p.predictions.insert(PredictPosition(market: mid, side: side, shares: t.shares, cost: v), at: 0)
            }
        case let .claimPrediction(mid), let .refundPrediction(mid):
            p.cash += q.settlement(mid)
            for i in p.predictions.indices where p.predictions[i].market == mid { p.predictions[i].settled = true }
        }
        return p
    }
}
#endif

public enum AmountInput {
    public static func press(_ key: String, to a: String, maxDecimals: Int, allowDot: Bool = true, maxDigits: Int = 10) -> String {
        if key == "del" { return String(a.dropLast()) }
        if key == "." {
            guard allowDot, maxDecimals > 0, !a.contains(".") else { return a }
            return (a.isEmpty ? "0" : a) + "."
        }
        guard key.count == 1, key.first?.isNumber == true else { return a }
        var s = a == "0" ? "" : a
        if let dot = s.firstIndex(of: "."), s[s.index(after: dot)...].count >= maxDecimals { return a }
        if s.replacingOccurrences(of: ".", with: "").count >= maxDigits { return a }
        s += key
        return s
    }

    public static func value(_ a: String) -> Double { Double(a) ?? 0 }

    public static func floor(_ v: Double, decimals: Int) -> String {
        let m = pow(10, Double(decimals))
        let f = (v * m + 1e-7).rounded(.down) / m
        var s = String(format: "%.\(decimals)f", max(0, f))
        if s.contains(".") { while s.hasSuffix("0") { s.removeLast() }; if s.hasSuffix(".") { s.removeLast() } }
        return s
    }
}
