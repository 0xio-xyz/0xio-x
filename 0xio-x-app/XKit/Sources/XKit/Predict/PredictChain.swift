import CryptoKit
import Foundation

public struct PublicKey: Hashable, Sendable, CustomStringConvertible {
    public let bytes: [UInt8]
    public init?(_ bytes: [UInt8]) {
        guard bytes.count == 32 else { return nil }
        self.bytes = bytes
    }
    public init?(base58 s: String) {
        guard let b = Base58.decode(s), b.count == 32 else { return nil }
        bytes = b
    }
    public var base58: String { Base58.encode(bytes) }
    public var description: String { base58 }

    static func known(_ s: String) -> PublicKey { PublicKey(base58: s)! }

    public static let system = known("11111111111111111111111111111111")
    public static let token = known("TokenkegQfeZyiNwAJbNbGKPFXCWuBvf9Ss623VQ5DA")
    public static let associatedToken = known("ATokenGPvbdGVxr1b2hvZbsiqW5xWH25efTNsLJA8knL")
    public static let computeBudget = known("ComputeBudget111111111111111111111111111111")

    public var isOnCurve: Bool { Ed25519Field.isOnCurve(bytes) }

    public static func findProgramAddress(_ seeds: [[UInt8]], program: PublicKey) -> (PublicKey, UInt8)? {
        guard seeds.count < 16, seeds.allSatisfy({ $0.count <= 32 }) else { return nil }
        let key = PDACache.Key(seeds: seeds, program: program)
        if let hit = PDACache.shared.get(key) { return hit }
        let found = deriveProgramAddress(seeds, program: program)
        if let found { PDACache.shared.set(key, found) }
        return found
    }

    static func deriveProgramAddress(_ seeds: [[UInt8]], program: PublicKey) -> (PublicKey, UInt8)? {
        for bump in stride(from: 255, through: 0, by: -1) {
            var h = SHA256()
            for s in seeds { h.update(data: s) }
            h.update(data: [UInt8(bump)])
            h.update(data: program.bytes)
            h.update(data: Array("ProgramDerivedAddress".utf8))
            let k = PublicKey(Array(h.finalize()))!
            if !k.isOnCurve { return (k, UInt8(bump)) }
        }
        return nil
    }

    public static func associatedTokenAddress(owner: PublicKey, mint: PublicKey, tokenProgram: PublicKey = .token) -> PublicKey? {
        findProgramAddress([owner.bytes, tokenProgram.bytes, mint.bytes], program: .associatedToken)?.0
    }
}

// Derivation is pure but slow (a field inversion per bump), and trade builds derive the same addresses on every rebuild.
final class PDACache: @unchecked Sendable {
    struct Key: Hashable { let seeds: [[UInt8]]; let program: PublicKey }
    static let shared = PDACache()
    private let lock = NSLock()
    private var map: [Key: (PublicKey, UInt8)] = [:]

    func get(_ k: Key) -> (PublicKey, UInt8)? { lock.withLock { map[k] } }
    func set(_ k: Key, _ v: (PublicKey, UInt8)) {
        lock.withLock {
            if map.count >= 4096 { map.removeAll(keepingCapacity: true) }
            map[k] = v
        }
    }
}

enum Ed25519Field {
    typealias Fe = [UInt64]
    static let p: Fe = [0xFFFF_FFFF_FFFF_FFED, .max, .max, 0x7FFF_FFFF_FFFF_FFFF]
    static let d: Fe = [0x75EB_4DCA_1359_78A3, 0x0070_0A4D_4141_D8AB, 0x8CC7_4079_7779_E898, 0x5203_6CEE_2B6F_FE73]
    static let one: Fe = [1, 0, 0, 0]
    static let zero: Fe = [0, 0, 0, 0]

    static func gte(_ a: Fe, _ b: Fe) -> Bool {
        for i in stride(from: 3, through: 0, by: -1) where a[i] != b[i] { return a[i] > b[i] }
        return true
    }

    static func rawSub(_ a: Fe, _ b: Fe) -> (Fe, Bool) {
        var r = zero, borrow = false
        for i in 0..<4 {
            let (s1, o1) = a[i].subtractingReportingOverflow(b[i])
            let (s2, o2) = s1.subtractingReportingOverflow(borrow ? 1 : 0)
            r[i] = s2
            borrow = o1 || o2
        }
        return (r, borrow)
    }

    static func rawAdd(_ a: Fe, _ b: Fe) -> (Fe, Bool) {
        var r = zero, carry = false
        for i in 0..<4 {
            let (s1, o1) = a[i].addingReportingOverflow(b[i])
            let (s2, o2) = s1.addingReportingOverflow(carry ? 1 : 0)
            r[i] = s2
            carry = o1 || o2
        }
        return (r, carry)
    }

