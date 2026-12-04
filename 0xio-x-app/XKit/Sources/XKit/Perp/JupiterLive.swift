import Foundation

public struct JupiterBook: Sendable, Equatable {
    public static let network = "mainnet"
    public static let maxPriceAge: Int64 = 30
    public let pool: JupiterPool
    public let custodies: [PublicKey: JupiterCustody]
    public let prices: [PublicKey: JupiterPrice]
    public let rent: SolanaRent

    public init(pool: JupiterPool, custodies: [JupiterCustody], prices: [JupiterPrice], rent: SolanaRent) {
        self.pool = pool
        self.rent = rent
        self.custodies = Dictionary(custodies.map { ($0.address, $0) }, uniquingKeysWith: { a, _ in a })
        self.prices = Dictionary(prices.map { ($0.mint, $0) }, uniquingKeysWith: { a, _ in a })
    }

    public func custody(_ m: JupiterMarket) -> JupiterCustody? { custodies[m.custody] }
    public var usdc: JupiterCustody? { JupiterProgram.custody(JupiterProgram.usdc).flatMap { custodies[$0] } }

    public func price(_ c: JupiterCustody, now: Int64) -> UInt64? {
        guard let p = prices[c.mint], p.price > 0, now - p.publishTime <= Self.maxPriceAge else { return nil }
        return p.price
    }

    public static func load(_ fetch: @Sendable ([PublicKey]) async throws -> [[UInt8]?]) async throws -> JupiterBook {
        let head = try await fetch([JupiterProgram.pool, .rentSysvar])
        guard head.count == 2, let raw = head[0], let pool = JupiterPool(data: raw), let rent = SolanaRent(head[1]) else { throw SolanaRPCError.badResponse }
        let keys = (JupiterMarket.allCases.map(\.custody) + [JupiterProgram.custody(JupiterProgram.usdc)].compactMap { $0 }).filter(pool.custodies.contains)
        let data = try await fetch(keys)
        guard data.count == keys.count else { throw SolanaRPCError.badResponse }
        let custodies = keys.enumerated().compactMap { i, k in data[i].flatMap { JupiterCustody(address: k, data: $0) } }
        let feeds = try await fetch(custodies.map(\.agOracle))
        guard feeds.count == custodies.count else { throw SolanaRPCError.badResponse }
        let prices = custodies.enumerated().compactMap { i, c in feeds[i].flatMap(JupiterPrice.init(data:)).flatMap { $0.mint == c.mint ? $0 : nil } }
        return JupiterBook(pool: pool, custodies: custodies, prices: prices, rent: rent)
    }
}

public struct JupiterAccount: Sendable, Equatable {
    public let owner: PublicKey
    public let positions: [JupiterPosition]
    public let created: Set<PublicKey>
    public let wallet: UInt64
    public let hasWallet: Bool
    public let sol: UInt64

    public init(owner: PublicKey, positions: [JupiterPosition], created: Set<PublicKey>? = nil, wallet: UInt64, hasWallet: Bool = true, sol: UInt64) {
        self.owner = owner; self.positions = positions; self.created = created ?? Set(positions.map(\.address)); self.wallet = wallet; self.hasWallet = hasWallet; self.sol = sol
    }

    public static func slots(owner: PublicKey) -> [(JupiterMarket, Side, PublicKey)]? {
        guard let usdc = JupiterProgram.custody(JupiterProgram.usdc) else { return nil }
        var out: [(JupiterMarket, Side, PublicKey)] = []
        for m in JupiterMarket.allCases {
            for s in [Side.long, .short] {
                guard let k = JupiterProgram.position(owner: owner, custody: m.custody, collateral: s == .long ? m.custody : usdc, side: s) else { return nil }
                out.append((m, s, k))
            }
        }
        return out
    }

    public static func keys(owner: PublicKey) -> [PublicKey]? {
        guard let s = slots(owner: owner), let ata = PublicKey.associatedTokenAddress(owner: owner, mint: JupiterProgram.usdc) else { return nil }
        return s.map(\.2) + [ata]
    }

