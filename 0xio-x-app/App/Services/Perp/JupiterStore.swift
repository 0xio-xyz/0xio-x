import Foundation
import XKit

struct PreparedJupiter: Equatable {
    let trade: JupiterTrade
    let book: JupiterBook
    let account: JupiterAccount
    let priority: UInt64
    let now: Int64
    let counter: UInt64
}

enum JupiterJobFail: Equatable { case slippage, margin, oracle, rejected, onChain, keeper }

enum JupiterJobState: Equatable { case sending, keeper, done(seconds: Int), notDone(JupiterJobFail), notConfirmed }

struct JupiterJob: Equatable {
    let review: JupiterReview
    var signature: String?
    var state: JupiterJobState
}

@MainActor @Observable
final class JupiterStore {
    let source: (any JupiterSource)?
    let auth: any AuthService
    private(set) var scope: Scope?
    private(set) var book: JupiterBook? { didSet { revision &+= 1 } }
    private(set) var account: JupiterAccount? { didSet { revision &+= 1 } }
    private(set) var revision = 0
    private(set) var requests: [(PublicKey, JupiterPositionRequest)] = []
    var job: JupiterJob?
    @ObservationIgnored var beforeSend: ((JupiterTrade) async -> Void)?

    init(source: (any JupiterSource)?, auth: any AuthService) {
        self.source = source
        self.auth = auth
    }

    static func defaultSource() -> (any JupiterSource)? { AppConfig.predict.map { JupiterLiveSource(endpoint: $0, suite: "") } }

    var chain: String? { scope.flatMap(PredictNetwork.chain).flatMap { $0 == JupiterBook.network ? $0 : nil } }
    var now: Int64 { Int64(Date().timeIntervalSince1970) }

    func custody(_ symbol: String) -> JupiterCustody? { JupiterMarket(rawValue: symbol).flatMap { book?.custody($0) } }
    func price(_ symbol: String) -> Double? { custody(symbol).flatMap { book?.price($0, now: now) }.map { Double($0) / 1e6 } }
    func maxLeverage(_ symbol: String) -> Double { custody(symbol).map { min(JupiterTrade.maxLeverage, JMath.maxLeverage($0)) } ?? JupiterTrade.maxLeverage }
    func borrowRate(_ symbol: String) -> Double { custody(symbol).map { Double(JMath.hourlyBorrowRate($0)) / 1e9 } ?? 0 }
    var wallet: Double { Double(account?.wallet ?? 0) / 1e6 }

    var entries: [(Position, PositionQuote)] {
        guard let s = scope, let a = account, let b = book else { return [] }
        return b.positions(a, scope: s, now: now)
    }

    func owns(_ id: String) -> Bool { scope.map { id.hasPrefix("jupiter:" + $0.key + ":") } ?? false }
    func position(_ id: String) -> JupiterPosition? { account?.positions.first { s in scope.map { JupiterBook.positionID($0, s) == id } ?? false } }
    func triggers(_ p: JupiterPosition) -> [(PublicKey, JupiterPositionRequest)] { requests.filter { $0.1.position == p.address && $0.1.type == .trigger && !$0.1.executed } }

    func start(_ s: Scope) {
        scope = s
        book = nil
        account = nil
        requests = []
        job = nil
    }

    func stop() {
        scope = nil
        book = nil
        account = nil
        requests = []
        job = nil
    }

    func refresh() async {
        guard let s = scope, let chain, let source, let owner = PublicKey(base58: s.address) else { return }
        guard let b = try? await JupiterBook.load({ try await source.accounts(chain, $0) }), scope == s else { return }
        book = b
        if let a = try? await JupiterAccount.load(owner: owner, network: chain, source: source), scope == s { account = a }
        if let r = try? await source.requests(chain, owner: owner), scope == s { requests = r }
    }

    func intent(for a: MoneyAction, slippageBps: UInt64 = 100) -> JupiterIntent? {
        guard book != nil else { return nil }
        switch a {
        case let .perp(symbol, side, notional, leverage, type, _):
            guard type == .market, let m = JupiterMarket(rawValue: symbol), notional > 0, leverage >= 1 else { return nil }
            return .open(market: m, side: side, collateral: UInt64((notional / leverage * 1e6).rounded(.up)), leverage: leverage, slippageBps: slippageBps)
        case let .closePosition(id):
            guard let p = position(id), let m = JupiterMarket.of(custody: p.custody) else { return nil }
            return .close(market: m, side: p.side, slippageBps: slippageBps)
        default:
            return nil
        }
    }

