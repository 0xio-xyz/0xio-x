import Foundation

public enum VelocityConfigError: Error, Equatable { case invalid, unavailable }

public struct VelocityConfig: Codable, Sendable, Equatable {
    public static let maxBuilderFeeTenthBps = 1_000
    public let network: String
    public let program: String
    public let builder: String
    public let builderFeeTenthBps: Int
    public let blocked: Bool

    enum CodingKeys: String, CodingKey { case network, program, builder, blocked, builderFeeTenthBps = "builder_fee_tenth_bps" }

    public init(network: String, program: String, builder: String, builderFeeTenthBps: Int, blocked: Bool = false) {
        self.network = network; self.program = program; self.builder = builder; self.builderFeeTenthBps = builderFeeTenthBps; self.blocked = blocked
    }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        network = try c.decode(String.self, forKey: .network)
        program = try c.decode(String.self, forKey: .program)
        builder = try c.decode(String.self, forKey: .builder)
        builderFeeTenthBps = try c.decode(Int.self, forKey: .builderFeeTenthBps)
        blocked = try c.decodeIfPresent(Bool.self, forKey: .blocked) ?? true
    }

    public var isValid: Bool {
        program == VelocityProgram.id.base58 && PublicKey(base58: builder) != nil && (0...Self.maxBuilderFeeTenthBps).contains(builderFeeTenthBps) && !network.isEmpty
    }

    public var builderKey: PublicKey? { PublicKey(base58: builder) }

    public static func parse(_ d: Data, network: String) throws -> VelocityConfig {
        guard let c = try? JSONDecoder().decode(VelocityConfig.self, from: d), c.network == network, c.isValid else { throw VelocityConfigError.invalid }
        return c
    }

    public static func resolve(fetched: VelocityConfig?, lastGood: VelocityConfig?, network: String) throws -> VelocityConfig {
        if let f = fetched, f.network == network, f.isValid { return f }
        if let g = lastGood, g.network == network, g.isValid { return g }
        throw VelocityConfigError.unavailable
    }
}

public struct VelocityConfigStore: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }
    public static func key(_ network: String) -> String { "perp-config:" + network }
    var defaults: UserDefaults? { suite.isEmpty ? .standard : UserDefaults(suiteName: suite) }

    public func load(_ network: String) -> VelocityConfig? {
        guard let d = defaults?.data(forKey: Self.key(network)), let c = try? JSONDecoder().decode(VelocityConfig.self, from: d), c.network == network, c.isValid else { return nil }
        return c
    }

    public func save(_ c: VelocityConfig) {
        guard c.isValid, let d = try? JSONEncoder().encode(c) else { return }
        defaults?.set(d, forKey: Self.key(c.network))
    }
}

public extension PredictEndpoint {
    func perpConfig(_ network: String, store: VelocityConfigStore) async throws -> VelocityConfig {
        var fetched: VelocityConfig?
        var c = URLComponents(url: base.appendingPathComponent("v1/perp/config"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "network", value: network)]
        if let u = c?.url,
           let (d, resp) = try? await session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)),
           (resp as? HTTPURLResponse)?.statusCode == 200 {
            fetched = try? VelocityConfig.parse(d, network: network)
        }
        if let f = fetched { store.save(f) }
        return try VelocityConfig.resolve(fetched: fetched, lastGood: store.load(network), network: network)
    }
}

public enum VelocityRent {
    public static func user(_ r: SolanaRent) -> UInt64 { r.exempt(VelocityUser.size) }
    public static func stats(_ r: SolanaRent) -> UInt64 { r.exempt(8 + 232) }
    public static func escrow(_ r: SolanaRent) -> UInt64 { r.exempt(8 + 92 + 4 + Int(VelocityProgram.escrowOrders) * 32 + 4 + 4) }
    public static func builder(_ r: SolanaRent) -> UInt64 { UInt64((40 * Double(r.lamportsPerByteYear) * r.threshold).rounded(.up)) }
}

public extension VelocityBook {
    static func load(lastRent: SolanaRent? = nil, _ fetch: @Sendable ([PublicKey]) async throws -> [[UInt8]?]) async throws -> VelocityBook {
        let head = try await fetch([VelocityProgram.state, .rentSysvar])
        guard head.count == 2, let raw = head[0], let state = VelocityState(data: raw), let rent = SolanaRent(head[1]) ?? lastRent else { throw SolanaRPCError.badResponse }
        let perpKeys = (0..<state.perpMarkets).compactMap(VelocityProgram.perpMarket)
        let spotKeys = (0..<state.spotMarkets).compactMap(VelocityProgram.spotMarket)
        let data = try await fetch(perpKeys + spotKeys)
        guard data.count == perpKeys.count + spotKeys.count else { throw SolanaRPCError.badResponse }
        let perp = perpKeys.enumerated().compactMap { i, k in data[i].flatMap { VelocityPerpMarket(address: k, data: $0) } }
        let spot = spotKeys.enumerated().compactMap { i, k in data[perpKeys.count + i].flatMap { VelocitySpotMarket(address: k, data: $0) } }
        var sources: [PublicKey: UInt8] = [:]
        perp.forEach { sources[$0.oracle] = $0.oracleSource }
        spot.forEach { sources[$0.oracle] = $0.oracleSource }
        let keys = Array(sources.keys).sorted { $0.base58 < $1.base58 }
        let od = try await fetch(keys)
        var oracles: [PublicKey: VelocityOracle] = [:]
        for (i, k) in keys.enumerated() {
            if let d = od[i], let o = VelocityOracle(data: d, source: sources[k] ?? 0) { oracles[k] = o }
        }
        return VelocityBook(state: state, perp: perp, spot: spot, oracles: oracles, rent: rent)
    }
}

