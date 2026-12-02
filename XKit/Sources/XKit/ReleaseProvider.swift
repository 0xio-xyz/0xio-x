import Foundation

public struct ReleaseMarketProvider: MarketProvider {
    public init() {}
    public func catalog() async throws -> Catalog { MockMarketProvider.catalog }
    public func portfolio(for scope: Scope, isNew: Bool) async throws -> Portfolio { .empty }
    public func practicePortfolio(for scope: Scope) async throws -> Portfolio { .empty }
    public func watchlist(for scope: Scope) async throws -> [String] { ["NVDA", "SOL"] }
    public func history(for scope: Scope, range: HistoryRange) async throws -> [Double] { throw ProviderError.unavailable }
}