    static func normalize(_ a: Fe) -> Fe {
        var r = a
        while gte(r, p) { r = rawSub(r, p).0 }
        return r
    }

    static func addSmall(_ a: Fe, _ c: UInt64) -> (Fe, Bool) { rawAdd(a, [c, 0, 0, 0]) }

    static func add(_ a: Fe, _ b: Fe) -> Fe {
        var (r, carry) = rawAdd(a, b)
        while carry { (r, carry) = addSmall(r, 38) }
        return normalize(r)
    }

    static func sub(_ a: Fe, _ b: Fe) -> Fe {
        let (r, borrow) = rawSub(normalize(a), normalize(b))
        return borrow ? rawAdd(r, p).0 : r
    }

    static func mul(_ a: Fe, _ b: Fe) -> Fe {
        var r = [UInt64](repeating: 0, count: 8)
        for i in 0..<4 {
            var carry: UInt64 = 0
            for j in 0..<4 {
                let (h, l) = a[i].multipliedFullWidth(by: b[j])
                let (s1, o1) = r[i + j].addingReportingOverflow(l)
                let (s2, o2) = s1.addingReportingOverflow(carry)
                r[i + j] = s2
                carry = h &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
            }
            r[i + 4] = carry
        }
        var t = Array(r[0..<4]), carry: UInt64 = 0
        for i in 0..<4 {
            let (h, l) = r[i + 4].multipliedFullWidth(by: 38)
            let (s1, o1) = t[i].addingReportingOverflow(l)
            let (s2, o2) = s1.addingReportingOverflow(carry)
            t[i] = s2
            carry = h &+ (o1 ? 1 : 0) &+ (o2 ? 1 : 0)
        }
        var (u, over) = addSmall(t, carry &* 38)
        while over { (u, over) = addSmall(u, 38) }
        return normalize(u)
    }

    static func pow(_ a: Fe, _ e: Fe) -> Fe {
        var result = one, base = a
        for i in 0..<4 {
            var w = e[i]
            for _ in 0..<64 {
                if w & 1 == 1 { result = mul(result, base) }
                base = mul(base, base)
                w >>= 1
            }
        }
        return result
    }

    static func from(_ bytes: [UInt8]) -> Fe {
        var b = bytes
        b[31] &= 0x7F
        var r = zero
        for i in 0..<4 { for j in 0..<8 { r[i] |= UInt64(b[i * 8 + j]) << (8 * UInt64(j)) } }
        return normalize(r)
    }

    static func isOnCurve(_ bytes: [UInt8]) -> Bool {
        guard bytes.count == 32 else { return false }
        let y = from(bytes), yy = mul(y, y)
        let u = sub(yy, one), v = add(mul(d, yy), one)
        let v3 = mul(mul(v, v), v), v7 = mul(mul(v3, v3), v)
        let exp: Fe = [0xFFFF_FFFF_FFFF_FFFD, .max, .max, 0x0FFF_FFFF_FFFF_FFFF]
        let x = mul(mul(u, v3), pow(mul(u, v7), exp))
        let vxx = mul(v, mul(x, x))
        return vxx == normalize(u) || vxx == sub(zero, u)
    }
}

public struct AccountMeta: Sendable, Equatable {
    public let key: PublicKey
    public let signer: Bool
    public let writable: Bool
    public init(_ key: PublicKey, signer: Bool = false, writable: Bool = false) { self.key = key; self.signer = signer; self.writable = writable }
}

public struct Instruction: Sendable, Equatable {
    public let program: PublicKey
    public let accounts: [AccountMeta]
    public let data: [UInt8]
    public init(program: PublicKey, accounts: [AccountMeta], data: [UInt8]) { self.program = program; self.accounts = accounts; self.data = data }
}

enum Bytes {
    static func u16(_ v: UInt16) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
    static func u32(_ v: UInt32) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }
    static func u64(_ v: UInt64) -> [UInt8] { withUnsafeBytes(of: v.littleEndian, Array.init) }

    static func compact(_ n: Int) -> [UInt8] {
        var v = n, out: [UInt8] = []
        repeat {
            var b = UInt8(v & 0x7F)
            v >>= 7
            if v > 0 { b |= 0x80 }
            out.append(b)
        } while v > 0
        return out
    }

    static func readU64(_ d: [UInt8], _ o: Int) -> UInt64 { (0..<8).reduce(0) { $0 | UInt64(d[o + $1]) << (8 * UInt64($1)) } }
    static func readI64(_ d: [UInt8], _ o: Int) -> Int64 { Int64(bitPattern: readU64(d, o)) }
    static func readU16(_ d: [UInt8], _ o: Int) -> UInt16 { UInt16(d[o]) | UInt16(d[o + 1]) << 8 }

    static func fixed80(_ d: [UInt8], _ o: Int) -> Double {
        let lo = readU64(d, o), hi = Int64(bitPattern: readU64(d, o + 8))
        return (Double(hi) * 18_446_744_073_709_551_616 + Double(lo)) / 281_474_976_710_656
    }
}

