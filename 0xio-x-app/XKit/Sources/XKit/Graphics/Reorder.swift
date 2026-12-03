import Foundation

public enum ReorderMath {
    public static func row(others: [Double], spacing: Double, freeY: Double) -> Int {
        var y = 0.0, best = 0, gap = abs(freeY)
        for (k, h) in others.enumerated() {
            y += h + spacing
            let d = abs(freeY - y)
            if d < gap { best = k + 1; gap = d }
        }
        return best
    }

    public static func grid(count: Int, columns: Int, cell: Double, rowHeight: Double, spacing: Double, freeX: Double, freeY: Double) -> Int {
        guard count > 0, columns > 0 else { return 0 }
        var best = 0, gap = Double.infinity
        for i in 0..<count {
            let x = Double(i % columns) * (cell + spacing), y = Double(i / columns) * (rowHeight + spacing)
            let d = hypot(freeX - x, freeY - y)
            if d < gap { best = i; gap = d }
        }
        return best
    }
}

public struct ReorderSession<ID: Hashable & Sendable>: Sendable {
    public private(set) var order: [ID] = []
    public private(set) var dragged: ID?

    public init() {}

    public var active: Bool { dragged != nil }
    public var others: [ID] { order.filter { $0 != dragged } }

    public mutating func begin(_ id: ID, in ids: [ID]) {
        order = ids
        dragged = id
    }

    @discardableResult public mutating func place(at k: Int) -> Bool {
        guard let d = dragged else { return false }
        var next = others
        next.insert(d, at: max(0, min(k, next.count)))
        guard next != order else { return false }
        order = next
        return true
    }

    public mutating func end() -> [ID]? {
        guard dragged != nil else { return nil }
        dragged = nil
        return order
    }
}
