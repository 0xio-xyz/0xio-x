import Foundation

public struct LiveQuote: Decodable, Sendable, Equatable {
    public let price: Double
    public let change: Double
    public let volume: Double
    public let source: String?
    public let mint: String?
    public let variant: String?
    public let logo: String?
    public let kind: String?

    public init(price: Double, change: Double, volume: Double, source: String? = nil, mint: String? = nil, variant: String? = nil, logo: String? = nil, kind: String? = nil) {
        self.price = price; self.change = change; self.volume = volume; self.source = source; self.mint = mint; self.variant = variant; self.logo = logo; self.kind = kind
    }

    enum CodingKeys: String, CodingKey { case price, change = "change_24h_pct", volume = "volume_24h_usd", source, mint, variant, logo, kind }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        price = try c.decode(Double.self, forKey: .price)
        change = try c.decode(Double.self, forKey: .change) / 100
        volume = try c.decode(Double.self, forKey: .volume)
        source = try c.decodeIfPresent(String.self, forKey: .source)
        mint = try c.decodeIfPresent(String.self, forKey: .mint)
        variant = try c.decodeIfPresent(String.self, forKey: .variant)
        logo = try c.decodeIfPresent(String.self, forKey: .logo)
        kind = try c.decodeIfPresent(String.self, forKey: .kind)
    }
}

public struct LivePrices: Decodable, Sendable, Equatable {
    public let asOf: String
    public let stale: Bool
    public let source: String
    public let quotes: [String: LiveQuote]
    public let missing: [String]

    enum CodingKeys: String, CodingKey { case asOf = "as_of", stale, source, quotes = "prices", missing }
}

public enum ChartRange: String, CaseIterable, Sendable {
    case day = "1d", week = "1w", month = "1m", year = "1y"

    public init?(_ r: HistoryRange) {
        switch r {
        case .day: self = .day
        case .week: self = .week
        case .month: self = .month
        case .year, .all: self = .year
        }
    }

    public var timeframe: Timeframe {
        switch self { case .day: .m15; case .week: .h1; case .month: .h4; case .year: .d1 }
    }
}

extension Timeframe {
    public var seconds: Double { switch self { case .m15: 900; case .h1: 3600; case .h4: 14400; case .d1: 86400 } }
}

public struct ChartPoint: Sendable, Equatable {
    public let time: Double
    public let price: Double
    public let volume: Double?
    public init(time: Double, price: Double, volume: Double?) { self.time = time; self.price = price; self.volume = volume }
}

public struct LiveChart: Decodable, Sendable, Equatable {
    public let symbol: String
    public let range: String
    public let stale: Bool
    public let source: String?
    public let points: [ChartPoint]
    public let candles: [Candle]?

    enum CodingKeys: String, CodingKey { case symbol, range, stale, source, points, volumes, candles }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        symbol = try c.decode(String.self, forKey: .symbol)
        range = try c.decode(String.self, forKey: .range)
        stale = try c.decode(Bool.self, forKey: .stale)
        let p = try c.decode([[Double]].self, forKey: .points)
        let v = (try? c.decode([[Double?]].self, forKey: .volumes)) ?? []
        var vol: [Double: Double] = [:]
        for x in v where x.count == 2 { if let t = x[0], let y = x[1] { vol[t] = y } }
        points = p.compactMap { $0.count == 2 ? ChartPoint(time: $0[0] / 1000, price: $0[1], volume: vol[$0[0]]) : nil }
        source = try c.decodeIfPresent(String.self, forKey: .source)
        candles = (try? c.decodeIfPresent([[Double?]].self, forKey: .candles))?.compactMap { k in
            guard k.count == 6, let o = k[1], let h = k[2], let l = k[3], let cl = k[4] else { return nil }
            return Candle(open: o, high: h, low: l, close: cl, volume: k[5] ?? 0)
        }
    }
}

