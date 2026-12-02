import SwiftUI

extension X {
    static let pop = Animation.spring(response: 0.38, dampingFraction: 1)
    static let tabSpring = Animation.spring(response: 0.42, dampingFraction: 1)
    static let tabGrab = Animation.spring(response: 0.18, dampingFraction: 1)
}

struct EdgeSwipeBack: ViewModifier {
    var enabled = true
    let onBack: () -> Void
    @State private var offset: CGFloat = 0
    @State private var committing = false

    @State private var width: CGFloat = 390

    func body(content: Content) -> some View {
        content
            .offset(x: offset)
            .shadow(color: .black.opacity(offset > 0 ? 0.12 : 0), radius: 12, x: -4)
            .background(GeometryReader { g in Color.clear.onAppear { width = g.size.width } })
            .simultaneousGesture(
                DragGesture(minimumDistance: 10, coordinateSpace: .global)
                    .onChanged { v in
                        guard enabled, !committing, v.startLocation.x < 24 else { return }
                        guard offset > 0 || abs(v.translation.width) > abs(v.translation.height) else { return }
                        offset = max(0, v.translation.width)
                    }
                    .onEnded { v in
                        guard enabled, v.startLocation.x < 24, offset > 0 else { return }
                        finish(width: width, translation: v.translation.width, predicted: v.predictedEndTranslation.width)
                    },
                including: enabled ? .all : .subviews
            )
            #if DEBUG
            .onAppear { if enabled { DebugGesture.swipe(width: width, set: { offset = $0 }, finish: { finish(width: width, translation: $0, predicted: $0) }) } }
            #endif
    }

    func finish(width w: CGFloat, translation: CGFloat, predicted: CGFloat) {
        guard !committing else { return }
        if translation > w * 0.35 || (predicted > w * 0.6 && translation > 24) {
            committing = true
            withAnimation(X.pop) { offset = w }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { onBack() }
                offset = 0
                committing = false
            }
        } else {
            withAnimation(X.pop) { offset = 0 }
        }
    }
}

extension View {
    func edgeSwipeBack(enabled: Bool = true, _ onBack: @escaping () -> Void) -> some View {
        modifier(EdgeSwipeBack(enabled: enabled, onBack: onBack))
    }
}

#if DEBUG
enum DebugGesture {
    static func value(_ key: String) -> Double? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: key), i + 1 < a.count else { return nil }
        return Double(a[i + 1])
    }

    static func swipe(width: CGFloat, set: @escaping (CGFloat) -> Void, finish: @escaping (CGFloat) -> Void) {
        guard let f = value("-XSwipe") else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            let steps = 12
            for i in 1...steps {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(i) * 0.016) { set(width * f * Double(i) / Double(steps)) }
            }
            if value("-XSwipeHold") == nil {
                DispatchQueue.main.asyncAfter(deadline: .now() + Double(steps) * 0.016 + 0.05) { finish(width * f) }
            }
        }
    }
}
#endif
