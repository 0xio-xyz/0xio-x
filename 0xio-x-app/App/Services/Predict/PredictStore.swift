import Foundation
import XKit

struct PredictDraft: Equatable {
    let market: String
    var side: Outcome
    var amount: String
    var reviewing: Bool
    var action: PredictAction = .buy
}

struct PreparedBuy: Equatable {
    let trade: PredictTrade
    let plan: PredictBuyPlan
    let config: PredictConfig
    let feeAccountExists: Bool
    let rent: UInt64
}

struct PreparedSwap: Equatable {
    let trade: PredictTrade
    let plan: PredictSwapPlan
    let action: PredictAction
    let side: Outcome
    let config: PredictConfig
    let feeAccountExists: Bool
    let rent: UInt64
}

struct PreparedClaim: Equatable {
    let claim: PredictClaim
    let rent: UInt64
}

struct PreparedRedeem: Equatable {
    let redeem: PredictRedeem
    let rent: UInt64
}

enum PredictFail: Equatable { case slippage, rejected, onChain }

enum PredictJobState: Equatable { case pending, confirmed(seconds: Int), failed(PredictFail), notConfirmed }

struct PredictJob: Equatable {
    let market: String
    let action: PredictAction
    let side: Outcome
    let amount: UInt64
    var signature: String?
    var state: PredictJobState
    var world = false
    var claim: Bool { action == .claim }
    var paysUSDC: Bool { action == .claim || action == .redeem || action == .sell }
}

enum PredictPrepareError: Error, Equatable { case unavailable, closed, notEnoughUSDC, notEnoughSOL, nothingToClaim, notEnoughShares, nothingToRedeem }

struct PredictPricePath: Equatable {
    let points: [ChartPoint]
    func price(at t: Int64) -> Double? {
        let x = Double(t)
        guard let first = points.first, first.time <= x + 900 else { return nil }
        return points.last { $0.time <= x }?.price ?? first.price
    }
    func window(_ from: Int64, _ to: Int64) -> [ChartPoint] { points.filter { $0.time >= Double(from) && $0.time <= Double(to) } }
}

@MainActor @Observable
final class PredictStore {
    let source: (any PredictChainSource)?
    let auth: any AuthService
    let world: WorldStore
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
    private(set) var rent: SolanaRent?
    private(set) var paths: [String: PredictPricePath] = [:]
    var draft: PredictDraft?
    var job: PredictJob?
    private var known: [String: PredictListed] = [:]
    @ObservationIgnored private var pathsLoading: Set<String> = []

    init(source: (any PredictChainSource)?, auth: any AuthService) {
        self.source = source
        self.auth = auth
        let live = AppConfig.predict.map { WorldLiveSource(endpoint: $0, store: WorldChainStore(suite: "")) }
        world = WorldStore(source: live, trade: live, auth: auth)
    }

    var chain: String? { scope.flatMap(PredictNetwork.chain) }
    var networkLabel: String { chain.map(PredictNetwork.label) ?? "" }
    var list: [PredictListed] { markets + held.filter { h in !markets.contains { $0.id == h.id } } }
    func listed(_ id: String) -> PredictListed? { known[id] }
    func holding(_ id: String) -> PredictHolding? { holdings[id] }
    var collateral: PublicKey? { list.first?.market.collateralMint }
    func board(at now: Date) -> PredictBoard { PredictBoard.make(list, at: Int64(now.timeIntervalSince1970)) }

    func positions(at now: Date) -> [PredictPositionItem] {
        let t = Int64(now.timeIntervalSince1970)
        let items = list.flatMap { l -> [PredictPositionItem] in
            guard let h = holdings[l.id] else { return [] }
            return [(Outcome.yes, h.yes), (.no, h.no)].filter { $0.1 > 0 }.map { PredictPositionItem(listed: l, side: $0.0, shares: $0.1) }
        }
        return items.sorted { ($0.rank(t), $0.listed.market.endTS) < ($1.rank(t), $1.listed.market.endTS) }
    }

