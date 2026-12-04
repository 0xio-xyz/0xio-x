import Foundation

public enum WorldError: Error, Equatable { case region, unavailable, notFound, http(Int), badResponse }

public enum WorldText {
    public static func clean(_ s: String) -> String {
        PredictName.clean(s).replacingOccurrences(of: " \u{2014} ", with: ": ").replacingOccurrences(of: " \u{2013} ", with: ": ").replacingOccurrences(of: " - ", with: ": ")
            .replacingOccurrences(of: "\u{2014}", with: " ").replacingOccurrences(of: "\u{2013}", with: " ").replacingOccurrences(of: "\u{00B7}", with: " ")
    }

    static let ticker = try! NSRegularExpression(pattern: "^[A-Z0-9][A-Z0-9._-]{0,79}$")
    public static func isTicker(_ s: String) -> Bool { ticker.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil }
}

private extension KeyedDecodingContainer {
    func loose<T: Decodable>(_ type: T.Type, _ key: Key) -> T? { (try? decodeIfPresent(type, forKey: key)) ?? nil }

    func number(_ key: Key) -> Double? {
        if let d = loose(Double.self, key) { return d.isFinite ? d : nil }
        if let s = loose(String.self, key), let d = Double(s), d.isFinite { return d }
        return nil
    }

    func units(_ key: Key) -> UInt64? {
        if let s = loose(String.self, key) { return UInt64(s) ?? Double(s).flatMap { $0 >= 0 && $0 < 1.8e19 ? UInt64($0) : nil } }
        if let n = loose(UInt64.self, key) { return n }
        return nil
    }
}

public struct WorldRules: Decodable, Sendable, Equatable {
    public enum Token: Sendable, Equatable { case text(String), time(Int64) }
    public let template: String
    public let tokens: [String: Token]

    enum Keys: String, CodingKey { case template, tokens }
    struct RawToken: Decodable {
        let type: String
        let text: String?
        let time: Int64?
        enum K: String, CodingKey { case type, value }
        init(from d: Decoder) throws {
            let c = try d.container(keyedBy: K.self)
            type = try c.decode(String.self, forKey: .type)
            text = try? c.decode(String.self, forKey: .value)
            time = try? c.decode(Int64.self, forKey: .value)
        }
    }

    public init(template: String, tokens: [String: Token]) { self.template = template; self.tokens = tokens }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        template = try c.decode(String.self, forKey: .template)
        let raw = c.loose([String: RawToken].self, .tokens) ?? [:]
        tokens = raw.compactMapValues { r in
            if r.type == "timestamp", let t = r.time { return .time(t) }
            return r.text.map(Token.text)
        }
    }

    public func text(_ date: (Int64) -> String) -> String {
        var out = template
        for (k, v) in tokens {
            let value: String = switch v {
            case .text(let s): s
            case .time(let t): date(t)
            }
            out = out.replacingOccurrences(of: "{" + k + "}", with: value)
        }
        return WorldText.clean(out)
    }
}

public struct WorldLedger: Decodable, Sendable, Equatable {
    public let marketLedger: String
    public let yesMint: String
    public let noMint: String
    public let isInitialized: Bool?
}

public struct WorldMarket: Decodable, Sendable, Equatable, Identifiable {
    public let ticker: String
    public let eventTicker: String
    public let title: String
    public let subtitle: String?
    public let yesSubTitle: String?
    public let noSubTitle: String?
    public let imageUrl: String?
    public let status: String
    public let result: String?
    public let openTime: Int64?
    public let closeTime: Int64?
    public let volume: Double?
    public let openInterest: Double?
    public let yesBid: Double?
    public let yesAsk: Double?
    public let noBid: Double?
    public let noAsk: Double?
    public let accounts: [String: WorldLedger]
    public let rulesPrimary: WorldRules?
    public let rulesSecondary: WorldRules?

    public var id: String { ticker }