    public static func decode(owner: PublicKey, data: [[UInt8]?], sol: UInt64) -> JupiterAccount? {
        guard let s = slots(owner: owner), data.count == s.count + 1 else { return nil }
        var positions: [JupiterPosition] = [], created: Set<PublicKey> = []
        for (i, slot) in s.enumerated() {
            guard let d = data[i] else { continue }
            guard let p = JupiterPosition(address: slot.2, data: d), p.owner == owner else { return nil }
            created.insert(slot.2)
            if p.open { positions.append(p) }
        }
        return JupiterAccount(owner: owner, positions: positions, created: created, wallet: TokenAccount.amount(data[s.count]), hasWallet: data[s.count] != nil, sol: sol)
    }

    public func position(_ m: JupiterMarket, _ side: Side) -> JupiterPosition? { positions.first { $0.custody == m.custody && $0.side == side } }
}

public enum JupiterTrigger: Sendable, Equatable { case takeProfit, stopLoss }

public enum JupiterIntent: Sendable, Equatable {
    case open(market: JupiterMarket, side: Side, collateral: UInt64, leverage: Double, slippageBps: UInt64)
    case decrease(market: JupiterMarket, side: Side, sizeUsd: UInt64, slippageBps: UInt64)
    case close(market: JupiterMarket, side: Side, slippageBps: UInt64)
    case trigger(market: JupiterMarket, side: Side, kind: JupiterTrigger, price: UInt64)
    case cancel(request: PublicKey, JupiterPositionRequest)
    case edit(request: PublicKey, JupiterPositionRequest, price: UInt64, sizeUsd: UInt64)
}

public enum JupiterKind: String, Sendable, Equatable { case open, decrease, close, takeProfit, stopLoss, cancel, edit }

public enum JupiterBuildError: Error, Equatable { case unavailable, closed, staleOracle, tooSmall, noPosition, notEnoughUSDC, notEnoughSOL, overLeverage, overCapacity, badTrigger, notCancellable }

public struct JupiterReview: Sendable, Equatable {
    public static let venue = "Jupiter Perps"
    public let kind: JupiterKind
    public let market: String
    public let side: Side?
    public let collateralIn: UInt64
    public let collateralUsdDelta: UInt64
    public let sizeUsdDelta: UInt64
    public let sizeUsd: UInt64
    public let collateralUsd: UInt64
    public let leverage: Double?
    public let estimatedPrice: UInt64
    public let limitPrice: UInt64?
    public let minimumOut: UInt64?
    public let slippageBps: UInt64
    public let triggerPrice: UInt64?
    public let positionFee: UInt64
    public let impactFee: UInt64
    public let swapFee: UInt64
    public let borrowFee: UInt64
    public let liquidation: UInt64?
    public let pnl: Int64?
    public let receive: UInt64?
    public let rent: UInt64
    public var networkFee: UInt64 = PredictCosts.signatureFee
    public var edit: OrderEdit?
    public let request: String
    public let position: String
    public let network: String
    public let program: String
    public var venue: String { Self.venue }
}

public struct JupiterTrade: Sendable, Equatable {
    public static let swapBufferBps: UInt64 = 100
    public static let maxLeverage = 20.0
    public let scope: Scope
    public let intent: JupiterIntent
    public let review: JupiterReview
    public let payer: PublicKey
    public let message: LegacyMessage
    public let request: PublicKey
    public let position: PublicKey
    public let before: JupiterPosition?

    public func assertScope(_ current: Scope?, network: String) throws {
        guard let current, current == scope, PredictNetwork.chain(scope) == network, payer.base58 == current.address else { throw TransactionError.scope }
    }

    public var watch: JupiterWatch.Target { JupiterWatch.Target(kind: review.kind, request: request, position: position, before: before, trigger: review.kind == .edit ? review.triggerPrice : nil) }

    static func limit(_ price: UInt64, slippageBps: UInt64, up: Bool) -> UInt64 {
        up ? JMath.mulDivUp(price, JMath.bps + slippageBps, JMath.bps) : JMath.mulDiv(price, JMath.bps - min(slippageBps, JMath.bps - 1), JMath.bps)
    }

