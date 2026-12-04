import Foundation

public enum OddsSide: String, Codable, Sendable, CaseIterable, Hashable {
    case long, short, both
    public var label: String { rawValue.capitalized }
    public var sides: [Side] { switch self { case .long: [.long]; case .short: [.short]; case .both: [.long, .short] } }
}

public enum HomeTile: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case odds, flow, crowding, mood, stocks, volatility, breadth, funding, openInterest, risk
    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .odds: "Leverage odds"
        case .flow: "Money flow"
        case .crowding: "Crowding"
        case .mood: "Crypto mood"
        case .stocks: "Stocks mood"
        case .volatility: "BTC vol 30d"
        case .breadth: "Breadth"
        case .funding: "Funding"
        case .openInterest: "Open interest"
        case .risk: "Your risk"
        }
    }

    public var hasSettings: Bool { [.odds, .flow, .crowding].contains(self) }
    public static let hidden: Set<HomeTile> = []
    public static let standard: [HomeTile] = allCases.filter { !hidden.contains($0) }

    public static func known(_ raw: [String]) -> [HomeTile] {
        var out: [HomeTile] = []
        for r in raw { if let t = HomeTile(rawValue: r), !hidden.contains(t), !out.contains(t) { out.append(t) } }
        return out
    }
}

public enum HomeSection: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case total, positions, lend, happening, market
    public var id: String { rawValue }
    public var name: String { switch self { case .total: "Total"; case .positions: "Positions"; case .lend: "Lend"; case .happening: "Happening"; case .market: "Market" } }

    public static func filled(_ saved: [HomeSection]) -> [HomeSection] {
        var out = saved.filter { s in allCases.contains(s) }
        for x in allCases where !out.contains(x) {
            let prev = allCases.prefix { $0 != x }.last { out.contains($0) }
            out.insert(x, at: prev.flatMap { out.firstIndex(of: $0) }.map { $0 + 1 } ?? 0)
        }
        return out
    }

    public static func merge(_ visible: [HomeSection], into all: [HomeSection]) -> [HomeSection] {
        let shown = Set(visible)
        var it = visible.makeIterator()
        return all.map { shown.contains($0) ? (it.next() ?? $0) : $0 }
    }
}

public enum PositionSort: String, Codable, Sendable, CaseIterable, Hashable {
    case risk, manual, size, pnl
    public var label: String { switch self { case .risk: "Risk"; case .manual: "Manual"; case .size: "Size"; case .pnl: "P&L" } }
}

public struct PositionRank: Sendable, Hashable {
    public let id: String
    public let odds: Double?
    public let distance: Double
    public let size: Double
    public let pnl: Double
    public let red: Bool
    public init(id: String, odds: Double?, distance: Double, size: Double, pnl: Double, red: Bool) {
        self.id = id; self.odds = odds; self.distance = distance; self.size = size; self.pnl = pnl; self.red = red
    }

    public static func order(_ rows: [PositionRank], sort: PositionSort, manual: [String], pin: Bool) -> [String] {
        let s: [PositionRank]
        switch sort {
        case .risk:
            s = rows.sorted { a, b in
                switch (a.odds, b.odds) {
                case let (x?, y?): x != y ? x > y : a.distance < b.distance
                case (.some, nil): true
                case (nil, .some): false
                default: a.distance < b.distance
                }
            }
        case .size: s = rows.sorted { $0.size > $1.size }
        case .pnl: s = rows.sorted { $0.pnl > $1.pnl }
        case .manual:
            func at(_ id: String) -> Int { manual.firstIndex(of: id) ?? Int.max }
            s = rows.enumerated().sorted { at($0.element.id) != at($1.element.id) ? at($0.element.id) < at($1.element.id) : $0.offset < $1.offset }.map(\.element)
        }
        guard pin else { return s.map(\.id) }
        return (s.filter(\.red) + s.filter { !$0.red }).map(\.id)
    }
}

public struct OddsFollow: Codable, Sendable, Hashable, Identifiable {
    public let asset: String
    public let leverage: Int
    public let side: Side
    public init(asset: String, leverage: Int, side: Side) { self.asset = asset; self.leverage = leverage; self.side = side }
    public var id: String { "\(asset):\(leverage):\(side.rawValue)" }
    public var label: String { "\(asset) \(leverage)x \(side.rawValue)" }
}

