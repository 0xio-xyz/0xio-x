import SwiftUI
import XKit

struct SVGShape: Shape {
    let paths: [String]
    let box: BrandGeometry.Box
    var evenOdd = true

    nonisolated func path(in rect: CGRect) -> Path {
        let s = min(rect.width / box.width, rect.height / box.height)
        let ox = rect.minX + (rect.width - box.width * s) / 2 - box.x * s
        let oy = rect.minY + (rect.height - box.height * s) / 2 - box.y * s
        let pt: (XKit.Point) -> CGPoint = { CGPoint(x: ox + $0.x * s, y: oy + $0.y * s) }
        var p = Path()
        for d in paths {
            for c in SVGPath.parse(d) {
                switch c {
                case .move(let a): p.move(to: pt(a))
                case .line(let a): p.addLine(to: pt(a))
                case .quad(let a, let c1): p.addQuadCurve(to: pt(a), control: pt(c1))
                case .cubic(let a, let c1, let c2): p.addCurve(to: pt(a), control1: pt(c1), control2: pt(c2))
                case .close: p.closeSubpath()
                }
            }
        }
        return p
    }
}

struct MarkView: View {
    var size: CGFloat
    var color: Color = X.ink

    var body: some View {
        SVGShape(paths: [size <= 20 ? BrandGeometry.mark16 : BrandGeometry.mark], box: BrandGeometry.markBox)
            .fill(color, style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct Lockup: View {
    var height: CGFloat
    var color: Color = X.ink

    var body: some View {
        let b = BrandGeometry.lockupBox
        ZStack {
            SVGShape(paths: [BrandGeometry.mark], box: b).fill(color, style: FillStyle(eoFill: true))
            SVGShape(paths: [BrandGeometry.word], box: b, evenOdd: false).fill(color)
            SVGShape(paths: BrandGeometry.x, box: b, evenOdd: false).fill(color)
        }
        .frame(width: height * b.width / b.height, height: height)
        .accessibilityElement()
        .accessibilityLabel("0xio X")
    }
}

struct AvatarMark: View {
    var size: CGFloat
    var body: some View {
        Circle().fill(X.ink)
            .frame(width: size, height: size)
            .overlay(MarkView(size: size * 0.58, color: X.paper))
    }
}

struct CoinIcon: View {
    let symbol: String
    var size: CGFloat = 40
    @Environment(AppModel.self) private var model

    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(stops: [.init(color: Color(hex: 0xFBFAF6), location: 0), .init(color: Color(hex: 0xE2E0D8), location: 0.62), .init(color: Color(hex: 0xCFCCC3), location: 1)],
                                         center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size * 0.75))
            if let i = model.logos.image(symbol) {
                Image(uiImage: i).resizable().interpolation(.high).scaledToFill().transition(.opacity)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .animation(X.fade, value: model.logos.image(symbol) != nil)
        .accessibilityHidden(true)
    }
}
