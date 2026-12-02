import SwiftUI

extension X {
    static let upOnInk = Color(hex: 0x5FD39A)
    static let downOnInk = Color(hex: 0xFF8A96)
    static let tickHold = 1.2
    static let tickFade = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.42)
}

struct TickColor: ViewModifier {
    let value: Double
    var base: Color = X.ink
    var onInk = false
    @State private var dir = 0
    @State private var fade: Task<Void, Never>?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .foregroundStyle(dir > 0 ? (onInk ? X.upOnInk : X.up) : dir < 0 ? (onInk ? X.downOnInk : X.down) : base)
            .onChange(of: value) { old, new in
                guard old > 0, new > 0, new != old else { return }
                var t = Transaction()
                t.disablesAnimations = true
                withTransaction(t) { dir = new > old ? 1 : -1 }
                fade?.cancel()
                fade = Task {
                    try? await Task.sleep(for: .seconds(X.tickHold))
                    guard !Task.isCancelled else { return }
                    if reduceMotion { dir = 0 } else { withAnimation(X.tickFade) { dir = 0 } }
                }
            }
            .onDisappear { fade?.cancel() }
    }
}

extension View {
    func tickColor(_ value: Double, base: Color = X.ink, onInk: Bool = false) -> some View {
        modifier(TickColor(value: value, base: base, onInk: onInk))
    }
}
