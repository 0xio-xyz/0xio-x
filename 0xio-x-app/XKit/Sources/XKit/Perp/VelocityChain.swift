import Foundation

public enum VelocityProgram {
    // Pinned on purpose: a tampered config must never point trades at another program.
    public static let id = PublicKey.known("vELoC1audYbSYVRXn1vPaV8Axoa9oU6BYmNGZZBDZ1P")
    public static let rent = PublicKey.known("SysvarRent111111111111111111111111111111111")
    public static let computeUnits: UInt32 = 400_000
    public static let escrowOrders: UInt16 = 16

    static let stateDisc: [UInt8] = [216, 146, 107, 94, 104, 75, 182, 177]
    static let perpMarketDisc: [UInt8] = [10, 223, 12, 44, 107, 245, 55, 247]
    static let spotMarketDisc: [UInt8] = [100, 177, 8, 107, 168, 65, 65, 39]
    static let userDisc: [UInt8] = [159, 117, 95, 227, 239, 151, 58, 236]
    static let lazerDisc: [UInt8] = [159, 7, 161, 249, 34, 81, 121, 133]
    static let escrowDisc: [UInt8] = [98, 167, 3, 46, 74, 177, 173, 252]
    static let revenueShareDisc: [UInt8] = [55, 40, 228, 7, 139, 52, 180, 110]

    static let initUserStatsIx: [UInt8] = [254, 243, 72, 98, 251, 130, 168, 213]
    static let initUserIx: [UInt8] = [111, 17, 185, 250, 60, 122, 38, 254]
    static let depositIx: [UInt8] = [242, 35, 198, 137, 82, 225, 242, 182]
    static let withdrawIx: [UInt8] = [183, 18, 70, 156, 148, 109, 161, 34]
    static let placeAndTakeIx: [UInt8] = [213, 51, 1, 187, 108, 220, 230, 224]
    static let placeIx: [UInt8] = [69, 161, 93, 202, 120, 126, 76, 185]
    static let cancelIx: [UInt8] = [95, 129, 237, 240, 8, 49, 223, 132]
    static let cancelManyIx: [UInt8] = [238, 225, 95, 158, 227, 103, 8, 194]
    static let modifyIx: [UInt8] = [47, 124, 117, 255, 201, 197, 130, 94]
    static let settleManyIx: [UInt8] = [127, 66, 117, 57, 40, 50, 152, 127]
    static let updateAmmsIx: [UInt8] = [201, 106, 217, 253, 4, 175, 228, 97]
    static let initEscrowIx: [UInt8] = [187, 18, 123, 88, 238, 104, 84, 154]
    static let approveBuilderIx: [UInt8] = [179, 134, 211, 45, 195, 5, 189, 173]

    static func pda(_ seeds: [[UInt8]]) -> PublicKey? { PublicKey.findProgramAddress(seeds, program: id)?.0 }

    public static let state = pda([Array("velocity_state".utf8)])!
    public static let signer = pda([Array("velocity_signer".utf8)])!
    public static func user(_ authority: PublicKey, sub: UInt16 = 0) -> PublicKey? { pda([Array("user".utf8), authority.bytes, Bytes.u16(sub)]) }
    public static func userStats(_ authority: PublicKey) -> PublicKey? { pda([Array("user_stats".utf8), authority.bytes]) }
    public static func perpMarket(_ index: UInt16) -> PublicKey? { pda([Array("perp_market".utf8), Bytes.u16(index)]) }
    public static func spotMarket(_ index: UInt16) -> PublicKey? { pda([Array("spot_market".utf8), Bytes.u16(index)]) }
    public static func spotVault(_ index: UInt16) -> PublicKey? { pda([Array("spot_market_vault".utf8), Bytes.u16(index)]) }
    public static func revenueShare(_ authority: PublicKey) -> PublicKey? { pda([Array("REV_SHARE".utf8), authority.bytes]) }
    public static func escrow(_ authority: PublicKey) -> PublicKey? { pda([Array("REV_ESCROW".utf8), authority.bytes]) }

