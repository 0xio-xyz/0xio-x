import Foundation

public enum KaminoProgram {
    // Pinned on purpose: a tampered config must never point lending at another program.
    public static let id = PublicKey.known("KLend2g3cP87fffoy8q1mQqGKjrxjC8boSyAYavgmjD")
    public static let farms = PublicKey.known("FarmsPZpWu9i7Kky8tPN37rs2TpmMrAZrC7S7vJa91Hr")
    public static let instructions = PublicKey.known("Sysvar1nstructions1111111111111111111111111")
    public static let rent = PublicKey.rentSysvar
    public static let wrappedSOL = PublicKey.known("So11111111111111111111111111111111111111112")
    static let null = PublicKey.known("nu11111111111111111111111111111111111111111")
    static let zero = PublicKey([UInt8](repeating: 0, count: 32))!

    public static let marketSize = 4664
    public static let reserveSize = 8624
    public static let obligationSize = 3344
    public static let userMetadataSize = 1032
    public static let referrerTokenStateSize = 360
    public static let farmUserStateSize = 920
    public static let slotsPerYear = 63_072_000.0
    public static let secondsPerYear = 31_536_000.0

    static let marketDisc: [UInt8] = [246, 114, 50, 98, 72, 157, 28, 120]
    static let reserveDisc: [UInt8] = [43, 242, 204, 202, 26, 247, 59, 127]
    static let obligationDisc: [UInt8] = [168, 206, 141, 106, 88, 76, 172, 167]
    static let userMetadataDisc: [UInt8] = [157, 214, 220, 235, 98, 135, 171, 28]

    public static func marketAuthority(_ market: PublicKey) -> PublicKey? { PublicKey.findProgramAddress([Array("lma".utf8), market.bytes], program: id)?.0 }
    public static func userMetadata(_ owner: PublicKey) -> PublicKey? { PublicKey.findProgramAddress([Array("user_meta".utf8), owner.bytes], program: id)?.0 }

    public static func obligation(owner: PublicKey, market: PublicKey) -> PublicKey? {
        PublicKey.findProgramAddress([[0], [0], owner.bytes, market.bytes, zero.bytes, zero.bytes], program: id)?.0
    }

    public static func referrerTokenState(referrer: PublicKey, reserve: PublicKey) -> PublicKey? {
        PublicKey.findProgramAddress([Array("referrer_acc".utf8), referrer.bytes, reserve.bytes], program: id)?.0
    }

    public static func farmUserState(farm: PublicKey, obligation: PublicKey) -> PublicKey? {
        PublicKey.findProgramAddress([Array("user".utf8), farm.bytes, obligation.bytes], program: farms)?.0
    }

    static func set(_ k: PublicKey) -> PublicKey? { k == zero || k == null ? nil : k }
}

enum KaminoBytes {
    static func key(_ d: [UInt8], _ o: Int) -> PublicKey { PublicKey(Array(d[o..<o + 32]))! }
    static func sf(_ d: [UInt8], _ o: Int) -> Double { (Double(Bytes.readU64(d, o + 8)) * 18_446_744_073_709_551_616 + Double(Bytes.readU64(d, o))) / 1_152_921_504_606_846_976 }
    static func bsf(_ d: [UInt8], _ o: Int) -> Double { (0..<4).reduce(0) { $0 + Double(Bytes.readU64(d, o + 8 * $1)) * pow(2, Double(64 * $1)) } / 1_152_921_504_606_846_976 }
    static func u32(_ d: [UInt8], _ o: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << (8 * UInt32($1)) } }
}

public struct KaminoMarketState: Sendable, Equatable {
    public let address: PublicKey
    public let owner: PublicKey
    public let referralFeeBps: UInt16
    public let emergencyMode: Bool
    public let borrowDisabled: Bool
    public let minNetValue: Double
    public let name: String

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= KaminoProgram.marketSize, Array(d[0..<8]) == KaminoProgram.marketDisc else { return nil }
        self.address = address
        owner = KaminoBytes.key(d, 24)
        referralFeeBps = Bytes.readU16(d, 120)
        emergencyMode = d[122] != 0
        borrowDisabled = d[124] != 0
        minNetValue = KaminoBytes.sf(d, 3224)
        name = String(decoding: d[3248..<3280].prefix { $0 != 0 }, as: UTF8.self)
    }

    public var lendingAuthority: PublicKey? { KaminoProgram.marketAuthority(address) }
}

