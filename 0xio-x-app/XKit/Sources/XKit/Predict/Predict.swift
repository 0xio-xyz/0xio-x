import Foundation

public enum Outcome: String, Sendable, Codable, CaseIterable { case yes, no
    public var label: String { self == .yes ? "YES" : "NO" }
}

public enum PMAMM {
    public static func Phi(_ z: Double) -> Double { 0.5 * erfc(-z / 2.squareRoot()) }
    public static func phi(_ z: Double) -> Double { exp(-z * z / 2) / (2 * Double.pi).squareRoot() }

    public static func invPhi(_ p: Double) -> Double {
        let q = min(max(p, 1e-12), 1 - 1e-12)
        var lo = -9.0, hi = 9.0
        for _ in 0..<100 { let m = (lo + hi) / 2; if Phi(m) < q { lo = m } else { hi = m } }
        return (lo + hi) / 2
    }

    public static func dynamicL(_ l0: Double, timeLeft: Double) -> Double { l0 * max(timeLeft, 0).squareRoot() }

    public static func reserves(price p: Double, L: Double) -> (x: Double, y: Double) {
        let z = invPhi(p), y = L * (z * Phi(z) + phi(z))
        return (y - L * z, y)
    }

    public static func price(x: Double, y: Double, L: Double) -> Double { Phi((y - x) / L) }

    public static func invariant(x: Double, y: Double, L: Double) -> Double {
        let d = y - x
        return d * Phi(d / L) + L * phi(d / L) - y
    }

    public static func value(price p: Double, L: Double) -> Double { L * phi(invPhi(p)) }

    static func solveGap(L: Double, target: Double) -> Double {
        var lo = -40 * L, hi = max(40 * L, 2 * target + L)
        for _ in 0..<200 {
            let d = (lo + hi) / 2
            if d * Phi(d / L) + L * phi(d / L) < target { lo = d } else { hi = d }
        }
        return (lo + hi) / 2
    }

    public struct Trade: Sendable, Equatable {
        public let side: Outcome
        public let cost: Double
        public let shares: Double
        public let priceBefore: Double
        public let priceAfter: Double
        public let x: Double
        public let y: Double
        public var average: Double { shares > 0 ? cost / shares : priceBefore }
        public var impact: Double { priceAfter - priceBefore }
        public var payout: Double { shares }
    }

    public static func buy(_ side: Outcome, cost: Double, x: Double, y: Double, L: Double) -> Trade {
        let yes = price(x: x, y: y, L: L)
        let before = side == .yes ? yes : 1 - yes
        guard cost > 0, L > 0 else { return Trade(side: side, cost: 0, shares: 0, priceBefore: before, priceAfter: before, x: x, y: y) }
        if side == .yes {
            let y2 = y + cost, x2 = y2 - solveGap(L: L, target: y2)
            return Trade(side: side, cost: cost, shares: cost + x - x2, priceBefore: before, priceAfter: price(x: x2, y: y2, L: L), x: x2, y: y2)
        }
        let x2 = x + cost
        var lo = 0.0, hi = y + cost
        for _ in 0..<200 {
            let y2 = (lo + hi) / 2
            if invariant(x: x2, y: y2, L: L) > 0 { lo = y2 } else { hi = y2 }
        }
        let y2 = (lo + hi) / 2
        return Trade(side: side, cost: cost, shares: cost + y - y2, priceBefore: before, priceAfter: 1 - price(x: x2, y: y2, L: L), x: x2, y: y2)
    }

    public static func cost(_ side: Outcome, shares: Double, x: Double, y: Double, L: Double) -> Double {
        guard shares > 0 else { return 0 }
        var lo = 0.0, hi = shares
        for _ in 0..<200 {
            let c = (lo + hi) / 2
            if buy(side, cost: c, x: x, y: y, L: L).shares < shares { lo = c } else { hi = c }
        }
        return (lo + hi) / 2
    }
}

public enum MarketState: String, Sendable, Codable { case open, resolving, resolvedYes, resolvedNo, disputed, voided
    public var resolved: Bool { self == .resolvedYes || self == .resolvedNo }
    public var winner: Outcome? { self == .resolvedYes ? .yes : self == .resolvedNo ? .no : nil }
    public var label: String {
        switch self {
        case .open: "Open"
        case .resolving: "Resolving"
        case .resolvedYes: "Resolved YES"
        case .resolvedNo: "Resolved NO"
        case .disputed: "Disputed"
        case .voided: "Voided"
        }
    }
}

