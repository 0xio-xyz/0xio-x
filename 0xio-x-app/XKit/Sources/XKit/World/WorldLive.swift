import Foundation

public struct WorldChain: Codable, Sendable, Equatable {
    public let program: String
    public let authority: String
    public let settlementMint: String
    public let blocked: Bool
    public let router: String?
    public let lander: String?
    public let feeScale: Int?
    public let feeAccount: String?

    enum CodingKeys: String, CodingKey {
        case program, authority, blocked, router, lander, settlementMint = "settlement_mint", feeScale = "fee_scale", feeAccount = "fee_account"
    }

    public init(program: String, authority: String, settlementMint: String, blocked: Bool, router: String? = nil, lander: String? = nil, feeScale: Int? = nil, feeAccount: String? = nil) {
        self.program = program; self.authority = authority; self.settlementMint = settlementMint; self.blocked = blocked
        self.router = router; self.lander = lander; self.feeScale = feeScale; self.feeAccount = feeAccount
    }

    public var isValid: Bool {
        [program, authority, settlementMint].allSatisfy { PublicKey(base58: $0) != nil }
            && [router, lander, feeAccount].allSatisfy { $0.map { PublicKey(base58: $0) != nil } ?? true } && (0...999).contains(feeScale ?? 0)
    }

    public var trade: WorldTradeConfig? {
        guard isValid, let r = router.flatMap(PublicKey.init(base58:)), let l = lander.flatMap(PublicKey.init(base58:)),
              let p = PublicKey(base58: program), let m = PublicKey(base58: settlementMint) else { return nil }
        let account = feeAccount.flatMap(PublicKey.init(base58:))
        return WorldTradeConfig(program: p, settlementMint: m, router: r, lander: l, feeScale: account == nil ? 0 : feeScale ?? 0, feeAccount: account)
    }

    public static func parse(_ d: Data) throws -> WorldChain {
        struct Raw: Decodable { let network: String; let world: WorldChain? }
        guard let r = try? JSONDecoder().decode(Raw.self, from: d), r.network == "mainnet", let w = r.world, w.isValid else { throw WorldError.unavailable }
        return w
    }

    public static func resolve(fetched: WorldChain?, lastGood: WorldChain?) throws -> WorldChain {
        if let f = fetched, f.isValid { return f }
        if let g = lastGood, g.isValid { return g }
        throw WorldError.unavailable
    }
}

public struct WorldChainStore: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }
    public static let key = "world-chain:mainnet"
    var defaults: UserDefaults? { suite.isEmpty ? .standard : UserDefaults(suiteName: suite) }

    public func load() -> WorldChain? {
        guard let d = defaults?.data(forKey: Self.key), let c = try? JSONDecoder().decode(WorldChain.self, from: d), c.isValid else { return nil }
        return c
    }

    public func save(_ c: WorldChain) {
        guard c.isValid, let d = try? JSONEncoder().encode(c) else { return }
        defaults?.set(d, forKey: Self.key)
    }
}

public enum WorldMarketAccount {
    public static let size = 320
    static let discriminator: [UInt8] = [219, 190, 213, 55, 0, 227, 198, 154]

    public enum Problem: Error, Equatable { case owner, layout, authority, settlement, mints, address }

    public static func verify(_ market: WorldMarket, address: String, owner: String, data: [UInt8], chain: WorldChain) throws {
        guard let program = PublicKey(base58: chain.program), let authority = PublicKey(base58: chain.authority), let mint = PublicKey(base58: chain.settlementMint),
              let key = PublicKey(base58: address) else { throw Problem.layout }
        guard owner == chain.program else { throw Problem.owner }
        guard data.count >= size, Array(data[0..<8]) == discriminator else { throw Problem.layout }
        guard Array(data[8..<40]) == authority.bytes else { throw Problem.authority }
        guard Array(data[40..<72]) == mint.bytes else { throw Problem.settlement }
        guard let ledger = market.ledger(chain.settlementMint), ledger.marketLedger == address,
              PublicKey(Array(data[72..<104]))?.base58 == ledger.yesMint, PublicKey(Array(data[104..<136]))?.base58 == ledger.noMint else { throw Problem.mints }
        let id = Array(data[168..<176])
        guard let (pda, _) = PublicKey.findProgramAddress([Array("market".utf8), authority.bytes, mint.bytes, id], program: program), pda == key,
              PublicKey.findProgramAddress([Array("yes_mint".utf8), key.bytes], program: program)?.0.base58 == ledger.yesMint,
              PublicKey.findProgramAddress([Array("no_mint".utf8), key.bytes], program: program)?.0.base58 == ledger.noMint else { throw Problem.address }
    }
}

