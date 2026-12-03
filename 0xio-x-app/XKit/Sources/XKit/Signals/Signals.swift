import Foundation

public struct OddsCell: Codable, Sendable, Hashable {
    public let odds: Double
    public let level: String
    public let liq: Double
    public let away: Double
}

public struct OddsPair: Codable, Sendable, Hashable {
    public let long: OddsCell?
    public let short: OddsCell?
    public func cell(_ s: Side) -> OddsCell? { s == .long ? long : short }
}

public struct OddsAsset: Codable, Sendable, Hashable {
    public let price: Double
    public let sigmaDaily: Double?
    public let funding8hPct: Double?
    public let openInterest: Double?
    public let odds: [String: OddsPair]

    enum CodingKeys: String, CodingKey { case price, sigmaDaily = "sigma_daily", funding8hPct = "funding_8h_pct", openInterest = "open_interest_usd", odds }

    public init(price: Double, sigmaDaily: Double?, funding8hPct: Double?, openInterest: Double? = nil, odds: [String: OddsPair] = [:]) {
        self.price = price; self.sigmaDaily = sigmaDaily; self.funding8hPct = funding8hPct; self.openInterest = openInterest; self.odds = odds
    }

    public func result(leverage: Int, side: Side, thresholds: OddsThresholds = .standard) -> OddsResult? {
        if let s = sigmaDaily, let r = OddsMath.preset(price: price, leverage: Double(leverage), side: side, sigma: s, funding8hPct: funding8hPct ?? 0, thresholds: thresholds) { return r }
        guard let c = odds[String(leverage)]?.cell(side) else { return nil }
        return OddsResult(odds: c.odds, level: thresholds.level(c.odds), liq: c.liq, away: c.away)
    }

    public func fundingPerThousandDay(leverage: Int, side: Side) -> Double {
        OddsMath.fundingPerDayUSD(notional: 1000 * Double(leverage), funding8hPct: funding8hPct ?? 0, side: side)
    }
}

public struct OddsPosition: Codable, Sendable, Hashable {
    public let asset: String
    public let side: String
    public let price: Double
    public let odds: Double
    public let level: String
    public let liq: Double
    public let away: Double
    public let fundingDayUSD: Double?
    enum CodingKeys: String, CodingKey { case asset, side, price, odds, level, liq, away, fundingDayUSD = "funding_day_usd" }
}

public struct OddsBoard: Codable, Sendable, Hashable {
    public struct Thresholds: Codable, Sendable, Hashable {
        public let redNumber: Double
        public let redIsland: Double
        enum CodingKeys: String, CodingKey { case redNumber = "red_number", redIsland = "red_island" }
    }
    public let asOf: String
    public let thresholds: Thresholds?
    public let leverages: [Int]
    public let assets: [String: OddsAsset]
    public let position: OddsPosition?

    enum CodingKeys: String, CodingKey { case asOf = "as_of", thresholds, leverages, assets, position }

    public init(asOf: String, leverages: [Int], assets: [String: OddsAsset]) {
        self.asOf = asOf; thresholds = nil; self.leverages = leverages; self.assets = assets; position = nil
    }

    public var asOfSeconds: Int { Int(SignalTime.date(asOf)?.timeIntervalSince1970 ?? 0) }
}

public struct Crowd: Codable, Sendable, Hashable {
    public let score: Int
    public let read: String
    public let label: String
    public let funding8hPct: Double?
    public let openInterest: Double?
    public let oiChange24hPct: Double?
    public let priceChange24hPct: Double?

    enum CodingKeys: String, CodingKey {
        case score, read, label, funding8hPct = "funding_8h_pct", openInterest = "open_interest_usd", oiChange24hPct = "oi_change_24h_pct", priceChange24hPct = "price_change_24h_pct"
    }

    public init(score: Int, read: String, label: String, funding8hPct: Double?, openInterest: Double?, oiChange24hPct: Double?, priceChange24hPct: Double?) {
        self.score = score; self.read = read; self.label = label; self.funding8hPct = funding8hPct; self.openInterest = openInterest
        self.oiChange24hPct = oiChange24hPct; self.priceChange24hPct = priceChange24hPct
    }

    public var leverageLed: Bool { read != "spot" }
}

public struct CrowdingBoard: Codable, Sendable, Hashable {
    public let asOf: String
    public let stale: Bool?
    public let assets: [String: Crowd]
    enum CodingKeys: String, CodingKey { case asOf = "as_of", stale, assets }
    public var asOfSeconds: Int { Int(SignalTime.date(asOf)?.timeIntervalSince1970 ?? 0) }
}

