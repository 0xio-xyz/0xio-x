import Foundation

public enum JupiterProgram {
    // Pinned on purpose: a tampered config must never point trades at another program.
    public static let id = PublicKey.known("PERPHjGBqRHArX4DySjwM6UJHiR3sWAatqfdBS2qQJu")
    public static let doves = PublicKey.known("DoVEsk76QybCEHQGzkvYPWLQu9gzNoZZZt3TPiL597e")
    public static let usdc = PublicKey.known("EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v")
    public static let computeUnits: UInt32 = 200_000
    public static let minCollateralUsd: UInt64 = 10_000_000

    static let poolDisc: [UInt8] = [241, 154, 109, 4, 17, 177, 109, 188]
    static let custodyDisc: [UInt8] = [1, 184, 48, 81, 93, 131, 63, 145]
    static let positionDisc: [UInt8] = [170, 188, 143, 228, 122, 64, 247, 208]
    static let requestDisc: [UInt8] = [12, 38, 250, 199, 46, 154, 32, 216]
    static let agFeedDisc: [UInt8] = [112, 249, 139, 217, 215, 208, 249, 54]

    static let increaseMarketIx: [UInt8] = [184, 85, 199, 24, 105, 171, 156, 56]
    static let decreaseMarketIx: [UInt8] = [74, 198, 195, 86, 193, 99, 1, 79]
    static let decreaseRequestIx: [UInt8] = [105, 64, 201, 82, 250, 14, 109, 77]
    static let closeRequestIx: [UInt8] = [122, 130, 33, 18, 211, 44, 161, 58]
    static let updateRequestIx: [UInt8] = [144, 200, 249, 255, 108, 217, 249, 116]

    static func pda(_ seeds: [[UInt8]]) -> PublicKey? { PublicKey.findProgramAddress(seeds, program: id)?.0 }

    public static let perpetuals = pda([Array("perpetuals".utf8)])!
    public static let pool = pda([Array("pool".utf8), Array("Pool".utf8)])!
    public static let eventAuthority = pda([Array("__event_authority".utf8)])!
    public static func custody(_ mint: PublicKey) -> PublicKey? { pda([Array("custody".utf8), pool.bytes, mint.bytes]) }

    public static func position(owner: PublicKey, custody: PublicKey, collateral: PublicKey, side: Side) -> PublicKey? {
        pda([Array("position".utf8), owner.bytes, pool.bytes, custody.bytes, collateral.bytes, [JupiterSide(side).rawValue]])
    }

    public static func request(position: PublicKey, counter: UInt64, change: JupiterChange) -> PublicKey? {
        pda([Array("position_request".utf8), position.bytes, Bytes.u64(counter), [change.rawValue]])
    }

    static var tail: [AccountMeta] {
        [AccountMeta(id), AccountMeta(.token), AccountMeta(.associatedToken), AccountMeta(.system), AccountMeta(eventAuthority), AccountMeta(id)]
    }

    public static func increaseMarketRequest(owner: PublicKey, position: PublicKey, custody: PublicKey, collateral: PublicKey, inputMint: PublicKey, side: Side,
                                             sizeUsd: UInt64, collateralTokens: UInt64, priceSlippage: UInt64, minimumOut: UInt64?, counter: UInt64) -> (Instruction, PublicKey)? {
        guard let req = request(position: position, counter: counter, change: .increase), let reqAta = PublicKey.associatedTokenAddress(owner: req, mint: inputMint),
              let funding = PublicKey.associatedTokenAddress(owner: owner, mint: inputMint) else { return nil }
        let data = increaseMarketIx + Bytes.u64(sizeUsd) + Bytes.u64(collateralTokens) + [JupiterSide(side).rawValue] + Bytes.u64(priceSlippage)
            + Bytes.option(minimumOut) + Bytes.u64(counter)
        return (Instruction(program: id, accounts: [
            AccountMeta(owner, signer: true, writable: true), AccountMeta(funding, writable: true), AccountMeta(perpetuals), AccountMeta(pool),
            AccountMeta(position, writable: true), AccountMeta(req, writable: true), AccountMeta(reqAta, writable: true), AccountMeta(custody), AccountMeta(collateral),
            AccountMeta(inputMint),
        ] + tail, data: data), req)
    }

