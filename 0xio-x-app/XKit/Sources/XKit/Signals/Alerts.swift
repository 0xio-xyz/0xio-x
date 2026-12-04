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
    public var quietOn = true
    public var quietFrom = 22 * 60
    public var quietTo = 7 * 60
    public var asked = false
    public var prices: [PriceLevel] = []

    public init() {}

    enum Legacy: String, CodingKey { case quietStart, quietEnd }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), l = try d.container(keyedBy: Legacy.self)
        let z = AlertSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? def }
        func h(_ k: Legacy, _ def: Int) -> Int { ((try? l.decodeIfPresent(Int.self, forKey: k)) ?? nil).map { min(23, max(0, $0)) * 60 } ?? def }
        off = v(.off, z.off); showAmounts = v(.showAmounts, z.showAmounts); asked = v(.asked, z.asked)
        prices = v(.prices, z.prices).filter(\.valid)
        quietFrom = QuietMath.wrap(v(.quietFrom, h(.quietStart, z.quietFrom))); quietTo = QuietMath.wrap(v(.quietTo, h(.quietEnd, z.quietTo)))
        quietOn = v(.quietOn, z.quietOn) && quietFrom != quietTo
    }

    public func isOn(_ c: AlertCategory) -> Bool { !off.contains(c) }

    public mutating func toggle(_ c: AlertCategory) {
        if off.contains(c) { off.remove(c) } else { off.insert(c) }
    }

    public func isQuiet(minute m: Int) -> Bool { quietOn && QuietMath.contains(m, from: quietFrom, to: quietTo) }

    public func quietLabel(twelveHour: Bool) -> String { QuietMath.time(quietFrom, twelveHour: twelveHour) + " to " + QuietMath.time(quietTo, twelveHour: twelveHour) }

    public var quietLength: String { QuietMath.duration(QuietMath.length(from: quietFrom, to: quietTo)) }
}

public enum QuietMath {
    public static let day = 1440
    public static let step = 15

    public static func wrap(_ m: Int) -> Int { (m % day + day) % day }

    public static func snap(_ minute: Double) -> Int { wrap(Int((min(Double(day), max(0, minute)) / Double(step)).rounded()) * step) }

    public static func minute(at x: Double, width: Double, inset: Double) -> Double {
        let w = width - 2 * inset
        return w > 0 ? min(1, max(0, (x - inset) / w)) * Double(day) : 0
    }

    public static func position(_ m: Int, width: Double, inset: Double) -> Double { inset + Double(m) / Double(day) * (width - 2 * inset) }

    public static func drag(_ x: Double, width: Double, inset: Double, other: Int) -> Int? {
        let v = snap(minute(at: x, width: width, inset: inset))
        return v == other ? nil : v
    }

    public static func length(from a: Int, to b: Int) -> Int { wrap(b - a) }

    public static func parts(from a: Int, to b: Int) -> [Range<Int>] {
        guard a != b else { return [] }
        return a < b ? [a..<b] : [a..<day, 0..<b].filter { !$0.isEmpty }
    }

    public static func contains(_ m: Int, from a: Int, to b: Int) -> Bool { parts(from: a, to: b).contains { $0.contains(wrap(m)) } }

    public static func time(_ m: Int, twelveHour: Bool) -> String {
        let x = wrap(m), h = x / 60, mm = x % 60
        guard twelveHour else { return String(format: "%02d:%02d", h, mm) }
        return String(format: "%d:%02d ", (h + 11) % 12 + 1, mm) + (h < 12 ? "AM" : "PM")
    }

    public static func tick(_ hour: Int, twelveHour: Bool) -> String {
        let h = hour % 24
        guard twelveHour else { return String(format: "%02d", h) }
        return String((h + 11) % 12 + 1) + (h < 12 ? "a" : "p")
    }

    public static func duration(_ m: Int) -> String {
        let h = m / 60, r = m % 60
        if h == 0 { return "\(r) min" }
        return "\(h) h" + (r > 0 ? " \(r) min" : "")
    }
}