public enum TransactionError: Error, Equatable { case tooLarge(Int), noPayer, badSignature, scope }

public struct LegacyMessage: Sendable, Equatable {
    public let keys: [AccountMeta]
    public let header: [UInt8]
    public let serialized: [UInt8]

    public init(payer: PublicKey, instructions: [Instruction], blockhash: PublicKey) {
        var order: [PublicKey] = [payer], flags: [PublicKey: (signer: Bool, writable: Bool)] = [payer: (true, true)]
        func note(_ m: AccountMeta) {
            if let f = flags[m.key] { flags[m.key] = (f.signer || m.signer, f.writable || m.writable) } else { order.append(m.key); flags[m.key] = (m.signer, m.writable) }
        }
        for ix in instructions {
            ix.accounts.forEach(note)
            note(AccountMeta(ix.program))
        }
        let rank: (PublicKey) -> Int = { k in
            let f = flags[k]!
            return k == payer ? 0 : f.signer ? (f.writable ? 1 : 2) : (f.writable ? 3 : 4)
        }
        let sorted = order.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
        keys = sorted.map { AccountMeta($0, signer: flags[$0]!.signer, writable: flags[$0]!.writable) }
        let signers = keys.filter(\.signer)
        header = [UInt8(signers.count), UInt8(signers.filter { !$0.writable }.count), UInt8(keys.filter { !$0.signer && !$0.writable }.count)]
        let index = Dictionary(uniqueKeysWithValues: keys.enumerated().map { ($1.key, UInt8($0)) })
        var out = header + Bytes.compact(keys.count)
        keys.forEach { out += $0.key.bytes }
        out += blockhash.bytes + Bytes.compact(instructions.count)
        for ix in instructions {
            out.append(index[ix.program]!)
            out += Bytes.compact(ix.accounts.count) + ix.accounts.map { index[$0.key]! }
            out += Bytes.compact(ix.data.count) + ix.data
        }
        serialized = out
    }

    public var signerCount: Int { Int(header[0]) }

    public func transaction(signatures: [[UInt8]]) throws -> [UInt8] {
        guard signatures.count == signerCount, signatures.allSatisfy({ $0.count == 64 }) else { throw TransactionError.badSignature }
        let tx = Bytes.compact(signatures.count) + signatures.flatMap { $0 } + serialized
        guard tx.count <= 1232 else { throw TransactionError.tooLarge(tx.count) }
        return tx
    }

    public var unsigned: [UInt8] { (try? transaction(signatures: Array(repeating: [UInt8](repeating: 0, count: 64), count: signerCount))) ?? [] }
}

public enum SwapDirection: UInt8, Sendable, CaseIterable { case usdcToYes, usdcToNo, yesToUsdc, noToUsdc, yesToNo, noToYes }

public enum PredictProgram {
    // Pinned on purpose: a tampered config must never point trades at another program.
    public static let id = PublicKey.known("GV1FMGHRYBjQLaghE5fnGuYCuCcpdt3GD5xEX3TwN16y")
    public static let dao = PublicKey.known("4qXyczAr5DuBVaHUwmZT5Xt6hgQ6RwqBYcFGtrv8QEph")
    public static let marketSize = 443
    public static let feeBps: UInt64 = 200
    public static let computeUnits: UInt32 = 850_000
    static let marketDisc: [UInt8] = [219, 190, 213, 55, 0, 227, 198, 154]
    static let swapDisc: [UInt8] = [248, 198, 158, 145, 225, 117, 135, 200]
    static let claimDisc: [UInt8] = [161, 215, 24, 59, 14, 236, 242, 221]
    static let redeemDisc: [UInt8] = [157, 102, 125, 192, 31, 48, 165, 114]

    public static func marketAddress(_ id: UInt64) -> PublicKey? { PublicKey.findProgramAddress([Array("market".utf8), Bytes.u64(id)], program: Self.id)?.0 }
    public static func yesMint(_ market: PublicKey) -> PublicKey? { PublicKey.findProgramAddress([Array("yes_mint".utf8), market.bytes], program: id)?.0 }
    public static func noMint(_ market: PublicKey) -> PublicKey? { PublicKey.findProgramAddress([Array("no_mint".utf8), market.bytes], program: id)?.0 }
    public static func vault(_ market: PublicKey) -> PublicKey? { PublicKey.findProgramAddress([Array("vault".utf8), market.bytes], program: id)?.0 }

