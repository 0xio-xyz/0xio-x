#if DEBUG
import Foundation
import XKit

struct MockPredictChain: PredictChainSource {
    static let feeWallet = PublicKey(base58: "9WzDXwBbmkg8ZTbNMqUxvQRAyrZzDsGYdLVL9zYtAWWM")!
    static let other = PublicKey(base58: "DenDv9473DimiQojN8WMc86QiBDXsKPMj7p9Mu9Xmmny")!
    static let usdc = PublicKey(base58: "EPjFWdd5AufqSSqeM2qJn1fHgVr6xwE4Wo1hLSbmKXHz")!
    static let started = Int64(Date().timeIntervalSince1970)

    static func arg(_ k: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: k), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static func make(_ id: UInt64, _ name: String, yes: Double, days: Double, own: Bool, resolved: Outcome? = nil) -> ChainMarket {
        let addr = PredictProgram.marketAddress(id)!, end = started + Int64(days * 86400), l0 = 3_000_000.0
        let L = PMAMM.dynamicL(l0, timeLeft: Double(max(end - started, 1))), r = PMAMM.reserves(price: yes, L: L)
        return ChainMarket(address: addr, authority: own ? feeWallet : other, marketID: id, collateralMint: usdc, startTS: started - 86400, endTS: end, lZero: l0,
                           reserveYes: r.x, reserveNo: r.y, lastAccrualTS: started, totalLPShares: 0, resolved: resolved != nil,
                           winningSide: resolved == .yes ? 1 : resolved == .no ? 2 : 0, name: name)
    }

    static let open = [
        PredictListed(market: make(101, "SOL above $200 on Jan 31", yes: 0.34, days: 59, own: false), pool: 18_400_000_000),
        PredictListed(market: make(102, "BTC above $100,000 on Mar 31", yes: 0.27, days: 118, own: true), pool: 6_100_000_000),
    ]
    static let resolved = PredictListed(market: make(103, "SOL above $180 on Nov 30", yes: 0.5, days: -3, own: false, resolved: .yes), pool: 9_200_000_000)

    func config(_ network: String) async throws -> PredictConfig {
        PredictConfig(network: network, program: PredictProgram.id.base58, feeWallet: Self.feeWallet.base58, feeBps: 50)
    }

    func page(_ network: String, wallet: String?, cursor: String?, status: PredictStatusFilter) async throws -> PredictPage {
        if ProcessInfo.processInfo.arguments.contains("-XPredictEmpty") { return PredictPage(markets: [], held: [], next: nil, status: status) }
        return PredictPage(markets: Self.open + [Self.resolved], held: [], next: nil, status: status)
    }

    func programMarkets(_ network: String) async throws -> [ChainMarket] { (Self.open + [Self.resolved]).map(\.market) }

    func market(_ network: String, _ address: PublicKey) async throws -> ChainMarket {
        guard let m = (Self.open + [Self.resolved]).first(where: { $0.market.address == address }) else { throw SolanaRPCError.badResponse }
        return m.market
    }

    func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?] {
        let me = PublicKey(base58: MockMarketProvider.address)
        return keys.map { k in
            guard let me else { return nil }
            if k == .rentSysvar { return withUnsafeBytes(of: UInt64(3480).littleEndian, Array.init) + withUnsafeBytes(of: Double(2).bitPattern.littleEndian, Array.init) + [50] }
            if k == PublicKey.associatedTokenAddress(owner: me, mint: Self.usdc) { return TokenAccount.data(mint: Self.usdc, owner: me, amount: 212_400_000) }
            if k == PublicKey.associatedTokenAddress(owner: me, mint: Self.resolved.market.yesMint) { return TokenAccount.data(mint: Self.resolved.market.yesMint, owner: me, amount: 50_000_000) }
            if k == PublicKey.associatedTokenAddress(owner: me, mint: Self.open[1].market.noMint) { return TokenAccount.data(mint: Self.open[1].market.noMint, owner: me, amount: 120_000_000) }
            if k == PublicKey.associatedTokenAddress(owner: me, mint: Self.resolved.market.noMint) { return TokenAccount.data(mint: Self.resolved.market.noMint, owner: me, amount: 0) }
            if k == PublicKey.associatedTokenAddress(owner: Self.feeWallet, mint: Self.usdc) { return TokenAccount.data(mint: Self.usdc, owner: Self.feeWallet, amount: 0) }
            return nil
        }
    }

    func balance(_ network: String, _ address: String) async throws -> UInt64 { ProcessInfo.processInfo.arguments.contains("-XLowSOL") ? 1_000_000 : 84_000_000 }
    func blockhash(_ network: String) async throws -> PublicKey { Self.other }

    func simulate(_ network: String, _ tx: [UInt8]) async throws -> String? {
        Self.arg("-XPredictResult") == "failed" ? "InstructionError(3, Custom(6007))" : nil
    }

    func send(_ network: String, _ tx: [UInt8]) async throws -> String {
        if Self.arg("-XPredictResult") == "unclear" { throw PredictSendError.unclear }
        return "5aHiSoFtBnTyVwojoBriwijzrVbs8uVwLXyEcBaZm2jQ1sUB4wJdb5rdhqyJAV26MX1GGrYuooPoUsC9PdNUfC4D"
    }

    func status(_ network: String, _ signature: String) async throws -> PredictTxStatus {
        Self.arg("-XPredictResult") == "pending" ? .unknown : .confirmed
    }
}
#endif
