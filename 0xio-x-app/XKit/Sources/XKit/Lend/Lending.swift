import Foundation

public struct LendMarket: Sendable, Identifiable, Equatable, Codable {
    public let symbol: String
    public let deposits: Double
    public let borrows: Double
    public let earn: Double
    public let borrow: Double
    public let fee: Double
    public let ltv: Double
    public let liquidationThreshold: Double
    public var id: String { symbol }

    public init(symbol: String, deposits: Double, borrows: Double, earn: Double, borrow: Double, fee: Double, ltv: Double, liquidationThreshold: Double) {
        self.symbol = symbol; self.deposits = deposits; self.borrows = borrows; self.earn = earn; self.borrow = borrow
        self.fee = fee; self.ltv = ltv; self.liquidationThreshold = liquidationThreshold
    }

    public var available: Double { max(0, deposits - borrows) }
    public var utilization: Double { deposits > 0 ? borrows / deposits : 0 }
}

public struct RateHistory: Sendable, Equatable, Codable {
    public let earn: [Double]
    public let borrow: [Double]
    public init(earn: [Double], borrow: [Double]) { self.earn = earn; self.borrow = borrow }

    public struct Range: Sendable, Equatable { public let low: Double, average: Double, high: Double }

    public static func range(_ a: [Double]) -> Range {
        guard let lo = a.min(), let hi = a.max() else { return Range(low: 0, average: 0, high: 0) }
        return Range(low: lo, average: a.reduce(0, +) / Double(a.count), high: hi)
    }
}

public protocol LendingDataSource: Sendable {
    func markets(for scope: Scope) async throws -> [LendMarket]
    func history(_ symbol: String, for scope: Scope) async throws -> RateHistory
}

public struct UnavailableLending: LendingDataSource {
    public init() {}
    public func markets(for scope: Scope) async throws -> [LendMarket] { throw ProviderError.unavailable }
    public func history(_ symbol: String, for scope: Scope) async throws -> RateHistory { throw ProviderError.unavailable }
}

#if DEBUG
public struct MockLending: LendingDataSource {
    public init() {}

    public static let markets: [LendMarket] = [
        LendMarket(symbol: "USDC", deposits: 102.93e6, borrows: 76.17e6, earn: 0.068, borrow: 0.092, fee: 0.10, ltv: 0.8, liquidationThreshold: 0.85),
        LendMarket(symbol: "SOL", deposits: 1.24e6, borrows: 1.1532e6, earn: 0.031, borrow: 0.054, fee: 0.15, ltv: 0.65, liquidationThreshold: 0.75),
        LendMarket(symbol: "ETH", deposits: 38_400, borrows: 18_816, earn: 0.024, borrow: 0.041, fee: 0.15, ltv: 0.7, liquidationThreshold: 0.78),
        LendMarket(symbol: "BTC", deposits: 1_920, borrows: 729.6, earn: 0.012, borrow: 0.029, fee: 0.15, ltv: 0.7, liquidationThreshold: 0.78),
        LendMarket(symbol: "NVDA", deposits: 41_200, borrows: 14_420, earn: 0.009, borrow: 0.028, fee: 0.15, ltv: 0.5, liquidationThreshold: 0.6),
        LendMarket(symbol: "AAPL", deposits: 52_000, borrows: 15_600, earn: 0.007, borrow: 0.024, fee: 0.15, ltv: 0.5, liquidationThreshold: 0.6),
        LendMarket(symbol: "TSLA", deposits: 30_500, borrows: 13_725, earn: 0.014, borrow: 0.036, fee: 0.15, ltv: 0.45, liquidationThreshold: 0.55),
        LendMarket(symbol: "SPY", deposits: 18_400, borrows: 4_600, earn: 0.005, borrow: 0.021, fee: 0.15, ltv: 0.6, liquidationThreshold: 0.7),
    ]

    public func markets(for scope: Scope) async throws -> [LendMarket] { Self.markets }

    public func history(_ symbol: String, for scope: Scope) async throws -> RateHistory {
        guard let m = Self.markets.first(where: { $0.symbol == symbol }) else { throw ProviderError.unavailable }
        return Self.history(m)
    }

    public static func history(_ m: LendMarket) -> RateHistory {
        let seed = m.symbol.count * 97 + Int(m.symbol.unicodeScalars.first?.value ?? 0)
        return RateHistory(earn: series(seed: seed, n: 26, end: m.earn, vol: 0.16, start: m.earn * 0.8),
                           borrow: series(seed: seed + 11, n: 26, end: m.borrow, vol: 0.12, start: m.borrow * 0.85))
    }

    static func series(seed: Int, n: Int, end: Double, vol: Double, start: Double) -> [Double] {
        var s = seed, v = start
        var out: [Double] = []
        for i in 0..<n {
            s = (s * 9301 + 49297) % 233280
            let r = Double(s) / 233280
            v += (end - v) / Double(n - i) + (r - 0.5) * end * vol
            out.append(max(end * 0.2, v))
        }
        out[n - 1] = end
        return out
    }
}
#endif

public enum LendMath {
    static func px(_ s: String, _ prices: Prices, _ c: Catalog) -> Double { c.isStable(s) ? 1 : prices[s] }