    public static func build(scope: Scope, network: String, book: JupiterBook, account a: JupiterAccount, intent: JupiterIntent, counter: UInt64, now: Int64,
                             blockhash: PublicKey, priorityMicroLamports: UInt64 = 0) throws -> JupiterTrade {
        guard network == JupiterBook.network, PredictNetwork.chain(scope) == network, let payer = PublicKey(base58: scope.address), payer == a.owner else { throw TransactionError.scope }
        guard let usdc = book.usdc else { throw JupiterBuildError.unavailable }
        var ixs = [PredictProgram.computeLimit(JupiterProgram.computeUnits)]
        if priorityMicroLamports > 0 { ixs.append(PredictProgram.computePrice(priorityMicroLamports)) }
        let requestRent = book.rent.exempt(JupiterPositionRequest.allocated) + book.rent.tokenAccount
        let walletRent = a.hasWallet ? 0 : book.rent.tokenAccount
        let review: JupiterReview, request: PublicKey, positionKey: PublicKey, before: JupiterPosition?
        func market(_ m: JupiterMarket) throws -> (JupiterCustody, UInt64, UInt64) {
            guard let c = book.custody(m) else { throw JupiterBuildError.unavailable }
            guard let p = book.price(c, now: now), let u = book.price(usdc, now: now) else { throw JupiterBuildError.staleOracle }
            return (c, p, u)
        }
        func held(_ m: JupiterMarket, _ side: Side) throws -> (JupiterPosition, JupiterCustody) {
            guard let p = a.position(m, side), let cc = book.custodies[p.collateralCustody] else { throw JupiterBuildError.noPosition }
            return (p, cc)
        }
        switch intent {
        case let .open(m, side, amount, leverage, slip):
            let (c, price, usdcPrice) = try market(m)
            guard c.allowIncrease, leverage >= 1 else { throw JupiterBuildError.closed }
            guard leverage <= maxLeverage else { throw JupiterBuildError.overLeverage }
            guard amount > 0 else { throw JupiterBuildError.tooSmall }
            guard a.wallet >= amount else { throw JupiterBuildError.notEnoughUSDC }
            let cc = side == .long ? c : usdc
            guard let key = JupiterProgram.position(owner: payer, custody: c.address, collateral: cc.address, side: side) else { throw TransactionError.noPayer }
            let existing = a.positions.first { $0.address == key }
            let usdIn = JMath.tokenUsd(amount, decimals: usdc.decimals, price: usdcPrice)
            let limit = limit(price, slippageBps: slip, up: side == .long)
            var swapFee: UInt64 = 0, minOut: UInt64?
            if side == .long {
                swapFee = JMath.mulDivUp(usdIn, JMath.swapFeeBps(pool: book.pool, from: usdc, to: c, fromPrice: usdcPrice, toPrice: price, usd: usdIn), JMath.bps)
                minOut = JMath.mulDiv(JMath.tokens(usd: amount, decimals: c.decimals, price: limit), JMath.bps - swapBufferBps, JMath.bps)
            }
            let collateralUsd = usdIn - min(usdIn, swapFee)
            guard collateralUsd >= JupiterProgram.minCollateralUsd else { throw JupiterBuildError.tooSmall }
            let size = JMath.openSize(collateralUsd: collateralUsd, leverage: leverage, custody: c, now: now)
            guard size > 0 else { throw JupiterBuildError.tooSmall }
            let fee = JMath.positionFee(size: size, custody: c, increase: true, now: now)
            let borrow = existing.map { JMath.borrowFee($0, collateral: cc, now: now) } ?? 0
            let entry = existing.map { JMath.averagePrice($0, price: price, sizeDelta: size) } ?? price
            let afterSize = (existing?.sizeUsd ?? 0) + size
            let afterCollateral = (existing?.collateralUsd ?? 0) + collateralUsd - min(collateralUsd, fee.total + borrow)
            guard afterCollateral > 0, JMath.leverage(size: afterSize, collateral: afterCollateral) <= min(maxLeverage, JMath.maxLeverage(c)) else { throw JupiterBuildError.overLeverage }
            guard c.maxPositionSizeUsd == 0 || afterSize <= c.maxPositionSizeUsd else { throw JupiterBuildError.overCapacity }
            guard let (ix, req) = JupiterProgram.increaseMarketRequest(owner: payer, position: key, custody: c.address, collateral: cc.address, inputMint: usdc.mint, side: side,
                                                                       sizeUsd: size, collateralTokens: amount, priceSlippage: limit, minimumOut: minOut, counter: counter) else { throw TransactionError.noPayer }
            ixs.append(ix)
            request = req; positionKey = key; before = existing
            review = JupiterReview(kind: .open, market: m.rawValue, side: side, collateralIn: amount, collateralUsdDelta: collateralUsd, sizeUsdDelta: size, sizeUsd: afterSize,
                                   collateralUsd: afterCollateral, leverage: JMath.leverage(size: afterSize, collateral: afterCollateral), estimatedPrice: entry, limitPrice: limit,
                                   minimumOut: minOut, slippageBps: slip, triggerPrice: nil, positionFee: fee.base, impactFee: fee.impact, swapFee: swapFee, borrowFee: borrow,
                                   liquidation: JMath.liquidationPrice(side: side, entry: entry, size: afterSize, collateral: afterCollateral, custody: c, borrowFee: 0), pnl: nil, receive: nil,
                                   rent: requestRent + (a.created.contains(key) ? 0 : book.rent.exempt(JupiterPosition.allocated)), request: req.base58, position: key.base58,
                                   network: network, program: JupiterProgram.id.base58)
        case let .decrease(m, side, _, slip), let .close(m, side, slip):
            let (c, price, usdcPrice) = try market(m)
            guard c.allowDecrease else { throw JupiterBuildError.closed }
            let (p, cc) = try held(m, side)
            var delta = p.sizeUsd
            if case let .decrease(_, _, want, _) = intent { delta = min(want, p.sizeUsd) }
            guard delta > 0 else { throw JupiterBuildError.tooSmall }
            let entire = delta == p.sizeUsd
            let collateralDelta = entire ? 0 : JMath.decreaseCollateral(p, sizeDelta: delta)
            let limit = limit(price, slippageBps: slip, up: side == .short)
            let fee = JMath.positionFee(size: delta, custody: c, increase: false, now: now)
            let borrow = JMath.borrowFee(p, collateral: cc, now: now)
            let gain = JMath.pnl(side: side, entry: p.price, size: delta, price: price)
            let back = Int64(clamping: entire ? p.collateralUsd : collateralDelta) + gain - Int64(clamping: fee.total + borrow)
            var usd = UInt64(max(0, back)), swapFee: UInt64 = 0
            if !cc.isStable, usd > 0 {
                swapFee = JMath.mulDivUp(usd, JMath.swapFeeBps(pool: book.pool, from: cc, to: usdc, fromPrice: price, toPrice: usdcPrice, usd: usd), JMath.bps)
                usd -= min(usd, swapFee)
            }
            guard let ata = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: usdc.mint),
                  let (ix, req) = JupiterProgram.decreaseMarketRequest(owner: payer, position: p, desiredMint: usdc.mint, collateralUsd: collateralDelta, sizeUsd: entire ? 0 : delta,
                                                                       priceSlippage: limit, entire: entire, counter: counter) else { throw TransactionError.noPayer }
            ixs += [ata, ix]
            request = req; positionKey = p.address; before = p
            let afterSize = p.sizeUsd - delta, afterCollateral = entire ? 0 : p.collateralUsd - collateralDelta
            review = JupiterReview(kind: entire ? .close : .decrease, market: m.rawValue, side: side, collateralIn: 0, collateralUsdDelta: collateralDelta, sizeUsdDelta: delta,
                                   sizeUsd: afterSize, collateralUsd: afterCollateral, leverage: entire ? nil : JMath.leverage(size: afterSize, collateral: afterCollateral),
                                   estimatedPrice: price, limitPrice: limit, minimumOut: nil, slippageBps: slip, triggerPrice: nil, positionFee: fee.base, impactFee: fee.impact,
                                   swapFee: swapFee, borrowFee: borrow,
                                   liquidation: entire ? nil : JMath.liquidationPrice(side: side, entry: p.price, size: afterSize, collateral: afterCollateral, custody: c,
                                                                                borrowFee: JMath.mulDiv(borrow, afterSize, p.sizeUsd)),
                                   pnl: gain - Int64(clamping: fee.total + borrow), receive: JMath.tokens(usd: usd, decimals: usdc.decimals, price: usdcPrice), rent: requestRent + walletRent,
                                   request: req.base58, position: p.address.base58, network: network, program: JupiterProgram.id.base58)
        case let .trigger(m, side, kind, trigger):
            let (c, price, usdcPrice) = try market(m)
            guard c.allowDecrease else { throw JupiterBuildError.closed }
            let (p, cc) = try held(m, side)
            let above = (side == .long) == (kind == .takeProfit)
            let borrow = JMath.borrowFee(p, collateral: cc, now: now)
            let liq = JMath.liquidationPrice(p, custody: c, borrowFee: borrow)
            guard trigger > 0, above ? trigger > price : trigger < price else { throw JupiterBuildError.badTrigger }
            if let l = liq, kind == .stopLoss, side == .long ? trigger <= l : trigger >= l { throw JupiterBuildError.badTrigger }
            let fee = JMath.positionFee(size: p.sizeUsd, custody: c, increase: false, now: now)
            let gain = JMath.pnl(p, price: trigger) - Int64(clamping: fee.total + borrow)
            let usd = UInt64(max(0, Int64(clamping: p.collateralUsd) + gain))
            guard let ata = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: usdc.mint),
                  let (ix, req) = JupiterProgram.triggerRequest(owner: payer, position: p, custody: c, desiredMint: usdc.mint, triggerPrice: trigger, above: above, counter: counter)
            else { throw TransactionError.noPayer }
            ixs += [ata, ix]
            request = req; positionKey = p.address; before = p
            review = JupiterReview(kind: kind == .takeProfit ? .takeProfit : .stopLoss, market: m.rawValue, side: side, collateralIn: 0, collateralUsdDelta: 0, sizeUsdDelta: p.sizeUsd,
                                   sizeUsd: p.sizeUsd, collateralUsd: p.collateralUsd, leverage: JMath.leverage(size: p.sizeUsd, collateral: p.collateralUsd), estimatedPrice: price,
                                   limitPrice: nil, minimumOut: nil, slippageBps: 0, triggerPrice: trigger, positionFee: fee.base, impactFee: fee.impact, swapFee: 0, borrowFee: borrow,
                                   liquidation: liq, pnl: gain, receive: JMath.tokens(usd: usd, decimals: usdc.decimals, price: usdcPrice), rent: requestRent + walletRent,
                                   request: req.base58, position: p.address.base58, network: network, program: JupiterProgram.id.base58)
        case let .edit(address, r, trigger, sizeUsd):
            guard r.owner == payer, !r.executed, r.type == .trigger, let side = r.side, let above = r.triggerAbove, let m = JupiterMarket.of(custody: r.custody) else { throw JupiterBuildError.notCancellable }
            let (c, price, _) = try market(m)
            guard c.allowDecrease, !c.disableCloseRequest else { throw JupiterBuildError.closed }
            let (p, cc) = try held(m, side)
            guard p.address == r.position else { throw JupiterBuildError.noPosition }
            let kind: OrderEditKind = above == (side == .long) ? .takeProfit : .stopLoss
            let liq = JMath.liquidationPrice(p, custody: c, borrowFee: JMath.borrowFee(p, collateral: cc, now: now))
            let oldSize = r.entirePosition == true ? p.sizeUsd : min(r.sizeUsdDelta, p.sizeUsd), entire = sizeUsd >= p.sizeUsd
            let ctx = OrderEdit.Context(mark: Double(price) / 1e6, long: side == .long, position: Double(p.sizeUsd) / 1e6, liquidation: liq.map { Double($0) / 1e6 }, freeMargin: nil, marginRatio: 0)
            let sameSize = entire ? r.entirePosition == true : r.entirePosition != true && r.sizeUsdDelta == sizeUsd
            let edit = OrderEdit(kind: kind, oldPrice: Double(r.triggerPrice ?? 0) / 1e6, oldSize: Double(oldSize) / 1e6, price: Double(trigger) / 1e6,
                                 size: Double(entire ? p.sizeUsd : sizeUsd) / 1e6, inPlace: sameSize)
            if let problem = OrderEdit.check(kind: kind, oldPrice: edit.oldPrice, oldSize: edit.oldSize, price: edit.price, size: edit.size, ctx) { throw problem }
            if sameSize {
                guard let ix = JupiterProgram.updateTriggerRequest(owner: payer, request: address, r, custody: c, triggerPrice: trigger) else { throw TransactionError.noPayer }
                ixs.append(ix)
                request = address
            } else {
                guard sizeUsd > 0, let ata = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: r.mint),
                      let close = JupiterProgram.closeRequest(owner: payer, request: address, r),
                      let (ix, req) = JupiterProgram.triggerRequest(owner: payer, position: p, custody: c, desiredMint: r.mint, triggerPrice: trigger, above: above, counter: counter,
                                                                     sizeUsd: entire ? nil : sizeUsd) else { throw TransactionError.noPayer }
                ixs += [ata, close, ix]
                request = req
            }
            positionKey = p.address; before = p
            var rv = JupiterReview(kind: .edit, market: m.rawValue, side: side, collateralIn: 0, collateralUsdDelta: 0, sizeUsdDelta: entire ? p.sizeUsd : sizeUsd, sizeUsd: p.sizeUsd,
                                   collateralUsd: p.collateralUsd, leverage: nil, estimatedPrice: price, limitPrice: nil, minimumOut: nil, slippageBps: 0, triggerPrice: trigger,
                                   positionFee: 0, impactFee: 0, swapFee: 0, borrowFee: 0, liquidation: liq, pnl: nil, receive: nil, rent: sameSize ? 0 : requestRent, request: request.base58,
                                   position: p.address.base58, network: network, program: JupiterProgram.id.base58)
            rv.edit = edit
            review = rv
        case let .cancel(address, r):
            guard r.owner == payer, !r.executed, r.type == .trigger || now > r.updateTime + book.pool.maxRequestExecutionSec else { throw JupiterBuildError.notCancellable }
            guard let c = book.custodies[r.custody], !c.disableCloseRequest else { throw JupiterBuildError.closed }
            guard let ata = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: r.mint),
                  let ix = JupiterProgram.closeRequest(owner: payer, request: address, r) else { throw TransactionError.noPayer }
            ixs += [ata, ix]
            request = address; positionKey = r.position; before = a.positions.first { $0.address == r.position }
            review = JupiterReview(kind: .cancel, market: JupiterMarket.of(custody: r.custody)?.rawValue ?? "", side: r.side, collateralIn: 0, collateralUsdDelta: 0,
                                   sizeUsdDelta: r.sizeUsdDelta, sizeUsd: before?.sizeUsd ?? 0, collateralUsd: before?.collateralUsd ?? 0, leverage: nil, estimatedPrice: 0,
                                   limitPrice: r.priceSlippage, minimumOut: nil, slippageBps: 0, triggerPrice: r.triggerPrice, positionFee: 0, impactFee: 0, swapFee: 0, borrowFee: 0,
                                   liquidation: nil, pnl: nil, receive: r.mint == usdc.mint ? r.collateralDelta : nil,
                                   rent: r.mint == usdc.mint ? walletRent : book.rent.tokenAccount, request: address.base58, position: r.position.base58,
                                   network: network, program: JupiterProgram.id.base58)
        }
        let msg = LegacyMessage(payer: payer, instructions: ixs, blockhash: blockhash)
        _ = try msg.transaction(signatures: [[UInt8](repeating: 0, count: 64)])
        var r = review
        r.networkFee = PredictCosts.signatureFee + (UInt64(JupiterProgram.computeUnits) * priorityMicroLamports + 999_999) / 1_000_000
        guard a.sol >= r.networkFee + r.rent else { throw JupiterBuildError.notEnoughSOL }
        return JupiterTrade(scope: scope, intent: intent, review: r, payer: payer, message: msg, request: request, position: positionKey, before: before)
    }
}

