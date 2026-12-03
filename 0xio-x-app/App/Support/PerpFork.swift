#if DEBUG
import Foundation
import XKit

struct PerpDebugSource: VelocitySource {
    let base: (any VelocitySource)?
    let fork: URL?
    let override: VelocityConfig?
    var dlob: URL?

    func call(_ method: String, _ params: [Any]) async throws -> Any {
        guard let fork else { throw SolanaRPCError.badResponse }
        var r = URLRequest(url: fork, timeoutInterval: 15)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": method, "params": params])
        let (d, _) = try await URLSession.shared.data(for: r)
        guard let o = try JSONSerialization.jsonObject(with: d) as? [String: Any] else { throw SolanaRPCError.badResponse }
        if let e = o["error"] as? [String: Any] { throw SolanaRPCError.rpc(e["code"] as? Int ?? 0, e["message"] as? String ?? "") }
        guard let v = o["result"] else { throw SolanaRPCError.badResponse }
        return v
    }

    func config(_ network: String) async throws -> VelocityConfig {
        if let override, override.network == network { return override }
        guard let base else { throw VelocityConfigError.unavailable }
        return try await base.config(network)
    }

    func accounts(_ network: String, _ keys: [PublicKey]) async throws -> [[UInt8]?] {
        guard fork != nil else { return try await base?.accounts(network, keys) ?? [] }
        let v = (try await call("getMultipleAccounts", [keys.map(\.base58), ["encoding": "base64"]]) as? [String: Any])?["value"] as? [Any] ?? []
        return v.map { a in ((a as? [String: Any])?["data"] as? [Any])?.first.flatMap { $0 as? String }.flatMap { Data(base64Encoded: $0) }.map(Array.init) }
    }

    func balance(_ network: String, _ address: String) async throws -> UInt64 {
        guard fork != nil else { return try await base?.balance(network, address) ?? 0 }
        return ((try await call("getBalance", [address]) as? [String: Any])?["value"] as? NSNumber)?.uint64Value ?? 0
    }

    func blockhash(_ network: String) async throws -> PublicKey {
        guard fork != nil else { guard let base else { throw SolanaRPCError.badResponse }; return try await base.blockhash(network) }
        guard let s = ((try await call("getLatestBlockhash", []) as? [String: Any])?["value"] as? [String: Any])?["blockhash"] as? String, let k = PublicKey(base58: s) else { throw SolanaRPCError.badResponse }
        return k
    }

    func simulate(_ network: String, _ tx: [UInt8]) async throws -> (error: String?, logs: [String]) {
        guard fork != nil else { guard let base else { throw SolanaRPCError.badResponse }; return try await base.simulate(network, tx) }
        let v = (try await call("simulateTransaction", [Data(tx).base64EncodedString(), ["encoding": "base64"]]) as? [String: Any])?["value"] as? [String: Any] ?? [:]
        return (v["err"] as? String, v["logs"] as? [String] ?? [])
    }

    func send(_ network: String, _ tx: [UInt8]) async throws -> String {
        guard fork != nil else { guard let base else { throw SolanaRPCError.badResponse }; return try await base.send(network, tx) }
        do {
            guard let s = try await call("sendTransaction", [Data(tx).base64EncodedString(), ["encoding": "base64"]]) as? String else { throw PredictSendError.unclear }
            return s
        } catch SolanaRPCError.rpc(_, let m) { throw PredictSendError.rejected(m) }
    }

    func book(_ network: String, market: String) async throws -> VelocityL2 {
        guard let dlob else { guard let base else { throw SolanaRPCError.badResponse }; return try await base.book(network, market: market) }
        var c = URLComponents(url: dlob.appendingPathComponent("l2"), resolvingAgainstBaseURL: false)
        c?.queryItems = [URLQueryItem(name: "marketName", value: market), URLQueryItem(name: "depth", value: "20"), URLQueryItem(name: "includeVamm", value: "true"), URLQueryItem(name: "includeOracle", value: "true")]
        guard let u = c?.url, let book = VelocityL2.parse(try await URLSession.shared.data(from: u).0, market: market) else { throw SolanaRPCError.badResponse }
        return book
    }

    func signatures(_ network: String, _ address: PublicKey, limit: Int) async throws -> [String] {
        guard fork != nil else { return try await base?.signatures(network, address, limit: limit) ?? [] }
        return (try await call("fork_signatures", [address.base58]) as? [String]) ?? []
    }

    func logs(_ network: String, _ signature: String) async throws -> [String] {
        guard fork != nil else { return try await base?.logs(network, signature) ?? [] }
        return (try await call("fork_logs", [signature]) as? [String]) ?? []
    }

    func priorityFee(_ network: String, _ accounts: [PublicKey]) async throws -> UInt64 {
        guard fork != nil else { return try await base?.priorityFee(network, accounts) ?? 0 }
        return 0
    }

    func status(_ network: String, _ signature: String) async throws -> PredictTxStatus {
        guard fork != nil else { return try await base?.status(network, signature) ?? .unknown }
        let v = (try await call("getSignatureStatuses", [[signature]]) as? [String: Any])?["value"] as? [Any]
        return (v?.first as? [String: Any])?["confirmationStatus"] as? String == "finalized" ? .confirmed : .unknown
    }
}
#endif