    public static func decreaseMarketRequest(owner: PublicKey, position p: JupiterPosition, desiredMint: PublicKey, collateralUsd: UInt64, sizeUsd: UInt64,
                                             priceSlippage: UInt64, entire: Bool, counter: UInt64) -> (Instruction, PublicKey)? {
        guard let req = request(position: p.address, counter: counter, change: .decrease), let reqAta = PublicKey.associatedTokenAddress(owner: req, mint: desiredMint),
              let receiving = PublicKey.associatedTokenAddress(owner: owner, mint: desiredMint) else { return nil }
        let data = decreaseMarketIx + Bytes.u64(collateralUsd) + Bytes.u64(sizeUsd) + Bytes.u64(priceSlippage) + Bytes.option(nil) + [1, entire ? 1 : 0] + Bytes.u64(counter)
        return (Instruction(program: id, accounts: [
            AccountMeta(owner, signer: true, writable: true), AccountMeta(receiving, writable: true), AccountMeta(perpetuals), AccountMeta(pool),
            AccountMeta(p.address), AccountMeta(req, writable: true), AccountMeta(reqAta, writable: true), AccountMeta(p.custody), AccountMeta(p.collateralCustody),
            AccountMeta(desiredMint),
        ] + tail, data: data), req)
    }

    public static func triggerRequest(owner: PublicKey, position p: JupiterPosition, custody c: JupiterCustody, desiredMint: PublicKey, triggerPrice: UInt64, above: Bool,
                                      counter: UInt64, sizeUsd: UInt64? = nil) -> (Instruction, PublicKey)? {
        guard c.address == p.custody, let req = request(position: p.address, counter: counter, change: .decrease),
              let reqAta = PublicKey.associatedTokenAddress(owner: req, mint: desiredMint), let receiving = PublicKey.associatedTokenAddress(owner: owner, mint: desiredMint) else { return nil }
        let data = decreaseRequestIx + Bytes.u64(0) + Bytes.u64(sizeUsd ?? 0) + [JupiterRequestType.trigger.rawValue] + Bytes.option(nil) + Bytes.option(nil) + Bytes.option(triggerPrice)
            + [1, above ? 1 : 0] + [1, sizeUsd == nil ? 1 : 0] + Bytes.u64(counter)
        return (Instruction(program: id, accounts: [
            AccountMeta(owner, signer: true, writable: true), AccountMeta(receiving, writable: true), AccountMeta(perpetuals), AccountMeta(pool),
            AccountMeta(p.address), AccountMeta(req, writable: true), AccountMeta(reqAta, writable: true), AccountMeta(p.custody), AccountMeta(c.agOracle),
            AccountMeta(c.oracle), AccountMeta(p.collateralCustody), AccountMeta(desiredMint),
        ] + tail, data: data), req)
    }

    public static func updateTriggerRequest(owner: PublicKey, request address: PublicKey, _ r: JupiterPositionRequest, custody c: JupiterCustody, triggerPrice: UInt64) -> Instruction? {
        guard r.owner == owner, r.type == .trigger, c.address == r.custody else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(owner, signer: true), AccountMeta(perpetuals), AccountMeta(pool), AccountMeta(r.position), AccountMeta(address, writable: true),
            AccountMeta(r.custody), AccountMeta(c.agOracle), AccountMeta(c.oracle),
        ], data: updateRequestIx + Bytes.u64(r.sizeUsdDelta) + Bytes.u64(triggerPrice))
    }

    // The live program takes one more optional account than its published IDL, between the ATA program and the event authority.
    public static func closeRequest(owner: PublicKey, request address: PublicKey, _ r: JupiterPositionRequest) -> Instruction? {
        guard r.owner == owner, let reqAta = PublicKey.associatedTokenAddress(owner: address, mint: r.mint),
              let ownerAta = PublicKey.associatedTokenAddress(owner: owner, mint: r.mint) else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(id), AccountMeta(owner, writable: true), AccountMeta(ownerAta, writable: true), AccountMeta(pool, writable: true),
            AccountMeta(address, writable: true), AccountMeta(reqAta, writable: true), AccountMeta(r.position), AccountMeta(r.custody, writable: true),
            AccountMeta(r.mint), AccountMeta(.token), AccountMeta(.system), AccountMeta(.associatedToken), AccountMeta(id), AccountMeta(eventAuthority), AccountMeta(id),
        ], data: closeRequestIx)
    }
}

public enum JupiterMarket: String, Sendable, CaseIterable, Equatable {
    case SOL, ETH, BTC

    // Token identities, not settings: custodies are still read from the pool and checked against these.
    public var mint: PublicKey {
        switch self {
        case .SOL: PublicKey.known("So11111111111111111111111111111111111111112")
        case .ETH: PublicKey.known("7vfCXTUXx5WJV5JADk17DUJ4ksgau7utNKj4b963voxs")
        case .BTC: PublicKey.known("3NZ9JMVBmGAqocybic2c7LQCJScmgsAZ6vQqTDzcqmJh")
        }
    }

