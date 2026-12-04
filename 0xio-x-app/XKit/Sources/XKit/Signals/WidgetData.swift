import Foundation

public struct WidgetQuote: Codable, Sendable, Equatable {
    public let price: Double
    public let change: Double
    public let logo: String?
    public let kind: String?
    public init(price: Double, change: Double, logo: String?, kind: String? = nil) { self.price = price; self.change = change; self.logo = logo; self.kind = kind }
}

public struct WidgetMarket: Codable, Sendable, Equatable {
    public let btcDominance: Double?
    public let btcVolatility: Double?
    public let openInterest: Double?
    public let funding: [String: Double]
    public init(btcDominance: Double?, btcVolatility: Double?, openInterest: Double?, funding: [String: Double]) {
        self.btcDominance = btcDominance; self.btcVolatility = btcVolatility; self.openInterest = openInterest; self.funding = funding
    }
}

public struct WidgetPulse: Codable, Sendable, Equatable {
    public struct Move: Codable, Sendable, Equatable {
        public let symbol: String
        public let price: Double
        public let change: Double
        enum CodingKeys: String, CodingKey { case symbol, price, change = "change_24h_pct" }
    }
    public struct Pool: Codable, Sendable, Equatable {
        public let name: String
        public let mint: String?
        public let price: Double
        public let change: Double?
        enum CodingKeys: String, CodingKey { case name, mint, price = "price_usd", change = "change_24h_pct" }
    }
    public struct Global: Codable, Sendable, Equatable {
        public let cap: Double
        public let change: Double
        enum CodingKeys: String, CodingKey { case cap = "market_cap_usd", change = "change_24h_pct" }
    }
    public struct Mood: Codable, Sendable, Equatable {
        public let value: Double
        public let label: String?
    }
    struct Trending: Codable, Sendable, Equatable { let pools: [Pool] }

    public let global: Global?
    public let mood: Mood?
    public let trending: [Pool]
    public let movers: [Move]
    public let stocks: [Move]

    enum CodingKeys: String, CodingKey { case global, mood = "fear_greed", trending = "trending_solana", movers, stocks }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        global = try? c.decodeIfPresent(Global.self, forKey: .global)
        mood = try? c.decodeIfPresent(Mood.self, forKey: .mood)
        trending = (try? c.decodeIfPresent(Trending.self, forKey: .trending))?.pools ?? []
        movers = (try? c.decode([Move].self, forKey: .movers)) ?? []
        stocks = (try? c.decode([Move].self, forKey: .stocks)) ?? []
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(global, forKey: .global)
        try c.encodeIfPresent(mood, forKey: .mood)
        try c.encode(Trending(pools: trending), forKey: .trending)
        try c.encode(movers, forKey: .movers)
        try c.encode(stocks, forKey: .stocks)
    }

    public static func parse(_ d: Data) throws -> WidgetPulse { try JSONDecoder().decode(WidgetPulse.self, from: d) }
}

public struct WidgetSnapshot: Codable, Sendable, Equatable {
    public let network: String
    public let asOf: Date
    public var quotes: [String: WidgetQuote]
    public var market: WidgetMarket?
    public var charts: [String: [Double]]
    public var stale: Bool
    public var pulse: WidgetPulse?

    public init(network: String, asOf: Date, quotes: [String: WidgetQuote], market: WidgetMarket?, charts: [String: [Double]], stale: Bool, pulse: WidgetPulse? = nil) {
        self.network = network; self.asOf = asOf; self.quotes = quotes; self.market = market; self.charts = charts; self.stale = stale; self.pulse = pulse
    }

    public var symbols: [String] { quotes.keys.sorted() }

    public func movers(_ n: Int) -> [String] { quotes.sorted { abs($0.value.change) > abs($1.value.change) }.prefix(n).map(\.key) }
}

public struct WidgetCache: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }

    public static func key(_ network: String) -> String { "widget:" + network }

    var defaults: UserDefaults? { suite.isEmpty ? nil : UserDefaults(suiteName: suite) }

    public func load(_ network: String) -> WidgetSnapshot? {
        guard let d = defaults?.data(forKey: Self.key(network)), let s = try? Self.decoder.decode(WidgetSnapshot.self, from: d), s.network == network else { return nil }
        return s
    }

    public func save(_ s: WidgetSnapshot) {
        guard let d = try? Self.encoder.encode(s) else { return }
        defaults?.set(d, forKey: Self.key(s.network))
    }

    public var network: String? { defaults?.string(forKey: "widget-network").flatMap { $0.isEmpty ? nil : $0 } }

    public func catalog(_ network: String) -> Catalog? {
        guard let d = defaults?.data(forKey: "widget-catalog:" + network), let c = try? Self.decoder.decode(Catalog.self, from: d), c.network.id == network else { return nil }
        return c
    }

    public func save(_ c: Catalog) {
        guard let d = try? Self.encoder.encode(c) else { return }
        defaults?.set(d, forKey: "widget-catalog:" + c.network.id)
        defaults?.set(c.network.id, forKey: "widget-network")
    }

    static let encoder: JSONEncoder = { let e = JSONEncoder(); e.dateEncodingStrategy = .secondsSince1970; return e }()
    static let decoder: JSONDecoder = { let d = JSONDecoder(); d.dateDecodingStrategy = .secondsSince1970; return d }()
}

public enum WidgetFeed {
    public static func snapshot(_ p: LivePrices, market m: LiveMarket?, charts: [String: LiveChart], network: String, at now: Date) -> WidgetSnapshot {
        let q = p.quotes.mapValues { WidgetQuote(price: $0.price, change: $0.change, logo: $0.logo, kind: $0.kind) }
        let market = m.map { m in
            WidgetMarket(btcDominance: m.dominance.map { $0.value / 100 }, btcVolatility: m.volatility.map { $0.value / 100 },
                         openInterest: m.perps?.openInterest, funding: m.perps?.markets.mapValues(\.funding) ?? [:])
        }
        return WidgetSnapshot(network: network, asOf: now, quotes: q, market: market, charts: charts.mapValues { $0.points.map(\.price) }, stale: p.stale)
    }

    public static func load(_ client: PricesClient, network: String, follow: [String], cache: WidgetCache, now: Date = Date()) async -> WidgetSnapshot? {
        guard let p = try? await client.prices() else { return cache.load(network) }
        let m = try? await client.market()
        var charts: [String: LiveChart] = [:]
        for s in follow where p.quotes[s] != nil { if let c = try? await client.chart(s, .day) { charts[s] = c } }
        var snap = snapshot(p, market: m, charts: charts, network: network, at: now)
        snap.pulse = (try? await client.get("/v1/pulse")).flatMap { try? WidgetPulse.parse($0) } ?? cache.load(network)?.pulse
        cache.save(snap)
        return snap
    }
}