    func claimable(at now: Date) -> UInt64 { positions(at: now).filter(\.claimable).reduce(0) { $0 + $1.shares } }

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
        rent = nil
        job = nil
        draft = nil
        loaded = false
        failed = false
        Task { await world.start(s) }
        await refresh()
    }

    func stop() {
        scope = nil
        world.stop()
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
        if world.loaded { Task { await world.refresh() } }
        guard let s = scope, let chain, let source else { failed = true; loaded = true; return }
        async let cfg = try? source.config(chain)
        var page = try? await source.page(chain, wallet: s.address, cursor: nil, status: .all)
        if page?.status == nil, let all = try? await programPage(chain, source: source) {
            page = PredictPage(markets: all, held: [], next: nil, status: .all)
        }
        if page == nil, scope == s {
            try? await Task.sleep(for: .seconds(2))
            page = try? await source.page(chain, wallet: s.address, cursor: nil, status: .all)
        }
        guard scope == s else { return }
        if let p = page {
            markets = p.markets
            if let h = p.held { held = h }
            next = p.next
            p.markets.forEach { known[$0.id] = $0 }
            held.forEach { known[$0.id] = $0 }
            failed = false
        } else {
            failed = markets.isEmpty
        }
        let c = await cfg
        if scope == s { config = c; loaded = true }
        if rent == nil, let d = try? await source.accounts(chain, [.rentSysvar]).first, scope == s { rent = SolanaRent(d) }
        await refreshWallet()
    }

    private func programPage(_ chain: String, source: any PredictChainSource) async throws -> [PredictListed] {
        let ms = try await source.programMarkets(chain).filter(\.listed)
        let acc = try await source.accounts(chain, PredictPage.keys(ms))
        guard acc.count == 3 * ms.count else { throw SolanaRPCError.badResponse }
        return PredictPage.listed(ms, accounts: acc)
    }

    func loadMore() async {
        guard let s = scope, let chain, let source, let cursor = next, !loadingMore else { return }
        loadingMore = true
        defer { loadingMore = false }
        guard let p = try? await source.page(chain, wallet: nil, cursor: cursor, status: .all), scope == s else { return }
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
        #if DEBUG
        if let h = DebugScene.arg("-XPredictHeld")?.split(separator: ",").compactMap({ UInt64($0) }), h.count == 2, let id = DebugScene.arg("-XMkt"), let m = known[id] {
            holdings[id] = PredictHolding(market: m.market.address, yes: h[0], no: h[1])
        }
        #endif
        if only == nil, let b = try? await source.balance(chain, s.address), scope == s { sol = b }
    }

    static func range(for seconds: Double) -> ChartRange { seconds <= 86_000 ? .day : seconds <= 7 * 86_400 ? .week : .month }

    func path(_ symbol: String, from start: Int64, now: Date) -> PredictPricePath? {
        let r = Self.range(for: now.timeIntervalSince1970 - Double(start))
        let key = symbol + ":" + r.rawValue
        if let p = paths[key] { return p }
        guard !pathsLoading.contains(key), let client = AppConfig.prices else { return nil }
        pathsLoading.insert(key)
        Task {
            defer { pathsLoading.remove(key) }
            guard let c = try? await client.chart(symbol, r), !c.points.isEmpty else { return }
            paths[key] = PredictPricePath(points: c.points.sorted { $0.time < $1.time })
        }
        return nil
    }

    func estimate(_ id: String, side: Outcome, total: UInt64, now: Date = Date()) -> PredictBuyPlan? {
        guard let m = known[id]?.market, let c = config else { return nil }
        return PredictBuyPlan.make(m, side: side, total: total, config: c, feeAccountExists: true, at: Int64(now.timeIntervalSince1970))
    }

    func estimateSwap(_ id: String, _ action: PredictAction, side: Outcome, shares: UInt64, now: Date = Date()) -> PredictSwapPlan? {
        guard let m = known[id]?.market, let c = config else { return nil }
        return PredictSwapPlan.make(m, action, side: side, shares: shares, config: c, feeAccountExists: true, at: Int64(now.timeIntervalSince1970))
    }

    func rentNeeded(_ id: String) -> UInt64 {
        let each = rent?.tokenAccount ?? 0
        guard let h = holdings[id] else { return 2 * each }
        return h.yes == 0 && h.no == 0 ? 2 * each : 0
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
        let acc = try await source.accounts(chain, [feeATA, ua, uy, un, .rentSysvar])
        guard let r = SolanaRent(acc[4]) else { throw PredictPrepareError.unavailable }
        self.rent = r
        let lamports = try await source.balance(chain, s.address)
        let feeExists = acc[0] != nil
        let rent = UInt64(acc[2] == nil ? 1 : 0) * r.tokenAccount + UInt64(acc[3] == nil ? 1 : 0) * r.tokenAccount
        guard let plan = PredictBuyPlan.make(m, side: side, total: total, config: c, feeAccountExists: feeExists, at: now) else { throw PredictPrepareError.closed }
        guard TokenAccount.amount(acc[1]) >= plan.total else { throw PredictPrepareError.notEnoughUSDC }
        guard lamports >= PredictCosts.signatureFee + rent else { throw PredictPrepareError.notEnoughSOL }
        let trade = try PredictTrade.build(scope: s, market: m, quote: plan.quote, blockhash: try await source.blockhash(chain), network: chain, config: c, feeAccountExists: feeExists)
        return PreparedBuy(trade: trade, plan: plan, config: c, feeAccountExists: feeExists, rent: rent)
    }

    func prepareSwap(_ id: String, _ action: PredictAction, side: Outcome, shares: UInt64) async throws -> PreparedSwap {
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
        let acc = try await source.accounts(chain, [feeATA, ua, uy, un, .rentSysvar])
        guard let r = SolanaRent(acc[4]) else { throw PredictPrepareError.unavailable }
        self.rent = r
        guard TokenAccount.amount(side == .yes ? acc[2] : acc[3]) >= shares, shares > 0 else { throw PredictPrepareError.notEnoughShares }
        let feeExists = acc[0] != nil
        let missing = action == .sell ? [acc[1]] : [side == .yes ? acc[3] : acc[2]]
        let rent = UInt64(missing.filter { $0 == nil }.count) * r.tokenAccount
        guard try await source.balance(chain, s.address) >= PredictCosts.signatureFee + rent else { throw PredictPrepareError.notEnoughSOL }
        guard let plan = PredictSwapPlan.make(m, action, side: side, shares: shares, config: c, feeAccountExists: feeExists, at: now) else { throw PredictPrepareError.closed }
        let trade = try PredictTrade.build(scope: s, market: m, quote: plan.quote, blockhash: try await source.blockhash(chain), network: chain, config: c, feeAccountExists: feeExists)
        guard trade.appFee == plan.appFee else { throw PredictPrepareError.unavailable }
        return PreparedSwap(trade: trade, plan: plan, action: action, side: side, config: c, feeAccountExists: feeExists, rent: rent)
    }

    func prepareClaim(_ id: String) async throws -> PreparedClaim {
        guard let s = scope, let chain, let source, let addr = PublicKey(base58: id), let owner = PublicKey(base58: s.address) else { throw PredictPrepareError.unavailable }
        let m = try await source.market(chain, addr)
        guard m.resolved, let w = m.winner,
              let ua = PublicKey.associatedTokenAddress(owner: owner, mint: m.collateralMint),
              let uy = PublicKey.associatedTokenAddress(owner: owner, mint: m.yesMint),
              let un = PublicKey.associatedTokenAddress(owner: owner, mint: m.noMint) else { throw PredictPrepareError.nothingToClaim }
        let acc = try await source.accounts(chain, [ua, uy, un, .rentSysvar])
        let shares = TokenAccount.amount(w == .yes ? acc[1] : acc[2])
        guard shares > 0 else { throw PredictPrepareError.nothingToClaim }
        guard let r = SolanaRent(acc[3]) else { throw PredictPrepareError.unavailable }
        self.rent = r
        let rent = UInt64(acc.prefix(3).filter { $0 == nil }.count) * r.tokenAccount
        guard try await source.balance(chain, s.address) >= PredictCosts.signatureFee + rent else { throw PredictPrepareError.notEnoughSOL }
        let claim = try PredictClaim.build(scope: s, market: m, winning: shares, blockhash: try await source.blockhash(chain), network: chain)
        return PreparedClaim(claim: claim, rent: rent)
    }

    func prepareRedeem(_ id: String) async throws -> PreparedRedeem {
        guard let s = scope, let chain, let source, let addr = PublicKey(base58: id), let owner = PublicKey(base58: s.address) else { throw PredictPrepareError.unavailable }
        let m = try await source.market(chain, addr)
        guard let ua = PublicKey.associatedTokenAddress(owner: owner, mint: m.collateralMint),
              let uy = PublicKey.associatedTokenAddress(owner: owner, mint: m.yesMint),
              let un = PublicKey.associatedTokenAddress(owner: owner, mint: m.noMint) else { throw PredictPrepareError.unavailable }
        let acc = try await source.accounts(chain, [ua, uy, un, m.vault, .rentSysvar])
        let pairs = min(TokenAccount.amount(acc[1]), TokenAccount.amount(acc[2]), TokenAccount.amount(acc[3]))
        guard pairs > 0 else { throw PredictPrepareError.nothingToRedeem }
        guard let r = SolanaRent(acc[4]) else { throw PredictPrepareError.unavailable }
        self.rent = r
        let rent = acc[0] == nil ? r.tokenAccount : 0
        guard try await source.balance(chain, s.address) >= PredictCosts.signatureFee + rent else { throw PredictPrepareError.notEnoughSOL }
        let redeem = try PredictRedeem.build(scope: s, market: m, pairs: pairs, blockhash: try await source.blockhash(chain), network: chain)
        return PreparedRedeem(redeem: redeem, rent: rent)
    }

    func submitBuy(_ p: PreparedBuy, bound: Scope?) async {
        guard let chain, let source else { return }
        let t = p.trade
        job = PredictJob(market: t.market.id, action: .buy, side: t.review.side, amount: t.quote.minOutput, state: .pending)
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

    func submitSwap(_ p: PreparedSwap, bound: Scope?) async {
        guard let chain, let source else { return }
        let t = p.trade
        let amount = p.action == .sell ? p.plan.minimumNet : t.quote.minOutput
        job = PredictJob(market: t.market.id, action: p.action, side: p.side, amount: amount, state: .pending)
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
        job = PredictJob(market: c.market.id, action: .claim, side: c.market.winner ?? .yes, amount: c.shares, state: .pending)
        do {
            try c.assertScope(bound, network: chain)
            try c.assertScope(scope, network: chain)
            let again = try PredictClaim.build(scope: c.scope, market: c.market, winning: c.shares, blockhash: try await source.blockhash(chain), network: chain)
            await send(again.message, payer: again.payer, chain: chain, source: source)
        } catch {
            job?.state = .failed(.rejected)
        }
    }

    func submitRedeem(_ p: PreparedRedeem, bound: Scope?) async {
        guard let chain, let source else { return }
        let r = p.redeem
        job = PredictJob(market: r.market.id, action: .redeem, side: .yes, amount: r.pairs, state: .pending)
        do {
            try r.assertScope(bound, network: chain)
            try r.assertScope(scope, network: chain)
            let again = try PredictRedeem.build(scope: r.scope, market: r.market, pairs: r.pairs, blockhash: try await source.blockhash(chain), network: chain)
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
