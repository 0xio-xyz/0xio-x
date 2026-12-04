import Foundation

public enum TxStep: Int, Codable, Sendable { case failed = -1, signed = 0, sent = 1, confirming = 2, confirmed = 3 }

public struct LendLiveState: Codable, Hashable, Sendable {
    public var job: Bool
    public var verb: String
    public var amount: Double
    public var symbol: String
    public var step: TxStep
    public var rateLabel: String
    public var rate: Double
    public var healthAfter: Double?
    public var health: Double?
    public var netAPY: Double
    public var liq: LendLiq?
    public var low: Double
    public var amounts: Bool
    public var asOf: Int

    public init(job: Bool, verb: String = "", amount: Double = 0, symbol: String, step: TxStep = .signed, rateLabel: String = "", rate: Double = 0, healthAfter: Double? = nil,
                health: Double?, netAPY: Double, liq: LendLiq? = nil, low: Double, amounts: Bool, asOf: Int) {
        self.job = job; self.verb = verb; self.amount = amount; self.symbol = symbol; self.step = step; self.rateLabel = rateLabel; self.rate = rate
        self.healthAfter = healthAfter; self.health = health; self.netAPY = netAPY; self.liq = liq; self.low = low; self.amounts = amounts; self.asOf = asOf
    }

    public var title: String { amounts && amount > 0 ? verb + " " + Format.quantity(amount, digits: 6) + " " + symbol : verb + " " + symbol }
    public var isLow: Bool { (health ?? .infinity) < low }
}

public enum KeeperStep: Int, Codable, Sendable { case rejected = -1, requested = 0, keeper = 1, filled = 2 }

public struct KeeperLiveState: Codable, Hashable, Sendable {
    public var title: String
    public var symbol: String
    public var step: KeeperStep
    public var size: Double
    public var collateral: Double
    public var maxPrice: Double?
    public var amounts: Bool
    public var asOf: Int
    public init(title: String, symbol: String, step: KeeperStep, size: Double, collateral: Double, maxPrice: Double?, amounts: Bool, asOf: Int) {
        self.title = title; self.symbol = symbol; self.step = step; self.size = size; self.collateral = collateral; self.maxPrice = maxPrice; self.amounts = amounts; self.asOf = asOf
    }
}

public struct PredictLiveState: Codable, Hashable, Sendable {
    public var name: String
    public var chance: Double
    public var side: Outcome
    public var shares: Double
    public var value: Double
    public var endTS: Int64
    public var phase: PredictLivePhase
    public var winner: Outcome?
    public var claim: Double
    public var amounts: Bool
    public var asOf: Int
    public init(name: String, chance: Double, side: Outcome, shares: Double, value: Double, endTS: Int64, phase: PredictLivePhase, winner: Outcome?, claim: Double, amounts: Bool, asOf: Int) {
        self.name = name; self.chance = chance; self.side = side; self.shares = shares; self.value = value; self.endTS = endTS
        self.phase = phase; self.winner = winner; self.claim = claim; self.amounts = amounts; self.asOf = asOf
    }

    public var short: String { PredictName.short(name) }
    public var sideChance: Double { side == .yes ? chance : 1 - chance }

    public func moved(from o: PredictLiveState) -> Bool {
        phase != o.phase || abs(chance - o.chance) >= 0.02 || shares != o.shares || amounts != o.amounts
    }
}

public extension LiveRisk {
    var symbolName: String { title.replacingOccurrences(of: "-PERP", with: "") }
}

#if canImport(ActivityKit) && os(iOS)
import ActivityKit

public struct LendActivity: ActivityAttributes {
    public typealias ContentState = LendLiveState
    public let scope: String
    public let kind: String
    public init(scope: String, kind: String) { self.scope = scope; self.kind = kind }
}

public struct KeeperActivity: ActivityAttributes {
    public typealias ContentState = KeeperLiveState
    public let scope: String
    public let request: String
    public init(scope: String, request: String) { self.scope = scope; self.request = request }
}

public struct PredictActivity: ActivityAttributes {
    public typealias ContentState = PredictLiveState
    public let scope: String
    public let market: String
    public init(scope: String, market: String) { self.scope = scope; self.market = market }
}
#endif