    enum Keys: String, CodingKey {
        case ticker, eventTicker, title, subtitle, yesSubTitle, noSubTitle, imageUrl, status, result, openTime, closeTime, volume, openInterest
        case yesBid, yesAsk, noBid, noAsk, accounts, rulesPrimary, rulesSecondary
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        ticker = try c.decode(String.self, forKey: .ticker)
        eventTicker = try c.decode(String.self, forKey: .eventTicker)
        guard WorldText.isTicker(ticker), WorldText.isTicker(eventTicker) else { throw WorldError.badResponse }
        title = WorldText.clean(c.loose(String.self, .title) ?? "")
        subtitle = c.loose(String.self, .subtitle).map(WorldText.clean)
        yesSubTitle = c.loose(String.self, .yesSubTitle).map(WorldText.clean)
        noSubTitle = c.loose(String.self, .noSubTitle).map(WorldText.clean)
        imageUrl = c.loose(String.self, .imageUrl)
        status = c.loose(String.self, .status) ?? ""
        result = c.loose(String.self, .result)
        openTime = c.loose(Int64.self, .openTime)
        closeTime = c.loose(Int64.self, .closeTime)
        volume = c.number(.volume)
        openInterest = c.number(.openInterest)
        let p = { (k: Keys) in c.number(k).flatMap { (0...1).contains($0) ? $0 : nil } }
        yesBid = p(.yesBid); yesAsk = p(.yesAsk); noBid = p(.noBid); noAsk = p(.noAsk)
        accounts = (c.loose([String: WorldLedger].self, .accounts) ?? [:]).filter { PublicKey(base58: $0.key) != nil }
        rulesPrimary = c.loose(WorldRules.self, .rulesPrimary)
        rulesSecondary = c.loose(WorldRules.self, .rulesSecondary)
    }

    public var live: Bool { status == "active" }
    public var settled: Bool { status == "determined" || status == "finalized" }
    public var winner: Outcome? { result == "yes" ? .yes : result == "no" ? .no : nil }

    public var yesPrice: Double? { WorldPrice.yes(yesBid: yesBid, yesAsk: yesAsk, noBid: noBid, noAsk: noAsk) }

    public func ledger(_ settlement: String) -> WorldLedger? { accounts[settlement] }

    public var label: String {
        let t = title.trimmingCharacters(in: .whitespaces)
        return t.isEmpty ? (subtitle ?? ticker) : t
    }
}

public enum WorldPrice {
    static func mid(_ bid: Double?, _ ask: Double?) -> Double? {
        switch (bid, ask) {
        case let (b?, a?): (b + a) / 2
        case let (b?, nil): b
        case let (nil, a?): a
        default: nil
        }
    }

    public static func yes(yesBid: Double?, yesAsk: Double?, noBid: Double?, noAsk: Double?) -> Double? {
        if let y = mid(yesBid, yesAsk) { return min(1, max(0, y)) }
        if let n = mid(noBid, noAsk) { return min(1, max(0, 1 - n)) }
        return nil
    }
}

public struct WorldEvent: Decodable, Sendable, Equatable, Identifiable {
    public let ticker: String
    public let seriesTicker: String
    public let title: String
    public let subtitle: String?
    public let imageUrl: String?
    public let category: String?
    public let tags: [String]
    public let strikeDate: Int64?
    public let volume: Double?
    public let volume24h: Double?
    public let openInterest: Double?
    public let markets: [WorldMarket]

    public var id: String { ticker }

    enum Keys: String, CodingKey { case ticker, seriesTicker, title, subtitle, imageUrl, category, tags, strikeDate, volume, volume24h, openInterest, markets }