    public static func fee(_ amount: UInt64) -> UInt64 { UInt64((Double(amount) * Double(feeBps) / 10_000).rounded(.down)) }

    public static func computeLimit(_ units: UInt32 = computeUnits) -> Instruction {
        Instruction(program: .computeBudget, accounts: [], data: [2] + Bytes.u32(units))
    }

    public static func computePrice(_ microLamports: UInt64) -> Instruction {
        Instruction(program: .computeBudget, accounts: [], data: [3] + Bytes.u64(microLamports))
    }

    public static func createATAIdempotent(payer: PublicKey, owner: PublicKey, mint: PublicKey) -> Instruction? {
        guard let ata = PublicKey.associatedTokenAddress(owner: owner, mint: mint) else { return nil }
        return Instruction(program: .associatedToken, accounts: [
            AccountMeta(payer, signer: true, writable: true), AccountMeta(ata, writable: true), AccountMeta(owner), AccountMeta(mint),
            AccountMeta(.system), AccountMeta(.token),
        ], data: [1])
    }

    public static func swap(_ m: ChainMarket, user: PublicKey, direction: SwapDirection, amountIn: UInt64, minOutput: UInt64) -> Instruction? {
        guard let uc = PublicKey.associatedTokenAddress(owner: user, mint: m.collateralMint),
              let uy = PublicKey.associatedTokenAddress(owner: user, mint: m.yesMint),
              let un = PublicKey.associatedTokenAddress(owner: user, mint: m.noMint),
              let dao = PublicKey.associatedTokenAddress(owner: dao, mint: m.collateralMint),
              let creator = PublicKey.associatedTokenAddress(owner: m.authority, mint: m.collateralMint) else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(user, signer: true, writable: true), AccountMeta(m.address, writable: true), AccountMeta(m.collateralMint),
            AccountMeta(m.yesMint, writable: true), AccountMeta(m.noMint, writable: true), AccountMeta(m.vault, writable: true),
            AccountMeta(uc, writable: true), AccountMeta(uy, writable: true), AccountMeta(un, writable: true), AccountMeta(dao, writable: true),
            user == m.authority ? AccountMeta(id) : AccountMeta(creator, writable: true), AccountMeta(.token),
        ], data: swapDisc + [direction.rawValue] + Bytes.u64(amountIn) + Bytes.u64(minOutput))
    }

    static func settle(_ disc: [UInt8], _ m: ChainMarket, user: PublicKey, amount: UInt64) -> Instruction? {
        guard let uc = PublicKey.associatedTokenAddress(owner: user, mint: m.collateralMint),
              let uy = PublicKey.associatedTokenAddress(owner: user, mint: m.yesMint),
              let un = PublicKey.associatedTokenAddress(owner: user, mint: m.noMint) else { return nil }
        return Instruction(program: id, accounts: [
            AccountMeta(user, signer: true, writable: true), AccountMeta(m.address), AccountMeta(m.collateralMint),
            AccountMeta(m.yesMint, writable: true), AccountMeta(m.noMint, writable: true), AccountMeta(m.vault, writable: true),
            AccountMeta(uy, writable: true), AccountMeta(un, writable: true), AccountMeta(uc, writable: true), AccountMeta(.token),
        ], data: disc + Bytes.u64(amount))
    }

    public static func claimWinnings(_ m: ChainMarket, user: PublicKey, amount: UInt64) -> Instruction? { settle(claimDisc, m, user: user, amount: amount) }
    public static func redeemPair(_ m: ChainMarket, user: PublicKey, amount: UInt64) -> Instruction? { settle(redeemDisc, m, user: user, amount: amount) }
}

public struct ChainMarket: Sendable, Equatable, Identifiable {
    public let address: PublicKey
    public let authority: PublicKey
    public let marketID: UInt64
    public let collateralMint: PublicKey
    public let yesMint: PublicKey
    public let noMint: PublicKey
    public let vault: PublicKey
    public let startTS: Int64
    public let endTS: Int64
    public let lZero: Double
    public let reserveYes: Double
    public let reserveNo: Double
    public let lastAccrualTS: Int64
    public let totalLPShares: Double
    public let resolved: Bool
    public let winningSide: UInt8
    public let name: String
    public let initialPriceBps: UInt16
    public var id: String { address.base58 }

