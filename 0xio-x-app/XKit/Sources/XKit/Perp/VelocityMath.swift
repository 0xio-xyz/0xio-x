import Foundation

public enum VMath {
    public static let price: Int64 = 1_000_000
    public static let base: Int64 = 1_000_000_000
    public static let quote: Int64 = 1_000_000
    public static let margin: Int64 = 10_000
    static let fundingBuffer: Int64 = 1_000
    static let imfDenominator: Int64 = 10_000_000

    public static func mulDiv(_ a: Int64, _ b: Int64, _ c: Int64) -> Int64 {
        guard c != 0 else { return 0 }
        let negative = ((a < 0) != (b < 0)) != (c < 0)
        let (h, l) = a.magnitude.multipliedFullWidth(by: b.magnitude)
        guard h < c.magnitude else { return negative ? .min : .max }
        let q = c.magnitude.dividingFullWidth((h, l)).quotient
        guard q <= UInt64(Int64.max) else { return negative ? .min : .max }
        return negative ? -Int64(q) : Int64(q)
    }

    static func pow10(_ n: Int) -> Int64 { (0..<max(0, min(n, 18))).reduce(Int64(1)) { r, _ in r * 10 } }

    static func mulDivUp(_ a: Int64, _ b: Int64, _ c: Int64) -> Int64 {
        guard a >= 0, b >= 0, c > 0 else { return mulDiv(a, b, c) }
        let (h, l) = UInt64(a).multipliedFullWidth(by: UInt64(b))
        guard h < UInt64(c) else { return .max }
        let (q, r) = UInt64(c).dividingFullWidth((h, l))
        return Int64(clamping: q) + (r > 0 ? 1 : 0)
    }

    static func isqrt(_ v: UInt64) -> UInt64 {
        guard v > 1 else { return v }
        var x = UInt64(Double(v).squareRoot())
        while x > 0, x.multipliedReportingOverflow(by: x).overflow || x * x > v { x -= 1 }
        while !(x + 1).multipliedReportingOverflow(by: x + 1).overflow, (x + 1) * (x + 1) <= v { x += 1 }
        return x
    }

    static func reserveSize(_ tokens: Int64, decimals: UInt32) -> Int64 {
        decimals > 9 ? tokens / pow10(Int(decimals) - 9) : mulDiv(tokens, base, pow10(Int(decimals)))
    }

    static func sizeDiscount(size: Int64, imf: Int64, weight: Int64) -> Int64 {
        guard imf > 0 else { return weight }
        let root = Int64(isqrt(size.magnitude.multipliedReportingOverflow(by: 10).partialValue &+ 1))
        return min(weight, 1_100_000 * margin / (1_000_000 + root * imf / 100_000))
    }

    static func sizePremium(size: Int64, imf: Int64, weight: Int64) -> Int64 {
        guard imf > 0 else { return weight }
        let root = Int64(isqrt(size.magnitude.multipliedReportingOverflow(by: 10).partialValue &+ 1))
        return max(weight, weight - weight / 5 + root * imf / imfDenominator)
    }

    public static func marginRatio(_ m: VelocityPerpMarket, base: Int64, maintenance: Bool, custom: UInt32 = 0) -> Int64 {
        let ratio = Int64(maintenance ? m.marginMaintenance : m.marginInitial)
        let sized = max(ratio, sizePremium(size: base, imf: Int64(m.imfFactor), weight: ratio))
        return maintenance ? sized : max(sized, Int64(custom))
    }

    public static func maxLeverage(_ m: VelocityPerpMarket) -> Double { m.marginInitial > 0 ? Double(margin) / Double(m.marginInitial) : 1 }

    public static func value(base: Int64, price p: Int64) -> Int64 { mulDiv(abs(base), p, Self.base) }

    public static func unsettledFunding(_ p: VelocityPerpPosition, _ m: VelocityPerpMarket) -> Int64 {
        guard p.base != 0 else { return 0 }
        let cum = p.base > 0 ? m.cumulativeFundingLong : m.cumulativeFundingShort
        return -(mulDiv(cum &- p.lastCumulativeFunding, p.base, base) / fundingBuffer)
    }

    public static func pnl(_ p: VelocityPerpPosition, _ m: VelocityPerpMarket, price o: Int64, funding: Bool = true) -> Int64 {
        guard p.base != 0 else { return p.quote }
        let v = value(base: p.base, price: o)
        return (p.base < 0 ? -v : v) + p.quote + (funding ? unsettledFunding(p, m) : 0)
    }

    public static func entryPrice(_ p: VelocityPerpPosition) -> Int64 {
        p.base == 0 ? 0 : abs(mulDiv(p.quoteEntry, price * 1_000, p.base))
    }