public struct VelocityAccount: Sendable, Equatable {
    public let owner: PublicKey
    public let user: VelocityUser?
    public let hasStats: Bool
    public let escrow: VelocityEscrow?
    public let hasEscrow: Bool
    public let wallet: UInt64
    public let sol: UInt64
    public let builderReady: Bool
    public let statsReferrer: PublicKey?
    public let builderReferral: Bool

    public init(owner: PublicKey, user: VelocityUser?, hasStats: Bool, escrow: VelocityEscrow?, hasEscrow: Bool, wallet: UInt64, sol: UInt64, builderReady: Bool = false,
                statsReferrer: PublicKey? = nil, builderReferral: Bool = false) {
        self.owner = owner; self.user = user; self.hasStats = hasStats; self.escrow = escrow; self.hasEscrow = hasEscrow; self.wallet = wallet; self.sol = sol
        self.builderReady = builderReady; self.statsReferrer = statsReferrer; self.builderReferral = builderReferral
    }

    public var referrer: PublicKey? { [escrow?.referrer, statsReferrer].compactMap { $0 }.first { $0 != .system } }
    public var referred: Bool { (escrow.map { $0.referrer != .system } ?? false) || builderReferral }

    func fillAccounts(builder: Bool) -> [AccountMeta] {
        guard builder || referred, let e = VelocityProgram.escrow(owner) else { return [] }
        return [AccountMeta(e, writable: true)] + (referrer.flatMap(VelocityProgram.userStats).map { [AccountMeta($0)] } ?? [])
    }

    public static func keys(owner: PublicKey, quoteMint: PublicKey, builder: PublicKey?) -> [PublicKey]? {
        guard let u = VelocityProgram.user(owner), let s = VelocityProgram.userStats(owner), let e = VelocityProgram.escrow(owner),
              let a = PublicKey.associatedTokenAddress(owner: owner, mint: quoteMint) else { return nil }
        guard let b = builder else { return [u, s, e, a] }
        guard let share = VelocityProgram.revenueShare(b), let payout = VelocityProgram.user(b) else { return nil }
        return [u, s, e, a, share, payout]
    }

    public static func decode(owner: PublicKey, data: [[UInt8]?], sol: UInt64) -> VelocityAccount? {
        guard data.count == 4 || data.count == 6, let u = VelocityProgram.user(owner) else { return nil }
        let user = data[0].flatMap { VelocityUser(address: u, data: $0) }
        guard data[0] == nil || user?.authority == owner else { return nil }
        let escrow = data[2].flatMap { VelocityEscrow(data: $0) }
        let ready = data.count == 6 && Array(data[4]?.prefix(8) ?? []) == VelocityProgram.revenueShareDisc && Array(data[5]?.prefix(8) ?? []) == VelocityProgram.userDisc
        let stats = data[1].flatMap { $0.count >= 165 ? $0 : nil }
        return VelocityAccount(owner: owner, user: user, hasStats: data[1] != nil, escrow: escrow, hasEscrow: data[2] != nil, wallet: TokenAccount.amount(data[3]), sol: sol, builderReady: ready,
                               statsReferrer: stats.map { PublicKey(Array($0[40..<72]))! }, builderReferral: stats.map { $0[164] & 4 != 0 } ?? false)
    }
}

public enum VelocityIntent: Sendable, Equatable {
    case open(market: UInt16, side: Side, base: UInt64, leverage: Double, slippageBps: Int64, limit: UInt64? = nil, postOnly: Bool = false, reduceOnly: Bool = false)
    case close(market: UInt16, slippageBps: Int64, base: UInt64? = nil)
    case protect(market: UInt16, trigger: UInt64, takeProfit: Bool)
    case cancel(order: UInt32)
    case cancelAll(market: UInt16)
    case edit(order: UInt32, base: UInt64, price: UInt64)
    case deposit(UInt64)
    case withdraw(UInt64?)
}

public extension VelocityIntent {
    var market: UInt16? {
        switch self {
        case let .open(m, _, _, _, _, _, _, _), let .close(m, _, _), let .protect(m, _, _), let .cancelAll(m): m
        case .cancel, .edit, .deposit, .withdraw: nil
        }
    }

    func slippage(_ bps: Int64) -> VelocityIntent {
        switch self {
        case let .open(m, side, base, lev, _, nil, post, reduce): .open(market: m, side: side, base: base, leverage: lev, slippageBps: bps, limit: nil, postOnly: post, reduceOnly: reduce)
        case let .close(m, _, base): .close(market: m, slippageBps: bps, base: base)
        default: self
        }
    }

    var usesSlippage: Bool {
        switch self {
        case .open(_, _, _, _, _, nil, _, _), .close: true
        default: false
        }
    }
}

public enum VelocityKind: String, Sendable, Equatable { case open, close, deposit, withdraw, protect, cancel, edit }

public enum VelocityBuildError: Error, Equatable { case unavailable, closed, tooSmall, noPosition, notEnoughUSDT, notEnoughSOL, nothingToWithdraw, overMargin, depositsPaused, withdrawalsPaused, noOrder, wrongSide }

public struct VelocityReview: Sendable, Equatable {
    public let kind: VelocityKind
    public let market: String
    public let marketIndex: UInt16?
    public let side: Side?
    public let base: UInt64
    public let notional: Int64
    public let leverage: Double?
    public let estimatedPrice: Int64
    public let limitPrice: Int64
    public let slippageBps: Int64
    public let reduceOnly: Bool
    public let deposit: UInt64
    public let withdraw: UInt64?
    public let exchangeFee: Int64
    public let builderFee: Int64
    public let builderTenthBps: UInt16
    public let builderSkipped: Bool
    public let approvesBuilder: UInt16?
    public let createsAccount: Bool
    public let rent: UInt64
    public let liquidation: Int64?
    public let pnl: Int64?
    public var settles: [String] = []
    public var networkFee: UInt64 = PredictCosts.signatureFee
    public var resting = false
    public var postOnly = false
    public var expires: Int64?
    public var triggerPrice: Int64?
    public var takeProfit = false
    public var cancels: [UInt32] = []
    public var edit: OrderEdit?
    public var expiryFee: UInt64 = 0
    public let network: String
    public let program: String
}

