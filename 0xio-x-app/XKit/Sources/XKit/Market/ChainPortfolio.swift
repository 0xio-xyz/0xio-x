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
            if r.name == cashSymbol { cash += q } else if c.asset(r.name) != nil { holdings[r.name, default: 0] += q }
        }
        if snap == nil, let u = usdc { cash = Double(u) / 1_000_000 }
        if !solSeen, let s = sol, s > 0, c.asset("SOL") != nil { holdings["SOL"] = Double(s) / 1_000_000_000 }
        return Portfolio(cash: cash, holdings: holdings, positions: positions)
    }

    public static func perpValue(_ entries: [(Position, PositionQuote)], velocityCollateral: Double) -> Double {
        velocityCollateral + entries.filter { $0.0.id.hasPrefix("jupiter:") }.reduce(0) { $0 + $1.0.margin + $1.0.funding + $1.1.pnl }
    }
}