public enum JupiterWatch {
    public enum State: Sendable, Equatable { case pending, done, notDone, notConfirmed }

    public struct Target: Sendable, Equatable {
        public let kind: JupiterKind
        public let request: PublicKey
        public let position: PublicKey
        public let before: JupiterPosition?
        public let trigger: UInt64?
        public init(kind: JupiterKind, request: PublicKey, position: PublicKey, before: JupiterPosition?, trigger: UInt64? = nil) {
            self.kind = kind; self.request = request; self.position = position; self.before = before; self.trigger = trigger
        }
    }

    static func moved(_ before: JupiterPosition?, _ after: JupiterPosition?) -> Bool {
        guard let b = before else { return after?.open == true }
        guard let a = after else { return false }
        return a.updateTime != b.updateTime || a.sizeUsd != b.sizeUsd || a.collateralUsd != b.collateralUsd
    }

    public static func judge(_ t: Target, tx: PredictTxStatus, request: [UInt8]?, position: [UInt8]?) -> State {
        if tx == .failed { return .notDone }
        let req = request.flatMap { JupiterPositionRequest(address: t.request, data: $0) }
        let pos = position.flatMap { JupiterPosition(address: t.position, data: $0) }
        switch t.kind {
        case .takeProfit, .stopLoss:
            if req != nil { return .done }
            if tx == .confirmed { return moved(t.before, pos) ? .done : .notDone }
            return .pending
        case .cancel:
            if req == nil, tx == .confirmed { return .done }
            return .pending
        case .edit:
            guard tx == .confirmed else { return .pending }
            return req != nil && req?.triggerPrice == t.trigger ? .done : .notDone
        case .open, .decrease, .close:
            if req != nil || (t.before != nil && pos == nil) { return .pending }
            if moved(t.before, pos) { return .done }
            return tx == .confirmed ? .notDone : .pending
        }
    }

