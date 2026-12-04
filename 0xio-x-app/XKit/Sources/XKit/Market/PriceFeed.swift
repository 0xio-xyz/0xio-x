import Foundation

public struct Candle: Sendable, Equatable {
    public var open: Double, high: Double, low: Double, close: Double, volume: Double
    public init(open: Double, high: Double, low: Double, close: Double, volume: Double) {
        self.open = open; self.high = high; self.low = low; self.close = close; self.volume = volume
    }
}

public enum Timeframe: String, CaseIterable, Sendable { case m15 = "15m", h1 = "1h", h4 = "4h", d1 = "1d"
    var scale: Double { switch self { case .m15: 0.5; case .h1: 1; case .h4: 2; case .d1: 4.5 } }
}

public struct PriceFeed: Sendable {
    public static let seriesLength = 56
    public static let candleCount = 90

    public private(set) var prices: [String: Double]
    public private(set) var opens: [String: Double]
    public private(set) var series: [String: [Double]]
    public private(set) var candles: [String: [Timeframe: [Candle]]]
    public private(set) var funding: [String: [Double]]
    public private(set) var tick = 0
    public private(set) var ticked: Set<String> = []
    let params: FeedParams?
    let assets: [Asset]
    var rng: Mulberry32

    public init(catalog: Catalog, seed: Int = 97) {
        params = catalog.feed
        assets = catalog.assets
        rng = Mulberry32(seed: seed)
        var p: [String: Double] = [:], o: [String: Double] = [:], s: [String: [Double]] = [:], cs: [String: [Timeframe: [Candle]]] = [:], fh: [String: [Double]] = [:]
        for a in catalog.assets {
            p[a.symbol] = a.price
            o[a.symbol] = a.price / (1 + a.dayChange)
            #if DEBUG
            guard catalog.feed != nil else { continue }
            s[a.symbol] = Self.makeSeries(a, length: Self.seriesLength)
            var byTf: [Timeframe: [Candle]] = [:]
            for tf in Timeframe.allCases { byTf[tf] = Self.makeCandles(a, tf: tf, count: Self.candleCount) }
            cs[a.symbol] = byTf
            if let pp = catalog.perps[a.symbol] { fh[a.symbol] = Self.makeFunding(pp, seed: a.seed ?? 1, hours: 40) }
            #endif
        }
        prices = p; opens = o; series = s; candles = cs; funding = fh
    }

    public var priceList: Prices { Prices(prices) }

    public func change(_ s: String) -> Double {
        guard let o = opens[s], o > 0, let p = prices[s] else { return 0 }
        return p / o - 1
    }

    #if DEBUG
    static func makeSeries(_ a: Asset, length n: Int) -> [Double] {
        var r = Mulberry32(seed: (a.seed ?? 1) * 31 + 7)
        var x = [0.0]
        for i in 1..<n { x.append(x[i - 1] * 0.94 + (r.next() - 0.5) * 2 * (a.volatility ?? 0)) }
        let drift = log(1 + a.dayChange)
        return x.enumerated().map { i, v in a.price * exp(v - x[n - 1] - drift * (1 - Double(i) / Double(n - 1))) }
    }

    static func makeCandles(_ a: Asset, tf: Timeframe, count n: Int) -> [Candle] {
        var r = Mulberry32(seed: (a.seed ?? 1) * 131 + tf.rawValue.count * 17 + Int(tf.scale * 10))
        let sig = (a.volatility ?? 0) * tf.scale
        var dev = 0.0, closes: [Double] = []
        for _ in 0..<n { dev = dev * 0.9 + r.gauss() * sig; closes.append(dev) }
        let shift = closes[n - 1]
        var out: [Candle] = []
        var prev = a.price * exp(closes[0] - shift - sig)
        for i in 0..<n {
            let c = a.price * exp(closes[i] - shift)
            let w = abs(r.gauss()) * sig * 0.6 * a.price
            out.append(Candle(open: prev, high: max(prev, c) + w * r.next(), low: min(prev, c) - w * r.next(), close: c, volume: 0.3 + r.next()))
            prev = c
        }
        out[n - 1].close = a.price
        out[n - 1].high = max(out[n - 1].high, a.price)
        out[n - 1].low = min(out[n - 1].low, a.price)
        return out
    }

    static func makeFunding(_ p: PerpParams, seed: Int, hours: Int) -> [Double] {
        var r = Mulberry32(seed: seed * 53 + 3)
        var out: [Double] = []
        for _ in 0..<hours { out.append(p.funding + r.gauss() * p.fundingVolatility) }
        out[hours - 1] = p.funding
        return out
    }
    #endif