    public static func initializeUserStats(authority: PublicKey) -> Instruction? {
        guard let stats = userStats(authority) else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(stats, writable: true), AccountMeta(state, writable: true), AccountMeta(authority),
            AccountMeta(authority, signer: true, writable: true), AccountMeta(rent), AccountMeta(.system),
        ], data: initUserStatsIx)
    }

    public static func initializeUser(authority: PublicKey, name: String = "Main Account") -> Instruction? {
        guard let u = user(authority), let stats = userStats(authority) else { return nil }
        let raw = Array(name.utf8.prefix(32))
        return Instruction(program: id, accounts: [
            AccountMeta(u, writable: true), AccountMeta(stats, writable: true), AccountMeta(state, writable: true), AccountMeta(authority),
            AccountMeta(authority, signer: true, writable: true), AccountMeta(rent), AccountMeta(.system),
        ], data: initUserIx + Bytes.u16(0) + raw + [UInt8](repeating: 32, count: 32 - raw.count))
    }

    public static func initializeEscrow(authority: PublicKey, orders: UInt16 = escrowOrders) -> Instruction? {
        guard let e = escrow(authority), let stats = userStats(authority) else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(e, writable: true), AccountMeta(authority), AccountMeta(stats, writable: true), AccountMeta(state),
            AccountMeta(authority, signer: true, writable: true), AccountMeta(rent), AccountMeta(.system),
        ], data: initEscrowIx + Bytes.u16(orders))
    }

    public static func approveBuilder(authority: PublicKey, builder: PublicKey, maxFeeTenthBps: UInt16) -> Instruction? {
        guard let e = escrow(authority) else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(e, writable: true), AccountMeta(authority, signer: true), AccountMeta(authority, signer: true, writable: true), AccountMeta(.system),
        ], data: approveBuilderIx + builder.bytes + Bytes.u16(maxFeeTenthBps) + [1])
    }

    public static func deposit(authority: PublicKey, spot: VelocitySpotMarket, amount: UInt64, remaining: [AccountMeta]) -> Instruction? {
        guard let u = user(authority), let stats = userStats(authority), let vault = spotVault(spot.index),
              let ata = PublicKey.associatedTokenAddress(owner: authority, mint: spot.mint) else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(state), AccountMeta(u, writable: true), AccountMeta(stats, writable: true), AccountMeta(authority, signer: true),
            AccountMeta(vault, writable: true), AccountMeta(ata, writable: true), AccountMeta(.token),
        ] + remaining, data: depositIx + Bytes.u16(spot.index) + Bytes.u64(amount) + [0])
    }

    public static func withdraw(authority: PublicKey, spot: VelocitySpotMarket, amount: UInt64, reduceOnly: Bool, remaining: [AccountMeta]) -> Instruction? {
        guard let u = user(authority), let stats = userStats(authority), let vault = spotVault(spot.index),
              let ata = PublicKey.associatedTokenAddress(owner: authority, mint: spot.mint) else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(state), AccountMeta(u, writable: true), AccountMeta(stats, writable: true), AccountMeta(authority, signer: true),
            AccountMeta(vault, writable: true), AccountMeta(signer), AccountMeta(ata, writable: true), AccountMeta(.token),
        ] + remaining, data: withdrawIx + Bytes.u16(spot.index) + Bytes.u64(amount) + [reduceOnly ? 1 : 0])
    }

    static func indexes(_ i: [UInt16]) -> [UInt8] { Bytes.u32(UInt32(i.count)) + i.flatMap(Bytes.u16) }

    public static func updateAmms(authority: PublicKey, markets: [VelocityPerpMarket]) -> Instruction {
        Instruction(program: id, accounts: [AccountMeta(state), AccountMeta(authority, signer: true)] + markets.map { AccountMeta($0.oracle) } + markets.map { AccountMeta($0.address, writable: true) },
                    data: updateAmmsIx + indexes(markets.map(\.index)))
    }

    public static func settlePnl(authority: PublicKey, markets: [UInt16], remaining: [AccountMeta]) -> Instruction? {
        guard let u = user(authority), let vault = spotVault(0) else { return nil }
        return Instruction(program: id, accounts: [AccountMeta(state), AccountMeta(u, writable: true), AccountMeta(authority, signer: true), AccountMeta(vault)] + remaining,
                           data: settleManyIx + indexes(markets) + [1])
    }

    public static func place(authority: PublicKey, order: VelocityOrder, remaining: [AccountMeta]) -> Instruction? {
        guard let u = user(authority) else { return nil }
        return Instruction(program: id, accounts: [AccountMeta(state), AccountMeta(u, writable: true), AccountMeta(authority, signer: true)] + remaining, data: placeIx + order.encoded)
    }

    public static func cancel(authority: PublicKey, order: UInt32?, market: UInt16? = nil, remaining: [AccountMeta]) -> Instruction? {
        guard let u = user(authority) else { return nil }
        let data = order.map { cancelIx + [1] + Bytes.u32($0) } ?? cancelManyIx + (market.map { [1, 1, 1] + Bytes.u16($0) } ?? [0, 0]) + [0]
        return Instruction(program: id, accounts: [AccountMeta(state), AccountMeta(u, writable: true), AccountMeta(authority, signer: true)] + remaining, data: data)
    }

    public static func modify(authority: PublicKey, order: UInt32, base: UInt64, price: UInt64?, trigger: UInt64?, remaining: [AccountMeta]) -> Instruction? {
        guard let u = user(authority) else { return nil }
        let some = { (v: UInt64?) in v.map { [UInt8(1)] + Bytes.u64($0) } ?? [0] }
        let params: [UInt8] = [0] + some(base) + some(price) + [0, 0, 0, 0] + some(trigger) + [0, 0, 0, 0, 0] + [1, 1]
        return Instruction(program: id, accounts: [AccountMeta(state), AccountMeta(u, writable: true), AccountMeta(authority, signer: true)] + remaining,
                           data: modifyIx + [1] + Bytes.u32(order) + params)
    }

    public static func placeAndTake(authority: PublicKey, order: VelocityOrder, remaining: [AccountMeta]) -> Instruction? {
        guard let u = user(authority), let stats = userStats(authority) else { return nil }
        return Instruction(program: id, accounts: [AccountMeta(state), AccountMeta(u, writable: true), AccountMeta(stats, writable: true), AccountMeta(authority, signer: true)] + remaining,
                           data: placeAndTakeIx + order.encoded + [1] + Bytes.u32(VelocityOrder.fullFill))
    }
}