public struct KaminoOracles: Sendable, Equatable {
    public let pyth: PublicKey?
    public let switchboard: PublicKey?
    public let switchboardTwap: PublicKey?
    public let scope: PublicKey?
    public let scopeChain: [UInt16]

    public var accounts: [PublicKey] { [pyth, switchboard, switchboardTwap, scope].compactMap { $0 } }
}

public struct KaminoReserve: Sendable, Equatable, Identifiable {
    public let address: PublicKey
    public let market: PublicKey
    public let lastUpdateSlot: UInt64
    public let farmCollateral: PublicKey?
    public let farmDebt: PublicKey?
    public let mint: PublicKey
    public let supplyVault: PublicKey
    public let feeVault: PublicKey
    public let available: UInt64
    public let borrowed: Double
    public let marketPrice: Double
    public let decimals: Int
    public let cumulativeBorrowRate: Double
    public let protocolFees: Double
    public let referrerFees: Double
    public let pendingReferrerFees: Double
    public let tokenProgram: PublicKey
    public let collateralMint: PublicKey
    public let collateralSupply: UInt64
    public let collateralVault: PublicKey
    public let status: UInt8
    public let hostFixedRateBps: UInt16
    public let interestPerSecond: Bool
    public let protocolTakeRate: UInt8
    public let ltv: UInt8
    public let liquidationThreshold: UInt8
    public let originationFee: Double
    public let curve: [(utilization: UInt32, rate: UInt32)]
    public let borrowFactorPct: UInt64
    public let depositLimit: UInt64
    public let borrowLimit: UInt64
    public let name: String
    public let maxPriceAge: UInt64
    public let oracles: KaminoOracles
    public let utilizationLimitPct: UInt8
    public let borrowLimitOutsideGroups: UInt64
    public let borrowedOutsideGroups: UInt64
    public var id: String { address.base58 }