public enum CrowdMath {
    public static let oiFullPct = 10.0
    public static let fundingFullPct = 0.03
    public static let leverageLed = 50
    static let labels = ["leverage_long": "Crowded long", "leverage_short": "Crowded short", "spot": "Spot-led"]

    public static func score(oiChange24hPct: Double?, funding8hPct: Double?) -> Int {
        let oi = min(1, max(0, oiChange24hPct ?? 0) / oiFullPct), f = min(1, abs(funding8hPct ?? 0) / fundingFullPct)
        return Int((50 * oi + 50 * f).rounded())
    }

    public static func classify(oiChange24hPct: Double?, funding8hPct: Double?, priceChange24hPct: Double?) -> (score: Int, read: String, label: String) {
        let s = score(oiChange24hPct: oiChange24hPct, funding8hPct: funding8hPct)
        let read = s < leverageLed ? "spot" : (priceChange24hPct ?? 0) >= 0 ? "leverage_long" : "leverage_short"
        return (s, read, labels[read] ?? "")
    }
}

public enum FlowWindow: String, Codable, Sendable, CaseIterable, Hashable {
    case m5, m15, h1
    public var label: String { switch self { case .m5: "5m"; case .m15: "15m"; case .h1: "1h" } }
}

public enum FlowScope: String, Codable, Sendable, CaseIterable, Hashable {
    case all, stocks, tokens
    public var label: String { switch self { case .all: "All Solana"; case .stocks: "Tokenized stocks"; case .tokens: "Tokens" } }
    public var short: String { switch self { case .all: "All"; case .stocks: "Stocks"; case .tokens: "Tokens" } }
}

public struct FlowWindows: Codable, Sendable, Hashable {
    public let m5: Double
    public let m15: Double
    public let h1: Double
    public let h6: Double
    public let h24: Double

    public init(m5: Double = 0, m15: Double = 0, h1: Double = 0, h6: Double = 0, h24: Double = 0) { self.m5 = m5; self.m15 = m15; self.h1 = h1; self.h6 = h6; self.h24 = h24 }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func v(_ k: CodingKeys) -> Double { ((try? c.decodeIfPresent(Double.self, forKey: k)) ?? nil) ?? 0 }
        m5 = v(.m5); m15 = v(.m15); h1 = v(.h1); h6 = v(.h6); h24 = v(.h24)
    }

    public subscript(_ w: FlowWindow) -> Double { switch w { case .m5: m5; case .m15: m15; case .h1: h1 } }
}

public struct FlowRow: Codable, Sendable, Hashable, Identifiable {
    public let mint: String
    public let symbol: String
    public let name: String
    public let kind: String
    public let price: Double?
    public let pools: Int
    public let reserve: Double
    public let spike: String?
    public let net: FlowWindows
    public let buy: FlowWindows
    public let sell: FlowWindows

    enum CodingKeys: String, CodingKey { case mint, symbol, name, kind, price = "price_usd", pools, reserve = "reserve_usd", spike, net = "net_usd", buy = "buy_usd", sell = "sell_usd" }

    public init(mint: String, symbol: String, name: String, kind: String, price: Double?, pools: Int, reserve: Double, spike: String?, net: FlowWindows, buy: FlowWindows, sell: FlowWindows) {
        self.mint = mint; self.symbol = symbol; self.name = name; self.kind = kind; self.price = price; self.pools = pools; self.reserve = reserve
        self.spike = spike; self.net = net; self.buy = buy; self.sell = sell
    }

    public var id: String { mint }
    public var isStock: Bool { kind == "stock" }
    public var logoPath: String { "/v1/logo/" + mint }
}

public struct FlowBoard: Codable, Sendable, Hashable {
    public struct Rule: Codable, Sendable, Hashable {
        public let minNetUSD: Double
        public let minShareOfH1: Double
        enum CodingKeys: String, CodingKey { case minNetUSD = "min_net_usd", minShareOfH1 = "min_share_of_h1_net" }
    }
    public let network: String
    public let asOf: String
    public let stale: Bool?
    public let netH1: Double
    public let spikeRule: Rule?
    public let inflows: [FlowRow]
    public let outflows: [FlowRow]
    public let stocks: [FlowRow]
    public let spikes: [FlowRow]

    enum CodingKeys: String, CodingKey { case network, asOf = "as_of", stale, netH1 = "net_h1_usd", spikeRule = "spike_rule", inflows, outflows, stocks, spikes }

    public var asOfSeconds: Int { Int(SignalTime.date(asOf)?.timeIntervalSince1970 ?? 0) }

    public var all: [FlowRow] {
        var seen = Set<String>(), out: [FlowRow] = []
        for r in spikes + inflows + outflows + stocks where seen.insert(r.mint).inserted { out.append(r) }
        return out
    }