public enum VelocityDirection: UInt8, Sendable, Equatable { case long, short
    public init(_ s: Side) { self = s == .long ? .long : .short }
    public var side: Side { self == .long ? .long : .short }
}

public struct VelocityOrder: Sendable, Equatable {
    static let fullFill: UInt32 = 100 << 8 | 2
    public static let auctionSlots: UInt8 = 20

    public enum Kind: Sendable, Equatable {
        case immediate
        case auction(start: UInt64, maxTs: Int64)
        case limit(postOnly: Bool, maxTs: Int64?)
        case trigger(price: UInt64, above: Bool)
    }

    public let market: UInt16
    public let direction: VelocityDirection
    public let base: UInt64
    public let limitPrice: UInt64
    public let reduceOnly: Bool
    public let builder: (index: UInt8, feeTenthBps: UInt16)?
    public let kind: Kind

    public init(market: UInt16, direction: VelocityDirection, base: UInt64, limitPrice: UInt64, reduceOnly: Bool, builder: (index: UInt8, feeTenthBps: UInt16)?, kind: Kind = .immediate) {
        self.market = market; self.direction = direction; self.base = base; self.limitPrice = limitPrice; self.reduceOnly = reduceOnly; self.builder = builder; self.kind = kind
    }

    public static func == (a: VelocityOrder, b: VelocityOrder) -> Bool {
        a.market == b.market && a.direction == b.direction && a.base == b.base && a.limitPrice == b.limitPrice && a.reduceOnly == b.reduceOnly && a.kind == b.kind
            && a.builder?.index == b.builder?.index && a.builder?.feeTenthBps == b.builder?.feeTenthBps
    }