    public static func deadline(submitted: Int64, pool: JupiterPool) -> Int64 { submitted + max(45, pool.maxRequestExecutionSec) + 60 }

    public static func run(_ t: Target, signature: String, network: String, source: some JupiterSource, deadline: Int64,
                           now: @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) },
                           pause: @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(1500)) }) async -> State {
        while now() <= deadline {
            await pause()
            let tx = (try? await source.status(network, signature)) ?? .unknown
            guard let data = try? await source.accounts(network, [t.request, t.position]), data.count == 2 else { continue }
            let s = judge(t, tx: tx, request: data[0], position: data[1])
            if s != .pending { return s }
        }
        return .notConfirmed
    }
}

public enum JupiterFailure: Equatable {
    case slippage, margin, oracle, rejected

    public static func of(_ error: String, logs: [String] = []) -> JupiterFailure {
        let code = { (c: Int) in error.contains("\(c)") }
        if [6008, 6020, 6021, 6038].contains(where: code) { return .slippage }
        if [6007, 6022, 6062, 6019].contains(where: code) { return .margin }
        if [6003, 6004, 6044, 6045, 6046, 6047, 6048, 6049, 6050, 6055].contains(where: code) { return .oracle }
        return .rejected
    }
}

public protocol JupiterSource: Sendable {
    func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?]
    func balance(_ network: String, _ address: String) async throws -> UInt64
    func blockhash(_ network: String) async throws -> PublicKey
    func simulate(_ network: String, _ tx: [UInt8]) async throws -> (error: String?, logs: [String])
    func priorityFee(_ network: String, _ accounts: [PublicKey]) async throws -> UInt64
    func send(_ network: String, _ tx: [UInt8]) async throws -> String
    func status(_ network: String, _ signature: String) async throws -> PredictTxStatus
    func requests(_ network: String, owner: PublicKey) async throws -> [(PublicKey, JupiterPositionRequest)]
}

