import CryptoKit
import Foundation

public enum PredictNetwork {
    public static func chain(_ scope: Scope) -> String? {
        switch scope.network {
        case "solana-mainnet": "mainnet"
        case "solana-devnet": "devnet"
        default: nil
        }
    }

    public static func label(_ chain: String) -> String { chain == "mainnet" ? "Solana mainnet" : "Solana devnet" }

    public static func explorer(_ signature: String, chain: String) -> URL? {
        URL(string: "https://solscan.io/tx/" + signature + (chain == "mainnet" ? "" : "?cluster=devnet"))
    }
}

public enum PredictCosts {
    public static let signatureFee: UInt64 = 5_000
    public static let tokenAccountRent: UInt64 = 2_039_280
    public static let usdcDecimals = 6.0
}

public struct PredictListing: Sendable, Decodable, Equatable {
    let address: String
    let marketID: String
    let authority: String
    let collateral: String
    let startTS: Int64
    let endTS: Int64
    let lZero: Double
    let reserveYes: Double
    let reserveNo: Double
    let lastAccrualTS: Int64
    let totalLPShares: Double
    let resolved: Bool
    let winningSide: UInt8
    let name: String
    let pool: String

    enum CodingKeys: String, CodingKey {
        case address, authority, collateral, resolved, name, pool
        case marketID = "market_id", startTS = "start_ts", endTS = "end_ts", lZero = "l_zero", reserveYes = "reserve_yes", reserveNo = "reserve_no"
        case lastAccrualTS = "last_accrual_ts", totalLPShares = "total_lp_shares", winningSide = "winning_side"
    }

    public var market: PredictListed? {
        guard let id = UInt64(marketID), let a = PublicKey(base58: address), a == PredictProgram.marketAddress(id),
              let auth = PublicKey(base58: authority), let col = PublicKey(base58: collateral), name.count <= 64 else { return nil }
        let m = ChainMarket(address: a, authority: auth, marketID: id, collateralMint: col, startTS: startTS, endTS: endTS, lZero: lZero, reserveYes: reserveYes,
                            reserveNo: reserveNo, lastAccrualTS: lastAccrualTS, totalLPShares: totalLPShares, resolved: resolved, winningSide: winningSide, name: name)
        return PredictListed(market: m, pool: UInt64(pool) ?? 0)
    }
}

public struct PredictListed: Sendable, Equatable, Identifiable {
    public let market: ChainMarket
    public let pool: UInt64
    public var id: String { market.id }
    public init(market: ChainMarket, pool: UInt64) { self.market = market; self.pool = pool }
}

public struct PredictPage: Sendable, Equatable {
    public let markets: [PredictListed]
    public let held: [PredictListed]?
    public let next: String?
    public init(markets: [PredictListed], held: [PredictListed]?, next: String?) { self.markets = markets; self.held = held; self.next = next }

    public static func parse(_ data: Data, network: String) throws -> PredictPage {
        struct Raw: Decodable { let network: String; let markets: [PredictListing]; let held: [PredictListing]?; let next: String? }
        let r = try JSONDecoder().decode(Raw.self, from: data)
        guard r.network == network else { throw SolanaRPCError.badResponse }
        return PredictPage(markets: r.markets.compactMap(\.market), held: r.held?.compactMap(\.market), next: r.next)
    }
}

public enum PredictTopic {
    static let crypto: Set<String> = ["SOL", "BTC", "ETH", "JUP", "BONK", "WIF", "JTO", "PYTH", "RAY", "XRP", "DOGE", "HYPE", "SUI", "BNB", "ADA", "AVAX", "LINK", "TRUMP", "PENGU"]
    static let stocks: Set<String> = ["NVDA", "TSLA", "AAPL", "MSFT", "AMZN", "GOOGL", "META", "SPY", "QQQ", "COIN", "MSTR", "HOOD"]

    public static func of(_ name: String) -> String {
        let words = name.uppercased().split(whereSeparator: { !$0.isLetter }).map(String.init)
        if words.contains(where: crypto.contains) { return "Crypto" }
        if words.contains(where: stocks.contains) { return "Stocks" }
        return "Other"
    }
}

public extension PredictFee {
    static func split(total: UInt64, bps: Int, own: Bool) -> (swap: UInt64, appFee: UInt64) {
        let fee = { (s: UInt64) in app(direction: .usdcToYes, amountIn: s, minOutput: 0, bps: bps, own: own) }
        var s = UInt64((Double(total) * 10_000 / Double(10_000 + max(0, own ? 0 : bps))).rounded(.down))
        while s > 0, s + fee(s) > total { s -= 1 }
        while s < total, s + 1 + fee(s + 1) <= total { s += 1 }
        return (s, fee(s))
    }
}

public struct PredictBuyPlan: Sendable, Equatable {
    public let total: UInt64
    public let appFee: UInt64
    public let quote: PredictQuote

    public static func make(_ m: ChainMarket, side: Outcome, total: UInt64, config: PredictConfig, feeAccountExists: Bool, at now: Int64) -> PredictBuyPlan? {
        let own = config.wallet == m.authority
        let (swap, fee) = feeAccountExists ? PredictFee.split(total: total, bps: config.feeBps, own: own) : (total, 0)
        guard let q = PredictQuoter.quote(m, side == .yes ? .usdcToYes : .usdcToNo, amountIn: swap, at: now) else { return nil }
        return PredictBuyPlan(total: swap + fee, appFee: fee, quote: q)
    }
}

public struct PredictClaim: Sendable, Equatable {
    public let scope: Scope
    public let market: ChainMarket
    public let payer: PublicKey
    public let shares: UInt64
    public let message: LegacyMessage

