import Foundation

public enum PerpMath {
    public static func liquidation(side: Side, size: Double, entry: Double, margin: Double, maintenance: Double) -> Double? {
        guard size > 0 else { return nil }
        let n = size * entry
        switch side {
        case .long:
            let p = (n - margin) / (size * (1 - maintenance))
            return p > 0 ? p : nil
        case .short:
            return (n + margin) / (size * (1 + maintenance))
        }
    }

    public static func pnl(side: Side, size: Double, entry: Double, mark: Double) -> Double { side.sign * size * (mark - entry) }

    public static func marginRatio(size: Double, mark: Double, equity: Double, maintenance: Double) -> Double {
        equity > 0 ? maintenance * size * mark / equity : 9.99
    }

    public static func distance(side: Side, mark: Double, liquidation: Double?) -> Double {
        guard let l = liquidation, mark > 0 else { return 9.99 }
        return side == .long ? (mark - l) / mark : (l - mark) / mark
    }

    public static func leverage(at fraction: Double, min: Double, max: Double, step: Double) -> Double {
        let f = Swift.min(1, Swift.max(0, fraction))
        let v = min + f * (max - min)
        return snap(v, min: min, max: max, step: step)
    }

    public static func fraction(of leverage: Double, min: Double, max: Double) -> Double {
        guard max > min else { return 0 }
        return (leverage - min) / (max - min)
    }

    public static func leverageFill(_ leverage: Double, min: Double, max: Double, units: Int) -> Int {
        Swift.min(units, Swift.max(1, Int((fraction(of: leverage, min: min, max: max) * Double(units)).rounded())))
    }

    public static func snap(_ v: Double, min: Double, max: Double, step: Double) -> Double {
        let s = (v / step).rounded() * step
        return (Swift.min(max, Swift.max(min, s)) * 10).rounded() / 10
    }
}

public struct Prices: Sendable, Equatable {
    public var values: [String: Double]
    public init(_ values: [String: Double]) { self.values = values }
    public subscript(_ s: String) -> Double { values[s] ?? 0 }
}

public enum Valuation {
    public static func priceOf(_ s: String, _ prices: Prices, _ c: Catalog) -> Double { c.stables[s] ?? prices[s] }

    public static func holdings(_ p: Portfolio, _ prices: Prices) -> Double { p.holdings.reduce(0) { $0 + $1.value * prices[$1.key] } }

    public static func positionsPnl(_ p: Portfolio, _ prices: Prices) -> Double {
        p.positions.reduce(0) { $0 + PerpMath.pnl(side: $1.side, size: $1.size, entry: $1.entry, mark: prices[$1.symbol]) }
    }

    public static func privateValue(_ p: Portfolio, _ prices: Prices, _ c: Catalog) -> Double {
        p.privateBalances.reduce(0) { $0 + $1.value * priceOf($1.key, prices, c) }
    }

    public static func positionsValue(_ p: Portfolio, _ prices: Prices) -> Double {
        p.positions.reduce(0) { $0 + $1.margin + $1.funding } + positionsPnl(p, prices)
    }

    public static func total(_ p: Portfolio, _ prices: Prices, _ c: Catalog, perps: Double? = nil) -> Double {
        let sup = p.supplied.reduce(0) { $0 + $1.value * (c.isStable($1.key) ? 1 : prices[$1.key]) }
        return p.cash + holdings(p, prices) + (perps ?? positionsValue(p, prices)) + sup + privateValue(p, prices, c) - LendMath.debt(p, prices, c)
    }

    public static func dayChange(_ p: Portfolio, _ prices: Prices, _ c: Catalog, opens: [String: Double]) -> Double {
        p.holdings.reduce(0) { acc, kv in
            guard let o = opens[kv.key], o > 0 else { return acc }
            return acc + kv.value * (prices[kv.key] - o)
        }
    }
}