    public init(address: PublicKey, authority: PublicKey, marketID: UInt64, collateralMint: PublicKey, startTS: Int64, endTS: Int64, lZero: Double,
                reserveYes: Double, reserveNo: Double, lastAccrualTS: Int64, totalLPShares: Double, resolved: Bool, winningSide: UInt8, name: String, initialPriceBps: UInt16 = 0) {
        self.address = address
        self.authority = authority
        self.marketID = marketID
        self.collateralMint = collateralMint
        yesMint = PredictProgram.yesMint(address) ?? address
        noMint = PredictProgram.noMint(address) ?? address
        vault = PredictProgram.vault(address) ?? address
        self.startTS = startTS
        self.endTS = endTS
        self.lZero = lZero
        self.reserveYes = reserveYes
        self.reserveNo = reserveNo
        self.lastAccrualTS = lastAccrualTS
        self.totalLPShares = totalLPShares
        self.resolved = resolved
        self.winningSide = winningSide
        self.name = name
        self.initialPriceBps = initialPriceBps
    }

    public init?(address: PublicKey, data d: [UInt8]) {
        guard d.count >= PredictProgram.marketSize, Array(d[0..<8]) == PredictProgram.marketDisc else { return nil }
        let key = { (o: Int) in PublicKey(Array(d[o..<o + 32]))! }
        self.address = address
        authority = key(8)
        marketID = Bytes.readU64(d, 40)
        collateralMint = key(48)
        yesMint = key(80)
        noMint = key(112)
        vault = key(144)
        startTS = Bytes.readI64(d, 176)
        endTS = Bytes.readI64(d, 184)
        lZero = Bytes.fixed80(d, 192)
        reserveYes = Bytes.fixed80(d, 208)
        reserveNo = Bytes.fixed80(d, 224)
        lastAccrualTS = Bytes.readI64(d, 240)
        totalLPShares = Bytes.fixed80(d, 296)
        resolved = d[312] != 0
        winningSide = d[313]
        let raw = Array(d[315..<379])
        name = String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        initialPriceBps = Bytes.readU16(d, 379)
    }

    public var winner: Outcome? { winningSide == 1 ? .yes : winningSide == 2 ? .no : nil }
    public func open(at now: Int64) -> Bool { !resolved && lZero > 0 && endTS > now }
    public func L(at now: Int64) -> Double { PMAMM.dynamicL(lZero, timeLeft: Double(endTS - now)) }

    public func reserves(at now: Int64) -> (x: Double, y: Double) {
        let t = min(now, endTS)
        guard totalLPShares > 0, lZero > 0, t > lastAccrualTS, endTS - t > 0 else { return (reserveYes, reserveNo) }
        let lOld = PMAMM.dynamicL(lZero, timeLeft: Double(endTS - lastAccrualTS))
        let p = min(0.9999, max(0.0001, PMAMM.price(x: reserveYes, y: reserveNo, L: lOld)))
        return PMAMM.reserves(price: p, L: L(at: t))
    }

    public func price(at now: Int64) -> Double {
        let r = reserves(at: now)
        return PMAMM.price(x: r.x, y: r.y, L: L(at: now))
    }
}

public struct PredictQuote: Sendable, Equatable {
    public let direction: SwapDirection
    public let amountIn: UInt64
    public let fee: UInt64
    public let output: UInt64
    public let minOutput: UInt64
    public let priceBefore: Double
    public let priceAfter: Double
    public var impact: Double { priceAfter - priceBefore }
    public var averagePrice: Double { output > 0 ? Double(amountIn) / Double(output) : priceBefore }
}

public enum PredictQuoter {
    public static let defaultSlippage = 0.01

