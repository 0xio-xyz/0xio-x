import Foundation

public enum Dot: UInt8, Sendable {
    case empty, ink, accent, up, down, wickUp, wickDown, level, accentSoft, volumeUp, volumeDown, off, fundingUp, fundingDown, axis

    public var isOff: Bool { self == .empty || self == .off }
}

public enum DotColumns {
    public static func heights(_ s: [Double], count n: Int, rows: Int) -> [Int] {
        let w = Array(s.filter(\.isFinite).suffix(max(0, n)))
        guard rows > 0, let lo = w.min(), let hi = w.max() else { return [] }
        let sp = hi - lo == 0 ? 1 : hi - lo
        return w.map { 1 + Int((($0 - lo) / sp * Double(rows - 1)).rounded()) }
    }
}

public enum BookDots {
    public static let asksOrder = [0, 1, 2, 3]
    public static let bidsOrder = [2, 3, 0, 1]

    public static func lit(size: Double, max: Double, slots: Int) -> Int {
        guard max > 0 else { return 1 }
        return Swift.max(1, Int((size / max * Double(slots)).rounded()))
    }

    public static func units(lit n: Int, blocks: Int, ask: Bool) -> [Dot] {
        let order = ask ? asksOrder : bidsOrder
        var out = [Dot](repeating: .off, count: blocks * 4)
        for u in 0..<(blocks * 4) where u < n { out[(u / 4) * 4 + order[u % 4]] = ask ? .down : .up }
        return out
    }
}

public struct ChartLabel: Sendable, Equatable {
    public enum Kind: Sendable, Equatable { case last, entry, liquidation, newLiquidation, limit, axis }
    public var y: Double
    public let text: String
    public let kind: Kind
}

public struct ChartLevel: Sendable, Equatable {
    public let kind: ChartLabel.Kind
    public let name: String
    public let price: Double
    public init(kind: ChartLabel.Kind, name: String, price: Double) { self.kind = kind; self.name = name; self.price = price }
}

public struct ChartGrid: Sendable, Equatable {
    public let columns: Int
    public let rows: Int
    public let cells: [Dot]
    public let volumeRows: Int
    public let volume: [Dot]
    public let labels: [ChartLabel]
    public let levelRows: Set<Int>

    public static func build(candles all: [Candle], columns nc: Int, rows nr: Int, spare: Int, volumeRows vr: Int, levels: [ChartLevel], pitch: Double, cell: Double, labelGap: Double, digits: Int) -> ChartGrid {
        let n = max(1, nc - spare)
        let cs = Array(all.suffix(n))
        guard let last = cs.last else { return ChartGrid(columns: nc, rows: nr, cells: [], volumeRows: vr, volume: [], labels: [], levelRows: []) }
        var hi = cs.map(\.high).max() ?? 1, lo = cs.map(\.low).min() ?? 0
        let span0 = hi - lo
        for l in levels.sorted(by: { abs($0.price - last.close) < abs($1.price - last.close) }) where l.price > 0 && max(hi, l.price) - min(lo, l.price) <= span0 * 2.2 {
            hi = max(hi, l.price); lo = min(lo, l.price)
        }
        let pad = (hi - lo) * 0.06
        hi += pad; lo -= pad
        let rowOf: (Double) -> Int = { Int(((hi - $0) / (hi - lo) * Double(nr) - 0.5).rounded()) }
        let inRange: (Double) -> Bool = { $0 > 0 && rowOf($0) >= 0 && rowOf($0) <= nr - 1 }
        var cells = [Dot](repeating: .empty, count: nc * nr)
        var lvRows: Set<Int> = []
        let colorOf: (ChartLabel.Kind) -> Dot = { $0 == .newLiquidation ? .accent : $0 == .liquidation ? .accentSoft : .level }
        for l in levels {
            if !inRange(l.price) {
                let er = rowOf(l.price) < 0 ? 0 : nr - 1
                lvRows.insert(er)
                for c in n..<nc { cells[c * nr + er] = colorOf(l.kind) }
                continue
            }
            let r = rowOf(l.price)
            lvRows.insert(r)
            for c in stride(from: 0, to: nc, by: 2) { cells[c * nr + r] = colorOf(l.kind) }
        }
        for (c, cd) in cs.enumerated() {
            let up = cd.close >= cd.open
            let rh = max(0, rowOf(cd.high)), rl = min(nr - 1, rowOf(cd.low))
            if rh <= rl { for r in rh...rl { cells[c * nr + r] = up ? .wickUp : .wickDown } }
            let a = max(0, min(rowOf(cd.open), rowOf(cd.close))), b = min(nr - 1, max(rowOf(cd.open), rowOf(cd.close)))
            if a <= b { for r in a...b { cells[c * nr + r] = up ? .up : .down } }
        }
        let lr = min(nr - 1, max(0, rowOf(last.close)))
        lvRows.insert(lr)
        cells[(cs.count - 1) * nr + lr] = .accent
        for c in n..<nc { cells[c * nr + lr] = .accent }
        let yOf: (Int) -> Double = { Double($0) * pitch + cell / 2 }
        var labs = [ChartLabel(y: yOf(lr), text: Format.group(last.close, digits: digits), kind: .last)]
        for l in levels {
            let r = rowOf(l.price)
            let arrow = r < 0 ? " ↑" : r > nr - 1 ? " ↓" : ""
            labs.append(ChartLabel(y: yOf(max(0, min(nr - 1, r))), text: l.name + " " + Format.group(l.price, digits: digits) + arrow, kind: l.kind))
        }
        labs.sort { $0.y < $1.y }
        let H = Double(nr) * pitch - (pitch - cell)
        for i in 1..<max(1, labs.count) where labs[i].y - labs[i - 1].y < labelGap { labs[i].y = labs[i - 1].y + labelGap }
        for i in stride(from: labs.count - 1, through: 0, by: -1) {
            let lim = i == labs.count - 1 ? H - 8 : labs[i + 1].y - labelGap
            if labs[i].y > lim { labs[i].y = lim }
        }
        for r in [0, nr / 2, nr - 1] {
            let y = yOf(r)
            if labs.allSatisfy({ abs($0.y - y) >= labelGap }) {
                labs.append(ChartLabel(y: y, text: Format.group(hi - (Double(r) + 0.5) / Double(nr) * (hi - lo), digits: digits), kind: .axis))
            }
        }
        labs.sort { $0.y < $1.y }
        var vol: [Dot] = []
        if vr > 0 {
            let vmax = cs.map(\.volume).max() ?? 1
            for c in 0..<nc {
                let cd: Candle? = c < cs.count ? cs[c] : nil
                let h = cd.map { max(1, Int(($0.volume / vmax * Double(vr)).rounded())) } ?? 0
                for r in 0..<vr {
                    let level = vr - r
                    vol.append(cd != nil && level <= h ? ((cd!.close >= cd!.open) ? .volumeUp : .volumeDown) : .empty)
                }
            }
        }
        return ChartGrid(columns: nc, rows: nr, cells: cells, volumeRows: vr, volume: vol, labels: labs, levelRows: lvRows)
    }
}

