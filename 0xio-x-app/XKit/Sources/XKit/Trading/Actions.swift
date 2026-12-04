import Foundation

public enum OrderType: String, Sendable, Equatable { case market, limit }
public enum PrivateKind: String, Sendable, Equatable { case makePrivate, send, makePublic }
public enum SpotSide: String, Sendable, Equatable { case buy, sell }

public enum MoneyAction: Sendable, Equatable {
    case spot(symbol: String, side: SpotSide, usd: Double)
    case perp(symbol: String, side: Side, notional: Double, leverage: Double, type: OrderType, limit: Double?)
    case closePosition(id: String)
    case addMargin(id: String, amount: Double)
    case cancelOrder(id: String)
    case deposit(symbol: String, amount: Double, collateral: Bool = false)
    case setCollateral(symbol: String, on: Bool)
    case borrow(symbol: String, amount: Double)
    case withdraw(symbol: String, amount: Double)
    case repay(symbol: String, amount: Double)
    case cash(currency: String, amount: Double, method: String, toPrivate: Bool)
    case cashOut(currency: String, usdc: Double, method: String)
    case shield(kind: PrivateKind, symbol: String, amount: Double, recipient: Recipient?)
    case exportWallet(address: String)
    case predict(market: String, side: Outcome, usdc: Double)
    case claimPrediction(market: String)
    case refundPrediction(market: String)
}

public enum Check: Sendable, Equatable {
    case ok
    case empty
    case notEnough(String)
    case overLimit
    case unsupported
}

public struct ReviewRow: Sendable, Equatable, Identifiable {
    public let label: String
    public let value: String
    public let accent: Bool
    public var id: String { label }
    public init(_ label: String, _ value: String, accent: Bool = false) { self.label = label; self.value = value; self.accent = accent }
}

public struct OnChainRow: Sendable, Equatable, Identifiable {
    public let label: String
    public let hidden: Bool
    public var id: String { label }
}

public struct Review: Sendable, Equatable {
    public let title: String
    public let verb: String
    public let rows: [ReviewRow]
    public let onChain: [OnChainRow]
    public let steps: [String]
    public let done: String
    public let subtitle: String
    public var block: String? = nil
}

public struct Quotes {
    public let catalog: Catalog
    public let prices: Prices
    public let portfolio: Portfolio
    public let lend: [LendMarket]
    public let predict: [PredictMarket]
    public let now: Date

    public init(catalog: Catalog, prices: Prices, portfolio: Portfolio, lend: [LendMarket] = [], predict: [PredictMarket] = [], now: Date = Date()) {
        self.catalog = catalog; self.prices = prices; self.portfolio = portfolio; self.lend = lend; self.predict = predict; self.now = now
    }

    public func market(_ id: String) -> PredictMarket? { predict.first { $0.id == id } }

    public func predictQuote(_ id: String, _ side: Outcome, usdc: Double) -> PMAMM.Trade? { market(id)?.quote(side, usdc: usdc, now: now) }

    public func settlement(_ id: String) -> Double {
        guard let m = market(id) else { return 0 }
        let mine = portfolio.predictions.filter { $0.market == id && !$0.settled }
        if m.state == .voided { return mine.reduce(0) { $0 + $1.cost } }
        guard let w = m.state.winner else { return 0 }
        return mine.filter { $0.side == w }.reduce(0) { $0 + $1.shares }
    }

    func lpx(_ s: String) -> Double { catalog.isStable(s) ? 1 : prices[s] }

    public func healthAfter(_ a: MoneyAction) -> (before: Double?, after: Double?) {
        let p = portfolio
        switch a {
        case let .borrow(k, v):
            let d = LendMath.debt(p, k, prices, catalog)
            return (LendMath.health(p, for: k, prices, catalog, lend), LendMath.health(p, for: k, debt: d + v * lpx(k), prices, catalog, lend))
        case let .repay(k, v):
            let d = LendMath.debt(p, k, prices, catalog)
            return (LendMath.health(p, for: k, prices, catalog, lend), LendMath.health(p, for: k, debt: max(0, d - v * lpx(k)), prices, catalog, lend))
        case let .withdraw(k, v):
            var after = p
            after.supplied[k, default: 0] -= v
            return (LendMath.health(p, prices, catalog, lend), LendMath.health(after, prices, catalog, lend))
        case let .setCollateral(k, _):
            return (LendMath.health(p, prices, catalog, lend), LendMath.health(LendMath.toggled(p, k), prices, catalog, lend))
        default:
            return (nil, nil)
        }
    }