public struct JupiterLiveSource: JupiterSource {
    let chain: PredictLiveSource

    public init(endpoint: PredictEndpoint, suite: String) { chain = PredictLiveSource(endpoint: endpoint, store: PredictConfigStore(suite: suite)) }

    public func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?] { try await chain.accounts(network, keys) }
    public func balance(_ network: String, _ address: String) async throws -> UInt64 { try await chain.balance(network, address) }
    public func blockhash(_ network: String) async throws -> PublicKey { try await chain.blockhash(network) }
    public func simulate(_ network: String, _ tx: [UInt8]) async throws -> (error: String?, logs: [String]) {
        let r = try await chain.rpc(network).simulate(tx)
        return (r.error, r.logs)
    }
    public func priorityFee(_ network: String, _ accounts: [PublicKey]) async throws -> UInt64 {
        let r = try await chain.rpc(network).call("getRecentPrioritizationFees", [accounts.prefix(128).map(\.base58)]) as? [[String: Any]] ?? []
        return VelocityPriority.pick(r.compactMap { ($0["prioritizationFee"] as? NSNumber)?.uint64Value })
    }
    public func send(_ network: String, _ tx: [UInt8]) async throws -> String { try await chain.send(network, tx) }
    public func status(_ network: String, _ signature: String) async throws -> PredictTxStatus { try await chain.status(network, signature) }

    public func requests(_ network: String, owner: PublicKey) async throws -> [(PublicKey, JupiterPositionRequest)] {
        let r = try await chain.rpc(network).call("getProgramAccounts", [JupiterProgram.id.base58, [
            "encoding": "base64", "commitment": "confirmed",
            "filters": [["dataSize": JupiterPositionRequest.allocated], ["memcmp": ["offset": 8, "bytes": owner.base58]]],
        ]])
        guard let list = JupiterPositionRequest.list(r, owner: owner) else { throw SolanaRPCError.badResponse }
        return list
    }
}

