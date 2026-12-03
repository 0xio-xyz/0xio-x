import Foundation
import XKit

struct PredictDraft: Equatable {
    let market: String
    let side: Outcome
    var amount: String
    var reviewing: Bool
}

struct PreparedBuy: Equatable {
    let trade: PredictTrade
    let plan: PredictBuyPlan
    let config: PredictConfig
    let feeAccountExists: Bool
    let rent: UInt64
}

struct PreparedClaim: Equatable {
    let claim: PredictClaim
    let rent: UInt64
}

enum PredictFail: Equatable { case slippage, rejected, onChain }

enum PredictJobState: Equatable { case pending, confirmed(seconds: Int), failed(PredictFail), notConfirmed }

struct PredictJob: Equatable {
    let market: String
    let claim: Bool
    let side: Outcome
    let amount: UInt64
    var signature: String?
    var state: PredictJobState
}

enum PredictPrepareError: Error, Equatable { case unavailable, closed, notEnoughUSDC, notEnoughSOL, nothingToClaim }

@MainActor @Observable
final class PredictStore {
    let source: (any PredictChainSource)?
    let auth: any AuthService
    private(set) var scope: Scope?
    private(set) var markets: [PredictListed] = []
    private(set) var held: [PredictListed] = []
    private(set) var next: String?
    private(set) var loaded = false
    private(set) var failed = false
    private(set) var loadingMore = false
    private(set) var sol: UInt64?
    private(set) var usdc: UInt64?
    private(set) var holdings: [String: PredictHolding] = [:]
    private(set) var config: PredictConfig?
    var draft: PredictDraft?
    var job: PredictJob?
    private var known: [String: PredictListed] = [:]

    init(source: (any PredictChainSource)?, auth: any AuthService) {
        self.source = source
        self.auth = auth
    }

    var chain: String? { scope.flatMap(PredictNetwork.chain) }
    var networkLabel: String { chain.map(PredictNetwork.label) ?? "" }
    var list: [PredictListed] { markets + held }
    func listed(_ id: String) -> PredictListed? { known[id] }
    func holding(_ id: String) -> PredictHolding? { holdings[id] }
    var collateral: PublicKey? { list.first?.market.collateralMint }

    func positions(at now: Date) -> [PredictPositionItem] {
        let t = Int64(now.timeIntervalSince1970)
        let items = list.flatMap { l -> [PredictPositionItem] in
            guard let h = holdings[l.id] else { return [] }
            return [(Outcome.yes, h.yes), (.no, h.no)].filter { $0.1 > 0 }.map { PredictPositionItem(listed: l, side: $0.0, shares: $0.1) }
        }
        return items.sorted { ($0.rank(t), $0.listed.market.endTS) < ($1.rank(t), $1.listed.market.endTS) }
    }

    func start(_ s: Scope) async {
        scope = s
        markets = []
        held = []
        next = nil
        known = [:]
        holdings = [:]
        sol = nil
        usdc = nil
        config = nil
        job = nil
        draft = nil
        loaded = false
        failed = false
        await refresh()
    }

    func stop() {
        scope = nil
        markets = []
        held = []
        known = [:]
        holdings = [:]
        sol = nil
        usdc = nil
        config = nil
        job = nil
        draft = nil
    }

    func refresh() async {
        guard let s = scope, let chain, let source else { failed = true; loaded = true; return }
        async let cfg = try? source.config(chain)
        do {
            let p = try await source.page(chain, wallet: s.address, cursor: nil)
            guard scope == s else { return }
            markets = p.markets
            if let h = p.held { held = h }
            next = p.next
            p.markets.forEach { known[$0.id] = $0 }
            held.forEach { known[$0.id] = $0 }
            failed = false
        } catch {
            if scope == s { failed = markets.isEmpty }
        }
        let c = await cfg
        if scope == s { config = c; loaded = true }
        await refreshWallet()
    }

    func loadMore() async {
        guard let s = scope, let chain, let source, let cursor = next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let p = try? await source.page(chain, wallet: nil, cursor: cursor), scope == s else { return }
        let have = Set(markets.map(\.id))
        let fresh = p.markets.filter { !have.contains($0.id) }
        markets += fresh
        fresh.forEach { known[$0.id] = $0 }
        next = p.next
        await refreshWallet(fresh.map(\.market))
    }

