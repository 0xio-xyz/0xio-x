import SwiftUI
import XKit

extension X {
    static let yesTint = Color(hex: 0xDFE9E0)
    static let noTint = Color(hex: 0xF1DCDE)
    static let cardLight = Color(hex: 0xF9F8F4)
    static let inkMuted = Color(hex: 0xB4B2AA)
    static let yesOnInk = Color(hex: 0x58C98C)
    static let offKey = Color(hex: 0x8F8E88)
}

extension Font {
    static func serif(_ size: CGFloat, _ weight: Font.Weight = .bold) -> Font { .system(size: size, weight: weight, design: .serif) }
    static func mono(_ size: CGFloat, _ weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

enum PredictFormat {
    static let when: DateFormatter = utc("MMM d HH:mm 'UTC'")
    static let dayFormat: DateFormatter = utc("MMM d")

    static func utc(_ f: String) -> DateFormatter {
        let d = DateFormatter()
        d.locale = Locale(identifier: "en_US_POSIX")
        d.timeZone = TimeZone(identifier: "UTC")
        d.dateFormat = f
        return d
    }

    static func date(_ t: Int64) -> Date { Date(timeIntervalSince1970: TimeInterval(t)) }
    static func stamp(_ t: Int64) -> String { when.string(from: date(t)) }
    static func day(_ t: Int64) -> String { dayFormat.string(from: date(t)) }
    static func cents(_ p: Double) -> String { Format.group((min(max(p, 0), 1) * 100).rounded(), digits: 0) + "¢" }
    static func pct(_ p: Double) -> String { Format.group((min(max(p, 0), 1) * 100).rounded(), digits: 0) + "%" }
    static func usdc(_ v: UInt64) -> String { Format.group(PredictUnits.usdc(v), digits: 2) }
    static func usd(_ v: UInt64) -> String { Format.usd(PredictUnits.usdc(v)) }
    static func shares(_ v: UInt64) -> String { Format.group(PredictUnits.usdc(v), digits: 2) }
    static func sol(_ v: UInt64) -> String {
        let s = PredictUnits.sol(v)
        return s == 0 ? "0" : s < 0.0001 ? String(format: "%.6f", s) : String(format: "%.5f", s).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
    }
    static func mid(_ a: String) -> String { a.count > 10 ? String(a.prefix(4)) + "..." + String(a.suffix(4)) : a }
    static func pool(_ v: UInt64) -> String { usd(v) }
    static func ends(_ m: ChainMarket, _ now: Date) -> String { left(m.endTS - Int64(now.timeIntervalSince1970)) }

    static func left(_ s: Int64) -> String {
        let s = max(0, s), h = s / 3600
        return h >= 48 ? "\(h / 24)d left" : h >= 1 ? "\(h)h left" : "\(max(1, (s + 59) / 60))m left"
    }

    static func clock(_ s: Int64) -> String {
        let s = max(0, s)
        return String(format: "%02lld:%02lld:%02lld", s / 3600, (s / 60) % 60, s % 60)
    }

    static func ran(_ m: ChainMarket) -> String {
        let s = m.endTS - m.startTS
        if s >= 2 * 86400 { return "\(Int((Double(s) / 86400).rounded())) days" }
        if s >= 2 * 3600 { return "\(Int((Double(s) / 3600).rounded())) hours" }
        if s >= 3600 { return "1 hour" }
        return "\(Int((Double(s) / 60).rounded())) min"
    }

    static func price(_ v: Double) -> String { Format.usd(v, digits: Format.priceDigits(v)) }
}

extension PredictCover.HSL {
    var color: Color {
        let l = self.l, s = self.s
        let v = l + s * min(l, 1 - l)
        return Color(hue: h / 360, saturation: v == 0 ? 0 : 2 * (1 - l / v), brightness: v)
    }
}

struct CoverArt: View {
    let seed: String
    var width: CGFloat
    var height: CGFloat
    var radius: CGFloat = 0
    var round = false

    var body: some View {
        let art = PredictCover(seed: seed)
        Canvas { ctx, size in
            let rows = PredictCover.rows, cell = size.height / CGFloat(rows)
            let cols = PredictCover.columns(width: Double(size.width), height: Double(size.height))
            let shift = (CGFloat(cols) * cell - size.width) / 2
            let roles = art.roles(columns: cols)
            let fills = [PredictCover.Role.field, .main, .inner, .dot].reduce(into: [Character: Color]()) { $0[$1.rawValue] = art.color($1).color }
            for r in 0..<rows {
                for c in 0..<cols {
                    let rect = CGRect(x: CGFloat(c) * cell + cell * 0.14 - shift, y: CGFloat(r) * cell + cell * 0.14, width: cell * 0.72, height: cell * 0.72)
                    guard rect.maxX > 0, rect.minX < size.width else { continue }
                    ctx.fill(Path(roundedRect: rect, cornerRadius: cell * 0.2), with: .color(fills[roles[r][c].rawValue] ?? .clear))
                }
            }
        }
        .frame(width: width, height: height)
        .background(art.ground.color)
        .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)))
        .accessibilityHidden(true)
    }
}