    public static func == (a: KaminoReserve, b: KaminoReserve) -> Bool {
        a.address == b.address && a.lastUpdateSlot == b.lastUpdateSlot && a.available == b.available && a.borrowed == b.borrowed
            && a.collateralSupply == b.collateralSupply && a.marketPrice == b.marketPrice && a.status == b.status && a.ltv == b.ltv
    }

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= KaminoProgram.reserveSize, Array(d[0..<8]) == KaminoProgram.reserveDisc else { return nil }
        let key = { KaminoBytes.key(d, $0) }
        self.address = address
        lastUpdateSlot = Bytes.readU64(d, 16)
        market = key(32)
        farmCollateral = KaminoProgram.set(key(64))
        farmDebt = KaminoProgram.set(key(96))
        mint = key(128)
        supplyVault = key(160)
        feeVault = key(192)
        available = Bytes.readU64(d, 224)
        borrowed = KaminoBytes.sf(d, 232)
        marketPrice = KaminoBytes.sf(d, 248)
        decimals = Int(min(Bytes.readU64(d, 272), 18))
        cumulativeBorrowRate = KaminoBytes.bsf(d, 296)
        protocolFees = KaminoBytes.sf(d, 344)
        referrerFees = KaminoBytes.sf(d, 360)
        pendingReferrerFees = KaminoBytes.sf(d, 376)
        let program = key(408)
        tokenProgram = program == KaminoProgram.zero ? .token : program
        collateralMint = key(2560)
        collateralSupply = Bytes.readU64(d, 2592)
        collateralVault = key(2600)
        status = d[4856]
        hostFixedRateBps = Bytes.readU16(d, 4858)
        interestPerSecond = d[4865] == 1
        protocolTakeRate = d[4870]
        ltv = d[4872]
        liquidationThreshold = d[4873]
        originationFee = Double(Bytes.readU64(d, 4896)) / 1_152_921_504_606_846_976
        curve = (0..<11).map { (KaminoBytes.u32(d, 4920 + 8 * $0), KaminoBytes.u32(d, 4924 + 8 * $0)) }
        borrowFactorPct = Bytes.readU64(d, 5008)
        depositLimit = Bytes.readU64(d, 5016)
        borrowLimit = Bytes.readU64(d, 5024)
        name = String(decoding: d[5032..<5064].prefix { $0 != 0 }, as: UTF8.self)
        maxPriceAge = Bytes.readU64(d, 5096)
        oracles = KaminoOracles(pyth: KaminoProgram.set(key(5224)), switchboard: KaminoProgram.set(key(5160)), switchboardTwap: KaminoProgram.set(key(5192)),
                                scope: KaminoProgram.set(key(5112)), scopeChain: (0..<4).map { Bytes.readU16(d, 5144 + 2 * $0) })
        utilizationLimitPct = d[5501]
        borrowLimitOutsideGroups = Bytes.readU64(d, 5504)
        borrowedOutsideGroups = Bytes.readU64(d, 6704)
    }

    public var active: Bool { status == 0 }
    public var scale: Double { pow(10, Double(decimals)) }
    public var totalSupply: Double { max(0, Double(available) + borrowed - protocolFees - referrerFees - pendingReferrerFees) }
    public var utilization: Double { totalSupply > 0 ? min(1, borrowed / totalSupply) : 0 }
    public var exchangeRate: Double { collateralSupply == 0 || totalSupply == 0 ? 1 : Double(collateralSupply) / totalSupply }
    public var borrowFactor: Double { max(1, Double(borrowFactorPct) / 100) }
    public var canBorrow: Bool { active && borrowLimit > 0 && borrowLimitOutsideGroups > 0 }
    public var canBeCollateral: Bool { active && ltv > 0 }

    public func liquidity(collateral c: UInt64) -> Double { Double(c) / exchangeRate }
    public func collateral(liquidity l: UInt64) -> UInt64 { UInt64((Double(l) * exchangeRate).rounded(.down)) }

    public var curveRate: Double {
        let u = utilization * 10_000
        var rate = Double(curve.last?.rate ?? 0)
        for i in 1..<curve.count where u <= Double(curve[i].utilization) {
            let a = curve[i - 1], b = curve[i]
            let span = Double(b.utilization) - Double(a.utilization)
            rate = span > 0 ? Double(a.rate) + (u - Double(a.utilization)) / span * (Double(b.rate) - Double(a.rate)) : Double(b.rate)
            break
        }
        return rate / 10_000
    }

    public var borrowRate: Double { curveRate + Double(hostFixedRateBps) / 10_000 }
    // The host fixed rate goes to the protocol, so depositors earn only on the curve rate.
    public var supplyRate: Double { utilization * curveRate * (1 - Double(protocolTakeRate) / 100) }

    public static func apy(_ apr: Double, perSecond: Bool = false) -> Double {
        let n = perSecond ? KaminoProgram.secondsPerYear : KaminoProgram.slotsPerYear
        return pow(1 + apr / n, n) - 1
    }

    public var borrowAPY: Double { Self.apy(borrowRate, perSecond: interestPerSecond) }
    public var supplyAPY: Double { Self.apy(supplyRate, perSecond: interestPerSecond) }

    public static let pinned = ["SOL", "USDC"]

    // The same asset in several markets sits together, ranked by its best rate.
    public static func listOrder(_ reserves: [KaminoReserve]) -> [KaminoReserve] {
        let rank = { (r: KaminoReserve) in pinned.firstIndex(of: r.name.uppercased()) ?? pinned.count }
        let best = reserves.reduce(into: [String: Double]()) { $0[$1.name] = max($0[$1.name] ?? -.infinity, $1.supplyAPY) }
        return reserves.sorted { a, b in
            if rank(a) != rank(b) { return rank(a) < rank(b) }
            if a.name != b.name, best[a.name] != best[b.name] { return best[a.name]! > best[b.name]! }
            if a.name != b.name { return a.name < b.name }
            if a.supplyAPY != b.supplyAPY { return a.supplyAPY > b.supplyAPY }
            return a.market.base58 < b.market.base58
        }
    }
    public var depositRoom: Double { max(0, Double(depositLimit) - totalSupply) }
    public var borrowRoom: Double {
        let limit = utilizationLimitPct > 0 ? totalSupply * Double(utilizationLimitPct) / 100 - borrowed : .infinity
        let outside = Double(borrowLimitOutsideGroups) - Double(borrowedOutsideGroups)
        return max(0, min(Double(available), Double(borrowLimit) - borrowed, limit, outside))
    }
}