    public static func quote(_ m: ChainMarket, _ direction: SwapDirection, amountIn: UInt64, at now: Int64, slippage: Double = defaultSlippage) -> PredictQuote? {
        guard m.open(at: now), amountIn > 0 else { return nil }
        let L = m.L(at: now), r = m.reserves(at: now), yes = PMAMM.price(x: r.x, y: r.y, L: L)
        let usdcIn = direction == .usdcToYes || direction == .usdcToNo
        let feeIn = usdcIn ? PredictProgram.fee(amountIn) : 0
        let net = Double(amountIn - feeIn)
        let out: Double, after: Double, before: Double
        switch direction {
        case .usdcToYes, .usdcToNo:
            let side: Outcome = direction == .usdcToYes ? .yes : .no
            let t = PMAMM.buy(side, cost: net, x: r.x, y: r.y, L: L)
            (out, before, after) = (t.shares, t.priceBefore, t.priceAfter)
        case .yesToUsdc, .noToUsdc:
            let s = direction == .yesToUsdc ? -1.0 : 1.0
            let z = min(5.9, max(-5.9, ((r.y - r.x) + s * net) / L)), y2 = L * (z * PMAMM.Phi(z) + PMAMM.phi(z)), x2 = y2 - L * z
            out = direction == .yesToUsdc ? r.y - y2 : r.x - x2
            before = direction == .yesToUsdc ? yes : 1 - yes
            after = direction == .yesToUsdc ? PMAMM.Phi(z) : 1 - PMAMM.Phi(z)
        case .yesToNo, .noToYes:
            let t = PMAMM.buy(direction == .noToYes ? .yes : .no, cost: net, x: r.x, y: r.y, L: L)
            out = t.shares - net
            (before, after) = (t.priceBefore, t.priceAfter)
        }
        guard out > 0 else { return nil }
        var output = UInt64(out.rounded(.down))
        var fee = feeIn
        if direction == .yesToUsdc || direction == .noToUsdc { let f = PredictProgram.fee(output); fee = f; output -= f }
        let minOutput = UInt64((Double(output) * (1 - slippage)).rounded(.down))
        return PredictQuote(direction: direction, amountIn: amountIn, fee: fee, output: output, minOutput: minOutput, priceBefore: before, priceAfter: after)
    }
}

public enum PredictConfigError: Error, Equatable { case invalid, unavailable }

public struct PredictConfig: Codable, Sendable, Equatable {
    public let network: String
    public let program: String
    public let feeWallet: String
    public let feeBps: Int

    enum CodingKeys: String, CodingKey { case network, program, feeWallet = "fee_wallet", feeBps = "fee_bps" }

    public init(network: String, program: String, feeWallet: String, feeBps: Int) {
        self.network = network; self.program = program; self.feeWallet = feeWallet; self.feeBps = feeBps
    }

    public var isValid: Bool { program == PredictProgram.id.base58 && PublicKey(base58: feeWallet) != nil && (0...100).contains(feeBps) && !network.isEmpty }
    public var wallet: PublicKey? { PublicKey(base58: feeWallet) }

    public static func parse(_ d: Data, network: String) throws -> PredictConfig {
        guard let c = try? JSONDecoder().decode(PredictConfig.self, from: d), c.network == network, c.isValid else { throw PredictConfigError.invalid }
        return c
    }

    public static func resolve(fetched: PredictConfig?, lastGood: PredictConfig?, network: String) throws -> PredictConfig {
        if let f = fetched, f.network == network, f.isValid { return f }
        if let g = lastGood, g.network == network, g.isValid { return g }
        throw PredictConfigError.unavailable
    }
}

public struct PredictConfigStore: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }
    public static func key(_ network: String) -> String { "predict-config:" + network }
    var defaults: UserDefaults? { suite.isEmpty ? .standard : UserDefaults(suiteName: suite) }

    public func load(_ network: String) -> PredictConfig? {
        guard let d = defaults?.data(forKey: Self.key(network)), let c = try? JSONDecoder().decode(PredictConfig.self, from: d), c.network == network, c.isValid else { return nil }
        return c
    }

    public func save(_ c: PredictConfig) {
        guard c.isValid, let d = try? JSONEncoder().encode(c) else { return }
        defaults?.set(d, forKey: Self.key(c.network))
    }
}

public struct PredictEndpoint: Sendable {
    public let base: URL
    let session: URLSession

    let local: Bool

    public init?(_ raw: String, session: URLSession = .shared, allowLocal: Bool = false) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: s), u.host?.isEmpty == false, u.query == nil else { return nil }
        let loopback = allowLocal && u.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1"].contains(u.host ?? "")
        guard u.scheme?.lowercased() == "https" || loopback else { return nil }
        base = u
        local = loopback
        self.session = session
    }

    public func rpc(_ network: String) -> SolanaRPC? {
        SolanaRPC(base.appendingPathComponent(network).absoluteString, network: network, session: session, allowLocal: local)
    }

    public func config(_ network: String, store: PredictConfigStore) async throws -> PredictConfig {
        var fetched: PredictConfig?
        var c = URLComponents(url: base.appendingPathComponent("v1/config"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "network", value: network)]
        if let u = c?.url,
           let (d, resp) = try? await session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)),
           (resp as? HTTPURLResponse)?.statusCode == 200 {
            fetched = try? PredictConfig.parse(d, network: network)
        }
        if let f = fetched { store.save(f) }
        return try PredictConfig.resolve(fetched: fetched, lastGood: store.load(network), network: network)
    }
}

