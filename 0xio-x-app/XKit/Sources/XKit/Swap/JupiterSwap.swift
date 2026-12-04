import CryptoKit
import Foundation

public enum SwapProgram {
    public static let id = PublicKey.known("JUP6LkbZbjS1jKKwapdHNy74zcZ3tLUZoi5QNyVTaV4")
    public static let token2022 = PublicKey.known("TokenzQdBNbLqP5VEhdkAS6EPFLC1PHnBqCXEpPxuEb")
    public static let wrappedSOL = PublicKey.known("So11111111111111111111111111111111111111112")
    static let routeIx: [UInt8] = [229, 23, 203, 151, 122, 227, 173, 42]
    static let sharedRouteIx: [UInt8] = [193, 32, 155, 51, 65, 214, 156, 129]
}

public enum SwapError: Error, Sendable, Equatable {
    case unavailable, badQuote, badTransaction, wrongPayer, unknownProgram(String), wrongAccount, mismatch, fee, badMint, notEnough, notEnoughSOL
}

public struct SwapEndpoint: Sendable {
    public let base: URL

    public init?(_ raw: String) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let u = URL(string: s), u.scheme?.lowercased() == "https", u.host?.isEmpty == false, u.query == nil else { return nil }
        base = u
    }

    public func quoteURL(input: PublicKey, output: PublicKey, amount: UInt64, slippageBps: UInt16) -> URL? {
        var c = URLComponents(url: base.appendingPathComponent("quote"), resolvingAgainstBaseURL: false)
        c?.queryItems = [
            URLQueryItem(name: "inputMint", value: input.base58), URLQueryItem(name: "outputMint", value: output.base58),
            URLQueryItem(name: "amount", value: String(amount)), URLQueryItem(name: "slippageBps", value: String(slippageBps)),
            URLQueryItem(name: "swapMode", value: "ExactIn"), URLQueryItem(name: "asLegacyTransaction", value: "true"),
            URLQueryItem(name: "restrictIntermediateTokens", value: "true"),
        ]
        return c?.url
    }

    public var swapURL: URL { base.appendingPathComponent("swap") }

    public static func swapBody(_ q: SwapQuote, user: PublicKey) throws -> Data {
        guard let quote = try JSONSerialization.jsonObject(with: q.raw) as? [String: Any] else { throw SwapError.badQuote }
        return try JSONSerialization.data(withJSONObject: [
            "quoteResponse": quote, "userPublicKey": user.base58, "asLegacyTransaction": true, "wrapAndUnwrapSol": true, "dynamicComputeUnitLimit": true,
            "prioritizationFeeLamports": ["priorityLevelWithMaxLamports": ["maxLamports": 200_000, "priorityLevel": "medium"]],
        ])
    }

    public static func transaction(_ d: Data) throws -> [UInt8] {
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any], let s = o["swapTransaction"] as? String,
              let tx = Data(base64Encoded: s), o["transactionVersion"] as? String ?? "legacy" == "legacy" else { throw SwapError.badTransaction }
        return Array(tx)
    }
}

public struct SwapQuote: Sendable, Equatable {
    public let input: PublicKey
    public let output: PublicKey
    public let inAmount: UInt64
    public let outAmount: UInt64
    public let threshold: UInt64
    public let slippageBps: UInt16
    public let priceImpact: Double
    public let route: [String]
    public let raw: Data

    public static func parse(_ d: Data, input: PublicKey, output: PublicKey, amount: UInt64, slippageBps: UInt16) throws -> SwapQuote {
        guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              o["inputMint"] as? String == input.base58, o["outputMint"] as? String == output.base58, o["swapMode"] as? String == "ExactIn",
              let inA = (o["inAmount"] as? String).flatMap(UInt64.init), inA == amount,
              let out = (o["outAmount"] as? String).flatMap(UInt64.init), out > 0,
              let th = (o["otherAmountThreshold"] as? String).flatMap(UInt64.init), th <= out,
              (o["slippageBps"] as? NSNumber)?.intValue == Int(slippageBps), o["platformFee"] == nil || o["platformFee"] is NSNull,
              let plan = o["routePlan"] as? [[String: Any]], !plan.isEmpty else { throw SwapError.badQuote }
        let labels = plan.compactMap { ($0["swapInfo"] as? [String: Any])?["label"] as? String }
        let impact = (o["priceImpactPct"] as? String).flatMap(Double.init) ?? 0
        return SwapQuote(input: input, output: output, inAmount: inA, outAmount: out, threshold: th, slippageBps: slippageBps, priceImpact: impact,
                         route: labels.reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } }, raw: d)
    }
}