public enum KaminoPrice {
    public static func pyth(_ d: [UInt8]) -> Double? {
        guard d.count >= 93 + 8, d[40] == 1 else { return nil }
        let price = Bytes.readI64(d, 73), expo = Int32(bitPattern: KaminoBytes.u32(d, 89))
        return price > 0 ? Double(price) * pow(10, Double(expo)) : nil
    }

    public static func scope(_ d: [UInt8], chain: [UInt16]) -> Double? {
        let ids = chain.filter { $0 != .max }
        guard !ids.isEmpty, !ids.allSatisfy({ $0 == 0 }) else { return nil }
        var out = 1.0
        for i in ids {
            let o = 40 + 56 * Int(i)
            guard i < 512, d.count >= o + 16 else { return nil }
            let v = Bytes.readU64(d, o), e = Bytes.readU64(d, o + 8)
            guard v > 0, e < 40 else { return nil }
            out *= Double(v) / pow(10, Double(e))
        }
        return out
    }

    public static func of(_ r: KaminoReserve, accounts: [PublicKey: [UInt8]]) -> Double {
        if let s = r.oracles.scope, let d = accounts[s], let p = scope(d, chain: r.oracles.scopeChain) { return p }
        if let k = r.oracles.pyth, let d = accounts[k], let p = pyth(d) { return p }
        return r.marketPrice
    }
}

public struct KaminoDeposit: Sendable, Equatable {
    public let reserve: PublicKey
    public let collateral: UInt64
    public let marketValue: Double
}

public struct KaminoBorrow: Sendable, Equatable {
    public let reserve: PublicKey
    public let cumulativeBorrowRate: Double
    public let borrowed: Double
    public let marketValue: Double
}

public struct KaminoObligation: Sendable, Equatable {
    public let address: PublicKey
    public let market: PublicKey
    public let owner: PublicKey
    public let deposits: [KaminoDeposit]
    public let borrows: [KaminoBorrow]
    public let depositedValue: Double
    public let debtValue: Double
    public let allowedBorrowValue: Double
    public let unhealthyBorrowValue: Double
    public let elevationGroup: UInt8
    public let referrer: PublicKey?

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= KaminoProgram.obligationSize, Array(d[0..<8]) == KaminoProgram.obligationDisc else { return nil }
        self.address = address
        market = KaminoBytes.key(d, 32)
        owner = KaminoBytes.key(d, 64)
        deposits = (0..<8).compactMap { i in
            let o = 96 + 136 * i, r = KaminoBytes.key(d, o)
            guard r != KaminoProgram.zero else { return nil }
            return KaminoDeposit(reserve: r, collateral: Bytes.readU64(d, o + 32), marketValue: KaminoBytes.sf(d, o + 40))
        }
        borrows = (0..<5).compactMap { i in
            let o = 1208 + 200 * i, r = KaminoBytes.key(d, o)
            guard r != KaminoProgram.zero else { return nil }
            return KaminoBorrow(reserve: r, cumulativeBorrowRate: KaminoBytes.bsf(d, o + 32), borrowed: KaminoBytes.sf(d, o + 88), marketValue: KaminoBytes.sf(d, o + 104))
        }
        depositedValue = KaminoBytes.sf(d, 1192)
        debtValue = KaminoBytes.sf(d, 2208)
        allowedBorrowValue = KaminoBytes.sf(d, 2240)
        unhealthyBorrowValue = KaminoBytes.sf(d, 2256)
        elevationGroup = d[2285]
        referrer = KaminoProgram.set(KaminoBytes.key(d, 2288))
    }

    public var depositReserves: [PublicKey] { deposits.map(\.reserve) }
    public var borrowReserves: [PublicKey] { borrows.map(\.reserve) }
    public var owedReserves: [PublicKey] { borrows.filter { $0.borrowed > 0 }.map(\.reserve) }
    public var activeDeposits: [KaminoDeposit] { deposits.filter { $0.collateral > 0 } }
}

