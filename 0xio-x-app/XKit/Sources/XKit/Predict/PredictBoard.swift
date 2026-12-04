import CryptoKit
import Foundation

public enum PredictTopic: String, Sendable, CaseIterable, Identifiable {
    case crypto = "Crypto", stocks = "Stocks", sports = "Sports", news = "News", culture = "Culture", tech = "Tech", other = "Other"

    public var id: String { rawValue }

    static let rules: [(PredictTopic, [String])] = [
        (.crypto, ["SOL", "BTC", "ETH", "JUP", "BONK", "WIF", "JTO", "PYTH", "RAY", "XRP", "DOGE", "HYPE", "SUI", "BNB", "ADA", "AVAX", "LINK", "PENGU", "BITCOIN", "ETHEREUM", "SOLANA", "DOGECOIN", "CRYPTO", "MEMECOIN", "STABLECOIN", "AIRDROP", "ALTCOIN", "HALVING"]),
        (.stocks, ["NVDA", "TSLA", "AAPL", "MSFT", "AMZN", "GOOGL", "META", "SPY", "QQQ", "COIN", "MSTR", "HOOD", "STOCK", "STOCKS", "SHARES", "NASDAQ", "NYSE", "SP500", "DOW", "EARNINGS", "IPO"]),
        (.sports, ["SCORE", "SCORES", "GOAL", "GOALS", "MATCH", "CUP", "LEAGUE", "FINAL", "FINALS", "TOURNAMENT", "CHAMPIONS", "CHAMPIONSHIP", "NBA", "NFL", "MLB", "NHL", "UFC", "F1", "FIFA", "UEFA", "OLYMPICS", "GRAND", "PRIX", "VS", "KNOCKOUT", "MVP"]),
        (.news, ["ELECTION", "ELECTED", "PRESIDENT", "MINISTER", "VOTE", "VOTES", "SENATE", "CONGRESS", "PARLIAMENT", "TRUMP", "WAR", "CEASEFIRE", "TARIFF", "TARIFFS", "FED", "INFLATION", "RECESSION", "GDP", "COURT", "NATO", "POPE", "SANCTIONS"]),
        (.culture, ["YOUTUBE", "SUBSCRIBERS", "FOLLOWERS", "TIKTOK", "TWITCH", "INSTAGRAM", "STREAM", "STREAMER", "VIEWS", "VIRAL", "CREATOR", "MOVIE", "FILM", "ALBUM", "SONG", "SPOTIFY", "NETFLIX", "OSCAR", "OSCARS", "GRAMMY", "GRAMMYS", "MRBEAST", "TWEET", "PODCAST"]),
        (.tech, ["HACK", "HACKED", "EXPLOIT", "EXPLOITED", "OUTAGE", "BUG", "AI", "AGI", "GPT", "OPENAI", "ANTHROPIC", "IPHONE", "ANDROID", "APP", "RELEASE", "LAUNCH", "MAINNET", "TESTNET", "UPGRADE", "PROTOCOL", "CHIP", "ROBOT"]),
    ]

    public static func words(_ name: String) -> [String] {
        name.uppercased().split(whereSeparator: { c in !c.unicodeScalars.allSatisfy { ("A"..."Z").contains($0) || ("0"..."9").contains($0) } }).map(String.init)
    }

    public static func of(_ name: String) -> PredictTopic {
        let w = words(name)
        for (topic, keys) in rules where w.contains(where: keys.contains) { return topic }
        return .other
    }

    public static func ticker(_ name: String) -> String? {
        let w = words(name)
        for (_, keys) in rules.prefix(2) { for x in w where keys.contains(x) && x.count <= 5 { return x } }
        return nil
    }

    public var priced: Bool { self == .crypto || self == .stocks }
}

public enum PredictName {
    static let hidden: Set<UInt32> = Set(0x200B...0x200F).union(0x202A...0x202E).union(0x2060...0x2064).union(0x2066...0x2069).union([0xFEFF, 0x00AD])

