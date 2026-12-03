import Foundation

public struct OddsState: Codable, Hashable, Sendable {
    public struct Side: Codable, Hashable, Sendable {
        public let odds: Double
        public let level: String
        public let liq: Double
        public let away: Double
        public init(odds: Double, level: String, liq: Double, away: Double) { self.odds = odds; self.level = level; self.liq = liq; self.away = away }
    }
    public let price: Double
    public let sigma: Double
    public let funding8h: Double
    public let long: Side
    public let short: Side
    public let asOf: Int

    public init(price: Double, sigma: Double, funding8h: Double, long: Side, short: Side, asOf: Int) {
        self.price = price; self.sigma = sigma; self.funding8h = funding8h; self.long = long; self.short = short; self.asOf = asOf
    }

    public func side(_ s: XKit.Side) -> Side { s == .long ? long : short }

    public func result(leverage: Int, side s: XKit.Side, thresholds t: OddsThresholds) -> OddsResult? {
        OddsMath.preset(price: price, leverage: Double(leverage), side: s, sigma: sigma, funding8hPct: funding8h, thresholds: t)
    }

    public static func of(_ a: OddsAsset, leverage: Int, asOf: Int, thresholds t: OddsThresholds = .standard) -> OddsState? {
        guard let sg = a.sigmaDaily, let l = a.result(leverage: leverage, side: .long, thresholds: t), let s = a.result(leverage: leverage, side: .short, thresholds: t) else { return nil }
        let side = { (r: OddsResult) in Side(odds: r.odds, level: r.level.rawValue, liq: r.liq, away: r.away) }
        return OddsState(price: a.price, sigma: sg, funding8h: a.funding8hPct ?? 0, long: side(l), short: side(s), asOf: asOf)
    }
}

public struct CrowdingState: Codable, Hashable, Sendable {
    public let score: Int
    public let read: String
    public let label: String
    public let oiChange24h: Double?
    public let funding8h: Double?
    public let priceChange24h: Double?
    public let asOf: Int

    public init(score: Int, read: String, label: String, oiChange24h: Double?, funding8h: Double?, priceChange24h: Double?, asOf: Int) {
        self.score = score; self.read = read; self.label = label; self.oiChange24h = oiChange24h; self.funding8h = funding8h; self.priceChange24h = priceChange24h; self.asOf = asOf
    }

    public init(_ c: Crowd, asOf: Int) {
        self.init(score: c.score, read: c.read, label: c.label, oiChange24h: c.oiChange24hPct, funding8h: c.funding8hPct, priceChange24h: c.priceChange24hPct, asOf: asOf)
    }

    public var leverageLed: Bool { read != "spot" }
}

public struct FlowState: Codable, Hashable, Sendable {
    public let symbol: String
    public let mint: String
    public let kind: String
    public let direction: String
    public let spike: Bool
    public let netM15: Double
    public let netH1: Double
    public let buyH1: Double
    public let sellH1: Double
    public let totalNetH1: Double
    public let asOf: Int

    public init(symbol: String, mint: String, kind: String, direction: String, spike: Bool, netM15: Double, netH1: Double, buyH1: Double, sellH1: Double, totalNetH1: Double, asOf: Int) {
        self.symbol = symbol; self.mint = mint; self.kind = kind; self.direction = direction; self.spike = spike
        self.netM15 = netM15; self.netH1 = netH1; self.buyH1 = buyH1; self.sellH1 = sellH1; self.totalNetH1 = totalNetH1; self.asOf = asOf
    }

    public static func of(_ b: FlowBoard) -> FlowState? {
        guard let r = b.lead else { return nil }
        let dir = r.spike ?? (r.net.m15 >= 0 ? "in" : "out")
        return FlowState(symbol: r.symbol, mint: r.mint, kind: r.kind, direction: dir, spike: r.spike != nil, netM15: r.net.m15, netH1: r.net.h1,
                         buyH1: r.buy.h1, sellH1: r.sell.h1, totalNetH1: b.netH1, asOf: b.asOfSeconds)
    }
}

public struct ReadingState: Codable, Hashable, Sendable {
    public let value: String
    public let title: String
    public let line: String
    public let score: Double?
    public let down: Bool
    public let asOf: Int

    public init(value: String, title: String, line: String, score: Double? = nil, down: Bool = false, asOf: Int) {
        self.value = value; self.title = title; self.line = line; self.score = score; self.down = down; self.asOf = asOf
    }

    public static func flow(_ b: FlowBoard, window w: FlowWindow, scope: FlowScope) -> ReadingState {
        let t = b.total(scope, w), p = FlowMath.phrase(t, amount: String(FlowMath.short(abs(t)).dropFirst()), "in " + w.label)
        return ReadingState(value: FlowMath.short(t), title: p.value + " " + p.label, line: scope == .stocks ? "Tokenized stocks" : "All Solana tokens", down: t < 0, asOf: b.asOfSeconds)
    }

    public static func mood(_ b: MoodBoard) -> ReadingState? {
        guard let x = b.value else { return nil }
        return ReadingState(value: String(x), title: "Crypto mood \(x), " + MoodMath.word(x).lowercased(), line: "Fear and greed, 0 to 100", score: Double(x), asOf: Int(SignalTime.date(b.asOf)?.timeIntervalSince1970 ?? 0))
    }

    public static func stocks(_ m: StocksMood, asOf: Int) -> ReadingState {
        ReadingState(value: String(m.score), title: "Stocks mood \(m.score), " + m.word.lowercased(), line: "Tokenized stocks in the app, 24h", score: Double(m.score), asOf: asOf)
    }
}

public enum SignalChannel {
    public static let assets = ["BTC", "ETH", "SOL"]
    public static func odds(_ asset: String, _ leverage: Int) -> String { "odds:\(asset):\(leverage)" }
    public static func crowding(_ asset: String) -> String { "crowding:" + asset }
    public static let flow = "flow:solana"
    public static var all: [String] {
        assets.flatMap { a in OddsMath.leverages.map { odds(a, $0) } } + assets.map(crowding) + [flow]
    }
}

#if canImport(ActivityKit) && os(iOS)
import ActivityKit

public struct OddsActivity: ActivityAttributes {
    public typealias ContentState = OddsState
    public let asset: String
    public let leverage: Int
    public let side: String
    public init(asset: String, leverage: Int, side: String) { self.asset = asset; self.leverage = leverage; self.side = side }
}

public struct CrowdingActivity: ActivityAttributes {
    public typealias ContentState = CrowdingState
    public let asset: String
    public init(asset: String) { self.asset = asset }
}

public struct ReadingActivity: ActivityAttributes {
    public typealias ContentState = ReadingState
    public let kind: String
    public let option: String
    public init(kind: String, option: String) { self.kind = kind; self.option = option }
}

public struct FlowActivity: ActivityAttributes {
    public typealias ContentState = FlowState
    public let network: String
    public init(network: String) { self.network = network }
}
#endif