public enum KaminoUserMetadata {
    public static func referrer(_ d: [UInt8]?) -> PublicKey? {
        guard let d, d.count >= 72, Array(d[0..<8]) == KaminoProgram.userMetadataDisc else { return nil }
        return KaminoProgram.set(KaminoBytes.key(d, 8))
    }

    public static func exists(_ d: [UInt8]?) -> Bool { d.map { $0.count >= 112 && Array($0[0..<8]) == KaminoProgram.userMetadataDisc } ?? false }
}

public struct KaminoHolding: Sendable, Equatable {
    public let reserve: PublicKey
    public let amount: Double
    public let value: Double
}

public struct KaminoPosition: Sendable, Equatable {
    public let deposits: [KaminoHolding]
    public let borrows: [KaminoHolding]
    public let allowed: Double
    public let unhealthy: Double
    public let debt: Double
    public let lowest: Double?

    public static let empty = KaminoPosition(deposits: [], borrows: [], allowed: 0, unhealthy: 0, debt: 0)

    public init(deposits: [KaminoHolding], borrows: [KaminoHolding], allowed: Double, unhealthy: Double, debt: Double, lowest: Double? = nil) {
        self.deposits = deposits; self.borrows = borrows; self.allowed = allowed; self.unhealthy = unhealthy; self.debt = debt; self.lowest = lowest
    }

    // Totals add up across markets; health is the weakest market's, since each obligation is liquidated on its own.
    public static func combined(_ parts: [KaminoPosition]) -> KaminoPosition {
        if parts.count == 1 { return parts[0] }
        let sum = { (f: (KaminoPosition) -> Double) in parts.reduce(0) { $0 + f($1) } }
        return KaminoPosition(deposits: parts.flatMap(\.deposits), borrows: parts.flatMap(\.borrows), allowed: sum(\.allowed), unhealthy: sum(\.unhealthy), debt: sum(\.debt),
                              lowest: parts.compactMap(\.health).min())
    }

    public init(_ o: KaminoObligation?, reserves: [PublicKey: KaminoReserve], prices: [PublicKey: Double]) {
        var deps: [KaminoHolding] = [], bors: [KaminoHolding] = []
        var allowed = 0.0, unhealthy = 0.0, debt = 0.0
        for d in o?.activeDeposits ?? [] {
            guard let r = reserves[d.reserve] else { continue }
            let amount = r.liquidity(collateral: d.collateral) / r.scale, value = amount * (prices[d.reserve] ?? r.marketPrice)
            deps.append(KaminoHolding(reserve: d.reserve, amount: amount, value: value))
            allowed += value * Double(r.ltv) / 100
            unhealthy += value * Double(r.liquidationThreshold) / 100
        }
        for b in o?.borrows ?? [] where b.borrowed > 0 {
            guard let r = reserves[b.reserve] else { continue }
            let growth = b.cumulativeBorrowRate > 0 ? max(1, r.cumulativeBorrowRate / b.cumulativeBorrowRate) : 1
            let amount = b.borrowed * growth / r.scale, value = amount * (prices[b.reserve] ?? r.marketPrice)
            bors.append(KaminoHolding(reserve: b.reserve, amount: amount, value: value))
            debt += value * r.borrowFactor
        }
        self.init(deposits: deps, borrows: bors, allowed: allowed, unhealthy: unhealthy, debt: debt)
    }

