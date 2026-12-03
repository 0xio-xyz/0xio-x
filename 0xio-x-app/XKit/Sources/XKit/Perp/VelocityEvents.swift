import Foundation

public struct VelocityFill: Sendable, Equatable, Codable, Identifiable {
    public let id: String
    public let ts: Int64
    public let market: UInt16
    public let direction: VelocityDirection
    public let base: UInt64
    public let quote: UInt64
    public let fee: Int64
    public let pnl: Int64?
    public var price: Int64 { base > 0 ? VMath.mulDiv(Int64(clamping: quote), VMath.base, Int64(clamping: base)) : 0 }
}

public struct VelocityFunding: Sendable, Equatable, Codable {
    public let ts: Int64
    public let market: UInt16
    public let payment: Int64
}

extension VelocityDirection: Codable {}

public enum VelocityEvents {
    static let orderAction: [UInt8] = [224, 52, 67, 71, 194, 237, 109, 1]
    static let funding: [UInt8] = [8, 59, 96, 20, 137, 201, 56, 95]

    struct Reader {
        let d: [UInt8]
        var o = 8
        mutating func u8() -> UInt8? { guard o < d.count else { return nil }; defer { o += 1 }; return d[o] }
        mutating func u16() -> UInt16? { guard o + 2 <= d.count else { return nil }; defer { o += 2 }; return Bytes.readU16(d, o) }
        mutating func u32() -> UInt32? { guard o + 4 <= d.count else { return nil }; defer { o += 4 }; return Bytes.readU32(d, o) }
        mutating func u64() -> UInt64? { guard o + 8 <= d.count else { return nil }; defer { o += 8 }; return Bytes.readU64(d, o) }
        mutating func key() -> PublicKey? { guard o + 32 <= d.count else { return nil }; defer { o += 32 }; return PublicKey(Array(d[o..<o + 32])) }
        mutating func opt<T>(_ f: (inout Reader) -> T?) -> T?? {
            guard let flag = u8() else { return nil }
            return flag == 0 ? .some(nil) : f(&self).map { .some($0) }
        }
    }

    public static func payloads(_ logs: [String]) -> [[UInt8]] {
        logs.compactMap { l -> [UInt8]? in
            for p in ["Program log: ", "Program data: "] where l.hasPrefix(p) {
                if let d = Data(base64Encoded: String(l.dropFirst(p.count))), d.count >= 8 { return Array(d) }
            }
            return nil
        }
    }

    public static func fills(_ logs: [String], user: PublicKey, signature: String) -> [VelocityFill] {
        payloads(logs).enumerated().compactMap { i, d in
            guard Array(d.prefix(8)) == orderAction else { return nil }
            var r = Reader(d: d)
            guard let ts = r.u64(), let action = r.u8(), r.u8() != nil, let market = r.u16(), let mtype = r.u8(), action == 2, mtype == 1,
                  case .some = r.opt({ $0.key() }), case .some = r.opt({ $0.u64() }), case .some = r.opt({ $0.u64() }),
                  case let .some(base) = r.opt({ $0.u64() }), case let .some(quote) = r.opt({ $0.u64() }),
                  case let .some(takerFee) = r.opt({ $0.u64() }), case let .some(makerFee) = r.opt({ $0.u64() }),
                  case .some = r.opt({ $0.u32() }), case .some = r.opt({ $0.u64() }), case .some = r.opt({ $0.u64() }),
                  case let .some(taker) = r.opt({ $0.key() }), case .some = r.opt({ $0.u32() }), case let .some(takerDir) = r.opt({ $0.u8() }),
                  case .some = r.opt({ $0.u64() }), case .some = r.opt({ $0.u64() }), case .some = r.opt({ $0.u64() }),
                  case let .some(maker) = r.opt({ $0.key() }), case .some = r.opt({ $0.u32() }), case let .some(makerDir) = r.opt({ $0.u8() }),
                  case .some = r.opt({ $0.u64() }), case .some = r.opt({ $0.u64() }), case .some = r.opt({ $0.u64() }),
                  r.u64() != nil, r.u8() != nil,
                  case let .some(takerQuote) = r.opt({ $0.u64() }), case let .some(takerBase) = r.opt({ $0.u64() }),
                  case let .some(makerQuote) = r.opt({ $0.u64() }), case let .some(makerBase) = r.opt({ $0.u64() }),
                  let base, let quote, base > 0 else { return nil }
            let isTaker = taker == user, isMaker = maker == user
            guard isTaker || isMaker, let raw = isTaker ? takerDir : makerDir, let dir = VelocityDirection(rawValue: raw) else { return nil }
            let fee = isTaker ? Int64(clamping: takerFee ?? 0) : Int64(bitPattern: makerFee ?? 0)
            var pnl: Int64?
            if let entry = (isTaker ? takerQuote : makerQuote) {
                let exit = Int64(clamping: quote), cost = Int64(bitPattern: entry)
                pnl = (dir == .short ? exit - cost : cost - exit) - fee
            }
            _ = (takerBase, makerBase)
            return VelocityFill(id: signature + ":" + String(i), ts: Int64(bitPattern: ts), market: market, direction: dir, base: base, quote: quote, fee: fee, pnl: pnl)
        }
    }

