import SwiftUI
import XKit

struct XIcon: View {
    let name: IconName
    var size: CGFloat = 22
    var color: Color = X.ink

    var body: some View {
        Canvas { ctx, sz in
            let s = sz.width / 20
            ctx.scaleBy(x: s, y: s)
            let box = BrandGeometry.Box(x: 0, y: 0, width: 20, height: 20)
            let path: (String) -> Path = { SVGShape(paths: [$0], box: box, evenOdd: false).path(in: CGRect(x: 0, y: 0, width: 20, height: 20)) }
            let round = { (w: CGFloat) in StrokeStyle(lineWidth: w, lineCap: .round, lineJoin: .round) }
            if name == .star {
                for p in name.parts { if case .body(let d) = p { ctx.stroke(path(d), with: .color(color), style: StrokeStyle(lineWidth: 1.8, lineJoin: .round)) } }
                return
            }
            for p in name.parts {
                switch p {
                case .body(let d), .fill(let d), .beak(let d): ctx.fill(path(d), with: .color(color))
                case .hairBody(let d): ctx.stroke(path(d), with: .color(color), style: StrokeStyle(lineWidth: 1.6))
                case .thick(let d): ctx.stroke(path(d), with: .color(color), style: round(2.8))
                case .hair(let d): ctx.stroke(path(d), with: .color(color), style: round(1.4))
                default: break
                }
            }
            ctx.blendMode = .clear
            for p in name.parts {
                switch p {
                case .cut(let d, let thick): ctx.stroke(path(d), with: .color(.black), style: round(thick ? 2.6 : 1.3))
                case .cutFill(let d): ctx.fill(path(d), with: .color(.black))
                case .slashCut(let d): ctx.stroke(path(d), with: .color(.black), style: round(2.4))
                default: break
                }
            }
        }
        .frame(width: size, height: size)
        .drawingGroup()
        .accessibilityHidden(true)
    }
}
