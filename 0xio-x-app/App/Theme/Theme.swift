import SwiftUI
import XKit

enum X {
    static let paper = Color(hex: 0xF2F1EC)
    static let sheet = Color(hex: 0xF8F7F3)
    static let card = Color(hex: 0xE9E7E0)
    static let card2 = Color(hex: 0xE0DED6)
    static let ink = Color(hex: 0x0B0B0B)
    static let muted = Color(hex: 0x5F5E59)
    static let dim = Color(hex: 0xC9C7BF)
    static let off = Color(hex: 0xDCDAD2)
    static let unlit = Color(hex: 0xDDDBD3)
    static let accent = Color(hex: 0x2347F0)
    static let up = Color(hex: 0x0A7040)
    static let down = Color(hex: 0xC0263A)
    static let upDot = Color(hex: 0x0F8A4B)
    static let upRGB = (Double(0x0F) / 255, Double(0x8A) / 255, Double(0x4B) / 255)
    static let downRGB = (Double(0xD0) / 255, Double(0x26) / 255, Double(0x3B) / 255)
    static let downDot = Color(hex: 0xD0263B)
    static let popover = Color(hex: 0xFDFCF9)
    static let raise = Color(hex: 0xFAF9F5)
    static let well = Color(hex: 0xE8E6DE)
    static let pressed = Color(hex: 0xE1DFD6)
    static let inkTop = Color(hex: 0x2A2823)
    static let fundPos = Color(hex: 0x5F5E59)
    static let fundNeg = Color(hex: 0xB9B7B0)
    static let fundMid = Color(hex: 0x8C8A83)
    static let shadow = Color(hex: 0x26221A)
    static let inkGradient = LinearGradient(colors: [inkTop, ink], startPoint: .top, endPoint: .bottom)

    static let r1: CGFloat = 24
    static let r2: CGFloat = 28

    static let easeOut = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.46)
    static let press = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.16)
    static let sheetMove = Animation.timingCurve(0.32, 0.72, 0, 1, duration: 0.42)
    static let fade = Animation.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.26)

    static func dot(_ d: Dot) -> Color {
        switch d {
        case .empty: off.opacity(0.55)
        case .ink: ink
        case .accent: accent
        case .up: upDot
        case .down: downDot
        case .wickUp: upDot.opacity(0.45)
        case .wickDown: downDot.opacity(0.45)
        case .level: ink.opacity(0.55)
        case .accentSoft: accent.opacity(0.55)
        case .volumeUp: upDot.opacity(0.6)
        case .volumeDown: downDot.opacity(0.6)
        case .off: off
        case .fundingUp: ink.opacity(0.7)
        case .fundingDown: ink.opacity(0.32)
        case .axis: ink.opacity(0.16)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

enum XType: CGFloat {
    case display = 26, title = 17, body = 15, value = 13, caption = 11

    var weight: Font.Weight {
        switch self {
        case .display, .title: .bold
        case .body: .semibold
        case .value, .caption: .medium
        }
    }
}

extension Font {
    static func x(_ type: XType, _ weight: Font.Weight? = nil) -> Font { .system(size: type.rawValue, weight: weight ?? type.weight) }
}

struct PressStyle: ButtonStyle {
    var scale: CGFloat = 0.97
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .contentShape(Rectangle())
            .scaleEffect(configuration.isPressed ? scale : 1)
            .animation(X.press, value: configuration.isPressed)
    }
}

extension View {
    func pressable(_ scale: CGFloat = 0.97) -> some View { buttonStyle(PressStyle(scale: scale)) }
}

struct RaisedShape: View {
    var radius: CGFloat
    var small = false
    var fill: Color = X.raise
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(fill)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.75), location: 0), .init(color: .white.opacity(0), location: 0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: X.shadow.opacity(0.08), radius: small ? 0.5 : 1, y: 1)
            .shadow(color: X.shadow.opacity(small ? 0.10 : 0.12), radius: small ? 4 : 10, y: small ? 3 : 8)
    }
}

struct InkShape: View {
    var radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(X.inkGradient)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(stops: [.init(color: .white.opacity(0.14), location: 0), .init(color: .white.opacity(0), location: 0.08)], startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: X.ink.opacity(0.22), radius: 1, y: 1)
            .shadow(color: X.ink.opacity(0.32), radius: 9, y: 8)
    }
}

struct WellShape: View {
    var radius: CGFloat
    var fill: Color = X.well
    var dark = false
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(fill)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .stroke(Color.black.opacity(dark ? 0.45 : 0.10), lineWidth: 3)
                    .blur(radius: 2)
                    .offset(y: 1.5)
                    .mask(RoundedRectangle(cornerRadius: radius, style: .continuous))
            }
    }
}

extension View {
    func raised(_ r: CGFloat, small: Bool = false) -> some View { background(RaisedShape(radius: r, small: small)) }
    func well(_ r: CGFloat) -> some View { background(WellShape(radius: r)) }
    func inkFill(_ r: CGFloat) -> some View { background(InkShape(radius: r)) }
}

struct DepthPress: ButtonStyle {
    var radius: CGFloat
    var ink = false
    var small = true
    var flat = false
    func makeBody(configuration: Configuration) -> some View {
        let p = configuration.isPressed && !flat
        return configuration.label
            .background {
                if flat { EmptyView() } else if p { WellShape(radius: radius, fill: ink ? X.ink : X.pressed, dark: ink) }
                else if ink { InkShape(radius: radius) }
                else { RaisedShape(radius: radius, small: small) }
            }
            .scaleEffect(p ? 0.97 : 1)
            .animation(X.press, value: p)
    }
}

struct MarkDots: View {
    var color: Color = .primary
    var body: some View {
        Grid(horizontalSpacing: 1, verticalSpacing: 1) {
            GridRow { d; d }
            GridRow { d; d }
        }
        .accessibilityHidden(true)
    }
    var d: some View { RoundedRectangle(cornerRadius: 0.6).fill(color).frame(width: 3, height: 3) }
}

struct PrimaryButton: View {
    let title: String
    var enabled = true
    var dark = true
    var height: CGFloat = 44
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.x(.body))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .center).multilineTextAlignment(.center)
                .frame(height: height)
                .foregroundStyle(enabled ? (dark ? X.paper : X.ink) : X.muted)
                .background { if !enabled { WellShape(radius: height / 2) } }
        }
        .buttonStyle(DepthPress(radius: height / 2, ink: dark, small: false, flat: !enabled))
        .disabled(!enabled)
    }
}

struct ChipButton: View {
    let title: String
    var on = false
    var height: CGFloat = 28
    var font: Font = .x(.value, .semibold)
    var mark = true
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if on && mark { MarkDots(color: X.paper) }
                Text(title).font(font).lineLimit(1).minimumScaleFactor(0.7)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .center)
            .frame(height: height)
            .foregroundStyle(on ? X.paper : X.ink)
        }
        .buttonStyle(DepthPress(radius: height / 2, ink: on))
    }
}