    public static func build(scope: Scope, market m: ChainMarket, winning shares: UInt64, blockhash: PublicKey, network: String) throws -> PredictClaim {
        guard PredictNetwork.chain(scope) == network, m.resolved, m.winner != nil, shares > 0, let payer = PublicKey(base58: scope.address) else { throw TransactionError.scope }
        guard let ac = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: m.collateralMint),
              let ay = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: m.yesMint),
              let an = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: m.noMint),
              let claim = PredictProgram.claimWinnings(m, user: payer, amount: shares) else { throw TransactionError.noPayer }
        let msg = LegacyMessage(payer: payer, instructions: [PredictProgram.computeLimit(), ac, ay, an, claim], blockhash: blockhash)
        _ = try msg.transaction(signatures: [[UInt8](repeating: 0, count: 64)])
        return PredictClaim(scope: scope, market: m, payer: payer, shares: shares, message: msg)
    }

    public func assertScope(_ current: Scope?, network: String) throws {
        guard let current, current == scope, PredictNetwork.chain(scope) == network, payer.base58 == current.address else { throw TransactionError.scope }
    }
}

public extension LegacyMessage {
    func signed(_ tx: [UInt8], by payer: PublicKey) throws -> [UInt8] {
        guard signerCount == 1, tx.count == 1 + 64 + serialized.count, tx[0] == 1, Array(tx[65...]) == serialized,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: payer.bytes),
              key.isValidSignature(Data(tx[1..<65]), for: Data(serialized)) else { throw TransactionError.badSignature }
        return tx
    }

    static func signature(_ tx: [UInt8]) -> String? { tx.count > 65 ? Base58.encode(Array(tx[1..<65])) : nil }
}

public enum PredictSendError: Error, Equatable {
    case rejected(String)
    case unclear
}

public enum PredictTxStatus: Sendable, Equatable { case confirmed, failed, unknown }

public protocol PredictChainSource: Sendable {
    func config(_ network: String) async throws -> PredictConfig
    func page(_ network: String, wallet: String?, cursor: String?) async throws -> PredictPage
    func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?]
    func market(_ network: String, _ address: PublicKey) async throws -> ChainMarket
    func balance(_ network: String, _ address: String) async throws -> UInt64
    func blockhash(_ network: String) async throws -> PublicKey
    func simulate(_ network: String, _ tx: [UInt8]) async throws -> String?
    func send(_ network: String, _ tx: [UInt8]) async throws -> String
    func status(_ network: String, _ signature: String) async throws -> PredictTxStatus
}

public struct PredictLiveSource: PredictChainSource {
    let endpoint: PredictEndpoint
    let store: PredictConfigStore

    public init(endpoint: PredictEndpoint, store: PredictConfigStore) { self.endpoint = endpoint; self.store = store }

    func rpc(_ network: String) throws -> SolanaRPC {
        guard let r = endpoint.rpc(network) else { throw SolanaRPCError.badResponse }
        return r
    }

    public func config(_ network: String) async throws -> PredictConfig { try await endpoint.config(network, store: store) }

    public func page(_ network: String, wallet: String?, cursor: String?) async throws -> PredictPage {
        var c = URLComponents(url: endpoint.base.appendingPathComponent("v1/markets"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "network", value: network)] + (wallet.map { [URLQueryItem(name: "wallet", value: $0)] } ?? [])
            + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
        guard let u = c?.url else { throw SolanaRPCError.badResponse }
        let (d, resp) = try await endpoint.session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        guard let code = (resp as? HTTPURLResponse)?.statusCode else { throw SolanaRPCError.badResponse }
        guard code == 200 else { throw SolanaRPCError.http(code) }
        return try PredictPage.parse(d, network: network)
    }

    public func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?] { try await rpc(network).accounts(keys) }
    public func balance(_ network: String, _ address: String) async throws -> UInt64 { try await rpc(network).balance(address) }

    public func market(_ network: String, _ address: PublicKey) async throws -> ChainMarket {
        guard let d = try await rpc(network).accounts([address]).first ?? nil, let m = ChainMarket(address: address, data: d),
              PredictProgram.marketAddress(m.marketID) == address else { throw SolanaRPCError.badResponse }
        return m
    }

    public func blockhash(_ network: String) async throws -> PublicKey {
        guard let k = PublicKey(base58: try await rpc(network).latestBlockhash().blockhash) else { throw SolanaRPCError.badResponse }
        return k
    }

    public func simulate(_ network: String, _ tx: [UInt8]) async throws -> String? { try await rpc(network).simulate(tx).error }

    public func send(_ network: String, _ tx: [UInt8]) async throws -> String {
        do { return try await rpc(network).send(tx) } catch SolanaRPCError.rpc(let code, let message) where code == -32002 || code == -32003 {
            throw PredictSendError.rejected(message)
        } catch { throw PredictSendError.unclear }
    }

    public func status(_ network: String, _ signature: String) async throws -> PredictTxStatus {
        switch try await rpc(network).status(signature) {
        case "failed": .failed
        case "confirmed", "finalized": .confirmed
        default: .unknown
        }
    }
}

public extension TokenAccount {
    static func data(mint: PublicKey, owner: PublicKey, amount: UInt64) -> [UInt8] {
        mint.bytes + owner.bytes + withUnsafeBytes(of: amount.littleEndian, Array.init) + [UInt8](repeating: 0, count: 93)
    }
}

public enum PredictFailure {
    public static func slippage(_ error: String) -> Bool { error.contains("6007") || error.contains("6005") }
}