    var encoded: [UInt8] {
        let some64 = { (v: Int64) in [UInt8(1)] + Bytes.u64(UInt64(bitPattern: v)) }
        let type: UInt8, post: UInt8, maxTs: [UInt8], trigger: [UInt8], condition: UInt8, auction: [UInt8]
        switch kind {
        case .immediate:
            (type, post, maxTs, trigger, condition) = (0, 0, [0], [0], 0)
            auction = [1, 0] + some64(Int64(limitPrice)) + some64(Int64(limitPrice))
        case let .auction(start, ts):
            (type, post, maxTs, trigger, condition) = (0, 0, some64(ts), [0], 0)
            auction = [1, Self.auctionSlots] + some64(Int64(start)) + some64(Int64(limitPrice))
        case let .limit(postOnly, ts):
            (type, post, maxTs, trigger, condition) = (1, postOnly ? 1 : 0, ts.map(some64) ?? [0], [0], 0)
            auction = [0, 0, 0]
        case let .trigger(price, above):
            (type, post, maxTs, trigger, condition) = (2, 0, [0], [1] + Bytes.u64(price), above ? 0 : 1)
            auction = [0, 0, 0]
        }
        var out: [UInt8] = [type, 1, direction.rawValue, 0] + Bytes.u64(base) + Bytes.u64(limitPrice) + Bytes.u16(market) + [reduceOnly ? 1 : 0, post, 0]
        out += maxTs + trigger + [condition, 0] + auction
        if let b = builder { out += [1, b.index, 1] + Bytes.u16(b.feeTenthBps) } else { out += [0, 0] }
        return out
    }
}

public struct VelocityOpenOrder: Sendable, Equatable, Identifiable {
    public enum Kind: UInt8, Sendable { case market, limit, triggerMarket, triggerLimit, oracle }
    public let id: UInt32
    public let market: UInt16
    public let kind: Kind?
    public let direction: VelocityDirection
    public let base: UInt64
    public let filled: UInt64
    public let price: UInt64
    public let triggerPrice: UInt64
    public let triggerAbove: Bool
    public let reduceOnly: Bool
    public let postOnly: Bool
    public let maxTs: Int64

    init?(_ d: [UInt8], _ o: Int) {
        guard d[o + 86] == 1, d[o + 88] == 1 else { return nil }
        price = Bytes.readU64(d, o + 8)
        base = Bytes.readU64(d, o + 16)
        filled = Bytes.readU64(d, o + 24)
        triggerPrice = Bytes.readU64(d, o + 40)
        maxTs = Bytes.readI64(d, o + 64)
        id = Bytes.readU32(d, o + 80)
        market = Bytes.readU16(d, o + 84)
        kind = Kind(rawValue: d[o + 87])
        direction = d[o + 91] == 1 ? .short : .long
        reduceOnly = d[o + 92] != 0
        postOnly = d[o + 93] != 0
        triggerAbove = d[o + 95] == 0 || d[o + 95] == 2
    }

    public var takesProfit: Bool { kind == .triggerMarket || kind == .triggerLimit ? (direction == .short) == triggerAbove : false }
}

public enum VelocityStatus: UInt8, Sendable { case initialized, active, reduceOnly, settlement, delisted }

public struct VelocityState: Sendable, Equatable {
    public static let size = 8 + 1744
    public let signer: PublicKey
    public let whitelistMint: PublicKey
    public let takerFee: (numerator: UInt32, denominator: UInt32)
    public let perpMarkets: UInt16
    public let spotMarkets: UInt16
    public let exchangeStatus: UInt8
    public let featureBits: UInt8
    public let liquidationBuffer: UInt32
    public let fillerFee: UInt64
    public let subAccounts: UInt64
    public let maxSubAccounts: UInt16
    public var builderCodes: Bool { featureBits & 4 != 0 }
    public var accountCap: UInt64? { maxSubAccounts == 0 ? nil : maxSubAccounts <= 5 ? UInt64(maxSubAccounts) : UInt64(maxSubAccounts) * 100 }
    public var acceptsNewAccounts: Bool { accountCap.map { subAccounts < $0 } ?? true }
    public var paused: Bool { exchangeStatus == 255 }
    public var depositPaused: Bool { exchangeStatus & 1 != 0 }
    public var withdrawPaused: Bool { exchangeStatus & 2 != 0 }
    public var fillPaused: Bool { exchangeStatus & (4 | 8 | 128) != 0 }