    public var custody: PublicKey { JupiterProgram.custody(mint)! }
    public static func of(custody: PublicKey) -> JupiterMarket? { allCases.first { $0.custody == custody } }
}

public enum JupiterSide: UInt8, Sendable { case none, long, short
    public init(_ s: Side) { self = s == .long ? .long : .short }
    public var side: Side? { self == .long ? .long : self == .short ? .short : nil }
}

public enum JupiterChange: UInt8, Sendable { case none, increase, decrease }
public enum JupiterRequestType: UInt8, Sendable { case market, trigger }

public struct JupiterPool: Sendable, Equatable {
    public let custodies: [PublicKey]
    public let aumUsd: UInt64
    public let swapBps: UInt64
    public let taxBps: UInt64
    public let swapMultiplier: UInt64
    public let stableSwapBps: UInt64
    public let stableSwapTaxBps: UInt64
    public let stableSwapMultiplier: UInt64
    public let maxRequestExecutionSec: Int64
    public let maxTriggerPriceDiffBps: UInt64

    public init?(data d: [UInt8]) {
        guard d.count >= 448, Array(d[0..<8]) == JupiterProgram.poolDisc else { return nil }
        let nameLen = Int(Bytes.readU32(d, 8))
        guard nameLen <= 64 else { return nil }
        var o = 12 + nameLen
        let n = Int(Bytes.readU32(d, o))
        o += 4
        guard n <= 16, d.count >= o + n * 32 + 236 else { return nil }
        custodies = (0..<n).map { PublicKey(Array(d[o + $0 * 32..<o + $0 * 32 + 32]))! }
        o += n * 32
        guard let aum = Bytes.readU128AsU64(d, o) else { return nil }
        aumUsd = aum
        o += 16 + 40
        swapMultiplier = Bytes.readU64(d, o)
        stableSwapMultiplier = Bytes.readU64(d, o + 8)
        swapBps = Bytes.readU64(d, o + 24)
        taxBps = Bytes.readU64(d, o + 32)
        stableSwapBps = Bytes.readU64(d, o + 40)
        stableSwapTaxBps = Bytes.readU64(d, o + 48)
        o += 72 + 24
        maxRequestExecutionSec = Bytes.readI64(d, o)
        o += 8 + 1 + 1 + 8 + 33 + 8
        maxTriggerPriceDiffBps = Bytes.readU64(d, o)
    }
}

