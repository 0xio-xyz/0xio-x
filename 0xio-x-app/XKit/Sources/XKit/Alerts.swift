import Foundation

public enum AlertCategory: String, CaseIterable, Codable, Sendable {
    case risk, orders, funding, money, price, market

    public static let listed: [AlertCategory] = [.risk, .orders, .funding, .money, .price]

    public var label: String {
        switch self {
        case .risk: "Liquidation and health"
        case .orders: "Orders"
        case .funding: "Funding"
        case .money: "Money in"
        case .price: "Price alerts"
        case .market: "Market alerts"
        }
    }
}

public struct AlertSettings: Codable, Equatable, Sendable {
    public var off: Set<AlertCategory> = []
    public var showAmounts = false
    public var quietStart = 22
    public var quietEnd = 7
    public var asked = false

    public init() {}

    public func isOn(_ c: AlertCategory) -> Bool { !off.contains(c) }

    public mutating func toggle(_ c: AlertCategory) {
        if off.contains(c) { off.remove(c) } else { off.insert(c) }
    }

    public func isQuiet(hour h: Int) -> Bool {
        guard quietStart != quietEnd else { return false }
        return quietStart > quietEnd ? (h >= quietStart || h < quietEnd) : (h >= quietStart && h < quietEnd)
    }

    public mutating func pick(hour h: Int, end: Bool) {
        if end { quietEnd = h } else { quietStart = h }
    }

    public var quietLabel: String { String(format: "%02d:00 to %02d:00", quietStart, quietEnd) }
}

public enum AlertDelivery: Equatable, Sendable { case none, quiet, now }

public enum AlertEvent: Equatable, Sendable, Codable {
    case liquidationNear(symbol: String, side: Side, leverage: Double, distance: Double, liquidation: Double)
    case healthDropping(health: Double)
    case filled(symbol: String, side: Side, size: Double, price: Double)
    case notFilled(symbol: String, limit: Double)
    case funding(symbol: String, leverage: Double, amount: Double)
    case arrived(symbol: String, amount: Double, isPrivate: Bool)
    case price(symbol: String, price: Double, change: Double, threshold: Double)
    case flowSpike(symbol: String, m15: Double, h1: Double)
    case crowdingFlip(symbol: String, label: String, score: Int)
    case moodExtreme(value: Int)

    public var category: AlertCategory {
        switch self {
        case .liquidationNear, .healthDropping: .risk
        case .filled, .notFilled: .orders
        case .funding: .funding
        case .arrived: .money
        case .price: .price
        case .flowSpike, .crowdingFlip, .moodExtreme: .market
        }
    }

    public var key: String {
        switch self {
        case .liquidationNear(let s, _, _, _, _): "liq-" + s
        case .healthDropping: "health"
        case .filled(let s, _, _, _): "fill-" + s
        case .notFilled(let s, _): "fail-" + s
        case .funding(let s, _, _): "fund-" + s
        case .arrived(let s, _, let p): (p ? "priv-" : "cash-") + s
        case .price(let s, _, _, _): "price-" + s
        case .flowSpike(let s, _, _): "flow-" + s
        case .crowdingFlip(let s, _, _): "crowd-" + s
        case .moodExtreme(let v): v <= 25 ? "mood-fear" : "mood-greed"
        }
    }

    public var title: String {
        switch self {
        case let .liquidationNear(s, side, lev, _, _): LiveRisk.title(symbol: s, side: side, leverage: lev)
        case let .healthDropping(h): "Borrow health " + String(format: "%.2f", h)
        case let .filled(s, side, _, _): (side == .long ? "Long " : "Short ") + s + " filled"
        case let .notFilled(s, _): s + " limit not filled"
        case .funding(_, _, let a): a < 0 ? "Funding paid" : "Funding received"
        case let .arrived(_, _, p): p ? "Private receive" : "Cash added"
        case let .price(s, _, c, t): s + (c < 0 ? " under " : " over ") + Format.usd(t, digits: 0)
        case let .flowSpike(s, m, _): s + (m < 0 ? " net sell spike" : " net buy spike")
        case let .crowdingFlip(s, _, _): s + " turned leverage-led"
        case let .moodExtreme(v): "Mood entered " + MoodMath.word(v).lowercased()
        }
    }