    struct Lossy: Decodable {
        let market: WorldMarket?
        init(from d: Decoder) throws { market = try? WorldMarket(from: d) }
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        ticker = try c.decode(String.self, forKey: .ticker)
        guard WorldText.isTicker(ticker) else { throw WorldError.badResponse }
        seriesTicker = c.loose(String.self, .seriesTicker) ?? ""
        title = WorldText.clean(c.loose(String.self, .title) ?? "")
        subtitle = c.loose(String.self, .subtitle).map(WorldText.clean)
        imageUrl = c.loose(String.self, .imageUrl)
        category = c.loose(String.self, .category)
        tags = c.loose([String].self, .tags) ?? []
        strikeDate = c.loose(Int64.self, .strikeDate)
        volume = c.number(.volume)
        volume24h = c.number(.volume24h)
        openInterest = c.number(.openInterest)
        let own = ticker
        markets = (c.loose([Lossy].self, .markets) ?? []).compactMap(\.market).filter { $0.eventTicker == own }
    }

    public var topic: PredictTopic { WorldTopic.of(category) }
    public var closeTime: Int64? { markets.compactMap(\.closeTime).min() ?? strikeDate }
    public var lead: WorldMarket? { markets.filter(\.live).max { ($0.yesPrice ?? 0) < ($1.yesPrice ?? 0) } ?? markets.first }
    public var live: Bool { markets.contains(where: \.live) }
}

public enum WorldTopic {
    public static func of(_ category: String?) -> PredictTopic {
        switch category {
        case "crypto": .crypto
        case "finance": .stocks
        case "sports": .sports
        case "economics": .news
        case "culture": .culture
        default: .other
        }
    }
}

public struct WorldEventsPage: Sendable, Equatable {
    public let events: [WorldEvent]
    public let cursor: Int?

    public static func parse(_ d: Data) throws -> WorldEventsPage {
        struct Raw: Decodable { let events: [WorldEvent.LossyEvent]; let cursor: Int? }
        guard let r = try? JSONDecoder().decode(Raw.self, from: d) else { throw WorldError.badResponse }
        return WorldEventsPage(events: r.events.compactMap(\.event), cursor: r.cursor)
    }
}

extension WorldEvent {
    struct LossyEvent: Decodable {
        let event: WorldEvent?
        init(from d: Decoder) throws { event = try? WorldEvent(from: d) }
    }
}

public struct WorldQuote: Decodable, Sendable, Equatable {
    public let ts: Int64?
    public let bid: Double?
    public let ask: Double?
    public let bidQty: Double?
    public let askQty: Double?
}

public struct WorldBook: Decodable, Sendable, Equatable {
    public let yesMint: String?
    public let noMint: String?
    public let status: String?
    public let yes: WorldQuote?
    public let no: WorldQuote?

    public var yesPrice: Double? { WorldPrice.yes(yesBid: yes?.bid, yesAsk: yes?.ask, noBid: no?.bid, noAsk: no?.ask) }

    public static func parse(_ d: Data) throws -> WorldBook {
        guard let b = try? JSONDecoder().decode(WorldBook.self, from: d) else { throw WorldError.badResponse }
        let ok = { (q: WorldQuote?) in [q?.bid, q?.ask].allSatisfy { $0.map { (0...1).contains($0) } ?? true } }
        guard ok(b.yes), ok(b.no) else { throw WorldError.badResponse }
        return b
    }
}

public struct WorldPoint: Sendable, Equatable {
    public let time: Int64
    public let yes: Double
}

public enum WorldHistory {
    public static func parse(_ d: Data) throws -> [WorldPoint] {
        struct P: Decodable { let ts: Int64; let percentage: Double? }
        struct Raw: Decodable { let points: [P] }
        guard let r = try? JSONDecoder().decode(Raw.self, from: d) else { throw WorldError.badResponse }
        return r.points.compactMap { p in p.percentage.flatMap { $0.isFinite && (0...1).contains($0) ? WorldPoint(time: p.ts, yes: $0) : nil } }.sorted { $0.time < $1.time }
    }

    public static func resolution(for seconds: Int64) -> Int64 { seconds <= 2 * 86_400 ? 900 : seconds <= 8 * 86_400 ? 3_600 : 4 * 3_600 }
}

