import ActivityKit
import SwiftUI
import WidgetKit
import XKit

enum L {
    static let paper = Color(live: 0xF2F1EC)
    static let raise = Color(live: 0xFAF9F5)
    static let ink = Color(live: 0x0B0B0B)
    static let inkTop = Color(live: 0x2A2823)
    static let muted = Color(live: 0x5F5E59)
    static let off = Color(live: 0xDCDAD2)
    static let accent = Color(live: 0x2347F0)
    static let value = Color(live: 0x8EA2FF)
    static let darkOff = Color(live: 0x3A3A3C)
    static let darkLabel = Color(live: 0xA9A79F)
}

extension Color {
    init(live hex: UInt32) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xff) / 255, green: Double((hex >> 8) & 0xff) / 255, blue: Double(hex & 0xff) / 255)
    }
}

struct LiveMark: Shape {
    func path(in rect: CGRect) -> Path {
        let b = BrandGeometry.markBox
        let s = min(rect.width / b.width, rect.height / b.height)
        let ox = rect.minX + (rect.width - b.width * s) / 2, oy = rect.minY + (rect.height - b.height * s) / 2
        let pt: (XKit.Point) -> CGPoint = { CGPoint(x: ox + $0.x * s, y: oy + $0.y * s) }
        var p = Path()
        for c in SVGPath.parse(BrandGeometry.mark) {
            switch c {
            case .move(let a): p.move(to: pt(a))
            case .line(let a): p.addLine(to: pt(a))
            case .quad(let a, let c1): p.addQuadCurve(to: pt(a), control: pt(c1))
            case .cubic(let a, let c1, let c2): p.addCurve(to: pt(a), control1: pt(c1), control2: pt(c2))
            case .close: p.closeSubpath()
            }
        }
        return p
    }
}