    public static func clean(_ s: String) -> String {
        var u = String.UnicodeScalarView()
        u.append(contentsOf: s.unicodeScalars.filter { !hidden.contains($0.value) && !($0.properties.generalCategory == .control) })
        return String(u).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

public enum PredictTarget {
    public static func stated(_ name: String) -> Double? {
        guard let r = name.range(of: #"\$[0-9][0-9,]*(\.[0-9]+)?"#, options: .regularExpression) else { return nil }
        return Double(name[r].dropFirst().replacingOccurrences(of: ",", with: ""))
    }
}

public enum PredictPhase: Int, Sendable, Comparable {
    case live, awaiting, settled
    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }
}

public extension ChainMarket {
    var title: String { PredictName.clean(name) }
    var topic: PredictTopic { PredictTopic.of(title) }
    var listed: Bool { resolved || lZero > 0 }

    func phase(at now: Int64) -> PredictPhase { resolved ? .settled : endTS > now ? .live : .awaiting }

    var lastPrice: Double {
        let lOld = PMAMM.dynamicL(lZero, timeLeft: Double(endTS - lastAccrualTS))
        guard lOld > 0 else { return Double(initialPriceBps) / 10_000 }
        return PMAMM.price(x: reserveYes, y: reserveNo, L: lOld)
    }

    func chance(at now: Int64) -> Double { endTS > now && lZero > 0 ? price(at: now) : lastPrice }
    func waitingDays(at now: Int64) -> Int { max(0, Int((now - endTS) / 86400)) }
}

public struct PredictCover: Sendable, Equatable {
    public enum Role: Character, Sendable { case field = ".", main = "m", inner = "i", dot = "d" }
    public struct HSL: Sendable, Equatable { public let h: Double, s: Double, l: Double }

    public let hue: Double
    public let hue2: Double
    public let kind: Int
    public let cx: Double
    public let cy: Double
    public let radius: Double
    public let dx: Double
    public let angle: Double

    public static let rows = 15

    static func allowed(_ i: Int) -> Int { i < 30 ? i : i < 210 ? i + 40 : i + 120 }

    public init(seed: String) {
        let b = Array(SHA256.hash(data: Data(seed.utf8)))
        let i1 = ((Int(b[0]) << 8) | Int(b[1])) % 240, i2 = (i1 + 100 + Int(b[2]) % 40) % 240
        hue = Double(Self.allowed(i1))
        hue2 = Double(Self.allowed(i2))
        kind = Int(b[3]) % 4
        cx = Double(Int(b[4]) % 3 - 1) * 0.5
        cy = Double(Int(b[5]) % 5 - 2) * 0.6
        radius = 2.2 + Double(Int(b[6]) % 3) * 0.45
        dx = 1.1 + Double(Int(b[7]) % 2) * 0.3
        angle = Double(b[8]) / 255 * 2 * Double.pi
    }

    public var ground: HSL { HSL(h: hue, s: 0.28, l: 0.095) }
    public var field: HSL { HSL(h: hue, s: 0.22, l: 0.22) }
    public var main: HSL { HSL(h: hue, s: 0.55, l: 0.5) }
    public var inner: HSL { HSL(h: hue2, s: 0.5, l: 0.46) }
    public var dot: HSL { HSL(h: hue2, s: 0.62, l: 0.56) }

    public func color(_ r: Role) -> HSL {
        switch r {
        case .field: field
        case .main: main
        case .inner: inner
        case .dot: dot
        }
    }

    public static func columns(width: Double, height: Double) -> Int {
        let v = Geo.length(width) / (Geo.length(height) / Double(rows))
        return v.isFinite ? max(rows, min(1024, Int(v.rounded()))) : rows
    }

    public func role(column c: Int, row r: Int, columns: Int) -> Role {
        let ox = columns > Self.rows ? Double(columns - 9) : 7, ccx = ox + cx, ccy = 7 + cy
        let x = Double(c), y = Double(r)
        func inside(_ px: Double, _ py: Double, _ rad: Double, ring: Bool) -> Bool {
            let d = ((x - px) * (x - px) + (y - py) * (y - py)).squareRoot()
            return ring ? abs(d - rad) < 0.62 : d <= rad + 0.25
        }
        var role = Role.field
        switch kind {
        case 0: if inside(ccx, ccy, radius, ring: true) { role = .main }
        case 1: if inside(ccx, ccy, radius - 0.4, ring: false) { role = .main }
        case 2:
            if inside(ccx, ccy, radius + 0.3, ring: true) { role = .main }
            if inside(ccx, ccy, 0.9, ring: false) { role = .inner }
        default:
            if inside(ccx - dx, ccy, 1.9, ring: true) { role = .main }
            if inside(ccx + dx, ccy, 1.9, ring: true) { role = .inner }
        }
        let sx = ccx + (radius + 1.6) * cos(angle), sy = ccy + (radius + 1.6) * sin(angle)
        if ((x - sx) * (x - sx) + (y - sy) * (y - sy)).squareRoot() <= 0.75 { role = .dot }
        return role
    }

    public func roles(columns: Int) -> [[Role]] {
        (0..<Self.rows).map { r in (0..<columns).map { c in role(column: c, row: r, columns: columns) } }
    }
}

public struct PredictSection: Sendable, Equatable, Identifiable {
    public let topic: PredictTopic
    public let items: [PredictListed]
    public let live: Int
    public let waiting: Int
    public let settled: Int
    public var id: String { topic.rawValue }

    public var status: String {
        var parts: [String] = []
        if live > 0 { parts.append("\(live) live") }
        if waiting > 0 { parts.append("\(waiting) waiting") }
        if settled > 0 { parts.append("\(settled) settled") }
        return parts.joined(separator: "  ")
    }
}

public struct PredictBoard: Sendable, Equatable {
    public let hero: PredictListed?
    public let sections: [PredictSection]
    public let awaiting: [PredictListed]
    public let count: Int
    public let lastEnded: Int64?

    public static func order(_ a: PredictListed, _ b: PredictListed, at now: Int64) -> Bool {
        let pa = a.market.phase(at: now), pb = b.market.phase(at: now)
        if pa != pb { return pa < pb }
        if a.market.endTS != b.market.endTS { return pa == .live ? a.market.endTS < b.market.endTS : a.market.endTS > b.market.endTS }
        return a.id < b.id
    }

    public static func make(_ listed: [PredictListed], at now: Int64) -> PredictBoard {
        var seen = Set<String>()
        let all = listed.filter { $0.market.listed && seen.insert($0.id).inserted }.sorted { order($0, $1, at: now) }
        let hero = all.first { $0.market.phase(at: now) == .live }
        let sections = PredictTopic.allCases.compactMap { t -> PredictSection? in
            let items = all.filter { $0.market.topic == t && $0.id != hero?.id }
            guard !items.isEmpty else { return nil }
            let n = { (p: PredictPhase) in items.filter { $0.market.phase(at: now) == p }.count }
            return PredictSection(topic: t, items: items, live: n(.live), waiting: n(.awaiting), settled: n(.settled))
        }
        let ended = all.filter { $0.market.phase(at: now) != .live }.map(\.market.endTS).max()
        return PredictBoard(hero: hero, sections: sections, awaiting: all.filter { $0.market.phase(at: now) == .awaiting }, count: all.count, lastEnded: ended)
    }
}
