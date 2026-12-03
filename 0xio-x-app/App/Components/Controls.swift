import SwiftUI
import XKit

struct Keypad: View {
    var allowDot = true
    var keyHeight: CGFloat = 56
    var keyFill: Color = .clear
    let press: (String) -> Void
    @State private var taps = 0

    let keys = ["1", "2", "3", "4", "5", "6", "7", "8", "9", ".", "0", "del"]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
            ForEach(keys, id: \.self) { k in
                Button {
                    taps += 1
                    press(k)
                } label: {
                    Group {
                        if k == "del" { XIcon(name: .delete, size: 26) } else { Text(k).font(.x(25, .medium)) }
                    }
                    .foregroundStyle(X.ink)
                    .frame(maxWidth: .infinity)
                    .frame(height: keyHeight)
                    .background(keyFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .pressable(0.95)
                .opacity(k == "." && !allowDot ? 0 : 1)
                .disabled(k == "." && !allowDot)
                .accessibilityLabel(k == "del" ? "Delete" : k == "." ? "Decimal point" : k)
            }
        }
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
    }
}

struct SlideToConfirm: View {
    let label: String
    let onConfirm: () -> Void
    @State private var x: CGFloat = 0
    @State private var dragging = false
    @State private var fired = 0

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - 68
            ZStack(alignment: .leading) {
                Capsule().fill(X.card)
                Capsule().fill(X.accent.opacity(0.18)).frame(width: x + 64)
                Text(label).font(.x(17, .bold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).padding(.leading, 40).lineLimit(1).minimumScaleFactor(0.7)
                Circle().fill(X.ink)
                    .frame(width: 56, height: 56)
                    .overlay(Image(systemName: "arrow.right").font(.x(19, .bold)).foregroundStyle(X.paper))
                    .offset(x: 4 + x)
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { v in
                                dragging = true
                                let raw = max(0, v.translation.width), c = 0.9
                                x = min(w, w * (1 - exp(-raw / (w * c))) / (1 - exp(-1 / c)))
                            }
                            .onEnded { _ in
                                dragging = false
                                if x >= w * 0.94 {
                                    withAnimation(X.easeOut) { x = w }
                                    fired += 1
                                    onConfirm()
                                } else {
                                    withAnimation(X.easeOut) { x = 0 }
                                }
                            }
                    )
            }
        }
        .frame(height: 64)
        .sensoryFeedback(.impact(weight: .medium), trigger: fired)
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { fired += 1; onConfirm() }
    }
}

struct Seg<T: Hashable>: View {
    let items: [(T, String)]
    @Binding var selection: T
    var height: CGFloat = 40
    var font: Font = .x(15, .bold)
    var pill: (T) -> Color = { _ in X.ink }
    var background: Color = X.card
    @Namespace private var ns

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { item in
                let on = item.0 == selection
                Button {
                    withAnimation(X.easeOut) { selection = item.0 }
                } label: {
                    Text(item.1)
                        .font(font)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(on ? (pill(item.0) == X.ink ? X.paper : Color.white) : X.muted)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if on { Capsule().fill(pill(item.0)).matchedGeometryEffect(id: "pill", in: ns) }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .frame(height: height)
        .background(background, in: Capsule())
        .sensoryFeedback(.selection, trigger: selection)
    }
}

struct InfoRow: View {
    let label: String
    let value: String
    var accent = false
    var color: Color? = nil
    var height: CGFloat = 40
    var valueGivesWay = false

    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(.x(15, .semibold)).foregroundStyle(X.muted).lineLimit(1)
                .layoutPriority(valueGivesWay ? 1 : 0)
            Spacer(minLength: 8)
            Text(value).font(.x(16, .bold)).foregroundStyle(color ?? (accent ? X.accent : X.ink))
                .lineLimit(1).truncationMode(.middle).minimumScaleFactor(valueGivesWay ? 1 : 0.85).monospacedDigit()
                .layoutPriority(valueGivesWay ? 0 : 1)
                .contentTransition(.numericText())
        }
        .frame(height: height)
    }
}

struct Rolling: View {
    let text: String
    var font: Font
    var color: Color = X.ink
    var tick: Double? = nil
    var onInk = false

    var body: some View {
        Group {
            if let tick { label.tickColor(tick, base: color, onInk: onInk) } else { label.foregroundStyle(color) }
        }
        .contentTransition(.numericText())
        .animation(X.easeOut, value: text)
    }

    var label: some View { Text(text).font(font).monospacedDigit().lineLimit(1) }
}

struct HiddenAmount: View {
    let text: String
    let hidden: Bool
    var font: Font
    var size: CGFloat

    var body: some View {
        if hidden {
            HStack(spacing: 0) {
                ForEach(Array(text.filter { $0 != "," }.enumerated()), id: \.offset) { _, ch in
                    if ch.isNumber {
                        RoundedRectangle(cornerRadius: size * 0.07)
                            .fill(X.ink.opacity(0.85))
                            .frame(width: size * 0.34, height: size * 0.34)
                            .frame(width: size * 0.5)
                    } else {
                        Text(String(ch)).font(font)
                    }
                }
            }
            .accessibilityLabel("Hidden")
        } else {
            Rolling(text: text, font: font)
        }
    }
}

struct FaceGlyph: View {
    var size: CGFloat = 72
    @State private var on = false
    var body: some View {
        Image(systemName: "faceid")
            .font(.system(size: size, weight: .light))
            .foregroundStyle(X.ink)
            .scaleEffect(on ? 1 : 0.8)
            .opacity(on ? 1 : 0.25)
            .onAppear { withAnimation(X.easeOut.speed(0.5)) { on = true } }
            .accessibilityLabel("Face ID")
    }
}

struct SectionTitle: View {
    let title: String
    var trailing: String? = nil
    var trailingColor: Color = X.ink
    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.x(21, .heavy)).tracking(-0.4)
            Spacer()
            if let t = trailing { Rolling(text: t, font: .x(16, .bold), color: trailingColor) }
        }
        .frame(height: 28)
        .padding(.top, 28)
        .padding(.bottom, 8)
    }
}

struct BackButton: View {
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.left").font(.x(20, .bold)).foregroundStyle(X.ink).frame(width: 44, height: 44)
        }
        .pressable(0.9)
        .accessibilityLabel("Back")
    }
}

struct DataCredit: View {
    static let url = URL(string: "https://www.coingecko.com/en/api/?utm_source=0xio-x&utm_medium=referral")!
    var body: some View {
        Button { UIApplication.shared.open(Self.url) } label: {
            Text("Data by CoinGecko API").font(.x(12, .semibold)).foregroundStyle(X.muted).lineLimit(1).minimumScaleFactor(0.8)
                .frame(height: 16, alignment: .leading)
                .padding(.vertical, 14).contentShape(Rectangle()).padding(.vertical, -14)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isLink)
    }
}
