import Foundation

public enum JMath {
    public static let usd: UInt64 = 1_000_000
    public static let bps: UInt64 = 10_000
    static let dbps: UInt64 = 100_000
    static let rate: UInt64 = 1_000_000_000
    static let hoursPerYear: UInt64 = 24 * 365
    // Jupiter's own quotes withdraw one basis point less than the proportional share on a partial decrease.
    public static let decreaseHaircutBps: UInt64 = 1

    static func pow10(_ n: Int) -> Int64 { VMath.pow10(n) }

    public static func mulDiv(_ a: UInt64, _ b: UInt64, _ c: UInt64) -> UInt64 {
        guard c > 0 else { return 0 }
        let (h, l) = a.multipliedFullWidth(by: b)
        guard h < c else { return .max }
        return c.dividingFullWidth((h, l)).quotient
    }

    public static func mulDivUp(_ a: UInt64, _ b: UInt64, _ c: UInt64) -> UInt64 {
        guard c > 0 else { return 0 }
        let (h, l) = a.multipliedFullWidth(by: b)
        guard h < c else { return .max }
        let (q, r) = c.dividingFullWidth((h, l))
        return r > 0 ? q + 1 : q
    }

    static func ceilDiv(_ a: UInt64, _ b: UInt64) -> UInt64 { b == 0 ? 0 : a / b + (a % b > 0 ? 1 : 0) }

    public static func tokenUsd(_ amount: UInt64, decimals: UInt8, price: UInt64) -> UInt64 { mulDiv(amount, price, UInt64(pow10(Int(decimals)))) }
    public static func tokens(usd: UInt64, decimals: UInt8, price: UInt64) -> UInt64 { mulDiv(usd, UInt64(pow10(Int(decimals))), price) }

    public static func linearImpactBps(_ size: UInt64, _ c: JupiterCustody) -> UInt64 {
        c.tradeImpactFeeScalar == 0 ? 0 : mulDivUp(size, bps, c.tradeImpactFeeScalar)
    }

    static func deltaImbalance(_ c: JupiterCustody, now: Int64, amount: Int64) -> Int64 {
        guard c.impactUpdated > 0, now - c.impactUpdated < 60 else { return amount }
        let cur = Int(now % 60), last = Int(c.impactUpdated % 60)
        var oi = c.openInterest
        oi[cur] = last == cur ? oi[cur] &+ amount : amount
        if cur > last { for i in (last + 1)..<cur { oi[i] = 0 } }
        else if cur < last {
            for i in (last + 1)..<60 { oi[i] = 0 }
            for i in 0..<cur { oi[i] = 0 }
        }
        return oi.reduce(0, &+)
    }

    public static func positionFee(size: UInt64, custody c: JupiterCustody, increase: Bool, now: Int64) -> (total: UInt64, base: UInt64, impact: UInt64) {
        guard size > 0 else { return (0, 0, 0) }
        let baseBps = increase ? c.increaseBps : c.decreaseBps
        var feeBps = baseBps + linearImpactBps(size, c)
        if c.impactFeeFactor > 0, c.impactThreshold > 0 {
            let delta = deltaImbalance(c, now: now, amount: increase ? Int64(clamping: size) : -Int64(clamping: size)).magnitude
            if delta > c.impactThreshold {
                let scaled = pow(Double(delta) / Double(c.impactThreshold), Double(c.impactExponent)).rounded(.up)
                feeBps = min(feeBps + ceilDiv(UInt64(min(scaled, 1e18)), c.impactFeeFactor), c.impactMaxFeeBps)
            }
        }
        let total = mulDivUp(size, feeBps, bps), impact = min(total, mulDivUp(size, feeBps - min(feeBps, baseBps), bps))
        return (total, total - impact, impact)
    }

    public static func closeFeeShown(size: UInt64, custody c: JupiterCustody) -> UInt64 { mulDivUp(size, c.decreaseBps, bps) }


    public static func hourlyBorrowRate(_ c: JupiterCustody) -> UInt64 {
        let owned = c.owned &+ c.debt, locked = c.locked &+ c.debt
        if c.hourlyFundingDbps > 0 {
            return owned > 0 && locked > 0 ? mulDivUp(locked, c.hourlyFundingDbps * rate / dbps, owned) : 0
        }
        let j = c.jumpRate
        let u = owned > 0 && locked > 0 ? mulDiv(locked, rate, owned) : 0
        let yearlyBps: UInt64
        if u <= j.targetUtilization {
            yearlyBps = mulDivUp(j.target &- j.min, u, j.targetUtilization) + j.min
        } else {
            guard rate > j.targetUtilization else { return 0 }
            yearlyBps = mulDivUp(j.max > j.target ? j.max - j.target : 0, u - j.targetUtilization, rate - j.targetUtilization) + j.target
        }
        return yearlyBps * rate / bps / hoursPerYear
    }

    public static func cumulativeInterest(_ c: JupiterCustody, now: Int64) -> UInt64 {
        guard now > c.lastUpdate, c.owned > 0 else { return c.cumulativeInterest }
        return c.cumulativeInterest &+ mulDivUp(hourlyBorrowRate(c), UInt64(now - c.lastUpdate), 3_600)
    }

    public static func borrowFee(_ p: JupiterPosition, collateral cc: JupiterCustody, now: Int64) -> UInt64 {
        let cum = cumulativeInterest(cc, now: now)
        guard p.sizeUsd > 0, cum > p.interestSnapshot else { return 0 }
        return mulDivUp(cum - p.interestSnapshot, p.sizeUsd, rate)
    }