struct FlexCover: View {
    let seed: String
    var radius: CGFloat = 0
    var body: some View {
        GeometryReader { g in CoverArt(seed: seed, width: g.size.width, height: g.size.height, radius: radius) }
    }
}

struct QuadDots: View {
    let columns: Int
    let lit: Int
    var on: Color
    var off: Color
    var rows = 2

    static func fit(_ width: CGFloat) -> Int { max(8, Int((width + 1.5) / 4.5)) }

    var body: some View {
        Canvas { ctx, _ in
            for c in 0..<columns {
                for k in 0..<rows {
                    let i = c * rows + k
                    ctx.fill(Path(roundedRect: CGRect(x: CGFloat(c) * 4.5, y: CGFloat(k) * 4.5, width: 3, height: 3), cornerRadius: 0.6), with: .color(i < lit ? on : off))
                }
            }
        }
        .frame(width: max(0, CGFloat(columns) * 4.5 - 1.5), height: CGFloat(rows) * 4.5 - 1.5)
        .accessibilityHidden(true)
    }
}

struct PredictMeter: View {
    let fraction: Double
    var dark = false
    var body: some View {
        GeometryReader { g in
            let n = QuadDots.fit(g.size.width)
            QuadDots(columns: n, lit: Int((min(1, max(0, fraction)) * Double(n * 2)).rounded()), on: dark ? X.paper : X.upDot, off: dark ? X.paper.opacity(0.16) : X.off)
        }
        .frame(height: 8)
        .animation(X.easeOut, value: fraction)
    }
}

struct DotLine: View {
    let points: [Double]
    let reference: Double
    var dark = false

    var body: some View {
        Canvas { ctx, size in
            guard points.count > 1 else { return }
            let w = size.width, h = size.height
            let lo = min(points.min() ?? reference, reference), hi = max(points.max() ?? reference, reference)
            let px = { (i: Int) in 4 + CGFloat(i) * (w - 8) / CGFloat(points.count - 1) }
            let py = { (v: Double) in 4 + CGFloat((hi - v) / (hi - lo == 0 ? 1 : hi - lo)) * (h - 8) }
            var x: CGFloat = 4
            while x < w - 4 {
                ctx.fill(Path(roundedRect: CGRect(x: x, y: py(reference) - 1, width: 2, height: 2), cornerRadius: 0.5), with: .color(dark ? X.paper.opacity(0.3) : X.ink.opacity(0.22)))
                x += 6
            }
            for (i, v) in points.enumerated() {
                let y = py(v), c = v < reference ? X.downDot : X.upDot
                ctx.fill(Path(roundedRect: CGRect(x: px(i) - 1.5, y: y - 1.5, width: 3, height: 3), cornerRadius: 0.6), with: .color(c))
                var k = y + 4.5
                while k < h - 2 { ctx.fill(Path(roundedRect: CGRect(x: px(i) - 1, y: k, width: 2, height: 2), cornerRadius: 0.5), with: .color(c.opacity(0.12))); k += 4.5 }
            }
            let last = points[points.count - 1]
            ctx.fill(Path(ellipseIn: CGRect(x: px(points.count - 1) - 4, y: py(last) - 4, width: 8, height: 8)), with: .color(last < reference ? X.downDot : X.upDot))
        }
        .accessibilityHidden(true)
    }
}

struct WindowChart: View {
    let points: [Double]
    let target: Double
    let window: ClosedRange<Int>
    var color: Color = X.downDot