    public func capacity(_ kind: LendSide, _ k: String) -> Double {
        let p = portfolio
        switch kind {
        case .deposit: return publicBalance(k)
        case .withdraw: return LendMath.withdrawable(p, k, prices, catalog, lend)
        case .borrow: return min(LendMath.borrowable(p, k, prices, catalog, lend), LendMath.market(k, lend)?.available ?? 0)
        case .repay: return min(p.borrowed[k] ?? 0, publicBalance(k))
        }
    }

    public func publicBalance(_ s: String) -> Double { s == "USDC" ? portfolio.cash : catalog.isStable(s) ? 0 : portfolio.holdings[s] ?? 0 }

    public func spotQuantity(symbol: String, usd: Double) -> Double {
        let p = prices[symbol]
        return p > 0 ? (usd - usd * (fee(\.spot) ?? 0)) / p : 0
    }

    func fee(_ k: KeyPath<Fees, Double>) -> Double? { catalog.fees?[keyPath: k] }

    func feeRow(_ label: String, _ v: Double?, _ text: (Double) -> String) -> [ReviewRow] { v.map { [ReviewRow(label, text($0))] } ?? [] }

    var networkFee: [ReviewRow] { feeRow("Network fee", fee(\.networkSOL)) { Format.quantity($0, digits: 6) + " SOL" } }

    public func perpFee(notional: Double, type: OrderType) -> Double { notional * ((type == .market ? fee(\.perpTaker) : fee(\.perpMaker)) ?? 0) }

    public func perpLiquidation(symbol: String, side: Side, notional: Double, leverage: Double, price: Double) -> Double? {
        guard let m = catalog.asset(symbol)?.maintenance, price > 0, leverage > 0 else { return nil }
        let size = notional / price
        return PerpMath.liquidation(side: side, size: size, entry: price, margin: notional / leverage, maintenance: m)
    }

    public func check(_ a: MoneyAction) -> Check {
        switch a {
        case let .spot(s, side, usd):
            guard usd > 0 else { return .empty }
            if side == .buy { return usd <= portfolio.cash ? .ok : .notEnough("USDC") }
            return spotQuantity(symbol: s, usd: usd) <= (portfolio.holdings[s] ?? 0) ? .ok : .notEnough(s)
        case let .perp(s, _, n, lev, type, _):
            guard n > 0 else { return .empty }
            return n / lev + perpFee(notional: n, type: type) <= portfolio.cash ? .ok : .notEnough("USDC")
        case let .closePosition(id):
            return portfolio.positions.contains { $0.id == id } ? .ok : .unsupported
        case let .cancelOrder(id):
            return portfolio.orders.contains { $0.id == id } ? .ok : .unsupported
        case let .addMargin(id, v):
            guard portfolio.positions.contains(where: { $0.id == id }) else { return .unsupported }
            guard v > 0 else { return .empty }
            return v <= portfolio.cash ? .ok : .notEnough("USDC")
        case let .deposit(s, v, _):
            guard v > 0 else { return .empty }
            return v <= publicBalance(s) + 1e-9 ? .ok : .notEnough(s)
        case let .setCollateral(s, on):
            guard (portfolio.supplied[s] ?? 0) > 0 else { return .unsupported }
            if on { return .ok }
            let h = healthAfter(a).after
            return h == nil || h! >= LendMath.collateralFloor ? .ok : .overLimit
        case let .borrow(s, v):
            guard v > 0 else { return .empty }
            return v <= capacity(.borrow, s) + 1e-9 ? .ok : .overLimit
        case let .cash(_, v, _, _):
            return v > 0 ? .ok : .empty
        case let .cashOut(_, v, _):
            guard v > 0 else { return .empty }
            return v <= portfolio.cash ? .ok : .notEnough("USDC")
        case let .withdraw(s, v):
            guard v > 0 else { return .empty }
            guard v <= (portfolio.supplied[s] ?? 0) + 1e-9 else { return .notEnough(s) }
            return v <= capacity(.withdraw, s) + 1e-9 ? .ok : .overLimit
        case let .repay(s, v):
            guard v > 0 else { return .empty }
            guard v <= (portfolio.borrowed[s] ?? 0) + 1e-9 else { return .unsupported }
            return v <= publicBalance(s) ? .ok : .notEnough(s)
        case let .shield(kind, s, v, r):
            guard catalog.canGoPrivate(s) else { return .unsupported }
            guard v > 0 else { return .empty }
            if kind == .send && r == nil { return .unsupported }
            let have = kind == .makePrivate ? publicBalance(s) : portfolio.privateBalances[s] ?? 0
            return v <= have ? .ok : .notEnough(s)
        case .exportWallet:
            return .ok
        case let .predict(id, _, v):
            guard let m = market(id), m.state == .open, m.daysLeft(now) > 0 else { return .unsupported }
            guard v > 0 else { return .empty }
            return v <= portfolio.cash ? .ok : .notEnough("USDC")
        case let .claimPrediction(id):
            return market(id)?.state.resolved == true && settlement(id) > 0 ? .ok : .unsupported
        case let .refundPrediction(id):
            return market(id)?.state == .voided && settlement(id) > 0 ? .ok : .unsupported
        }
    }

