import Foundation

public struct Reading<T: Codable & Sendable & Equatable>: Codable, Sendable, Equatable {
    public let value: T
    public let at: Date
    public let label: String
    public init(value: T, at: Date, label: String) { self.value = value; self.at = at; self.label = label }
}

public struct PerpStats: Codable, Sendable, Equatable {
    public let funding: [String: Double]
    public let openInterest: Double
    public let openInterestChange: Double?
    public let longShort: Double?
    public let liquidations: Double?
    public init(funding: [String: Double], openInterest: Double, openInterestChange: Double?, longShort: Double?, liquidations: Double?) {
        self.funding = funding; self.openInterest = openInterest; self.openInterestChange = openInterestChange; self.longShort = longShort; self.liquidations = liquidations
    }
}

public enum Feed: String, CaseIterable, Sendable {
    case mood, vix, volatility, perps

    public var ttl: TimeInterval {
        switch self {
        case .mood: 3600
        case .vix: 6 * 3600
        case .volatility: 3600
        case .perps: 60
        }
    }
}

public protocol MarketDataSource: Sendable {
    var isPreview: Bool { get }
    func mood() async throws -> Reading<[Int]>
    func vix() async throws -> Reading<[Double]>
    func volatility() async throws -> Reading<Double>
    func perps() async throws -> Reading<PerpStats>
}

public enum MarketDataError: Error, Equatable { case unavailable, badData }

public enum MarketParse {
    public static func mood(_ data: Data) throws -> [Int] {
        struct R: Decodable { struct D: Decodable { let value: String }; let data: [D] }
        let v = try JSONDecoder().decode(R.self, from: data).data.compactMap { Int($0.value) }
        guard !v.isEmpty, v.allSatisfy({ (0...100).contains($0) }) else { throw MarketDataError.badData }
        return v
    }

    public static func vix(csv: String, last n: Int = 5) throws -> (values: [Double], date: String) {
        var out: [(String, Double)] = []
        for line in csv.split(whereSeparator: \.isNewline).dropFirst() {
            let p = line.split(separator: ",")
            guard p.count == 2, let v = Double(p[1].trimmingCharacters(in: .whitespaces)), v > 0, v < 200 else { continue }
            out.append((String(p[0]), v))
        }
        guard let last = out.last else { throw MarketDataError.badData }
        return (out.suffix(n).map(\.1), last.0)
    }

    public static func closes(_ data: Data) throws -> [Double] {
        struct R: Decodable { let prices: [[Double]] }
        let v = try JSONDecoder().decode(R.self, from: data).prices.compactMap { $0.count == 2 ? $0[1] : nil }
        guard v.count >= 8, v.allSatisfy({ $0 > 0 }) else { throw MarketDataError.badData }
        return v
    }

    public static func realizedVolatility(_ closes: [Double]) -> Double {
        let r = zip(closes.dropFirst(), closes).map { log($0 / $1) }
        guard r.count > 1 else { return 0 }
        let m = r.reduce(0, +) / Double(r.count)
        let v = r.reduce(0) { $0 + ($1 - m) * ($1 - m) } / Double(r.count - 1)
        return sqrt(v) * sqrt(365) * 100
    }

    public static func word(_ v: Int) -> String {
        v < 25 ? "Extreme fear" : v < 45 ? "Fear" : v <= 55 ? "Neutral" : v <= 75 ? "Greed" : "Extreme greed"
    }
}

public struct PublicMarketData: MarketDataSource {
    public var isPreview: Bool { false }
    let session: URLSession

    public init(session: URLSession = .shared) { self.session = session }