    public mutating func apply(_ quotes: [String: LiveQuote]) {
        tick += 1
        var hit: Set<String> = []
        for a in assets {
            guard let q = quotes[a.symbol], q.price > 0, q.change > -1 else { continue }
            if prices[a.symbol] != q.price { hit.insert(a.symbol) }
            prices[a.symbol] = q.price
            opens[a.symbol] = q.price / (1 + q.change)
            if var s = series[a.symbol], !s.isEmpty { s[s.count - 1] = q.price; series[a.symbol] = s }
            if var byTf = candles[a.symbol] {
                for (tf, cs) in byTf {
                    guard var c = cs.last else { continue }
                    c.close = q.price; c.high = max(c.high, q.price); c.low = min(c.low, q.price)
                    var n = cs
                    n[n.count - 1] = c
                    byTf[tf] = n
                }
                candles[a.symbol] = byTf
            }
        }
        ticked = hit
    }

    public mutating func applyHistory(_ symbol: String, _ points: [ChartPoint], range: ChartRange) {
        guard points.count > 1, let p = prices[symbol] else { return }
        if range == .day {
            var s = HistoryShape.resample(points.map(\.price), columns: Self.seriesLength)
            s[s.count - 1] = p
            series[symbol] = s
        }
        var cs = LiveParse.candles(points, every: range.timeframe.seconds, count: Self.candleCount)
        guard var last = cs.last else { return }
        last.close = p; last.high = max(last.high, p); last.low = min(last.low, p)
        cs[cs.count - 1] = last
        candles[symbol, default: [:]][range.timeframe] = cs
    }

    #if DEBUG
    public mutating func step() -> Int {
        guard let params else { return 1500 }
        tick += 1
        var hit: Set<String> = []
        for a in assets {
            guard rng.next() < 0.6 else { continue }
            let old = prices[a.symbol] ?? a.price
            let p = max(0.0001, old * (1 + rng.gauss() * (a.volatility ?? 0) * params.move))
            prices[a.symbol] = p
            hit.insert(a.symbol)
            if var s = series[a.symbol] {
                if tick % params.appendEvery == 0 { s.removeFirst(); s.append(p) } else { s[s.count - 1] = p }
                series[a.symbol] = s
            }
            if var byTf = candles[a.symbol] {
                for tf in Timeframe.allCases {
                    guard var cs = byTf[tf], !cs.isEmpty else { continue }
                    if tf == .m15 && tick % (params.appendEvery * 2) == 0 {
                        cs.removeFirst()
                        cs.append(Candle(open: p, high: p, low: p, close: p, volume: 0.05))
                    } else {
                        var c = cs[cs.count - 1]
                        c.close = p; c.high = max(c.high, p); c.low = min(c.low, p); c.volume += 0.02 + rng.next() * 0.05
                        cs[cs.count - 1] = c
                    }
                    byTf[tf] = cs
                }
                candles[a.symbol] = byTf
            }
        }
        ticked = hit
        return params.minMs + Int(rng.next() * Double(params.maxMs - params.minMs))
    }
    #endif
}

public struct BookLevel: Sendable, Equatable {
    public let price: Double
    public let size: Double
}

public struct Book: Sendable, Equatable {
    public let asks: [BookLevel]
    public let bids: [BookLevel]
    public let maxSize: Double
    public let spread: Double

    #if DEBUG
    public static func make(mark: Double, step relative: Double, base: Double, seed: Int, tick: Int, rows: Int) -> Book {
        let st = max(mark * relative, 1e-9)
        var b0 = Mulberry32(seed: seed * 7), j = Mulberry32(seed: seed * 1000 + tick)
        let a0 = (mark / st + 1e-9).rounded(.down) + 1, bb = (mark / st - 1e-9).rounded(.up) - 1
        var asks: [BookLevel] = [], bids: [BookLevel] = []
        for i in 0..<rows {
            let g = 1 + Double(i) * 0.12
            let sa = base * (0.35 + b0.next() * 0.9) * g * (0.85 + j.next() * 0.3)
            let sb = base * (0.35 + b0.next() * 0.9) * g * (0.85 + j.next() * 0.3)
            asks.append(BookLevel(price: (a0 + Double(i)) * st, size: sa))
            bids.append(BookLevel(price: (bb - Double(i)) * st, size: sb))
        }
        let mx = max(asks.map(\.size).max() ?? 1, bids.map(\.size).max() ?? 1)
        return Book(asks: asks.reversed(), bids: bids, maxSize: mx, spread: (a0 - bb) * st)
    }
    #endif
}
