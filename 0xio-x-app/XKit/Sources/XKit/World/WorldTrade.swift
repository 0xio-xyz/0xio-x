import CryptoKit
import Foundation

public struct WorldTradeConfig: Sendable, Equatable {
    public let program: PublicKey
    public let settlementMint: PublicKey
    public let router: PublicKey
    public let lander: PublicKey
    public let feeScale: Int
    public let feeAccount: PublicKey?
}

public enum WorldTradeError: Error, Sendable, Equatable {
    case unavailable, badOrder, badTransaction, tooLarge, wrongPayer, signers, table, program(String), instruction, accounts, mismatch, fee, networkFee
}

public enum WorldMints {
    public static let usdc = PublicKey.known("EPjFWdd5AufqSSqeM2qN1xzybapC8G4wEGGkZwyTDt1v")
}

public struct V0Transaction: Sendable, Equatable {
    public struct Instruction: Sendable, Equatable {
        public let program: Int
        public let accounts: [Int]
        public let data: [UInt8]
    }

    public struct Lookup: Sendable, Equatable {
        public let table: PublicKey
        public let writable: [Int]
        public let readonly: [Int]
    }

    public static let maxBytes = 1232

    public let bytes: [UInt8]
    public let signatureCount: Int
    public let message: [UInt8]
    public let header: [UInt8]
    public let keys: [PublicKey]
    public let instructions: [Instruction]
    public let lookups: [Lookup]

    public init(_ tx: [UInt8]) throws {
        guard tx.count <= Self.maxBytes else { throw WorldTradeError.tooLarge }
        var o = 0
        let sigs = try SwapTransaction.compact(tx, &o)
        guard (1...8).contains(sigs), tx.count > o + 64 * sigs + 4 else { throw WorldTradeError.badTransaction }
        o += 64 * sigs
        let m = Array(tx[o...])
        guard m[0] == 0x80 else { throw WorldTradeError.badTransaction }
        var p = 4
        let n = try SwapTransaction.compact(m, &p)
        guard n >= Int(m[1]), m.count >= p + 32 * n + 32 else { throw WorldTradeError.badTransaction }
        let keys = (0..<n).map { PublicKey(Array(m[p + 32 * $0..<p + 32 * $0 + 32]))! }
        p += 32 * n + 32
        var ixs: [Instruction] = []
        for _ in 0..<(try SwapTransaction.compact(m, &p)) {
            guard p < m.count else { throw WorldTradeError.badTransaction }
            let prog = Int(m[p]); p += 1
            let na = try SwapTransaction.compact(m, &p)
            guard p + na <= m.count else { throw WorldTradeError.badTransaction }
            let acc = m[p..<p + na].map(Int.init); p += na
            let dl = try SwapTransaction.compact(m, &p)
            guard p + dl <= m.count, prog < n else { throw WorldTradeError.badTransaction }
            ixs.append(Instruction(program: prog, accounts: acc, data: Array(m[p..<p + dl]))); p += dl
        }
        var lookups: [Lookup] = []
        for _ in 0..<(try SwapTransaction.compact(m, &p)) {
            guard p + 32 <= m.count else { throw WorldTradeError.badTransaction }
            let table = PublicKey(Array(m[p..<p + 32]))!; p += 32
            var lists: [[Int]] = []
            for _ in 0..<2 {
                let c = try SwapTransaction.compact(m, &p)
                guard p + c <= m.count else { throw WorldTradeError.badTransaction }
                lists.append(m[p..<p + c].map(Int.init)); p += c
            }
            lookups.append(Lookup(table: table, writable: lists[0], readonly: lists[1]))
        }
        guard p == m.count else { throw WorldTradeError.badTransaction }
        let total = n + lookups.reduce(0) { $0 + $1.writable.count + $1.readonly.count }
        guard total <= 256, ixs.allSatisfy({ $0.accounts.allSatisfy { $0 < total } }) else { throw WorldTradeError.badTransaction }
        bytes = tx; signatureCount = sigs; message = m; header = Array(m[1..<4]); self.keys = keys; instructions = ixs; self.lookups = lookups
    }

