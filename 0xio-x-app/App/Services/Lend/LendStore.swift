import Foundation
import XKit

struct PreparedLend: Equatable {
    let tx: KaminoTx
    let review: KaminoReview
    let solLamports: UInt64
    let shown: Double
}

enum LendFail: Equatable { case rejected, onChain }

enum LendJobState: Equatable { case pending, confirmed(seconds: Int), failed(LendFail), notConfirmed }

struct LendJob: Equatable {
    let side: LendSide
    let reserve: String
    let symbol: String
    let amount: Double
    let all: Bool
    var signature: String?
    var state: LendJobState
}

enum LendPrepareError: Error, Equatable { case unavailable, blocked, sameAsset, overLimit, notEnough(String), notEnoughSOL, tooLarge }

@MainActor @Observable
final class LendStore {
    let source: (any KaminoChainSource)?
    let auth: any AuthService
    private(set) var scope: Scope?
    private(set) var config: KaminoConfig?
    private(set) var snapshot: KaminoSnapshot? { didSet { reservePrices = ChainPortfolio.reservePrices(snapshot) } }
    private(set) var reservePrices: [String: Double] = [:]
    private(set) var loaded = false
    private(set) var failed = false
    private(set) var stale = false
    var job: LendJob?

    init(source: (any KaminoChainSource)?, auth: any AuthService) {
        self.source = source
        self.auth = auth
    }

    var chain: String? { scope.flatMap(PredictNetwork.chain) }
    var networkLabel: String { chain.map(PredictNetwork.label) ?? "" }
    var blocked: Bool { config?.blocked ?? false }
    var reserves: [KaminoReserve] { snapshot?.reserves ?? [] }
    var markets: [KaminoReserve] { KaminoReserve.listOrder(reserves) }
    var position: KaminoPosition {
        #if DEBUG
        if AppConfig.mockData, snapshot != nil, let u = reserves.first(where: { $0.name == "USDC" }), let s = reserves.first(where: { $0.name == "SOL" }) {
            return KaminoPosition.empty.after(.deposit, u, amount: 1000, price: price(u)).after(.borrow, s, amount: 5, price: price(s))
        }
        #endif
        return snapshot?.position ?? .empty
    }
    var byAddress: [PublicKey: KaminoReserve] { snapshot?.byAddress ?? [:] }

    func position(_ r: KaminoReserve) -> KaminoPosition {
        #if DEBUG
        if AppConfig.mockData, snapshot?.market(r.address)?.address == snapshot?.markets.first?.address { return position }
        #endif
        return snapshot?.position(r.address) ?? .empty
    }

    // The market closest to liquidation, for its liquidation price and the asset that moves it.
    var weakest: KaminoPosition {
        snapshot?.markets.map(\.position).filter { $0.health != nil }.min { $0.health! < $1.health! } ?? position
    }

    var marketPositions: [KaminoPosition] {
        #if DEBUG
        if AppConfig.mockData, snapshot != nil { return [position] }
        #endif
        return snapshot?.markets.map(\.position) ?? []
    }

    func label(_ r: KaminoReserve) -> String { snapshot?.label(r) ?? r.name }

    func reserve(_ key: String) -> KaminoReserve? {
        if let k = PublicKey(base58: key), let r = byAddress[k] { return r }
        return reserves.first { $0.name == key }
    }

    func price(_ r: KaminoReserve) -> Double { snapshot?.price(r.address) ?? r.marketPrice }

    var keepLamports: UInt64 {
        guard let rent = snapshot?.rent else { return 0 }
        return 4 * PredictCosts.signatureFee + rent.exempt(KaminoProgram.obligationSize) + rent.exempt(KaminoProgram.userMetadataSize) + 2 * rent.exempt(165)
    }

    func wallet(_ r: KaminoReserve) -> Double { snapshot?.walletAmount(r, keepLamports: keepLamports) ?? 0 }
    func capacity(_ side: LendSide, _ r: KaminoReserve) -> Double { position(r).capacity(side, r, price: price(r), wallet: wallet(r)) }

    func fits(_ side: LendSide, _ r: KaminoReserve) -> Bool {
        guard let s = scope, let chain, let m = snapshot?.market(r.address) else { return true }
        do {
            _ = try KaminoTx.build(scope: s, network: chain, side: side, reserve: r.address, amount: .exact(1), state: m.state, referrer: config?.referrerKey,
                                   blockhash: r.address, solLamports: 1)
        } catch TransactionError.tooLarge { return false } catch {}
        return true
    }

    func start(_ s: Scope) async {
        scope = s
        config = nil
        snapshot = nil
        job = nil
        loaded = false
        failed = false
        stale = false
        await refresh()
    }

    func stop() {
        scope = nil
        config = nil
        snapshot = nil
        job = nil
    }

    func refresh() async {
        guard let s = scope, let chain, let source else { failed = true; loaded = true; return }
        do {
            let c = try await source.config(chain)
            guard scope == s else { return }
            config = c
            let snap = try await KaminoLoader.snapshot(source, scope: s, network: chain, config: c)
            guard scope == s else { return }
            snapshot = snap
            failed = false
            stale = false
        } catch {
            if scope == s { failed = snapshot == nil; stale = true }
        }
        if scope == s { loaded = true }
    }

