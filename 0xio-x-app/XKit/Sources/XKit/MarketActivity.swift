#if canImport(ActivityKit) && os(iOS)
import ActivityKit
import Foundation

public struct MarketActivity: ActivityAttributes {
    public enum Kind: String, Codable, Sendable, Hashable { case asset, mood }

    public struct ContentState: Codable, Sendable, Hashable {
        public let price: Double
        public let change: Double
        public let mood: Double?
        public let asOf: Date
        public init(price: Double, change: Double, mood: Double?, asOf: Date) { self.price = price; self.change = change; self.mood = mood; self.asOf = asOf }
    }

    public let network: String
    public let kind: Kind
    public let symbol: String

    public init(network: String, kind: Kind, symbol: String) { self.network = network; self.kind = kind; self.symbol = symbol }
}
#endif