    public var isEmpty: Bool { deposits.isEmpty && borrows.isEmpty }
    public var deposited: Double { deposits.reduce(0) { $0 + $1.value } }
    public var borrowed: Double { borrows.reduce(0) { $0 + $1.value } }
    public var health: Double? { lowest ?? (debt > 1e-12 ? unhealthy / debt : nil) }
    public var used: Double { allowed > 0 ? min(1, debt / allowed) : debt > 0 ? 1 : 0 }
    public func deposit(_ r: PublicKey) -> Double { deposits.first { $0.reserve == r }?.amount ?? 0 }
    public func borrow(_ r: PublicKey) -> Double { borrows.first { $0.reserve == r }?.amount ?? 0 }

    public func netAPY(_ reserves: [PublicKey: KaminoReserve]) -> Double {
        guard deposited > 0 else { return 0 }
        let e = deposits.reduce(0) { $0 + $1.value * (reserves[$1.reserve]?.supplyAPY ?? 0) }
        let b = borrows.reduce(0) { $0 + $1.value * (reserves[$1.reserve]?.borrowAPY ?? 0) }
        return (e - b) / deposited
    }

    public static func sameAssetBlocked(_ side: LendSide, reserve: PublicKey, position p: KaminoPosition) -> Bool {
        switch side {
        case .borrow: p.deposit(reserve) > 0
        case .deposit: p.borrow(reserve) > 0
        case .withdraw, .repay: false
        }
    }

    public func capacity(_ side: LendSide, _ r: KaminoReserve, price: Double, wallet: Double) -> Double {
        switch side {
        case .deposit: return Self.sameAssetBlocked(.deposit, reserve: r.address, position: self) || !r.active ? 0 : max(0, min(wallet, r.depositRoom / r.scale))
        case .repay: return min(wallet, borrow(r.address))
        case .borrow:
            guard r.canBorrow, !Self.sameAssetBlocked(.borrow, reserve: r.address, position: self), price > 0 else { return 0 }
            return max(0, min((allowed - debt) / (price * r.borrowFactor), r.borrowRoom / r.scale))
        case .withdraw:
            let dep = deposit(r.address), cash = Double(r.available) / r.scale
            guard debt > 1e-12, r.ltv > 0 else { return min(dep, cash) }
            return max(0, min(dep, cash, (allowed - debt) / (price * Double(r.ltv) / 100)))
        }
    }

    public func after(_ side: LendSide, _ r: KaminoReserve, amount: Double, price: Double) -> KaminoPosition {
        let v = amount * price
        var deps = deposits, bors = borrows
        func bump(_ list: inout [KaminoHolding], _ sign: Double) {
            if let i = list.firstIndex(where: { $0.reserve == r.address }) {
                let h = list[i]
                list[i] = KaminoHolding(reserve: h.reserve, amount: max(0, h.amount + sign * amount), value: max(0, h.value + sign * v))
            } else if sign > 0 {
                list.append(KaminoHolding(reserve: r.address, amount: amount, value: v))
            }
        }
        var a = allowed, u = unhealthy, d = debt
        switch side {
        case .deposit: bump(&deps, 1); a += v * Double(r.ltv) / 100; u += v * Double(r.liquidationThreshold) / 100
        case .withdraw: bump(&deps, -1); a = max(0, a - v * Double(r.ltv) / 100); u = max(0, u - v * Double(r.liquidationThreshold) / 100)
        case .borrow: bump(&bors, 1); d += v * r.borrowFactor
        case .repay: bump(&bors, -1); d = max(0, d - v * r.borrowFactor)
        }
        return KaminoPosition(deposits: deps.filter { $0.amount > 0 }, borrows: bors.filter { $0.amount > 1e-12 }, allowed: a, unhealthy: u, debt: d)
    }
}
