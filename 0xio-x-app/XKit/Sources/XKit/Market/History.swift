import Foundation

public enum HistoryRange: Int, CaseIterable, Sendable {
    case day, week, month, year, all
    public var label: String { ["1D", "1W", "1M", "1Y", "All"][rawValue] }
    public var suffix: String { [" today", " past week", " past month", " past year", " all time"][rawValue] }
    public var stepSeconds: Double { [900, 7200, 28800, 302400, 777600][rawValue] }
}

public enum HistoryShape {
    #if DEBUG
    public static func relative(_ r: HistoryRange) -> [Double] {
        guard r != .day else { return [] }
        var g = Mulberry32(seed: 31 + r.rawValue)
        let n = [0, 84, 90, 104, 120][r.rawValue], vol = [0, 0.012, 0.03, 0.07, 0.11][r.rawValue]
        var a = [1.0], v = 1.0
        for _ in 1..<n { v = v / (1 + (g.next() - 0.46) * vol); a.insert(v, at: 0) }
        return a
    }
    #endif

    public static func resample(_ a: [Double], columns: Int) -> [Double] {
        guard a.count > 1, columns > 1 else { return a }
        return (0..<columns).map { c in a[min(a.count - 1, Int((Double(c) * Double(a.count - 1) / Double(columns - 1)).rounded()))] }
    }
}

public extension HistoryRange {
    var seconds: Int64? { [86_400, 7 * 86_400, 30 * 86_400, 365 * 86_400, nil][rawValue] }
}

public struct PortfolioPoint: Codable, Equatable, Sendable {
    public let t: Int64
    public let v: Double
    public init(t: Int64, v: Double) { self.t = t; self.v = v }
}

public struct PortfolioHistory: Codable, Equatable, Sendable {
    public static let step: Int64 = 3600
    public static let hourlyFor: Int64 = 35 * 86_400
    public static let cap = 2000
    public static let minPoints = 6

    public private(set) var points: [PortfolioPoint] = []

    public init(points: [PortfolioPoint] = []) {
        self.points = points.filter { $0.v.isFinite && $0.v >= 0 }.sorted { $0.t < $1.t }
    }

    @discardableResult
    public mutating func record(_ v: Double, at t: Int64) -> Bool {
        guard v.isFinite, v >= 0 else { return false }
        if let last = points.last, t - last.t < Self.step { return false }
        points.append(PortfolioPoint(t: t, v: v))
        compact(now: t)
        return true
    }

    mutating func compact(now: Int64) {
        var out: [PortfolioPoint] = [], lastDay: Int64?
        for p in points {
            if now - p.t > Self.hourlyFor {
                let d = p.t / 86_400
                if d == lastDay, !out.isEmpty { out[out.count - 1] = p } else { out.append(p) }
                lastDay = d
            } else {
                out.append(p)
            }
        }
        points = Array(out.suffix(Self.cap))
    }

    public func window(_ r: HistoryRange, now: Int64) -> [PortfolioPoint] {
        guard let s = r.seconds else { return points }
        return points.filter { $0.t >= now - s }
    }

    public func available(_ r: HistoryRange, now: Int64) -> Bool {
        guard r != .day else { return true }
        let w = window(r, now: now)
        guard w.count >= Self.minPoints, let a = w.first?.t, let b = w.last?.t else { return false }
        let need = r.seconds.map { $0 / 4 } ?? 2 * 86_400
        return b - a >= need
    }

    public func series(_ r: HistoryRange, now: Int64, current: Double) -> (values: [Double], times: [Int64])? {
        guard r != .day, available(r, now: now) else { return nil }
        let w = window(r, now: now)
        return (w.map(\.v) + [current], w.map(\.t) + [now])
    }
}