public struct JupiterCustody: Sendable, Equatable {
    public static let size = 1117
    public let address: PublicKey
    public let mint: PublicKey
    public let tokenAccount: PublicKey
    public let decimals: UInt8
    public let isStable: Bool
    public let oracle: PublicKey
    public let tradeImpactFeeScalar: UInt64
    public let maxLeverage: UInt64
    public let maxGlobalLong: UInt64
    public let maxGlobalShort: UInt64
    public let allowIncrease: Bool
    public let allowDecrease: Bool
    public let targetRatioBps: UInt64
    public let owned: UInt64
    public let locked: UInt64
    public let guaranteedUsd: UInt64
    public let globalShortSize: UInt64
    public let cumulativeInterest: UInt64
    public let lastUpdate: Int64
    public let hourlyFundingDbps: UInt64
    public let increaseBps: UInt64
    public let decreaseBps: UInt64
    public let maxPositionSizeUsd: UInt64
    public let jumpRate: (min: UInt64, max: UInt64, target: UInt64, targetUtilization: UInt64)
    public let agOracle: PublicKey
    public let openInterest: [Int64]
    public let impactUpdated: Int64
    public let impactFeeFactor: UInt64
    public let impactExponent: Float
    public let impactThreshold: UInt64
    public let impactMaxFeeBps: UInt64
    public let debt: UInt64
    public let disableCloseRequest: Bool

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= Self.size, Array(d[0..<8]) == JupiterProgram.custodyDisc, Array(d[8..<40]) == JupiterProgram.pool.bytes,
              let cum = Bytes.readU128AsU64(d, 262) else { return nil }
        let key = { (o: Int) in PublicKey(Array(d[o..<o + 32]))! }
        self.address = address
        mint = key(40)
        guard JupiterProgram.custody(mint) == address else { return nil }
        tokenAccount = key(72)
        decimals = d[104]
        isStable = d[105] != 0
        oracle = key(106)
        tradeImpactFeeScalar = Bytes.readU64(d, 151)
        maxLeverage = Bytes.readU64(d, 175)
        maxGlobalLong = Bytes.readU64(d, 183)
        maxGlobalShort = Bytes.readU64(d, 191)
        allowIncrease = d[202] != 0
        allowDecrease = d[203] != 0
        targetRatioBps = Bytes.readU64(d, 206)
        owned = Bytes.readU64(d, 222)
        locked = Bytes.readU64(d, 230)
        guaranteedUsd = Bytes.readU64(d, 238)
        globalShortSize = Bytes.readU64(d, 246)
        cumulativeInterest = cum
        lastUpdate = Bytes.readI64(d, 278)
        hourlyFundingDbps = Bytes.readU64(d, 286)
        increaseBps = Bytes.readU64(d, 296)
        decreaseBps = Bytes.readU64(d, 304)
        maxPositionSizeUsd = Bytes.readU64(d, 312)
        jumpRate = (Bytes.readU64(d, 352), Bytes.readU64(d, 360), Bytes.readU64(d, 368), Bytes.readU64(d, 376))
        agOracle = key(384)
        openInterest = (0..<60).map { Bytes.readI64(d, 416 + $0 * 8) }
        impactUpdated = Bytes.readI64(d, 896)
        impactFeeFactor = Bytes.readU64(d, 904)
        impactExponent = Float(bitPattern: Bytes.readU32(d, 912))
        impactThreshold = Bytes.readU64(d, 916)
        impactMaxFeeBps = Bytes.readU64(d, 924)
        debt = Bytes.u128Above(d, 1004, minus: 1020, per: JMath.rate)
        disableCloseRequest = d[1084] != 0
    }

    public static func == (a: JupiterCustody, b: JupiterCustody) -> Bool {
        a.address == b.address && a.mint == b.mint && a.owned == b.owned && a.locked == b.locked && a.cumulativeInterest == b.cumulativeInterest
            && a.lastUpdate == b.lastUpdate && a.increaseBps == b.increaseBps && a.decreaseBps == b.decreaseBps && a.agOracle == b.agOracle && a.openInterest == b.openInterest
            && a.impactUpdated == b.impactUpdated && a.allowIncrease == b.allowIncrease && a.allowDecrease == b.allowDecrease && a.maxLeverage == b.maxLeverage
    }
}

public struct JupiterPrice: Sendable, Equatable {
    public let mint: PublicKey
    public let price: UInt64
    public let publishTime: Int64

    public init(mint: PublicKey, price: UInt64, publishTime: Int64) { self.mint = mint; self.price = price; self.publishTime = publishTime }

    public init?(data d: [UInt8]) {
        guard d.count >= 185, Array(d[0..<8]) == JupiterProgram.agFeedDisc else { return nil }
        let raw = Bytes.readU64(d, 168), expo = Int(Int8(bitPattern: d[176]))
        guard expo <= 0, expo >= -18, raw > 0 else { return nil }
        let shift = -expo - 6
        mint = PublicKey(Array(d[8..<40]))!
        price = shift >= 0 ? raw / UInt64(JMath.pow10(shift)) : raw.multipliedReportingOverflow(by: UInt64(JMath.pow10(-shift))).partialValue
        publishTime = Bytes.readI64(d, 177)
    }
}

public struct JupiterPosition: Sendable, Equatable {
    public static let size = 210
    public static let allocated = 216
    public let address: PublicKey
    public let owner: PublicKey
    public let custody: PublicKey
    public let collateralCustody: PublicKey
    public let openTime: Int64
    public let updateTime: Int64
    public let side: Side
    public let price: UInt64
    public let sizeUsd: UInt64
    public let collateralUsd: UInt64
    public let realisedPnl: Int64
    public let interestSnapshot: UInt64
    public let lockedAmount: UInt64
    public var open: Bool { sizeUsd > 0 }