extension SolanaRPC {
    func ownedAccount(_ address: String) async throws -> (owner: String, data: [UInt8])? {
        let r = try await call("getAccountInfo", [address, ["encoding": "base64", "commitment": "confirmed"]]) as? [String: Any]
        guard let v = r?["value"] as? [String: Any] else { return nil }
        guard let owner = v["owner"] as? String, let d = (v["data"] as? [Any])?.first as? String, let bytes = Data(base64Encoded: d) else { throw SolanaRPCError.badResponse }
        return (owner, Array(bytes))
    }
}

public protocol WorldSource: Sendable {
    func chain() async throws -> WorldChain
    func events(category: String?, cursor: Int?, limit: Int) async throws -> WorldEventsPage
    func event(_ ticker: String) async throws -> WorldEvent
    func market(_ ticker: String) async throws -> WorldMarket
    func book(_ ticker: String) async throws -> WorldBook
    func history(_ ticker: String, from: Int64, to: Int64) async throws -> [WorldPoint]
    func trades5m(_ ticker: String) async throws -> Int
    func positions(_ wallet: String) async throws -> [WorldPosition]
    func redemptions(_ wallet: String) async throws -> [WorldRedeemRow]
    func verify(_ market: WorldMarket, chain: WorldChain) async throws
    func image(_ url: String?) -> URL?
}

public struct WorldLiveSource: WorldSource {
    let endpoint: PredictEndpoint
    let store: WorldChainStore

    public init(endpoint: PredictEndpoint, store: WorldChainStore) { self.endpoint = endpoint; self.store = store }

    func get(_ path: String, _ query: [(String, String)] = []) async throws -> Data {
        var c = URLComponents(url: endpoint.base.appendingPathComponent("v1/world/" + path), resolvingAgainstBaseURL: false)
        if !query.isEmpty { c?.queryItems = query.map { URLQueryItem(name: $0.0, value: $0.1) } }
        guard let u = c?.url else { throw WorldError.badResponse }
        let (d, resp) = try await endpoint.session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        switch (resp as? HTTPURLResponse)?.statusCode {
        case 200: return d
        case 451: throw WorldError.region
        case 404: throw WorldError.notFound
        case 503: throw WorldError.unavailable
        case let code?: throw WorldError.http(code)
        case nil: throw WorldError.badResponse
        }
    }

    func checked(_ ticker: String) throws -> String {
        guard WorldText.isTicker(ticker) else { throw WorldError.badResponse }
        return ticker
    }

