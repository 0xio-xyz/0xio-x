import SwiftUI
import XKit

enum T {
    static let up = Color(live: 0x5FD39A)
    static let risk = Color(live: 0xFF8A96)
    static let value = Color(live: 0x8EA2FF)
    static let label = Color(live: 0xA9A79F)
    static let step = Color(live: 0x8F8D86)
    static let red = Color(live: 0xB3162C)
    static let green = Color(live: 0x0A7040)
    static let down = Color(live: 0xC0263A)
    static let dpill = Color(live: 0xE9E7E0)
    static let dark = Color(live: 0x1E1D1B).opacity(0.78)
    static let light = Color(live: 0xFAF9F5).opacity(0.86)
    static let widgetDark = LinearGradient(colors: [Color(live: 0x2A2823), Color(live: 0x0B0B0B)], startPoint: .top, endPoint: .bottom)

    static func url(_ host: String, _ path: String = "") -> URL {
        var c = URLComponents()
        c.scheme = Bundle.main.object(forInfoDictionaryKey: "XURLScheme") as? String ?? "oxiox"
        c.host = host
        c.path = path.isEmpty ? "" : "/" + path
        return c.url!
    }

    static func health(_ h: Double?) -> String { h.map { Format.group(min($0, 99.99), digits: 2) } ?? "0" }
}

struct DotRing: View {
    let fraction: Double
    var count = 28
    var on: Color
    var off: Color
    var dot: CGFloat = 3.2

    var body: some View {
        Canvas { ctx, size in
            let n = max(1, min(64, count)), r = min(size.width, size.height) / 2 - dot, c = CGPoint(x: size.width / 2, y: size.height / 2)
            let f = fraction.isFinite ? max(0, min(1, fraction)) : 0, lit = Int((f * Double(n)).rounded())
            for i in 0..<n {
                let a = -Double.pi / 2 + 2 * Double.pi * Double(i) / Double(n)
                let p = CGPoint(x: c.x + r * cos(a), y: c.y + r * sin(a))
                ctx.fill(Path(ellipseIn: CGRect(x: p.x - dot / 2, y: p.y - dot / 2, width: dot, height: dot)), with: .color(i < lit ? on : off))
            }
        }
        .accessibilityHidden(true)
    }
}

struct Dial: View {
    let fraction: Double
    let text: String
    var size: CGFloat
    var dark = true
    var count = 28
    var font: CGFloat?

    var body: some View {
        ZStack {
            DotRing(fraction: fraction, count: count, on: dark ? L.paper : L.ink, off: dark ? L.paper.opacity(0.22) : L.off, dot: max(2.4, size / 20))
            Text(text).font(.ts(font ?? (size * 0.3).rounded(), strong: true)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6).padding(.horizontal, size * 0.16)
        }
        .frame(width: size, height: size)
    }
}

struct LiveDots: View {
    let count: Int
    let lit: Int
    var mark: Int?
    var on: Color
    var off: Color
    var markColor: Color = L.accent
    var height: CGFloat = 8

    var body: some View {
        let n = max(1, min(64, count))
        HStack(spacing: 3) {
            ForEach(0..<n, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2).fill(i == mark ? markColor : i < lit ? on : off).frame(height: height)
            }
        }
        .accessibilityHidden(true)
    }

    static func lit(_ fraction: Double, _ n: Int) -> Int { fraction.isFinite ? max(0, min(n, Int((fraction * Double(n)).rounded()))) : 0 }
}

struct LoadDots: View {
    var dark = true
    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { i in
                Circle().fill(i == 1 ? (dark ? L.paper : L.ink) : L.muted).frame(width: 6, height: 6)
            }
        }
        .accessibilityLabel("In progress")
    }
}

struct StepRow: View {
    let names: [String]
    let done: Int
    var bad: Int?
    var dark = true

    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(names.enumerated()), id: \.offset) { i, n in
                let c: Color = i == bad ? T.risk : i < done ? (dark ? L.paper : L.ink) : i == done ? (dark ? T.value : L.accent) : T.step
                HStack(spacing: 6) {
                    Circle().fill(i == bad ? T.risk : i < done ? c : i == done ? c : (dark ? L.darkOff : L.off)).frame(width: 8, height: 8)
                    Text(n).font(.ts(12, strong: true)).foregroundStyle(c).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

struct Pair: View {
    let label: String
    let value: String
    var color: Color?
    var dark = true
    var size: CGFloat = 13

    var body: some View {
        HStack(spacing: 5) {
            Text(label).foregroundStyle(dark ? T.label : L.muted).lineLimit(1)
            Text(value).fontWeight(.bold).foregroundStyle(color ?? (dark ? L.paper : L.ink)).monospacedDigit().lineLimit(1).fixedSize()
        }
        .font(.ts(size))
    }
}

struct Pill: View {
    let text: String
    var fill: Color = L.paper.opacity(0.14)
    var ink: Color = L.paper
    var size: CGFloat = 13

    var body: some View {
        Text(text).font(.ts(size, strong: true)).monospacedDigit().foregroundStyle(ink).lineLimit(1).fixedSize()
            .padding(.horizontal, 8).frame(height: 24).background(fill, in: Capsule())
    }
}

struct AssetLogo: View {
    let symbol: String
    var size: CGFloat = 22
    var body: some View { Coin(key: symbol, size: size) }
}

enum TS3 {
    static let display: CGFloat = 26, title: CGFloat = 17, body: CGFloat = 15, value: CGFloat = 13, caption: CGFloat = 11

    static func of(_ s: CGFloat) -> CGFloat { s >= 22 ? display : s >= 16 ? title : s >= 15 ? body : s >= 13 ? value : caption }

    static func weight(_ s: CGFloat, strong: Bool) -> Font.Weight { s >= title ? .bold : s >= body ? .semibold : strong ? .semibold : .medium }
}

extension Font {
    static func ts(_ size: CGFloat, strong: Bool = false) -> Font {
        let s = TS3.of(size)
        return .system(size: s, weight: TS3.weight(s, strong: strong))
    }
}
