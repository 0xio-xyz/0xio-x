import Foundation
import XKit

struct PreparedPerp: Equatable {
    let trade: VelocityTrade
    let book: VelocityBook
    let account: VelocityAccount
    let config: VelocityConfig
    let priority: UInt64
    let now: Int64
}

enum PerpFail: Equatable { case slippage, margin, oracle, rejected, onChain }

enum PerpJobState: Equatable { case pending, filling, confirmed(seconds: Int), unfilled(partly: Bool), failed(PerpFail), notConfirmed }

struct PerpJob: Equatable {
    let review: VelocityReview
    var signature: String?
    var state: PerpJobState
}

struct PerpFill: Equatable, Identifiable {
    let id: String
    let symbol: String
    let side: Side
    let close: Bool
    let size: Double
    let price: Double
    let fee: Double
    let pnl: Double?
    let at: Date
}

enum PerpPrepareError: Error, Equatable { case unavailable, blocked }

enum PerpVenue: Equatable { case velocity, jupiter }

@MainActor @Observable
final class PerpStore {
    let source: (any VelocitySource)?
    let auth: any AuthService
    let jupiter: JupiterStore
    private(set) var scope: Scope?
    private(set) var config: VelocityConfig? { didSet { revision &+= 1 } }
    private(set) var book: VelocityBook? { didSet { revision &+= 1 } }
    private(set) var account: VelocityAccount? { didSet { revision &+= 1 } }
    private(set) var revision = 0
    private(set) var loaded = false
    private(set) var history: [PerpFill] = []
    private(set) var funding: Double = 0
    var job: PerpJob?
    @ObservationIgnored var beforeSend: ((VelocityTrade) async -> Void)?
    var postOnly = false
    var reduceOnly = false
    private(set) var books: [String: VelocityL2] = [:]
    private var poll: Task<Void, Never>?
    private var bookTask: Task<Void, Never>?

    init(source: (any VelocitySource)?, auth: any AuthService, jupiter: (any JupiterSource)? = JupiterStore.defaultSource()) {
        self.source = source
        self.auth = auth
        self.jupiter = JupiterStore(source: jupiter, auth: auth)
    }

    static func defaultSource() -> (any VelocitySource)? {
        let live = AppConfig.predict.map { VelocityLiveSource(endpoint: $0, store: VelocityConfigStore(suite: "")) }
        #if DEBUG
        let fork = DebugScene.arg("-XPerpFork").flatMap(URL.init(string:))
        let override = DebugScene.arg("-XPerpConfig").flatMap { try? VelocityConfig.parse(Data($0.utf8), network: AppConfig.solanaNetwork) }
        let dlob = DebugScene.arg("-XPerpBook").flatMap(URL.init(string:))
        if fork != nil || override != nil || dlob != nil { return PerpDebugSource(base: live, fork: fork, override: override, dlob: dlob) }
        #endif
        return live
    }

    var chain: String? { scope.flatMap(PredictNetwork.chain) }
    var networkLabel: String { chain.map(PredictNetwork.label) ?? "" }
    var blocked: Bool { config?.blocked ?? false }
    var usable: Bool { config != nil && !blocked && book != nil }

    var venue: PerpVenue {
        guard jupiter.chain != nil, jupiter.book != nil, let b = book, let a = account, a.user == nil else { return .velocity }
        return b.state.depositPaused || !b.state.acceptsNewAccounts ? .jupiter : .velocity
    }

    func blockedNow() async throws -> Bool {
        guard let chain, let source else { throw PerpPrepareError.unavailable }
        return try await source.config(chain).blocked
    }

    func market(_ symbol: String) -> VelocityPerpMarket? { config == nil ? nil : book?.market(symbol) }
    func live(_ symbol: String) -> Bool { market(symbol) != nil }
    var orders: [VelocityOpenOrder] { account?.user?.orders ?? [] }
    func orders(_ symbol: String) -> [VelocityOpenOrder] { market(symbol).map { m in orders.filter { $0.market == m.index } } ?? [] }

