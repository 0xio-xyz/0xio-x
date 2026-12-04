import SwiftUI
import XKit

struct HomeTotal: View {
    var compact = false
    @Environment(AppModel.self) private var model
    @State private var range: HistoryRange = .day
    @State private var shapes: [HistoryRange: [Double]] = [:]
    @State private var scrub: Double?
    @State private var loading = false
    @State private var pulseAt = Date.distantPast

    var body: some View {
        let c = model.catalog, p = model.plainPortfolio, px = model.prices
        let total = model.totalValue ?? 0, now = Int64(model.now.timeIntervalSince1970)
        let day = c.map { Valuation.dayChange(p, px, $0, opens: model.feed?.opens ?? [:]) } ?? 0
        let ranges = model.chainSession ? HistoryRange.allCases.filter { model.portfolioHistory.available($0, now: now) } : HistoryRange.allCases
        let real = model.chainSession && range != .day ? model.portfolioHistory.series(range, now: now, current: total) : nil
        let series = real?.values ?? seriesFor(total, p)
        let idx = scrub.map { Int(($0 * Double(max(0, series.count - 1))).rounded()) }
        let shown = idx.map { series[$0] } ?? total
        let delta = idx.map { series[$0] - (series.first ?? 0) } ?? (range == .day ? day : total - (series.first ?? total))
        let suffix = idx.map { i in (range == .day ? " at " : " on ") + (real.map { label($0.times[i]) } ?? when(back: series.count - 1 - i)) } ?? range.suffix
        let empty = total < 0.01
        VStack(alignment: .leading, spacing: 0) {
            if compact {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Rolling(text: Format.usd(shown), font: .x(.display)).tracking(-0.6).minimumScaleFactor(0.6)
                        .opacity(model.pricesUnavailable ? 0.45 : 1)
                    Spacer(minLength: 0)
                    if model.pricesUnavailable {
                        Text("Prices unavailable").font(.x(.body, .medium)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
                    } else {
                        Rolling(text: Format.signedUSD(delta) + suffix, font: .x(.body, .medium), color: delta >= 0 ? X.up : X.down).fixedSize()
                    }
                }
                .frame(height: 34)
                .padding(.top, 12)
            } else {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("Total").font(.x(.body, .medium)).foregroundStyle(X.muted)
                    Spacer(minLength: 8)
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(X.accent).frame(width: 8, height: 8)
                        Text("Prices unavailable").font(.x(.value)).foregroundStyle(X.muted).lineLimit(1).minimumScaleFactor(0.7)
                    }
                    .opacity(model.pricesUnavailable ? 1 : 0)
                    .accessibilityHidden(!model.pricesUnavailable)
                }
                .frame(height: 20)
                Rolling(text: Format.usd(shown), font: .x(.display)).tracking(-0.6).frame(height: 34).minimumScaleFactor(0.6)
                    .opacity(model.pricesUnavailable ? 0.45 : 1)
                HStack(spacing: 0) {
                    Rolling(text: Format.signedUSD(delta), font: .x(.body), color: delta >= 0 ? X.up : X.down)
                    Text(suffix).font(.x(.body)).foregroundStyle(delta >= 0 ? X.up : X.down).lineLimit(1).minimumScaleFactor(0.8)
                }
                .opacity(model.pricesUnavailable ? 0.45 : 1)
            }
            .padding(.top, 14)
            }
            GeometryReader { g in
                TimelineView(.animation(paused: Date().timeIntervalSince(pulseAt) > 0.7)) { ctx in
                    let pa = max(0, 1 - ctx.date.timeIntervalSince(pulseAt) / 0.7)
                    Canvas { gc, size in CH2.draw(gc, size, series, scrub: scrub, pulse: pa) }
                }
                .opacity(loading ? 0.4 : 1)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0)
                    .onChanged { v in if !empty { scrub = min(1, max(0, Double(v.location.x / max(1, g.size.width)))) } }
                    .onEnded { _ in scrub = nil })
            }
            .frame(height: compact ? 80 : 96)
            .padding(.top, compact ? 10 : 18)
            .opacity(model.pricesUnavailable ? 0.45 : 1)
            .sensoryFeedback(.selection, trigger: idx)
            .accessibilityElement()
            .accessibilityLabel("Total chart")
            .accessibilityValue(Format.usd(shown))
            PSeg(items: ranges.map { ($0, $0.label) }, selection: $range, font: .x(.value))
                .padding(.top, 12)
                .opacity(ranges.count < 2 ? 0 : empty ? 0.5 : 1)
                .allowsHitTesting(!empty && ranges.count > 1)
                .accessibilityHidden(ranges.count < 2)
        }
        .onChange(of: ranges) { _, rs in if !rs.contains(range) { range = .day } }
        .onChange(of: range) { _, r in
            loading = true
            Task {
                if shapes[r] == nil, r != .day, !model.chainSession, let s = model.scope, let a = try? await model.provider.history(for: s, range: r) { shapes[r] = a }
                try? await Task.sleep(for: .milliseconds(600))
                loading = false
            }
        }
        .onChange(of: model.tick) { _, _ in pulseAt = Date() }
    }

    func seriesFor(_ total: Double, _ p: Portfolio) -> [Double] {
        if range == .day {
            let held = p.holdings.compactMap { k, q in model.feed?.series[k].flatMap { $0.count == PriceFeed.seriesLength && q > 0 ? ($0, q) : nil } }
            guard !held.isEmpty else { return [total] }
            return (0..<PriceFeed.seriesLength).map { i in total + held.reduce(0) { $0 + $1.1 * ($1.0[i] - ($1.0.last ?? 0)) } }
        }
        let shape = shapes[range] ?? []
        return shape.isEmpty ? [total] : shape.map { $0 * total }
    }

    func label(_ t: Int64) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = range.rawValue >= HistoryRange.year.rawValue ? "MMM d, yyyy" : range == .week ? "MMM d HH:mm" : "MMM d"
        return f.string(from: Date(timeIntervalSince1970: TimeInterval(t)))
    }

    func when(back: Int) -> String {
        let t = Date().addingTimeInterval(-Double(back) * range.stepSeconds)
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = range == .day ? "HH:mm" : (range.rawValue >= HistoryRange.year.rawValue ? "MMM d, yyyy" : "MMM d")
        return f.string(from: t)
    }
}

