import Foundation

public enum ChainPortfolio {
    public static let cashSymbol = "USDC"

    // Mints come from the lending reserves read and owner checked on chain, never from a hard-coded list.
    public static func wallet(_ snap: KaminoSnapshot?, usdc: UInt64?, sol: UInt64?, catalog c: Catalog, positions: [Position] = []) -> Portfolio {
        var cash = 0.0, holdings: [String: Double] = [:], seen = Set<PublicKey>(), solSeen = false
        for r in snap?.reserves ?? [] where !seen.contains(r.mint) {
            seen.insert(r.mint)
            let native = r.mint == KaminoProgram.wrappedSOL
            let raw = native ? snap?.sol ?? 0 : snap?.wallet[r.address] ?? 0
            if native { solSeen = true }
            guard raw > 0 else { continue }
            let q = Double(raw) / r.scale
            if r.name == cashSymbol { cash += q } else { holdings[r.name, default: 0] += q }
        }
        if snap == nil, let u = usdc { cash = Double(u) / 1_000_000 }
        if !solSeen, let s = sol, s > 0, c.asset("SOL") != nil { holdings["SOL"] = Double(s) / 1_000_000_000 }
        return Portfolio(cash: cash, holdings: holdings, positions: positions)
    }

    // Wallet tokens the price feed does not list are valued at the reserve's own oracle price.
    public static func reservePrices(_ snap: KaminoSnapshot?) -> [String: Double] {
        var out: [String: Double] = [:]
        for r in snap?.reserves ?? [] where out[r.name] == nil {
            let p = snap?.price(r.address) ?? 0
            if p > 0, p.isFinite { out[r.name] = p }
        }
        return out
    }

    public static func perpValue(_ entries: [(Position, PositionQuote)], velocityCollateral: Double, pending: Double = 0) -> Double {
        velocityCollateral + pending + entries.filter { $0.0.id.hasPrefix("jupiter:") }.reduce(0) { $0 + $1.0.margin + $1.0.funding + $1.1.pnl }
    }

    // Collateral sent with an open request sits in the request's escrow until the keeper fills it.
    public static func jupiterPending(_ requests: [JupiterPositionRequest], book: JupiterBook?, now: Int64) -> Double {
        guard let b = book else { return 0 }
        return requests.filter { $0.change == .increase && $0.type == .market && !$0.executed }.reduce(0) { acc, r in
            guard let c = b.custodies.values.first(where: { $0.mint == r.mint }), let p = b.price(c, now: now) else { return acc }
            return acc + Double(r.collateralDelta) / pow(10, Double(c.decimals)) * Double(p) / 1e6
        }
    }
}