    public var payer: PublicKey { keys[0] }
    public var signers: [PublicKey] { Array(keys.prefix(Int(header[0]))) }
    public var tables: [PublicKey] { lookups.map(\.table) }
    var signatureBytes: [UInt8] { Array(bytes[(bytes.count - message.count - 64 * signatureCount)..<(bytes.count - message.count)]) }
    public var unsigned: Bool { signatureBytes.allSatisfy { $0 == 0 } }

    public func resolve(_ tables: [PublicKey: [PublicKey]]) throws -> [PublicKey] {
        var w: [PublicKey] = [], r: [PublicKey] = []
        for l in lookups {
            guard let list = tables[l.table] else { throw WorldTradeError.table }
            for i in l.writable { guard i < list.count else { throw WorldTradeError.table }; w.append(list[i]) }
            for i in l.readonly { guard i < list.count else { throw WorldTradeError.table }; r.append(list[i]) }
        }
        return keys + w + r
    }

    public func writable(_ i: Int) -> Bool {
        let n = keys.count, signed = Int(header[0])
        if i < signed { return i < signed - Int(header[1]) }
        if i < n { return i < n - Int(header[2]) }
        return i - n < lookups.reduce(0) { $0 + $1.writable.count }
    }

    public static func signature(_ tx: [UInt8]) -> String? { tx.count > 65 ? Base58.encode(Array(tx[1..<65])) : nil }

    // The wallet may fill slot 0 only: same message, same length, Lander's slot still empty.
    public func signed(_ out: [UInt8], by user: PublicKey) throws -> [UInt8] {
        let pre = bytes.count - message.count - 64 * signatureCount
        guard pre == 1, out.count == bytes.count, out[0] == bytes[0], Array(out[(bytes.count - message.count)...]) == message, payer == user,
              out[65..<(bytes.count - message.count)].allSatisfy({ $0 == 0 }),
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: user.bytes),
              key.isValidSignature(Data(out[1..<65]), for: Data(message)) else { throw TransactionError.badSignature }
        return out
    }
}

public enum LookupTable {
    public static let program = PublicKey.known("AddressLookupTab1e1111111111111111111111111")

    public static func addresses(owner: String?, data d: [UInt8]) throws -> [PublicKey] {
        guard owner == program.base58, d.count >= 56, (d.count - 56) % 32 == 0, Bytes.readU32(d, 0) == 1, Bytes.readU64(d, 4) == .max else { throw WorldTradeError.table }
        return stride(from: 56, to: d.count, by: 32).map { PublicKey(Array(d[$0..<$0 + 32]))! }
    }
}

public struct WorldOrderRequest: Sendable, Equatable {
    public let user: PublicKey
    public let input: PublicKey
    public let output: PublicKey
    public let amount: UInt64
    public let slippageBps: UInt16

    public init(user: PublicKey, input: PublicKey, output: PublicKey, amount: UInt64, slippageBps: UInt16) {
        self.user = user; self.input = input; self.output = output; self.amount = amount; self.slippageBps = slippageBps
    }

    public func url(_ base: URL) -> URL? {
        var c = URLComponents(url: base.appendingPathComponent("v1/world/order"), resolvingAgainstBaseURL: false)
        c?.queryItems = [("userPublicKey", user.base58), ("inputMint", input.base58), ("outputMint", output.base58), ("amount", String(amount)), ("slippageBps", String(slippageBps))]
            .map { URLQueryItem(name: $0.0, value: $0.1) }
        return c?.url
    }
}

public struct WorldOrder: Sendable, Equatable {
    public struct PlatformFee: Sendable, Equatable { public let amount: UInt64; public let bps: Int; public let mode: String }
    public struct AppFee: Sendable, Equatable { public let scale: Int; public let account: PublicKey }

    public let request: WorldOrderRequest
    public let market: String?
    public let inAmount: UInt64
    public let outAmount: UInt64
    public let minOut: UInt64
    public let slippageBps: UInt16
    public let platformFee: PlatformFee?
    public let appFee: AppFee?
    public let lastValidBlockHeight: UInt64
    public let venues: [String]
    public let legs: [UInt64]
    public let transaction: [UInt8]