public struct VelocityTrade: Sendable, Equatable {
    public let scope: Scope
    public let intent: VelocityIntent
    public let review: VelocityReview
    public let payer: PublicKey
    public let message: LegacyMessage

    public func assertScope(_ current: Scope?, network: String) throws {
        guard let current, current == scope, PredictNetwork.chain(scope) == network, payer.base58 == current.address else { throw TransactionError.scope }
    }

    public static let marketSeconds: Int64 = 60

    static func tick(_ p: Int64, _ tick: UInt64, up: Bool) -> Int64 {
        let t = Int64(clamping: max(1, tick))
        return up ? (p + t - 1) / t * t : p / t * t
    }

    public static func remaining(_ book: VelocityBook, user: VelocityUser?, readablePerp: [UInt16] = [], writablePerp: [UInt16] = [], writableSpot: [UInt16] = [], readableSpot: [UInt16] = []) -> [AccountMeta]? {
        var oracles: [(PublicKey, Bool)] = [], spots: [(UInt16, PublicKey, Bool)] = [], perps: [(UInt16, PublicKey, Bool)] = []
        func spot(_ i: UInt16, _ w: Bool) -> Bool {
            guard let m = book.spot[i] else { return false }
            if let k = spots.firstIndex(where: { $0.0 == i }) { spots[k].2 = w } else { spots.append((i, m.address, w)) }
            if m.oracle != PublicKey.system, !oracles.contains(where: { $0.0 == m.oracle }) { oracles.append((m.oracle, false)) }
            return true
        }
        func perp(_ i: UInt16, _ w: Bool) -> Bool {
            guard let m = book.perp[i] else { return false }
            if let k = perps.firstIndex(where: { $0.0 == i }) { perps[k].2 = w } else { perps.append((i, m.address, w)) }
            if let k = oracles.firstIndex(where: { $0.0 == m.oracle }) { oracles[k].1 = false } else { oracles.append((m.oracle, false)) }
            return spot(m.quoteSpotIndex, false)
        }
        for s in user?.spot ?? [] { guard spot(s.market, false) else { return nil }; if s.openOrders > 0 { guard spot(0, false) else { return nil } } }
        for p in user?.perp ?? [] { guard perp(p.market, false) else { return nil } }
        for i in readablePerp { guard perp(i, false) else { return nil } }
        for i in readableSpot { guard spot(i, false) else { return nil } }
        for i in writablePerp { guard perp(i, true) else { return nil } }
        for i in writableSpot { guard spot(i, true) else { return nil } }
        return oracles.map { AccountMeta($0.0, writable: $0.1) } + spots.map { AccountMeta($0.1, writable: $0.2) } + perps.map { AccountMeta($0.1, writable: $0.2) }
    }