    public static func takerFee(notional: Int64, state: VelocityState, market: VelocityPerpMarket, builderTenthBps: UInt16 = 0) -> (exchange: Int64, builder: Int64) {
        guard notional > 0, state.takerFee.denominator > 0 else { return (0, 0) }
        let den = Int64(state.takerFee.denominator) * 100_000 * 100
        let num = (Int64(state.takerFee.numerator) * 100_000 + Int64(market.takerFeeAddonTenthBps) * Int64(state.takerFee.denominator)) * (100 + Int64(market.feeAdjustment))
        return (max(0, mulDivUp(notional, num, den)), mulDiv(notional, Int64(builderTenthBps), 100_000))
    }

    public static func spotValue(_ s: VelocitySpotPosition, _ m: VelocitySpotMarket, price p: Int64, weight: Int64 = margin) -> Int64 {
        mulDiv(mulDiv(Int64(clamping: m.tokens(scaled: s.scaled)), p, pow10(Int(m.decimals))), weight, margin)
    }
}

public struct VelocityBook: Sendable, Equatable {
    public let state: VelocityState
    public let perp: [UInt16: VelocityPerpMarket]
    public let spot: [UInt16: VelocitySpotMarket]
    public let oracles: [PublicKey: VelocityOracle]

    public let rent: SolanaRent

    public init(state: VelocityState, perp: [VelocityPerpMarket], spot: [VelocitySpotMarket], oracles: [PublicKey: VelocityOracle], rent: SolanaRent) {
        self.state = state
        self.rent = rent
        self.perp = Dictionary(perp.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        self.spot = Dictionary(spot.map { ($0.index, $0) }, uniquingKeysWith: { a, _ in a })
        self.oracles = oracles
    }

    public func market(_ symbol: String) -> VelocityPerpMarket? { perp.values.first { $0.symbol == symbol } }
    public func oracle(_ m: VelocityPerpMarket) -> Int64? { oracles[m.oracle].map(\.price).flatMap { $0 > 0 ? $0 : nil } }
    public func spotOracle(_ m: VelocitySpotMarket) -> Int64? {
        m.oracleSource == 2 ? VMath.price : oracles[m.oracle].map(\.price).flatMap { $0 > 0 ? $0 : nil }
    }

    public func mark(_ m: VelocityPerpMarket) -> Int64? {
        guard let o = oracles[m.oracle], o.price > 0 else { return nil }
        guard m.mmOraclePrice > 0, m.mmOracleSlot >= o.slot, abs(m.mmOraclePrice - o.price) * 100 <= o.price else { return o.price }
        return m.mmOraclePrice
    }

    var quotePrice: Int64 { spot[0].flatMap(spotOracle) ?? VMath.price }
}

public struct VelocityRisk: Sendable, Equatable {
    public let totalCollateral: Int64
    public let marginRequirement: Int64
    public var free: Int64 { max(0, totalCollateral - marginRequirement) }
}

public extension VelocityBook {
    func collateral(_ u: VelocityUser, maintenance: Bool, orders: Bool = true) -> VelocityRisk? {
        var total: Int64 = 0, required: Int64 = 0
        let qp = quotePrice, twap = spot[0].map(\.twap5min).flatMap { $0 > 0 ? $0 : nil } ?? qp
        let low = maintenance ? qp : min(qp, twap), high = maintenance ? qp : max(qp, twap)
        for s in u.spot {
            guard let m = spot[s.market], let p = spotOracle(m) else { return nil }
            let tw = maintenance || m.twap5min <= 0 ? p : m.twap5min
            if s.borrow {
                let tokens = Int64(clamping: m.borrowed(scaled: s.scaled))
                let value = VMath.mulDiv(tokens, max(p, tw), VMath.pow10(Int(m.decimals)))
                guard m.index != 0 else { required += value; continue }
                var w = VMath.sizePremium(size: VMath.reserveSize(tokens, decimals: m.decimals), imf: Int64(m.imfFactor), weight: Int64(maintenance ? m.maintenanceLiabilityWeight : m.initialLiabilityWeight))
                if !maintenance { w = max(w, VMath.margin + Int64(u.maxMarginRatio)) }
                required += VMath.mulDiv(value, w, VMath.margin)
            } else {
                let tokens = Int64(clamping: m.tokens(scaled: s.scaled))
                let value = VMath.mulDiv(tokens, min(p, tw), VMath.pow10(Int(m.decimals)))
                guard m.index != 0 else { total += value; continue }
                var w = VMath.sizeDiscount(size: VMath.reserveSize(tokens, decimals: m.decimals), imf: Int64(m.imfFactor), weight: maintenance ? Int64(m.maintenanceAssetWeight) : scaledInitialWeight(m, price: p))
                if !maintenance { w = min(w, max(0, VMath.margin - Int64(u.maxMarginRatio))) }
                total += VMath.mulDiv(value, w, VMath.margin)
            }
            if orders { required += Int64(s.openOrders) * 10_000 }
        }
        for p in u.perp {
            guard let m = perp[p.market], let o = oracle(m), let mk = mark(m) else { return nil }
            let raw = VMath.pnl(p, m, price: mk)
            var pnl = VMath.mulDiv(raw, raw > 0 ? low : high, VMath.price)
            if pnl > 0 { pnl = VMath.mulDiv(pnl, Int64(maintenance ? m.upnlMaintenanceWeight : m.upnlInitialWeight), VMath.margin) }
            total += pnl
            var base = p.base
            if orders {
                let bids = p.base + p.openBids, asks = p.base + p.openAsks
                base = abs(asks) >= abs(bids) ? asks : bids
                required += Int64(p.openOrders) * 10_000
            }
            let ratio = VMath.marginRatio(m, base: base, maintenance: maintenance, custom: max(UInt32(p.maxMarginRatio), u.maxMarginRatio))
            required += VMath.mulDiv(VMath.mulDiv(VMath.value(base: base, price: o), high, VMath.price), ratio, VMath.margin)
        }
        return VelocityRisk(totalCollateral: total, marginRequirement: required)
    }