public struct LiveMarket: Decodable, Sendable, Equatable {
    public struct Field: Decodable, Sendable, Equatable {
        public let value: Double
        public let source: String
        public let asOf: String
        public let stale: Bool
        public let closes: Int?
        public let low: Double?
        public let high: Double?
        public let last: Double?
        enum CodingKeys: String, CodingKey { case value = "value_pct", source, asOf = "as_of", stale, closes, low = "low_usd", high = "high_usd", last = "last_usd" }
    }

    public struct Perp: Decodable, Sendable, Equatable {
        public let funding: Double
        public let openInterest: Double
        public let venues: Int?
        enum CodingKeys: String, CodingKey { case funding = "funding_rate_pct", openInterest = "open_interest_usd", venues }
        public init(from d: Decoder) throws {
            let c = try d.container(keyedBy: CodingKeys.self)
            funding = try c.decode(Double.self, forKey: .funding) / 100
            openInterest = try c.decode(Double.self, forKey: .openInterest)
            venues = try c.decodeIfPresent(Int.self, forKey: .venues)
        }
    }

    public struct Perps: Decodable, Sendable, Equatable {
        public let markets: [String: Perp]
        public let openInterest: Double
        public let source: String
        public let asOf: String
        public let stale: Bool
        enum CodingKeys: String, CodingKey { case markets, openInterest = "open_interest_usd", source, asOf = "as_of", stale }
    }

    public let dominance: Field?
    public let volatility: Field?
    public let perps: Perps?
    public let missing: [String]

    enum CodingKeys: String, CodingKey { case dominance = "btc_dominance", volatility = "btc_volatility_30d", perps, missing }
}

public struct LiveAdvisory: Decodable, Sendable, Equatable {
    public let status: String
    public let reason: String?
}

public struct LiveVariant: Decodable, Sendable, Equatable {
    public let mint: String
    public let label: String?
    public let symbol: String?
    public let name: String?
    public let kind: String?
    public let tier: String?
    public let liquidity: Double?
    public let price: Double?
    public let advisory: LiveAdvisory?
    public let picked: Bool
    public let logo: String?
    enum CodingKeys: String, CodingKey { case mint, label, symbol, name, kind, tier, liquidity = "liquidity_usd", price, advisory, picked, logo }
}

public struct LiveVariants: Decodable, Sendable, Equatable {
    public let symbol: String
    public let stale: Bool
    public let source: String
    public let picked: String?
    public let pick: String?
    public let variants: [LiveVariant]
}

public struct TokenRisk: Decodable, Sendable, Equatable {
    public let symbol: String
    public let mint: String
    public let scored: Bool
    public let grade: String?
    public let score: Double?
    public let label: String?
    public let tone: String?
    public let reason: String?
    public let advisory: LiveAdvisory?
    public let advisoryStatus: String?
    public let stale: Bool
    public let source: String
    enum CodingKeys: String, CodingKey { case symbol, mint, scored, grade, score, label, tone, reason, advisory, advisoryStatus = "advisory_status", stale, source }

    public var isClear: Bool { scored && advisory == nil && advisoryStatus == "ok" }
}

public enum LiveParse {
    static func valid(_ x: Double) -> Bool { x.isFinite && x > 0 }

    public static func prices(_ data: Data) throws -> LivePrices {
        let p = try JSONDecoder().decode(LivePrices.self, from: data)
        let ok = p.quotes.filter { valid($0.value.price) && $0.value.change.isFinite && $0.value.change > -1 }
        guard !ok.isEmpty else { throw MarketDataError.badData }
        return LivePrices(asOf: p.asOf, stale: p.stale, source: p.source, quotes: ok, missing: p.missing + p.quotes.keys.filter { ok[$0] == nil })
    }

    public static func variants(_ data: Data) throws -> LiveVariants {
        let v = try JSONDecoder().decode(LiveVariants.self, from: data)
        guard !v.variants.isEmpty, v.picked.map({ p in v.variants.contains { $0.mint == p && $0.picked } }) ?? true else { throw MarketDataError.badData }
        return v
    }

    public static func risk(_ data: Data) throws -> TokenRisk {
        let r = try JSONDecoder().decode(TokenRisk.self, from: data)
        if r.scored {
            guard let g = r.grade, ["A", "B", "C"].contains(g), let s = r.score, (0...100).contains(s) else { throw MarketDataError.badData }
        }
        return r
    }