enum CH2 {
    static func draw(_ g: GraphicsContext, _ size: CGSize, _ series: [Double], scrub: Double?, pulse: Double) {
        let a = series.filter(\.isFinite), w = Geo.length(size.width), h = Geo.length(size.height)
        let cols = Int((w + 1) / 4), rows = Int((h + 1) / 4)
        guard cols > 1, rows > 3 else { return }
        let x0 = ((w - (CGFloat(cols) * 4 - 1)) / 2).rounded()
        func dot(_ c: Int, _ r: Int, _ color: Color) {
            g.fill(Path(CGRect(x: x0 + CGFloat(c) * 4, y: h - CGFloat(r + 1) * 4 + 1, width: 3, height: 3)), with: .color(color))
        }
        guard a.count >= 2 else { for c in 0..<cols { dot(c, 0, X.off) }; return }
        let m = HistoryShape.resample(a, columns: cols)
        let lo = m.min() ?? 0, hi = m.max() ?? 1, top = max(1, rows - 3)
        let rr = m.map { hi - lo < 1e-12 ? top / 2 : Geo.row($0, lo: lo, hi: hi, rows: top + 1) }
        let up = (a.last ?? 0) >= (a.first ?? 0)
        let tone = up ? X.up : X.down, fill = (up ? X.up : X.down).opacity(0.2)
        let sc = scrub.map { Int((Geo.unit($0) * Double(cols - 1)).rounded()) } ?? -1
        for c in 0..<cols {
            let faded = sc >= 0 && c > sc, r0 = rr[c], r1 = c > 0 ? rr[c - 1] : r0
            for r in 0..<min(r0, r1) where (r + c) % 2 == 0 { dot(c, r, faded ? X.off : fill) }
            for r in min(r0, r1)...max(r0, r1) { dot(c, r, faded ? X.off : tone) }
        }
        if sc >= 0 {
            for r in stride(from: 0, to: rows, by: 2) {
                g.fill(Path(CGRect(x: x0 + CGFloat(sc) * 4 + 1, y: h - CGFloat(r + 1) * 4 + 2, width: 1, height: 1)), with: .color(X.ink))
            }
        }
        let ex = x0 + CGFloat(cols - 1) * 4 - 2, ey = h - CGFloat(rr[cols - 1] + 1) * 4 - 1
        g.fill(Path(CGRect(x: ex, y: ey, width: 7, height: 7)), with: .color(X.accent))
        if pulse > 0 {
            var gg = g
            gg.opacity = pulse * 0.35
            let e = 2 + 8 * (1 - pulse)
            gg.fill(Path(CGRect(x: ex - e, y: ey - e, width: 7 + 2 * e, height: 7 + 2 * e)), with: .color(X.accent))
        }
    }
}
