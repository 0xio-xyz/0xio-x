import Foundation

public enum LendAlert: Equatable, Sendable { case dropping(Double), critical(Double) }

public struct HealthWatch: Codable, Sendable, Equatable {
    public var below = false
    public var warnAt: Int?
    public var criticalAt: Int?
    public init() {}

    public static let warnGap = 6 * 3600
    public static let criticalGap = 2 * 3600
    public static let rearm = 0.05

    public mutating func check(_ health: Double?, _ l: LiveLevels, now: Int) -> LendAlert? {
        guard let h = health, h.isFinite else { below = false; return nil }
        if h < l.critical {
            below = true
            guard criticalAt.map({ now - $0 >= Self.criticalGap }) ?? true else { return nil }
            criticalAt = now
            return l.lend ? .critical(h) : nil
        }
        if h < l.warn {
            guard !below else { return nil }
            below = true
            guard warnAt.map({ now - $0 >= Self.warnGap }) ?? true else { return nil }
            warnAt = now
            return l.lend ? .dropping(h) : nil
        }
        if h >= l.warn + Self.rearm { below = false }
        return nil
    }

    public static func low(_ health: Double?, _ l: LiveLevels, running: Bool) -> Bool {
        guard let h = health, h.isFinite else { return false }
        return running ? h <= l.healthCalm : h < l.healthLow
    }
}

public struct RateMove: Equatable, Sendable {
    public let key: String
    public let symbol: String
    public let apy: Double
    public let was: Double
}

public struct RateWatch: Codable, Sendable, Equatable {
    public var base: [String: Double] = [:]
    public var at: Int?
    public init() {}

    public static let gap = 86400

    public mutating func check(_ supplied: [(key: String, symbol: String, apy: Double)], _ l: LiveLevels, now: Int) -> RateMove? {
        let keys = Set(supplied.map(\.key))
        base = base.filter { keys.contains($0.key) }
        var hit: RateMove?
        for s in supplied where s.apy.isFinite {
            guard let b = base[s.key] else { base[s.key] = s.apy; continue }
            guard hit == nil, abs(s.apy - b) >= l.rateFraction - 1e-12, at.map({ now - $0 >= Self.gap }) ?? true else { continue }
            hit = RateMove(key: s.key, symbol: s.symbol, apy: s.apy, was: b)
        }
        guard let h = hit, l.rate, l.lend else { return nil }
        base[h.key] = h.apy
        at = now
        return h
    }
}

public struct DistanceWatch: Codable, Sendable, Equatable {
    public var band = 0
    public var alerted = 0
    public var at: Int?
    public init() {}

    public static let gap = 30 * 60
    public static let rearm = 0.005

    public static func band(_ d: Double, _ l: LiveLevels, prev: Int) -> Int {
        let raw = d < l.second ? 2 : d < l.first ? 1 : 0
        guard raw < prev else { return raw }
        let held = d < l.second + rearm ? 2 : d < l.first + rearm ? 1 : 0
        return max(raw, min(prev, held))
    }

    public mutating func check(_ distance: Double, _ l: LiveLevels, now: Int) -> Int? {
        guard distance.isFinite else { return nil }
        band = Self.band(distance, l, prev: band)
        alerted = min(alerted, band)
        guard l.perp, band > alerted, at.map({ now - $0 >= Self.gap }) ?? true else { return nil }
        alerted = band
        at = now
        return band
    }
}

public enum PredictWatch {
    public static func countdown(endTS: Int64, now: Int64, _ l: LiveLevels) -> Bool {
        l.predict && now < endTS && now >= endTS - Int64(l.lead)
    }

    public static func stuckDays(endTS: Int64, resolved: Bool, pair: UInt64, now: Int64, last: Int64?, _ l: LiveLevels) -> Int? {
        guard l.predict, !resolved, pair > 0, now - endTS >= Int64(l.redeem) else { return nil }
        if let last, now - last < 30 * 86400 { return nil }
        return Int((now - endTS) / 86400)
    }
}

public enum LendLive {
    public static func perDay(_ p: KaminoPosition, _ reserves: [PublicKey: KaminoReserve]) -> Double {
        let e = p.deposits.reduce(0) { $0 + $1.value * (reserves[$1.reserve]?.supplyAPY ?? 0) }
        let b = p.borrows.reduce(0) { $0 + $1.value * (reserves[$1.reserve]?.borrowAPY ?? 0) }
        return (e - b) / 365
    }

    public static func dayFraction(_ now: Date) -> Double {
        let t = now.timeIntervalSince1970
        return max(0, min(1, t.truncatingRemainder(dividingBy: 86400) / 86400))
    }

    public static func earnedToday(perDay: Double, now: Date) -> Double { perDay * dayFraction(now) }

    public static func liquidationPrice(unhealthy: Double, debt: Double, borrowValue: Double, borrowAmount: Double, factor: Double) -> Double? {
        let f = max(1, factor), others = debt - borrowValue * f
        guard borrowAmount > 0, unhealthy - others > 0 else { return nil }
        return (unhealthy - others) / (borrowAmount * f)
    }

    public static func dial(_ health: Double?) -> Double {
        guard let h = health, h.isFinite else { return 1 }
        return max(0, min(1, (h - 1) / 2))
    }
}

public enum PerpLive {
    public static let span = 0.15

    public static func meter(_ distance: Double, cells: Int) -> Int {
        guard cells > 0, distance.isFinite else { return 0 }
        return max(0, min(cells - 1, Int((max(0, distance) / span * Double(cells)).rounded())))
    }

    public static func ring(_ distance: Double) -> Double { distance.isFinite ? max(0, min(1, distance / span)) : 0 }
}

public extension Format {
    static func signedUSD4(_ n: Double) -> String { abs(n) < 0.00005 ? "$0" : (n < 0 ? "-$" : "+$") + group(abs(n), digits: 4) }
}