    public static func build(scope: Scope, network: String, config: VelocityConfig, book: VelocityBook, account a: VelocityAccount, intent: VelocityIntent,
                             blockhash: PublicKey, priorityMicroLamports: UInt64 = 0, now: Int64 = 0) throws -> VelocityTrade {
        guard PredictNetwork.chain(scope) == network, config.network == network, config.isValid, let payer = PublicKey(base58: scope.address), payer == a.owner else { throw TransactionError.scope }
        guard !book.state.paused, let quote = book.spot[0] else { throw VelocityBuildError.unavailable }
        let canDeposit = !book.state.depositPaused && quote.status == .active && quote.pausedOperations & 4 == 0
        var ixs = [PredictProgram.computeLimit(VelocityProgram.computeUnits)]
        if priorityMicroLamports > 0 { ixs.append(PredictProgram.computePrice(priorityMicroLamports)) }
        var rent: UInt64 = 0
        func setup() throws {
            if !a.hasStats {
                guard let ix = VelocityProgram.initializeUserStats(authority: payer) else { throw TransactionError.noPayer }
                ixs.append(ix); rent += VelocityRent.stats(book.rent)
            }
            if a.user == nil {
                guard let ix = VelocityProgram.initializeUser(authority: payer) else { throw TransactionError.noPayer }
                var acc = ix.accounts
                if book.state.whitelistMint != .system, let w = PublicKey.associatedTokenAddress(owner: payer, mint: book.state.whitelistMint) { acc.append(AccountMeta(w)) }
                ixs.append(Instruction(program: ix.program, accounts: acc, data: ix.data)); rent += VelocityRent.user(book.rent)
            }
        }
        let builderKey = config.builderKey
        let builderOn = book.state.builderCodes && a.builderReady && config.builderFeeTenthBps > 0 && builderKey != payer
        let fee = UInt16(config.builderFeeTenthBps)
        var review: VelocityReview
        switch intent {
        case let .open(index, side, size, leverage, slippage, limitPrice, postOnly, reduceOnly):
            guard let m = book.perp[index], m.tradable, !book.state.fillPaused, let o = book.oracle(m), leverage >= 1 else { throw VelocityBuildError.closed }
            let base = Int64(clamping: size) / Int64(clamping: max(1, m.stepSize)) * Int64(clamping: max(1, m.stepSize))
            guard base > 0, UInt64(base) >= m.minOrderSize else { throw VelocityBuildError.tooSmall }
            guard leverage <= VMath.maxLeverage(m) + 1e-9 else { throw VelocityBuildError.overMargin }
            let est = estimate(m, book: book, buy: side == .long)
            let limit = limitPrice.map { tick(Int64(clamping: $0), m.tickSize, up: side == .short) }
                ?? tick(side == .long ? VMath.mulDiv(est, 10_000 + slippage, 10_000) : VMath.mulDiv(est, 10_000 - slippage, 10_000), m.tickSize, up: side == .short)
            guard limit > 0 else { throw VelocityBuildError.tooSmall }
            let notional = VMath.value(base: base, price: limitPrice == nil ? est : limit), worst = VMath.value(base: base, price: limit)
            var builder: (index: UInt8, feeTenthBps: UInt16)?
            var approve: UInt16?
            var newEscrow = false
            if builderOn, let bk = builderKey {
                if let e = a.escrow, let have = e.index(of: bk) {
                    builder = (have.index, fee)
                    if have.maxFeeTenthBps < fee { approve = fee }
                } else if let e = a.escrow {
                    guard e.builders.count < 255 else { throw VelocityBuildError.unavailable }
                    builder = (UInt8(e.builders.count), fee); approve = fee
                } else if !a.hasEscrow {
                    builder = (0, fee); approve = fee; newEscrow = true
                }
            }
            let fees = VMath.takerFee(notional: worst, state: book.state, market: m, builderTenthBps: builder?.feeTenthBps ?? 0)
            let shown = VMath.takerFee(notional: notional, state: book.state, market: m, builderTenthBps: builder?.feeTenthBps ?? 0)
            let current = a.user?.position(index)?.base ?? 0
            let signed = side == .long ? base : -base
            let risk = a.user.flatMap { book.collateral($0, maintenance: false) } ?? VelocityRisk(totalCollateral: 0, marginRequirement: 0)
            let custom = a.user?.maxMarginRatio ?? 0
            let req = { (b: Int64) in VMath.mulDiv(VMath.value(base: b, price: o), VMath.marginRatio(m, base: b, maintenance: false, custom: custom), VMath.margin) }
            let intended = Int64((Double(notional) / leverage).rounded(.up))
            let adverse = max(0, side == .long ? worst - VMath.value(base: base, price: o) : VMath.value(base: base, price: o) - worst)
            let need = max(intended, req(current + signed) - req(current)) + fees.exchange + fees.builder + adverse
            var deposit = UInt64(max(0, need - risk.free))
            if deposit > 0 { deposit = (deposit + 9_999) / 10_000 * 10_000 }
            guard a.wallet >= deposit else { throw VelocityBuildError.notEnoughUSDT }
            guard deposit == 0 || canDeposit else { throw VelocityBuildError.depositsPaused }
            try setup()
            if newEscrow {
                guard let ix = VelocityProgram.initializeEscrow(authority: payer) else { throw TransactionError.noPayer }
                ixs.append(ix); rent += VelocityRent.escrow(book.rent)
            }
            if let max = approve, let bk = builderKey {
                guard let ix = VelocityProgram.approveBuilder(authority: payer, builder: bk, maxFeeTenthBps: max) else { throw TransactionError.noPayer }
                ixs.append(ix); rent += VelocityRent.builder(book.rent)
            }
            var after = a.user ?? VelocityUser(address: VelocityProgram.user(payer) ?? payer, authority: payer, spot: [], perp: [])
            if deposit > 0 {
                guard let rem = remaining(book, user: a.user, writableSpot: [0]),
                      let ix = VelocityProgram.deposit(authority: payer, spot: quote, amount: deposit, remaining: rem) else { throw VelocityBuildError.unavailable }
                ixs.append(ix)
                after = after.depositing(quote.scaled(tokens: deposit))
            }
            let start = side == .long ? min(Int64(limit), est) : max(Int64(limit), est)
            let kind: VelocityOrder.Kind = limitPrice == nil ? .auction(start: UInt64(start), maxTs: now + VelocityTrade.marketSeconds) : .limit(postOnly: postOnly, maxTs: nil)
            let order = VelocityOrder(market: index, direction: VelocityDirection(side), base: UInt64(base), limitPrice: UInt64(limit), reduceOnly: reduceOnly, builder: builder, kind: kind)
            guard var rem = remaining(book, user: after, readablePerp: [index]) else { throw VelocityBuildError.unavailable }
            if builder != nil, let e = VelocityProgram.escrow(payer) { rem.append(AccountMeta(e, writable: true)) }
            guard let ix = VelocityProgram.place(authority: payer, order: order, remaining: rem) else { throw TransactionError.noPayer }
            ixs.append(ix)
            guard a.sol >= PredictCosts.signatureFee + rent else { throw VelocityBuildError.notEnoughSOL }
            review = VelocityReview(kind: .open, market: m.name, marketIndex: index, side: side, base: UInt64(base), notional: notional, leverage: leverage, estimatedPrice: est,
                                    limitPrice: limit, slippageBps: slippage, reduceOnly: false, deposit: deposit, withdraw: nil, exchangeFee: shown.exchange, builderFee: shown.builder,
                                    builderTenthBps: builder?.feeTenthBps ?? 0, builderSkipped: builder == nil && config.builderFeeTenthBps > 0, approvesBuilder: approve,
                                    createsAccount: a.user == nil, rent: rent, liquidation: book.liquidationPrice(after, market: index, change: signed, entry: limitPrice == nil ? est : limit), pnl: nil,
                                    network: network, program: VelocityProgram.id.base58)
            review.resting = limitPrice != nil
            review.postOnly = postOnly
            review.expires = limitPrice == nil ? now + VelocityTrade.marketSeconds : nil
            review.expiryFee = book.state.fillerFee
        case let .close(index, slippage, part):
            guard !book.state.fillPaused else { throw VelocityBuildError.closed }
            guard let m = book.perp[index], m.closable, let u = a.user, let p = u.position(index), p.base != 0 else { throw VelocityBuildError.noPosition }
            let step = Int64(clamping: max(1, m.stepSize))
            let buy = p.base < 0, base = min(abs(p.base), part.map { Int64(clamping: $0) / step * step } ?? abs(p.base))
            guard base > 0, base == abs(p.base) || UInt64(base) >= m.minOrderSize else { throw VelocityBuildError.tooSmall }
            let est = estimate(m, book: book, buy: buy)
            let limit = tick(buy ? VMath.mulDiv(est, 10_000 + slippage, 10_000) : VMath.mulDiv(est, 10_000 - slippage, 10_000), m.tickSize, up: !buy)
            var builder: (index: UInt8, feeTenthBps: UInt16)?
            if builderOn, let bk = builderKey, let have = a.escrow?.index(of: bk), have.maxFeeTenthBps >= fee { builder = (have.index, fee) }
            let notional = VMath.value(base: base, price: est)
            let shown = VMath.takerFee(notional: notional, state: book.state, market: m, builderTenthBps: builder?.feeTenthBps ?? 0)
            let start = buy ? min(Int64(limit), est) : max(Int64(limit), est)
            let order = VelocityOrder(market: index, direction: buy ? .long : .short, base: UInt64(base), limitPrice: UInt64(limit), reduceOnly: true, builder: builder,
                                      kind: .auction(start: UInt64(start), maxTs: now + VelocityTrade.marketSeconds))
            guard var rem = remaining(book, user: u, readablePerp: [index]) else { throw VelocityBuildError.unavailable }
            if builder != nil, let e = VelocityProgram.escrow(payer) { rem.append(AccountMeta(e, writable: true)) }
            guard let ix = VelocityProgram.place(authority: payer, order: order, remaining: rem) else { throw TransactionError.noPayer }
            ixs.append(ix)
            guard a.sol >= PredictCosts.signatureFee else { throw VelocityBuildError.notEnoughSOL }
            review = VelocityReview(kind: .close, market: m.name, marketIndex: index, side: p.direction.side, base: UInt64(base), notional: notional, leverage: nil, estimatedPrice: est,
                                    limitPrice: limit, slippageBps: slippage, reduceOnly: true, deposit: 0, withdraw: nil, exchangeFee: shown.exchange, builderFee: shown.builder,
                                    builderTenthBps: builder?.feeTenthBps ?? 0, builderSkipped: builder == nil && config.builderFeeTenthBps > 0, approvesBuilder: nil,
                                    createsAccount: false, rent: 0, liquidation: base == abs(p.base) ? nil : book.liquidationPrice(u, market: index, change: buy ? base : -base, entry: est),
                                    pnl: VMath.mulDiv(VMath.pnl(p, m, price: est, funding: false), base, abs(p.base)) - shown.exchange - shown.builder,
                                    network: network, program: VelocityProgram.id.base58)
            review.expires = now + VelocityTrade.marketSeconds
            review.expiryFee = book.state.fillerFee
        case let .protect(index, trigger, takeProfit):
            guard let m = book.perp[index], m.closable, let u = a.user, let p = u.position(index), p.base != 0, trigger > 0 else { throw VelocityBuildError.noPosition }
            let buy = p.base < 0, base = abs(p.base), mark = book.mark(m) ?? 0
            let price = tick(Int64(clamping: trigger), m.tickSize, up: false)
            guard takeProfit == (buy ? price < mark : price > mark) else { throw VelocityBuildError.wrongSide }
            let above = !buy == takeProfit
            let order = VelocityOrder(market: index, direction: buy ? .long : .short, base: UInt64(base), limitPrice: 0, reduceOnly: true, builder: nil, kind: .trigger(price: UInt64(price), above: above))
            guard let rem = remaining(book, user: u, readablePerp: [index]), let ix = VelocityProgram.place(authority: payer, order: order, remaining: rem) else { throw VelocityBuildError.unavailable }
            ixs.append(ix)
            let shown = VMath.takerFee(notional: VMath.value(base: base, price: price), state: book.state, market: m)
            review = VelocityReview(kind: .protect, market: m.name, marketIndex: index, side: p.direction.side, base: UInt64(base), notional: VMath.value(base: base, price: price), leverage: nil,
                                    estimatedPrice: price, limitPrice: 0, slippageBps: 0, reduceOnly: true, deposit: 0, withdraw: nil, exchangeFee: shown.exchange, builderFee: 0,
                                    builderTenthBps: 0, builderSkipped: false, approvesBuilder: nil, createsAccount: false, rent: 0, liquidation: nil,
                                    pnl: VMath.pnl(p, m, price: price, funding: false) - shown.exchange, network: network, program: VelocityProgram.id.base58)
            review.triggerPrice = price
            review.takeProfit = takeProfit
            review.expiryFee = book.state.fillerFee
        case let .cancel(id):
            guard let u = a.user, let o = u.orders.first(where: { $0.id == id }), let m = book.perp[o.market],
                  let rem = remaining(book, user: u), let ix = VelocityProgram.cancel(authority: payer, order: id, remaining: rem) else { throw VelocityBuildError.noOrder }
            ixs.append(ix)
            review = VelocityReview(kind: .cancel, market: m.name, marketIndex: o.market, side: o.direction.side, base: o.base - o.filled, notional: 0, leverage: nil, estimatedPrice: 0,
                                    limitPrice: Int64(clamping: o.price), slippageBps: 0, reduceOnly: o.reduceOnly, deposit: 0, withdraw: nil, exchangeFee: 0, builderFee: 0, builderTenthBps: 0,
                                    builderSkipped: false, approvesBuilder: nil, createsAccount: false, rent: 0, liquidation: nil, pnl: nil, network: network, program: VelocityProgram.id.base58)
            review.cancels = [id]
            review.triggerPrice = o.triggerPrice > 0 ? Int64(clamping: o.triggerPrice) : nil
        case let .edit(id, newBase, newPrice):
            guard let u = a.user, let o = u.orders.first(where: { $0.id == id }), let m = book.perp[o.market], let kind = VelocityEdit.kind(o) else { throw VelocityBuildError.noOrder }
            guard m.tradable || (o.reduceOnly && m.closable) else { throw VelocityBuildError.closed }
            let trigger = o.kind == .triggerMarket || o.kind == .triggerLimit
            let step = Int64(clamping: max(1, m.stepSize))
            let base = Int64(clamping: newBase) / step * step
            guard base > 0, UInt64(base) >= m.minOrderSize else { throw VelocityBuildError.tooSmall }
            let price = tick(Int64(clamping: newPrice), m.tickSize, up: !trigger && o.direction == .short)
            guard let ctx = VelocityEdit.context(book, user: u, order: o) else { throw VelocityBuildError.unavailable }
            let edit = OrderEdit(kind: kind, oldPrice: Double(trigger ? o.triggerPrice : o.price) / 1e6, oldSize: Double(o.base - o.filled) / 1e9,
                                 price: Double(price) / 1e6, size: Double(base) / 1e9, inPlace: true)
            if let problem = OrderEdit.check(kind: kind, oldPrice: edit.oldPrice, oldSize: edit.oldSize, price: edit.price, size: edit.size, ctx) { throw problem }
            guard let rem = remaining(book, user: u, readablePerp: [o.market]),
                  let ix = VelocityProgram.modify(authority: payer, order: id, base: UInt64(base), price: trigger ? nil : UInt64(price), trigger: trigger ? UInt64(price) : nil, remaining: rem)
            else { throw VelocityBuildError.unavailable }
            ixs.append(ix)
            guard a.sol >= PredictCosts.signatureFee else { throw VelocityBuildError.notEnoughSOL }
            review = VelocityReview(kind: .edit, market: m.name, marketIndex: o.market, side: o.direction.side, base: UInt64(base), notional: VMath.value(base: base, price: price), leverage: nil,
                                    estimatedPrice: 0, limitPrice: trigger ? 0 : price, slippageBps: 0, reduceOnly: o.reduceOnly, deposit: 0, withdraw: nil, exchangeFee: 0, builderFee: 0,
                                    builderTenthBps: 0, builderSkipped: false, approvesBuilder: nil, createsAccount: false, rent: 0, liquidation: nil, pnl: nil,
                                    network: network, program: VelocityProgram.id.base58)
            review.triggerPrice = trigger ? price : nil
            review.takeProfit = kind == .takeProfit
            review.edit = edit
        case let .cancelAll(index):
            guard let u = a.user, let m = book.perp[index] else { throw VelocityBuildError.noOrder }
            let ids = u.orders.filter { $0.market == index }.map(\.id)
            guard !ids.isEmpty, let rem = remaining(book, user: u), let ix = VelocityProgram.cancel(authority: payer, order: nil, market: index, remaining: rem) else { throw VelocityBuildError.noOrder }
            ixs.append(ix)
            review = VelocityReview(kind: .cancel, market: m.name, marketIndex: index, side: nil, base: 0, notional: 0, leverage: nil, estimatedPrice: 0, limitPrice: 0, slippageBps: 0,
                                    reduceOnly: false, deposit: 0, withdraw: nil, exchangeFee: 0, builderFee: 0, builderTenthBps: 0, builderSkipped: false, approvesBuilder: nil,
                                    createsAccount: false, rent: 0, liquidation: nil, pnl: nil, network: network, program: VelocityProgram.id.base58)
            review.cancels = ids
        case let .deposit(amount):
            guard amount > 0, canDeposit else { throw VelocityBuildError.depositsPaused }
            guard a.wallet >= amount else { throw VelocityBuildError.notEnoughUSDT }
            try setup()
            guard let rem = remaining(book, user: a.user, writableSpot: [0]), let ix = VelocityProgram.deposit(authority: payer, spot: quote, amount: amount, remaining: rem) else { throw VelocityBuildError.unavailable }
            ixs.append(ix)
            guard a.sol >= PredictCosts.signatureFee + rent else { throw VelocityBuildError.notEnoughSOL }
            let after = (a.user ?? VelocityUser(address: VelocityProgram.user(payer) ?? payer, authority: payer, spot: [], perp: [])).depositing(quote.scaled(tokens: amount))
            let worst = after.perp.filter(\.open).compactMap { p in book.liquidationPrice(after, market: p.market).map { (p.market, $0) } }.first
            review = VelocityReview(kind: .deposit, market: worst.flatMap { book.perp[$0.0]?.name } ?? "", marketIndex: worst?.0, side: nil, base: 0, notional: 0, leverage: nil,
                                    estimatedPrice: 0, limitPrice: 0, slippageBps: 0, reduceOnly: false, deposit: amount, withdraw: nil, exchangeFee: 0, builderFee: 0,
                                    builderTenthBps: 0, builderSkipped: false, approvesBuilder: nil, createsAccount: a.user == nil, rent: rent, liquidation: worst?.1, pnl: nil,
                                    network: network, program: VelocityProgram.id.base58)
        case let .withdraw(amount):
            guard !book.state.withdrawPaused, quote.pausedOperations & 8 == 0 else { throw VelocityBuildError.withdrawalsPaused }
            guard let u = a.user, let held = u.spot.first(where: { $0.market == 0 && !$0.borrow }) else { throw VelocityBuildError.nothingToWithdraw }
            let open = u.perp.contains(where: \.open)
            let settle = u.perp.filter { !$0.open && $0.quote != 0 }.map(\.market)
            if amount == nil, open { throw VelocityBuildError.overMargin }
            if let amount {
                guard amount > 0 else { throw VelocityBuildError.nothingToWithdraw }
                if open, let r = book.collateral(u, maintenance: false), Int64(clamping: amount) > r.free { throw VelocityBuildError.overMargin }
            }
            if !settle.isEmpty {
                guard let rem = remaining(book, user: u, writablePerp: settle, writableSpot: [0]),
                      let ix = VelocityProgram.settlePnl(authority: payer, markets: settle, remaining: rem) else { throw VelocityBuildError.unavailable }
                ixs += [VelocityProgram.updateAmms(authority: payer, markets: settle.compactMap { book.perp[$0] }), ix]
            }
            guard let ata = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: quote.mint),
                  let rem = remaining(book, user: u, writableSpot: [0], readableSpot: [0]),
                  let ix = VelocityProgram.withdraw(authority: payer, spot: quote, amount: amount ?? .max, reduceOnly: amount == nil, remaining: rem) else { throw VelocityBuildError.unavailable }
            ixs += [ata, ix]
            guard a.sol >= PredictCosts.signatureFee else { throw VelocityBuildError.notEnoughSOL }
            let settled = u.perp.filter { !$0.open }.reduce(Int64(0)) { $0 + $1.quote }
            let all = UInt64(max(0, Int64(clamping: quote.tokens(scaled: held.scaled)) + settled))
            review = VelocityReview(kind: .withdraw, market: "", marketIndex: nil, side: nil, base: 0, notional: 0, leverage: nil, estimatedPrice: 0, limitPrice: 0, slippageBps: 0,
                                    reduceOnly: amount == nil, deposit: 0, withdraw: amount ?? all, exchangeFee: 0, builderFee: 0, builderTenthBps: 0, builderSkipped: false,
                                    approvesBuilder: nil, createsAccount: false, rent: 0,
                                    liquidation: amount.flatMap { amt in
                                        let after = u.depositing(0 &- quote.scaled(tokens: amt))
                                        return after.perp.filter(\.open).compactMap { book.liquidationPrice(after, market: $0.market) }.first
                                    }, pnl: nil, settles: settle.compactMap { book.perp[$0]?.name },
                                    network: network, program: VelocityProgram.id.base58)
        }
        let msg = LegacyMessage(payer: payer, instructions: ixs, blockhash: blockhash)
        _ = try msg.transaction(signatures: [[UInt8](repeating: 0, count: 64)])
        var r = review
        r.networkFee = VelocityPriority.networkFee(priorityMicroLamports)
        guard a.sol >= r.networkFee + r.rent else { throw VelocityBuildError.notEnoughSOL }
        return VelocityTrade(scope: scope, intent: intent, review: r, payer: payer, message: msg)
    }

    public static func estimate(_ m: VelocityPerpMarket, book: VelocityBook, buy: Bool) -> Int64 {
        let mark = book.mark(m) ?? book.oracle(m) ?? 0
        return buy ? VMath.mulDiv(mark, 1_000_000 + Int64(m.longSpread), 1_000_000) : VMath.mulDiv(mark, 1_000_000 - Int64(m.shortSpread), 1_000_000)
    }
}