    public static func parse(_ d: Data, request q: WorldOrderRequest) throws -> WorldOrder {
        let u = { (v: Any?) in (v as? String).flatMap { UInt64($0) } ?? (v as? NSNumber)?.uint64Value }
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any], o["inputMint"] as? String == q.input.base58, o["outputMint"] as? String == q.output.base58,
              let inA = u(o["inAmount"]), inA == q.amount, let out = u(o["outAmount"]), out > 0, let min = u(o["minOutAmount"] ?? o["otherAmountThreshold"]), min <= out, min > 0,
              (o["slippageBps"] as? NSNumber)?.intValue == Int(q.slippageBps), let lvb = u(o["lastValidBlockHeight"]),
              let s = o["transaction"] as? String, let tx = Data(base64Encoded: s), o["transactionVersion"] as? String ?? "v0" == "v0" else { throw WorldTradeError.badOrder }
        var pf: PlatformFee?
        if let f = o["platformFee"] as? [String: Any] {
            guard let a = u(f["amount"]), let b = (f["feeBps"] as? NSNumber)?.intValue, let mode = f["mode"] as? String else { throw WorldTradeError.badOrder }
            pf = PlatformFee(amount: a, bps: b, mode: mode)
        } else if !(o["platformFee"] == nil || o["platformFee"] is NSNull) { throw WorldTradeError.badOrder }
        var af: AppFee?
        if let f = o["app_fee"] as? [String: Any] {
            guard let sc = (f["scale"] as? NSNumber)?.intValue, let a = (f["account"] as? String).flatMap(PublicKey.init(base58:)) else { throw WorldTradeError.badOrder }
            af = AppFee(scale: sc, account: a)
        }
        let plan = o["routePlan"] as? [[String: Any]] ?? []
        let legs = plan.compactMap { u($0["inAmount"]) }
        guard !plan.isEmpty, legs.count == plan.count, legs.first == inA, plan.last?["outputMint"] as? String == q.output.base58 else { throw WorldTradeError.badOrder }
        let venues = plan.compactMap { $0["venue"] as? String }
        return WorldOrder(request: q, market: o["market"] as? String, inAmount: inA, outAmount: out, minOut: min, slippageBps: q.slippageBps, platformFee: pf, appFee: af,
                          lastValidBlockHeight: lvb, venues: venues.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, legs: legs, transaction: Array(tx))
    }
}

public enum WorldTradeKind: String, Sendable { case buy, sell }

public struct WorldTradeReview: Sendable, Equatable {
    public let kind: WorldTradeKind
    public let side: Outcome
    public let market: String
    public let ledger: PublicKey
    public let pay: UInt64
    public let payMint: PublicKey
    public let get: UInt64
    public let minimum: UInt64
    public let fee: UInt64
    public let computeUnits: UInt32
    public let microLamports: UInt64
    public let inAccount: PublicKey
    public let outAccount: PublicKey

    public var networkFee: UInt64 { 2 * PredictCosts.signatureFee + (UInt64(computeUnits) * microLamports + 999_999) / 1_000_000 }
    public var shares: UInt64 { kind == .buy ? get : pay }
    public var cash: UInt64 { kind == .buy ? pay : get }
    public var averagePrice: Double { shares == 0 ? 0 : Double(cash) / Double(shares) }
    public var worstPrice: Double {
        kind == .buy ? (minimum == 0 ? 1 : Double(pay) / Double(minimum)) : (pay == 0 ? 0 : Double(minimum) / Double(pay))
    }
}

public enum WorldTrade {
    static let routeIx: [UInt8] = [0xF8, 0xC6, 0x9E, 0x91, 0xE1, 0x75, 0x87, 0xC8]
    static let tail = 25
    public static let maxPriorityLamports: UInt64 = 5_000_000

    public static func minimum(_ out: UInt64, slippageBps: UInt16) -> UInt64 {
        let (h, l) = out.multipliedFullWidth(by: UInt64(10_000 - min(10_000, Int(slippageBps))))
        let (q, r) = UInt64(10_000).dividingFullWidth((h, l))
        return q + (r > 0 ? 1 : 0)
    }