    func refreshWallet(_ only: [ChainMarket]? = nil) async {
        guard let s = scope, let chain, let source, let owner = PublicKey(base58: s.address) else { return }
        let ms = only ?? list.map(\.market)
        var keys: [PublicKey] = []
        let mint = collateral
        if only == nil, let mint, let a = PublicKey.associatedTokenAddress(owner: owner, mint: mint) { keys.append(a) }
        for m in ms {
            guard let y = PublicKey.associatedTokenAddress(owner: owner, mint: m.yesMint), let n = PublicKey.associatedTokenAddress(owner: owner, mint: m.noMint) else { return }
            keys += [y, n]
        }
        guard let data = try? await source.accounts(chain, keys), data.count == keys.count, scope == s else { return }
        var i = 0
        if only == nil, mint != nil { usdc = TokenAccount.amount(data[0]); i = 1 }
        for m in ms {
            holdings[m.id] = PredictHolding(market: m.address, yes: TokenAccount.amount(data[i]), no: TokenAccount.amount(data[i + 1]))
            i += 2
        }
        if only == nil, let b = try? await source.balance(chain, s.address), scope == s { sol = b }
    }

    func estimate(_ id: String, side: Outcome, total: UInt64, now: Date = Date()) -> PredictBuyPlan? {
        guard let m = known[id]?.market, let c = config else { return nil }
        return PredictBuyPlan.make(m, side: side, total: total, config: c, feeAccountExists: true, at: Int64(now.timeIntervalSince1970))
    }

    func rentNeeded(_ id: String) -> UInt64 {
        guard let h = holdings[id] else { return 2 * PredictCosts.tokenAccountRent }
        return h.yes == 0 && h.no == 0 ? 2 * PredictCosts.tokenAccountRent : 0
    }

    func prepareBuy(_ id: String, side: Outcome, total: UInt64) async throws -> PreparedBuy {
        guard let s = scope, let chain, let source, let addr = PublicKey(base58: id), let owner = PublicKey(base58: s.address) else { throw PredictPrepareError.unavailable }
        let c: PredictConfig
        do { c = try await source.config(chain) } catch { throw PredictPrepareError.unavailable }
        config = c
        guard let wallet = c.wallet else { throw PredictPrepareError.unavailable }
        let m = try await source.market(chain, addr)
        let now = Int64(Date().timeIntervalSince1970)
        guard m.open(at: now) else { throw PredictPrepareError.closed }
        guard let feeATA = PublicKey.associatedTokenAddress(owner: wallet, mint: m.collateralMint),
              let ua = PublicKey.associatedTokenAddress(owner: owner, mint: m.collateralMint),
              let uy = PublicKey.associatedTokenAddress(owner: owner, mint: m.yesMint),
              let un = PublicKey.associatedTokenAddress(owner: owner, mint: m.noMint) else { throw PredictPrepareError.unavailable }
        let acc = try await source.accounts(chain, [feeATA, ua, uy, un])
        let lamports = try await source.balance(chain, s.address)
        let feeExists = acc[0] != nil
        let rent = UInt64(acc[2] == nil ? 1 : 0) * PredictCosts.tokenAccountRent + UInt64(acc[3] == nil ? 1 : 0) * PredictCosts.tokenAccountRent
        guard let plan = PredictBuyPlan.make(m, side: side, total: total, config: c, feeAccountExists: feeExists, at: now) else { throw PredictPrepareError.closed }
        guard TokenAccount.amount(acc[1]) >= plan.total else { throw PredictPrepareError.notEnoughUSDC }
        guard lamports >= PredictCosts.signatureFee + rent else { throw PredictPrepareError.notEnoughSOL }
        let trade = try PredictTrade.build(scope: s, market: m, quote: plan.quote, blockhash: try await source.blockhash(chain), network: chain, config: c, feeAccountExists: feeExists)
        return PreparedBuy(trade: trade, plan: plan, config: c, feeAccountExists: feeExists, rent: rent)
    }