    public func review(_ a: MoneyAction) -> Review {
        let net = catalog.network.name
        switch a {
        case let .spot(s, side, usd):
            let q = spotQuantity(symbol: s, usd: usd), d = catalog.asset(s)?.quantityDigits ?? 4
            let fee = usd * (self.fee(\.spot) ?? 0)
            let rows = side == .buy
                ? [ReviewRow("You pay", Format.usd(usd) + " USDC"), ReviewRow("You get", Format.quantity(q, digits: d) + " " + s)]
                : [ReviewRow("You sell", Format.quantity(q, digits: d) + " " + s), ReviewRow("You get", Format.usd(usd - fee) + " USDC")]
            return Review(title: (side == .buy ? "Buy " : "Sell ") + s, verb: side == .buy ? "Buy" : "Sell",
                          rows: rows + [ReviewRow("Price", Format.price(prices[s]))] + feeRow("Fee", self.fee(\.spot).map { usd * $0 }) { Format.usd($0) } + [ReviewRow("Network", net)],
                          onChain: [], steps: ["Signing", "Sending", "Confirming"], done: side == .buy ? "Bought" : "Sold", subtitle: (side == .buy ? "Buy " : "Sell ") + s)
        case let .perp(s, side, n, lev, type, limit):
            let px = type == .limit ? (limit ?? prices[s]) : prices[s], d = catalog.asset(s)?.quantityDigits ?? 4
            let liq = perpLiquidation(symbol: s, side: side, notional: n, leverage: lev, price: px)
            let title = (side == .long ? "Long " : "Short ") + s + " " + Format.leverageShort(lev)
            var rows = [ReviewRow("Margin", Format.usd(n / lev)), ReviewRow("Size", Format.quantity(n / px, digits: d) + " " + s)]
            rows.append(ReviewRow(type == .market ? "Entry" : "Limit", Format.price(px)))
            rows.append(ReviewRow("Liquidation", liq.map(Format.price) ?? "None", accent: true))
            if catalog.fees != nil { rows.append(ReviewRow("Fee", Format.usd(perpFee(notional: n, type: type)))) }
            return Review(title: title, verb: side == .long ? "Open long" : "Open short", rows: rows, onChain: [],
                          steps: ["Signing", "Sending", "Confirming"], done: type == .market ? "Opened" : "Placed", subtitle: title)
        case let .closePosition(id):
            let p = portfolio.positions.first { $0.id == id }
            let s = p?.symbol ?? "", mark = prices[s]
            let pnl = p.map { PerpMath.pnl(side: $0.side, size: $0.size, entry: $0.entry, mark: mark) } ?? 0
            let fee = (p?.size ?? 0) * mark * (self.fee(\.perpTaker) ?? 0)
            let title = "Close " + s + " " + (p?.side == .short ? "short" : "long")
            return Review(title: title, verb: "Close", rows: [
                ReviewRow("Size", Format.quantity(p?.size ?? 0, digits: catalog.asset(s)?.quantityDigits ?? 4) + " " + s),
                ReviewRow("Mark", Format.price(mark)), ReviewRow("Profit", Format.signedUSD(pnl)),
                ReviewRow("You get", Format.usd(max(0, (p?.margin ?? 0) + (p?.funding ?? 0) + pnl - fee)) + " USDC"),
            ] + feeRow("Fee", self.fee(\.perpTaker).map { _ in fee }) { Format.usd($0) } + [ReviewRow("Network", net)],
            onChain: [], steps: ["Signing", "Sending", "Confirming"], done: "Closed", subtitle: title)
        case let .addMargin(id, v):
            let p = portfolio.positions.first { $0.id == id }
            let s = p?.symbol ?? "", m = catalog.asset(s)?.maintenance
            let liq = { (extra: Double) in p.flatMap { x in m.flatMap { PerpMath.liquidation(side: x.side, size: x.size, entry: x.entry, margin: x.margin + x.funding + extra, maintenance: $0) } } }
            let title = "Add margin " + s + " " + (p?.side == .short ? "short" : "long")
            return Review(title: title, verb: "Add margin", rows: [
                ReviewRow("Amount", Format.usd(v) + " USDC"),
                ReviewRow("Liquidation", (liq(0).map(Format.price) ?? "None") + " to " + (liq(v).map(Format.price) ?? "None"), accent: true),
                ReviewRow("Network", net),
            ], onChain: [], steps: ["Signing", "Sending", "Confirming"], done: "Added", subtitle: title)
        case let .cancelOrder(id):
            let o = portfolio.orders.first { $0.id == id }
            let title = "Cancel " + (o?.side == .short ? "short " : "long ") + (o?.symbol ?? "")
            return Review(title: title, verb: "Cancel order", rows: [
                ReviewRow("Size", Format.quantity(o?.size ?? 0, digits: 6) + " " + (o?.symbol ?? "")),
                ReviewRow("Limit", Format.price(o?.price ?? 0)), ReviewRow("Network", net),
            ], onChain: [], steps: ["Signing", "Sending", "Confirming"], done: "Cancelled", subtitle: title)
        case let .deposit(k, v, col):
            return lendReview(a, title: "Deposit", verb: "Slide to deposit", k: k, v: v, borrowSide: false, collateral: col)
        case let .withdraw(k, v):
            return lendReview(a, title: "Withdraw", verb: "Slide to withdraw", k: k, v: v, borrowSide: false, collateral: false)
        case let .borrow(k, v):
            return lendReview(a, title: "Borrow", verb: "Slide to borrow", k: k, v: v, borrowSide: true, collateral: false)
        case let .repay(k, v):
            return lendReview(a, title: "Repay", verb: "Slide to repay", k: k, v: v, borrowSide: true, collateral: false)
        case let .setCollateral(k, on):
            let h = healthAfter(a)
            let blocked = !on && check(a) == .overLimit
            return Review(title: (on ? "Use " : "Stop using ") + k + " as collateral", verb: "Slide to confirm", rows: [
                ReviewRow("Deposit", Format.quantity(portfolio.supplied[k] ?? 0, digits: k == "BTC" ? 4 : 2) + " " + k),
                ReviewRow("Collateral", on ? "Off to on" : "On to off"),
                ReviewRow("Health", Self.h(h.before) + " to " + Self.h(h.after)),
            ] + networkFee, onChain: [], steps: ["Signing", "Sending", "Confirming"], done: "Sent", subtitle: k,
            block: blocked ? "Health would fall to " + Self.h(h.after) + ". Repay first" : nil)
        case let .cashOut(code, v, method):
            guard let f = catalog.fiat(code) else { return Review(title: "", verb: "", rows: [], onChain: [], steps: [], done: "", subtitle: "") }
            guard let r = self.fee(\.ramp) else { return Review(title: "", verb: "", rows: [], onChain: [], steps: [], done: "", subtitle: "") }
            let fee = v * r, got = (v - fee) * f.perUSDC
            return Review(title: "Cash out", verb: "Cash out", rows: [
                ReviewRow("You send", Format.usd(v) + " USDC"), ReviewRow("You get", Format.fiat(f, got)),
                ReviewRow("Rate", Format.fiatRate(f)), ReviewRow("Fee", Format.usd(fee)), ReviewRow("To", method),
            ], onChain: [], steps: ["Signing", "Sending", "Paying out"], done: "Sent", subtitle: Format.fiat(f, got))
        case let .cash(code, v, method, toPrivate):
            guard let f = catalog.fiat(code) else { return Review(title: "", verb: "", rows: [], onChain: [], steps: [], done: "", subtitle: "") }
            guard let r = self.fee(\.ramp) else { return Review(title: "", verb: "", rows: [], onChain: [], steps: [], done: "", subtitle: "") }
            let fee = v * r, got = (v - fee) / f.perUSDC
            var rows = [ReviewRow("You pay", Format.fiat(f, v)), ReviewRow("You get", Format.group(got, digits: 2) + " USDC"),
                        ReviewRow("Rate", Format.fiatRate(f)), ReviewRow("Fee", Format.fiat(f, fee)), ReviewRow("With", method)]
            if toPrivate { rows.append(ReviewRow("Lands", "Private balance")) }
            return Review(title: "Add " + code, verb: "Pay", rows: rows,
                          onChain: toPrivate ? vis(["Asset", "Amount", "Your address", "Ring address"], hidden: []) : [],
                          steps: [Self.waitWord(method), "Landing on " + net, "Added"], done: "Added", subtitle: Format.group(got, digits: 2) + " USDC")
        case let .shield(kind, s, v, r):
            let amt = Format.quantity(v, digits: 4) + " " + s, fee = Format.quantity(self.fee(\.ringSOL) ?? 0, digits: 5) + " SOL"
            let steps = ["Proving", "Sending", "Confirming"]
            switch kind {
            case .makePrivate:
                return Review(title: "Make private", verb: "Make private", rows: [ReviewRow("Amount", amt), ReviewRow("From", "Your address"), ReviewRow("To", "Your private balance"), ReviewRow("Fee", fee)],
                              onChain: vis(["Asset", "Amount", "Your address", "Ring address", "Transaction"], hidden: []), steps: steps, done: "Made private", subtitle: amt)
            case .makePublic:
                return Review(title: "Make public", verb: "Make public", rows: [ReviewRow("Amount", amt), ReviewRow("From", "Your private balance"), ReviewRow("To", "Your address"), ReviewRow("Fee", fee)],
                              onChain: vis(["Asset", "Amount", "Ring address", "Your address", "Transaction"], hidden: []), steps: steps, done: "Made public", subtitle: amt)
            case .send:
                let to = r?.name ?? ""
                if r?.hasPrivateBalance == false {
                    return Review(title: "Send to public address", verb: "Send publicly", rows: [ReviewRow("Amount", amt), ReviewRow("To", to), ReviewRow("Arrives", "Public address"), ReviewRow("Fee", fee)],
                                  onChain: vis(["Asset", "Amount", "Your address", "Their address", "Transaction"], hidden: []), steps: steps, done: "Sent", subtitle: amt + " to " + to)
                }
                return Review(title: "Send privately", verb: "Send privately", rows: [ReviewRow("Amount", amt), ReviewRow("To", to), ReviewRow("Arrives", "Private balance"), ReviewRow("Fee", fee)],
                              onChain: vis(["Asset", "Amount", "Memo", "Your address", "Their address", "Transaction"], hidden: ["Asset", "Amount", "Memo"]), steps: steps, done: "Sent privately", subtitle: amt + " to " + to)
            }
        case let .predict(id, side, v):
            guard let m = market(id), let t = predictQuote(id, side, usdc: v) else { return Review(title: "", verb: "", rows: [], onChain: [], steps: [], done: "", subtitle: "") }
            return Review(title: "Buy " + side.label, verb: "Slide to buy", rows: [
                ReviewRow("Market", m.question), ReviewRow("Buy", side.label), ReviewRow("You pay", Format.usd(v) + " USDC"),
                ReviewRow("Shares", Format.group(t.shares, digits: 2)), ReviewRow("Average price", PredictText.cents(t.average)),
                ReviewRow("Payout if " + side.label, Format.usd(t.payout), accent: true), ReviewRow("Max loss", Format.usd(v)),
                ReviewRow("Price impact", PredictText.points(t.impact)),
            ] + networkFee, onChain: [], steps: ["Signing", "Sending", "Confirming"], done: "Bought", subtitle: Format.group(t.shares, digits: 2) + " " + side.label + " shares")
        case let .claimPrediction(id), let .refundPrediction(id):
            let m = market(id), got = settlement(id), refund = m?.state == .voided
            let mine = portfolio.predictions.filter { $0.market == id && !$0.settled && (refund || $0.side == m?.state.winner) }
            let shares = mine.map { $0.side.label + " " + Format.group($0.shares, digits: 0) }.joined(separator: " and ")
            return Review(title: refund ? "Refund" : "Collect winnings", verb: refund ? "Slide to refund" : "Slide to collect", rows: [
                ReviewRow("Market", m?.question ?? ""), ReviewRow(refund ? "Result" : "Outcome", refund ? "Voided" : (m?.state.winner?.label ?? "")),
                ReviewRow("Shares", shares), ReviewRow("You get", "+" + Format.usd(got) + " USDC", accent: true),
            ] + networkFee, onChain: [], steps: ["Signing", "Sending", "Confirming"], done: refund ? "Refunded" : "Collected", subtitle: "+" + Format.usd(got) + " USDC")
        case let .exportWallet(address):
            return Review(title: "Export wallet", verb: "Export", rows: [
                ReviewRow("Opens", "Privy export page"), ReviewRow("Shows", "Your private key"),
                ReviewRow("Wallet", SolanaAddress.middleCut(address, keep: 4)), ReviewRow("Network", net),
            ], onChain: [], steps: [], done: "", subtitle: "")
        }
    }

