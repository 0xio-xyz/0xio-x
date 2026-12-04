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
