import SwiftUI
import XKit

struct TrendChart: View {
    var compact = false
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var index = 0
    @State private var swapAt = Date.distantPast
    @State private var tickAt = Date.distantPast
    @State private var tickUp = true

    static let order = ["NVDA", "TSLA", "AAPL", "SPY", "BTC", "ETH", "SOL"]
    let duration = 0.9
    var margin: CGFloat { CGFloat(TickerGrid.fade) * CGFloat(TickerGrid.pitch) }

    var body: some View {
        let syms = Self.order.filter { model.catalog?.asset($0) != nil }
        let k1 = syms.isEmpty ? "" : syms[index % syms.count]
        let k0 = syms.isEmpty ? "" : syms[(index + syms.count - 1) % syms.count]
        let px = model.prices[k1], ch = model.feed?.change(k1) ?? 0
        let hold = X.tickHold + 0.42
        TimelineView(.animation(paused: Date().timeIntervalSince(swapAt) > duration && Date().timeIntervalSince(tickAt) > hold)) { ctx in
            let p = progress(ctx.date), tick = tickLevel(ctx.date)
            Canvas { g, size in draw(g, size, k0: k0, k1: k1, p: p, tick: tick) }
                .padding(EdgeInsets(top: -1, leading: -margin, bottom: -margin, trailing: -margin))
        }
        .onChange(of: px) { old, new in
            guard old > 0, new > 0, old != new else { return }
            tickUp = new > old
            tickAt = Date()
        }
        .onChange(of: index) { _, _ in tickAt = .distantPast }
        .accessibilityElement()
        .accessibilityLabel(k1 + " " + Format.price(px) + " " + Format.percent(ch))
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                if Task.isCancelled { return }
                swapAt = Date()
                index += 1
            }
        }
    }

    func progress(_ now: Date) -> Double {
        #if DEBUG
        if let f = DebugGesture.value("-XSwitchP"), index > 0 { return f }
        #endif
        if reduceMotion || index == 0 { return 1 }
        return min(1, now.timeIntervalSince(swapAt) / duration)
    }

    func tickLevel(_ now: Date) -> Double {
        let dt = now.timeIntervalSince(tickAt)
        if dt < X.tickHold { return 1 }
        if reduceMotion { return 0 }
        return max(0, 1 - (dt - X.tickHold) / 0.42)
    }

    func draw(_ g: GraphicsContext, _ size: CGSize, k0: String, k1: String, p: Double, tick: Double) {
        let w = size.width, h = size.height, P = CGFloat(TickerGrid.pitch), D = CGFloat(TickerGrid.dot), FM = TickerGrid.fade
        let L = TickerGrid.layout(width: w, height: h), cols = L.cols, rows = L.rows
        guard cols > 4, rows > TickerGrid.readoutRows + TickerGrid.gapRows + 2 else { return }
        #if DEBUG
        DebugScene.noteGrid(cols, rows)
        #endif
        let xAt: (Int) -> CGFloat = { CGFloat(L.x0) + CGFloat($0 + FM) * P }
        let yAt: (Int) -> CGFloat = { h - D - CGFloat($0 + FM) * P }
        let series: (String) -> [Int] = { k in
            TickerGrid.heights(HistoryShape.resample(Array((model.feed?.series[k] ?? []).suffix(cols)), columns: cols), rows: rows)
        }
        let A = k0.isEmpty ? [] : series(k0), B = k1.isEmpty ? [] : series(k1)
        let ca = (model.feed?.change(k0) ?? 0) >= 0, cb = (model.feed?.change(k1) ?? 0) >= 0
        func put(_ x: CGFloat, _ y: CGFloat, _ c: Color, _ a: Double = 1, _ s: CGFloat = D) {
            guard a > 0 else { return }
            var gg = g
            gg.opacity = min(1, a)
            gg.fill(Path(CGRect(x: x.rounded(), y: y.rounded(), width: s, height: s)), with: .color(c))
        }
        for c in -FM..<(cols + FM) {
            for r in -FM..<(rows + FM) {
                let d = max(c < 0 ? -c : c >= cols ? c - cols + 1 : 0, r < 0 ? -r : r >= rows ? r - rows + 1 : 0)
                if d > 0 { put(xAt(c), yAt(r), X.unlit, TickerGrid.fadeAlpha(d)) }
            }
        }
        let priceColor = tick > 0 ? mix(X.inkRGB, tickUp ? X.upTextRGB : X.downTextRGB, tick) : X.ink
        func glyphs(_ k: String, _ al: Double, _ jitter: Double) {
            guard al > 0 else { return }
            let lines = TickerGrid.lines(symbol: k, price: model.prices[k], change: model.feed?.change(k) ?? 0)
            let up = (model.feed?.change(k) ?? 0) >= 0
            var rng = Mulberry32(seed: 29)
            let lx = xAt(0), ly = yAt(rows - 1), td = D / 2
            for (li, t) in lines.enumerated() {
                for px in TickerGrid.pixels(t) {
                    let sx = px.x, sy = li * 9 + px.y, ci = px.x / 6
                    let jx = (rng.next() - 0.5) * 10 * jitter, jy = -(4 + rng.next() * 10) * jitter
                    let color: Color = li == 1 ? (up ? X.upDot : X.downDot) : ci < k.count ? X.ink : (k == k1 ? priceColor : X.ink)
                    put(lx + CGFloat(sx >> 1) * P + CGFloat(sx & 1) * td + jx, ly + CGFloat(sy >> 1) * P + CGFloat(sy & 1) * td + jy, color, al, td)
                }
            }
        }
        if p >= 1 || A.count != cols || B.count != cols {
            for c in 0..<cols {
                for r in 0..<rows { put(xAt(c), yAt(r), c < B.count && r < B[c] ? (c == cols - 1 ? X.accent : (cb ? X.upDot : X.downDot)) : X.unlit) }
            }
            if !k1.isEmpty && model.prices[k1] > 0 { glyphs(k1, 1, 0) }
            return
        }
        let e = p < 0.5 ? 4 * p * p * p : 1 - pow(-2 * p + 2, 3) / 2
        let lift = sin(Double.pi * p)
        var rng = Mulberry32(seed: 13)
        for c in 0..<cols { for r in 0..<rows { put(xAt(c), yAt(r), X.unlit) } }
        let mixed = mix(ca ? X.upRGB : X.downRGB, cb ? X.upRGB : X.downRGB, e)
        let ceiling = yAt(L.topRow)
        for c in 0..<cols {
            let n = max(A[c], B[c])
            for k in 0..<n {
                let ra = min(k, A[c] - 1), rb = min(k, B[c] - 1)
                let al = (k < A[c] ? 1 - e : 0) + (k < B[c] ? e : 0)
                let jx = (rng.next() - 0.5) * 10 * lift, jy = -(4 + rng.next() * 10) * lift
                let y = yAt(ra) + (yAt(rb) - yAt(ra)) * e
                put(xAt(c) + jx, max(ceiling, y + jy), c == cols - 1 ? X.accent : mixed, al)
            }
        }
        glyphs(k0, 1 - e, lift)
        glyphs(k1, e, lift)
    }

    func mix(_ a: (Double, Double, Double), _ b: (Double, Double, Double), _ t: Double) -> Color {
        Color(.sRGB, red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t)
    }
}

extension X {
    static let inkRGB = (Double(0x0B) / 255, Double(0x0B) / 255, Double(0x0B) / 255)
    static let upTextRGB = (Double(0x0A) / 255, Double(0x70) / 255, Double(0x40) / 255)
    static let downTextRGB = (Double(0xC0) / 255, Double(0x26) / 255, Double(0x3A) / 255)
}

struct PasskeyOffer: View {
    let email: String
    let busy: Bool
    let create: () -> Void
    let skip: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            XIcon(name: .passkey, size: 40)
                .frame(width: 88, height: 88)
                .raised(26)
                .padding(.bottom, 20)
            Text("Create a passkey").font(.x(.display)).multilineTextAlignment(.center).minimumScaleFactor(0.7)
            Text(email).font(.x(.body, .medium)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.middle).padding(.top, 12)
            Spacer()
            VStack(spacing: 8) {
                PrimaryButton(title: "Create passkey", enabled: !busy, height: 48, action: create)
                Button(action: skip) {
                    Text("Not now").font(.x(.title, .semibold)).foregroundStyle(X.ink).frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center).frame(height: 48)
                }
                .pressable()
                .disabled(busy)
            }
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 24)
    }
}
