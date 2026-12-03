import Foundation

public enum KaminoIx {
    static let initUserMetadataDisc: [UInt8] = [117, 169, 176, 69, 197, 23, 15, 162]
    static let initObligationDisc: [UInt8] = [251, 10, 231, 76, 27, 11, 159, 96]
    static let refreshReserveDisc: [UInt8] = [2, 218, 138, 235, 79, 201, 25, 102]
    static let refreshObligationDisc: [UInt8] = [33, 132, 147, 228, 151, 192, 72, 89]
    static let depositDisc: [UInt8] = [216, 224, 191, 27, 204, 151, 102, 175]
    static let withdrawDisc: [UInt8] = [235, 52, 119, 152, 149, 197, 20, 7]
    static let borrowDisc: [UInt8] = [161, 128, 143, 245, 171, 199, 194, 6]
    static let repayDisc: [UInt8] = [116, 174, 213, 76, 180, 53, 210, 144]
    static let initFarmDisc: [UInt8] = [136, 63, 15, 186, 211, 152, 168, 164]
    static let initReferrerDisc: [UInt8] = [116, 45, 66, 148, 58, 13, 218, 115]

    static var none: AccountMeta { AccountMeta(KaminoProgram.id) }

    public static func initUserMetadata(owner: PublicKey, referrer: PublicKey?) -> Instruction? {
        guard let meta = KaminoProgram.userMetadata(owner) else { return nil }
        let ref = referrer.flatMap(KaminoProgram.userMetadata).map { AccountMeta($0) } ?? none
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(owner, signer: true), AccountMeta(owner, signer: true, writable: true), AccountMeta(meta, writable: true), ref,
            AccountMeta(KaminoProgram.rent), AccountMeta(.system),
        ], data: initUserMetadataDisc + PublicKey.system.bytes)
    }

    public static func initObligation(owner: PublicKey, market: PublicKey) -> Instruction? {
        guard let o = KaminoProgram.obligation(owner: owner, market: market), let meta = KaminoProgram.userMetadata(owner) else { return nil }
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(owner, signer: true), AccountMeta(owner, signer: true, writable: true), AccountMeta(o, writable: true), AccountMeta(market),
            AccountMeta(.system), AccountMeta(.system), AccountMeta(meta), AccountMeta(KaminoProgram.rent), AccountMeta(.system),
        ], data: initObligationDisc + [0, 0])
    }

    public static func refreshReserve(_ r: KaminoReserve) -> Instruction {
        let o = r.oracles
        let slot = { (k: PublicKey?) in k.map { AccountMeta($0) } ?? none }
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(r.address, writable: true), AccountMeta(r.market), slot(o.pyth), slot(o.switchboard), slot(o.switchboardTwap), slot(o.scope),
        ], data: refreshReserveDisc)
    }

    public static func refreshObligation(_ obligation: PublicKey, market: PublicKey, deposits: [PublicKey], borrows: [PublicKey], referrerStates: [PublicKey]) -> Instruction {
        Instruction(program: KaminoProgram.id, accounts: [AccountMeta(market), AccountMeta(obligation, writable: true)]
            + (deposits + borrows + referrerStates).map { AccountMeta($0, writable: true) }, data: refreshObligationDisc)
    }

    static func farm(_ farm: PublicKey?, obligation: PublicKey) -> [AccountMeta] {
        guard let farm, let user = KaminoProgram.farmUserState(farm: farm, obligation: obligation) else { return [none, none] }
        return [AccountMeta(user, writable: true), AccountMeta(farm, writable: true)]
    }

    public static func deposit(_ r: KaminoReserve, owner: PublicKey, obligation: PublicKey, source: PublicKey, amount: UInt64) -> Instruction? {
        guard let lma = KaminoProgram.marketAuthority(r.market) else { return nil }
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(owner, signer: true, writable: true), AccountMeta(obligation, writable: true), AccountMeta(r.market), AccountMeta(lma),
            AccountMeta(r.address, writable: true), AccountMeta(r.mint), AccountMeta(r.supplyVault, writable: true), AccountMeta(r.collateralMint, writable: true),
            AccountMeta(r.collateralVault, writable: true), AccountMeta(source, writable: true), none, AccountMeta(.token), AccountMeta(r.tokenProgram),
            AccountMeta(KaminoProgram.instructions),
        ] + farm(r.farmCollateral, obligation: obligation) + [AccountMeta(KaminoProgram.farms)], data: depositDisc + Bytes.u64(amount))
    }

    public static func withdraw(_ r: KaminoReserve, owner: PublicKey, obligation: PublicKey, destination: PublicKey, collateral: UInt64) -> Instruction? {
        guard let lma = KaminoProgram.marketAuthority(r.market) else { return nil }
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(owner, signer: true, writable: true), AccountMeta(obligation, writable: true), AccountMeta(r.market), AccountMeta(lma),
            AccountMeta(r.address, writable: true), AccountMeta(r.mint), AccountMeta(r.collateralVault, writable: true), AccountMeta(r.collateralMint, writable: true),
            AccountMeta(r.supplyVault, writable: true), AccountMeta(destination, writable: true), none, AccountMeta(.token), AccountMeta(r.tokenProgram),
            AccountMeta(KaminoProgram.instructions),
        ] + farm(r.farmCollateral, obligation: obligation) + [AccountMeta(KaminoProgram.farms)], data: withdrawDisc + Bytes.u64(collateral))
    }

    public static func borrow(_ r: KaminoReserve, owner: PublicKey, obligation: PublicKey, destination: PublicKey, referrerState: PublicKey?, amount: UInt64, extra: [PublicKey]) -> Instruction? {
        guard let lma = KaminoProgram.marketAuthority(r.market) else { return nil }
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(owner, signer: true), AccountMeta(obligation, writable: true), AccountMeta(r.market), AccountMeta(lma),
            AccountMeta(r.address, writable: true), AccountMeta(r.mint), AccountMeta(r.supplyVault, writable: true), AccountMeta(r.feeVault, writable: true),
            AccountMeta(destination, writable: true), referrerState.map { AccountMeta($0, writable: true) } ?? none, AccountMeta(r.tokenProgram),
            AccountMeta(KaminoProgram.instructions),
        ] + farm(r.farmDebt, obligation: obligation) + [AccountMeta(KaminoProgram.farms)] + extra.map { AccountMeta($0, writable: true) },
        data: borrowDisc + Bytes.u64(amount))
    }

    public static func repay(_ r: KaminoReserve, owner: PublicKey, obligation: PublicKey, source: PublicKey, amount: UInt64, extra: [PublicKey]) -> Instruction? {
        guard let lma = KaminoProgram.marketAuthority(r.market) else { return nil }
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(owner, signer: true), AccountMeta(obligation, writable: true), AccountMeta(r.market), AccountMeta(r.address, writable: true),
            AccountMeta(r.mint), AccountMeta(r.supplyVault, writable: true), AccountMeta(source, writable: true), AccountMeta(r.tokenProgram),
            AccountMeta(KaminoProgram.instructions),
        ] + farm(r.farmDebt, obligation: obligation) + [AccountMeta(lma), AccountMeta(KaminoProgram.farms)] + extra.map { AccountMeta($0, writable: true) },
        data: repayDisc + Bytes.u64(amount))
    }

    public static func initFarm(_ r: KaminoReserve, owner: PublicKey, obligation: PublicKey, debt: Bool) -> Instruction? {
        guard let farm = debt ? r.farmDebt : r.farmCollateral, let user = KaminoProgram.farmUserState(farm: farm, obligation: obligation),
              let lma = KaminoProgram.marketAuthority(r.market) else { return nil }
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(owner, signer: true, writable: true), AccountMeta(owner), AccountMeta(obligation, writable: true), AccountMeta(lma),
            AccountMeta(r.address, writable: true), AccountMeta(farm, writable: true), AccountMeta(user, writable: true), AccountMeta(r.market),
            AccountMeta(KaminoProgram.farms), AccountMeta(KaminoProgram.rent), AccountMeta(.system),
        ], data: initFarmDisc + [debt ? 1 : 0])
    }

    public static func initReferrerTokenState(payer: PublicKey, reserve r: KaminoReserve, referrer: PublicKey) -> Instruction? {
        guard let state = KaminoProgram.referrerTokenState(referrer: referrer, reserve: r.address) else { return nil }
        return Instruction(program: KaminoProgram.id, accounts: [
            AccountMeta(payer, signer: true, writable: true), AccountMeta(r.market), AccountMeta(r.address), AccountMeta(referrer),
            AccountMeta(state, writable: true), AccountMeta(KaminoProgram.rent), AccountMeta(.system),
        ], data: initReferrerDisc)
    }

    public static func transferSOL(from: PublicKey, to: PublicKey, lamports: UInt64) -> Instruction {
        Instruction(program: .system, accounts: [AccountMeta(from, signer: true, writable: true), AccountMeta(to, writable: true)], data: Bytes.u32(2) + Bytes.u64(lamports))
    }

    public static func syncNative(_ account: PublicKey) -> Instruction { Instruction(program: .token, accounts: [AccountMeta(account, writable: true)], data: [17]) }

    public static func closeAccount(_ account: PublicKey, owner: PublicKey) -> Instruction {
        Instruction(program: .token, accounts: [AccountMeta(account, writable: true), AccountMeta(owner, writable: true), AccountMeta(owner, signer: true)], data: [9])
    }
}