public enum KeeperFail: String, Codable, Sendable { case slippage, margin, oracle, keeper }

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
    case lendWarn(health: Double, warn: Double, mover: String?, move: Double?)
    case lendCritical(health: Double, symbol: String?, liquidation: Double?)
    case lendRate(symbol: String, apy: Double, was: Double, best: String?, bestAPY: Double?)
    case keeperFilled(symbol: String, name: String, price: Double, liquidation: Double?, close: Bool = false)
    case keeperFailed(symbol: String, reason: KeeperFail, maxPrice: Double?, back: Double?, token: String)
    case trigger(symbol: String, profit: Bool, price: Double, name: String, pnl: Double)
    case predictWon(market: String, name: String, winner: Outcome, claim: Double)
    case predictLost(market: String, name: String, winner: Outcome, side: Outcome, shares: Double)
    case predictSettled(market: String, name: String, winner: Outcome)
    case predictStuck(market: String, name: String, days: Int, amount: Double)

    public var category: AlertCategory {
        switch self {
        case .liquidationNear, .healthDropping, .lendWarn, .lendCritical: .risk
        case .filled, .notFilled, .keeperFilled, .keeperFailed, .trigger: .orders
        case .funding: .funding
        case .arrived: .money
        case .price: .price
        case .flowSpike, .crowdingFlip, .moodExtreme, .lendRate, .predictWon, .predictLost, .predictSettled, .predictStuck: .market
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
        case .lendWarn: "lend-warn"
        case .lendCritical: "lend-critical"
        case .lendRate(let s, _, _, _, _): "rate-" + s
        case .keeperFilled(let s, _, _, _, _): "keeper-" + s
        case .keeperFailed(let s, _, _, _, _): "keeper-fail-" + s
        case .trigger(let s, let p, _, _, _): (p ? "tp-" : "sl-") + s
        case .predictWon(let m, _, _, _), .predictLost(let m, _, _, _, _), .predictSettled(let m, _, _): "predict-" + m
        case .predictStuck(let m, _, _, _): "stuck-" + m
        }
    }

    public var title: String {
        switch self {
        case let .liquidationNear(_, _, _, d, _): LiveRisk.percent(d) + " from liquidation"
        case let .healthDropping(h): "Borrow health " + String(format: "%.2f", h)
        case let .filled(s, side, _, _): (side == .long ? "Long " : "Short ") + s + " filled"
        case let .notFilled(s, _): s + " limit not filled"
        case .funding(_, _, let a): a < 0 ? "Now paying funding" : "Now earning funding"
        case let .arrived(_, _, p): p ? "Private receive" : "Money in"
        case let .price(s, px, _, t): s + (px < t ? " under " : " over ") + Format.price(t)
        case let .flowSpike(s, m, _): s + (m < 0 ? " net sell spike" : " net buy spike")
        case let .crowdingFlip(s, _, _): s + " turned leverage-led"
        case let .moodExtreme(v): "Mood entered " + MoodMath.word(v).lowercased()
        case let .lendWarn(h, _, _, _): "Lend health " + Format.group(h, digits: 2)
        case .lendCritical: "Repay to stay safe"
        case let .lendRate(s, a, _, _, _): s + " now earns " + Format.apy(a)
        case let .keeperFilled(_, n, _, _, c): (c ? "Closed " : "Opened ") + n
        case .keeperFailed: "Order not filled"
        case let .trigger(_, p, px, _, _): (p ? "Take profit at " : "Stop loss at ") + Format.price(px)
        case let .predictWon(_, n, w, _): w.label + " won: " + PredictName.short(n)
        case let .predictLost(_, n, w, _, _): w.label + " won: " + PredictName.short(n)
        case .predictSettled: "Settled by the creator"
        case let .predictStuck(_, _, d, _): d == 1 ? "1 day without a result" : "\(d) days without a result"
        }
    }

    static func whole(_ v: Double) -> String { Format.usd(v, digits: abs(v - v.rounded()) < 0.005 ? 0 : 2) }

    public func body(amounts: Bool) -> String {
        switch self {
        case let .liquidationNear(s, side, lev, _, l):
            return s + " " + Format.leverageShort((lev * 10).rounded() / 10) + " " + side.rawValue + " liquidates at " + Format.price(l) + ". Add margin or close."
        case .healthDropping:
            return "Liquidation at 1.00"
        case let .filled(s, side, size, px):
            return amounts ? Format.quantity(size, digits: 4) + " " + s + " at " + Format.usd(px) : (side == .long ? "Long " : "Short ") + s
        case let .notFilled(_, l):
            return amounts ? "Expired at " + Format.usd(l) : "Expired"
        case let .funding(s, lev, a):
            let name = s + "-PERP " + Format.leverageShort(lev)
            return amounts ? Format.usd(abs(a)) + " per 8h on " + name : name
        case let .arrived(s, a, p):
            if p { return "" }
            guard amounts else { return s }
            return s == "USDC" || s == "USDT" || s == "CASH" ? Format.usd(a) + " " + s : Format.quantity(a, digits: 4) + " " + s
        case let .price(s, px, c, _):
            let ch = Format.percent(c)
            return amounts ? Format.usd(px) + " " + ch : s + " " + ch
        case let .flowSpike(_, m, h):
            return FlowMath.short(m) + " in 15 min (" + FlowMath.short(h) + " in the hour)"
        case let .crowdingFlip(_, l, sc):
            return l + " at \(sc)"
        case let .moodExtreme(v):
            return "Crypto mood \(v)"
        case let .lendWarn(_, w, m, mv):
            let pct = mv.map { Format.group(abs($0) * 100, digits: 0) } ?? "0"
            let cause = m.flatMap { s in mv.flatMap { $0 == 0 || pct == "0" ? nil : s + ($0 > 0 ? " rose " : " fell ") + pct + "% today. " } } ?? ""
            return cause + "Repay a little to stay above " + Format.group(w, digits: 2) + "."
        case let .lendCritical(h, s, l):
            return "Health " + Format.group(h, digits: 2) + "." + (s.flatMap { s in l.map { " Liquidation at " + s + " " + Format.price($0) + "." } } ?? "")
        case let .lendRate(_, a, was, b, ba):
            let best = b.flatMap { b in ba.flatMap { $0 > a ? " " + b + " earns " + Format.apy($0) + " today." : nil } } ?? ""
            return (a < was ? "Down" : "Up") + " from " + Format.apy(was) + "." + best
        case let .keeperFilled(_, _, px, l, _):
            return "Filled at " + Format.price(px) + "." + (l.map { " Liquidation " + Format.price($0) + "." } ?? "")
        case let .keeperFailed(_, r, mx, back, tok):
            switch r {
            case .slippage:
                let money = back.map { Self.whole($0) + " " } ?? ""
                return (mx.map { "Price moved past your max " + Format.price($0) + ". " } ?? "Price moved past your max. ") + "Your " + money + tok + " is back."
            case .margin: return "Not enough margin. Nothing was spent."
            case .oracle: return "Price feed was stale. Nothing was spent."
            case .keeper: return "The keeper did not fill it. Your collateral is back."
            }
        case let .trigger(_, _, _, n, p):
            return "Closed " + n + " for " + Format.signedUSD(p) + "."
        case let .predictWon(_, _, _, c):
            return "Claim " + Format.usd(c) + " in Predict."
        case let .predictLost(_, _, _, side, n):
            return "Your " + Format.quantity(n, digits: 2) + " " + side.label + " shares paid $0."
        case let .predictSettled(_, n, w):
            return n.trimmingCharacters(in: .whitespaces) + " " + w.label + " won."
        case let .predictStuck(_, n, _, a):
            return "Redeem your pair in " + PredictName.short(n) + " for " + Format.usd(a) + "."
        }
    }

    public var islandValue: String {
        switch self {
        case let .liquidationNear(_, _, _, d, _): return LiveRisk.percent(d)
        case let .flowSpike(_, m, _): return FlowMath.short(m)
        case let .crowdingFlip(_, _, sc): return String(sc)
        case let .moodExtreme(v): return String(v)
        case let .lendWarn(h, _, _, _), let .lendCritical(h, _, _): return Format.group(h, digits: 2)
        case let .lendRate(_, a, _, _, _): return Format.apy(a)
        case let .trigger(_, _, _, _, p): return Format.signedUSD(p)
        case let .predictWon(_, _, _, c): return Format.usd(c)
        default: return ""
        }
    }

    public static func delivery(_ e: AlertEvent, settings: AlertSettings, minute: Int) -> AlertDelivery {
        guard settings.isOn(e.category) else { return .none }
        return settings.isQuiet(minute: minute) ? .quiet : .now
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
    public var pnl: Double?
    public var roe: Double?
    public var tp: Double?
    public var sl: Double?
    public var warn: Double?
    public var amounts: Bool?

    public init(title: String, mark: Double, liquidation: Double, entry: Double, distance: Double, odds: Double? = nil, level: String? = nil, away: Double? = nil, fundingDay: Double? = nil, asOf: Int? = nil,
                pnl: Double? = nil, roe: Double? = nil, tp: Double? = nil, sl: Double? = nil, warn: Double? = nil, amounts: Bool? = nil) {
        self.title = title; self.mark = mark; self.liquidation = liquidation; self.entry = entry; self.distance = distance
        self.odds = odds; self.level = level; self.away = away; self.fundingDay = fundingDay; self.asOf = asOf
        self.pnl = pnl; self.roe = roe; self.tp = tp; self.sl = sl; self.warn = warn; self.amounts = amounts
    }

    public var risky: Bool { distance < (warn ?? 0.05) }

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

    public static func nearest(_ p: Portfolio, prices: Prices, catalog c: Catalog, live: [String: PositionQuote] = [:]) -> (Position, LiveRisk)? {
        p.positions.compactMap { x in
            if let q = live[x.id] {
                return q.liquidation.map { (x, LiveRisk(title: title(symbol: x.symbol, side: x.side, leverage: x.leverage), mark: q.mark, liquidation: $0, entry: x.entry,
                                                        distance: PerpMath.distance(side: x.side, mark: q.mark, liquidation: $0))) }
            }
            return c.asset(x.symbol)?.maintenance.flatMap { of(x, mark: prices[x.symbol], maintenance: $0) }.map { (x, $0) }
        }
        .min { $0.1.distance < $1.1.distance }
    }

    public func changed(from o: LiveRisk) -> Bool {
        title != o.title || level != o.level || abs(distance - o.distance) >= 0.0005 || abs(mark - o.mark) / max(o.mark, 1e-9) >= 0.0005
            || abs((odds ?? 0) - (o.odds ?? 0)) >= 0.001 || abs((pnl ?? 0) - (o.pnl ?? 0)) >= 0.01 || tp != o.tp || sl != o.sl || warn != o.warn || amounts != o.amounts
    }
}