    public init?(data d: [UInt8]) {
        guard d.count >= Self.size, Array(d[0..<8]) == VelocityProgram.stateDisc else { return nil }
        let key = { (o: Int) in PublicKey(Array(d[o..<o + 32]))! }
        whitelistMint = key(424)
        signer = key(488)
        let tier = 552 + Int(min(d[1505], 3)) * 32
        takerFee = (Bytes.readU32(d, tier), Bytes.readU32(d, tier + 4))
        liquidationBuffer = Bytes.readU32(d, 1352)
        fillerFee = Bytes.readU64(d, 904)
        perpMarkets = Bytes.readU16(d, 1358)
        spotMarkets = Bytes.readU16(d, 1360)
        exchangeStatus = d[1366]
        featureBits = d[1374]
        subAccounts = Bytes.readU64(d, 1344)
        maxSubAccounts = Bytes.readU16(d, 1370)
    }

    public static func == (a: VelocityState, b: VelocityState) -> Bool {
        a.signer == b.signer && a.whitelistMint == b.whitelistMint && a.takerFee == b.takerFee && a.perpMarkets == b.perpMarkets && a.spotMarkets == b.spotMarkets
            && a.exchangeStatus == b.exchangeStatus && a.featureBits == b.featureBits && a.liquidationBuffer == b.liquidationBuffer && a.fillerFee == b.fillerFee
            && a.subAccounts == b.subAccounts && a.maxSubAccounts == b.maxSubAccounts
    }
}

public struct VelocityPerpMarket: Sendable, Equatable, Identifiable {
    public static let size = 8 + 1552
    public let address: PublicKey
    public let index: UInt16
    public let name: String
    public let oracle: PublicKey
    public let oracleSource: UInt8
    public let status: VelocityStatus?
    public let pausedOperations: UInt8
    public let quoteSpotIndex: UInt16
    public let marginInitial: UInt32
    public let marginMaintenance: UInt32
    public let imfFactor: UInt32
    public let upnlInitialWeight: UInt32
    public let upnlMaintenanceWeight: UInt32
    public let stepSize: UInt64
    public let tickSize: UInt64
    public let minOrderSize: UInt64
    public let openLong: Int64
    public let openShort: Int64
    public let cumulativeFundingLong: Int64
    public let cumulativeFundingShort: Int64
    public let lastFundingRate: Int64
    public let lastFundingTS: Int64
    public let fundingPeriod: Int64
    public let feeAdjustment: Int16
    public let takerFeeAddonTenthBps: UInt16
    public let mmOraclePrice: Int64
    public let mmOracleSlot: UInt64
    public let longSpread: UInt32
    public let shortSpread: UInt32
    public let lastOraclePrice: Int64
    public var id: UInt16 { index }
    public var symbol: String { name.hasSuffix("-PERP") ? String(name.dropLast(5)) : name }
    public var tradable: Bool { status == .active && pausedOperations & 0b100_0110 == 0 }
    public func fundingRate(price: Int64) -> Double { price > 0 ? Double(lastFundingRate) / 1e9 / (Double(price) / 1e6) : 0 }
    public func nextFunding(at now: Int64) -> Int64 { fundingPeriod > 0 ? max(0, lastFundingTS + fundingPeriod - now) : 0 }
    public var closable: Bool { (status == .active || status == .reduceOnly) && pausedOperations & 0b100_0110 == 0 }

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= Self.size, Array(d[0..<8]) == VelocityProgram.perpMarketDisc, Array(d[8..<40]) == address.bytes,
              let fl = Bytes.readI128AsI64(d, 184), let fs = Bytes.readI128AsI64(d, 200) else { return nil }
        self.address = address
        openLong = Bytes.readI128AsI64(d, 40) ?? 0
        openShort = Bytes.readI128AsI64(d, 56) ?? 0
        cumulativeFundingLong = fl
        cumulativeFundingShort = fs
        oracle = PublicKey(Array(d[312..<344]))!
        takerFeeAddonTenthBps = Bytes.readU16(d, 412)
        name = String(decoding: d[424..<456].prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        lastFundingRate = Bytes.readI64(d, 496)
        lastFundingTS = Bytes.readI64(d, 520)
        fundingPeriod = Bytes.readI64(d, 784)
        stepSize = Bytes.readU64(d, 544)
        tickSize = Bytes.readU64(d, 552)
        imfFactor = Bytes.readU32(d, 600)
        marginInitial = Bytes.readU32(d, 616)
        marginMaintenance = Bytes.readU32(d, 620)
        upnlInitialWeight = Bytes.readU32(d, 624)
        upnlMaintenanceWeight = Bytes.readU32(d, 628)
        index = Bytes.readU16(d, 640)
        status = VelocityStatus(rawValue: d[642])
        pausedOperations = d[645]
        quoteSpotIndex = Bytes.readU16(d, 646)
        feeAdjustment = Int16(bitPattern: Bytes.readU16(d, 648))
        oracleSource = d[673]
        minOrderSize = Bytes.readU64(d, 792)
        mmOraclePrice = Bytes.readI64(d, 800)
        mmOracleSlot = Bytes.readU64(d, 808)
        lastOraclePrice = Bytes.readI64(d, 848)
        longSpread = Bytes.readU32(d, 1264)
        shortSpread = Bytes.readU32(d, 1268)
    }
}