    // The router call is opaque, so the review is built from what can be proven: who signs, which programs run, which of the
    // wallet's accounts are touched, and the amounts, slippage and fee scale the router reads from the tail of its data.
    public static func review(_ tx: V0Transaction, tables: [PublicKey: [PublicKey]], order: WorldOrder, market: WorldMarket, side: Outcome, kind: WorldTradeKind,
                              config c: WorldTradeConfig, inProgram: PublicKey, outProgram: PublicKey) throws -> WorldTradeReview {
        let q = order.request, user = q.user
        guard tx.bytes == order.transaction else { throw WorldTradeError.mismatch }
        guard tx.payer == user else { throw WorldTradeError.wrongPayer }
        guard tx.signatureCount == 2, tx.header[0] == 2, tx.header[1] == 1, tx.signers == [user, c.lander], tx.unsigned else { throw WorldTradeError.signers }
        guard let ledger = market.ledger(c.settlementMint.base58), let ledgerKey = PublicKey(base58: ledger.marketLedger),
              let yes = PublicKey(base58: ledger.yesMint), let no = PublicKey(base58: ledger.noMint), market.live else { throw WorldTradeError.accounts }
        let outcome = side == .yes ? yes : no
        switch kind {
        case .buy: guard q.output == outcome, q.input == c.settlementMint || q.input == WorldMints.usdc else { throw WorldTradeError.accounts }
        case .sell: guard q.input == outcome, q.output == c.settlementMint else { throw WorldTradeError.accounts }
        }

        let all = try tx.resolve(tables)
        let token2022 = SwapProgram.token2022
        guard let inAta = PublicKey.associatedTokenAddress(owner: user, mint: q.input, tokenProgram: inProgram),
              let outAta = PublicKey.associatedTokenAddress(owner: user, mint: q.output, tokenProgram: outProgram) else { throw WorldTradeError.accounts }
        let mine = Set([yes, no, c.settlementMint, WorldMints.usdc, SwapProgram.wrappedSOL].flatMap { m in [PublicKey.token, token2022].compactMap { PublicKey.associatedTokenAddress(owner: user, mint: m, tokenProgram: $0) } })
        let allowedMine = Set([inAta, outAta] + [c.settlementMint, SwapProgram.wrappedSOL].flatMap { m in [PublicKey.token, token2022].compactMap { PublicKey.associatedTokenAddress(owner: user, mint: m, tokenProgram: $0) } })
        guard all.filter({ mine.contains($0) }).allSatisfy({ allowedMine.contains($0) }) else { throw WorldTradeError.accounts }

        var units: UInt32?, price: UInt64?, route: V0Transaction.Instruction?
        for ix in tx.instructions {
            let program = tx.keys[ix.program], d = ix.data
            switch program {
            case .computeBudget:
                if d.first == 2, d.count == 5, units == nil { units = Bytes.readU32(d, 1) }
                else if d.first == 3, d.count == 9, price == nil { price = Bytes.readU64(d, 1) }
                else { throw WorldTradeError.instruction }
            case c.router:
                guard route == nil, d.count >= routeIx.count + tail, Array(d.prefix(8)) == routeIx else { throw WorldTradeError.instruction }
                route = ix
            case .associatedToken:
                guard d == [1] || d.isEmpty, ix.accounts.count >= 3, all[ix.accounts[0]] == user, all[ix.accounts[2]] == user,
                      allowedMine.contains(all[ix.accounts[1]]) else { throw WorldTradeError.instruction }
            default:
                throw WorldTradeError.program(program.base58)
            }
        }
        guard let r = route else { throw WorldTradeError.instruction }
        let accounts = r.accounts.map { all[$0] }
        guard accounts.contains(user), accounts.contains(q.input), accounts.contains(q.output), accounts.contains(ledgerKey), accounts.contains(c.program),
              let ia = r.accounts.first(where: { all[$0] == inAta }), tx.writable(ia), let oa = r.accounts.first(where: { all[$0] == outAta }), tx.writable(oa) else { throw WorldTradeError.accounts }

        let d = r.data, n = d.count
        let inA = Bytes.readU64(d, n - 25), scale = Int(Bytes.readU16(d, n - 16)), out = Bytes.readU64(d, n - 12), slip = Bytes.readU16(d, n - 4)
        guard inA == order.legs.last, out == order.outAmount, slip == q.slippageBps, order.inAmount == q.amount else { throw WorldTradeError.mismatch }
        if order.legs.count > 1 { guard d[8..<(n - 25)].firstRange(of: Bytes.u64(q.amount)) != nil else { throw WorldTradeError.mismatch } }
        let floor = minimum(out, slippageBps: slip)
        guard order.minOut + 1 >= floor, order.minOut <= floor + 1 else { throw WorldTradeError.mismatch }

        var fee: UInt64 = 0
        if let af = order.appFee {
            guard let account = c.feeAccount, af.account == account, af.scale == c.feeScale, c.feeScale > 0, scale == c.feeScale, accounts.contains(account),
                  let pf = order.platformFee, pf.bps <= c.feeScale * 10 else { throw WorldTradeError.fee }
            let base = pf.mode == "inputMint" ? order.inAmount : out + pf.amount
            guard pf.amount <= base * UInt64(pf.bps + 1) / 10_000 + 1 else { throw WorldTradeError.fee }
            fee = pf.amount
        } else {
            guard scale == 0, order.platformFee == nil, c.feeAccount.map({ !accounts.contains($0) }) ?? true else { throw WorldTradeError.fee }
        }

        let cu = units ?? 200_000, micro = price ?? 0
        guard (UInt64(cu) * micro + 999_999) / 1_000_000 <= maxPriorityLamports else { throw WorldTradeError.networkFee }
        return WorldTradeReview(kind: kind, side: side, market: market.ticker, ledger: ledgerKey, pay: order.inAmount, payMint: q.input, get: out, minimum: min(floor, order.minOut), fee: fee,
                                computeUnits: cu, microLamports: micro, inAccount: inAta, outAccount: outAta)
    }

