import Foundation

public struct LendHolding: Sendable, Hashable {
    public let symbol: String
    public let amount: Double
    public let borrowed: Bool
    public let stable: Bool
    public let weight: Double
    public let reserve: String?
    public init(symbol: String, amount: Double, borrowed: Bool, stable: Bool, weight: Double, reserve: String? = nil) {
        self.symbol = symbol; self.amount = amount; self.borrowed = borrowed; self.stable = stable; self.weight = weight; self.reserve = reserve
    }

    public static func of(_ p: KaminoPosition, _ reserves: [PublicKey: KaminoReserve], stable: (String) -> Bool) -> [LendHolding] {
        p.deposits.compactMap { h in reserves[h.reserve].map { LendHolding(symbol: $0.name, amount: h.amount, borrowed: false, stable: stable($0.name), weight: Double($0.liquidationThreshold) / 100, reserve: h.reserve.base58) } }
            + p.borrows.compactMap { h in reserves[h.reserve].map { LendHolding(symbol: $0.name, amount: h.amount, borrowed: true, stable: stable($0.name), weight: $0.borrowFactor, reserve: h.reserve.base58) } }
    }

    public static func health(_ hs: [LendHolding], prices: [String: Double]) -> Double? {
        var unhealthy = 0.0, debt = 0.0
        for h in hs {
            guard let p = h.stable ? 1 : prices[h.symbol], p > 0 else { return nil }
            if h.borrowed { debt += h.amount * p * h.weight } else { unhealthy += h.amount * p * h.weight }
        }
        return debt > 1e-12 ? unhealthy / debt : nil
    }
}

public struct PredictHeld: Sendable, Hashable {
    public let market: String
    public let name: String
    public let endTS: Int64
    public let yes: Double
    public let no: Double
    public let world: Bool
    public let chance: Double?
    public init(market: String, name: String, endTS: Int64, yes: Double, no: Double, world: Bool = false, chance: Double? = nil) {
        self.market = market; self.name = name; self.endTS = endTS; self.yes = yes; self.no = no; self.world = world; self.chance = chance
    }
}

public struct TriggerWatch: Sendable, Hashable {
    public let request: String
    public let position: String
    public let symbol: String
    public let name: String
    public let side: Side
    public let takeProfit: Bool
    public let price: Double
    public let entry: Double
    public let sizeBefore: Double
    public init(request: String, position: String, symbol: String, name: String, side: Side, takeProfit: Bool, price: Double, entry: Double, sizeBefore: Double) {
        self.request = request; self.position = position; self.symbol = symbol; self.name = name; self.side = side; self.takeProfit = takeProfit
        self.price = price; self.entry = entry; self.sizeBefore = sizeBefore
    }
}

public struct VelocityWatchMarket: Sendable, Hashable {
    public let index: UInt16
    public let symbol: String
    public let name: String
    public init(index: UInt16, symbol: String, name: String) { self.index = index; self.symbol = symbol; self.name = name }
}

public struct KeeperWatch: Sendable, Hashable {
    public let request: String
    public let position: String
    public let sizeBefore: Double
    public let symbol: String
    public let name: String
    public let maxPrice: Double?
    public let collateral: Double
    public let increase: Bool
    public init(request: String, position: String, sizeBefore: Double, symbol: String, name: String, maxPrice: Double?, collateral: Double, increase: Bool = true) {
        self.request = request; self.position = position; self.sizeBefore = sizeBefore; self.symbol = symbol; self.name = name; self.maxPrice = maxPrice; self.collateral = collateral
        self.increase = increase
    }
}

public extension PushBody {
    static func levels(_ l: LiveLevels) -> [String: Any] {
        let v = l.validated()
        return ["lend": v.lend, "rate": v.rate, "perp": v.perp, "predict": v.predict, "health_warn": v.warn, "health_critical": v.critical,
                "rate_move": v.rateFraction, "dist_first": v.first, "dist_second": v.second, "lead_hours": v.leadHours, "redeem_days": v.redeemDays]
    }