public struct VelocitySpotMarket: Sendable, Equatable, Identifiable {
    public static let size = 8 + 1056
    public let address: PublicKey
    public let index: UInt16
    public let name: String
    public let oracle: PublicKey
    public let oracleSource: UInt8
    public let mint: PublicKey
    public let vault: PublicKey
    public let decimals: UInt32
    public let initialAssetWeight: UInt32
    public let initialLiabilityWeight: UInt32
    public let maintenanceLiabilityWeight: UInt32
    public let imfFactor: UInt32
    public let scaleInitialAssetWeightStart: UInt64
    public let depositBalance: UInt64
    public let cumulativeBorrowInterest: UInt64
    public let maintenanceAssetWeight: UInt32
    public let cumulativeDepositInterest: UInt64
    public let twap5min: Int64
    public let status: VelocityStatus?
    public let pausedOperations: UInt8
    public let tokenProgramFlag: UInt8
    public var id: UInt16 { index }

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= Self.size, Array(d[0..<8]) == VelocityProgram.spotMarketDisc, Array(d[8..<40]) == address.bytes,
              let cdi = Bytes.readU128AsU64(d, 328) else { return nil }
        self.address = address
        oracle = PublicKey(Array(d[40..<72]))!
        mint = PublicKey(Array(d[72..<104]))!
        vault = PublicKey(Array(d[104..<136]))!
        name = String(decoding: d[136..<168].prefix { $0 != 0 }, as: UTF8.self).trimmingCharacters(in: .whitespaces)
        cumulativeDepositInterest = cdi
        twap5min = Bytes.readI64(d, 488)
        initialAssetWeight = Bytes.readU32(d, 656)
        initialLiabilityWeight = Bytes.readU32(d, 664)
        maintenanceLiabilityWeight = Bytes.readU32(d, 668)
        imfFactor = Bytes.readU32(d, 672)
        scaleInitialAssetWeightStart = Bytes.readU64(d, 736)
        depositBalance = Bytes.readU128AsU64(d, 296) ?? .max
        cumulativeBorrowInterest = Bytes.readU128AsU64(d, 344) ?? cdi
        maintenanceAssetWeight = Bytes.readU32(d, 660)
        decimals = Bytes.readU32(d, 696)
        index = Bytes.readU16(d, 700)
        oracleSource = d[703]
        status = VelocityStatus(rawValue: d[704])
        pausedOperations = d[706]
        tokenProgramFlag = d[745]
    }

    var precisionDecrease: UInt64 { decimals <= 19 ? UInt64(VMath.pow10(19 - Int(decimals))) : 1 }

    public func tokens(scaled: UInt64) -> UInt64 {
        let (h, l) = scaled.multipliedFullWidth(by: cumulativeDepositInterest)
        guard h < precisionDecrease else { return .max }
        return precisionDecrease.dividingFullWidth((h, l)).quotient
    }

    public func borrowed(scaled: UInt64) -> UInt64 {
        let (h, l) = scaled.multipliedFullWidth(by: cumulativeBorrowInterest)
        guard h < precisionDecrease else { return .max }
        let (q, r) = precisionDecrease.dividingFullWidth((h, l))
        return q + (r > 0 ? 1 : 0)
    }

    public func scaled(tokens: UInt64) -> UInt64 {
        let (h, l) = tokens.multipliedFullWidth(by: precisionDecrease)
        guard cumulativeDepositInterest > 0, h < cumulativeDepositInterest else { return 0 }
        return cumulativeDepositInterest.dividingFullWidth((h, l)).quotient
    }
}