public enum PredictCategory: String, Sendable, Codable, CaseIterable { case crypto = "Crypto", stocks = "Stocks", macro = "Macro" }

public struct PredictMarket: Sendable, Identifiable, Equatable, Codable {
    public let id: String
    public let question: String
    public let short: String
    public let category: PredictCategory
    public let symbol: String?
    public var price: Double
    public var volume: Double
    public let closes: Date
    public let source: String
    public var state: MarketState
    public let liquidity: Double
    public let history: [Double]

    public init(id: String, question: String, short: String, category: PredictCategory, symbol: String?, price: Double, volume: Double, closes: Date, source: String, state: MarketState, liquidity: Double, history: [Double]) {
        self.id = id; self.question = question; self.short = short; self.category = category; self.symbol = symbol; self.price = price; self.volume = volume
        self.closes = closes; self.source = source; self.state = state; self.liquidity = liquidity; self.history = history
    }

    public func daysLeft(_ now: Date) -> Double { max(0, closes.timeIntervalSince(now) / 86400) }
    public func closingSoon(_ now: Date) -> Bool { state == .open && daysLeft(now) < 1 }
    public func L(_ now: Date) -> Double { PMAMM.dynamicL(liquidity, timeLeft: max(daysLeft(now), 0.02)) }
    public func outcomePrice(_ o: Outcome) -> Double { o == .yes ? price : 1 - price }

    public func quote(_ side: Outcome, usdc: Double, now: Date) -> PMAMM.Trade {
        let L = L(now), r = PMAMM.reserves(price: price, L: L)
        return PMAMM.buy(side, cost: usdc, x: r.x, y: r.y, L: L)
    }

    public func depth(_ now: Date, columns: Int = 19) -> [Double] {
        let L = L(now)
        return (0..<columns).map { i in PMAMM.phi(PMAMM.invPhi(0.05 + Double(i) * 0.9 / Double(max(1, columns - 1)))) * L }
    }
}

public struct PredictPosition: Sendable, Identifiable, Equatable, Codable {
    public let market: String
    public let side: Outcome
    public var shares: Double
    public var cost: Double
    public var settled = false
    public var id: String { market + ":" + side.rawValue }
    public var average: Double { shares > 0 ? cost / shares : 0 }
    public init(market: String, side: Outcome, shares: Double, cost: Double, settled: Bool = false) {
        self.market = market; self.side = side; self.shares = shares; self.cost = cost; self.settled = settled
    }
}

public enum PredictText {
    public static func cents(_ p: Double) -> String { "\(Int((min(max(p, 0), 1) * 100).rounded()))¢" }
    public static func percent(_ p: Double) -> String { "\(Int((p * 100).rounded()))%" }
    public static func points(_ d: Double) -> String { (d < 0 ? "-" : "+") + String(format: "%.1f", abs(d * 100)) + " pts" }
    public static func left(_ days: Double) -> String { days <= 0 ? "Closed" : days < 1 ? "\(max(1, Int((days * 24).rounded())))h" : "\(Int(days.rounded()))d" }
}

public protocol PredictionDataSource: Sendable {
    func markets(for scope: Scope) async throws -> [PredictMarket]
}

public struct UnavailablePrediction: PredictionDataSource {
    public init() {}
    public func markets(for scope: Scope) async throws -> [PredictMarket] { throw ProviderError.unavailable }
}

#if DEBUG
public struct MockPrediction: PredictionDataSource {
    let now: @Sendable () -> Date
    public init(now: @escaping @Sendable () -> Date = { Date() }) { self.now = now }

    struct Seed { let id, q, short: String; let cat: PredictCategory; let sym: String; let p, vol, days, l0: Double; let st: MarketState; let src: String }