public enum IslandKind: String, Codable, Sendable, CaseIterable, Hashable, Identifiable {
    case off, odds, flow, crowding, mood, stocks
    public var id: String { rawValue }

    public var name: String {
        switch self {
        case .off: "Off"
        case .odds: "Leverage odds"
        case .flow: "Money flow"
        case .crowding: "Crowding"
        case .mood: "Crypto mood"
        case .stocks: "Stocks mood"
        }
    }
}

public struct IslandChoice: Codable, Sendable, Hashable {
    public var kind: IslandKind = .off
    public var odds = OddsFollow(asset: "SOL", leverage: 20, side: .long)
    public var flowWindow: FlowWindow = .h1
    public var flowScope: FlowScope = .all
    public var crowdAsset = "SOL"

    public static let flowScopes: [FlowScope] = [.all, .stocks]

    public init(kind: IslandKind = .off) { self.kind = kind }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let z = IslandChoice()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? def }
        kind = v(.kind, z.kind); odds = v(.odds, z.odds); flowWindow = v(.flowWindow, z.flowWindow); flowScope = v(.flowScope, z.flowScope); crowdAsset = v(.crowdAsset, z.crowdAsset)
    }

    public var follow: OddsFollow? { kind == .odds ? odds : nil }
}

public struct SignalSettings: Codable, Sendable, Hashable {
    public var tiles: [HomeTile] = HomeTile.standard
    public var oddsAsset = "SOL"
    public var oddsLeverage = 20
    public var oddsSide: OddsSide = .both
    public var flowWindow: FlowWindow = .h1
    public var flowScope: FlowScope = .all
    public var flowRows = 7
    public var crowdAssets = ["BTC", "ETH", "SOL"]
    public var follows: [OddsFollow] = []
    public var redNumber = 10
    public var redIsland = 25
    public var spikeAlerts = true
    public var spikeUSD = FlowMath.spikeUSD
    public var flipAlerts = true
    public var sections = HomeSection.allCases
    public var positionSort: PositionSort = .risk
    public var positionOrder: [String] = []
    public var pinRed = true
    public var moodDays = 30
    public var island = IslandChoice()
    public var layout = 2