    public func rows(_ scope: FlowScope, _ w: FlowWindow, limit: Int) -> [FlowRow] {
        let pick = all.filter { scope == .all || (scope == .stocks) == $0.isStock }
        let top = pick.sorted { abs($0.net[w]) > abs($1.net[w]) }.prefix(limit)
        return top.sorted { $0.net[w] > $1.net[w] }
    }

    public func total(_ scope: FlowScope, _ w: FlowWindow) -> Double {
        if scope == .all && w == .h1 { return netH1 }
        return all.filter { scope == .all || (scope == .stocks) == $0.isStock }.reduce(0) { $0 + $1.net[w] }
    }

    public var lead: FlowRow? {
        spikes.max { abs($0.net.m15) < abs($1.net.m15) } ?? all.max { $0.net.h1 < $1.net.h1 }
    }
}

public enum FlowMath {
    public static let spikeChoices = [25_000, 50_000, 100_000, 250_000]
    public static let spikeUSD = 50_000
    public static let shareOfH1 = 0.5

    public static func spike(m15: Double, h1: Double, minUSD: Double = Double(spikeUSD)) -> String? {
        guard abs(m15) >= minUSD, abs(m15) >= shareOfH1 * abs(h1) else { return nil }
        return m15 > 0 ? "in" : "out"
    }

    public static func direction(_ v: Double) -> String? { v > 0 ? "net buying" : v < 0 ? "net selling" : nil }

    public static func phrase(_ v: Double, amount: String, _ rest: String) -> (value: String, label: String) {
        guard let d = direction(v) else { return ("Even", rest) }
        return (amount, d + " " + rest)
    }

    public static func short(_ v: Double) -> String {
        let a = abs(v), s = v < 0 ? "-$" : "+$"
        if a >= 1e6 { return s + String(format: "%.1fM", a / 1e6) }
        if a >= 1e3 { return s + String(format: "%.1fK", a / 1e3) }
        return s + String(format: "%.0f", a)
    }
}

public struct MoodBoard: Codable, Sendable, Hashable {
    public struct Current: Codable, Sendable, Hashable {
        public let value: Int
        public let sentiment: String?
    }
    public struct Day: Codable, Sendable, Hashable {
        public let at: Double
        public let value: Int
        public let sentiment: String
        public init(from d: Decoder) throws {
            var c = try d.unkeyedContainer()
            at = try c.decode(Double.self); value = try c.decode(Int.self); sentiment = (try? c.decode(String.self)) ?? ""
        }
        public func encode(to e: Encoder) throws {
            var c = e.unkeyedContainer()
            try c.encode(at); try c.encode(value); try c.encode(sentiment)
        }
    }
    struct Days: Codable, Sendable, Hashable { let days: [Day] }

    public let asOf: String
    public let current: Current?
    let chart: Days?
    public var days: [Day] { chart?.days ?? [] }

    enum CodingKeys: String, CodingKey { case asOf = "as_of", current, chart = "days" }
}

public enum MoodMath {
    public static func word(_ v: Int) -> String { v <= 25 ? "Extreme fear" : v < 45 ? "Fear" : v <= 55 ? "Neutral" : v < 75 ? "Greed" : "Extreme greed" }
    public static func extreme(_ v: Int) -> Bool { v <= 25 || v >= 75 }
}

public extension MoodBoard {
    var value: Int? { current?.value ?? days.last?.value }
    func history(_ n: Int) -> [Int] { days.suffix(n).map(\.value) }
    func daysAgo(_ n: Int) -> Int? { days.count > n ? days[days.count - 1 - n].value : nil }
    var yesterday: Int? { daysAgo(1) }
}

public enum SignalTime {
    public static func date(_ iso: String) -> Date? {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = f.date(from: iso) { return d }
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: iso)
    }
}

public enum SignalParse {
    public static func odds(_ d: Data) throws -> OddsBoard { try JSONDecoder().decode(OddsBoard.self, from: d) }
    public static func crowding(_ d: Data) throws -> CrowdingBoard { try JSONDecoder().decode(CrowdingBoard.self, from: d) }
    public static func flow(_ d: Data) throws -> FlowBoard { try JSONDecoder().decode(FlowBoard.self, from: d) }
    public static func mood(_ d: Data) throws -> MoodBoard { try JSONDecoder().decode(MoodBoard.self, from: d) }
}

public protocol SignalsSource: Sendable {
    func odds(leverages: [Int]) async throws -> OddsBoard
    func flow(spikeUSD: Int) async throws -> FlowBoard
    func crowding() async throws -> CrowdingBoard
    func mood() async throws -> MoodBoard
    func market() async throws -> LiveMarket
}

public struct SignalsClient: SignalsSource {
    let prices: PricesClient
    public init(_ prices: PricesClient) { self.prices = prices }