public extension VelocityUser {
    func depositing(_ scaled: UInt64) -> VelocityUser {
        var s = spot
        if let i = s.firstIndex(where: { $0.market == 0 && !$0.borrow }) { s[i] = VelocitySpotPosition(market: 0, scaled: s[i].scaled &+ scaled, openOrders: s[i].openOrders) }
        else { s.insert(VelocitySpotPosition(market: 0, scaled: scaled), at: 0) }
        return VelocityUser(address: address, authority: authority, spot: s, perp: perp, maxMarginRatio: maxMarginRatio, status: status, openOrders: openOrders)
    }
}

public enum VelocityPriority {
    public static let ceiling: UInt64 = 2_000_000

    public static func pick(_ fees: [UInt64]) -> UInt64 {
        let paid = fees.filter { $0 > 0 }.sorted()
        guard !paid.isEmpty else { return 0 }
        return min(ceiling, paid[min(paid.count - 1, paid.count * 3 / 4)])
    }

    public static func networkFee(_ microLamports: UInt64) -> UInt64 {
        PredictCosts.signatureFee + (UInt64(VelocityProgram.computeUnits) * microLamports + 999_999) / 1_000_000
    }
}

public enum VelocityFailure: Equatable {
    case slippage, margin, oracle, rejected

    public static func of(_ error: String, logs: [String] = []) -> VelocityFailure {
        if logs.contains(where: { $0.contains("oracle deemed invalid") || $0.contains("Oracle: Stale") }) { return .oracle }
        if error.contains("6289") || error.contains("6015") { return .slippage }
        if error.contains("6003") || error.contains("6095") { return .margin }
        return .rejected
    }
}