public struct VelocityOracle: Sendable, Equatable {
    public let price: Int64
    public let confidence: UInt64
    public let slot: UInt64
    public let publishTime: UInt64

    public init?(data d: [UInt8], source: UInt8) {
        guard d.count >= 48, Array(d[0..<8]) == VelocityProgram.lazerDisc, (12...15).contains(source) else { return nil }
        let raw = Bytes.readI64(d, 8), exp = Int32(bitPattern: Bytes.readU32(d, 32))
        guard exp <= 0, exp >= -18 else { return nil }
        let multiple: Int64 = source == 13 ? 1_000 : source == 14 ? 1_000_000 : 1
        let div = VMath.pow10(Int(-exp))
        let p = VMath.mulDiv(raw, VMath.price * multiple, div), c = VMath.mulDiv(Int64(clamping: Bytes.readU64(d, 40)), VMath.price * multiple, div)
        price = source == 15 && abs(p - VMath.price) <= min(c, 500) ? VMath.price : p
        confidence = UInt64(max(0, c))
        slot = Bytes.readU64(d, 24)
        publishTime = Bytes.readU64(d, 16)
    }

    public init(price: Int64, confidence: UInt64 = 0, slot: UInt64 = 0, publishTime: UInt64 = 0) {
        self.price = price; self.confidence = confidence; self.slot = slot; self.publishTime = publishTime
    }
}

public struct VelocityPerpPosition: Sendable, Equatable {
    public let market: UInt16
    public let base: Int64
    public let quote: Int64
    public let quoteEntry: Int64
    public let quoteBreakEven: Int64
    public let lastCumulativeFunding: Int64
    public let openOrders: UInt8
    public let openBids: Int64
    public let openAsks: Int64
    public let maxMarginRatio: UInt16
    public let flags: UInt8
    public var open: Bool { base != 0 }
    public var active: Bool { base != 0 || quote != 0 || openOrders != 0 }
    public var direction: VelocityDirection { base >= 0 ? .long : .short }

    public init(market: UInt16, base: Int64, quote: Int64, quoteEntry: Int64, quoteBreakEven: Int64? = nil, lastCumulativeFunding: Int64 = 0, openOrders: UInt8 = 0,
                openBids: Int64 = 0, openAsks: Int64 = 0, maxMarginRatio: UInt16 = 0, flags: UInt8 = 0) {
        self.market = market; self.base = base; self.quote = quote; self.quoteEntry = quoteEntry; self.quoteBreakEven = quoteBreakEven ?? quote
        self.lastCumulativeFunding = lastCumulativeFunding; self.openOrders = openOrders; self.openBids = openBids; self.openAsks = openAsks
        self.maxMarginRatio = maxMarginRatio; self.flags = flags
    }

    init(_ d: [UInt8], _ o: Int) {
        lastCumulativeFunding = Bytes.readI64(d, o)
        base = Bytes.readI64(d, o + 8)
        quote = Bytes.readI64(d, o + 16)
        quoteBreakEven = Bytes.readI64(d, o + 24)
        quoteEntry = Bytes.readI64(d, o + 32)
        openBids = Bytes.readI64(d, o + 40)
        openAsks = Bytes.readI64(d, o + 48)
        maxMarginRatio = Bytes.readU16(d, o + 74)
        market = Bytes.readU16(d, o + 76)
        openOrders = d[o + 78]
        flags = d[o + 79]
    }
}

public struct VelocitySpotPosition: Sendable, Equatable {
    public let market: UInt16
    public let scaled: UInt64
    public let borrow: Bool
    public let openOrders: UInt8
    public var active: Bool { scaled != 0 || openOrders != 0 }

