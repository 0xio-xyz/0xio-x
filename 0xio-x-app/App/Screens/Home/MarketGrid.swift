import SwiftUI
import XKit

enum TileDetail: String, Identifiable {
    case mood, stocks, vix, volatility, perps, breadth, risk
    var id: String { rawValue }
}

struct Tile<Content: View>: View {
    let label: String
    var trailing: String? = nil
    let ready: Bool
    let tap: () -> Void
    @ViewBuilder let content: Content

    var body: some View {
        Button(action: tap) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Text(label).font(.x(13, .semibold)).foregroundStyle(X.muted).lineLimit(1)
                    Spacer(minLength: 0)
                    if let t = trailing { Text(t).font(.x(11, .semibold)).foregroundStyle(X.dim).lineLimit(1).fixedSize() }
                }
                .frame(height: 16)
                content.opacity(ready ? 1 : 0.4)
            }
            .foregroundStyle(X.ink)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(DepthPress(radius: 20, small: false))
        .accessibilityElement(children: .combine)
    }
}

struct TileGauge: View {
    let value: Double?
    var cells = 20
    var height: CGFloat = 10
    var body: some View {
        let f = Int(((value ?? 0) / 100 * Double(cells)).rounded())
        HStack(spacing: height > 10 ? 3 : 2) {
            ForEach(0..<cells, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2)
                    .fill(value == nil ? X.off : i == max(0, f - 1) ? X.accent : i < f ? X.ink : X.off)
                    .frame(height: height)
            }
        }
        .animation(X.easeOut, value: f)
        .accessibilityHidden(true)
    }
}

struct Trail: View {
    let values: [Double]
    let max: Double
    var empty = false
    var height: CGFloat = 28
    var body: some View {
        HStack(alignment: .bottom, spacing: 4) {
            ForEach(Array(values.enumerated()), id: \.offset) { i, v in
                RoundedRectangle(cornerRadius: 2)
                    .fill(empty ? X.off : i == values.count - 1 ? X.accent : X.dim)
                    .frame(height: Swift.max(3, height * Swift.min(1, v / Swift.max(max, 1e-9))))
            }
        }
        .frame(height: height, alignment: .bottom)
        .accessibilityHidden(true)
    }
}

struct FundingStrip: View {
    let funding: [(key: String, value: Double)]
    var body: some View {
        HStack(spacing: 6) {
            ForEach(funding, id: \.key) { k, v in
                VStack(spacing: 4) {
                    RoundedRectangle(cornerRadius: 3).fill(v >= 0 ? X.up : X.down).frame(width: 12, height: 12)
                    Text(k).font(.x(10, .bold)).foregroundStyle(X.muted).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minHeight: 30)
    }
}

struct TileSheet: View {
    let kind: TileDetail
    @Environment(AppModel.self) private var model
    let act: (SheetRoute) -> Void

    var body: some View {
        let m = model.market
        VStack(alignment: .leading, spacing: 0) {
            Text(title).font(.x(22, .heavy)).frame(height: 28).padding(.top, 30).padding(.bottom, 12)
            switch kind {
            case .mood: Trail(values: (model.signals.mood?.history(30) ?? []).map(Double.init), max: 100, height: 90)
            case .stocks: Trail(values: Array(repeating: 12, count: 7), max: 100, empty: true, height: 90)
            case .vix: Trail(values: m.vix?.value ?? [], max: 40, height: 90)
            case .volatility: TileGauge(value: m.volatility?.value, cells: 24, height: 16)
            case .perps: FundingStrip(funding: (m.perps?.value.funding ?? [:]).sorted { $0.key < $1.key })
            case .breadth: heat
            case .risk: lower
            }
            Text(source).font(.x(12, .semibold)).foregroundStyle(X.muted).padding(.top, 12)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }

    var title: String {
        switch kind {
        case .mood: "Crypto mood"
        case .stocks: "Stocks mood"
        case .vix: "VIX"
        case .volatility: "BTC vol 30d"
        case .perps: "Perps"
        case .breadth: "Breadth"
        case .risk: "Lower risk"
        }
    }

    var source: String {
        let m = model.market
        switch kind {
        case .mood: return "CoinGecko fear and greed (30 days)"
        case .stocks: return "CNN Fear and Greed"
        case .vix: return "FRED VIXCLS " + (m.vix.map { Day.close($0.label) } ?? "")
        case .volatility: return "CoinGecko daily closes"
        case .perps: return m.source.isPreview ? "0xio X markets preview" : (m.perps?.label ?? "0xio X markets")
        case .breadth: return "Tracked tokens 24h"
        case .risk: return "Your leverage, distance to liquidation, borrow health and concentration"
        }
    }

    var heat: some View {
        let keys = ["NVDA", "TSLA", "AAPL", "SPY", "BTC", "ETH", "SOL"].filter { model.catalog?.asset($0) != nil }
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4), spacing: 6) {
            ForEach(keys, id: \.self) { k in
                let c = model.feed?.change(k) ?? 0, a = min(1, 0.35 + abs(c) / 0.04)
                VStack(alignment: .leading, spacing: 2) {
                    Text(k).font(.x(13, .heavy)).lineLimit(1).minimumScaleFactor(0.7)
                    Text((c < 0 ? "" : "+") + String(format: "%.2f%%", c * 100)).font(.x(12, .semibold)).opacity(0.9).lineLimit(1).minimumScaleFactor(0.7)
                }
                .foregroundStyle(X.paper)
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background((c >= 0 ? X.up : X.down).opacity(a), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }

    @ViewBuilder var lower: some View {
        let c = model.catalog, p = model.portfolio, px = model.prices
        let rows = c.map { Urgency.rows(p, prices: px, catalog: $0, lend: model.lendMarkets) } ?? []
        let debt = p.borrowed.filter { $0.value > 1e-9 }.sorted { $0.key < $1.key }
        let h = c.flatMap { LendMath.health(p, px, $0, model.lendMarkets) }
        Card {
            ForEach(rows) { r in
                if case let .position(pos, d, _, _) = r {
                    ProfileRow(icon: .ticker(pos.symbol), title: "Add margin", value: pos.symbol + "-PERP", sub: LiveRisk.percent(d) + " to liquidation") { act(.margin(pos.id)) }
                }
            }
            ForEach(debt, id: \.key) { k, v in
                ProfileRow(icon: .ticker(k), title: "Repay", value: Format.usd(v), sub: h.map { "Health " + String(format: "%.2f", $0) }) { act(.lend(.repay, k)) }
            }
        }
    }
}

enum Day {
    static func short(_ d: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "d MMM"
        return f.string(from: d)
    }

    static func close(_ iso: String) -> String {
        let p = DateFormatter()
        p.locale = Locale(identifier: "en_US_POSIX")
        p.dateFormat = "yyyy-MM-dd"
        guard let d = p.date(from: iso) else { return iso }
        return short(d) + " close"
    }
}