    public static func chart(_ data: Data) throws -> LiveChart {
        let c = try JSONDecoder().decode(LiveChart.self, from: data)
        guard c.points.count >= 2, c.points.allSatisfy({ valid($0.price) && valid($0.time) }), zip(c.points, c.points.dropFirst()).allSatisfy({ $0.time < $1.time }) else { throw MarketDataError.badData }
        return c
    }

    public static func market(_ data: Data) throws -> LiveMarket {
        let m = try JSONDecoder().decode(LiveMarket.self, from: data)
        guard m.dominance != nil || m.volatility != nil || m.perps != nil else { throw MarketDataError.badData }
        if let v = m.volatility, !valid(v.value) { throw MarketDataError.badData }
        if let p = m.perps, !valid(p.openInterest) || p.markets.values.contains(where: { !$0.funding.isFinite }) { throw MarketDataError.badData }
        return m
    }

    public static func candles(_ points: [ChartPoint], every seconds: Double, count: Int) -> [Candle] {
        guard let first = points.first else { return [] }
        var out: [Candle] = []
        var bucket = (first.time / seconds).rounded(.down)
        var prev = first.price
        var c = Candle(open: prev, high: prev, low: prev, close: prev, volume: first.volume ?? 0)
        for p in points.dropFirst() {
            let b = (p.time / seconds).rounded(.down)
            if b != bucket {
                out.append(c)
                prev = c.close
                bucket = b
                c = Candle(open: prev, high: max(prev, p.price), low: min(prev, p.price), close: p.price, volume: p.volume ?? 0)
            } else {
                c.close = p.price; c.high = max(c.high, p.price); c.low = min(c.low, p.price); c.volume = p.volume ?? c.volume
            }
        }
        out.append(c)
        return Array(out.suffix(count))
    }

    public static func weighted(_ charts: [String: [ChartPoint]], holdings: [String: Double], columns: Int) -> [Double] {
        let lines = holdings.compactMap { s, q -> [Double]? in
            guard q > 0, let c = charts[s], c.count > 1 else { return nil }
            return HistoryShape.resample(c.map { $0.price * q }, columns: columns)
        }
        guard !lines.isEmpty else { return [] }
        let total = (0..<columns).map { i in lines.reduce(0) { $0 + $1[i] } }
        guard let last = total.last, last > 0 else { return [] }
        return total.map { $0 / last }
    }
}

public struct PricesClient: Sendable {
    public let base: URL
    let session: URLSession

    public init?(_ s: String, session: URLSession = .shared) {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), u.scheme == "https", u.host != nil else { return nil }
        base = u
        self.session = session
    }

    func get(_ path: String) async throws -> Data {
        guard let url = URL(string: path, relativeTo: base) else { throw MarketDataError.unavailable }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        let (d, resp) = try await session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.unavailable }
        return d
    }

    public func prices() async throws -> LivePrices { try LiveParse.prices(try await get("/v1/prices")) }
    public func chart(_ symbol: String, _ range: ChartRange) async throws -> LiveChart {
        try LiveParse.chart(try await get("/v1/chart/\(symbol)?range=\(range.rawValue)"))
    }
    public func market() async throws -> LiveMarket { try LiveParse.market(try await get("/v1/market")) }
    public func variants(_ symbol: String) async throws -> LiveVariants { try LiveParse.variants(try await get("/v1/variants/\(symbol)")) }
    public func risk(_ symbol: String) async throws -> TokenRisk { try LiveParse.risk(try await get("/v1/risk/\(symbol)")) }

    public func logoURL(_ path: String?) -> URL? {
        guard let path, path.hasPrefix("/v1/logo/") else { return nil }
        return URL(string: path, relativeTo: base)?.absoluteURL
    }
}