    public static func pnl(side: Side, entry: UInt64, size: UInt64, price: UInt64) -> Int64 {
        guard entry > 0, size > 0 else { return 0 }
        let move = price > entry ? price - entry : entry - price
        let v = Int64(clamping: mulDiv(size, move, entry))
        return (price > entry) == (side == .long) ? v : -v
    }

    public static func pnl(_ p: JupiterPosition, price: UInt64, maxProfit: UInt64? = nil) -> Int64 {
        let v = pnl(side: p.side, entry: p.price, size: p.sizeUsd, price: price)
        guard let cap = maxProfit, v > 0 else { return v }
        return min(v, Int64(clamping: cap))
    }

    public static func liquidationPrice(side: Side, entry: UInt64, size: UInt64, collateral: UInt64, custody c: JupiterCustody, borrowFee: UInt64) -> UInt64? {
        guard size > 0, entry > 0, c.maxLeverage > 0 else { return nil }
        let close = mulDiv(size, c.decreaseBps + linearImpactBps(size, c), bps)
        let maxLoss = mulDiv(size, bps, c.maxLeverage) &+ close &+ borrowFee
        let under = maxLoss > collateral
        let diff = mulDiv(under ? maxLoss - collateral : collateral - maxLoss, entry, size)
        let up = (side == .long) == under
        if up { return entry &+ diff }
        return diff < entry ? entry - diff : nil
    }

    public static func liquidationPrice(_ p: JupiterPosition, custody c: JupiterCustody, borrowFee: UInt64) -> UInt64? {
        liquidationPrice(side: p.side, entry: p.price, size: p.sizeUsd, collateral: p.collateralUsd, custody: c, borrowFee: borrowFee)
    }

    public static func decreaseCollateral(_ p: JupiterPosition, sizeDelta: UInt64) -> UInt64 {
        sizeDelta >= p.sizeUsd ? p.collateralUsd : mulDiv(p.collateralUsd, sizeDelta * (bps - decreaseHaircutBps), p.sizeUsd * bps)
    }

    public static func leverage(size: UInt64, collateral: UInt64) -> Double { collateral > 0 ? Double(size) / Double(collateral) : 0 }
    public static func maxLeverage(_ c: JupiterCustody) -> Double { Double(c.maxLeverage) / Double(bps) }

    public static func averagePrice(_ p: JupiterPosition, price: UInt64, sizeDelta: UInt64) -> UInt64 {
        guard p.sizeUsd > 0 else { return price }
        let next = p.sizeUsd &+ sizeDelta
        let gain = pnl(p, price: price)
        let divisor = Int64(clamping: next) + (p.side == .long ? gain : -gain)
        guard divisor > 0 else { return price }
        return mulDiv(price, next, UInt64(divisor))
    }

    public static func openSize(collateralUsd: UInt64, leverage: Double, custody c: JupiterCustody, now: Int64) -> UInt64 {
        guard collateralUsd > 0, leverage > 0 else { return 0 }
        let rateGuess = Double(c.increaseBps + 1) / Double(bps)
        var size = UInt64((Double(collateralUsd) * leverage / (1 + leverage * rateGuess)).rounded(.down))
        for _ in 0..<4 {
            let fee = positionFee(size: size, custody: c, increase: true, now: now).total
            guard fee < collateralUsd else { return 0 }
            size = UInt64((Double(collateralUsd - fee) * leverage).rounded(.down))
        }
        while size > 0, Double(size) > Double(collateralUsd - min(collateralUsd, positionFee(size: size, custody: c, increase: true, now: now).total)) * leverage { size -= 1 }
        return size
    }

    static func theoreticallyOwned(_ c: JupiterCustody) -> UInt64 { c.owned &+ c.debt }
    static func totalLocked(_ c: JupiterCustody) -> UInt64 { c.locked &+ c.debt }

    static func feeBps(_ c: JupiterCustody, price: UInt64, sizeUsd: UInt64, base: UInt64, tax: UInt64, multiplier: UInt64, increment: Bool, aum: UInt64) -> UInt64 {
        let held = c.isStable ? theoreticallyOwned(c) : theoreticallyOwned(c) &- min(theoreticallyOwned(c), totalLocked(c))
        let initial = tokenUsd(held, decimals: c.decimals, price: price) &+ (c.isStable ? 0 : c.guaranteedUsd)
        let target = mulDiv(aum, c.targetRatioBps, bps)
        guard target > 0 else { return 0 }
        let diff0 = initial > target ? initial - target : target - initial
        let trade = multiplier &* sizeUsd / 100
        let next = increment ? initial &+ trade : initial &- min(initial, trade)
        let diff1 = next > target ? next - target : target - next
        if diff1 < diff0 { return base &- min(base, mulDiv(tax, diff0, target)) }
        return base + mulDiv(tax, min((diff0 &+ diff1) / 2, target), target)
    }

    public static func swapFeeBps(pool: JupiterPool, from a: JupiterCustody, to b: JupiterCustody, fromPrice: UInt64, toPrice: UInt64, usd: UInt64) -> UInt64 {
        let stable = a.isStable && b.isStable
        let base = stable ? pool.stableSwapBps : pool.swapBps, tax = stable ? pool.stableSwapTaxBps : pool.taxBps, mult = stable ? pool.stableSwapMultiplier : pool.swapMultiplier
        return max(feeBps(a, price: fromPrice, sizeUsd: usd, base: base, tax: tax, multiplier: mult, increment: true, aum: pool.aumUsd),
                   feeBps(b, price: toPrice, sizeUsd: usd, base: base, tax: tax, multiplier: mult, increment: false, aum: pool.aumUsd))
    }
}