    func scaledInitialWeight(_ m: VelocitySpotMarket, price: Int64) -> Int64 {
        let w = Int64(m.initialAssetWeight)
        guard m.scaleInitialAssetWeightStart > 0 else { return w }
        let deposits = VMath.mulDiv(Int64(clamping: m.tokens(scaled: m.depositBalance)), price, VMath.pow10(Int(m.decimals)))
        let start = Int64(clamping: m.scaleInitialAssetWeightStart)
        return deposits < start ? w : VMath.mulDiv(w, start, deposits)
    }

    func liquidationPrice(_ u: VelocityUser, market index: UInt16, change: Int64 = 0, entry: Int64 = 0) -> Int64? {
        guard let m = perp[index], let o = oracle(m), let risk = collateral(u, maintenance: true, orders: false) else { return nil }
        let current = u.position(index)?.base ?? 0
        let custom = max(UInt32(u.position(index)?.maxMarginRatio ?? 0), u.maxMarginRatio)
        let step = Int64(m.stepSize)
        let delta = step > 0 ? change / step * step : change
        var free = risk.free
        if delta != 0 {
            if entry != 0 {
                let cost = VMath.value(base: delta, price: o), paid = VMath.value(base: delta, price: entry)
                free += (delta > 0 ? cost - paid : paid - cost) - VMath.takerFee(notional: paid, state: state, market: m).exchange
            }
            let req = { (b: Int64) in VMath.mulDiv(VMath.value(base: b, price: o), VMath.marginRatio(m, base: b, maintenance: true, custom: custom), VMath.margin) }
            free -= req(current + delta) - req(current)
        }
        let proposed = current + delta
        guard proposed != 0 else { return nil }
        let ratioQuote = VMath.marginRatio(m, base: proposed, maintenance: true, custom: custom) * VMath.quote / VMath.margin
        var slope = proposed > 0 ? VMath.mulDiv(VMath.quote - ratioQuote, proposed, VMath.base) : VMath.mulDiv(-VMath.quote - ratioQuote, abs(proposed), VMath.base)
        if let sm = spot.values.first(where: { $0.oracle == m.oracle }), let s = u.spot.first(where: { $0.market == sm.index }) {
            let tokens = Int64(clamping: s.borrow ? sm.borrowed(scaled: s.scaled) : sm.tokens(scaled: s.scaled)), size = VMath.reserveSize(tokens, decimals: sm.decimals)
            let w = s.borrow ? VMath.sizePremium(size: size, imf: Int64(sm.imfFactor), weight: Int64(sm.maintenanceLiabilityWeight))
                : VMath.sizeDiscount(size: size, imf: Int64(sm.imfFactor), weight: Int64(sm.maintenanceAssetWeight))
            slope += (s.borrow ? -1 : 1) * VMath.mulDiv(VMath.quote * w / VMath.margin, tokens, VMath.pow10(Int(sm.decimals)))
        }
        guard slope != 0 else { return nil }
        let liq = o - VMath.mulDiv(free, VMath.quote, slope)
        return liq > 0 ? liq : nil
    }
}