public extension Catalog {
    func applying(_ q: [String: LiveQuote]) -> Catalog {
        let a = assets.map { a in
            q[a.symbol].map {
                Asset(symbol: a.symbol, name: a.name, kind: a.kind, mint: a.mint, price: $0.price, dayChange: $0.change, seed: a.seed, volatility: a.volatility,
                      maxLeverage: a.maxLeverage, maintenance: a.maintenance, ltv: a.ltv, liquidationThreshold: a.liquidationThreshold, quantityDigits: a.quantityDigits)
            } ?? a
        }
        let s = Dictionary(uniqueKeysWithValues: stables.map { k, v in (k, q[k]?.price ?? v) })
        return Catalog(network: network, assets: a, stables: s, perps: perps, fees: fees, leverageSteps: leverageSteps, fiat: fiat, privateAssets: privateAssets,
                       recipients: recipients, feed: feed, codeSeconds: codeSeconds)
    }
}

public enum MarketVolume {
    public static func total(_ quotes: [String: LiveQuote], symbols: [String]) -> Double? {
        let v = Set(symbols).compactMap { quotes[$0]?.volume }.filter { $0.isFinite && $0 > 0 }
        return v.isEmpty ? nil : v.reduce(0, +)
    }
}

public actor LiveCache {
    var charts: [String: LiveChart] = [:]
    public init() {}
    public func chart(_ key: String) -> LiveChart? { charts[key] }
    public func put(_ key: String, _ c: LiveChart) { charts[key] = c }
}

public struct LiveMarketProvider: MarketProvider {
    public let base: any MarketProvider
    public let client: PricesClient
    public let live: LiveCatalog?
    let cache = LiveCache()

    public init(base: any MarketProvider, client: PricesClient, live: LiveCatalog? = nil) { self.base = base; self.client = client; self.live = live }

    public func catalog() async throws -> Catalog {
        if let live { return try await live.build(try await client.prices(), client: client) }
        let c = try await base.catalog()
        guard let p = try? await client.prices() else { return c }
        return c.applying(p.quotes)
    }

    public func chart(_ symbol: String, _ range: ChartRange, network: String) async throws -> LiveChart {
        let key = [network, symbol, range.rawValue].joined(separator: ":")
        do {
            let c = try await client.chart(symbol, range)
            await cache.put(key, c)
            return c
        } catch {
            if let c = await cache.chart(key) { return c }
            throw error
        }
    }

    public func portfolio(for scope: Scope, isNew: Bool) async throws -> Portfolio { try await base.portfolio(for: scope, isNew: isNew) }
    public func practicePortfolio(for scope: Scope) async throws -> Portfolio { try await base.practicePortfolio(for: scope) }
    public func watchlist(for scope: Scope) async throws -> [String] { try await base.watchlist(for: scope) }

    public func history(for scope: Scope, range: HistoryRange) async throws -> [Double] {
        guard let r = ChartRange(range), r != .day else { return try await base.history(for: scope, range: range) }
        let holdings = try await base.portfolio(for: scope, isNew: false).holdings
        var charts: [String: [ChartPoint]] = [:]
        for s in holdings.keys { if let c = try? await chart(s, r, network: scope.network) { charts[s] = c.points } }
        let w = LiveParse.weighted(charts, holdings: holdings, columns: [0, 84, 90, 104, 120][range.rawValue])
        return w.isEmpty ? try await base.history(for: scope, range: range) : w
    }
}

public struct LiveMarketData: MarketDataSource {
    let base: any MarketDataSource
    let client: PricesClient
    public var isPreview: Bool { false }
    public init(base: any MarketDataSource, client: PricesClient) { self.base = base; self.client = client }

    public func mood() async throws -> Reading<[Int]> { try await base.mood() }

    public func volatility() async throws -> Reading<Double> {
        guard let m = try? await client.market(), let v = m.volatility, !v.stale else { return try await base.volatility() }
        return Reading(value: v.value, at: Date(), label: "CoinGecko")
    }

    public func perps() async throws -> Reading<PerpStats> {
        guard let p = try await client.market().perps else { throw MarketDataError.unavailable }
        return Reading(value: PerpStats(funding: p.markets.mapValues(\.funding), openInterest: p.openInterest, openInterestChange: nil), at: Date(), label: "CoinGecko derivatives")
    }
}