public struct SwapReview: Sendable, Equatable {
    public let input: PublicKey
    public let output: PublicKey
    public let inAmount: UInt64
    public let quotedOut: UInt64
    public let minimumOut: UInt64
    public let slippageBps: UInt16
    public let platformFeeBps: UInt8
    public let computeUnits: UInt32
    public let microLamports: UInt64
    public let signatures: Int
    public let creates: [PublicKey]
    public let wrapsLamports: UInt64
    public var networkFee: UInt64 { UInt64(signatures) * 5_000 + (UInt64(computeUnits) * microLamports + 999_999) / 1_000_000 }
}

public struct SwapTransaction: Sendable, Equatable {
    public let bytes: [UInt8]
    public let message: [UInt8]
    public let keys: [PublicKey]
    public let header: [UInt8]
    public let instructions: [(program: Int, accounts: [Int], data: [UInt8])]

    public static func == (a: Self, b: Self) -> Bool { a.bytes == b.bytes }

    static func compact(_ d: [UInt8], _ o: inout Int) throws -> Int {
        var v = 0, s = 0
        while true {
            guard o < d.count, s <= 14 else { throw SwapError.badTransaction }
            let b = d[o]; o += 1
            v |= Int(b & 0x7f) << s; s += 7
            if b < 0x80 { return v }
        }
    }

    public init(_ tx: [UInt8]) throws {
        var o = 0
        let sigs = try Self.compact(tx, &o)
        guard sigs == 1, tx.count > o + 64 + 3 else { throw SwapError.badTransaction }
        o += 64
        let m = Array(tx[o...])
        guard m[0] & 0x80 == 0 else { throw SwapError.badTransaction }
        var p = 3
        let n = try Self.compact(m, &p)
        guard n > 0, m.count >= p + 32 * n + 32 else { throw SwapError.badTransaction }
        keys = (0..<n).map { PublicKey(Array(m[p + 32 * $0..<p + 32 * $0 + 32]))! }
        p += 32 * n + 32
        let count = try Self.compact(m, &p)
        var ixs: [(Int, [Int], [UInt8])] = []
        for _ in 0..<count {
            guard p < m.count else { throw SwapError.badTransaction }
            let prog = Int(m[p]); p += 1
            let na = try Self.compact(m, &p)
            guard p + na <= m.count else { throw SwapError.badTransaction }
            let acc = m[p..<p + na].map(Int.init); p += na
            let dl = try Self.compact(m, &p)
            guard p + dl <= m.count, prog < n, acc.allSatisfy({ $0 < n }) else { throw SwapError.badTransaction }
            ixs.append((prog, acc, Array(m[p..<p + dl]))); p += dl
        }
        guard p == m.count, Int(m[0]) == 1 else { throw SwapError.badTransaction }
        bytes = tx; message = m; header = Array(m[0..<3]); instructions = ixs.map { (program: $0.0, accounts: $0.1, data: $0.2) }
    }

    public var payer: PublicKey { keys[0] }

    public func signed(_ out: [UInt8], by user: PublicKey) throws -> [UInt8] {
        let pre = bytes.count - message.count - 64
        guard out.count == bytes.count, Array(out[0..<pre]) == Array(bytes[0..<pre]), Array(out[(pre + 64)...]) == message,
              let key = try? Curve25519.Signing.PublicKey(rawRepresentation: user.bytes),
              key.isValidSignature(Data(out[pre..<pre + 64]), for: Data(message)) else { throw TransactionError.badSignature }
        return out
    }

    public static func signature(_ tx: [UInt8]) -> String? { tx.count > 65 ? Base58.encode(Array(tx[1..<65])) : nil }

