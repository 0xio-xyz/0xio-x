import Foundation

public enum SolanaRPCError: Error, Equatable {
    case http(Int)
    case rpc(Int, String)
    case badResponse
}

public struct SolanaRPC: Sendable {
    public let url: URL
    public let network: String
    let session: URLSession

    public init?(_ raw: String, network: String, session: URLSession = .shared, allowLocal: Bool = false) {
        let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty, let u = URL(string: s), let h = u.host, !h.isEmpty,
              u.scheme?.lowercased() == "https" || (allowLocal && u.scheme?.lowercased() == "http" && ["localhost", "127.0.0.1"].contains(h)) else { return nil }
        url = u
        self.network = network
        self.session = session
    }

    public func cacheKey(_ name: String, address: String) -> String { [name, "solana-" + network, address].joined(separator: ":") }

    public func redact(_ text: String) -> String {
        var t = text.replacingOccurrences(of: url.absoluteString, with: "[rpc]")
        if let q = url.query, !q.isEmpty { t = t.replacingOccurrences(of: q, with: "[token]") }
        let path = url.path
        if path.count > 1 { t = t.replacingOccurrences(of: path, with: "/[token]") }
        return t
    }

    func call(_ method: String, _ params: [Any] = []) async throws -> Any {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
        let (d, resp) = try await session.data(for: r)
        guard let code = (resp as? HTTPURLResponse)?.statusCode else { throw SolanaRPCError.badResponse }
        guard code == 200 else { throw SolanaRPCError.http(code) }
        guard let obj = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw SolanaRPCError.badResponse }
        if let e = obj["error"] as? [String: Any] {
            throw SolanaRPCError.rpc(e["code"] as? Int ?? 0, e["message"] as? String ?? "")
        }
        guard let result = obj["result"] else { throw SolanaRPCError.badResponse }
        return result
    }

    public func health() async throws -> String {
        guard let s = try await call("getHealth") as? String else { throw SolanaRPCError.badResponse }
        return s
    }

    public func slot() async throws -> UInt64 {
        guard let n = try await call("getSlot", [["commitment": "confirmed"]]) as? NSNumber else { throw SolanaRPCError.badResponse }
        return n.uint64Value
    }

    public func balance(_ address: String) async throws -> UInt64 {
        guard SolanaAddress.isValid(address) else { throw SolanaRPCError.badResponse }
        let r = try await call("getBalance", [address, ["commitment": "confirmed"]]) as? [String: Any]
        guard let n = r?["value"] as? NSNumber else { throw SolanaRPCError.badResponse }
        return n.uint64Value
    }

    public func latestBlockhash() async throws -> (blockhash: String, lastValidBlockHeight: UInt64) {
        let r = try await call("getLatestBlockhash", [["commitment": "confirmed"]]) as? [String: Any]
        guard let v = r?["value"] as? [String: Any], let b = v["blockhash"] as? String, let h = v["lastValidBlockHeight"] as? NSNumber else { throw SolanaRPCError.badResponse }
        return (b, h.uint64Value)
    }

    public static func sol(_ lamports: UInt64) -> Double { Double(lamports) / 1_000_000_000 }
}

public extension PublicKey {
    static let rentSysvar = known("SysvarRent111111111111111111111111111111111")
}

public struct SolanaRent: Sendable, Equatable {
    public let lamportsPerByteYear: UInt64
    public let threshold: Double

    public init(lamportsPerByteYear: UInt64, threshold: Double) { self.lamportsPerByteYear = lamportsPerByteYear; self.threshold = threshold }

    public init?(_ d: [UInt8]?) {
        guard let d, d.count >= 16 else { return nil }
        let t = Double(bitPattern: Bytes.readU64(d, 8))
        guard Bytes.readU64(d, 0) > 0, t.isFinite, t > 0, t <= 10 else { return nil }
        self.init(lamportsPerByteYear: Bytes.readU64(d, 0), threshold: t)
    }

    public var tokenAccount: UInt64 { exempt(165) }

    public func exempt(_ size: Int) -> UInt64 { UInt64((Double(128 + size) * Double(lamportsPerByteYear) * threshold).rounded(.down)) }
}