public protocol VelocitySource: Sendable {
    func config(_ network: String) async throws -> VelocityConfig
    func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?]
    func balance(_ network: String, _ address: String) async throws -> UInt64
    func blockhash(_ network: String) async throws -> PublicKey
    func simulate(_ network: String, _ tx: [UInt8]) async throws -> (error: String?, logs: [String])
    func priorityFee(_ network: String, _ accounts: [PublicKey]) async throws -> UInt64
    func signatures(_ network: String, _ address: PublicKey, limit: Int) async throws -> [String]
    func logs(_ network: String, _ signature: String) async throws -> [String]
    func book(_ network: String, market: String) async throws -> VelocityL2
    func send(_ network: String, _ tx: [UInt8]) async throws -> String
    func status(_ network: String, _ signature: String) async throws -> PredictTxStatus
}

public struct VelocityLiveSource: VelocitySource {
    let chain: PredictLiveSource
    let endpoint: PredictEndpoint
    let store: VelocityConfigStore

    public init(endpoint: PredictEndpoint, store: VelocityConfigStore) {
        self.endpoint = endpoint
        self.store = store
        chain = PredictLiveSource(endpoint: endpoint, store: PredictConfigStore(suite: store.suite))
    }

    public func config(_ network: String) async throws -> VelocityConfig { try await endpoint.perpConfig(network, store: store) }
    public func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?] { try await chain.accounts(network, keys) }
    public func balance(_ network: String, _ address: String) async throws -> UInt64 { try await chain.balance(network, address) }
    public func blockhash(_ network: String) async throws -> PublicKey { try await chain.blockhash(network) }
    public func simulate(_ network: String, _ tx: [UInt8]) async throws -> (error: String?, logs: [String]) {
        let r = try await chain.rpc(network).simulate(tx)
        return (r.error, r.logs)
    }
    public func send(_ network: String, _ tx: [UInt8]) async throws -> String { try await chain.send(network, tx) }

    public func signatures(_ network: String, _ address: PublicKey, limit: Int) async throws -> [String] {
        let r = try await chain.rpc(network).call("getSignaturesForAddress", [address.base58, ["limit": min(limit, 50), "commitment": "confirmed"]]) as? [[String: Any]] ?? []
        return r.filter { $0["err"] is NSNull || $0["err"] == nil }.compactMap { $0["signature"] as? String }
    }

    public func book(_ network: String, market: String) async throws -> VelocityL2 { try await endpoint.perpBook(network, market: market) }

    public func logs(_ network: String, _ signature: String) async throws -> [String] {
        let r = try await chain.rpc(network).call("getTransaction", [signature, ["encoding": "json", "commitment": "confirmed", "maxSupportedTransactionVersion": 0]]) as? [String: Any]
        return (r?["meta"] as? [String: Any])?["logMessages"] as? [String] ?? []
    }

    public func priorityFee(_ network: String, _ accounts: [PublicKey]) async throws -> UInt64 {
        let r = try await chain.rpc(network).call("getRecentPrioritizationFees", [accounts.prefix(128).map(\.base58)]) as? [[String: Any]] ?? []
        return VelocityPriority.pick(r.compactMap { ($0["prioritizationFee"] as? NSNumber)?.uint64Value })
    }
    public func status(_ network: String, _ signature: String) async throws -> PredictTxStatus { try await chain.status(network, signature) }
}