    public func chain() async throws -> WorldChain {
        var fetched: WorldChain?
        var c = URLComponents(url: endpoint.base.appendingPathComponent("v1/config"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "network", value: "mainnet")]
        if let u = c?.url, let (d, resp) = try? await endpoint.session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)),
           (resp as? HTTPURLResponse)?.statusCode == 200 {
            fetched = try? WorldChain.parse(d)
        }
        if let f = fetched { store.save(f) }
        return try WorldChain.resolve(fetched: fetched, lastGood: store.load())
    }

    public func events(category: String?, cursor: Int?, limit: Int) async throws -> WorldEventsPage {
        var q = [("status", "active"), ("sortBy", "volume24h"), ("limit", String(min(100, max(1, limit))))]
        if let category { q.append(("category", category)) }
        if let cursor { q.append(("cursor", String(cursor))) }
        return try WorldEventsPage.parse(try await get("events", q))
    }

    public func event(_ ticker: String) async throws -> WorldEvent {
        guard let e = try? JSONDecoder().decode(WorldEvent.self, from: try await get("event/" + checked(ticker))), e.ticker == ticker else { throw WorldError.badResponse }
        return e
    }

    public func market(_ ticker: String) async throws -> WorldMarket {
        guard let m = try? JSONDecoder().decode(WorldMarket.self, from: try await get("market/" + checked(ticker))), m.ticker == ticker else { throw WorldError.badResponse }
        return m
    }

    public func book(_ ticker: String) async throws -> WorldBook { try WorldBook.parse(try await get("market/" + checked(ticker) + "/orderbook")) }

    public func history(_ ticker: String, from: Int64, to: Int64) async throws -> [WorldPoint] {
        let q = [("startTs", String(from)), ("endTs", String(to)), ("resolution", String(WorldHistory.resolution(for: to - from)))]
        return try WorldHistory.parse(try await get("market/" + checked(ticker) + "/percentage-history", q))
    }

    public func trades5m(_ ticker: String) async throws -> Int { try WorldHappening.count(try await get("market/" + checked(ticker) + "/trades5m")) }

    public func positions(_ wallet: String) async throws -> [WorldPosition] {
        guard PublicKey(base58: wallet) != nil else { throw WorldError.badResponse }
        return try WorldPosition.parse(try await get("positions", [("wallet", wallet)]))
    }

    public func redemptions(_ wallet: String) async throws -> [WorldRedeemRow] {
        guard PublicKey(base58: wallet) != nil else { throw WorldError.badResponse }
        return try WorldRedeemRow.parse(try await get("activity", [("wallet", wallet), ("limit", "50")]))
    }

    public func verify(_ market: WorldMarket, chain: WorldChain) async throws {
        guard let ledger = market.ledger(chain.settlementMint), let rpc = endpoint.rpc("mainnet") else { throw WorldMarketAccount.Problem.mints }
        guard let account = try await rpc.ownedAccount(ledger.marketLedger) else { throw WorldMarketAccount.Problem.owner }
        try WorldMarketAccount.verify(market, address: ledger.marketLedger, owner: account.owner, data: account.data, chain: chain)
    }

    public func image(_ url: String?) -> URL? { WorldImage.proxied(url, base: endpoint.base) }
}

public enum WorldImage {
    static let host = "m.world.xyz"

    public static func proxied(_ raw: String?, base: URL) -> URL? {
        guard let raw, let u = URL(string: raw), u.scheme == "https", u.host == host, u.query == nil else { return nil }
        let path = u.path
        guard path.count > 1, path.count <= 300, path.range(of: #"^/(?:[a-z0-9_-]{1,64}/){0,4}[a-z0-9_.-]{1,96}\.(?:png|jpg|jpeg|webp)$"#, options: .regularExpression) != nil,
              !path.split(separator: "/").contains(where: { $0.hasPrefix(".") }) else { return nil }
        return base.appendingPathComponent("v1/world/img" + path)
    }
}

extension SolanaRPC {
    func ownedAccounts(_ keys: [PublicKey]) async throws -> [(owner: String, data: [UInt8])?] {
        let r = try await call("getMultipleAccounts", [keys.map(\.base58), ["encoding": "base64", "commitment": "confirmed"]]) as? [String: Any]
        guard let v = r?["value"] as? [Any], v.count == keys.count else { throw SolanaRPCError.badResponse }
        return v.map { a in
            guard let a = a as? [String: Any], let o = a["owner"] as? String, let d = (a["data"] as? [Any])?.first as? String, let b = Data(base64Encoded: d) else { return nil }
            return (o, Array(b))
        }
    }

    func simulate(_ tx: [UInt8], accounts: [PublicKey]) async throws -> (error: String?, accounts: [[UInt8]?]) {
        let r = try await call("simulateTransaction", [Data(tx).base64EncodedString(), [
            "encoding": "base64", "sigVerify": false, "replaceRecentBlockhash": true, "commitment": "confirmed",
            "accounts": ["encoding": "base64", "addresses": accounts.map(\.base58)],
        ]]) as? [String: Any]
        guard let v = r?["value"] as? [String: Any] else { throw SolanaRPCError.badResponse }
        let err = v["err"].flatMap { $0 is NSNull ? nil : String(describing: $0) }
        let list = (v["accounts"] as? [Any] ?? []).map { a in ((a as? [String: Any])?["data"] as? [Any])?.first.flatMap { $0 as? String }.flatMap { Data(base64Encoded: $0) }.map(Array.init) }
        guard err != nil || list.count == accounts.count else { throw SolanaRPCError.badResponse }
        return (err, list)
    }