    var body: some View {
        Canvas { ctx, size in
            guard points.count > 1 else { return }
            let w = size.width, h = size.height, n = points.count
            let lo = (points.min() ?? target) - 0.4, hi = max(points.max() ?? target, target) + 0.3
            let px = { (i: Int) in 6 + CGFloat(i) * (w - 12) / CGFloat(n - 1) }
            let py = { (v: Double) in 6 + CGFloat((hi - v) / (hi - lo)) * (h - 12) }
            let a = max(0, window.lowerBound), b = min(n - 1, window.upperBound)
            ctx.fill(Path(roundedRect: CGRect(x: px(a), y: 0, width: px(b) - px(a), height: h), cornerRadius: 8), with: .color(X.ink.opacity(0.05)))
            var x: CGFloat = 6
            while x < w - 6 {
                ctx.fill(Path(roundedRect: CGRect(x: x, y: py(target) - 1, width: 2.4, height: 2), cornerRadius: 0.5), with: .color(X.ink.opacity(0.35)))
                x += 6
            }
            for (i, v) in points.enumerated() {
                let y = py(v), on = i >= a && i <= b
                ctx.fill(Path(roundedRect: CGRect(x: px(i) - 1.5, y: y - 1.5, width: 3, height: 3), cornerRadius: 0.6), with: .color(on ? color : X.ink.opacity(0.25)))
                guard on else { continue }
                var k = y + 4.5
                while k < h - 2 { ctx.fill(Path(roundedRect: CGRect(x: px(i) - 1, y: k, width: 2, height: 2), cornerRadius: 0.5), with: .color(color.opacity(0.12))); k += 4.5 }
            }
            ctx.fill(Path(ellipseIn: CGRect(x: px(b) - 4, y: py(points[b]) - 4, width: 8, height: 8)), with: .color(color))
        }
        .accessibilityHidden(true)
    }
}

struct SideTag: View {
    let side: Outcome
    var big = false
    var body: some View {
        Text(side.label).font(.x(big ? 20 : 12, .heavy)).tracking(big ? 0 : 0.36)
            .foregroundStyle(side == .yes ? X.up : X.down)
            .padding(.horizontal, 8).frame(minWidth: big ? 72 : 40).frame(height: big ? 40 : 24)
            .background(RoundedRectangle(cornerRadius: big ? 12 : 8, style: .continuous).fill(side == .yes ? X.yesTint : X.noTint))
            .fixedSize()
    }
}

struct Stat: View {
    let label: String
    let value: String
    var mono = false
    var dark = false
    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.x(13, .semibold)).foregroundStyle(dark ? X.inkMuted : X.muted)
            Text(value).font(mono ? .mono(12, .bold) : .x(13, .bold)).foregroundStyle(dark ? X.paper : X.ink)
        }
        .lineLimit(1).fixedSize()
    }
}

struct ClockGlyph: View {
    var color: Color
    var body: some View { Image(systemName: "clock.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(color).accessibilityHidden(true) }
}

struct PredictWhen: View {
    let market: ChainMarket
    var dark = false
    var onCover = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let t = Int64(model.now.timeIntervalSince1970), left = market.endTS - t
        switch market.phase(at: t) {
        case .live:
            if dark && left < 172_800 {
                HStack(spacing: 5) { ClockGlyph(color: X.paper); Text(PredictFormat.clock(left)).monospacedDigit() }
                    .font(.x(onCover ? 13 : 15, .bold)).foregroundStyle(X.paper).fixedSize()
            } else {
                HStack(spacing: 4) { ClockGlyph(color: onCover ? X.paper : X.accent); Text(PredictFormat.left(left)).monospacedDigit() }
                    .font(.x(13, .bold)).foregroundStyle(onCover ? X.paper : X.accent).fixedSize()
            }
        case .awaiting: Text("Waiting").font(.x(13, .bold)).foregroundStyle(onCover ? X.paper : dark ? X.inkMuted : X.muted).fixedSize()
        case .settled: Text(PredictFormat.day(market.endTS)).font(.x(13, .bold)).foregroundStyle(onCover ? X.paper : dark ? X.inkMuted : X.muted).fixedSize()
        }
    }
}

struct YesNoKeys: View {
    let market: ChainMarket
    let price: Double
    var dark = false
    var height: CGFloat = 44
    @Environment(AppModel.self) private var model

    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 6, a = price + 0.6, b = 1.6 - price
            let yes = min(max(w * a / (a + b), 96), w - 96)
            HStack(spacing: 6) {
                key(.yes).frame(width: yes)
                key(.no).frame(width: w - yes)
            }
        }
        .frame(height: height)
        .animation(X.easeOut, value: price)
    }

    func key(_ o: Outcome) -> some View {
        let p = o == .yes ? price : 1 - price
        return Button { model.buyPredict(market.id, o) } label: {
            HStack(spacing: 4) {
                Text(o.label)
                Spacer(minLength: 0)
                Text(PredictFormat.cents(p)).monospacedDigit().contentTransition(.numericText())
            }
            .font(.x(15, .heavy)).lineLimit(1)
            .foregroundStyle(dark ? X.paper : o == .yes ? X.up : X.down)
            .padding(.horizontal, 14).frame(maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(dark ? (o == .yes ? X.up : X.down) : o == .yes ? X.yesTint : X.noTint))
            .contentShape(Rectangle())
        }
        .pressable(0.97)
        .accessibilityLabel("Buy " + o.label + " at " + PredictFormat.cents(p))
    }
}