public extension JupiterPositionRequest {
    static func list(_ result: Any, owner: PublicKey) -> [(PublicKey, JupiterPositionRequest)]? {
        guard let rows = result as? [[String: Any]] else { return nil }
        return rows.compactMap { e in
            guard let k = (e["pubkey"] as? String).flatMap({ PublicKey(base58: $0) }),
                  let b = ((e["account"] as? [String: Any])?["data"] as? [Any])?.first as? String, let d = Data(base64Encoded: b),
                  let r = JupiterPositionRequest(address: k, data: Array(d)), r.owner == owner else { return nil }
            return (k, r)
        }.sorted { $0.1.openTime < $1.1.openTime }
    }
}

public extension JupiterAccount {
    static func load(owner: PublicKey, network: String, source: some JupiterSource) async throws -> JupiterAccount {
        guard let keys = keys(owner: owner) else { throw TransactionError.scope }
        let data = try await source.accounts(network, keys)
        let sol = try await source.balance(network, owner.base58)
        guard let a = decode(owner: owner, data: data, sol: sol) else { throw SolanaRPCError.badResponse }
        return a
    }
}

public extension JupiterBook {
    static func positionID(_ scope: Scope, _ p: JupiterPosition) -> String { "jupiter:" + scope.key + ":" + p.address.base58 }

