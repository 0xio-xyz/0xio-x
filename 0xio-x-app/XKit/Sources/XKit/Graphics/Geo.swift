import Foundation

public enum Geo {
    public static func length(_ v: Double) -> Double { v.isFinite ? max(0, v) : 0 }

    public static func unit(_ f: Double) -> Double { f.isFinite ? min(1, max(0, f)) : 0 }

    public static func share(_ f: Double, of total: Double) -> Double { length(total) * unit(f) }

    public static func columns(width: Double, cell: Double, gap: Double, limit: Int = 1024) -> Int {
        let pitch = cell + gap
        guard pitch.isFinite, pitch > 0 else { return 1 }
        let fit = (length(width) + gap) / pitch
        return fit.isFinite ? Int(min(max(fit, 1), Double(max(1, limit)))) : 1
    }

    public static func split(width: Double, price: Double, side: Double) -> Double {
        let w = length(width), p = unit(price), a = p + 0.6, b = 1.6 - p
        let lo = min(side, w / 2), hi = max(lo, w - side)
        return min(max(w * a / (a + b), lo), hi)
    }

    public static func slide(_ raw: Double, track: Double, curve c: Double = 0.9) -> Double {
        let w = length(track), r = length(raw)
        guard w > 0, c > 0 else { return 0 }
        return min(w, w * (1 - exp(-r / (w * c))) / (1 - exp(-1 / c)))
    }

    public static func row(_ v: Double, lo: Double, hi: Double, rows: Int) -> Int {
        let span = hi - lo
        guard rows > 0, v.isFinite, span.isFinite, span > 0 else { return max(0, rows - 1) / 2 }
        return min(rows - 1, max(0, Int(((v - lo) / span * Double(rows - 1)).rounded())))
    }
}