    func estimator(_ intent: JupiterIntent) -> @Sendable () -> Result<JupiterReview, Error> {
        guard let s = scope, let chain, let b = book, let owner = PublicKey(base58: s.address) else { return { .failure(PerpPrepareError.unavailable) } }
        let a = account ?? JupiterAccount(owner: owner, positions: [], wallet: 0, hasWallet: false, sol: 0), t = now
        return { Result { try JupiterTrade.build(scope: s, network: chain, book: b, account: a, intent: intent, counter: 0, now: t, blockhash: JupiterProgram.pool).review } }
    }

    func prepare(_ intent: JupiterIntent, counter: UInt64, blocked: () async throws -> Bool) async throws -> PreparedJupiter {
        guard let s = scope, let chain, let source, let owner = PublicKey(base58: s.address) else { throw PerpPrepareError.unavailable }
        let stop: Bool
        do { stop = try await blocked() } catch { throw PerpPrepareError.unavailable }
        guard !stop else { throw PerpPrepareError.blocked }
        let b = try await JupiterBook.load { try await source.accounts(chain, $0) }
        let a = try await JupiterAccount.load(owner: owner, network: chain, source: source)
        let priority = (try? await source.priorityFee(chain, [JupiterProgram.pool])) ?? 0
        let t = now
        let trade = try JupiterTrade.build(scope: s, network: chain, book: b, account: a, intent: intent, counter: counter, now: t,
                                           blockhash: try await source.blockhash(chain), priorityMicroLamports: priority)
        guard scope == s else { throw TransactionError.scope }
        book = b
        account = a
        return PreparedJupiter(trade: trade, book: b, account: a, priority: priority, now: t, counter: counter)
    }

    func submit(_ p: PreparedJupiter, bound: Scope?) async {
        guard let chain, let source else { return }
        let t = p.trade
        job = JupiterJob(review: t.review, state: .sending)
        let again: JupiterTrade
        do {
            try t.assertScope(bound, network: chain)
            try t.assertScope(scope, network: chain)
            again = try JupiterTrade.build(scope: t.scope, network: chain, book: p.book, account: p.account, intent: t.intent, counter: p.counter, now: p.now,
                                           blockhash: try await source.blockhash(chain), priorityMicroLamports: p.priority)
            guard again.review == t.review, again.payer == t.payer, again.request == t.request else { throw TransactionError.scope }
        } catch {
            job?.state = .notDone(.rejected)
            return
        }
        await beforeSend?(again)
        let started = Date()
        let tx: [UInt8]
        do {
            let raw = try await auth.signSolana(again.message.unsigned, address: again.payer.base58)
            tx = auth.isMock ? raw : try again.message.signed(raw, by: again.payer)
        } catch {
            job?.state = .notDone(.rejected)
            return
        }
        if let sim = try? await source.simulate(chain, tx), let e = sim.error {
            job?.state = .notDone(fail(e, logs: sim.logs))
            return
        }
        let sig: String
        do { sig = try await source.send(chain, tx) } catch PredictSendError.rejected(let m) {
            job?.state = .notDone(fail(m))
            return
        } catch {
            job?.signature = LegacyMessage.signature(tx)
            job?.state = .notConfirmed
            return
        }
        job?.signature = sig
        job?.state = .keeper
        let deadline = JupiterWatch.deadline(submitted: now, pool: p.book.pool)
        let result = await JupiterWatch.run(again.watch, signature: sig, network: chain, source: source, deadline: deadline)
        guard job?.signature == sig else { return }
        switch result {
        case .done: job?.state = .done(seconds: max(1, Int(Date().timeIntervalSince(started).rounded())))
        case .notDone: job?.state = .notDone((try? await source.status(chain, sig)) == .failed ? .onChain : .keeper)
        case .pending, .notConfirmed: job?.state = .notConfirmed
        }
        await refresh()
    }

    private func fail(_ e: String, logs: [String] = []) -> JupiterJobFail {
        switch JupiterFailure.of(e, logs: logs) {
        case .slippage: .slippage
        case .margin: .margin
        case .oracle: .oracle
        case .rejected: .rejected
        }
    }
}