public enum PredictFee {
    public static func app(direction: SwapDirection, amountIn: UInt64, minOutput: UInt64, bps: Int, own: Bool) -> UInt64 {
        guard !own, bps > 0 else { return 0 }
        let base: UInt64
        switch direction {
        case .usdcToYes, .usdcToNo: base = amountIn
        case .yesToUsdc, .noToUsdc: base = minOutput
        case .yesToNo, .noToYes: base = 0
        }
        let (h, l) = base.multipliedFullWidth(by: UInt64(bps))
        return (h == 0 ? l : .max) / 10_000
    }

    public static func transfer(from owner: PublicKey, to wallet: PublicKey, mint: PublicKey, amount: UInt64, decimals: UInt8) -> Instruction? {
        guard let src = PublicKey.associatedTokenAddress(owner: owner, mint: mint), let dst = PublicKey.associatedTokenAddress(owner: wallet, mint: mint) else { return nil }
        return Instruction(program: .token, accounts: [AccountMeta(src, writable: true), AccountMeta(mint), AccountMeta(dst, writable: true), AccountMeta(owner, signer: true)],
                           data: [12] + Bytes.u64(amount) + [decimals])
    }
}

public struct PredictReview: Sendable, Equatable {
    public let side: Outcome
    public let buying: Bool
    public let usdcIn: UInt64
    public let minSharesOut: UInt64
    public let minUSDCOut: UInt64
    public let pmFee: UInt64
    public let appFee: UInt64
    public let appFeeSkipped: Bool
    public let network: String
    public let market: String
    public let marketName: String
    public let program: String
}

public struct PredictTrade: Sendable, Equatable {
    public let scope: Scope
    public let market: ChainMarket
    public let quote: PredictQuote
    public let payer: PublicKey
    public let message: LegacyMessage
    public let appFee: UInt64
    public let appFeeSkipped: Bool

    public static func build(scope: Scope, market m: ChainMarket, quote q: PredictQuote, blockhash: PublicKey, network: String, config: PredictConfig,
                             feeAccountExists: Bool, decimals: UInt8 = 6, priorityMicroLamports: UInt64 = 0) throws -> PredictTrade {
        guard PredictNetwork.chain(scope) == network, config.network == network, config.isValid, let payer = PublicKey(base58: scope.address), let wallet = config.wallet else { throw TransactionError.scope }
        guard let ay = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: m.yesMint),
              let an = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: m.noMint),
              let swap = PredictProgram.swap(m, user: payer, direction: q.direction, amountIn: q.amountIn, minOutput: q.minOutput) else { throw TransactionError.noPayer }
        let due = PredictFee.app(direction: q.direction, amountIn: q.amountIn, minOutput: q.minOutput, bps: config.feeBps, own: m.authority == wallet)
        let fee = feeAccountExists ? due : 0
        var ixs = [PredictProgram.computeLimit()]
        if priorityMicroLamports > 0 { ixs.append(PredictProgram.computePrice(priorityMicroLamports)) }
        if q.direction == .yesToUsdc || q.direction == .noToUsdc {
            guard let ac = PredictProgram.createATAIdempotent(payer: payer, owner: payer, mint: m.collateralMint) else { throw TransactionError.noPayer }
            ixs.append(ac)
        }
        ixs += [ay, an, swap]
        if fee > 0 {
            guard let t = PredictFee.transfer(from: payer, to: wallet, mint: m.collateralMint, amount: fee, decimals: decimals) else { throw TransactionError.noPayer }
            ixs.append(t)
        }
        let msg = LegacyMessage(payer: payer, instructions: ixs, blockhash: blockhash)
        _ = try msg.transaction(signatures: [[UInt8](repeating: 0, count: 64)])
        return PredictTrade(scope: scope, market: m, quote: q, payer: payer, message: msg, appFee: fee, appFeeSkipped: due > 0 && !feeAccountExists)
    }

    public var review: PredictReview {
        let d = quote.direction, buying = d == .usdcToYes || d == .usdcToNo
        let side: Outcome = d == .usdcToYes || d == .yesToUsdc || d == .noToYes ? .yes : .no
        return PredictReview(side: side, buying: buying, usdcIn: buying ? quote.amountIn : 0, minSharesOut: buying ? quote.minOutput : 0,
                             minUSDCOut: buying ? 0 : quote.minOutput, pmFee: quote.fee, appFee: appFee, appFeeSkipped: appFeeSkipped,
                             network: PredictNetwork.chain(scope) ?? scope.network, market: market.address.base58, marketName: market.name, program: PredictProgram.id.base58)
    }

    public func assertScope(_ current: Scope?, network: String) throws {
        guard let current, current == scope, PredictNetwork.chain(scope) == network, payer.base58 == current.address else { throw TransactionError.scope }
    }
}

