import Foundation

public enum LiveLevel: String, CaseIterable, Codable, Sendable {
    case healthWarn, healthCritical, rateMove, distFirst, distSecond, leadHours, redeemDays

    public var bounds: ClosedRange<Int> {
        switch self {
        case .healthWarn, .healthCritical: 105...300
        case .rateMove: 1...50
        case .distFirst, .distSecond: 10...200
        case .leadHours: 1...72
        case .redeemDays: 1...30
        }
    }

    public var step: Int {
        switch self {
        case .healthWarn, .healthCritical, .distFirst, .distSecond: 5
        default: 1
        }
    }

    public var name: String {
        switch self {
        case .healthWarn: "Health warning"
        case .healthCritical: "Health critical"
        case .rateMove: "Earn rate move"
        case .distFirst: "First alert"
        case .distSecond: "Second alert"
        case .leadHours: "Countdown"
        case .redeemDays: "Redeem reminder"
        }
    }
}

public struct LiveLevels: Codable, Sendable, Hashable {
    public var lend = true
    public var rate = true
    public var perp = true
    public var predict = true
    public var healthWarn = 150
    public var healthCritical = 115
    public var rateMove = 5
    public var distFirst = 50
    public var distSecond = 25
    public var leadHours = 24
    public var redeemDays = 7

    public init() {}

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let z = LiveLevels()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? def }
        lend = v(.lend, z.lend); rate = v(.rate, z.rate); perp = v(.perp, z.perp); predict = v(.predict, z.predict)
        healthWarn = v(.healthWarn, z.healthWarn); healthCritical = v(.healthCritical, z.healthCritical); rateMove = v(.rateMove, z.rateMove)
        distFirst = v(.distFirst, z.distFirst); distSecond = v(.distSecond, z.distSecond); leadHours = v(.leadHours, z.leadHours); redeemDays = v(.redeemDays, z.redeemDays)
        self = validated()
    }

    public var warn: Double { Double(healthWarn) / 100 }
    public var critical: Double { Double(healthCritical) / 100 }
    public var rateFraction: Double { Double(rateMove) / 1000 }
    public var first: Double { Double(distFirst) / 1000 }
    public var second: Double { Double(distSecond) / 1000 }
    public var lead: Int { leadHours * 3600 }
    public var redeem: Int { redeemDays * 86400 }
    public var healthLow: Double { critical + 0.05 }
    public var healthCalm: Double { critical + 0.15 }

    public func value(_ l: LiveLevel) -> Int {
        switch l {
        case .healthWarn: healthWarn
        case .healthCritical: healthCritical
        case .rateMove: rateMove
        case .distFirst: distFirst
        case .distSecond: distSecond
        case .leadHours: leadHours
        case .redeemDays: redeemDays
        }
    }

    mutating func set(_ l: LiveLevel, _ v: Int) {
        switch l {
        case .healthWarn: healthWarn = v
        case .healthCritical: healthCritical = v
        case .rateMove: rateMove = v
        case .distFirst: distFirst = v
        case .distSecond: distSecond = v
        case .leadHours: leadHours = v
        case .redeemDays: redeemDays = v
        }
    }

    public func range(_ l: LiveLevel) -> ClosedRange<Int> {
        let b = l.bounds, s = l.step
        switch l {
        case .healthWarn: return max(b.lowerBound + s, healthCritical + s)...b.upperBound
        case .healthCritical: return b.lowerBound...min(b.upperBound - s, healthWarn - s)
        case .distFirst: return max(b.lowerBound + s, distSecond + s)...b.upperBound
        case .distSecond: return b.lowerBound...min(b.upperBound - s, distFirst - s)
        default: return b
        }
    }

    public func canStep(_ l: LiveLevel, _ dir: Int) -> Bool {
        let v = value(l) + (dir < 0 ? -l.step : l.step)
        return range(l).contains(v)
    }

    public mutating func step(_ l: LiveLevel, _ dir: Int) {
        guard dir != 0, canStep(l, dir) else { return }
        set(l, value(l) + (dir < 0 ? -l.step : l.step))
    }

    static func snap(_ v: Int, _ l: LiveLevel) -> Int {
        let b = l.bounds, s = l.step, c = min(b.upperBound, max(b.lowerBound, v))
        return min(b.upperBound, b.lowerBound + Int((Double(c - b.lowerBound) / Double(s)).rounded()) * s)
    }

    public func validated() -> LiveLevels {
        var o = self
        for l in LiveLevel.allCases { o.set(l, Self.snap(o.value(l), l)) }
        if o.healthWarn < LiveLevel.healthWarn.bounds.lowerBound + 5 { o.healthWarn = LiveLevel.healthWarn.bounds.lowerBound + 5 }
        if o.healthCritical >= o.healthWarn { o.healthCritical = o.healthWarn - 5 }
        if o.distFirst < LiveLevel.distFirst.bounds.lowerBound + 5 { o.distFirst = LiveLevel.distFirst.bounds.lowerBound + 5 }
        if o.distSecond >= o.distFirst { o.distSecond = o.distFirst - 5 }
        return o
    }

    public func label(_ l: LiveLevel) -> String {
        let v = value(l)
        switch l {
        case .healthWarn, .healthCritical: return Format.group(Double(v) / 100, digits: 2)
        case .rateMove: return Format.quantity(Double(v) / 10, digits: 1) + (v == 10 ? " point" : " points")
        case .distFirst, .distSecond: return Format.quantity(Double(v) / 10, digits: 1) + "%"
        case .leadHours: return "\(v) h"
        case .redeemDays: return v == 1 ? "1 day" : "\(v) days"
        }
    }
}

public struct LiveLevelsStore: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }
    var defaults: UserDefaults? { suite.isEmpty ? nil : UserDefaults(suiteName: suite) }

    public static func key(_ s: Scope) -> String { s.key("live-levels") }

    public func load(_ s: Scope) -> LiveLevels {
        guard let d = defaults?.data(forKey: Self.key(s)), let v = try? JSONDecoder().decode(LiveLevels.self, from: d) else { return LiveLevels() }
        return v
    }

    public func save(_ v: LiveLevels, _ s: Scope) {
        guard let d = try? JSONEncoder().encode(v.validated()) else { return }
        defaults?.set(d, forKey: Self.key(s))
    }
}