    func blockHeight() async throws -> UInt64 {
        guard let n = try await call("getBlockHeight", [["commitment": "confirmed"]]) as? NSNumber else { throw SolanaRPCError.badResponse }
        return n.uint64Value
    }
}

extension WorldLiveSource: WorldTradeSource {
    func mainnet() throws -> SolanaRPC {
        guard let r = endpoint.rpc("mainnet") else { throw WorldTradeError.unavailable }
        return r
    }

    public func order(_ r: WorldOrderRequest) async throws -> WorldOrder {
        guard let u = r.url(endpoint.base) else { throw WorldTradeError.badOrder }
        let (d, resp) = try await endpoint.session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        switch (resp as? HTTPURLResponse)?.statusCode {
        case 200: return try WorldOrder.parse(d, request: r)
        case 400: throw WorldOrderFailure.from(d)
        case 451: throw WorldError.region
        case 404: throw WorldError.notFound
        case let code?: throw WorldError.http(code)
        case nil: throw WorldError.badResponse
        }
    }

    public func tables(_ keys: [PublicKey]) async throws -> [PublicKey: [PublicKey]] {
        guard !keys.isEmpty else { return [:] }
        let found = try await mainnet().ownedAccounts(keys)
        var out: [PublicKey: [PublicKey]] = [:]
        for (k, a) in zip(keys, found) {
            guard let a else { throw WorldTradeError.table }
            out[k] = try LookupTable.addresses(owner: a.owner, data: a.data)
        }
        return out
    }

    public func mint(_ mint: PublicKey) async throws -> SwapMint {
        guard let a = try await mainnet().ownedAccounts([mint]).first ?? nil else { throw SwapError.badMint }
        return try SwapMint.parse(mint, owner: a.owner, data: a.data)
    }

    public func tokenAccounts(_ keys: [PublicKey]) async throws -> [[UInt8]?] { try await mainnet().accounts(keys) }
    public func lamports(_ address: PublicKey) async throws -> UInt64 { try await mainnet().balance(address.base58) }
    public func simulate(_ tx: [UInt8], accounts: [PublicKey]) async throws -> (error: String?, accounts: [[UInt8]?]) { try await mainnet().simulate(tx, accounts: accounts) }
    public func blockHeight() async throws -> UInt64 { try await mainnet().blockHeight() }

    public func status(_ signature: String) async throws -> PredictTxStatus {
        switch try await mainnet().status(signature) {
        case "failed": .failed
        case "confirmed", "finalized": .confirmed
        default: .unknown
        }
    }

    // Only a clear answer from the Worker or Lander counts as not sent; anything else may have landed.
    public func send(_ tx: [UInt8]) async throws -> String {
        let sig = V0Transaction.signature(tx)
        var r = URLRequest(url: endpoint.base.appendingPathComponent("v1/world/send"), cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 20)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["transaction": Data(tx).base64EncodedString()])
        let d: Data, resp: URLResponse
        do { (d, resp) = try await endpoint.session.data(for: r) } catch { throw WorldSendError.unclear(sig) }
        let code = (resp as? HTTPURLResponse)?.statusCode
        switch code {
        case 200:
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], let s = o["signature"] as? String, s == sig else { throw WorldSendError.unclear(sig) }
            return s
        case 400, 413, 415, 422, 429, 451, 503: throw WorldSendError.rejected
        default: throw WorldSendError.unclear(sig)
        }
    }
}

public struct WorldOrderFailure: Error, Sendable, Equatable {
    public let code: String

    static func from(_ d: Data) -> WorldOrderFailure {
        let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any]
        return WorldOrderFailure(code: (o?["code"] as? String) ?? (o?["error"] as? String) ?? "bad_request")
    }
}