public enum KaminoAmount: Sendable, Equatable {
    case exact(UInt64)
    case all

    public var raw: UInt64 { if case .exact(let v) = self { v } else { .max } }
}

public struct KaminoChainState: Sendable, Equatable {
    public let market: KaminoMarketState
    public let reserves: [PublicKey: KaminoReserve]
    public let obligation: KaminoObligation?
    public let userMetadata: Bool
    public let userReferrer: PublicKey?
    public let existing: Set<PublicKey>
    public let rent: SolanaRent

    public init(market: KaminoMarketState, reserves: [PublicKey: KaminoReserve], obligation: KaminoObligation?, userMetadata: Bool, userReferrer: PublicKey?,
                existing: Set<PublicKey>, rent: SolanaRent) {
        self.market = market; self.reserves = reserves; self.obligation = obligation; self.userMetadata = userMetadata; self.userReferrer = userReferrer
        self.existing = existing; self.rent = rent
    }
}

public enum KaminoSetup: String, Sendable, Equatable { case userMetadata, obligation, tokenAccount, farm, referrer }

public struct KaminoReview: Sendable, Equatable {
    public let side: LendSide
    public let amount: KaminoAmount
    public let symbol: String
    public let decimals: Int
    public let reserve: String
    public let market: String
    public let program: String
    public let network: String
    public let healthAfter: Double?
    public let setup: [KaminoSetup]
    public let rent: UInt64
    public let wrapsSOL: Bool
}