    static let seeds: [Seed] = [
        Seed(id: "sol70", q: "SOL above $70 this Friday", short: "SOL $70 Fri", cat: .crypto, sym: "SOL", p: 0.58, vol: 412_000, days: 0.75, l0: 9000, st: .open, src: "SOL/USD oracle"),
        Seed(id: "btc65", q: "BTC above $65,000 on Dec 31", short: "BTC $65K Dec 31", cat: .crypto, sym: "BTC", p: 0.31, vol: 4_210_000, days: 29, l0: 14000, st: .open, src: "BTC/USD oracle"),
        Seed(id: "nvda160", q: "NVDA above $160 by Friday", short: "NVDA $160 Fri", cat: .stocks, sym: "NVDA", p: 0.22, vol: 960_000, days: 2.4, l0: 9000, st: .open, src: "NVDA close"),
        Seed(id: "eth1800", q: "ETH above $1,800 on Dec 31", short: "ETH $1.8K Dec 31", cat: .crypto, sym: "ETH", p: 0.34, vol: 1_340_000, days: 29, l0: 11000, st: .open, src: "ETH/USD oracle"),
        Seed(id: "tsla400", q: "TSLA above $400 on Dec 31", short: "TSLA $400 Dec 31", cat: .stocks, sym: "TSLA", p: 0.61, vol: 780_000, days: 29, l0: 8000, st: .open, src: "TSLA close"),
        Seed(id: "aapl250", q: "AAPL closes above $250 on Dec 12", short: "AAPL $250 Dec 12", cat: .stocks, sym: "AAPL", p: 0.47, vol: 530_000, days: 10, l0: 8000, st: .open, src: "AAPL close"),
        Seed(id: "nvda148", q: "NVDA above $148 on Dec 1", short: "NVDA $148 Dec 1", cat: .stocks, sym: "NVDA", p: 0.81, vol: 530_000, days: -1, l0: 8000, st: .resolving, src: "NVDA close"),
        Seed(id: "btc58", q: "BTC above $58,000 on Nov 30", short: "BTC $58K Nov 30", cat: .crypto, sym: "BTC", p: 0.99, vol: 3_120_000, days: -2, l0: 12000, st: .resolvedYes, src: "BTC/USD oracle"),
        Seed(id: "tsla450", q: "TSLA above $450 on Nov 28", short: "TSLA $450 Nov 28", cat: .stocks, sym: "TSLA", p: 0.01, vol: 410_000, days: -4, l0: 8000, st: .resolvedNo, src: "TSLA close"),
        Seed(id: "eth1700", q: "ETH above $1,700 on Nov 29", short: "ETH $1.7K Nov 29", cat: .crypto, sym: "ETH", p: 0.5, vol: 880_000, days: -3, l0: 8000, st: .disputed, src: "ETH/USD oracle"),
        Seed(id: "sol75", q: "SOL above $75 on Nov 27", short: "SOL $75 Nov 27", cat: .crypto, sym: "SOL", p: 0.5, vol: 290_000, days: -5, l0: 8000, st: .voided, src: "SOL/USD oracle"),
    ]

    public static let positions: [PredictPosition] = [
        PredictPosition(market: "sol70", side: .yes, shares: 120, cost: 62.4),
        PredictPosition(market: "nvda160", side: .no, shares: 80, cost: 61.6),
        PredictPosition(market: "btc58", side: .yes, shares: 50, cost: 30.5),
        PredictPosition(market: "tsla450", side: .yes, shares: 40, cost: 18),
        PredictPosition(market: "sol75", side: .no, shares: 60, cost: 30),
    ]

    public static func markets(at now: Date) -> [PredictMarket] {
        seeds.enumerated().map { i, s in
            var r = Mulberry32(seed: i * 97 + 13)
            var v = 0.0, a: [Double] = []
            for _ in 0..<48 { v = v * 0.9 + (r.next() - 0.5) * 0.9; a.append(v) }
            let endP = s.st == .resolvedYes ? 0.93 : s.st == .resolvedNo ? 0.06 : s.p
            let end = PMAMM.invPhi(min(0.97, max(0.03, endP))), last = a.last ?? 0
            let hist = a.enumerated().map { k, x in PMAMM.Phi(end + (x - last) * (0.35 + 0.65 * (1 - Double(k) / 48))) }
            return PredictMarket(id: s.id, question: s.q, short: s.short, category: s.cat, symbol: s.sym, price: s.p, volume: s.vol,
                                 closes: now.addingTimeInterval(s.days * 86400), source: s.src, state: s.st, liquidity: s.l0, history: hist)
        }
    }

    public func markets(for scope: Scope) async throws -> [PredictMarket] { Self.markets(at: now()) }
}
#endif
