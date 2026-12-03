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
    let yesMint: String?
    let noMint: String?
    let initialPriceBps: UInt16?
    let yesSupply: String?
    let noSupply: String?

    enum CodingKeys: String, CodingKey {
        case address, authority, collateral, resolved, name, pool
        case marketID = "market_id", startTS = "start_ts", endTS = "end_ts", lZero = "l_zero", reserveYes = "reserve_yes", reserveNo = "reserve_no"
        case lastAccrualTS = "last_accrual_ts", totalLPShares = "total_lp_shares", winningSide = "winning_side"
        case yesMint = "yes_mint", noMint = "no_mint", initialPriceBps = "initial_price_bps", yesSupply = "yes_supply", noSupply = "no_supply"
    }

    public var market: PredictListed? {
        guard let id = UInt64(marketID), let a = PublicKey(base58: address), a == PredictProgram.marketAddress(id),
              let auth = PublicKey(base58: authority), let col = PublicKey(base58: collateral), name.utf8.count <= 64 else { return nil }
        let m = ChainMarket(address: a, authority: auth, marketID: id, collateralMint: col, startTS: startTS, endTS: endTS, lZero: lZero, reserveYes: reserveYes,
                            reserveNo: reserveNo, lastAccrualTS: lastAccrualTS, totalLPShares: totalLPShares, resolved: resolved, winningSide: winningSide, name: name,
                            initialPriceBps: initialPriceBps ?? 0)
        if let y = yesMint, y != m.yesMint.base58 { return nil }
        if let n = noMint, n != m.noMint.base58 { return nil }
        return PredictListed(market: m, pool: UInt64(pool) ?? 0, yesSupply: yesSupply.flatMap { UInt64($0) }, noSupply: noSupply.flatMap { UInt64($0) })
    }
}

public struct PredictListed: Sendable, Equatable, Identifiable {
    public let market: ChainMarket
    public let pool: UInt64
    public let yesSupply: UInt64?
    public let noSupply: UInt64?
    public var id: String { market.id }
    public init(market: ChainMarket, pool: UInt64, yesSupply: UInt64? = nil, noSupply: UInt64? = nil) {
        self.market = market; self.pool = pool; self.yesSupply = yesSupply; self.noSupply = noSupply
    }
}

public enum PredictStatusFilter: String, Sendable { case open, awaiting, resolved, all }

public struct PredictPage: Sendable, Equatable {
    public let markets: [PredictListed]
    public let held: [PredictListed]?
    public let next: String?
    public let status: PredictStatusFilter?
    public init(markets: [PredictListed], held: [PredictListed]?, next: String?, status: PredictStatusFilter? = nil) {
        self.markets = markets; self.held = held; self.next = next; self.status = status
    }

    public static func parse(_ data: Data, network: String) throws -> PredictPage {
        struct Raw: Decodable { let network: String; let markets: [PredictListing]; let held: [PredictListing]?; let next: String?; let status: String? }
        let r = try JSONDecoder().decode(Raw.self, from: data)
        guard r.network == network else { throw SolanaRPCError.badResponse }
        return PredictPage(markets: r.markets.compactMap(\.market), held: r.held?.compactMap(\.market), next: r.next, status: r.status.flatMap(PredictStatusFilter.init))
    }

    public static func listed(_ markets: [ChainMarket], accounts: [[UInt8]?]) -> [PredictListed] {
        markets.enumerated().map { i, m in
            let at = { (k: Int) in 3 * i + k < accounts.count ? accounts[3 * i + k] : nil }
            return PredictListed(market: m, pool: TokenAccount.amount(at(0)), yesSupply: MintAccount.supply(at(1)), noSupply: MintAccount.supply(at(2)))
        }
    }

    public static func keys(_ markets: [ChainMarket]) -> [PublicKey] { markets.flatMap { [$0.vault, $0.yesMint, $0.noMint] } }
}