    func prepareClaim(_ id: String) async throws -> PreparedClaim {
        guard let s = scope, let chain, let source, let addr = PublicKey(base58: id), let owner = PublicKey(base58: s.address) else { throw PredictPrepareError.unavailable }
        let m = try await source.market(chain, addr)
        guard m.resolved, let w = m.winner,
              let ua = PublicKey.associatedTokenAddress(owner: owner, mint: m.collateralMint),
              let uy = PublicKey.associatedTokenAddress(owner: owner, mint: m.yesMint),
              let un = PublicKey.associatedTokenAddress(owner: owner, mint: m.noMint) else { throw PredictPrepareError.nothingToClaim }
        let acc = try await source.accounts(chain, [ua, uy, un])
        let shares = TokenAccount.amount(w == .yes ? acc[1] : acc[2])
        guard shares > 0 else { throw PredictPrepareError.nothingToClaim }
        let rent = UInt64(acc.filter { $0 == nil }.count) * PredictCosts.tokenAccountRent
        guard try await source.balance(chain, s.address) >= PredictCosts.signatureFee + rent else { throw PredictPrepareError.notEnoughSOL }
        let claim = try PredictClaim.build(scope: s, market: m, winning: shares, blockhash: try await source.blockhash(chain), network: chain)
        return PreparedClaim(claim: claim, rent: rent)
    }

    func submitBuy(_ p: PreparedBuy, bound: Scope?) async {
        guard let chain, let source else { return }
        let t = p.trade
        job = PredictJob(market: t.market.id, claim: false, side: t.review.side, amount: t.quote.minOutput, state: .pending)
        do {
            try t.assertScope(bound, network: chain)
            try t.assertScope(scope, network: chain)
            let again = try PredictTrade.build(scope: t.scope, market: t.market, quote: t.quote, blockhash: try await source.blockhash(chain), network: chain, config: p.config, feeAccountExists: p.feeAccountExists)
            guard again.appFee == t.appFee, again.quote == t.quote else { throw TransactionError.scope }
            await send(again.message, payer: again.payer, chain: chain, source: source)
        } catch {
            job?.state = .failed(.rejected)
        }
    }

    func submitClaim(_ p: PreparedClaim, bound: Scope?) async {
        guard let chain, let source else { return }
        let c = p.claim
        job = PredictJob(market: c.market.id, claim: true, side: c.market.winner ?? .yes, amount: c.shares, state: .pending)
        do {
            try c.assertScope(bound, network: chain)
            try c.assertScope(scope, network: chain)
            let again = try PredictClaim.build(scope: c.scope, market: c.market, winning: c.shares, blockhash: try await source.blockhash(chain), network: chain)
            await send(again.message, payer: again.payer, chain: chain, source: source)
        } catch {
            job?.state = .failed(.rejected)
        }
    }

    private func send(_ msg: LegacyMessage, payer: PublicKey, chain: String, source: any PredictChainSource) async {
        let started = Date()
        let tx: [UInt8]
        do {
            let raw = try await auth.signSolana(msg.unsigned, address: payer.base58)
            tx = auth.isMock ? raw : try msg.signed(raw, by: payer)
        } catch {
            job?.state = .failed(.rejected)
            return
        }
        if let e = try? await source.simulate(chain, tx) {
            job?.state = PredictFailure.slippage(e) ? .failed(.slippage) : .failed(.rejected)
            return
        }
        let sig: String
        do { sig = try await source.send(chain, tx) } catch PredictSendError.rejected(let m) {
            job?.state = PredictFailure.slippage(m) ? .failed(.slippage) : .failed(.rejected)
            return
        } catch {
            job?.signature = LegacyMessage.signature(tx)
            job?.state = .notConfirmed
            return
        }
        job?.signature = sig
        for _ in 0..<40 {
            try? await Task.sleep(for: .milliseconds(1500))
            switch (try? await source.status(chain, sig)) ?? .unknown {
            case .confirmed:
                job?.state = .confirmed(seconds: max(1, Int(Date().timeIntervalSince(started).rounded())))
                await refreshWallet()
                return
            case .failed:
                job?.state = .failed(.onChain)
                await refreshWallet()
                return
            case .unknown: continue
            }
        }
        job?.state = .notConfirmed
    }
}

struct PredictPositionItem: Identifiable, Equatable {
    let listed: PredictListed
    let side: Outcome
    let shares: UInt64
    var id: String { listed.id + ":" + side.rawValue }
    var market: ChainMarket { listed.market }
    var claimable: Bool { market.resolved && market.winner == side }

    func rank(_ now: Int64) -> Int {
        if claimable { return 0 }
        if market.open(at: now) { return market.endTS - now < 86400 ? 1 : 2 }
        return market.resolved ? 4 : 3
    }
}

enum PredictUnits {
    static func usdc(_ v: UInt64) -> Double { Double(v) / 1_000_000 }
    static func sol(_ v: UInt64) -> Double { Double(v) / 1_000_000_000 }
    static func cents(_ v: Double) -> UInt64 { UInt64((v * 1_000_000).rounded(.down)) }
}
