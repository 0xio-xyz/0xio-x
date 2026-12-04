import SwiftUI
import XKit

@MainActor @Observable
final class DotStepper {
    var shown: [Dot] = []
    private var task: Task<Void, Never>?

    func retarget(_ target: [Dot], layout: DotLayout, reduceMotion: Bool) {
        task?.cancel()
        guard !reduceMotion, shown.count == target.count, !shown.isEmpty else { shown = target; return }
        let tracks = DotSchedule.tracks(shown: shown, target: target, layout: layout)
        guard !tracks.isEmpty else { return }
        let ms = DotSchedule.stepMs(tracks)
        task = Task { [weak self] in
            var k = 0
            let longest = tracks.map(\.count).max() ?? 0
            while k < longest {
                try? await Task.sleep(for: .milliseconds(Int(ms)))
                if Task.isCancelled { return }
                guard let self else { return }
                var next = self.shown
                for t in tracks where k < t.count { next[t[k]] = target[t[k]] }
                self.shown = next
                k += 1
            }
        }
    }

    func cancel() { task?.cancel() }
}

struct DotGridView: View {
    let target: [Dot]
    let layout: DotLayout
    var cellW: CGFloat = 6
    var cellH: CGFloat? = nil
    var gapX: CGFloat = 2
    var gapY: CGFloat? = nil
    var radius: CGFloat = 2
    var color: @MainActor (Dot) -> Color = X.dot

    @State private var stepper = DotStepper()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var width: CGFloat { CGFloat(layout.columns) * (cellW + gapX) - gapX }
    var height: CGFloat { CGFloat(layout.rows) * ((cellH ?? cellW) + (gapY ?? gapX)) - (gapY ?? gapX) }

    var body: some View {
        Canvas { ctx, _ in
            let ch = cellH ?? cellW, gy = gapY ?? gapX
            let px = cellW + gapX, py = ch + gy
            let dots = stepper.shown.count == target.count ? stepper.shown : target
            if layout.quad {
                let h = (cellW - 1) / 2
                let qx: [CGFloat] = [0, h + 1, 0, h + 1], qy: [CGFloat] = [0, 0, h + 1, h + 1]
                for (i, d) in dots.enumerated() {
                    let cell = i / 4, c = cell / layout.rows, r = cell % layout.rows, q = i % 4
                    let rect = CGRect(x: CGFloat(c) * px + qx[q], y: CGFloat(r) * py + qy[q], width: h, height: h)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: min(radius, h / 2)), with: .color(color(d)))
                }
            } else {
                for (i, d) in dots.enumerated() {
                    let c = i / layout.rows, r = i % layout.rows
                    let rect = CGRect(x: CGFloat(c) * px, y: CGFloat(r) * py, width: cellW, height: ch)
                    ctx.fill(Path(roundedRect: rect, cornerRadius: min(radius, min(cellW, ch) / 2)), with: .color(color(d)))
                }
            }
        }
        .frame(width: Geo.length(width), height: Geo.length(height))
        .onAppear { stepper.shown = target }
        .onChange(of: target) { _, t in stepper.retarget(t, layout: layout, reduceMotion: reduceMotion) }
        .onDisappear { stepper.cancel() }
        .accessibilityHidden(true)
    }
}

enum ColumnDots {
    static func cells(_ heights: [Int], rows: Int, lit: Dot, accentLast: Bool = true, unlit: Dot = .empty) -> [Dot] {
        var out: [Dot] = []
        out.reserveCapacity(heights.count * rows)
        for (c, h) in heights.enumerated() {
            let color: Dot = accentLast && c == heights.count - 1 ? .accent : lit
            for r in 0..<rows { out.append(rows - r <= h ? color : unlit) }
        }
        return out
    }
}

struct DotColumnsView: View {
    let series: [Double]
    let rows: Int
    var lit: Dot = .ink
    var cellW: CGFloat = 6
    var cellH: CGFloat = 6
    var gapX: CGFloat = 2
    var gapY: CGFloat = 2
    var unlit: Dot = .empty
    var unlitColor: Color? = nil

    var body: some View {
        let height = CGFloat(rows) * (cellH + gapY) - gapY
        GeometryReader { geo in
            let w = Geo.length(geo.size.width)
            let h = DotColumns.heights(series, count: Geo.columns(width: w, cell: cellW, gap: gapX), rows: rows)
            let cells = ColumnDots.cells(h, rows: rows, lit: lit, unlit: unlit)
            DotGridView(target: cells, layout: DotLayout(columns: h.count, rows: rows, anchorMiddle: false), cellW: cellW, cellH: cellH, gapX: gapX, gapY: gapY, radius: min(cellW, cellH) >= 6 ? 2 : 1.4, color: { d in
                if d == .empty, let u = unlitColor { return u }
                return d == .empty ? .clear : X.dot(d)
            })
            .frame(width: w, height: Geo.length(height), alignment: .bottomLeading)
        }
        .frame(height: Geo.length(height))
    }
}

struct Quad: View {
    enum State { case off, done, now, hiddenMark, visibleMark }
    var state: State
    var size: CGFloat = 5
    var gap: CGFloat = 2
    @SwiftUI.State private var pulse = false

    var body: some View {
        let colors: [Color] = {
            switch state {
            case .off: return Array(repeating: X.off, count: 4)
            case .done: return Array(repeating: X.ink, count: 4)
            case .now: return [X.accent, X.off, X.off, X.off]
            case .hiddenMark: return [X.accent, X.off, X.off, X.accent]
            case .visibleMark: return Array(repeating: X.ink, count: 4)
            }
        }()
        Grid(horizontalSpacing: gap, verticalSpacing: gap) {
            GridRow { cell(colors[0], 0); cell(colors[1], 1) }
            GridRow { cell(colors[2], 2); cell(colors[3], 3) }
        }
        .accessibilityHidden(true)
    }

    func cell(_ c: Color, _ i: Int) -> some View {
        RoundedRectangle(cornerRadius: size >= 7 ? 2 : 1.4)
            .fill(c)
            .frame(width: size, height: size)
            .opacity(state == .now && i == 0 ? (pulse ? 0.35 : 1) : 1)
            .animation(state == .done ? .easeOut(duration: 0.16).delay(Double(i) * 0.06) : .default, value: state == .done)
            .onAppear { if state == .now { withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { pulse = true } } }
            .onChange(of: state) { _, s in
                if s == .now { withAnimation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true)) { pulse = true } } else { pulse = false }
            }
    }
}
