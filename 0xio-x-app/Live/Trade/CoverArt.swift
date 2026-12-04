import SwiftUI
import XKit

extension PredictCover.HSL {
    var color: Color {
        let l = self.l, s = self.s
        let v = l + s * min(l, 1 - l)
        return Color(hue: h / 360, saturation: v == 0 ? 0 : 2 * (1 - l / v), brightness: v)
    }
}

struct CoverCanvas: View {
    let seed: String

    var body: some View {
        let art = PredictCover(seed: seed)
        Canvas { ctx, size in
            let rows = PredictCover.rows, h = Geo.length(size.height), w = Geo.length(size.width), cell = h / CGFloat(rows)
            guard cell > 0, w > 0 else { return }
            let cols = PredictCover.columns(width: Double(w), height: Double(h))
            let shift = (CGFloat(cols) * cell - w) / 2
            let roles = art.roles(columns: cols)
            let fills = [PredictCover.Role.field, .main, .inner, .dot].reduce(into: [Character: Color]()) { $0[$1.rawValue] = art.color($1).color }
            for r in 0..<rows {
                for c in 0..<cols {
                    let rect = CGRect(x: CGFloat(c) * cell + cell * 0.14 - shift, y: CGFloat(r) * cell + cell * 0.14, width: cell * 0.72, height: cell * 0.72)
                    guard rect.maxX > 0, rect.minX < w else { continue }
                    ctx.fill(Path(roundedRect: rect, cornerRadius: cell * 0.2), with: .color(fills[roles[r][c].rawValue] ?? .clear))
                }
            }
        }
        .background(art.ground.color)
        .accessibilityHidden(true)
    }
}

struct CoverArt: View {
    let seed: String
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat = 0
    var round = false

    var body: some View {
        CoverCanvas(seed: seed)
            .frame(width: Geo.length(width), height: Geo.length(height))
            .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)))
    }
}