    func positions(_ a: JupiterAccount, scope: Scope, now: Int64) -> [(Position, PositionQuote)] {
        a.positions.compactMap { p in
            guard let m = JupiterMarket.of(custody: p.custody), let c = custodies[p.custody], let cc = custodies[p.collateralCustody], let mark = price(c, now: now) else { return nil }
            let borrow = JMath.borrowFee(p, collateral: cc, now: now)
            let cap = price(cc, now: now).map { JMath.tokenUsd(p.lockedAmount, decimals: cc.decimals, price: $0) }
            let gain = JMath.pnl(p, price: mark, maxProfit: cap)
            let position = Position(id: Self.positionID(scope, p), symbol: m.rawValue, side: p.side, size: Double(p.sizeUsd) / Double(p.price),
                                    entry: Double(p.price) / 1e6, margin: Double(p.collateralUsd) / 1e6, funding: -Double(borrow) / 1e6)
            let maintenance = Double(JMath.mulDiv(p.sizeUsd, JMath.bps, c.maxLeverage))
            let equity = Double(p.collateralUsd) + Double(gain) - Double(borrow + JMath.closeFeeShown(size: p.sizeUsd, custody: c))
            let quote = PositionQuote(mark: Double(mark) / 1e6, liquidation: JMath.liquidationPrice(p, custody: c, borrowFee: borrow).map { Double($0) / 1e6 },
                                      pnl: Double(gain) / 1e6, marginRatio: equity > 0 ? maintenance / equity : 9.99)
            return (position, quote)
        }
    }
}

public enum JupiterEdit {
    public static func kind(_ r: JupiterPositionRequest) -> OrderEditKind? {
        guard r.type == .trigger, !r.executed, let side = r.side, let above = r.triggerAbove else { return nil }
        return above == (side == .long) ? .takeProfit : .stopLoss
    }

    public static func size(_ r: JupiterPositionRequest, position p: JupiterPosition) -> UInt64 { r.entirePosition == true ? p.sizeUsd : min(r.sizeUsdDelta, p.sizeUsd) }

    public static func context(_ book: JupiterBook, account a: JupiterAccount, request r: JupiterPositionRequest, now: Int64) -> OrderEdit.Context? {
        guard let side = r.side, let m = JupiterMarket.of(custody: r.custody), let c = book.custody(m), let price = book.price(c, now: now),
              let p = a.position(m, side), p.address == r.position, let cc = book.custodies[p.collateralCustody] else { return nil }
        let liq = JMath.liquidationPrice(p, custody: c, borrowFee: JMath.borrowFee(p, collateral: cc, now: now))
        return OrderEdit.Context(mark: Double(price) / 1e6, long: side == .long, position: Double(p.sizeUsd) / 1e6, liquidation: liq.map { Double($0) / 1e6 }, freeMargin: nil, marginRatio: 0)
    }
}
