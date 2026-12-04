import Foundation
import XKit

@MainActor
final class MoneyInWatch {
    private var at = Date.distantPast
    private var running = false

    func poll(_ m: AppModel) async {
        guard !AppConfig.mockData, let s = m.scope, m.alerts.settings.isOn(.money), !running, Date().timeIntervalSince(at) >= 60,
              let chain = PredictNetwork.chain(s), let rpc = AppConfig.predict?.rpc(chain), let owner = PublicKey(base58: s.address) else { return }
        running = true
        defer { running = false }
        at = Date()
        var mints: [String: String] = [:]
        var watched = [s.address]
        if let u = m.lend.reserves.first(where: { $0.name == "USDC" }), let ata = PublicKey.associatedTokenAddress(owner: owner, mint: u.mint, tokenProgram: u.tokenProgram) {
            mints[u.mint.base58] = "USDC"
            watched.append(ata.base58)
        }
        if let c = m.predict.world.chain, let mint = PublicKey(base58: c.settlementMint), let ata = PublicKey.associatedTokenAddress(owner: owner, mint: mint, tokenProgram: SwapProgram.token2022) {
            mints[c.settlementMint] = "CASH"
            watched.append(ata.base58)
        }
        var seen = Set<String>()
        for a in watched {
            let key = s.key("money-in:" + a), cursor = UserDefaults.standard.string(forKey: key)
            guard let sigs = try? await rpc.signatures(a, until: cursor), m.scope == s else { return }
            if let newest = sigs.first { UserDefaults.standard.set(newest, forKey: key) }
            guard cursor != nil else { continue }
            for sig in sigs.prefix(10).reversed() where seen.insert(sig).inserted {
                guard let got = try? await rpc.incoming(sig, owner: s.address, mints: mints), m.scope == s else { continue }
                for t in got { m.alerts.post(.arrived(symbol: t.symbol, amount: t.amount, isPrivate: false), bound: s, active: m.isActive) }
            }
        }
    }
}