    public static func fundings(_ logs: [String], user: PublicKey) -> [VelocityFunding] {
        payloads(logs).compactMap { d in
            guard Array(d.prefix(8)) == funding, d.count >= 8 + 90, Array(d[48..<80]) == user.bytes else { return nil }
            return VelocityFunding(ts: Bytes.readI64(d, 8), market: Bytes.readU16(d, 80), payment: Bytes.readI64(d, 82))
        }
    }
}

public struct VelocityLevel: Sendable, Equatable {
    public let price: Int64
    public let size: UInt64
    public let amm: Bool
}

public struct VelocityL2: Sendable, Equatable {
    public let market: String
    public let bids: [VelocityLevel]
    public let asks: [VelocityLevel]
    public let oracle: Int64?

    public var spread: Int64? { bids.first.flatMap { b in asks.first.map { $0.price - b.price } } }

    public static func parse(_ data: Data, market: String) -> VelocityL2? {
        guard let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let b = o["bids"] as? [[String: Any]], let a = o["asks"] as? [[String: Any]] else { return nil }
        if let m = o["market"] as? String ?? o["marketName"] as? String, m != market { return nil }
        let levels = { (rows: [[String: Any]]) -> [VelocityLevel] in
            rows.compactMap { r in
                guard let p = (r["price"] as? String).flatMap(Int64.init), let s = (r["size"] as? String).flatMap(UInt64.init), p > 0, s > 0 else { return nil }
                let src = (r["sources"] as? [String]) ?? ((r["sources"] as? [String: Any]).map { Array($0.keys) } ?? [])
                return VelocityLevel(price: p, size: s, amm: src.contains("vamm"))
            }
        }
        let bids = levels(b).sorted { $0.price > $1.price }, asks = levels(a).sorted { $0.price < $1.price }
        guard bids.count + asks.count > 0, (bids.first?.price ?? 0) < (asks.first?.price ?? .max) else { return nil }
        let oracle = (o["oracle"] as? String).flatMap(Int64.init) ?? (o["oracle"] as? NSNumber)?.int64Value
        return VelocityL2(market: market, bids: bids, asks: asks, oracle: oracle)
    }
}

public extension PredictEndpoint {
    func perpBook(_ network: String, market: String) async throws -> VelocityL2 {
        var c = URLComponents(url: base.appendingPathComponent("v1/perp/book"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "network", value: network), URLQueryItem(name: "market", value: market)]
        guard let u = c?.url else { throw SolanaRPCError.badResponse }
        let (d, resp) = try await session.data(for: URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 8))
        guard (resp as? HTTPURLResponse)?.statusCode == 200, let book = VelocityL2.parse(d, market: market) else { throw SolanaRPCError.badResponse }
        return book
    }
}