    public init(address: PublicKey, owner: PublicKey, custody: PublicKey, collateralCustody: PublicKey, side: Side, price: UInt64, sizeUsd: UInt64, collateralUsd: UInt64,
                interestSnapshot: UInt64 = 0, lockedAmount: UInt64 = 0, openTime: Int64 = 0, updateTime: Int64 = 0, realisedPnl: Int64 = 0) {
        self.address = address; self.owner = owner; self.custody = custody; self.collateralCustody = collateralCustody; self.side = side; self.price = price
        self.sizeUsd = sizeUsd; self.collateralUsd = collateralUsd; self.interestSnapshot = interestSnapshot; self.lockedAmount = lockedAmount
        self.openTime = openTime; self.updateTime = updateTime; self.realisedPnl = realisedPnl
    }

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= Self.size, Array(d[0..<8]) == JupiterProgram.positionDisc, Array(d[40..<72]) == JupiterProgram.pool.bytes,
              let side = JupiterSide(rawValue: d[152])?.side, let snap = Bytes.readU128AsU64(d, 185) else { return nil }
        let key = { (o: Int) in PublicKey(Array(d[o..<o + 32]))! }
        owner = key(8)
        custody = key(72)
        collateralCustody = key(104)
        guard JupiterProgram.position(owner: owner, custody: custody, collateral: collateralCustody, side: side) == address else { return nil }
        self.address = address
        openTime = Bytes.readI64(d, 136)
        updateTime = Bytes.readI64(d, 144)
        self.side = side
        price = Bytes.readU64(d, 153)
        sizeUsd = Bytes.readU64(d, 161)
        collateralUsd = Bytes.readU64(d, 169)
        realisedPnl = Bytes.readI64(d, 177)
        interestSnapshot = snap
        lockedAmount = Bytes.readU64(d, 201)
    }
}

public struct JupiterPositionRequest: Sendable, Equatable {
    public static let allocated = 312
    public let owner: PublicKey
    public let custody: PublicKey
    public let position: PublicKey
    public let mint: PublicKey
    public let openTime: Int64
    public let updateTime: Int64
    public let sizeUsdDelta: UInt64
    public let collateralDelta: UInt64
    public let change: JupiterChange
    public let type: JupiterRequestType
    public let side: Side?
    public let priceSlippage: UInt64?
    public let minimumOut: UInt64?
    public let triggerPrice: UInt64?
    public let triggerAbove: Bool?
    public let entirePosition: Bool?
    public let executed: Bool
    public let counter: UInt64

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= 203, Array(d[0..<8]) == JupiterProgram.requestDisc, Array(d[40..<72]) == JupiterProgram.pool.bytes,
              let change = JupiterChange(rawValue: d[200]), let type = JupiterRequestType(rawValue: d[201]), let side = JupiterSide(rawValue: d[202]) else { return nil }
        let key = { (o: Int) in PublicKey(Array(d[o..<o + 32]))! }
        owner = key(8)
        custody = key(72)
        position = key(104)
        mint = key(136)
        openTime = Bytes.readI64(d, 168)
        updateTime = Bytes.readI64(d, 176)
        sizeUsdDelta = Bytes.readU64(d, 184)
        collateralDelta = Bytes.readU64(d, 192)
        self.change = change
        self.type = type
        self.side = side.side
        var o = 203
        func u64() -> UInt64?? {
            guard o < d.count else { return .none }
            if d[o] == 0 { o += 1; return .some(nil) }
            guard o + 9 <= d.count else { return .none }
            defer { o += 9 }
            return .some(Bytes.readU64(d, o + 1))
        }
        func flag() -> Bool?? {
            guard o < d.count else { return .none }
            if d[o] == 0 { o += 1; return .some(nil) }
            guard o + 2 <= d.count else { return .none }
            defer { o += 2 }
            return .some(d[o + 1] != 0)
        }
        guard let slip = u64(), let out = u64(), u64() != nil, let trigger = u64(), let above = flag(), let entire = flag(), o + 9 <= d.count else { return nil }
        priceSlippage = slip
        minimumOut = out
        triggerPrice = trigger
        triggerAbove = above
        entirePosition = entire
        executed = d[o] != 0
        counter = Bytes.readU64(d, o + 1)
        guard JupiterProgram.request(position: position, counter: counter, change: change) == address else { return nil }
    }
}

extension Bytes {
    static func u128Above(_ d: [UInt8], _ a: Int, minus b: Int, per unit: UInt64) -> UInt64 {
        let (ah, al) = (readU64(d, a + 8), readU64(d, a)), (bh, bl) = (readU64(d, b + 8), readU64(d, b))
        guard (ah, al) > (bh, bl) else { return 0 }
        let (lo, borrow) = al.subtractingReportingOverflow(bl)
        let hi = ah - bh - (borrow ? 1 : 0)
        guard hi < unit else { return .max }
        let (q, r) = unit.dividingFullWidth((hi, lo))
        return r > 0 ? q + 1 : q
    }

    static func option(_ v: UInt64?) -> [UInt8] { v.map { [1] + u64($0) } ?? [0] }
}
