import Foundation

public struct KaminoMarketConfig: Codable, Sendable, Equatable {
    public let address: String
    public let reserves: [String]
    public init(address: String, reserves: [String]) { self.address = address; self.reserves = reserves }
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
            && markets.allSatisfy { m in PublicKey(base58: m.address) != nil && !m.reserves.isEmpty && m.reserves.count <= 64 && m.reserves.allSatisfy { PublicKey(base58: $0) != nil } }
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

public struct KaminoSnapshot: Sendable, Equatable {
    public let scope: Scope
    public let state: KaminoChainState
    public let order: [PublicKey]
    public let prices: [PublicKey: Double]
    public let wallet: [PublicKey: UInt64]
    public let sol: UInt64

    public var reserves: [KaminoReserve] { order.compactMap { state.reserves[$0] } }
    public var position: KaminoPosition { KaminoPosition(state.obligation, reserves: state.reserves, prices: prices) }
    public func price(_ r: PublicKey) -> Double { prices[r] ?? state.reserves[r]?.marketPrice ?? 0 }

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
    public static func snapshot(_ source: any KaminoChainSource, scope: Scope, network: String, config c: KaminoConfig) async throws -> KaminoSnapshot {
        guard PredictNetwork.chain(scope) == network, c.network == network, let owner = PublicKey(base58: scope.address), let mc = c.markets.first,
              let marketKey = PublicKey(base58: mc.address), let obligationKey = KaminoProgram.obligation(owner: owner, market: marketKey),
              let metaKey = KaminoProgram.userMetadata(owner) else { throw TransactionError.scope }
        let reserveKeys = mc.reserves.compactMap { PublicKey(base58: $0) }
        let head = try await source.owned(network, [marketKey] + reserveKeys)
        guard head.count == reserveKeys.count + 1, let m = head[0], m.owner == KaminoProgram.id, let market = KaminoMarketState(address: marketKey, data: m.data) else { throw SolanaRPCError.badResponse }
        var reserves: [PublicKey: KaminoReserve] = [:], order: [PublicKey] = []
        for (i, k) in reserveKeys.enumerated() {
            guard let a = head[i + 1], a.owner == KaminoProgram.id, let r = KaminoReserve(address: k, data: a.data), r.market == marketKey, r.active else { continue }
            reserves[k] = r
            order.append(k)
        }
        let oracles = Array(Set(order.flatMap { reserves[$0]!.oracles.accounts })).sorted { $0.base58 < $1.base58 }
        let referrer = c.referrerKey
        let atas = order.map { reserves[$0].flatMap { PublicKey.associatedTokenAddress(owner: owner, mint: $0.mint, tokenProgram: $0.tokenProgram) } }
        let refStates = referrer.map { ref in order.compactMap { KaminoProgram.referrerTokenState(referrer: ref, reserve: $0) } } ?? []
        let farms = order.flatMap { k in [reserves[k]!.farmCollateral, reserves[k]!.farmDebt].compactMap { $0.flatMap { KaminoProgram.farmUserState(farm: $0, obligation: obligationKey) } } }
        let user = [obligationKey, metaKey, KaminoProgram.rent] + [referrer.flatMap(KaminoProgram.userMetadata)].compactMap { $0 } + atas.compactMap { $0 } + refStates + farms
        let data = try await source.owned(network, oracles + user)
        guard data.count == oracles.count + user.count else { throw SolanaRPCError.badResponse }
        var raw: [PublicKey: [UInt8]] = [:], existing = Set<PublicKey>()
        for (i, k) in (oracles + user).enumerated() { if let a = data[i] { raw[k] = a.data; existing.insert(k) } }
        var prices: [PublicKey: Double] = [:]
        for k in order { prices[k] = KaminoPrice.of(reserves[k]!, accounts: raw) }
        var obligation: KaminoObligation?
        if let a = data[oracles.count], a.owner == KaminoProgram.id { obligation = KaminoObligation(address: obligationKey, data: a.data) }
        if let o = obligation { guard o.owner == owner, o.market == marketKey else { throw TransactionError.scope } }
        let meta = data[oracles.count + 1].flatMap { $0.owner == KaminoProgram.id ? $0.data : nil }
        guard let rent = SolanaRent(data[oracles.count + 2]?.data) else { throw SolanaRPCError.badResponse }
        if let actual = obligation?.referrer ?? KaminoUserMetadata.referrer(meta), actual != referrer {
            let states = order.compactMap { KaminoProgram.referrerTokenState(referrer: actual, reserve: $0) }
            for (k, a) in zip(states, try await source.owned(network, states)) where a != nil { existing.insert(k) }
        }
        var wallet: [PublicKey: UInt64] = [:]
        for (i, k) in order.enumerated() { if let a = atas[i], let d = raw[a] { wallet[k] = TokenAccount.amount(d) } }
        let sol = try await source.balance(network, scope.address)
        let state = KaminoChainState(market: market, reserves: reserves, obligation: obligation, userMetadata: KaminoUserMetadata.exists(meta),
                                     userReferrer: KaminoUserMetadata.referrer(meta), existing: existing, rent: rent)
        return KaminoSnapshot(scope: scope, state: state, order: order, prices: prices, wallet: wallet, sol: sol)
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

