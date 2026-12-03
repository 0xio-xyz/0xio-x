import SwiftUI
import XKit

enum MoodZone {
    case extremeFear, fear, neutral, greed, extremeGreed

    init(_ v: Double) {
        self = v <= 25 ? .extremeFear : v < 45 ? .fear : v <= 55 ? .neutral : v < 75 ? .greed : .extremeGreed
    }

    func color(dark: Bool) -> Color {
        switch self {
        case .extremeFear: Color(live: dark ? 0xFF6B7D : 0xC0263A)
        case .fear: Color(live: dark ? 0xF0A0AA : 0xB04F5D)
        case .neutral: dark ? .white : Color(live: 0x0B0B0B)
        case .greed: Color(live: dark ? 0x8FD6AD : 0x3D7D5A)
        case .extremeGreed: Color(live: dark ? 0x5FD39A : 0x0A7040)
        }
    }
}

struct MoodArc: View, Animatable {
    var value: Double
    var dots = 21
    var dot: CGFloat = 5.2
    var dark = false
    var number = false
    var viewHeight: CGFloat = 56

    nonisolated var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Canvas { g, size in
            let u = size.width / 100, cx = 50 * u, cy = 50 * u, r = 44 * u, s = dot * u
            for i in 0..<dots {
                let t = Double(i) / Double(max(1, dots - 1)), a = Double.pi * (1 - t)
                let p = CGPoint(x: cx + r * cos(a), y: cy - r * sin(a))
                let on = t * 100 <= value + 0.01
                let c = MoodZone(t * 100).color(dark: dark).opacity(on ? 1 : (dark ? 0.3 : 0.2))
                g.fill(Path(roundedRect: CGRect(x: p.x - s / 2, y: p.y - s / 2, width: s, height: s), cornerRadius: 1.3 * u), with: .color(c))
            }
            let ink: Color = dark ? .white : Color(live: 0x0B0B0B)
            let a = Double.pi * (1 - min(100, max(0, value)) / 100)
            if number {
                let text = Text("\(Int(value.rounded()))").font(.system(size: 30 * u, weight: .heavy)).foregroundStyle(ink)
                g.draw(text, at: CGPoint(x: cx, y: 49 * u), anchor: .bottom)
            } else {
                var n = Path()
                n.move(to: CGPoint(x: cx, y: cy))
                n.addLine(to: CGPoint(x: cx + (r - 12 * u) * cos(a), y: cy - (r - 12 * u) * sin(a)))
                g.stroke(n, with: .color(ink), style: StrokeStyle(lineWidth: 2.6 * u, lineCap: .round))
                g.fill(Path(ellipseIn: CGRect(x: cx - 3.2 * u, y: cy - 3.2 * u, width: 6.4 * u, height: 6.4 * u)), with: .color(ink))
                let m = CGPoint(x: cx + r * cos(a), y: cy - r * sin(a)), mr = s * 0.78
                let mark = Path(ellipseIn: CGRect(x: m.x - mr, y: m.y - mr, width: mr * 2, height: mr * 2))
                g.fill(mark, with: .color(MoodZone(value).color(dark: dark)))
                g.stroke(mark, with: .color(dark ? Color(live: 0x0B0B0B) : Color(live: 0xF2F1EC)), lineWidth: 1.6 * u)
            }
        }
        .aspectRatio(100 / viewHeight, contentMode: .fit)
        .accessibilityElement()
        .accessibilityLabel("Mood \(Int(value.rounded()))")
    }
}

struct MoodWord: View {
    let value: Int
    var size: CGFloat = 13
    var dark = false
    var body: some View {
        Text(MoodMath.word(value)).font(.system(size: size, weight: .bold)).foregroundStyle(MoodZone(Double(value)).color(dark: dark)).lineLimit(1)
    }
}

enum MoodSpring {
    static let animation = Animation.interpolatingSpring(mass: 1, stiffness: 170, damping: 26)
}

struct MoodHead: View {
    let value: Int?
    var size: CGFloat = 24
    var word: CGFloat = 13
    var dark = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 4) {
            Text(value.map(String.init) ?? " ").font(.system(size: size, weight: .heavy)).monospacedDigit().lineLimit(1).fixedSize()
            if let value { MoodWord(value: value, size: word, dark: dark).fixedSize() }
        }
    }
}

struct MoodPair: View {
    let label: String
    let value: Int?
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(live: 0x5F5E59))
            Text(value.map(String.init) ?? " ").font(.system(size: 15, weight: .bold)).monospacedDigit()
        }
        .lineLimit(1)
    }
}

