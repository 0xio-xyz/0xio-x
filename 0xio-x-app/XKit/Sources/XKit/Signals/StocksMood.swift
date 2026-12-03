import Foundation

public struct StockMove: Codable, Sendable, Hashable, Identifiable {
    public let symbol: String
    public let name: String
    public let change: Double
    public init(symbol: String, name: String, change: Double) { self.symbol = symbol; self.name = name; self.change = change }
    public var id: String { symbol }
    public var up: Bool { change > 0 }
}

public struct StocksMood: Codable, Sendable, Hashable {
    public let stocks: [StockMove]
    public let up: Int
    public let average: Double
    public let breadth: Double
    public let move: Double
    public let score: Int

    public var down: Int { stocks.count - up }
    public var word: String { MoodMath.word(score) }

    public static func of(_ moves: [StockMove]) -> StocksMood? {
        let l = moves.filter { $0.change.isFinite }
        guard !l.isEmpty else { return nil }
        let n = Double(l.count), up = l.filter(\.up).count
        let avg = l.reduce(0) { $0 + $1.change } / n
        let br = 50 * Double(up) / n, mv = min(50, max(0, 25 + 12.5 * avg))
        return StocksMood(stocks: l.sorted { $0.change > $1.change }, up: up, average: avg, breadth: br, move: mv, score: Int(min(100, max(0, br + mv)).rounded()))
    }

    public static func moves(_ changes: [String: (change: Double, kind: String?)], catalog: Catalog?) -> [StockMove] {
        changes.compactMap { s, q in
            let a = catalog?.asset(s)
            guard (q.kind.map { $0 == AssetKind.stock.rawValue } ?? (a?.kind == .stock)) else { return nil }
            return StockMove(symbol: s, name: a?.name ?? s, change: q.change * 100)
        }
    }

    public static func of(_ q: [String: LiveQuote], catalog: Catalog?) -> StocksMood? {
        of(moves(q.mapValues { ($0.change, $0.kind) }, catalog: catalog))
    }

    public static func of(_ q: [String: WidgetQuote], catalog: Catalog?) -> StocksMood? {
        of(moves(q.mapValues { ($0.change, $0.kind) }, catalog: catalog))
    }
}
