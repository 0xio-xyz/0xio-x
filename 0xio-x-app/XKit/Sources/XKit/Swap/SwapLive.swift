import Foundation

public struct SwapMint: Sendable, Equatable {
    public let mint: PublicKey
    public let decimals: Int
    public let program: PublicKey

    public init(mint: PublicKey, decimals: Int, program: PublicKey) { self.mint = mint; self.decimals = decimals; self.program = program }

    public static func parse(_ mint: PublicKey, owner: String?, data: [UInt8]) throws -> SwapMint {
        guard let o = owner.flatMap(PublicKey.init(base58:)), o == .token || o == SwapProgram.token2022, data.count >= 82, data[45] == 1, data[44] <= 18 else { throw SwapError.badMint }
        return SwapMint(mint: mint, decimals: Int(data[44]), program: o)
    }
}

public protocol SwapSource: Sendable {
    func mint(_ network: String, _ mint: PublicKey) async throws -> SwapMint
    func get(_ url: URL) async throws -> Data
    func post(_ url: URL, body: Data) async throws -> Data
    func exists(_ network: String, _ keys: [PublicKey]) async throws -> [Bool]
    func simulate(_ network: String, _ tx: [UInt8]) async throws -> String?
    func send(_ network: String, _ tx: [UInt8]) async throws -> String
    func status(_ network: String, _ signature: String) async throws -> PredictTxStatus
}

public struct SwapLiveSource: SwapSource {
    let chain: PredictLiveSource
    let session: URLSession

    public init(endpoint: PredictEndpoint, session: URLSession = .shared) {
        chain = PredictLiveSource(endpoint: endpoint, store: PredictConfigStore(suite: ""))
        self.session = session
    }

    public func mint(_ network: String, _ mint: PublicKey) async throws -> SwapMint {
        let r = try await chain.rpc(network).call("getAccountInfo", [mint.base58, ["encoding": "base64", "commitment": "confirmed"]]) as? [String: Any]
        guard let v = r?["value"] as? [String: Any], let d = (v["data"] as? [Any])?.first as? String, let bytes = Data(base64Encoded: d) else { throw SwapError.badMint }
        return try SwapMint.parse(mint, owner: v["owner"] as? String, data: Array(bytes))
    }

    func data(_ r: URLRequest) async throws -> Data {
        let (d, resp) = try await session.data(for: r)
        guard let code = (resp as? HTTPURLResponse)?.statusCode else { throw SwapError.unavailable }
        guard code == 200 else { throw code == 400 ? SwapError.badQuote : SwapError.unavailable }
        return d
    }

    public func get(_ url: URL) async throws -> Data { try await data(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)) }

    public func post(_ url: URL, body: Data) async throws -> Data {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = body
        return try await data(r)
    }

    public func exists(_ network: String, _ keys: [PublicKey]) async throws -> [Bool] { try await chain.accounts(network, keys).map { $0 != nil } }
    public func simulate(_ network: String, _ tx: [UInt8]) async throws -> String? { try await chain.simulate(network, tx) }
    public func send(_ network: String, _ tx: [UInt8]) async throws -> String { try await chain.send(network, tx) }
    public func status(_ network: String, _ signature: String) async throws -> PredictTxStatus { try await chain.status(network, signature) }
}

public enum SwapWatch {
    public enum State: Sendable, Equatable { case confirmed, failed, notConfirmed }

    public static func run(signature: String, network: String, source: some SwapSource, deadline: Int64,
                           now: @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970) },
                           pause: @Sendable () async -> Void = { try? await Task.sleep(for: .milliseconds(1200)) }) async -> State {
        while now() <= deadline {
            await pause()
            switch (try? await source.status(network, signature)) ?? .unknown {
            case .confirmed: return .confirmed
            case .failed: return .failed
            case .unknown: continue
            }
        }
        return .notConfirmed
    }
}