public struct WorldPosition: Decodable, Sendable, Equatable, Identifiable {
    public let marketTicker: String
    public let eventTicker: String
    public let marketTitle: String
    public let shortTitle: String?
    public let imageUrl: String?
    public let side: Outcome
    public let outcomeMint: String
    public let size: UInt64
    public let avgEntryPrice: Double?
    public let markPrice: Double?
    public let marketValue: UInt64?
    public let unrealizedPnl: Double?
    public let status: String

    public var id: String { marketTicker + ":" + side.rawValue }

    enum Keys: String, CodingKey {
        case marketTicker, eventTicker, marketTitle, shortTitle, imageUrl, outcome, outcomeMint, size, avgEntryPrice, markPrice, marketValueUsd, unrealizedPnlUsd, status
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: Keys.self)
        marketTicker = try c.decode(String.self, forKey: .marketTicker)
        eventTicker = try c.decode(String.self, forKey: .eventTicker)
        guard WorldText.isTicker(marketTicker), WorldText.isTicker(eventTicker), let o = Outcome(rawValue: c.loose(String.self, .outcome) ?? ""),
              let mint = c.loose(String.self, .outcomeMint), PublicKey(base58: mint) != nil, let size = c.units(.size) else { throw WorldError.badResponse }
        marketTitle = WorldText.clean(c.loose(String.self, .marketTitle) ?? marketTicker)
        shortTitle = c.loose(String.self, .shortTitle)
        imageUrl = c.loose(String.self, .imageUrl)
        side = o
        outcomeMint = mint
        self.size = size
        avgEntryPrice = c.number(.avgEntryPrice)
        markPrice = c.number(.markPrice)
        marketValue = c.units(.marketValueUsd)
        unrealizedPnl = c.number(.unrealizedPnlUsd)
        status = c.loose(String.self, .status) ?? ""
    }

    public static func parse(_ d: Data) throws -> [WorldPosition] {
        struct Lossy: Decodable { let p: WorldPosition?; init(from d: Decoder) throws { p = try? WorldPosition(from: d) } }
        struct Raw: Decodable { let positions: [Lossy] }
        guard let r = try? JSONDecoder().decode(Raw.self, from: d) else { throw WorldError.badResponse }
        return r.positions.compactMap(\.p).filter { $0.size > 0 }
    }
}

public struct WorldSection: Sendable, Equatable, Identifiable {
    public let topic: PredictTopic
    public let events: [WorldEvent]
    public var id: String { "world-" + topic.rawValue }
}

public enum WorldBoard {
    public static func sections(_ events: [WorldEvent]) -> [WorldSection] {
        var seen = Set<String>()
        let all = events.filter { $0.live && !$0.markets.isEmpty && seen.insert($0.ticker).inserted }
        return PredictTopic.allCases.compactMap { t in
            let items = all.filter { $0.topic == t }.sorted { ($0.volume24h ?? 0, $0.volume ?? 0, $1.ticker) > ($1.volume24h ?? 0, $1.volume ?? 0, $0.ticker) }
            return items.isEmpty ? nil : WorldSection(topic: t, events: items)
        }
    }
}

public struct WorldRedeemRow: Sendable, Equatable {
    public let signature: String
    public let marketTicker: String
    public let title: String
    public let side: Outcome
    public let amount: UInt64
    public let time: Int64

    public static func parse(_ d: Data) throws -> [WorldRedeemRow] {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let rows = o["activity"] as? [[String: Any]] else { throw WorldError.badResponse }
        return rows.compactMap { r in
            guard r["kind"] as? String == "redeem", let sig = r["signature"] as? String, let t = r["marketTicker"] as? String, WorldText.isTicker(t),
                  let side = Outcome(rawValue: r["outcome"] as? String ?? ""), let amount = (r["totalUsd"] as? String).flatMap({ UInt64($0) }), amount > 0 else { return nil }
            let time = (r["blockTimestamp"] as? NSNumber)?.int64Value ?? 0
            return WorldRedeemRow(signature: sig, marketTicker: t, title: WorldText.clean(r["marketTitle"] as? String ?? t), side: side, amount: amount, time: time)
        }
    }
}
