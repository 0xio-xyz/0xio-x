import Foundation

public struct ReleaseMarketProvider: MarketProvider {
    public init() {}
    public func catalog() async throws -> Catalog { throw ProviderError.unavailable }
    public func portfolio(for scope: Scope, isNew: Bool) async throws -> Portfolio { .empty }
    public func practicePortfolio(for scope: Scope) async throws -> Portfolio { .empty }
    public func watchlist(for scope: Scope) async throws -> [String] { [] }
    public func history(for scope: Scope, range: HistoryRange) async throws -> [Double] { throw ProviderError.unavailable }
}

public struct TokenNames: Sendable {
    public let suite: String
    public init(suite: String = "") { self.suite = suite }

    var defaults: UserDefaults { suite.isEmpty ? .standard : UserDefaults(suiteName: suite) ?? .standard }
    static func key(_ network: String, _ mint: String) -> String { ["token-name", network, mint].joined(separator: ":") }

    public func name(_ network: String, mint: String) -> String? { defaults.string(forKey: Self.key(network, mint)) }
    public func save(_ name: String, network: String, mint: String) { defaults.set(name, forKey: Self.key(network, mint)) }
}

public struct LiveCatalog: Sendable {
    public let network: Network
    public let names: TokenNames

    public init(network: Network, names: TokenNames = TokenNames()) { self.network = network; self.names = names }

    public static func make(_ p: LivePrices, network: Network, names: [String: String]) -> Catalog? {
        var assets: [(Asset, Double)] = [], stables: [String: Double] = [:]
        for (s, q) in p.quotes {
            switch q.kind {
            case "stable": stables[s] = q.price
            case let k?:
                guard let kind = AssetKind(rawValue: k) else { continue }
                let a = Asset(symbol: s, name: names[s] ?? s, kind: kind, mint: q.mint, price: q.price, dayChange: q.change, quantityDigits: Asset.quantityDigits(price: q.price))
                assets.append((a, q.volume))
            default: continue
            }
        }
        guard !assets.isEmpty else { return nil }
        let ordered = assets.sorted { a, b in a.0.kind != b.0.kind ? a.0.kind == .stock : a.1 != b.1 ? a.1 > b.1 : a.0.symbol < b.0.symbol }.map(\.0)
        return Catalog(network: network, assets: ordered, stables: stables)
    }

    public func build(_ p: LivePrices, client: PricesClient) async throws -> Catalog {
        let wanted = p.quotes.compactMap { s, q in q.kind != "stable" ? q.mint.map { (s, $0) } : nil }
        var names: [String: String] = [:]
        for (s, mint) in wanted { if let n = self.names.name(network.id, mint: mint) { names[s] = n } }
        let missing = wanted.filter { names[$0.0] == nil }
        await withTaskGroup(of: (String, String, String?).self) { g in
            for (s, mint) in missing {
                g.addTask { (s, mint, (try? await client.variants(s))?.variants.first { $0.mint == mint }?.name) }
            }
            for await (s, mint, n) in g {
                guard let n = n?.trimmingCharacters(in: .whitespaces), !n.isEmpty, n.count <= 48 else { continue }
                names[s] = n
                self.names.save(n, network: network.id, mint: mint)
            }
        }
        guard let c = Self.make(p, network: network, names: names) else { throw ProviderError.unavailable }
        return c
    }
}