public struct PriceLevel: Codable, Equatable, Sendable, Identifiable {
    public static let most = 12
    public let symbol: String
    public var above: Double?
    public var below: Double?
    public var id: String { symbol }

    public init(symbol: String, above: Double? = nil, below: Double? = nil) { self.symbol = symbol; self.above = above; self.below = below }

    public var valid: Bool {
        !symbol.isEmpty && [above, below].allSatisfy { $0.map { $0.isFinite && $0 > 0 } ?? true } && (above == nil || below == nil || below! < above!)
    }
}

public struct PriceWatch: Sendable, Equatable {
    var armed: [String: Bool] = [:]
    public init() {}

    public static let rearm = 0.005

    public mutating func check(_ l: PriceLevel, price p: Double) -> Double? {
        guard p > 0, p.isFinite else { return nil }
        var hit: Double?
        if let a = l.above {
            let k = l.symbol + ">"
            if let armed = armed[k] {
                if armed, p >= a { hit = a; self.armed[k] = false } else if !armed, p < a * (1 - Self.rearm) { self.armed[k] = true }
            } else { self.armed[k] = p < a }
        }
        if let b = l.below {
            let k = l.symbol + "<"
            if let armed = armed[k] {
                if armed, p <= b { hit = hit ?? b; self.armed[k] = false } else if !armed, p > b * (1 + Self.rearm) { self.armed[k] = true }
            } else { self.armed[k] = p > b }
        }
        return hit
    }
}