struct CardFoot: View {
    let listed: PredictListed
    var dark = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market, t = Int64(model.now.timeIntervalSince1970)
        HStack(spacing: 12) {
            switch m.phase(at: t) {
            case .live: pair("Pool", PredictFormat.usd(listed.pool)); Spacer(minLength: 0); pair("Ends", PredictFormat.stamp(m.endTS))
            case .awaiting: pair("Held", PredictFormat.usd(listed.pool)); Spacer(minLength: 0); pair("Ended", PredictFormat.day(m.endTS))
            case .settled: pair("Settled by", "Creator"); Spacer(minLength: 0); pair("Ended", PredictFormat.stamp(m.endTS))
            }
        }
        .frame(height: 18).padding(.top, 12)
    }

    func pair(_ k: String, _ v: String) -> some View {
        HStack(spacing: 6) {
            Text(k).font(.x(13, .semibold)).foregroundStyle(dark ? X.inkMuted : X.muted)
            Text(v).font(.x(13, .bold)).foregroundStyle(dark ? X.paper : X.ink).monospacedDigit()
        }
        .lineLimit(1)
    }
}

struct PressCard: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.985 : 1)
            .animation(X.press, value: configuration.isPressed)
    }
}

struct TokenDot: View {
    let symbol: String
    var size: CGFloat = 22
    var body: some View { CoinIcon(symbol: symbol, size: size) }
}

struct BalanceChips: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let p = model.predict
        HStack(spacing: 6) {
            chip("USDC", p.usdc.map(PredictFormat.usdc))
            chip("SOL", p.sol.map { Format.group(PredictUnits.sol($0), digits: 3) })
        }
    }

    func chip(_ s: String, _ v: String?) -> some View {
        HStack(spacing: 6) {
            TokenDot(symbol: s)
            Text(v ?? "0.00").font(.x(13, .bold)).monospacedDigit().lineLimit(1).fixedSize().opacity(v == nil ? 0 : 1)
        }
        .padding(.leading, 4).padding(.trailing, 10).frame(height: 30)
        .background(Capsule().fill(X.card))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s + " " + (v ?? ""))
    }
}

struct KVRow<V: View>: View {
    let label: String
    @ViewBuilder let value: () -> V
    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(.x(15)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            value().font(.x(15, .semibold)).lineLimit(1).truncationMode(.middle).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 44)
    }
}

extension KVRow where V == Text {
    init(_ label: String, _ value: String, color: Color = X.ink, mono: Bool = false) {
        self.label = label
        self.value = { Text(value).font(mono ? .system(size: 13, design: .monospaced) : .x(15, .semibold)).foregroundStyle(color) }
    }
}

struct KVCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(X.cardLight))
    }
}

struct InkKey: View {
    let title: String
    var fill: Color? = nil
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.x(17, .bold)).foregroundStyle(enabled ? X.paper : X.offKey).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity).frame(height: 52)
                .background {
                    if !enabled { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(X.card) }
                    else if let fill { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(fill) }
                    else { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(X.inkGradient) }
                }
                .contentShape(Rectangle())
        }
        .pressable(0.97)
        .disabled(!enabled)
    }
}

struct SoftKey: View {
    let title: String
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.x(15, .bold)).foregroundStyle(X.ink).lineLimit(1).minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity).frame(height: 44)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(X.card))
                .contentShape(Rectangle())
        }
        .pressable(0.97)
    }
}