    static func h(_ v: Double?) -> String { v.map { String(format: "%.2f", $0) } ?? "None" }

    func lendReview(_ a: MoneyAction, title: String, verb: String, k: String, v: Double, borrowSide: Bool, collateral: Bool) -> Review {
        let m = LendMath.market(k, lend), h = healthAfter(a)
        var rows = [ReviewRow("Amount", Format.quantity(v, digits: k == "BTC" ? 4 : 2) + " " + k),
                    ReviewRow(borrowSide ? "Borrow APY" : "Earn APY", Format.rate(borrowSide ? m?.borrow ?? 0 : m?.earn ?? 0))]
        if collateral { rows.append(ReviewRow("Use as collateral", "On")) }
        if h.before != nil || h.after != nil { rows.append(ReviewRow("Health", Self.h(h.before) + " to " + Self.h(h.after), accent: true)) }
        rows += networkFee
        return Review(title: title, verb: verb, rows: rows, onChain: [], steps: ["Signing", "Sending", "Confirming"], done: "Sent", subtitle: title + " " + k)
    }

    func vis(_ labels: [String], hidden: Set<String>) -> [OnChainRow] { labels.map { OnChainRow(label: $0, hidden: hidden.contains($0)) } }

    public static func waitWord(_ method: String) -> String {
        #if DEBUG
        switch method {
        case "QRIS": "Waiting for QRIS payment"
        case "UPI": "Waiting for UPI"
        case "M-Pesa": "Waiting for M-Pesa"
        case "Apple Pay": "Paying with Apple Pay"
        case "Card": "Charging card"
        case "Instant EFT": "Waiting for EFT"
        case "Bank transfer": "Waiting for transfer"
        default: "Waiting for " + method
        }
        #else
        "Waiting for " + method
        #endif
    }
}