    public init() {}

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let z = SignalSettings()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { ((try? c.decodeIfPresent(T.self, forKey: k)) ?? nil) ?? def }
        tiles = (try? c.decodeIfPresent([String].self, forKey: .tiles)).flatMap { $0 }.map(HomeTile.known) ?? z.tiles; oddsAsset = v(.oddsAsset, z.oddsAsset); oddsLeverage = v(.oddsLeverage, z.oddsLeverage); oddsSide = v(.oddsSide, z.oddsSide)
        flowWindow = v(.flowWindow, z.flowWindow); flowScope = v(.flowScope, z.flowScope); flowRows = v(.flowRows, z.flowRows); crowdAssets = v(.crowdAssets, z.crowdAssets)
        follows = v(.follows, z.follows); redNumber = v(.redNumber, z.redNumber); redIsland = v(.redIsland, z.redIsland)
        spikeAlerts = v(.spikeAlerts, z.spikeAlerts); spikeUSD = v(.spikeUSD, z.spikeUSD); flipAlerts = v(.flipAlerts, z.flipAlerts)
        sections = v(.sections, z.sections); positionSort = v(.positionSort, z.positionSort); positionOrder = v(.positionOrder, z.positionOrder)
        pinRed = v(.pinRed, z.pinRed); moodDays = v(.moodDays, z.moodDays)
        sections = HomeSection.filled(sections)
        if v(.layout, 1) < 2, c.contains(.tiles), !tiles.contains(.stocks) { tiles.insert(.stocks, at: tiles.firstIndex(of: .mood).map { $0 + 1 } ?? tiles.count) }
        island = v(.island, follows.first.map { f in var i = IslandChoice(kind: .odds); i.odds = f; return i } ?? z.island)
    }

    public var thresholds: OddsThresholds { OddsThresholds(redNumber: Double(redNumber) / 100, redIsland: Double(redIsland) / 100) }

    public mutating func stepRed(_ by: Int) { redNumber = max(5, min(redIsland - 5, redNumber + by)) }
    public mutating func stepIsland(_ by: Int) { redIsland = max(redNumber + 5, min(50, redIsland + by)) }
    public mutating func stepRows(_ by: Int) { flowRows = max(3, min(8, flowRows + by)) }

    public mutating func toggleCrowd(_ a: String) {
        if let i = crowdAssets.firstIndex(of: a) { if crowdAssets.count > 1 { crowdAssets.remove(at: i) } } else { crowdAssets.append(a) }
    }

    public mutating func follow(_ f: OddsFollow) { if !follows.contains(f), follows.count < Self.maxFollows { follows.append(f) } }
    public mutating func unfollow(_ f: OddsFollow) { follows.removeAll { $0 == f } }

    public mutating func remove(_ t: HomeTile) { tiles.removeAll { $0 == t } }
    public mutating func add(_ t: HomeTile) { if !tiles.contains(t) { tiles.append(t) } }
    public mutating func move(_ t: HomeTile, before target: HomeTile) {
        guard t != target, let i = tiles.firstIndex(of: t) else { return }
        tiles.remove(at: i)
        tiles.insert(t, at: tiles.firstIndex(of: target) ?? tiles.count)
    }
    public var missing: [HomeTile] { HomeTile.standard.filter { !tiles.contains($0) } }

    public static let maxFollows = 4
    public static let followable: [OddsFollow] = SignalChannel.assets.flatMap { a in OddsMath.leverages.flatMap { l in [Side.long, .short].map { OddsFollow(asset: a, leverage: l, side: $0) } } }
}

public struct SignalStore: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }

    var defaults: UserDefaults? { suite.isEmpty ? nil : UserDefaults(suiteName: suite) }

    public static func key(_ s: Scope) -> String { s.key("signals") }
    public static let activeKey = "signals:active"

    public func load(_ s: Scope) -> SignalSettings {
        guard let d = defaults?.data(forKey: Self.key(s)), let v = try? JSONDecoder().decode(SignalSettings.self, from: d) else { return SignalSettings() }
        return v
    }

    public func save(_ v: SignalSettings, _ s: Scope) {
        guard let d = try? JSONEncoder().encode(v) else { return }
        defaults?.set(d, forKey: Self.key(s))
    }

    public func setActive(_ s: Scope?) {
        guard let s, let d = try? JSONEncoder().encode(s) else { defaults?.removeObject(forKey: Self.activeKey); return }
        defaults?.set(d, forKey: Self.activeKey)
    }

    public func active() -> Scope? { defaults?.data(forKey: Self.activeKey).flatMap { try? JSONDecoder().decode(Scope.self, from: $0) } }

    public func activeSettings() -> SignalSettings { active().map(load) ?? SignalSettings() }
}

public struct SignalSnapshot: Codable, Sendable, Hashable {
    public var network: String
    public var odds: OddsBoard?
    public var flow: FlowBoard?
    public var crowding: CrowdingBoard?
    public var mood: MoodBoard?
    public init(network: String, odds: OddsBoard? = nil, flow: FlowBoard? = nil, crowding: CrowdingBoard? = nil, mood: MoodBoard? = nil) {
        self.network = network; self.odds = odds; self.flow = flow; self.crowding = crowding; self.mood = mood
    }
}

public struct SignalCache: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }
    var defaults: UserDefaults? { suite.isEmpty ? nil : UserDefaults(suiteName: suite) }
    public static func key(_ network: String) -> String { "signals:" + network }

    public func load(_ network: String) -> SignalSnapshot? {
        guard let d = defaults?.data(forKey: Self.key(network)), let s = try? JSONDecoder().decode(SignalSnapshot.self, from: d), s.network == network else { return nil }
        return s
    }

    public func save(_ s: SignalSnapshot) {
        guard let d = try? JSONEncoder().encode(s) else { return }
        defaults?.set(d, forKey: Self.key(s.network))
    }
}