    func watchBook(_ symbol: String) {
        bookTask?.cancel()
        guard let s = scope, let chain, let source, let name = market(symbol)?.name else { return }
        bookTask = Task { [weak self] in
            while !Task.isCancelled {
                if let b = try? await source.book(chain, market: name), let self, self.scope == s { self.books[name] = b }
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    func stopBook() { bookTask?.cancel(); bookTask = nil }

    func mark(_ symbol: String) -> Double? { market(symbol).flatMap { m in book?.mark(m) }.map { Double($0) / 1e6 } }
    func oracle(_ symbol: String) -> Double? { market(symbol).flatMap { m in book?.oracle(m) }.map { Double($0) / 1e6 } }

    var entries: [(Position, PositionQuote)] {
        guard let s = scope, let u = account?.user, let b = book else { return jupiter.entries }
        return b.positions(u, scope: s) + jupiter.entries
    }

    var positions: [Position] { entries.map(\.0) }
    var quotes: [String: PositionQuote] { Dictionary(entries.map { ($0.0.id, $0.1) }, uniquingKeysWith: { a, _ in a }) }
    func owns(_ id: String) -> Bool { (scope.map { id.hasPrefix("velocity:" + $0.key + ":") } ?? false) || jupiter.owns(id) }
    var accountID: String? { scope.map { "velocity:" + $0.key + ":account" } }

    var risk: VelocityRisk? { account?.user.flatMap { u in book?.collateral(u, maintenance: false) } }
    var wallet: Double { Double(account?.wallet ?? 0) / 1e6 }
    var free: Double { Double(risk?.free ?? 0) / 1e6 }
    var collateral: Double { Double(account?.user.flatMap { u in book?.collateral(u, maintenance: true) }?.totalCollateral ?? 0) / 1e6 }
    var hasOpen: Bool { account?.user?.perp.contains(where: \.open) ?? false }

    func start(_ s: Scope) async {
        poll?.cancel()
        scope = s
        config = nil
        book = nil
        account = nil
        job = nil
        loaded = false
        history = []
        funding = 0
        jupiter.start(s)
        await refresh()
        await loadFills()
        poll = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(20))
                guard let self, !Task.isCancelled, self.scope == s else { return }
                await self.refresh()
            }
        }
    }

    func stop() {
        poll?.cancel()
        poll = nil
        stopBook()
        jupiter.stop()
        books = [:]
        scope = nil
        config = nil
        book = nil
        account = nil
        job = nil
        history = []
        funding = 0
    }

    func refresh() async {
        guard let s = scope, let chain, let source else { loaded = true; return }
        await jupiter.refresh()
        let c = try? await source.config(chain)
        guard scope == s else { return }
        config = c
        guard c != nil, let b = try? await VelocityBook.load(lastRent: book?.rent, { try await source.accounts(chain, $0) }), scope == s else { loaded = true; return }
        book = b
        if let a = try? await loadAccount(s, book: b, config: c, source: source, chain: chain), scope == s { account = a }
        loaded = true
    }

    private func loadAccount(_ s: Scope, book b: VelocityBook, config: VelocityConfig?, source: any VelocitySource, chain: String) async throws -> VelocityAccount {
        guard let owner = PublicKey(base58: s.address), let quote = b.spot[0],
              let keys = VelocityAccount.keys(owner: owner, quoteMint: quote.mint, builder: config?.builderKey) else { throw PerpPrepareError.unavailable }
        let data = try await source.accounts(chain, keys)
        let sol = try await source.balance(chain, s.address)
        guard let a = VelocityAccount.decode(owner: owner, data: data, sol: sol) else { throw PerpPrepareError.unavailable }
        return a
    }

    func intent(for a: MoneyAction, slippageBps: Int64 = 100) -> VelocityIntent? {
        guard let s = scope, let b = book else { return nil }
        switch a {
        case let .perp(symbol, side, notional, leverage, type, limit):
            guard let m = market(symbol), let o = b.oracle(m), o > 0, notional > 0 else { return nil }
            let price = type == .limit ? limit.map { UInt64(max(0, ($0 * 1e6).rounded())) } : nil
            guard type == .market || (price ?? 0) > 0 else { return nil }
            let base = UInt64(max(0, (notional * 1e6 / Double(price.map { Int64($0) } ?? o) * 1e9).rounded(.down)))
            return .open(market: m.index, side: side, base: base, leverage: leverage, slippageBps: slippageBps, limit: price, postOnly: price != nil && postOnly, reduceOnly: price != nil && reduceOnly)
        case let .closePosition(id):
            return VelocityBook.market(of: id, scope: s).map { VelocityIntent.close(market: $0, slippageBps: slippageBps) }
        case let .addMargin(id, amount):
            guard owns(id), amount > 0 else { return nil }
            return .deposit(UInt64((amount * 1e6).rounded(.down)))
        default:
            return nil
        }
    }

    func estimator(_ intent: VelocityIntent) -> @Sendable () -> Result<VelocityReview, Error> {
        guard let s = scope, let chain, let c = config, let b = book, let owner = PublicKey(base58: s.address) else { return { .failure(PerpPrepareError.unavailable) } }
        if c.blocked { return { .failure(PerpPrepareError.blocked) } }
        let a = account ?? VelocityAccount(owner: owner, user: nil, hasStats: false, escrow: nil, hasEscrow: false, wallet: 0, sol: 0)
        return { Result { try VelocityTrade.build(scope: s, network: chain, config: c, book: b, account: a, intent: intent, blockhash: VelocityProgram.state).review } }
    }

