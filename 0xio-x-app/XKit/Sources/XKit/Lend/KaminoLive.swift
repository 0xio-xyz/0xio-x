import Foundation

public struct KaminoMarketConfig: Codable, Sendable, Equatable {
    public let address: String
    public let name: String?
    public let reserves: [String]
    public init(address: String, name: String? = nil, reserves: [String]) { self.address = address; self.name = name; self.reserves = reserves }
}

public struct KaminoConfig: Codable, Sendable, Equatable {
    public let network: String
    public let program: String
    public let referrer: String
    public let markets: [KaminoMarketConfig]
    public let blocked: Bool

    public init(network: String, program: String, referrer: String, markets: [KaminoMarketConfig], blocked: Bool = false) {
        self.network = network; self.program = program; self.referrer = referrer; self.markets = markets; self.blocked = blocked
    }

    public var isValid: Bool {
        program == KaminoProgram.id.base58 && !network.isEmpty && (referrer.isEmpty || PublicKey(base58: referrer) != nil) && !markets.isEmpty && markets.count <= 8
            && Set(markets.map(\.address)).count == markets.count
            && markets.allSatisfy { m in PublicKey(base58: m.address) != nil && (m.name?.count ?? 0) <= 32 && !m.reserves.isEmpty && m.reserves.count <= 64 && m.reserves.allSatisfy { PublicKey(base58: $0) != nil } }
    }

    public var referrerKey: PublicKey? { PublicKey(base58: referrer) }

    public static func parse(_ d: Data, network: String) throws -> KaminoConfig {
        guard let c = try? JSONDecoder().decode(KaminoConfig.self, from: d), c.network == network, c.isValid else { throw PredictConfigError.invalid }
        return c
    }

    public static func resolve(fetched: KaminoConfig?, lastGood: KaminoConfig?, network: String) throws -> KaminoConfig {
        if let f = fetched, f.network == network, f.isValid { return f }
        if let g = lastGood, g.network == network, g.isValid { return g }
        throw PredictConfigError.unavailable
    }
}

public struct KaminoConfigStore: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }
    public static func key(_ network: String) -> String { "lend-config:" + network }
    var defaults: UserDefaults? { suite.isEmpty ? .standard : UserDefaults(suiteName: suite) }

    public func load(_ network: String) -> KaminoConfig? {
        guard let d = defaults?.data(forKey: Self.key(network)), let c = try? JSONDecoder().decode(KaminoConfig.self, from: d), c.network == network, c.isValid else { return nil }
        return c
    }

    public func save(_ c: KaminoConfig) {
        guard c.isValid, let d = try? JSONEncoder().encode(c) else { return }
        defaults?.set(d, forKey: Self.key(c.network))
    }
}

public struct KaminoMarketSnapshot: Sendable, Equatable {
    public let name: String
    public let state: KaminoChainState
    public let order: [PublicKey]
    public let prices: [PublicKey: Double]

    public init(name: String, state: KaminoChainState, order: [PublicKey], prices: [PublicKey: Double]) {
        self.name = name; self.state = state; self.order = order; self.prices = prices
    }

    public var address: PublicKey { state.market.address }
    public var reserves: [KaminoReserve] { order.compactMap { state.reserves[$0] } }
    public var position: KaminoPosition { KaminoPosition(state.obligation, reserves: state.reserves, prices: prices) }
}

// Every market keeps its own obligation: capacity, health after, the same asset rule and transactions use the reserve's own market.
public struct KaminoSnapshot: Sendable, Equatable {
    public let scope: Scope
    public let markets: [KaminoMarketSnapshot]
    public let wallet: [PublicKey: UInt64]
    public let sol: UInt64

    public init(scope: Scope, markets: [KaminoMarketSnapshot], wallet: [PublicKey: UInt64], sol: UInt64) {
        self.scope = scope; self.markets = markets; self.wallet = wallet; self.sol = sol
    }

    public init(scope: Scope, state: KaminoChainState, order: [PublicKey], prices: [PublicKey: Double], wallet: [PublicKey: UInt64], sol: UInt64) {
        self.init(scope: scope, markets: [KaminoMarketSnapshot(name: "Main", state: state, order: order, prices: prices)], wallet: wallet, sol: sol)
    }

    public var reserves: [KaminoReserve] { markets.flatMap(\.reserves) }
    public var byAddress: [PublicKey: KaminoReserve] { markets.reduce(into: [:]) { $0.merge($1.state.reserves) { a, _ in a } } }
    public var position: KaminoPosition { .combined(markets.map(\.position)) }
    public var rent: SolanaRent? { markets.first?.state.rent }

    public func market(_ reserve: PublicKey) -> KaminoMarketSnapshot? { markets.first { $0.state.reserves[reserve] != nil } }
    public func position(_ reserve: PublicKey) -> KaminoPosition { market(reserve)?.position ?? .empty }
    public func price(_ r: PublicKey) -> Double { market(r).flatMap { $0.prices[r] ?? $0.state.reserves[r]?.marketPrice } ?? 0 }