    // Every instruction is checked; anything that could move funds to someone else is refused.
    public func review(user: PublicKey, quote q: SwapQuote, inProgram: PublicKey, outProgram: PublicKey) throws -> SwapReview {
        guard payer == user, header[0] == 1 else { throw SwapError.wrongPayer }
        let wsol = PublicKey.associatedTokenAddress(owner: user, mint: SwapProgram.wrappedSOL)
        let inAta = q.input == SwapProgram.wrappedSOL ? wsol : PublicKey.associatedTokenAddress(owner: user, mint: q.input, tokenProgram: inProgram)
        let outAta = q.output == SwapProgram.wrappedSOL ? wsol : PublicKey.associatedTokenAddress(owner: user, mint: q.output, tokenProgram: outProgram)
        guard let inAta, let outAta, let wsol else { throw SwapError.wrongAccount }
        var units: UInt32 = 0, price: UInt64 = 0, creates: [PublicKey] = [], wraps: UInt64 = 0, swap: SwapReview?
        func key(_ ix: (program: Int, accounts: [Int], data: [UInt8]), _ i: Int) throws -> PublicKey {
            guard i < ix.accounts.count else { throw SwapError.badTransaction }
            return keys[ix.accounts[i]]
        }
        for ix in instructions {
            let program = keys[ix.program], d = ix.data
            switch program {
            case .computeBudget:
                if d.first == 2, d.count == 5 { units = UInt32(Bytes.readU32(d, 1)) }
                else if d.first == 3, d.count == 9 { price = Bytes.readU64(d, 1) }
                else { throw SwapError.unknownProgram("compute budget") }
            case .associatedToken:
                guard d == [1] || d.isEmpty, try key(ix, 0) == user, try key(ix, 2) == user else { throw SwapError.wrongAccount }
                let ata = try key(ix, 1)
                guard ata == inAta || ata == outAta || ata == wsol else { throw SwapError.wrongAccount }
                creates.append(ata)
            case .token, SwapProgram.token2022:
                switch d.first {
                case 17: guard d.count == 1, try key(ix, 0) == wsol else { throw SwapError.wrongAccount }
                case 9: guard d.count == 1, try key(ix, 0) == wsol, try key(ix, 1) == user, try key(ix, 2) == user else { throw SwapError.wrongAccount }
                default: throw SwapError.unknownProgram("token")
                }
            case .system:
                guard d.count == 12, Bytes.readU32(d, 0) == 2, try key(ix, 0) == user, try key(ix, 1) == wsol, q.input == SwapProgram.wrappedSOL else { throw SwapError.wrongAccount }
                wraps += Bytes.readU64(d, 4)
            case SwapProgram.id:
                guard swap == nil, d.count >= 8 + 19 else { throw SwapError.badTransaction }
                let disc = Array(d.prefix(8)), t = d.count - 19
                let inA = Bytes.readU64(d, t), out = Bytes.readU64(d, t + 8), slip = Bytes.readU16(d, t + 16), fee = d[t + 18]
                if disc == SwapProgram.routeIx {
                    guard try key(ix, 1) == user, try key(ix, 2) == inAta, try key(ix, 3) == outAta, try key(ix, 5) == q.output,
                          [SwapProgram.id, outAta].contains(try key(ix, 4)) else { throw SwapError.wrongAccount }
                    guard try key(ix, 6) == SwapProgram.id else { throw SwapError.fee }
                } else if disc == SwapProgram.sharedRouteIx {
                    guard try key(ix, 2) == user, try key(ix, 3) == inAta, [SwapProgram.id, outAta].contains(try key(ix, 6)), try key(ix, 7) == q.input,
                          try key(ix, 8) == q.output else { throw SwapError.wrongAccount }
                    guard try key(ix, 9) == SwapProgram.id else { throw SwapError.fee }
                } else {
                    throw SwapError.unknownProgram("route")
                }
                guard inA == q.inAmount, out == q.outAmount, slip == q.slippageBps else { throw SwapError.mismatch }
                guard fee == 0 else { throw SwapError.fee }
                swap = SwapReview(input: q.input, output: q.output, inAmount: inA, quotedOut: out, minimumOut: out - out * UInt64(slip) / 10_000, slippageBps: slip,
                                  platformFeeBps: fee, computeUnits: 0, microLamports: 0, signatures: 1, creates: [], wrapsLamports: 0)
            default:
                throw SwapError.unknownProgram(program.base58)
            }
        }
        guard let s = swap else { throw SwapError.badTransaction }
        guard s.minimumOut >= q.threshold else { throw SwapError.mismatch }
        guard q.input != SwapProgram.wrappedSOL || wraps == 0 || wraps == q.inAmount else { throw SwapError.mismatch }
        return SwapReview(input: s.input, output: s.output, inAmount: s.inAmount, quotedOut: s.quotedOut, minimumOut: s.minimumOut, slippageBps: s.slippageBps,
                          platformFeeBps: s.platformFeeBps, computeUnits: units, microLamports: price, signatures: 1, creates: creates, wrapsLamports: wraps)
    }
}
