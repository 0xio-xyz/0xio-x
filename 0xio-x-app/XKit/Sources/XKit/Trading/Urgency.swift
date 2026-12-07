import Foundation

public enum MoneyRow: Equatable, Sendable, Identifiable {
    case position(Position, distance: Double, liquidation: Double?, hot: Bool)
    case lowHealth(symbol: String, amount: Double, health: Double)

    public var id: String {
        switch self {
        case .position(let p, _, _, _): "p-" + p.id
        case .lowHealth(let s, _, _): "h-" + s
        }
    }
}

public enum Urgency {
    public static let riskDistance = 0.25
    public static let lowHealth = 1.5
    public static let meterCells = 24

    public static func rows(_ p: Portfolio, prices: Prices, catalog c: Catalog, lend: [LendMarket] = [], quotes: [String: PositionQuote] = [:]) -> [MoneyRow] {
        let ps = p.positions.filter { $0.size > 0 }.map { x -> (Position, Double, Double?) in
            if let q = quotes[x.id] { return (x, PerpMath.distance(side: x.side, mark: q.mark, liquidation: q.liquidation), q.liquidation) }
            let l = c.asset(x.symbol)?.maintenance.flatMap { PerpMath.liquidation(side: x.side, size: x.size, entry: x.entry, margin: x.margin + x.funding, maintenance: $0) }
            return (x, PerpMath.distance(side: x.side, mark: prices[x.symbol], liquidation: l), l)
        }
        .sorted { $0.1 < $1.1 }
        let hot = ps.filter { $0.1 < riskDistance }.map { MoneyRow.position($0.0, distance: $0.1, liquidation: $0.2, hot: true) }
        let safe = ps.filter { $0.1 >= riskDistance }.map { MoneyRow.position($0.0, distance: $0.1, liquidation: $0.2, hot: false) }
        var low: [MoneyRow] = []
        if let h = LendMath.health(p, prices, c, lend), h < lowHealth {
            low = p.borrowed.filter { $0.value > 1e-9 }.sorted { $0.key < $1.key }.map { .lowHealth(symbol: $0.key, amount: $0.value, health: h) }
        }
        return hot + low + safe
    }

    public static func rows(_ p: Portfolio, prices: Prices, catalog c: Catalog, lending k: KaminoPosition, names: [PublicKey: String], quotes: [String: PositionQuote] = [:]) -> [MoneyRow] {
        rows(p, prices: prices, catalog: c, markets: [k], names: names, quotes: quotes)
    }

    // One obligation per lending market, so each market's borrows carry that market's own health.
    public static func rows(_ p: Portfolio, prices: Prices, catalog c: Catalog, markets: [KaminoPosition], names: [PublicKey: String], quotes: [String: PositionQuote] = [:]) -> [MoneyRow] {
        let base = rows(p.withoutLending, prices: prices, catalog: c, quotes: quotes)
        let hot = base.prefix { if case .position(_, _, _, true) = $0 { true } else { false } }
        let low = markets.flatMap { lowHealth($0, names: names) }.sorted { a, b in
            guard case let .lowHealth(_, _, x) = a, case let .lowHealth(_, _, y) = b else { return false }
            return x < y
        }
        return Array(hot) + low + base.dropFirst(hot.count)
    }

    public static func lowHealth(_ k: KaminoPosition, names: [PublicKey: String]) -> [MoneyRow] {
        guard let h = k.health, h < lowHealth else { return [] }
        return k.borrows.map { (names[$0.reserve] ?? $0.reserve.base58, $0.value) }.sorted { $0.0 < $1.0 }.map { .lowHealth(symbol: $0.0, amount: $0.1, health: h) }
    }

    public static func meterFill(distance d: Double) -> Int {
        max(1, Int((min(1, max(0, d) / 0.4) * Double(meterCells)).rounded()))
    }

    public static func healthDistance(_ h: Double) -> Double { min(0.4, max(0, (h - 1) / 2)) }
}

public struct BalancePart: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case cash, stocks, crypto, `private` }
    public let kind: Kind
    public let value: Double
    public var id: String { kind.rawValue }

    public var label: String {
        switch kind {
        case .cash: "Cash"
        case .stocks: "Stocks"
        case .crypto: "Crypto"
        case .private: "Private"
        }
    }

    public static func split(_ p: Portfolio, prices: Prices, catalog c: Catalog, perps: Double? = nil) -> [BalancePart] {
        var stocks = 0.0, crypto = 0.0
        for (k, q) in p.holdings where q > 0 { if c.asset(k)?.kind == .stock { stocks += q * prices[k] } else { crypto += q * prices[k] } }
        crypto += perps ?? Valuation.positionsValue(p, prices)
        return [BalancePart(kind: .cash, value: p.cash), BalancePart(kind: .stocks, value: stocks), BalancePart(kind: .crypto, value: crypto),
                BalancePart(kind: .private, value: Valuation.privateValue(p, prices, c))].filter { $0.value > 0.005 }
    }

    public static func dots(_ parts: [BalancePart], count: Int = 40) -> [Kind] {
        let total = parts.reduce(0) { $0 + $1.value }
        guard total > 0 else { return [] }
        var left = count, out: [Kind] = []
        for (i, x) in parts.enumerated() {
            let n = i == parts.count - 1 ? left : max(1, Int((x.value / total * Double(count)).rounded()))
            let k = min(n, left)
            out += Array(repeating: x.kind, count: max(0, k))
            left -= k
        }
        return out
    }
}
