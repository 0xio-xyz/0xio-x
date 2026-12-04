import Foundation

public struct LendRow: Codable, Sendable, Hashable {
    public let symbol: String
    public let borrowed: Bool
    public let value: Double
    public let apy: Double
    public init(symbol: String, borrowed: Bool, value: Double, apy: Double) { self.symbol = symbol; self.borrowed = borrowed; self.value = value; self.apy = apy }
}

public struct LendLiq: Codable, Sendable, Hashable {
    public let symbol: String
    public let price: Double
    public let now: Double
    public init(symbol: String, price: Double, now: Double) { self.symbol = symbol; self.price = price; self.now = now }
    public var room: Double { now > 0 ? abs(price / now - 1) : 0 }
}

public struct LendSnap: Codable, Sendable, Hashable {
    public let health: Double?
    public let netAPY: Double
    public let perDay: Double
    public let rows: [LendRow]
    public let liq: LendLiq?
    public init(health: Double?, netAPY: Double, perDay: Double, rows: [LendRow], liq: LendLiq?) {
        self.health = health; self.netAPY = netAPY; self.perDay = perDay; self.rows = rows; self.liq = liq
    }
}

public struct PerpRow: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let symbol: String
    public let side: Side
    public let leverage: Double
    public let pnl: Double
    public let roe: Double
    public let mark: Double
    public let entry: Double
    public let liq: Double
    public let distance: Double
    public let tp: Double?
    public let sl: Double?
    public init(id: String, symbol: String, side: Side, leverage: Double, pnl: Double, roe: Double, mark: Double, entry: Double, liq: Double, distance: Double, tp: Double? = nil, sl: Double? = nil) {
        self.id = id; self.symbol = symbol; self.side = side; self.leverage = leverage; self.pnl = pnl; self.roe = roe
        self.mark = mark; self.entry = entry; self.liq = liq; self.distance = distance; self.tp = tp; self.sl = sl
    }
    public var lev: String { Format.leverageShort((leverage * 10).rounded() / 10) }
    public var name: String { symbol + " " + lev + " " + side.rawValue }
}

public enum PredictLivePhase: String, Codable, Sendable { case open, waiting, won, lost }

public struct PredictRow: Codable, Sendable, Hashable, Identifiable {
    public let id: String
    public let name: String
    public let endTS: Int64
    public let chance: Double
    public let side: Outcome
    public let shares: Double
    public let value: Double
    public let phase: PredictLivePhase
    public let claim: Double
    public init(id: String, name: String, endTS: Int64, chance: Double, side: Outcome, shares: Double, value: Double, phase: PredictLivePhase, claim: Double) {
        self.id = id; self.name = name; self.endTS = endTS; self.chance = chance; self.side = side; self.shares = shares; self.value = value; self.phase = phase; self.claim = claim
    }
    public var short: String { PredictName.short(name) }
    public var sideChance: Double { side == .yes ? chance : 1 - chance }
}

public extension PredictName {
    static func short(_ name: String) -> String {
        var s = clean(name)
        while let l = s.last, l == "?" || l == " " { s.removeLast() }
        for p in ["Will ", "will "] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if let r = s.range(of: #" \d{1,2}:\d{2}( UTC)?$"#, options: .regularExpression) { s.removeSubrange(r) }
        return s.isEmpty ? name : s
    }

    static func countdown(_ seconds: Int64) -> String {
        let s = max(0, seconds)
        if s < 3600 { return String(format: "%02d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) }
        return "\(s / 3600)h " + String(format: "%02dm", s / 60 % 60)
    }
}

public struct LiveSnapshot: Codable, Sendable, Hashable {
    public let scope: String
    public let asOf: Int
    public var amounts: Bool
    public var levels: LiveLevels
    public var lend: LendSnap?
    public var perps: [PerpRow]
    public var predict: [PredictRow]
    public init(scope: String, asOf: Int, amounts: Bool, levels: LiveLevels, lend: LendSnap? = nil, perps: [PerpRow] = [], predict: [PredictRow] = []) {
        self.scope = scope; self.asOf = asOf; self.amounts = amounts; self.levels = levels; self.lend = lend; self.perps = perps; self.predict = predict
    }

    public var ending: PredictRow? { predict.filter { $0.phase == .open }.min { $0.endTS < $1.endTS } }
    public var nearest: PerpRow? { perps.min { $0.distance < $1.distance } }
}

public struct LiveSnapshotStore: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }
    var defaults: UserDefaults? { suite.isEmpty ? nil : UserDefaults(suiteName: suite) }

    public static func key(_ s: Scope) -> String { s.key("live-snapshot") }

    public func load(_ s: Scope) -> LiveSnapshot? {
        guard let d = defaults?.data(forKey: Self.key(s)), let v = try? JSONDecoder().decode(LiveSnapshot.self, from: d), v.scope == s.key else { return nil }
        return v
    }

    public func save(_ v: LiveSnapshot, _ s: Scope) {
        guard v.scope == s.key, let d = try? JSONEncoder().encode(v) else { return }
        defaults?.set(d, forKey: Self.key(s))
    }

    public func active() -> LiveSnapshot? { SignalStore(suite: suite).active().flatMap(load) }
}