    func prepare(_ intent: VelocityIntent) async throws -> PreparedPerp {
        guard let s = scope, let chain, let source else { throw PerpPrepareError.unavailable }
        let c: VelocityConfig
        do { c = try await source.config(chain) } catch { throw PerpPrepareError.unavailable }
        guard !c.blocked else { throw PerpPrepareError.blocked }
        let b = try await VelocityBook.load(lastRent: book?.rent) { try await source.accounts(chain, $0) }
        let a = try await loadAccount(s, book: b, config: c, source: source, chain: chain)
        let hotMarket: PublicKey? = intent.market.flatMap { b.perp[$0]?.address } ?? b.spot[0]?.address
        let hot: [PublicKey] = hotMarket.map { [$0] } ?? []
        let priority = (try? await source.priorityFee(chain, hot)) ?? 0
        let now = Int64(Date().timeIntervalSince1970)
        let t = try VelocityTrade.build(scope: s, network: chain, config: c, book: b, account: a, intent: intent, blockhash: try await source.blockhash(chain), priorityMicroLamports: priority, now: now)
        guard scope == s else { throw TransactionError.scope }
        config = c
        book = b
        account = a
        return PreparedPerp(trade: t, book: b, account: a, config: c, priority: priority, now: now)
    }

    func submit(_ p: PreparedPerp, bound: Scope?) async {
        guard let chain, let source else { return }
        let t = p.trade
        job = PerpJob(review: t.review, state: .pending)
        let again: VelocityTrade
        do {
            try t.assertScope(bound, network: chain)
            try t.assertScope(scope, network: chain)
            again = try VelocityTrade.build(scope: t.scope, network: chain, config: p.config, book: p.book, account: p.account, intent: t.intent, blockhash: try await source.blockhash(chain), priorityMicroLamports: p.priority, now: p.now)
            guard again.review == t.review, again.payer == t.payer else { throw TransactionError.scope }
        } catch {
            job?.state = .failed(.rejected)
            return
        }
        await beforeSend?(again)
        let started = Date()
        let tx: [UInt8]
        do {
            let raw = try await auth.signSolana(again.message.unsigned, address: again.payer.base58)
            tx = auth.isMock ? raw : try again.message.signed(raw, by: again.payer)
        } catch {
            job?.state = .failed(.rejected)
            return
        }
        if let sim = try? await source.simulate(chain, tx), let e = sim.error {
            job?.state = .failed(fail(e, logs: sim.logs))
            return
        }
        let sig: String
        do { sig = try await source.send(chain, tx) } catch PredictSendError.rejected(let m) {
            job?.state = .failed(fail(m))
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
                if t.review.expires != nil, let m = t.review.marketIndex, let before = p.account.user {
                    job?.state = .filling
                    await waitForFill(market: m, before: before, review: t.review, started: started)
                } else {
                    job?.state = .confirmed(seconds: max(1, Int(Date().timeIntervalSince(started).rounded())))
                    await refresh()
                }
                await loadFills()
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

    private func waitForFill(market: UInt16, before: VelocityUser, review r: VelocityReview, started: Date) async {
        let was = before.position(market)?.base ?? 0, want = Int64(clamping: r.base)
        let deadline = Date().addingTimeInterval(Double(VelocityTrade.marketSeconds) + 15)
        while Date() < deadline {
            try? await Task.sleep(for: .seconds(2))
            await refresh()
            guard let u = account?.user else { continue }
            let moved = abs((u.position(market)?.base ?? 0) - was)
            if moved >= want {
                job?.state = .confirmed(seconds: max(1, Int(Date().timeIntervalSince(started).rounded())))
                return
            }
            if !u.orders.contains(where: { $0.market == market && $0.kind == .market }) {
                job?.state = moved > 0 ? .unfilled(partly: true) : .unfilled(partly: false)
                return
            }
        }
        job?.state = .notConfirmed
    }

    private func fail(_ e: String, logs: [String] = []) -> PerpFail {
        switch VelocityFailure.of(e, logs: logs) {
        case .slippage: .slippage
        case .margin: .margin
        case .oracle: .oracle
        case .rejected: .rejected
        }
    }

    func loadFills() async {
        guard let s = scope, let chain, let source, let owner = PublicKey(base58: s.address), let u = VelocityProgram.user(owner) else { return }
        guard let sigs = try? await source.signatures(chain, u, limit: 25), scope == s else { return }
        var fills: [PerpFill] = [], paid: Int64 = 0
        for sig in sigs {
            guard let logs = try? await source.logs(chain, sig), scope == s else { continue }
            for f in VelocityEvents.fills(logs, user: u, signature: sig) {
                let symbol = book?.perp[f.market]?.symbol ?? "?"
                fills.append(PerpFill(id: f.id, symbol: symbol, side: f.direction.side, close: f.pnl != nil, size: Double(f.base) / 1e9, price: Double(f.price) / 1e6,
                                      fee: Double(f.fee) / 1e6, pnl: f.pnl.map { Double($0) / 1e6 }, at: Date(timeIntervalSince1970: TimeInterval(f.ts))))
            }
            paid += VelocityEvents.fundings(logs, user: u).reduce(0) { $0 + $1.payment }
        }
        guard scope == s else { return }
        history = fills.sorted { $0.at > $1.at }
        funding = Double(paid) / 1e6
    }
}
