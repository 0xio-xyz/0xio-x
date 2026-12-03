import SwiftUI
import XKit

struct WindowShape: Shape {
    var scale: CGFloat
    var shift: CGFloat

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(scale, shift) }
        set { scale = newValue.first; shift = newValue.second }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        let side: CGFloat = 242
        let box = CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
        let o = CGPoint(x: box.minX + side * BrandGeometry.windowOrigin.x / 100, y: box.minY + side * BrandGeometry.windowOrigin.y / 100)
        let mark = SVGShape(paths: [BrandGeometry.mark], box: BrandGeometry.markBox).path(in: box)
        let t = CGAffineTransform(translationX: -o.x, y: -o.y).concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: o.x, y: o.y + shift))
        var p = Path(rect.insetBy(dx: -20, dy: -20))
        p.addPath(mark.applying(t))
        return p
    }
}

struct LaunchView: View {
    let ready: () -> Bool
    let reveal: () -> Void
    let done: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var iconScale: CGFloat = 1
    @State private var iconShown = true
    @State private var windowShown = false
    @State private var scale: CGFloat = 0.86
    @State private var shift: CGFloat = 0
    @State private var fade = 1.0

    var body: some View {
        ZStack {
            if windowShown {
                WindowShape(scale: scale, shift: shift).fill(X.paper, style: FillStyle(eoFill: true))
            }
            if iconShown {
                ZStack {
                    X.paper
                    MarkView(size: 242).scaleEffect(iconScale)
                }
            }
        }
        .opacity(fade)
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .task { await run() }
    }

    func run() async {
        try? await Task.sleep(for: .milliseconds(450))
        let limit = Date().addingTimeInterval(8)
        while !ready(), Date() < limit { try? await Task.sleep(for: .milliseconds(80)) }
        if reduceMotion {
            withAnimation(.easeOut(duration: 0.26)) { fade = 0 }
            try? await Task.sleep(for: .milliseconds(280))
            done()
            return
        }
        withAnimation(.timingCurve(0.4, 0, 0.6, 1, duration: 0.22)) { iconScale = 0.86 }
        try? await Task.sleep(for: .milliseconds(220))
        windowShown = true
        iconShown = false
        reveal()
        withAnimation(.timingCurve(0.7, 0, 0.2, 1, duration: 0.62)) { scale = 16; shift = -14 }
        try? await Task.sleep(for: .milliseconds(640))
        done()
    }
}