    public init(market: UInt16, scaled: UInt64, borrow: Bool = false, openOrders: UInt8 = 0) {
        self.market = market; self.scaled = scaled; self.borrow = borrow; self.openOrders = openOrders
    }
}

public struct VelocityUser: Sendable, Equatable {
    public static let size = 8 + 4488
    public let address: PublicKey
    public let authority: PublicKey
    public let spot: [VelocitySpotPosition]
    public let perp: [VelocityPerpPosition]
    public let maxMarginRatio: UInt32
    public var orders: [VelocityOpenOrder] = []
    public let status: UInt8
    public let openOrders: UInt8

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= Self.size, Array(d[0..<8]) == VelocityProgram.userDisc else { return nil }
        self.address = address
        authority = PublicKey(Array(d[8..<40]))!
        spot = (0..<8).map { i in
            let o = 104 + i * 40
            return VelocitySpotPosition(market: Bytes.readU16(d, o + 32), scaled: Bytes.readU64(d, o), borrow: d[o + 34] == 1, openOrders: d[o + 35])
        }.filter(\.active)
        perp = (0..<8).map { VelocityPerpPosition(d, 424 + $0 * 80) }.filter(\.active)
        orders = (0..<32).compactMap { VelocityOpenOrder(d, 1064 + $0 * 104) }
        maxMarginRatio = Bytes.readU32(d, 4460)
        status = d[4468]
        openOrders = d[4471]
    }

    public init(address: PublicKey, authority: PublicKey, spot: [VelocitySpotPosition], perp: [VelocityPerpPosition], maxMarginRatio: UInt32 = 0, status: UInt8 = 0, openOrders: UInt8 = 0) {
        self.address = address; self.authority = authority; self.spot = spot; self.perp = perp; self.maxMarginRatio = maxMarginRatio; self.status = status; self.openOrders = openOrders
    }

    public func position(_ market: UInt16) -> VelocityPerpPosition? { perp.first { $0.market == market } }
    public var beingLiquidated: Bool { status & 0b11 != 0 }
}

public struct VelocityEscrow: Sendable, Equatable {
    public let authority: PublicKey
    public let referrer: PublicKey
    public let builders: [(authority: PublicKey, maxFeeTenthBps: UInt16)]

    public init?(data d: [UInt8]) {
        guard d.count >= 104, Array(d[0..<8]) == VelocityProgram.escrowDisc else { return nil }
        authority = PublicKey(Array(d[8..<40]))!
        referrer = PublicKey(Array(d[40..<72]))!
        let orders = Int(Bytes.readU32(d, 100))
        let bo = 104 + orders * 32 + 4
        guard orders <= 1024, d.count >= bo else { return nil }
        let n = Int(Bytes.readU32(d, bo))
        guard n <= 64, d.count >= bo + 4 + n * 40 else { return nil }
        builders = (0..<n).map { i in
            let o = bo + 4 + i * 40
            return (PublicKey(Array(d[o..<o + 32]))!, Bytes.readU16(d, o + 32))
        }
    }

    public func index(of builder: PublicKey) -> (index: UInt8, maxFeeTenthBps: UInt16)? {
        guard let i = builders.firstIndex(where: { $0.authority == builder }), i < 256 else { return nil }
        return (UInt8(i), builders[i].maxFeeTenthBps)
    }

    public static func == (a: VelocityEscrow, b: VelocityEscrow) -> Bool {
        a.authority == b.authority && a.referrer == b.referrer && a.builders.count == b.builders.count && zip(a.builders, b.builders).allSatisfy { $0.authority == $1.authority && $0.maxFeeTenthBps == $1.maxFeeTenthBps }
    }
}

extension Bytes {
    static func readU32(_ d: [UInt8], _ o: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(d[o + $1]) << (8 * UInt32($1)) } }

    static func readI128AsI64(_ d: [UInt8], _ o: Int) -> Int64? {
        let lo = readI64(d, o), hi = readI64(d, o + 8)
        return hi == (lo < 0 ? -1 : 0) ? lo : nil
    }

    static func readU128AsU64(_ d: [UInt8], _ o: Int) -> UInt64? { readU64(d, o + 8) == 0 ? readU64(d, o) : nil }
}