    public func label(_ r: KaminoReserve) -> String {
        guard markets.count > 1, let m = market(r.address), !m.name.isEmpty,
              markets.contains(where: { $0.address != m.address && $0.reserves.contains { $0.name == r.name } }) else { return r.name }
        return r.name + " (" + m.name + ")"
    }

    public func walletAmount(_ r: KaminoReserve, keepLamports: UInt64) -> Double {
        if r.mint == KaminoProgram.wrappedSOL { return Double(sol > keepLamports ? sol - keepLamports : 0) / r.scale }
        return Double(wallet[r.address] ?? 0) / r.scale
    }
}

public protocol KaminoChainSource: Sendable {
    func config(_ network: String) async throws -> KaminoConfig
    func owned(_ network: String, _ keys: [PublicKey]) async throws -> [(owner: PublicKey, data: [UInt8])?]
    func balance(_ network: String, _ address: String) async throws -> UInt64
    func blockhash(_ network: String) async throws -> PublicKey
    func simulate(_ network: String, _ tx: [UInt8]) async throws -> String?
    func send(_ network: String, _ tx: [UInt8]) async throws -> String
    func status(_ network: String, _ signature: String) async throws -> PredictTxStatus
}

public enum KaminoLoader {
    // One batched read for every market: the first market must load; another market is skipped when its account is missing, owned by another program or run by another market owner.
    public static func snapshot(_ source: any KaminoChainSource, scope: Scope, network: String, config c: KaminoConfig) async throws -> KaminoSnapshot {
        guard PredictNetwork.chain(scope) == network, c.network == network, let owner = PublicKey(base58: scope.address), let metaKey = KaminoProgram.userMetadata(owner) else { throw TransactionError.scope }
        let configs: [(key: PublicKey, name: String, obligation: PublicKey, reserves: [PublicKey])] = c.markets.compactMap { mc in
            guard let k = PublicKey(base58: mc.address), let o = KaminoProgram.obligation(owner: owner, market: k) else { return nil }
            return (k, mc.name ?? "", o, mc.reserves.compactMap { PublicKey(base58: $0) })
        }
        guard configs.count == c.markets.count, !configs.isEmpty else { throw TransactionError.scope }
        let headKeys = configs.flatMap { [$0.key] + $0.reserves }
        let head = try await source.owned(network, headKeys)
        guard head.count == headKeys.count else { throw SolanaRPCError.badResponse }
        var loaded: [(key: PublicKey, name: String, obligation: PublicKey, market: KaminoMarketState, reserves: [PublicKey: KaminoReserve], order: [PublicKey])] = []
        var at = 0
        for mc in configs {
            defer { at += mc.reserves.count + 1 }
            guard let m = head[at], m.owner == KaminoProgram.id, let market = KaminoMarketState(address: mc.key, data: m.data),
                  loaded.first.map({ $0.market.owner == market.owner }) ?? true else {
                if loaded.isEmpty { throw SolanaRPCError.badResponse }
                continue
            }
            var reserves: [PublicKey: KaminoReserve] = [:], order: [PublicKey] = []
            for (i, k) in mc.reserves.enumerated() {
                guard let a = head[at + 1 + i], a.owner == KaminoProgram.id, let r = KaminoReserve(address: k, data: a.data), r.market == mc.key, r.active else { continue }
                reserves[k] = r
                order.append(k)
            }
            loaded.append((mc.key, mc.name, mc.obligation, market, reserves, order))
        }
        let all = loaded.flatMap { l in l.order.map { l.reserves[$0]! } }
        let referrer = c.referrerKey
        func unique(_ keys: [PublicKey]) -> [PublicKey] { var seen = Set<PublicKey>(); return keys.filter { seen.insert($0).inserted } }
        let oracles = Array(Set(all.flatMap(\.oracles.accounts))).sorted { $0.base58 < $1.base58 }
        let atas = all.map { PublicKey.associatedTokenAddress(owner: owner, mint: $0.mint, tokenProgram: $0.tokenProgram) }
        let refStates = referrer.map { ref in all.compactMap { KaminoProgram.referrerTokenState(referrer: ref, reserve: $0.address) } } ?? []
        let farms = loaded.flatMap { l in l.order.flatMap { k in [l.reserves[k]!.farmCollateral, l.reserves[k]!.farmDebt].compactMap { $0.flatMap { KaminoProgram.farmUserState(farm: $0, obligation: l.obligation) } } } }
        let fixed = loaded.map(\.obligation) + [metaKey, KaminoProgram.rent]
        let keys = unique(oracles + fixed + [referrer.flatMap(KaminoProgram.userMetadata)].compactMap { $0 } + atas.compactMap { $0 } + refStates + farms)
        let data = try await source.owned(network, keys)
        guard data.count == keys.count else { throw SolanaRPCError.badResponse }
        var raw: [PublicKey: (owner: PublicKey, data: [UInt8])] = [:]
        for (i, k) in keys.enumerated() { if let a = data[i] { raw[k] = a } }
        var existing = Set(raw.keys)
        let meta = raw[metaKey].flatMap { $0.owner == KaminoProgram.id ? $0.data : nil }
        guard let rent = SolanaRent(raw[KaminoProgram.rent]?.data) else { throw SolanaRPCError.badResponse }
        let bytes = raw.mapValues(\.data)
        var obligations: [PublicKey: KaminoObligation] = [:]
        for l in loaded {
            guard let a = raw[l.obligation], a.owner == KaminoProgram.id, let o = KaminoObligation(address: l.obligation, data: a.data) else { continue }
            guard o.owner == owner, o.market == l.key else { throw TransactionError.scope }
            obligations[l.key] = o
        }
        let used = Set(loaded.compactMap { obligations[$0.key]?.referrer } + [KaminoUserMetadata.referrer(meta)].compactMap { $0 }).subtracting([referrer].compactMap { $0 })
        if !used.isEmpty {
            let states = unique(used.flatMap { ref in all.compactMap { KaminoProgram.referrerTokenState(referrer: ref, reserve: $0.address) } })
            for (k, a) in zip(states, try await source.owned(network, states)) where a != nil { existing.insert(k) }
        }
        var wallet: [PublicKey: UInt64] = [:]
        for (i, r) in all.enumerated() { if let a = atas[i], let d = bytes[a] { wallet[r.address] = TokenAccount.amount(d) } }
        let sol = try await source.balance(network, scope.address)
        let markets = loaded.map { l in
            var prices: [PublicKey: Double] = [:]
            for k in l.order { prices[k] = KaminoPrice.of(l.reserves[k]!, accounts: bytes) }
            let state = KaminoChainState(market: l.market, reserves: l.reserves, obligation: obligations[l.key], userMetadata: KaminoUserMetadata.exists(meta),
                                         userReferrer: KaminoUserMetadata.referrer(meta), existing: existing, rent: rent)
            return KaminoMarketSnapshot(name: l.name, state: state, order: l.order, prices: prices)
        }
        return KaminoSnapshot(scope: scope, markets: markets, wallet: wallet, sol: sol)
    }
}