public enum FundingWatch {
    public static func cost8h(side: Side, notional: Double, funding8hPct: Double) -> Double {
        notional * funding8hPct / 100 * (side == .long ? 1 : -1)
    }

    public static func flipped(was: Bool?, paying: Bool) -> Bool { was == false && paying }
}

public enum Incoming {
    public struct Transfer: Sendable, Equatable { public let symbol: String; public let amount: Double }

    public static let dust: [String: Double] = ["SOL": 0.001, "USDC": 0.01, "CASH": 0.01]

    public static func parse(_ tx: [String: Any], owner: String, mints: [String: String]) -> [Transfer] {
        guard let t = tx["transaction"] as? [String: Any], let msg = t["message"] as? [String: Any], let meta = tx["meta"] as? [String: Any],
              meta["err"] is NSNull || meta["err"] == nil, var keys = msg["accountKeys"] as? [String] else { return [] }
        let signers = ((msg["header"] as? [String: Any])?["numRequiredSignatures"] as? Int) ?? 1
        guard !keys.prefix(signers).contains(owner) else { return [] }
        if let l = meta["loadedAddresses"] as? [String: Any] { keys += (l["writable"] as? [String] ?? []) + (l["readonly"] as? [String] ?? []) }
        var out: [Transfer] = []
        if let i = keys.firstIndex(of: owner), let pre = meta["preBalances"] as? [NSNumber], let post = meta["postBalances"] as? [NSNumber], i < pre.count, i < post.count {
            let d = (post[i].doubleValue - pre[i].doubleValue) / 1e9
            if d >= dust["SOL"] ?? 0 { out.append(Transfer(symbol: "SOL", amount: d)) }
        }
        func sum(_ k: String, _ mint: String) -> Double {
            (meta[k] as? [[String: Any]] ?? []).filter { $0["owner"] as? String == owner && $0["mint"] as? String == mint }.reduce(0.0) { acc, b in
                let ui = b["uiTokenAmount"] as? [String: Any]
                let raw = Double(ui?["amount"] as? String ?? "") ?? 0, dec = ui?["decimals"] as? Int ?? 0
                return acc + raw / pow(10, Double(dec))
            }
        }
        for (mint, symbol) in mints.sorted(by: { $0.value < $1.value }) {
            let d = sum("postTokenBalances", mint) - sum("preTokenBalances", mint)
            if d >= dust[symbol] ?? 0.000001 { out.append(Transfer(symbol: symbol, amount: d)) }
        }
        return out
    }
}

public extension SolanaRPC {
    func signatures(_ address: String, until: String?, limit: Int = 20) async throws -> [String] {
        var o: [String: Any] = ["limit": min(limit, 50), "commitment": "confirmed"]
        if let until { o["until"] = until }
        let r = try await call("getSignaturesForAddress", [address, o]) as? [[String: Any]] ?? []
        return r.compactMap { $0["signature"] as? String }
    }

    func incoming(_ signature: String, owner: String, mints: [String: String]) async throws -> [Incoming.Transfer] {
        guard let tx = try await call("getTransaction", [signature, ["encoding": "json", "commitment": "confirmed", "maxSupportedTransactionVersion": 0]]) as? [String: Any] else { return [] }
        return Incoming.parse(tx, owner: owner, mints: mints)
    }
}