    static func alerts(scope: Scope, alertToken: Data, levels l: LiveLevels, amounts: Bool, quiet: [Int]?, tz: Int = 0, _ t: PushTarget) -> Data {
        var o: [String: Any] = ["kind": "alerts", "device": t.device, "bundle": t.bundle, "env": t.env, "network": scope.network, "address": scope.address,
                                "alert_token": hex(alertToken), "levels": levels(l), "amounts": amounts, "tz": max(-840, min(840, tz))]
        if let quiet, quiet.count == 2 { o["quiet"] = quiet }
        return encode(o)
    }

    static func lend(scope: Scope, holdings: [LendHolding], netAPY: Double = 0, activityToken: Data? = nil, _ t: PushTarget) -> Data {
        var o: [String: Any] = ["kind": "lend", "device": t.device, "bundle": t.bundle, "env": t.env, "network": scope.network, "address": scope.address,
                                "holdings": holdings.prefix(16).map { h in
                                    var o: [String: Any] = ["symbol": h.symbol, "amount": h.amount, "borrowed": h.borrowed, "stable": h.stable, "weight": h.weight]
                                    if let r = h.reserve { o["reserve"] = r }
                                    return o
                                }]
        if netAPY.isFinite { o["net_apy"] = netAPY }
        if let a = activityToken { o["activity_token"] = hex(a) }
        return encode(o)
    }

    static func predict(scope: Scope, held: [PredictHeld], startToken: Data? = nil, running: [String] = [], _ t: PushTarget) -> Data {
        var o: [String: Any] = ["kind": "predict", "device": t.device, "bundle": t.bundle, "env": t.env, "network": scope.network, "address": scope.address,
                                "running": Array(running.prefix(24)),
                                "held": held.prefix(24).map { h in
                                    var o: [String: Any] = [h.world ? "ticker" : "market": h.market, "name": String(h.name.prefix(64)), "end_ts": h.endTS, "yes": h.yes, "no": h.no]
                                    if let c = h.chance, c.isFinite { o["chance"] = min(1, max(0, c)) }
                                    return o
                                }]
        if let s = startToken { o["start_token"] = hex(s) }
        return encode(o)
    }

    static func trigger(scope: Scope, watch w: TriggerWatch, _ t: PushTarget) -> Data {
        encode(["kind": "trigger", "device": t.device, "bundle": t.bundle, "env": t.env, "network": scope.network, "address": scope.address,
                "request": w.request, "position": w.position, "symbol": w.symbol, "name": w.name, "side": w.side.rawValue, "order": w.takeProfit ? "tp" : "sl",
                "price": w.price, "entry": w.entry, "size_before": w.sizeBefore])
    }

    static func unregisterTrigger(scope: Scope, request: String, device: String) -> Data {
        encode(["kind": "trigger", "device": device, "network": scope.network, "address": scope.address, "request": request])
    }

    static func velocity(scope: Scope, account: String, markets: [VelocityWatchMarket], cancelled: [UInt32], _ t: PushTarget) -> Data {
        encode(["kind": "velocity", "device": t.device, "bundle": t.bundle, "env": t.env, "network": scope.network, "address": scope.address, "account": account,
                "markets": markets.prefix(16).map { ["index": Int($0.index), "symbol": $0.symbol, "name": $0.name] as [String: Any] },
                "cancelled": cancelled.map { Int($0) }])
    }

    static func unregisterLive(kind: String, scope: Scope, device: String) -> Data {
        encode(["kind": kind, "device": device, "network": scope.network, "address": scope.address])
    }

    static func unregisterKeeper(scope: Scope, request: String, device: String) -> Data {
        encode(["kind": "keeper", "device": device, "network": scope.network, "address": scope.address, "request": request])
    }

    static func keeper(scope: Scope, watch w: KeeperWatch, activityToken: Data?, _ t: PushTarget) -> Data {
        var o: [String: Any] = ["kind": "keeper", "device": t.device, "bundle": t.bundle, "env": t.env, "network": scope.network, "address": scope.address,
                                "request": w.request, "position": w.position, "size_before": w.sizeBefore, "symbol": w.symbol, "name": w.name, "collateral": w.collateral,
                                "change": w.increase ? "increase" : "decrease"]
        if let m = w.maxPrice { o["max_price"] = m }
        if let a = activityToken { o["activity_token"] = hex(a) }
        return encode(o)
    }
}
