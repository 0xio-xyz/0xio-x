import Foundation
import XKit

enum WorldProblem: Error, Equatable {
    case unavailable, closed, notEnough(String), notEnoughSOL, noRoute, priceMoved, expired, check

    var text: String {
        switch self {
        case .unavailable: "World unavailable"
        case .closed: "Trading closed"
        case .notEnough(let s): "Not enough " + s
        case .notEnoughSOL: "Not enough SOL for the network fee"
        case .noRoute: "No price for this amount"
        case .priceMoved: "Price moved, review again"
        case .expired: "Quote expired"
        case .check: "Could not check this trade"
        }
    }
}

extension WorldStore {
    static let slippageBps: UInt16 = 100
    static let freshSeconds: TimeInterval = 40
    static let keepLamports: UInt64 = 3_000_000

    var user: PublicKey? { scope.flatMap { $0.network == "solana-mainnet" ? PublicKey(base58: $0.address) : nil } }

    func holding(_ ticker: String, _ side: Outcome) -> UInt64 {
        positions.filter { $0.marketTicker == ticker && $0.side == side }.reduce(0) { $0 + $1.size }
    }

    var value: Double {
        let held = positions.reduce(0.0) { $0 + Double($1.marketValue ?? 0) } / 1_000_000
        return held + PredictUnits.usdc(cash ?? 0)
    }

    func recentRedemptions(_ now: Date) -> [WorldRedemption] {
        let t = Int64(now.timeIntervalSince1970)
        return Array(redeemed.filter { t - $0.time < 7 * 86_400 }.prefix(5))
    }

    func balance(_ pay: WorldPay) -> UInt64? { pay == .cash ? cash : usdc }

    func refreshBalances() async {
        guard let s = scope, let trade, let user, let c = chain?.trade,
              let cashAta = PublicKey.associatedTokenAddress(owner: user, mint: c.settlementMint, tokenProgram: SwapProgram.token2022),
              let usdcAta = PublicKey.associatedTokenAddress(owner: user, mint: WorldMints.usdc) else { return }
        async let a = try? trade.tokenAccounts([cashAta, usdcAta])
        async let l = try? trade.lamports(user)
        let (accounts, lamports) = await (a, l)
        guard scope == s else { return }
        if let accounts, accounts.count == 2 { cash = TokenAccount.amount(accounts[0]); usdc = TokenAccount.amount(accounts[1]) }
        if let lamports { sol = lamports }
    }

    func request(_ d: WorldDraft, units: UInt64) -> WorldOrderRequest? {
        guard let user, let c = chain?.trade, let m = listed(d.ticker), let l = m.ledger(c.settlementMint.base58),
              let outcome = PublicKey(base58: d.side == .yes ? l.yesMint : l.noMint), units > 0 else { return nil }
        let pay = d.pay == .cash ? c.settlementMint : WorldMints.usdc
        return d.kind == .buy
            ? WorldOrderRequest(user: user, input: pay, output: outcome, amount: units, slippageBps: Self.slippageBps)
            : WorldOrderRequest(user: user, input: outcome, output: c.settlementMint, amount: units, slippageBps: Self.slippageBps)
    }

    func quote(_ r: WorldOrderRequest) async throws -> WorldOrder {
        guard let trade else { throw WorldProblem.unavailable }
        do {
            return try await Task.detached(priority: .userInitiated) { try await trade.order(r) }.value
        } catch is WorldOrderFailure { throw WorldProblem.noRoute }
    }

    func mint(_ key: PublicKey) async throws -> SwapMint {
        if let m = mints[key] { return m }
        guard let trade else { throw WorldProblem.unavailable }
        let m = try await trade.mint(key)
        guard m.decimals == 6 else { throw WorldProblem.check }
        mints[key] = m
        return m
    }