    public static func market(_ s: String, _ lend: [LendMarket]) -> LendMarket? { lend.first { $0.symbol == s } }

    public static func canBackBorrow(collateral c: String, borrow k: String) -> Bool { c != k }

    public static func collateral(_ p: Portfolio, for k: String) -> [String] {
        p.collateral.filter { canBackBorrow(collateral: $0, borrow: k) && (p.supplied[$0] ?? 0) > 1e-12 }
    }

    public static func deposited(_ p: Portfolio, _ prices: Prices, _ c: Catalog) -> Double {
        p.supplied.reduce(0) { $0 + $1.value * px($1.key, prices, c) }
    }

    public static func debt(_ p: Portfolio, _ prices: Prices, _ c: Catalog) -> Double {
        p.borrowed.reduce(0) { $0 + $1.value * px($1.key, prices, c) }
    }

    public static func debt(_ p: Portfolio, _ k: String, _ prices: Prices, _ c: Catalog) -> Double { (p.borrowed[k] ?? 0) * px(k, prices, c) }

    public static func liquidationValue(_ p: Portfolio, for k: String, _ prices: Prices, _ c: Catalog, _ lend: [LendMarket]) -> Double {
        collateral(p, for: k).reduce(0) { $0 + (p.supplied[$1] ?? 0) * px($1, prices, c) * (market($1, lend)?.liquidationThreshold ?? 0) }
    }

    public static func limit(_ p: Portfolio, for k: String, _ prices: Prices, _ c: Catalog, _ lend: [LendMarket]) -> Double {
        collateral(p, for: k).reduce(0) { $0 + (p.supplied[$1] ?? 0) * px($1, prices, c) * (market($1, lend)?.ltv ?? 0) }
    }

    public static func borrowed(_ p: Portfolio) -> [String] { p.borrowed.filter { $0.value > 1e-12 }.keys.sorted() }

    public static func health(_ p: Portfolio, for k: String, debt d: Double? = nil, _ prices: Prices, _ c: Catalog, _ lend: [LendMarket]) -> Double? {
        let v = d ?? debt(p, k, prices, c)
        return v > 1e-12 ? liquidationValue(p, for: k, prices, c, lend) / v : nil
    }

    public static func health(_ p: Portfolio, _ prices: Prices, _ c: Catalog, _ lend: [LendMarket]) -> Double? {
        borrowed(p).compactMap { health(p, for: $0, prices, c, lend) }.min()
    }

    public static func used(_ p: Portfolio, _ prices: Prices, _ c: Catalog, _ lend: [LendMarket]) -> Double {
        borrowed(p).map { debt(p, $0, prices, c) / max(1e-9, limit(p, for: $0, prices, c, lend)) }.max() ?? 0
    }

    public static func borrowable(_ p: Portfolio, _ k: String, _ prices: Prices, _ c: Catalog, _ lend: [LendMarket]) -> Double {
        let price = px(k, prices, c)
        return price > 0 ? max(0, limit(p, for: k, prices, c, lend) - debt(p, k, prices, c)) / price : 0
    }

    public static func netAPY(_ p: Portfolio, _ prices: Prices, _ c: Catalog, _ lend: [LendMarket]) -> Double {
        let dv = deposited(p, prices, c)
        guard dv > 0 else { return 0 }
        let e = p.supplied.reduce(0) { $0 + $1.value * px($1.key, prices, c) * (market($1.key, lend)?.earn ?? 0) }
        let b = p.borrowed.reduce(0) { $0 + $1.value * px($1.key, prices, c) * (market($1.key, lend)?.borrow ?? 0) }
        return (e - b) / dv
    }

    public static func withdrawable(_ p: Portfolio, _ k: String, _ prices: Prices, _ c: Catalog, _ lend: [LendMarket]) -> Double {
        let dep = p.supplied[k] ?? 0
        guard let m = market(k, lend) else { return 0 }
        var cap = min(dep, m.available)
        guard p.collateral.contains(k) else { return cap }
        for b in borrowed(p) where canBackBorrow(collateral: k, borrow: b) {
            let room = limit(p, for: b, prices, c, lend) - debt(p, b, prices, c)
            let per = px(k, prices, c) * m.ltv
            cap = min(cap, per > 0 ? max(0, room / per) : 0)
        }
        return cap
    }

    public static func toggled(_ p: Portfolio, _ k: String) -> Portfolio {
        var a = p
        if a.collateral.contains(k) { a.collateral.removeAll { $0 == k } } else { a.collateral.append(k) }
        return a
    }

    public static let collateralFloor = 1.05
}

public enum LendSide: String, Sendable, Equatable, CaseIterable {
    case deposit, withdraw, borrow, repay

    public var title: String { rawValue.prefix(1).uppercased() + rawValue.dropFirst() }

    public func action(_ k: String, _ v: Double, collateral: Bool = false) -> MoneyAction {
        switch self {
        case .deposit: .deposit(symbol: k, amount: v, collateral: collateral)
        case .withdraw: .withdraw(symbol: k, amount: v)
        case .borrow: .borrow(symbol: k, amount: v)
        case .repay: .repay(symbol: k, amount: v)
        }
    }
}