public struct KaminoLiveSource: KaminoChainSource {
    let endpoint: PredictEndpoint
    let store: KaminoConfigStore
    let chain: PredictLiveSource

    public init(endpoint: PredictEndpoint, store: KaminoConfigStore) {
        self.endpoint = endpoint
        self.store = store
        chain = PredictLiveSource(endpoint: endpoint, store: PredictConfigStore(suite: store.suite))
    }

    public func config(_ network: String) async throws -> KaminoConfig {
        var fetched: KaminoConfig?
        var c = URLComponents(url: endpoint.base.appendingPathComponent("v1/lend"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "network", value: network)]
        if let u = c?.url,
           let (d, resp) = try? await endpoint.session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)),
           (resp as? HTTPURLResponse)?.statusCode == 200 {
            fetched = try? KaminoConfig.parse(d, network: network)
        }
        if let f = fetched { store.save(f) }
        return try KaminoConfig.resolve(fetched: fetched, lastGood: store.load(network), network: network)
    }

    public func owned(_ network: String, _ keys: [PublicKey]) async throws -> [(owner: PublicKey, data: [UInt8])?] {
        guard let r = endpoint.rpc(network) else { throw SolanaRPCError.badResponse }
        return try await r.owned(keys)
    }

    public func balance(_ network: String, _ address: String) async throws -> UInt64 { try await chain.balance(network, address) }
    public func blockhash(_ network: String) async throws -> PublicKey { try await chain.blockhash(network) }
    public func simulate(_ network: String, _ tx: [UInt8]) async throws -> String? { try await chain.simulate(network, tx) }
    public func send(_ network: String, _ tx: [UInt8]) async throws -> String { try await chain.send(network, tx) }
    public func status(_ network: String, _ signature: String) async throws -> PredictTxStatus { try await chain.status(network, signature) }
}

public extension SolanaRPC {
    func owned(_ keys: [PublicKey]) async throws -> [(owner: PublicKey, data: [UInt8])?] {
        var out: [(owner: PublicKey, data: [UInt8])?] = []
        for chunk in stride(from: 0, to: keys.count, by: 100).map({ Array(keys[$0..<min($0 + 100, keys.count)]) }) {
            let r = try await call("getMultipleAccounts", [chunk.map(\.base58), ["encoding": "base64", "commitment": "confirmed"]]) as? [String: Any]
            guard let v = r?["value"] as? [Any], v.count == chunk.count else { throw SolanaRPCError.badResponse }
            out += v.map { a in
                guard let a = a as? [String: Any], let o = (a["owner"] as? String).flatMap({ PublicKey(base58: $0) }),
                      let b = (a["data"] as? [Any])?.first as? String, let d = Data(base64Encoded: b) else { return nil }
                return (o, Array(d))
            }
        }
        return out
    }
}