public struct KaminoTx: Sendable, Equatable {
    public let scope: Scope
    public let side: LendSide
    public let amount: KaminoAmount
    public let reserve: KaminoReserve
    public let payer: PublicKey
    public let setup: [KaminoSetup]
    public let rent: UInt64
    public let wrapsSOL: Bool
    public let message: LegacyMessage
    public static let computeUnits: UInt32 = 600_000

    public static func rent(_ setup: [KaminoSetup], _ rent: SolanaRent) -> UInt64 {
        setup.reduce(0) { t, s in
            switch s {
            case .userMetadata: t + rent.exempt(KaminoProgram.userMetadataSize)
            case .obligation: t + rent.exempt(KaminoProgram.obligationSize)
            case .tokenAccount: t + rent.tokenAccount
            case .farm: t + rent.exempt(KaminoProgram.farmUserStateSize)
            case .referrer: t + rent.exempt(KaminoProgram.referrerTokenStateSize)
            }
        }
    }

    public static func build(scope: Scope, network: String, side: LendSide, reserve address: PublicKey, amount: KaminoAmount, state s: KaminoChainState,
                             referrer configured: PublicKey?, blockhash: PublicKey, solLamports: UInt64 = 0, priorityMicroLamports: UInt64 = 0) throws -> KaminoTx {
        guard PredictNetwork.chain(scope) == network, let owner = PublicKey(base58: scope.address), let r = s.reserves[address], r.market == s.market.address,
              let obligation = KaminoProgram.obligation(owner: owner, market: s.market.address), amount != .exact(0) else { throw TransactionError.scope }
        if let o = s.obligation { guard o.address == obligation, o.owner == owner, o.market == s.market.address else { throw TransactionError.scope } }
        let o = s.obligation
        if side == .withdraw || side == .repay { guard o != nil else { throw TransactionError.scope } }
        if side == .borrow, o?.activeDeposits.contains(where: { $0.reserve == r.address }) == true { throw TransactionError.scope }
        if side == .deposit, o?.owedReserves.contains(r.address) == true { throw TransactionError.scope }
        let sol = r.mint == KaminoProgram.wrappedSOL
        guard let ata = PublicKey.associatedTokenAddress(owner: owner, mint: r.mint, tokenProgram: r.tokenProgram) else { throw TransactionError.noPayer }

        var setup: [KaminoSetup] = []
        var ixs = [PredictProgram.computeLimit(computeUnits)]
        if priorityMicroLamports > 0 { ixs.append(PredictProgram.computePrice(priorityMicroLamports)) }
        if sol || side == .borrow || side == .withdraw {
            ixs.append(Instruction(program: .associatedToken, accounts: [
                AccountMeta(owner, signer: true, writable: true), AccountMeta(ata, writable: true), AccountMeta(owner), AccountMeta(r.mint),
                AccountMeta(.system), AccountMeta(r.tokenProgram),
            ], data: [1]))
            if !s.existing.contains(ata) && !sol { setup.append(.tokenAccount) }
        }
        if sol, side == .deposit || side == .repay {
            guard solLamports > 0 else { throw TransactionError.scope }
            ixs += [KaminoIx.transferSOL(from: owner, to: ata, lamports: solLamports), KaminoIx.syncNative(ata)]
        }
        var referrer = o?.referrer ?? s.userReferrer
        if !s.userMetadata {
            let ref = configured.flatMap { c in KaminoProgram.userMetadata(c).flatMap { s.existing.contains($0) ? c : nil } }
            guard let ix = KaminoIx.initUserMetadata(owner: owner, referrer: ref) else { throw TransactionError.noPayer }
            ixs.append(ix)
            setup.append(.userMetadata)
            referrer = ref
        }
        if o == nil {
            guard side == .deposit, let ix = KaminoIx.initObligation(owner: owner, market: s.market.address) else { throw TransactionError.scope }
            ixs.append(ix)
            setup.append(.obligation)
        }
        let debtSide = side == .borrow || side == .repay
        if let farm = debtSide ? r.farmDebt : r.farmCollateral, let user = KaminoProgram.farmUserState(farm: farm, obligation: obligation), !s.existing.contains(user) {
            guard let ix = KaminoIx.initFarm(r, owner: owner, obligation: obligation, debt: debtSide) else { throw TransactionError.noPayer }
            ixs.append(ix)
            setup.append(.farm)
        }

        let deposits = o?.depositReserves ?? []
        let borrows = o?.borrowReserves ?? []
        if let ref = referrer {
            let need = side == .borrow && !borrows.contains(r.address) ? borrows + [r.address] : borrows
            for k in need {
                guard let rr = s.reserves[k], let st = KaminoProgram.referrerTokenState(referrer: ref, reserve: k) else { throw TransactionError.scope }
                if !s.existing.contains(st) {
                    guard let ix = KaminoIx.initReferrerTokenState(payer: owner, reserve: rr, referrer: ref) else { throw TransactionError.noPayer }
                    ixs.append(ix)
                    setup.append(.referrer)
                }
            }
        }
        var refreshed: [PublicKey] = []
        for k in deposits + borrows where k != r.address && !refreshed.contains(k) {
            guard let rr = s.reserves[k] else { throw TransactionError.scope }
            ixs.append(KaminoIx.refreshReserve(rr))
            refreshed.append(k)
        }
        ixs.append(KaminoIx.refreshReserve(r))
        let taking = { (k: PublicKey) in (s.reserves[k]?.protocolTakeRate ?? 1) > 0 }
        let refStates = referrer.map { ref in (borrows.filter(taking) + borrows.filter { !taking($0) }).compactMap { KaminoProgram.referrerTokenState(referrer: ref, reserve: $0) } } ?? []
        ixs.append(KaminoIx.refreshObligation(obligation, market: s.market.address, deposits: deposits, borrows: borrows, referrerStates: refStates))
        let extra = (o?.elevationGroup ?? 0) > 0 ? deposits : []
        let action: Instruction?
        switch side {
        case .deposit: action = KaminoIx.deposit(r, owner: owner, obligation: obligation, source: ata, amount: amount.raw)
        case .withdraw: action = KaminoIx.withdraw(r, owner: owner, obligation: obligation, destination: ata, collateral: amount.raw)
        case .borrow: action = KaminoIx.borrow(r, owner: owner, obligation: obligation, destination: ata, referrerState: referrer.flatMap { KaminoProgram.referrerTokenState(referrer: $0, reserve: r.address) }, amount: amount.raw, extra: extra)
        case .repay: action = KaminoIx.repay(r, owner: owner, obligation: obligation, source: ata, amount: amount.raw, extra: extra)
        }
        guard let action else { throw TransactionError.noPayer }
        ixs.append(action)
        if sol { ixs.append(KaminoIx.closeAccount(ata, owner: owner)) }
        let msg = LegacyMessage(payer: owner, instructions: ixs, blockhash: blockhash)
        _ = try msg.transaction(signatures: [[UInt8](repeating: 0, count: 64)])
        return KaminoTx(scope: scope, side: side, amount: amount, reserve: r, payer: owner, setup: setup, rent: rent(setup, s.rent), wrapsSOL: sol, message: msg)
    }

    public func review(healthAfter: Double?) -> KaminoReview {
        KaminoReview(side: side, amount: amount, symbol: reserve.name, decimals: reserve.decimals, reserve: reserve.address.base58, market: reserve.market.base58,
                     program: KaminoProgram.id.base58, network: PredictNetwork.chain(scope) ?? scope.network, healthAfter: healthAfter, setup: setup, rent: rent, wrapsSOL: wrapsSOL)
    }

    public func assertScope(_ current: Scope?, network: String) throws {
        guard let current, current == scope, PredictNetwork.chain(scope) == network, payer.base58 == current.address else { throw TransactionError.scope }
    }
}