    public static func query(_ leverages: [Int]) -> String {
        let l = Array(Set(leverages.filter { (2...50).contains($0) })).sorted().prefix(8)
        return l.isEmpty ? "/v1/odds" : "/v1/odds?leverage=" + l.map(String.init).joined(separator: ",")
    }

    public func odds(leverages: [Int]) async throws -> OddsBoard { try SignalParse.odds(try await prices.get(Self.query(leverages))) }
    public func flow(spikeUSD: Int) async throws -> FlowBoard {
        let s = FlowMath.spikeChoices.contains(spikeUSD) ? spikeUSD : FlowMath.spikeUSD
        return try SignalParse.flow(try await prices.get("/v1/flow?spike_usd=\(s)"))
    }
    public func crowding() async throws -> CrowdingBoard { try SignalParse.crowding(try await prices.get("/v1/crowding")) }
    public func mood() async throws -> MoodBoard { try SignalParse.mood(try await prices.get("/v1/mood")) }
    public func market() async throws -> LiveMarket { try await prices.market() }
}

public struct FallbackSignals: SignalsSource {
    let primary: (any SignalsSource)?
    let fallback: any SignalsSource
    public init(primary: (any SignalsSource)?, fallback: any SignalsSource) { self.primary = primary; self.fallback = fallback }

    func run<T: Sendable>(_ f: @Sendable (any SignalsSource) async throws -> T) async throws -> T {
        if let p = primary, let v = try? await f(p) { return v }
        return try await f(fallback)
    }

    public func odds(leverages: [Int]) async throws -> OddsBoard { try await run { try await $0.odds(leverages: leverages) } }
    public func flow(spikeUSD: Int) async throws -> FlowBoard { try await run { try await $0.flow(spikeUSD: spikeUSD) } }
    public func crowding() async throws -> CrowdingBoard { try await run { try await $0.crowding() } }
    public func mood() async throws -> MoodBoard { try await run { try await $0.mood() } }
    public func market() async throws -> LiveMarket { try await run { try await $0.market() } }
}

public struct FixedSignals: SignalsSource {
    let oddsData: Data, flowData: Data, crowdingData: Data, moodData: Data
    public init(odds: String, flow: String, crowding: String, mood: String) {
        oddsData = Data(odds.utf8); flowData = Data(flow.utf8); crowdingData = Data(crowding.utf8); moodData = Data(mood.utf8)
    }

    public func odds(leverages: [Int]) async throws -> OddsBoard { try SignalParse.odds(oddsData) }
    public func flow(spikeUSD: Int) async throws -> FlowBoard { try SignalParse.flow(flowData) }
    public func crowding() async throws -> CrowdingBoard { try SignalParse.crowding(crowdingData) }
    public func mood() async throws -> MoodBoard { try SignalParse.mood(moodData) }
    public func market() async throws -> LiveMarket { throw MarketDataError.unavailable }
}

public struct UnavailableSignals: SignalsSource {
    public init() {}
    public func odds(leverages: [Int]) async throws -> OddsBoard { throw MarketDataError.unavailable }
    public func flow(spikeUSD: Int) async throws -> FlowBoard { throw MarketDataError.unavailable }
    public func crowding() async throws -> CrowdingBoard { throw MarketDataError.unavailable }
    public func mood() async throws -> MoodBoard { throw MarketDataError.unavailable }
    public func market() async throws -> LiveMarket { throw MarketDataError.unavailable }
}

public struct SignalWatch: Sendable, Codable, Equatable {
    var spikes: Set<String>?
    var reads: [String: Bool] = [:]
    var moodExtreme: Bool?
    public init() {}

    public mutating func check(flow: FlowBoard?, crowding: CrowdingBoard?, mood: MoodBoard? = nil, spikeAlerts: Bool, flipAlerts: Bool) -> [AlertEvent] {
        var out: [AlertEvent] = []
        if let v = mood?.value {
            let x = MoodMath.extreme(v)
            if x, moodExtreme == false { out.append(.moodExtreme(value: v)) }
            moodExtreme = x
        }
        if let f = flow {
            let now = Set(f.spikes.map(\.mint))
            if spikeAlerts, let old = spikes {
                for r in f.spikes where !old.contains(r.mint) { out.append(.flowSpike(symbol: r.symbol, m15: r.net.m15, h1: r.net.h1)) }
            }
            spikes = now
        }
        if let c = crowding {
            for (k, v) in c.assets.sorted(by: { $0.key < $1.key }) {
                if flipAlerts, reads[k] == false, v.leverageLed { out.append(.crowdingFlip(symbol: k, label: v.label, score: v.score)) }
                reads[k] = v.leverageLed
            }
        }
        return out
    }
}