    // Everything the review shows is proven from the transaction itself, the chain and a simulation before the slide appears.
    func prepare(_ d: WorldDraft, units: UInt64) async throws -> PreparedWorld {
        guard let s = scope, let source, let trade, let chain, let c = chain.trade, let user else { throw WorldProblem.unavailable }
        if let fresh = try? await source.market(d.ticker), scope == s { markets[d.ticker] = fresh }
        guard let m = listed(d.ticker), m.live else { throw WorldProblem.closed }
        guard let r = request(d, units: units) else { throw WorldProblem.unavailable }
        if d.kind == .buy, units > balance(d.pay) ?? 0 { throw WorldProblem.notEnough(d.pay == .cash ? "CASH" : "USDC") }
        if d.kind == .sell, units > holding(d.ticker, d.side) { throw WorldProblem.notEnough("shares") }
        do { try await source.verify(m, chain: chain) } catch { throw WorldProblem.check }
        let order = try await quote(r)
        let review: WorldTradeReview, tx: V0Transaction
        do {
            tx = try V0Transaction(order.transaction)
            let tables = try await trade.tables(tx.tables)
            let inMint = try await mint(r.input), outMint = try await mint(r.output)
            review = try WorldTrade.review(tx, tables: tables, order: order, market: m, side: d.side, kind: d.kind, config: c, inProgram: inMint.program, outProgram: outMint.program)
        } catch let e as WorldProblem { throw e } catch { throw WorldProblem.check }
        let lamports = try await trade.lamports(user)
        guard lamports >= review.networkFee + Self.keepLamports else { throw WorldProblem.notEnoughSOL }
        let before = try await trade.tokenAccounts([review.inAccount, review.outAccount])
        let sim = try await trade.simulate(tx.bytes, accounts: [review.inAccount, review.outAccount])
        if let e = sim.error {
            throw e.contains("InsufficientFunds") || e.contains("insufficient") ? WorldProblem.notEnough(d.kind == .sell ? "shares" : d.pay == .cash ? "CASH" : "USDC")
                : e.contains("AccountNotFound") ? WorldProblem.notEnoughSOL : WorldProblem.priceMoved
        }
        do {
            try WorldTrade.simulated(review, before: (TokenAccount.amount(before.first ?? nil), TokenAccount.amount(before.last ?? nil)), after: (sim.accounts.first ?? nil, sim.accounts.last ?? nil))
        } catch { throw WorldProblem.check }
        guard scope == s else { throw TransactionError.scope }
        return PreparedWorld(scope: s, ticker: d.ticker, order: order, tx: tx, review: review, at: Date())
    }

    func submit(_ p: PreparedWorld, bound: Scope?) async {
        let r = p.review
        let action: PredictAction = r.kind == .buy ? .buy : .sell
        job = PredictJob(market: p.ticker, action: action, side: r.side, amount: r.minimum, state: .pending, world: true)
        guard let trade, let user = PublicKey(base58: p.scope.address), bound == p.scope, scope == p.scope, p.scope.network == "solana-mainnet",
              p.tx.payer == user, Date().timeIntervalSince(p.at) < Self.freshSeconds else {
            job?.state = .failed(.rejected)
            return
        }
        let started = Date()
        let signed: [UInt8]
        do {
            let raw = try await auth.signSolana(p.tx.bytes, address: user.base58)
            signed = auth.isMock ? raw : try p.tx.signed(raw, by: user)
        } catch {
            job?.state = .failed(.rejected)
            return
        }
        guard scope == p.scope else { job?.state = .failed(.rejected); return }
        let sig: String
        do { sig = try await trade.send(signed) } catch WorldSendError.unclear(let s) {
            guard let s else { job?.state = .notConfirmed; return }
            sig = s
        } catch {
            job?.state = .failed(.rejected)
            return
        }
        job?.signature = sig
        let deadline = Int64(Date().timeIntervalSince1970) + 90
        switch await WorldWatch.run(signature: sig, lastValidBlockHeight: p.order.lastValidBlockHeight, source: trade, deadline: deadline) {
        case .confirmed: job?.state = .confirmed(seconds: max(1, Int(Date().timeIntervalSince(started).rounded())))
        case .failed: job?.state = .failed(.onChain)
        case .expired: job?.state = .failed(.rejected)
        case .notConfirmed: job?.state = .notConfirmed
        }
        guard scope == p.scope else { return }
        await refreshPositions()
    }
}