struct LiveTile: View {
    var size: CGFloat
    var radius: CGFloat
    var body: some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(LinearGradient(colors: [L.inkTop, L.ink], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(LiveMark().fill(L.paper, style: FillStyle(eoFill: true)).frame(width: size * 0.58, height: size * 0.58))
    }
}

struct LiveMeter: View {
    let distance: Double
    var dark = false
    var body: some View {
        let f = LiveRisk.marker(distance: distance)
        HStack(spacing: 3) {
            ForEach(0..<LiveRisk.cells, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(i == f ? L.accent : i < f ? (dark ? L.paper : L.ink) : (dark ? L.darkOff : L.off))
                    .frame(height: 10)
            }
        }
        .accessibilityHidden(true)
    }
}

struct LiveLabels: View {
    let s: LiveRisk
    var dark = false
    var body: some View {
        HStack {
            Text(Format.price(s.liquidation)).foregroundStyle(dark ? L.value : L.accent)
            Spacer()
            Text(LiveRisk.percent(s.distance))
            Spacer()
            Text(Format.price(s.entry))
        }
        .font(.system(size: 13, weight: .semibold))
        .monospacedDigit()
        .foregroundStyle(dark ? L.darkLabel : L.muted)
        .lineLimit(1)
    }
}

struct PositionLive: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: PositionActivity.self) { ctx in
            if ctx.state.odds != nil {
                VStack(alignment: .leading, spacing: 8) {
                    PositionOddsHeader(symbol: ctx.attributes.symbol, title: ctx.state.title)
                    PositionOddsBody(symbol: ctx.attributes.symbol, s: ctx.state)
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .activityBackgroundTint(OddsLevel(ctx.state.level) == .hi ? S.red : S.banner)
                .activitySystemActionForegroundColor(.white)
                .widgetURL(url(ctx.attributes.symbol))
            } else {
                LockCard(s: ctx.state)
                .activityBackgroundTint(L.raise.opacity(0.86))
                .activitySystemActionForegroundColor(L.ink)
                .widgetURL(url(ctx.attributes.symbol))
            }
        } dynamicIsland: { ctx in
            let s = ctx.state
            if s.odds != nil { return oddsIsland(ctx.attributes.symbol, s) }
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    LiveTile(size: 30, radius: 8).padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(Format.price(s.mark)).font(.system(size: 20, weight: .heavy)).monospacedDigit().lineLimit(1).fixedSize().foregroundStyle(L.paper).padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(s.title).font(.system(size: 15, weight: .bold)).foregroundStyle(L.paper).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    ExpandedBottom(s: s, margin: url(ctx.attributes.symbol, margin: true))
                }
            } compactLeading: {
                LiveTile(size: 22, radius: 6)
            } compactTrailing: {
                Text(LiveRisk.percent(s.distance)).font(.system(size: 14, weight: .bold)).monospacedDigit().foregroundStyle(L.value).lineLimit(1).fixedSize()
            } minimal: {
                Circle().strokeBorder(L.value, lineWidth: 2).frame(width: 22, height: 22)
                    .overlay(LiveMark().fill(L.paper, style: FillStyle(eoFill: true)).frame(width: 14, height: 14))
            }
            .widgetURL(url(ctx.attributes.symbol))
            .keylineTint(L.value)
        }
    }

    func oddsIsland(_ symbol: String, _ s: LiveRisk) -> DynamicIsland {
        let lv = OddsLevel(s.level), parts = s.title.split(separator: " ")
        return DynamicIsland {
            DynamicIslandExpandedRegion(.leading) {
                HStack(spacing: 8) {
                    Coin(key: symbol, size: 22)
                    Text(s.title.replacingOccurrences(of: "-PERP", with: "")).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1).fixedSize()
                }
                .frame(height: 28).padding(.leading, 6)
            }
            DynamicIslandExpandedRegion(.trailing) {
                Text("CoinGecko").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).frame(height: 28).padding(.trailing, 8)
            }
            DynamicIslandExpandedRegion(.bottom) {
                PositionOddsBody(symbol: symbol, s: s)
                    .padding(.horizontal, lv == .hi ? 12 : 4).padding(.vertical, lv == .hi ? 8 : 0)
                    .background { if lv == .hi { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(S.red) } }
            }
        } compactLeading: {
            OddsCompactLeading(asset: symbol, text: parts.count > 1 ? String(parts[1]) : symbol)
        } compactTrailing: {
            OddsCompactTrailing(odds: s.odds ?? 0, level: lv)
        } minimal: {
            OddsMinimal(level: lv)
        }
        .widgetURL(url(symbol))
        .keylineTint(lv == .hi ? S.red : lv == .md ? S.pink : .white)
    }

    func url(_ symbol: String, margin: Bool = false) -> URL {
        var c = URLComponents()
        c.scheme = Bundle.main.object(forInfoDictionaryKey: "XURLScheme") as? String ?? "oxiox"
        c.host = "position"
        c.path = "/" + symbol
        if margin { c.queryItems = [URLQueryItem(name: "margin", value: "1")] }
        return c.url!
    }
}

struct LockCard: View {
    let s: LiveRisk
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                LiveTile(size: 30, radius: 7)
                Text(s.title).font(.system(size: 15, weight: .bold)).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                Text(Format.price(s.mark)).font(.system(size: 22, weight: .heavy)).monospacedDigit().lineLimit(1).fixedSize()
            }
            LiveMeter(distance: s.distance)
            LiveLabels(s: s)
        }
        .foregroundStyle(L.ink)
        .padding(.horizontal, 16).padding(.vertical, 14)
    }
}

struct ExpandedBottom: View {
    let s: LiveRisk
    let margin: URL
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LiveMeter(distance: s.distance, dark: true)
            LiveLabels(s: s, dark: true)
            Link(destination: margin) {
                Text("Add margin").font(.system(size: 13, weight: .bold)).foregroundStyle(L.ink)
                    .lineLimit(1).fixedSize()
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 64, minHeight: 32, maxHeight: 32, alignment: .center)
                    .background(L.paper, in: Capsule())
            }
        }
        .padding(.horizontal, 4)
    }
}
