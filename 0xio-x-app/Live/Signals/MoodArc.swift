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

    @Environment(\.displayScale) private var scale

    var body: some View {
        Canvas { g, size in
            let px = 1 / max(1, scale), n = max(2, dots)
            func snap(_ v: CGFloat) -> CGFloat { (v / px).rounded() * px }
            let u = size.width / 100, cx = 50 * u, cy = 50 * u, r = 44 * u
            let gap = max(1.2 * u, 1), chord = 2 * r * sin(Double.pi / Double(2 * (n - 1)))
            let s = max(2 * px, snap(min(dot * u, (chord - gap) / 1.21)))
            let mark = Int((min(100, max(0, value)) / 100 * Double(n - 1)).rounded())
            let ink: Color = dark ? .white : Color(live: 0x0B0B0B)
            for i in 0..<n {
                let t = Double(i) / Double(n - 1), a = Double.pi * (1 - t)
                let box = CGRect(x: snap(cx + r * cos(a) - s / 2), y: snap(cy - r * sin(a) - s / 2), width: s, height: s)
                let zone = MoodZone(t * 100).color(dark: dark)
                if i == mark && !number {
                    let ring = max(px, snap(s * 0.16))
                    g.fill(Path(ellipseIn: box), with: .color(ink))
                    g.fill(Path(ellipseIn: box.insetBy(dx: ring, dy: ring)), with: .color(zone))
                } else {
                    let on = i < mark || (number && i == mark)
                    g.fill(Path(roundedRect: box, cornerRadius: s * 0.25), with: .color(zone.opacity(on ? 1 : (dark ? 0.3 : 0.2))))
                }
            }
            let a = Double.pi * (1 - Double(mark) / Double(n - 1))
            if number {
                let v = Int(value.rounded()), text = Text("\(v)").font(.system(size: (v >= 100 ? 25 : 30) * u, weight: .heavy)).foregroundStyle(ink)
                g.draw(text, at: CGPoint(x: cx, y: 49 * u), anchor: .bottom)
            } else {
                let hub = 3.2 * u, line = max(px, 2.6 * u)
                let from = hub + gap + line / 2, to = r - s * 0.61 - gap - line / 2
                if to > from {
                    var p = Path()
                    p.move(to: CGPoint(x: cx + from * cos(a), y: cy - from * sin(a)))
                    p.addLine(to: CGPoint(x: cx + to * cos(a), y: cy - to * sin(a)))
                    g.stroke(p, with: .color(ink), style: StrokeStyle(lineWidth: line, lineCap: .round))
                }
                g.fill(Path(ellipseIn: CGRect(x: snap(cx - hub), y: snap(cy - hub), width: snap(2 * hub), height: snap(2 * hub))), with: .color(ink))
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