    public func body(amounts: Bool) -> String {
        switch self {
        case let .liquidationNear(_, _, _, d, l):
            let pct = LiveRisk.percent(d) + " from liquidation"
            return amounts ? pct + " at " + Format.usd(l) : pct
        case .healthDropping:
            return "Liquidation at 1.00"
        case let .filled(s, side, size, px):
            return amounts ? Format.quantity(size, digits: 4) + " " + s + " at " + Format.usd(px) : (side == .long ? "Long " : "Short ") + s
        case let .notFilled(_, l):
            return amounts ? "Expired at " + Format.usd(l) : "Expired"
        case let .funding(s, lev, a):
            let name = s + "-PERP " + Format.leverageShort(lev)
            return amounts ? Format.usd(abs(a)) + " on " + name : name
        case let .arrived(s, a, p):
            if p { return "" }
            return amounts ? Format.usd(a) + " " + s : s
        case let .price(s, px, c, _):
            let ch = (c < 0 ? "" : "+") + String(format: "%.2f%%", c * 100)
            return amounts ? Format.usd(px) + " " + ch : s + " " + ch
        case let .flowSpike(_, m, h):
            return FlowMath.short(m) + " in 15 min (" + FlowMath.short(h) + " in the hour)"
        case let .crowdingFlip(_, l, sc):
            return l + " at \(sc)"
        case let .moodExtreme(v):
            return "Crypto mood \(v)"
        }
    }

    public var islandValue: String {
        switch self {
        case let .liquidationNear(_, _, _, d, _): return LiveRisk.percent(d)
        case let .flowSpike(_, m, _): return FlowMath.short(m)
        case let .crowdingFlip(_, _, sc): return String(sc)
        case let .moodExtreme(v): return String(v)
        default: return ""
        }
    }

    public static func delivery(_ e: AlertEvent, settings: AlertSettings, hour: Int) -> AlertDelivery {
        guard settings.isOn(e.category) else { return .none }
        return settings.isQuiet(hour: hour) ? .quiet : .now
    }
}

public struct LiveRisk: Codable, Hashable, Sendable {
    public var title: String
    public var mark: Double
    public var liquidation: Double
    public var entry: Double
    public var distance: Double
    public var odds: Double?
    public var level: String?
    public var away: Double?
    public var fundingDay: Double?
    public var asOf: Int?

    public init(title: String, mark: Double, liquidation: Double, entry: Double, distance: Double, odds: Double? = nil, level: String? = nil, away: Double? = nil, fundingDay: Double? = nil, asOf: Int? = nil) {
        self.title = title; self.mark = mark; self.liquidation = liquidation; self.entry = entry; self.distance = distance
        self.odds = odds; self.level = level; self.away = away; self.fundingDay = fundingDay; self.asOf = asOf
    }

    public func with(sigma: Double?, funding8hPct: Double?, side: Side, notional: Double, thresholds: OddsThresholds, asOf t: Int) -> LiveRisk {
        guard let sigma, let o = OddsMath.odds(price: mark, liq: liquidation, side: side, sigma: sigma, funding8hPct: funding8hPct ?? 0, thresholds: thresholds) else { return self }
        var r = self
        r.odds = o.odds; r.level = o.level.rawValue; r.away = o.away; r.asOf = t
        r.fundingDay = funding8hPct.map { OddsMath.fundingPerDayUSD(notional: notional, funding8hPct: $0, side: side) }
        return r
    }

    public static let cells = 30
    public static let span = 0.12

    public static func title(symbol: String, side: Side, leverage: Double) -> String {
        symbol + "-PERP " + Format.leverageShort((leverage * 10).rounded() / 10) + (side == .long ? " long" : " short")
    }

    public static func percent(_ d: Double) -> String { String(format: "%.1f%%", max(0, d) * 100) }

    public static func marker(distance d: Double, cells n: Int = cells) -> Int {
        Int((min(1, max(0, d) / span) * Double(n)).rounded())
    }

    public static func of(_ p: Position, mark: Double, maintenance: Double) -> LiveRisk? {
        guard let l = PerpMath.liquidation(side: p.side, size: p.size, entry: p.entry, margin: p.margin + p.funding, maintenance: maintenance) else { return nil }
        return LiveRisk(title: title(symbol: p.symbol, side: p.side, leverage: p.leverage), mark: mark, liquidation: l, entry: p.entry,
                        distance: PerpMath.distance(side: p.side, mark: mark, liquidation: l))
    }

    public static func nearest(_ p: Portfolio, prices: Prices, catalog c: Catalog) -> (Position, LiveRisk)? {
        p.positions.compactMap { x in of(x, mark: prices[x.symbol], maintenance: c.asset(x.symbol)?.maintenance ?? 0.05).map { (x, $0) } }
            .min { $0.1.distance < $1.1.distance }
    }

    public func changed(from o: LiveRisk) -> Bool {
        title != o.title || level != o.level || abs(distance - o.distance) >= 0.0005 || abs(mark - o.mark) / max(o.mark, 1e-9) >= 0.0005
            || abs((odds ?? 0) - (o.odds ?? 0)) >= 0.001
    }
}