    // Simulated balances of the two wallet accounts the review names: exactly the input leaves, at least the minimum arrives.
    public static func simulated(_ r: WorldTradeReview, before: (input: UInt64, output: UInt64), after: (input: [UInt8]?, output: [UInt8]?)) throws {
        let spent = before.input &- TokenAccount.amount(after.input)
        let got = TokenAccount.amount(after.output) &- before.output
        guard TokenAccount.amount(after.input) <= before.input, spent == r.pay, TokenAccount.amount(after.output) >= before.output, got >= r.minimum else { throw WorldTradeError.mismatch }
    }
}

public enum WorldSendError: Error, Sendable, Equatable { case rejected, unclear(String?) }

public protocol WorldTradeSource: Sendable {
    func order(_ r: WorldOrderRequest) async throws -> WorldOrder
    func tables(_ keys: [PublicKey]) async throws -> [PublicKey: [PublicKey]]
    func mint(_ mint: PublicKey) async throws -> SwapMint
    func tokenAccounts(_ keys: [PublicKey]) async throws -> [[UInt8]?]
    func lamports(_ address: PublicKey) async throws -> UInt64
    func simulate(_ tx: [UInt8], accounts: [PublicKey]) async throws -> (error: String?, accounts: [[UInt8]?])
    func send(_ tx: [UInt8]) async throws -> String
    func status(_ signature: String) async throws -> PredictTxStatus
    func blockHeight() async throws -> UInt64
}

public enum WorldWatch {
    public enum State: Sendable, Equatable { case confirmed, failed, expired, notConfirmed }

    // Polls until the chain answers or the blockhash can no longer land; a silent RPC is never read as a failure.
    public static func run(signature: String, lastValidBlockHeight: UInt64, source: some WorldTradeSource, deadline: Int64,
                           now: @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) },
                           pause: @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(1200)) }) async -> State {
        while now() <= deadline {
            await pause()
            switch (try? await source.status(signature)) ?? .unknown {
            case .confirmed: return .confirmed
            case .failed: return .failed
            case .unknown:
                guard let h = try? await source.blockHeight(), h > lastValidBlockHeight else { continue }
                await pause()
                switch (try? await source.status(signature)) ?? .unknown {
                case .confirmed: return .confirmed
                case .failed: return .failed
                case .unknown: return .expired
                }
            }
        }
        return .notConfirmed
    }
}