public struct PositionQuote: Sendable, Equatable {
    public let mark: Double
    public let liquidation: Double?
    public let pnl: Double
    public let marginRatio: Double

    public init(mark: Double, liquidation: Double?, pnl: Double = 0, marginRatio: Double = 0) {
        self.mark = mark; self.liquidation = liquidation; self.pnl = pnl; self.marginRatio = marginRatio
    }
}

public extension VelocityBook {
    static func positionID(_ scope: Scope, _ market: UInt16) -> String { "velocity:" + scope.key + ":" + String(market) }

    static func market(of id: String, scope: Scope) -> UInt16? {
        let prefix = "velocity:" + scope.key + ":"
        return id.hasPrefix(prefix) ? UInt16(id.dropFirst(prefix.count)) : nil
    }

    func positions(_ u: VelocityUser, scope: Scope) -> [(Position, PositionQuote)] {
        guard let risk = collateral(u, maintenance: true) else { return [] }
        let open = u.perp.filter(\.open).compactMap { p in perp[p.market].flatMap { m in oracle(m).map { (p, m, $0) } } }
        let total = open.reduce(Int64(0)) { $0 + VMath.value(base: $1.0.base, price: $1.2) }
        return open.map { p, m, o in
            let mk = mark(m) ?? o
            let share = total > 0 ? Double(VMath.value(base: p.base, price: o)) / Double(total) : 0
            let position = Position(id: Self.positionID(scope, p.market), symbol: m.symbol, side: p.direction.side, size: Double(abs(p.base)) / 1e9,
                                    entry: Double(VMath.entryPrice(p)) / 1e6, margin: max(0, Double(risk.totalCollateral)) / 1e6 * share,
                                    funding: Double(VMath.unsettledFunding(p, m)) / 1e6)
            let quote = PositionQuote(mark: Double(mk) / 1e6, liquidation: liquidationPrice(u, market: p.market).map { Double($0) / 1e6 }, pnl: Double(VMath.pnl(p, m, price: mk)) / 1e6,
                                      marginRatio: risk.totalCollateral > 0 ? Double(risk.marginRequirement) / Double(risk.totalCollateral) : 9.99)
            return (position, quote)
        }
    }
}

