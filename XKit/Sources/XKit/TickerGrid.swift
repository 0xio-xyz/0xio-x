import Foundation

public enum TickerGrid {
    public static let pitch = 7.0
    public static let dot = 5.0
    public static let readoutRows = 8
    public static let gapRows = 3
    public static let fade = 3

    public struct Layout: Equatable, Sendable {
        public let cols: Int
        public let rows: Int
        public let x0: Double
        public var topRow: Int { rows - readoutRows - gapRows - 1 }
    }

    public static func layout(width w: Double, height h: Double) -> Layout {
        let c0 = Int((w + 2) / pitch), r0 = Int((h + 2) / pitch)
        return Layout(cols: c0 - 2 * fade, rows: r0 - 2 * fade, x0: ((w - (Double(c0) * pitch - 2)) / 2).rounded())
    }

    public static func heights(_ series: [Double], rows: Int) -> [Int] {
        guard let lo = series.min(), let hi = series.max() else { return [] }
        let sp = hi - lo == 0 ? 1 : hi - lo, top = max(0, rows - readoutRows - gapRows - 1)
        return series.map { 1 + Int((($0 - lo) / sp * Double(top)).rounded()) }
    }

    public static func fadeAlpha(_ d: Int) -> Double { d <= 0 ? 1 : pow(Double(fade + 1 - d) / Double(fade + 1), 1.5) }

    public static func lines(symbol: String, price: Double, change: Double) -> [String] {
        [symbol + " " + Format.price(price), (change < 0 ? "" : "+") + String(format: "%.2f%%", change * 100)]
    }

    public static func pixels(_ text: String) -> [(x: Int, y: Int)] {
        var out: [(Int, Int)] = []
        for (i, ch) in text.uppercased().enumerated() {
            let g = glyphs[ch] ?? glyphs[" "]!
            for (j, b) in g.enumerated() where b == "1" { out.append((i * 6 + j % 5, j / 5)) }
        }
        return out
    }

    public static let glyphs: [Character: String] = [
        "A": "01110100011000111111100011000110001", "B": "11110100011000111110100011000111110", "C": "01110100011000010000100001000101110",
        "D": "11110100011000110001100011000111110", "E": "11111100001000011110100001000011111", "F": "11111100001000011110100001000010000",
        "G": "01110100011000010111100011000101111", "H": "10001100011000111111100011000110001", "I": "01110001000010000100001000010001110",
        "J": "00111000100001000010000101001001100", "K": "10001100101010011000101001001010001", "L": "10000100001000010000100001000011111",
        "M": "10001110111010110101100011000110001", "N": "10001100011100110101100111000110001", "O": "01110100011000110001100011000101110",
        "P": "11110100011000111110100001000010000", "Q": "01110100011000110001101011001001101", "R": "11110100011000111110101001001010001",
        "S": "01111100001000001110000010000111110", "T": "11111001000010000100001000010000100", "U": "10001100011000110001100011000101110",
        "V": "10001100011000110001100010101000100", "W": "10001100011000110101101011010101010", "X": "10001100010101000100010101000110001",
        "Y": "10001100010101000100001000010000100", "Z": "11111000010001000100010001000011111", "0": "01110100011001110101110011000101110",
        "1": "00100011000010000100001000010001110", "2": "01110100010000100010001000100011111", "3": "11111000100010000010000011000101110",
        "4": "00010001100101010010111110001000010", "5": "11111100001111000001000011000101110", "6": "00110010001000011110100011000101110",
        "7": "11111000010001000100010000100001000", "8": "01110100011000101110100011000101110", "9": "01110100011000101111000010001001100",
        "$": "00100011111010001110001011111000100", ".": "00000000000000000000000000110001100", ",": "00000000000000000000011000010001000",
        "%": "11000110010001000100010001001100011", "+": "00000001000010011111001000010000000", "-": "00000000000000011111000000000000000",
        " ": "00000000000000000000000000000000000",
    ]
}