public enum FundingGrid {
    public static func build(_ history: [Double], columns nc: Int, rows nr: Int) -> [Dot] {
        let fh = Array(history.suffix(nc))
        let mx = fh.map(abs).max() ?? 1
        let mid = nr / 2
        var out: [Dot] = []
        for c in 0..<nc {
            let v = c < fh.count ? fh[c] : 0
            let h = max(1, Int((abs(v) / (mx == 0 ? 1 : mx) * Double(mid)).rounded()))
            let cur = c == fh.count - 1
            for r in 0..<nr {
                var d: Dot = r == mid ? .axis : .empty
                if v >= 0 && r < mid && mid - r <= h { d = cur ? .ink : .fundingUp }
                if v < 0 && r > mid && r - mid <= h { d = cur ? .ink : .fundingDown }
                out.append(d)
            }
        }
        return out
    }
}

public struct DotLayout: Sendable, Equatable {
    public enum Sequence: Sendable, Equatable { case rows, columns }
    public let columns: Int
    public let rows: Int
    public let quad: Bool
    public let sequence: Sequence
    public let quadOrder: [[Int]]
    public let anchorMiddle: Bool
    public let levelRows: Set<Int>

    public init(columns: Int, rows: Int, quad: Bool = false, sequence: Sequence = .columns, quadOrder: [[Int]] = [], anchorMiddle: Bool = false, levelRows: Set<Int> = []) {
        self.columns = columns; self.rows = rows; self.quad = quad; self.sequence = sequence; self.quadOrder = quadOrder; self.anchorMiddle = anchorMiddle; self.levelRows = levelRows
    }
}

public enum DotSchedule {
    public static let msPerDot = 22.0
    public static let maxTrackMs = 350.0

    public static func tracks(shown: [Dot], target: [Dot], layout g: DotLayout) -> [[Int]] {
        guard shown.count == target.count else { return [] }
        let U = g.quad ? 4 : 1, nr = g.rows
        let pending = target.indices.filter { shown[$0] != target[$0] }
        let pset = Set(pending)
        let levelDots: Set<Dot> = [.level, .accent, .accentSoft]
        struct Item { let i: Int; var ord: Double; let on: Bool; let r: Int; let c: Int }
        var groups: [String: [Item]] = [:]
        var keys: [String] = []
        func add(_ k: String, _ it: Item) { if groups[k] == nil { keys.append(k) }; groups[k, default: []].append(it) }
        for i in pending {
            let cell = i / U, c = cell / nr, r = cell % nr, q = i % U, on = !target[i].isOff
            switch g.sequence {
            case .rows:
                let qo = g.quadOrder.isEmpty ? q : (g.quadOrder[r % g.quadOrder.count].firstIndex(of: q) ?? q)
                add("r\(r)", Item(i: i, ord: Double(c * U + qo), on: on, r: r, c: c))
            case .columns:
                if g.levelRows.contains(r) && (levelDots.contains(shown[i]) || levelDots.contains(target[i])) {
                    add("l\(r)", Item(i: i, ord: Double(c), on: on, r: r, c: c))
                } else {
                    add("c\(c)", Item(i: i, ord: 0, on: on, r: r, c: c))
                }
            }
        }
        var out: [[Int]] = []
        for k in keys {
            var items = groups[k] ?? []
            if k.hasPrefix("c"), let c = items.first?.c {
                var sum = 0.0, cnt = 0.0
                for r in 0..<nr { let i = c * nr + r; if !pset.contains(i) && !target[i].isOff { sum += Double(r); cnt += 1 } }
                let a = cnt > 0 ? sum / cnt : (g.anchorMiddle ? Double(nr) / 2 : Double(nr - 1))
                for j in items.indices { items[j].ord = abs(Double(items[j].r) - a) }
            }
            let offs = items.filter { !$0.on }.sorted { $0.ord > $1.ord }
            let ons = items.filter { $0.on }.sorted { $0.ord < $1.ord }
            out.append((offs + ons).map(\.i))
        }
        return out
    }

    public static func stepMs(_ tracks: [[Int]]) -> Double {
        let longest = max(1, tracks.map(\.count).max() ?? 1)
        return min(msPerDot, maxTrackMs / Double(longest))
    }
}