public enum VelocityEdit {
    public static func kind(_ o: VelocityOpenOrder) -> OrderEditKind? {
        switch o.kind {
        case .triggerMarket, .triggerLimit: o.takesProfit ? .takeProfit : .stopLoss
        case .limit: o.direction == .long ? .limitBuy : .limitSell
        default: nil
        }
    }

    public static func context(_ book: VelocityBook, user u: VelocityUser, order o: VelocityOpenOrder) -> OrderEdit.Context? {
        guard let m = book.perp[o.market], let mark = book.mark(m) else { return nil }
        let p = u.position(o.market).flatMap { $0.base == 0 ? nil : $0 }
        let custom = max(UInt32(p?.maxMarginRatio ?? 0), u.maxMarginRatio)
        let ratio = Double(VMath.marginRatio(m, base: VMath.base, maintenance: false, custom: custom)) / Double(VMath.margin)
        let free = o.reduceOnly ? Double.infinity : book.collateral(u, maintenance: false).map { Double($0.free) / 1e6 }
        return OrderEdit.Context(mark: Double(mark) / 1e6, long: p.map { $0.base > 0 }, position: p.map { Double(abs($0.base)) / 1e9 },
                                 liquidation: p != nil ? book.liquidationPrice(u, market: o.market).map { Double($0) / 1e6 } : nil, freeMargin: free, marginRatio: ratio)
    }
}