public struct PredictHolding: Sendable, Equatable {
    public let market: PublicKey
    public let yes: UInt64
    public let no: UInt64
    public init(market: PublicKey, yes: UInt64, no: UInt64) { self.market = market; self.yes = yes; self.no = no }
}

public struct PredictWallet: Sendable, Equatable {
    public let scope: Scope
    public let sol: UInt64
    public let collateral: UInt64
    public let holdings: [PredictHolding]
}

public enum TokenAccount {
    public static func amount(_ data: [UInt8]?) -> UInt64 {
        guard let d = data, d.count >= 72 else { return 0 }
        return Bytes.readU64(d, 64)
    }
}

public extension SolanaRPC {
    func accounts(_ keys: [PublicKey]) async throws -> [[UInt8]?] {
        var out: [[UInt8]?] = []
        for chunk in stride(from: 0, to: keys.count, by: 100).map({ Array(keys[$0..<min($0 + 100, keys.count)]) }) {
            let r = try await call("getMultipleAccounts", [chunk.map(\.base58), ["encoding": "base64", "commitment": "confirmed"]]) as? [String: Any]
            guard let v = r?["value"] as? [Any] else { throw SolanaRPCError.badResponse }
            out += v.map { a in ((a as? [String: Any])?["data"] as? [Any])?.first.flatMap { $0 as? String }.flatMap { Data(base64Encoded: $0) }.map(Array.init) }
        }
        return out
    }

    func predictMarkets(program: PublicKey = PredictProgram.id) async throws -> [ChainMarket] {
        let r = try await call("getProgramAccounts", [program.base58, ["encoding": "base64", "commitment": "confirmed", "filters": [["dataSize": PredictProgram.marketSize]]]])
        guard let list = r as? [[String: Any]] else { throw SolanaRPCError.badResponse }
        return list.compactMap { e in
            guard let k = (e["pubkey"] as? String).flatMap({ PublicKey(base58: $0) }),
                  let b = ((e["account"] as? [String: Any])?["data"] as? [Any])?.first as? String, let d = Data(base64Encoded: b) else { return nil }
            return ChainMarket(address: k, data: Array(d))
        }
    }

    func predictWallet(scope: Scope, markets: [ChainMarket], collateralMint: PublicKey) async throws -> PredictWallet {
        guard let owner = PublicKey(base58: scope.address), let usdc = PublicKey.associatedTokenAddress(owner: owner, mint: collateralMint) else { throw TransactionError.scope }
        var keys = [usdc]
        for m in markets {
            guard let y = PublicKey.associatedTokenAddress(owner: owner, mint: m.yesMint), let n = PublicKey.associatedTokenAddress(owner: owner, mint: m.noMint) else { throw TransactionError.scope }
            keys += [y, n]
        }
        let data = try await accounts(keys)
        let sol = try await balance(scope.address)
        let holdings = markets.enumerated().map { i, m in PredictHolding(market: m.address, yes: TokenAccount.amount(data[1 + 2 * i]), no: TokenAccount.amount(data[2 + 2 * i])) }
        return PredictWallet(scope: scope, sol: sol, collateral: TokenAccount.amount(data[0]), holdings: holdings.filter { $0.yes > 0 || $0.no > 0 })
    }

    func simulate(_ tx: [UInt8]) async throws -> (error: String?, units: UInt64?, logs: [String]) {
        let r = try await call("simulateTransaction", [Data(tx).base64EncodedString(), ["encoding": "base64", "sigVerify": false, "replaceRecentBlockhash": true, "commitment": "confirmed"]]) as? [String: Any]
        guard let v = r?["value"] as? [String: Any] else { throw SolanaRPCError.badResponse }
        let err = v["err"].flatMap { $0 is NSNull ? nil : String(describing: $0) }
        return (err, (v["unitsConsumed"] as? NSNumber)?.uint64Value, v["logs"] as? [String] ?? [])
    }

    func send(_ tx: [UInt8]) async throws -> String {
        guard let s = try await call("sendTransaction", [Data(tx).base64EncodedString(), ["encoding": "base64", "preflightCommitment": "confirmed", "maxRetries": 3]]) as? String else { throw SolanaRPCError.badResponse }
        return s
    }

    func status(_ signature: String) async throws -> String? {
        let r = try await call("getSignatureStatuses", [[signature], ["searchTransactionHistory": true]]) as? [String: Any]
        guard let v = (r?["value"] as? [Any])?.first as? [String: Any] else { return nil }
        if let e = v["err"], !(e is NSNull) { return "failed" }
        return v["confirmationStatus"] as? String
    }
}
