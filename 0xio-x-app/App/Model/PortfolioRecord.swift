import Foundation
import XKit

extension AppModel {
    var totalValue: Double? {
        catalog.map { Valuation.total(plainPortfolio, prices, $0, perps: perpsValue) + lend.position.deposited - lend.position.borrowed + predict.world.value }
    }

    var totalComplete: Bool {
        chainSession && !pricesUnavailable && predict.loaded && lend.loaded && lend.snapshot != nil && !lend.stale && perps.loaded && predict.world.loaded
    }

    func historyKey(_ s: Scope) -> String { s.key("portfolio-history") }

    func loadPortfolioHistory(_ s: Scope) {
        portfolioHistory = UserDefaults.standard.data(forKey: historyKey(s)).flatMap { try? JSONDecoder().decode(PortfolioHistory.self, from: $0) } ?? PortfolioHistory()
    }

    func recordPortfolio() {
        guard let s = scope, totalComplete, let v = totalValue else { return }
        var h = portfolioHistory
        guard h.record(v, at: Int64(Date().timeIntervalSince1970)), scope == s else { return }
        portfolioHistory = h
        if let d = try? JSONEncoder().encode(h) { UserDefaults.standard.set(d, forKey: historyKey(s)) }
    }
}
