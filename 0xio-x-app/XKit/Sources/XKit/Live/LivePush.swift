import Foundation

public struct LendHolding: Sendable, Hashable {
    public let symbol: String
    public let amount: Double
    public let borrowed: Bool
    public let stable: Bool
    public let weight: Double
    public init(symbol: String, amount: Double, borrowed: Bool, stable: Bool, weight: Double) {
        self.symbol = symbol; self.amount = amount; self.borrowed = borrowed; self.stable = stable; self.weight = weight
    }

    public static func of(_ p: KaminoPosition, _ reserves: [PublicKey: KaminoReserve], stable: (String) -> Bool) -> [LendHolding] {
        p.deposits.compactMap { h in reserves[h.reserve].map { LendHolding(symbol: $0.name, amount: h.amount, borrowed: false, stable: stable($0.name), weight: Double($0.liquidationThreshold) / 100) } }
            + p.borrows.compactMap { h in reserves[h.reserve].map { LendHolding(symbol: $0.name, amount: h.amount, borrowed: true, stable: stable($0.name), weight: $0.borrowFactor) } }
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
    public init(market: String, name: String, endTS: Int64, yes: Double, no: Double) { self.market = market; self.name = name; self.endTS = endTS; self.yes = yes; self.no = no }
}

public struct KeeperWatch: Sendable, Hashable {
    public let request: String
    public let position: String
    public let sizeBefore: Double
    public let symbol: String
    public let name: String
    public let maxPrice: Double?
    public let collateral: Double
    public init(request: String, position: String, sizeBefore: Double, symbol: String, name: String, maxPrice: Double?, collateral: Double) {
        self.request = request; self.position = position; self.sizeBefore = sizeBefore; self.symbol = symbol; self.name = name; self.maxPrice = maxPrice; self.collateral = collateral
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
                                "holdings": holdings.prefix(16).map { ["symbol": $0.symbol, "amount": $0.amount, "borrowed": $0.borrowed, "stable": $0.stable, "weight": $0.weight] as [String: Any] }]
        if netAPY.isFinite { o["net_apy"] = netAPY }
        if let a = activityToken { o["activity_token"] = hex(a) }
        return encode(o)
    }

    static func predict(scope: Scope, held: [PredictHeld], _ t: PushTarget) -> Data {
        encode(["kind": "predict", "device": t.device, "bundle": t.bundle, "env": t.env, "network": scope.network, "address": scope.address,
                "held": held.prefix(24).map { ["market": $0.market, "name": String($0.name.prefix(64)), "end_ts": $0.endTS, "yes": $0.yes, "no": $0.no] as [String: Any] }])
    }

    static func unregisterLive(kind: String, scope: Scope, device: String) -> Data {
        encode(["kind": kind, "device": device, "network": scope.network, "address": scope.address])
    }

    static func unregisterKeeper(scope: Scope, request: String, device: String) -> Data {
        encode(["kind": "keeper", "device": device, "network": scope.network, "address": scope.address, "request": request])
    }

    static func keeper(scope: Scope, watch w: KeeperWatch, activityToken: Data?, _ t: PushTarget) -> Data {
        var o: [String: Any] = ["kind": "keeper", "device": t.device, "bundle": t.bundle, "env": t.env, "network": scope.network, "address": scope.address,
                                "request": w.request, "position": w.position, "size_before": w.sizeBefore, "symbol": w.symbol, "name": w.name, "collateral": w.collateral]
        if let m = w.maxPrice { o["max_price"] = m }
        if let a = activityToken { o["activity_token"] = hex(a) }
        return encode(o)
    }
}
