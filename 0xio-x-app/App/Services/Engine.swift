import Foundation
import XKit

protocol TradeEngine: Sendable {
    func submit(_ action: MoneyAction, quotes: Quotes, step: @MainActor @Sendable (Int) -> Void) async throws -> Portfolio
}

struct UnavailableEngine: TradeEngine {
    func submit(_ action: MoneyAction, quotes: Quotes, step: @MainActor @Sendable (Int) -> Void) async throws -> Portfolio {
        throw EngineError.unavailable
    }
}

#if MOCK && targetEnvironment(simulator)
struct MockEngine: TradeEngine {
    func submit(_ action: MoneyAction, quotes: Quotes, step: @MainActor @Sendable (Int) -> Void) async throws -> Portfolio {
        let id = UUID().uuidString
        let result = try MockLedger.apply(action, to: quotes.portfolio, quotes: quotes, id: id)
        let waits: [Int]
        switch action {
        case .cash: waits = [1080, 720]
        case .shield: waits = [260, 700, 800]
        default: waits = [500, 700, 800]
        }
        for (i, w) in waits.enumerated() {
            try await Task.sleep(for: .milliseconds(w))
            step(i + 1)
        }
        return result
    }
}
#endif
