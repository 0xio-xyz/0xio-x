import Foundation

public enum OddsLevel: String, Codable, Sendable, Hashable {
    case lo, md, hi

    public init(_ raw: String?) { self = raw.flatMap(OddsLevel.init(rawValue:)) ?? .lo }
}

public struct OddsThresholds: Codable, Sendable, Hashable {
    public var redNumber: Double
    public var redIsland: Double
    public init(redNumber: Double = OddsMath.redNumber, redIsland: Double = OddsMath.redIsland) { self.redNumber = redNumber; self.redIsland = redIsland }

    public static let standard = OddsThresholds()

    public func level(_ odds: Double) -> OddsLevel { odds >= redIsland ? .hi : odds >= redNumber ? .md : .lo }
}

public struct OddsResult: Sendable, Hashable {
    public let odds: Double
    public let level: OddsLevel
    public let liq: Double
    public let away: Double
}

public enum OddsMath {
    public static let leverages = [5, 10, 20]
    public static let widgetLeverages = [2, 3, 5, 10, 20, 25, 50]
    public static let maintenance = 0.005
    public static let redNumber = 0.1
    public static let redIsland = 0.25
    public static let horizonDays = 1.0
    public static let fundingsPerDay = 3.0

    static func erf(_ x: Double) -> Double {
        let s: Double = x < 0 ? -1 : x > 0 ? 1 : 0, a = abs(x), t = 1 / (1 + 0.3275911 * a)
        return s * (1 - ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * exp(-a * a))
    }

    public static func normCdf(_ x: Double) -> Double { 0.5 * (1 + erf(x / 2.0.squareRoot())) }

    public static func liquidation(entry: Double, leverage: Double, side: Side, maintenance mm: Double = maintenance) -> Double {
        side == .long ? entry * (1 - 1 / leverage + mm) : entry * (1 + 1 / leverage - mm)
    }

    public static func odds(price: Double, liq: Double, side: Side, sigma: Double, funding8hPct: Double = 0, days: Double = horizonDays, thresholds: OddsThresholds = .standard) -> OddsResult? {
        guard price > 0, liq > 0, sigma > 0, price.isFinite, liq.isFinite, sigma.isFinite else { return nil }
        let barrier = liq + price * fundingsPerDay * days * funding8hPct / 100
        let crossed = side == .long ? price <= barrier : price >= barrier
        let away = crossed ? 0 : abs(log(price / barrier)) / sigma
        let o = crossed ? 1 : min(1, 2 * normCdf(-away / days.squareRoot()))
        return OddsResult(odds: o, level: thresholds.level(o), liq: liq, away: away)
    }

    public static func preset(price: Double, leverage: Double, side: Side, sigma: Double, funding8hPct: Double, thresholds: OddsThresholds = .standard) -> OddsResult? {
        odds(price: price, liq: liquidation(entry: price, leverage: leverage, side: side), side: side, sigma: sigma, funding8hPct: funding8hPct, thresholds: thresholds)
    }

    public static func fundingPerDayUSD(notional: Double, funding8hPct: Double, side: Side) -> Double {
        notional * funding8hPct * fundingsPerDay * side.sign / 100
    }

    public static func percent(_ o: Double) -> String { String(format: "%.1f%%", max(0, min(1, o)) * 100) }
}