struct MoodWidgetBody: View {
    enum Kind { case small, medium, circular, rectangular }
    let kind: Kind
    let board: MoodBoard?

    var body: some View {
        let v = board?.value, x = Double(v ?? 0)
        switch kind {
        case .circular:
            MoodArc(value: x, dots: 13, dot: 7, dark: true, number: v != nil).padding(.top, 6)
        case .rectangular:
            HStack(spacing: 8) {
                MoodArc(value: x, dots: 15, dot: 6.4, dark: true).frame(width: 58)
                VStack(alignment: .leading, spacing: 0) {
                    Text(v.map(String.init) ?? " ").font(.system(size: 24, weight: .heavy)).monospacedDigit()
                    if let v { MoodWord(value: v, dark: true).minimumScaleFactor(0.75) } else { Text(" ").font(.system(size: 13)) }
                }
                .foregroundStyle(.white)
                Spacer(minLength: 0)
            }
        case .medium:
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Crypto mood").font(.system(size: 13, weight: .bold)).foregroundStyle(Color(live: 0x5F5E59)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("Data by CoinGecko API").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(live: 0x5F5E59)).lineLimit(1).fixedSize()
                }
                HStack(spacing: 14) {
                    MoodArc(value: x).frame(width: 132)
                    VStack(alignment: .leading, spacing: 4) {
                        MoodHead(value: v, size: 30, word: 15)
                        MoodPair(label: "Yesterday", value: board?.yesterday)
                        MoodPair(label: "7 days ago", value: board?.daysAgo(7))
                    }
                    .foregroundStyle(Color(live: 0x0B0B0B))
                }
                .frame(maxHeight: .infinity)
            }
        case .small:
            VStack(alignment: .leading, spacing: 4) {
                Text("Crypto mood").font(.system(size: 13, weight: .bold)).foregroundStyle(Color(live: 0x5F5E59))
                MoodArc(value: x).frame(maxWidth: .infinity).padding(.top, 4)
                Spacer(minLength: 0)
                MoodHead(value: v, size: 24, word: 13).foregroundStyle(Color(live: 0x0B0B0B))
            }
        }
    }
}

struct StocksWidgetBody: View {
    let medium: Bool
    let mood: StocksMood?
    var moves = false

    var body: some View {
        let v = mood?.score, x = Double(v ?? 0)
        if medium {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Stocks mood").font(.system(size: 13, weight: .bold)).foregroundStyle(Color(live: 0x5F5E59)).lineLimit(1)
                    Spacer(minLength: 4)
                    Text("Data by CoinGecko API").font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(live: 0x5F5E59)).lineLimit(1).fixedSize()
                }
                HStack(spacing: 14) {
                    MoodArc(value: x).frame(width: 132)
                    VStack(alignment: .leading, spacing: 4) {
                        MoodHead(value: v, size: 30, word: 15)
                        if moves, let m = mood, let hi = m.stocks.first, let lo = m.stocks.last, m.stocks.count > 1 {
                            pair(hi.symbol, Self.pct(hi.change))
                            pair(lo.symbol, Self.pct(lo.change))
                        } else {
                            pair("Up", mood.map { "\($0.up) of \($0.stocks.count)" } ?? " ")
                            pair("Average", mood.map { Self.pct($0.average) } ?? " ")
                        }
                    }
                    .foregroundStyle(Color(live: 0x0B0B0B))
                }
                .frame(maxHeight: .infinity)
            }
            .opacity(mood == nil ? 0.4 : 1)
        } else {
            VStack(alignment: .leading, spacing: 4) {
                Text("Stocks mood").font(.system(size: 13, weight: .bold)).foregroundStyle(Color(live: 0x5F5E59))
                MoodArc(value: x).frame(maxWidth: .infinity).padding(.top, 4)
                Spacer(minLength: 0)
                MoodHead(value: v, size: 24, word: 13).foregroundStyle(Color(live: 0x0B0B0B))
            }
            .opacity(mood == nil ? 0.4 : 1)
        }
    }

    func pair(_ l: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(l).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color(live: 0x5F5E59))
            Text(v).font(.system(size: 15, weight: .bold)).monospacedDigit()
        }
        .lineLimit(1)
    }

    static func pct(_ m: Double) -> String { (m > 0 ? "+" : m < 0 ? "-" : "") + String(format: "%.2f%%", abs(m)) }
}
