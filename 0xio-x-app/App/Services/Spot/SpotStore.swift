import Foundation
import XKit

struct SpotPair: Equatable, Sendable {
    let input: SwapMint
    let output: SwapMint
}

struct PreparedSpot: Equatable {
    let scope: Scope
    let side: SpotSide
    let symbol: String
    let quote: SwapQuote
    let tx: SwapTransaction
    let review: SwapReview
    let rent: UInt64
    let at: Date
}

enum SpotJobState: Equatable { case sending, confirmed(seconds: Int), failed(SpotFail), notConfirmed }
enum SpotFail: Equatable { case rejected, slippage, onChain, funds }

struct SpotJob: Equatable {
    let prepared: PreparedSpot
    var signature: String?
    var state: SpotJobState
}

@MainActor @Observable
final class SpotStore {
    static let keepLamports: UInt64 = 10_000_000
    static let tokenAccountRent: UInt64 = 2_039_280
    static let freshSeconds: TimeInterval = 40

    let source: (any SwapSource)?
    let endpoint: SwapEndpoint?
    let auth: any AuthService
    private(set) var scope: Scope?
    private var mints: [String: SwapMint] = [:]
    var job: SpotJob?

    init(source: (any SwapSource)?, endpoint: SwapEndpoint?, auth: any AuthService) {
        self.source = source
        self.endpoint = endpoint
        self.auth = auth
    }

    var chain: String? { scope.flatMap(PredictNetwork.chain).flatMap { $0 == JupiterBook.network ? $0 : nil } }
    var usable: Bool { chain != nil && source != nil && endpoint != nil }

    func start(_ s: Scope) {
        guard s != scope else { return }
        scope = s
        mints = [:]
        job = nil
    }

    func stop() {
        scope = nil
        mints = [:]
        job = nil
    }

    func mint(_ raw: PublicKey, decimals: Int?) async throws -> SwapMint {
        guard let chain, let source else { throw SwapError.unavailable }
        let key = chain + ":" + raw.base58
        if let m = mints[key] { return m }
        let s = scope
        let m = try await source.mint(chain, raw)
        if let d = decimals, d != m.decimals { throw SwapError.badMint }
        guard scope == s else { throw TransactionError.scope }
        mints[key] = m
        return m
    }

    nonisolated static func fetchQuote(_ source: any SwapSource, _ endpoint: SwapEndpoint, pair: SpotPair, amount: UInt64, slippageBps: UInt16) async throws -> SwapQuote {
        guard amount > 0, let url = endpoint.quoteURL(input: pair.input.mint, output: pair.output.mint, amount: amount, slippageBps: slippageBps) else { throw SwapError.badQuote }
        let d = try await source.get(url)
        return try SwapQuote.parse(d, input: pair.input.mint, output: pair.output.mint, amount: amount, slippageBps: slippageBps)
    }

    func quote(_ pair: SpotPair, amount: UInt64, slippageBps: UInt16 = 50) async throws -> SwapQuote {
        guard let source, let endpoint else { throw SwapError.unavailable }
        return try await Task.detached(priority: .userInitiated) { try await Self.fetchQuote(source, endpoint, pair: pair, amount: amount, slippageBps: slippageBps) }.value
    }

    func prepare(_ pair: SpotPair, side: SpotSide, symbol: String, amount: UInt64, slippageBps: UInt16, sol: UInt64) async throws -> PreparedSpot {
        guard let s = scope, let chain, let source, let endpoint, let user = PublicKey(base58: s.address) else { throw SwapError.unavailable }
        let q = try await quote(pair, amount: amount, slippageBps: slippageBps)
        let body = try SwapEndpoint.swapBody(q, user: user)
        let tx = try await Task.detached(priority: .userInitiated) { try SwapTransaction(try SwapEndpoint.transaction(try await source.post(endpoint.swapURL, body: body))) }.value
        let review = try tx.review(user: user, quote: q, inProgram: pair.input.program, outProgram: pair.output.program)
        let made = review.creates.filter { $0 != PublicKey.associatedTokenAddress(owner: user, mint: SwapProgram.wrappedSOL) }
        let have = made.isEmpty ? [] : try await source.exists(chain, made)
        let rent = UInt64(have.filter { !$0 }.count) * Self.tokenAccountRent
        let spend = review.networkFee + rent + (pair.input.mint == SwapProgram.wrappedSOL ? review.inAmount + Self.tokenAccountRent : 0)
        guard sol >= spend else { throw SwapError.notEnoughSOL }
        guard scope == s else { throw TransactionError.scope }
        return PreparedSpot(scope: s, side: side, symbol: symbol, quote: q, tx: tx, review: review, rent: rent, at: Date())
    }

    func submit(_ p: PreparedSpot, bound: Scope?) async {
        guard let chain, let source, let user = PublicKey(base58: p.scope.address) else { return }
        job = SpotJob(prepared: p, state: .sending)
        guard bound == p.scope, scope == p.scope, p.tx.payer == user, Date().timeIntervalSince(p.at) < Self.freshSeconds else {
            job?.state = .failed(.rejected)
            return
        }
        let started = Date()
        let tx: [UInt8]
        do {
            let raw = try await auth.signSolana(p.tx.bytes, address: user.base58)
            tx = auth.isMock ? raw : try p.tx.signed(raw, by: user)
        } catch {
            job?.state = .failed(.rejected)
            return
        }
        guard scope == p.scope else { job?.state = .failed(.rejected); return }
        if let e = try? await source.simulate(chain, tx) {
            job?.state = .failed(e.contains("6001") || e.lowercased().contains("slippage") ? .slippage : e.contains("insufficient") ? .funds : .onChain)
            return
        }
        let sig: String
        do { sig = try await source.send(chain, tx) } catch PredictSendError.rejected {
            job?.state = .failed(.rejected)
            return
        } catch {
            job?.signature = SwapTransaction.signature(tx)
            job?.state = .notConfirmed
            return
        }
        job?.signature = sig
        let deadline = Int64(Date().timeIntervalSince1970) + 75
        switch await SwapWatch.run(signature: sig, network: chain, source: source, deadline: deadline) {
        case .confirmed: job?.state = .confirmed(seconds: max(1, Int(Date().timeIntervalSince(started).rounded())))
        case .failed: job?.state = .failed(.onChain)
        case .notConfirmed: job?.state = .notConfirmed
        }
    }
}