    func amount(_ side: LendSide, _ r: KaminoReserve, _ value: Double, max: Bool) -> KaminoAmount {
        let p = position
        switch side {
        case .withdraw where max && p.debt <= 1e-12: return .all
        case .repay where max && wallet(r) >= p.borrow(r.address) * 1.001: return .all
        default: break
        }
        let raw = UInt64((value * r.scale).rounded(.down))
        return .exact(side == .withdraw ? r.collateral(liquidity: raw) : raw)
    }

    func prepare(_ side: LendSide, key: String, value: Double, max: Bool) async throws -> PreparedLend {
        await refresh()
        guard let s = scope, let chain, let source, let c = config, let snap = snapshot, let r = reserve(key), let m = snap.market(r.address) else { throw LendPrepareError.unavailable }
        guard !c.blocked || side == .withdraw || side == .repay else { throw LendPrepareError.blocked }
        let p = m.position
        if KaminoPosition.sameAssetBlocked(side, reserve: r.address, position: p) { throw LendPrepareError.sameAsset }
        let cap = capacity(side, r)
        guard value > 0, value <= cap * 1.000001 || max else { throw side == .deposit || side == .repay ? LendPrepareError.notEnough(r.name) : LendPrepareError.overLimit }
        let amount = amount(side, r, max ? cap : value, max: max)
        let sol = r.mint == KaminoProgram.wrappedSOL
        let owed = p.borrow(r.address)
        let shown = amount == .all ? (side == .repay ? owed : p.deposit(r.address)) : max ? cap : value
        let wrap: UInt64 = !sol || side == .withdraw || side == .borrow ? 0 : amount == .all ? UInt64((owed * 1.001 * r.scale).rounded(.up)) + 1 : amount.raw
        let tx: KaminoTx
        do {
            tx = try KaminoTx.build(scope: s, network: chain, side: side, reserve: r.address, amount: amount, state: m.state, referrer: c.referrerKey,
                                    blockhash: try await source.blockhash(chain), solLamports: wrap)
        } catch TransactionError.tooLarge { throw LendPrepareError.tooLarge }
        guard snap.sol >= 2 * PredictCosts.signatureFee + tx.rent + wrap else { throw LendPrepareError.notEnoughSOL }
        let after = p.after(side, r, amount: shown, price: price(r))
        return PreparedLend(tx: tx, review: tx.review(healthAfter: after.health), solLamports: wrap, shown: shown)
    }

    func submit(_ p: PreparedLend, bound: Scope?) async {
        guard let chain, let source, let c = config, let m = snapshot?.market(p.tx.reserve.address) else { return }
        let t = p.tx
        job = LendJob(side: t.side, reserve: t.reserve.address.base58, symbol: t.reserve.name, amount: p.shown, all: t.amount == .all, state: .pending)
        do {
            try t.assertScope(bound, network: chain)
            try t.assertScope(scope, network: chain)
            let again = try KaminoTx.build(scope: t.scope, network: chain, side: t.side, reserve: t.reserve.address, amount: t.amount, state: m.state,
                                           referrer: c.referrerKey, blockhash: try await source.blockhash(chain), solLamports: p.solLamports)
            guard again.setup == t.setup, again.amount == t.amount, again.rent == t.rent else { throw TransactionError.scope }
            await send(again.message, payer: again.payer, chain: chain, source: source)
        } catch {
            job?.state = .failed(.rejected)
        }
    }

    private func send(_ msg: LegacyMessage, payer: PublicKey, chain: String, source: any KaminoChainSource) async {
        let started = Date()
        let tx: [UInt8]
        do {
            let raw = try await auth.signSolana(msg.unsigned, address: payer.base58)
            tx = auth.isMock ? raw : try msg.signed(raw, by: payer)
        } catch {
            job?.state = .failed(.rejected)
            return
        }
        if (try? await source.simulate(chain, tx)) != nil {
            job?.state = .failed(.rejected)
            return
        }
        let sig: String
        do { sig = try await source.send(chain, tx) } catch PredictSendError.rejected {
            job?.state = .failed(.rejected)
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
                await refresh()
                return
            case .failed:
                job?.state = .failed(.onChain)
                await refresh()
                return
            case .unknown: continue
            }
        }
        job?.state = .notConfirmed
    }
}

extension AppModel {
    var plainPortfolio: Portfolio {
        guard chainSession, let c = catalog else { return portfolio.withoutLending }
        return ChainPortfolio.wallet(lend.snapshot, usdc: predict.usdc, sol: predict.sol, catalog: c, positions: perps.positions)
    }

    var perpsValue: Double? {
        guard chainSession else { return nil }
        let j = perps.jupiter
        return ChainPortfolio.perpValue(perps.entries, velocityCollateral: perps.collateral, pending: ChainPortfolio.jupiterPending(j.requests.map(\.1), book: j.book, now: j.now))
    }
    var lendKeys: [PublicKey: String] { lend.byAddress.mapValues(\.id) }
}
