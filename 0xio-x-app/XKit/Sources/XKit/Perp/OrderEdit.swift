import Foundation

public enum OrderEditKind: String, Sendable, Equatable { case takeProfit, stopLoss, limitBuy, limitSell }

public enum OrderEditProblem: Error, Sendable, Equatable {
    case noPrice, noSize, unchanged, takeProfitSide, stopLossSide, pastLiquidation, overPosition, limitBuySide, limitSellSide, notEnoughMargin
}

public struct OrderEdit: Sendable, Equatable {
    public let kind: OrderEditKind
    public let oldPrice: Double
    public let oldSize: Double
    public let price: Double
    public let size: Double
    public let inPlace: Bool

    public init(kind: OrderEditKind, oldPrice: Double, oldSize: Double, price: Double, size: Double, inPlace: Bool) {
        self.kind = kind; self.oldPrice = oldPrice; self.oldSize = oldSize; self.price = price; self.size = size; self.inPlace = inPlace
    }

    public struct Context: Sendable, Equatable {
        public let mark: Double
        public let long: Bool?
        public let position: Double?
        public let liquidation: Double?
        public let freeMargin: Double?
        public let marginRatio: Double

        public init(mark: Double, long: Bool?, position: Double?, liquidation: Double?, freeMargin: Double?, marginRatio: Double) {
            self.mark = mark; self.long = long; self.position = position; self.liquidation = liquidation; self.freeMargin = freeMargin; self.marginRatio = marginRatio
        }
    }

    public static func check(kind: OrderEditKind, oldPrice: Double, oldSize: Double, price: Double, size: Double, _ c: Context) -> OrderEditProblem? {
        guard price > 0, price.isFinite else { return .noPrice }
        guard size > 0, size.isFinite else { return .noSize }
        let eps = 1e-9
        switch kind {
        case .takeProfit, .stopLoss:
            guard let long = c.long, let held = c.position, held > 0 else { return .overPosition }
            if kind == .takeProfit, long ? price <= c.mark : price >= c.mark { return .takeProfitSide }
            if kind == .stopLoss {
                if long ? price >= c.mark : price <= c.mark { return .stopLossSide }
                if let l = c.liquidation, long ? price <= l : price >= l { return .pastLiquidation }
            }
            if size > held * (1 + eps) + eps { return .overPosition }
        case .limitBuy, .limitSell:
            if kind == .limitBuy, price >= c.mark { return .limitBuySide }
            if kind == .limitSell, price <= c.mark { return .limitSellSide }
            let need = (price * size - oldPrice * oldSize) * c.marginRatio
            if need > (c.freeMargin ?? 0) + eps { return .notEnoughMargin }
        }
        if abs(price - oldPrice) <= eps * max(1, oldPrice), abs(size - oldSize) <= eps * max(1, oldSize) { return .unchanged }
        return nil
    }
}
