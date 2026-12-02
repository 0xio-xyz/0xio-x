#if canImport(ActivityKit) && os(iOS)
import ActivityKit

public struct PositionActivity: ActivityAttributes {
    public typealias ContentState = LiveRisk
    public let scope: String
    public let position: String
    public let symbol: String

    public init(scope: String, position: String, symbol: String) {
        self.scope = scope; self.position = position; self.symbol = symbol
    }
}
#endif