    func get(_ s: String) async throws -> Data {
        guard let url = URL(string: s) else { throw MarketDataError.unavailable }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.setValue("application/json, text/csv", forHTTPHeaderField: "Accept")
        let (d, resp) = try await session.data(for: r)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw MarketDataError.unavailable }
        return d
    }

    public func mood() async throws -> Reading<[Int]> {
        let v = try MarketParse.mood(try await get("https://api.alternative.me/fng/?limit=7"))
        return Reading(value: v, at: Date(), label: "alternative.me")
    }

    public func vix() async throws -> Reading<[Double]> {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyy-MM-dd"
        let from = f.string(from: Date().addingTimeInterval(-40 * 86400))
        let d = try await get("https://fred.stlouisfed.org/graph/fredgraph.csv?id=VIXCLS&cosd=" + from)
        let p = try MarketParse.vix(csv: String(decoding: d, as: UTF8.self))
        return Reading(value: p.values, at: Date(), label: p.date)
    }

    public func volatility() async throws -> Reading<Double> {
        let c = try MarketParse.closes(try await get("https://api.coingecko.com/api/v3/coins/bitcoin/market_chart?vs_currency=usd&days=31&interval=daily"))
        return Reading(value: MarketParse.realizedVolatility(Array(c.suffix(31))), at: Date(), label: "CoinGecko")
    }

    public func perps() async throws -> Reading<PerpStats> { throw MarketDataError.unavailable }
}

public struct PreviewMarketData: MarketDataSource {
    let base: any MarketDataSource
    public var isPreview: Bool { true }
    public init(base: any MarketDataSource) { self.base = base }
    public func mood() async throws -> Reading<[Int]> { try await base.mood() }
    public func vix() async throws -> Reading<[Double]> { try await base.vix() }
    public func volatility() async throws -> Reading<Double> { try await base.volatility() }
    public func perps() async throws -> Reading<PerpStats> {
        Reading(value: PerpStats(funding: ["SOL": 0.000042, "BTC": 0.000031, "ETH": -0.000012, "NVDA": 0.000051, "TSLA": -0.00002, "AAPL": 0.000008, "SPY": 0.000004],
                                 openInterest: 2_410_000, openInterestChange: 0.062, longShort: 1.84, liquidations: 38_200), at: Date(), label: "Preview")
    }
}

public struct RiskScore: Equatable, Sendable {
    public struct Driver: Equatable, Sendable { public let label: String; public let fraction: Double; public let value: String }
    public let score: Int
    public let drivers: [Driver]

    public static func of(_ p: Portfolio, prices: Prices, catalog c: Catalog, lend: [LendMarket] = []) -> RiskScore {
        let ps = p.positions.filter { $0.size > 0 }
        let lev = ps.isEmpty ? 0 : ps.reduce(0) { $0 + $1.leverage } / Double(ps.count)
        let dmin = ps.map { x in
            PerpMath.distance(side: x.side, mark: prices[x.symbol], liquidation: PerpMath.liquidation(side: x.side, size: x.size, entry: x.entry, margin: x.margin + x.funding, maintenance: c.asset(x.symbol)?.maintenance ?? 0.05))
        }.min() ?? 1
        let h = LendMath.health(p, prices, c, lend)
        let vals = p.holdings.filter { $0.value > 0 }.map { $0.value * prices[$0.key] }, hv = vals.reduce(0, +)
        let conc = hv > 0 ? (vals.max() ?? 0) / hv : 0
        let d = [
            Driver(label: "Leverage", fraction: min(1, lev / 20), value: String(format: "%.1fx", lev)),
            Driver(label: "To liquidation", fraction: 1 - min(1, dmin / 0.5), value: LiveRisk.percent(min(dmin, 9.99))),
            Driver(label: "Borrow health", fraction: h.map { 1 - min(1, max(0, ($0 - 1) / 3)) } ?? 0, value: h.map { String(format: "%.2f", $0) } ?? "None"),
            Driver(label: "Concentration", fraction: conc, value: "\(Int((conc * 100).rounded()))%"),
        ]
        let s = d[0].fraction * 25 + d[1].fraction * 35 + d[2].fraction * 25 + d[3].fraction * 15
        return RiskScore(score: Int(s.rounded()), drivers: d)
    }
}

public enum Breadth {
    public static func of(_ changes: [String: Double]) -> (up: Int, down: Int, sorted: [(String, Double)]) {
        let s = changes.sorted { $0.value > $1.value }
        let up = s.filter { $0.value >= 0 }.count
        return (up, s.count - up, s.map { ($0.key, $0.value) })
    }
}