public enum MintAccount {
    public static func supply(_ data: [UInt8]?) -> UInt64? {
        guard let d = data, d.count >= 82 else { return nil }
        return Bytes.readU64(d, 36)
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

public struct PredictRedeem: Sendable, Equatable {
    public let scope: Scope
    public let market: ChainMarket
    public let payer: PublicKey
    public let pairs: UInt64
    public let message: LegacyMessage

    public static func build(scope: Scope, market m: ChainMarket, pairs: UInt64, blockhash: PublicKey, network: String) throws -> PredictRedeem {
        guard PredictNetwork.chain(scope) == network, pairs > 0, let payer = PublicKey(base58: scope.address) else { throw TransactionError.scope }
        guard let ac = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: m.collateralMint),
              let redeem = PredictProgram.redeemPair(m, user: payer, amount: pairs) else { throw TransactionError.noPayer }
        let msg = LegacyMessage(payer: payer, instructions: [PredictProgram.computeLimit(), ac, redeem], blockhash: blockhash)
        _ = try msg.transaction(signatures: [[UInt8](repeating: 0, count: 64)])
        return PredictRedeem(scope: scope, market: m, payer: payer, pairs: pairs, message: msg)
    }

    public func assertScope(_ current: Scope?, network: String) throws {
        guard let current, current == scope, PredictNetwork.chain(scope) == network, payer.base58 == current.address else { throw TransactionError.scope }
    }
}

public enum PredictAction: String, Sendable, Equatable, CaseIterable { case buy, sell, switchSide, redeem, claim }

public struct PredictSwapPlan: Sendable, Equatable {
    public let quote: PredictQuote
    public let appFee: UInt64

    public var minimumNet: UInt64 { quote.minOutput > appFee ? quote.minOutput - appFee : 0 }
    public var expectedNet: UInt64 { quote.output > appFee ? quote.output - appFee : 0 }

    public static func direction(_ action: PredictAction, side: Outcome) -> SwapDirection? {
        switch action {
        case .buy: side == .yes ? .usdcToYes : .usdcToNo
        case .sell: side == .yes ? .yesToUsdc : .noToUsdc
        case .switchSide: side == .yes ? .yesToNo : .noToYes
        case .redeem, .claim: nil
        }
    }

    public static func make(_ m: ChainMarket, _ action: PredictAction, side: Outcome, shares: UInt64, config: PredictConfig, feeAccountExists: Bool, at now: Int64) -> PredictSwapPlan? {
        guard action == .sell || action == .switchSide, let d = direction(action, side: side), let q = PredictQuoter.quote(m, d, amountIn: shares, at: now) else { return nil }
        let fee = feeAccountExists ? PredictFee.app(direction: d, amountIn: q.amountIn, minOutput: q.minOutput, bps: config.feeBps, own: config.wallet == m.authority) : 0
        return PredictSwapPlan(quote: q, appFee: fee)
    }
}

public extension PredictQuote {
    private var yesSide: Bool { direction == .usdcToYes || direction == .yesToUsdc || direction == .noToYes }
    var yesBefore: Double { yesSide ? priceBefore : 1 - priceBefore }
    var yesAfter: Double { yesSide ? priceAfter : 1 - priceAfter }
    func price(_ o: Outcome) -> (before: Double, after: Double) { o == .yes ? (yesBefore, yesAfter) : (1 - yesBefore, 1 - yesAfter) }
    var moveCents: Int { Int((abs(yesAfter - yesBefore) * 100).rounded()) }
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
    func page(_ network: String, wallet: String?, cursor: String?, status: PredictStatusFilter) async throws -> PredictPage
    func programMarkets(_ network: String) async throws -> [ChainMarket]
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

    public func page(_ network: String, wallet: String?, cursor: String?, status: PredictStatusFilter) async throws -> PredictPage {
        var c = URLComponents(url: endpoint.base.appendingPathComponent("v1/markets"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "network", value: network), URLQueryItem(name: "status", value: status.rawValue)] + (wallet.map { [URLQueryItem(name: "wallet", value: $0)] } ?? [])
            + (cursor.map { [URLQueryItem(name: "cursor", value: $0)] } ?? [])
        guard let u = c?.url else { throw SolanaRPCError.badResponse }
        let (d, resp) = try await endpoint.session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15))
        guard let code = (resp as? HTTPURLResponse)?.statusCode else { throw SolanaRPCError.badResponse }
        guard code == 200 else { throw SolanaRPCError.http(code) }
        return try PredictPage.parse(d, network: network)
    }

    public func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?] { try await rpc(network).accounts(keys) }
    public func programMarkets(_ network: String) async throws -> [ChainMarket] {
        try await rpc(network).predictMarkets().filter { PredictProgram.marketAddress($0.marketID) == $0.address }
    }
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
