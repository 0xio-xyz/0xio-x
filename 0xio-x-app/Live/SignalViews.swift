import SwiftUI
import UIKit
import XKit

enum S {
    static let card = Color(live: 0xF2F1EC)
    static let ink = Color(live: 0x0B0B0B)
    static let muted = Color(live: 0x5F5E59)
    static let off = Color(live: 0xDCDAD2)
    static let up = Color(live: 0x0A7040)
    static let down = Color(live: 0xC0263A)
    static let pink = Color(live: 0xFF8A96)
    static let islandUp = Color(live: 0x5FD39A)
    static let red = Color(live: 0xB3162C)
    static let banner = Color(live: 0x1E1D1B).opacity(0.72)
    static let accent = Color(live: 0x2347F0)
}

enum SignalLogos {
    static func dir(_ group: String) -> URL? {
        guard !group.isEmpty else { return nil }
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)?.appendingPathComponent("logos", isDirectory: true)
    }

    static func url(_ group: String, _ key: String) -> URL? {
        dir(group)?.appendingPathComponent(key.filter { $0.isLetter || $0.isNumber || $0 == "." } + ".png")
    }

    static func image(_ group: String, _ key: String) -> UIImage? { url(group, key).flatMap { UIImage(contentsOfFile: $0.path) } }

    static func has(_ group: String, _ key: String) -> Bool { url(group, key).map { FileManager.default.fileExists(atPath: $0.path) } ?? false }

    static func save(_ group: String, _ key: String, _ image: UIImage) {
        guard let d = dir(group), let u = url(group, key) else { return }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        let small = UIGraphicsImageRenderer(size: CGSize(width: 66, height: 66), format: f).image { _ in image.draw(in: CGRect(x: 0, y: 0, width: 66, height: 66)) }
        try? small.pngData()?.write(to: u, options: .atomic)
    }

    static var group: String {
        let v = (Bundle.main.object(forInfoDictionaryKey: "XAppGroup") as? String ?? "").trimmingCharacters(in: .whitespaces)
        return v.hasPrefix("$(") ? "" : v
    }
}

struct Coin: View {
    let key: String
    var size: CGFloat = 18
    var body: some View {
        ZStack {
            Circle().fill(RadialGradient(colors: [Color(live: 0xFBFAF6), Color(live: 0xE2E0D8), Color(live: 0xCFCCC3)], center: UnitPoint(x: 0.35, y: 0.3), startRadius: 0, endRadius: size * 0.7))
            if let i = SignalLogos.image(SignalLogos.group, key) {
                Image(uiImage: i).resizable().scaledToFill()
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct Cells: View {
    let fraction: Double
    let count: Int
    var on: Color = S.ink
    var off: Color = S.off
    var height: CGFloat = 6
    var reverse = false
    var body: some View {
        let n = Int((max(0, min(1, fraction.isFinite ? fraction : 0)) * Double(count)).rounded())
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in
                let lit = reverse ? i >= count - n : i < n
                RoundedRectangle(cornerRadius: 1.5).fill(lit ? on : off).frame(height: height)
            }
        }
        .accessibilityHidden(true)
    }
}

extension OddsLevel {
    var number: Color { self == .md ? S.pink : .white }
    var lit: Color { self == .md ? S.pink : .white }
    var unlit: Color { .white.opacity(self == .hi ? 0.3 : 0.22) }
    var label: Color { .white.opacity(self == .hi ? 0.82 : 0.7) }
    var paperNumber: Color { self == .lo ? S.ink : S.down }
    var paperLit: Color { self == .lo ? S.ink : S.down }
}

enum SignalFormat {
    static func sigma(_ v: Double, _ d: Int) -> String { String(format: "%.\(d)f sigma", v) }
    static func pays(_ v: Double) -> String { (v >= 0 ? "pays " : "gets ") + Format.usd(abs(v)) }
}

struct OddsCompactLeading: View {
    let asset: String
    let text: String
    var body: some View {
        HStack(spacing: 6) {
            Coin(key: asset, size: 22)
            Text(text).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)
        }
    }
}

struct OddsCompactTrailing: View {
    let odds: Double
    let level: OddsLevel
    var body: some View {
        HStack(spacing: 6) {
            Cells(fraction: odds * 2, count: 6, on: level.lit, off: level.unlit, height: 10).frame(width: 44)
            Text(OddsMath.percent(odds)).font(.system(size: 15, weight: .bold)).monospacedDigit().foregroundStyle(level.number).lineLimit(1).fixedSize()
        }
        .padding(.horizontal, level == .hi ? 6 : 0)
        .frame(height: 26)
        .background { if level == .hi { Capsule().fill(S.red) } }
    }
}

struct OddsMinimal: View {
    let level: OddsLevel
    var body: some View {
        ZStack {
            if level == .hi { Circle().fill(S.red) }
            RoundedRectangle(cornerRadius: 3).fill(level == .md ? S.pink : .white).frame(width: 12, height: 12)
        }
        .frame(width: 24, height: 24)
        .accessibilityLabel("Leverage odds")
    }
}

struct OddsTabs: View {
    let asset: String
    var link: (String) -> URL?
    var body: some View {
        HStack(spacing: 4) {
            ForEach(SignalChannel.assets.sorted { $0 == "SOL" ? true : $1 == "SOL" ? false : $0 < $1 }, id: \.self) { a in
                let t = Text(a).font(.system(size: 13, weight: .bold)).lineLimit(1).fixedSize()
                    .foregroundStyle(.white.opacity(a == asset ? 1 : 0.7))
                    .padding(.horizontal, 8).frame(minWidth: 44, minHeight: 28)
                    .background { if a == asset { Capsule().fill(.white.opacity(0.18)) } }
                if let u = link(a) { Link(destination: u) { t } } else { t }
            }
        }
    }
}

struct OddsGrid: View {
    let state: OddsState
    let leverage: Int
    let side: Side
    let thresholds: OddsThresholds
    var cell: CGFloat = 22
    var island: OddsLevel = .lo
    var link: (Int, Side) -> URL?

    var body: some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 2) {
            GridRow {
                Color.clear.frame(width: 30, height: 14)
                Text("Long").padding(.leading, 10)
                Text("Short").padding(.leading, 10)
            }
            .font(.system(size: 13, weight: .semibold)).foregroundStyle(island.label)
            ForEach(OddsMath.leverages, id: \.self) { l in
                GridRow {
                    Text("\(l)x").font(.system(size: 14, weight: .bold)).foregroundStyle(.white).frame(width: 30, alignment: .leading)
                    box(l, .long)
                    box(l, .short)
                }
            }
        }
    }

    @ViewBuilder func box(_ l: Int, _ s: Side) -> some View {
        let r = state.result(leverage: l, side: s, thresholds: thresholds)
        let lv = island == .hi ? OddsLevel.lo : (r?.level ?? .lo)
        let on = l == leverage && s == side
        let v = HStack(spacing: 8) {
            Text(r.map { OddsMath.percent($0.odds) } ?? " ").font(.system(size: 15, weight: .bold)).monospacedDigit()
                .foregroundStyle(lv.number).lineLimit(1).fixedSize().frame(width: 52, alignment: .leading)
            Cells(fraction: (r?.odds ?? 0) * 2, count: 6, on: lv.lit, off: island.unlit, height: 6)
        }
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: cell, maxHeight: cell)
        .background { if on { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(.white.opacity(0.18)) } }
        if let u = link(l, s) { Link(destination: u) { v } } else { v }
    }
}

struct OddsFooter: View {
    let asset: String
    let state: OddsState
    let leverage: Int
    let side: Side
    var island: OddsLevel = .lo
    var body: some View {
        let fund = OddsMath.fundingPerDayUSD(notional: 1000 * Double(leverage), funding8hPct: state.funding8h, side: side)
        HStack(spacing: 10) {
            Text(asset).foregroundStyle(island.label)
            Text(Format.price(state.price)).font(.system(size: 14, weight: .bold)).foregroundStyle(.white).contentTransition(.numericText())
            Spacer(minLength: 6)
            Text("Per $1K a day").foregroundStyle(island.label).lineLimit(1).truncationMode(.tail)
            Text(SignalFormat.pays(fund)).font(.system(size: 14, weight: .bold)).foregroundStyle(.white).fixedSize()
        }
        .font(.system(size: 14))
        .monospacedDigit()
        .lineLimit(1)
        .frame(height: 16)
    }
}

struct OddsHeader: View {
    let asset: String
    var tabs = true
    var link: (String) -> URL? = { _ in nil }
    var body: some View {
        HStack(spacing: 8) {
            Coin(key: asset, size: 22)
            Text("Liq odds 24h").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1)
            Spacer(minLength: 4)
            if tabs { OddsTabs(asset: asset, link: link) }
        }
        .frame(height: 28)
    }
}

struct OddsBanner: View {
    let a: OddsLink
    let state: OddsState
    let thresholds: OddsThresholds
    var body: some View {
        let lv = OddsLevel(state.side(a.side).level)
        VStack(alignment: .leading, spacing: 6) {
            OddsHeader(asset: a.asset, link: a.tab)
            OddsGrid(state: state, leverage: a.leverage, side: a.side, thresholds: thresholds, island: lv, link: a.cell)
            OddsFooter(asset: a.asset, state: state, leverage: a.leverage, side: a.side, island: lv)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }
}

struct OddsLink {
    let asset: String
    let leverage: Int
    let side: Side
    var scheme: String = (Bundle.main.object(forInfoDictionaryKey: "XURLScheme") as? String).flatMap { $0.hasPrefix("$(") ? nil : $0 } ?? "oxiox"

    func url(_ asset: String, _ l: Int, _ s: Side) -> URL? {
        var c = URLComponents()
        c.scheme = scheme
        c.host = "odds"
        c.queryItems = [URLQueryItem(name: "asset", value: asset), URLQueryItem(name: "leverage", value: String(l)), URLQueryItem(name: "side", value: s.rawValue)]
        return c.url
    }

    func tab(_ a: String) -> URL? { a == asset ? nil : url(a, leverage, side) }
    func cell(_ l: Int, _ s: Side) -> URL? { l == leverage && s == side ? nil : url(asset, l, s) }
}

struct OddsLockWidget: View {
    let title: String
    let odds: Double
    let level: OddsLevel
    let away: Double
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 4)
                Text(OddsMath.percent(odds)).font(.system(size: 14, weight: .bold)).monospacedDigit().fixedSize()
                    .foregroundStyle(level == .lo ? Color.primary : S.pink)
            }
            Spacer(minLength: 0)
            Cells(fraction: odds * 2, count: 14, on: level == .lo ? Color.primary : S.pink, off: Color.primary.opacity(0.28), height: 6)
            Spacer(minLength: 0)
            Text(SignalFormat.sigma(away, 1) + " away").font(.system(size: 12)).opacity(0.8).frame(maxWidth: .infinity, alignment: .trailing).lineLimit(1)
        }
    }
}

struct PositionOddsBody: View {
    let symbol: String
    let s: LiveRisk
    var body: some View {
        let lv = OddsLevel(s.level), odds = s.odds ?? 0
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Liquidation odds 24h").font(.system(size: 15)).foregroundStyle(lv.label).lineLimit(1)
                Spacer(minLength: 6)
                Text(OddsMath.percent(odds)).font(.system(size: 30, weight: .bold)).monospacedDigit().foregroundStyle(lv.number).fixedSize()
                    .contentTransition(.numericText())
            }
            Cells(fraction: odds * 2, count: 32, on: lv.lit, off: lv.unlit, height: 10)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 4) {
                GridRow {
                    Text("Away").foregroundStyle(lv.label)
                    Text(SignalFormat.sigma(s.away ?? 0, 2)).bold()
                    Text("Liq price").foregroundStyle(lv.label)
                    Text(Format.price(s.liquidation)).bold()
                }
                GridRow {
                    Text(symbol).foregroundStyle(lv.label)
                    Text(Format.price(s.mark)).bold().contentTransition(.numericText())
                    Text("Funding a day").foregroundStyle(lv.label).lineLimit(1)
                    Text(s.fundingDay.map { Format.usd(abs($0)) } ?? " ").bold()
                }
            }
            .font(.system(size: 14))
            .monospacedDigit()
            .lineLimit(1)
            .foregroundStyle(.white)
        }
    }
}

struct PositionOddsHeader: View {
    let symbol: String
    let title: String
    var body: some View {
        HStack(spacing: 8) {
            Coin(key: symbol, size: 22)
            Text(title.replacingOccurrences(of: "-PERP", with: "")).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1)
            Spacer(minLength: 4)
            Text("CoinGecko").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).fixedSize()
        }
        .frame(height: 28)
    }
}

struct WidgetHead: View {
    let label: String
    var body: some View {
        HStack(spacing: 6) {
            Text(label).font(.system(size: 13, weight: .bold)).foregroundStyle(S.muted).lineLimit(1)
            Spacer(minLength: 4)
            Text("CoinGecko").font(.system(size: 11, weight: .semibold)).foregroundStyle(S.muted).fixedSize()
        }
        .frame(height: 20)
    }
}

struct OddsWidgetView: View {
    let asset: String
    let leverage: Int
    let side: OddsSide
    let data: OddsAsset?
    let thresholds: OddsThresholds
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Coin(key: asset, size: 18)
                Text("\(asset) \(leverage)x").font(.system(size: 15, weight: .bold)).lineLimit(1)
            }
            .frame(height: 20)
            ForEach(side.sides, id: \.self) { s in
                let r = data?.result(leverage: leverage, side: s, thresholds: thresholds), lv = r?.level ?? .lo
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(s == .long ? "Long" : "Short").font(.system(size: 15)).foregroundStyle(S.muted)
                        Spacer(minLength: 4)
                        Text(r.map { OddsMath.percent($0.odds) } ?? " ").font(.system(size: 22, weight: .bold)).monospacedDigit()
                            .foregroundStyle(lv.paperNumber).lineLimit(1).fixedSize()
                    }
                    Cells(fraction: (r?.odds ?? 0) * 2, count: 10, on: lv.paperLit, height: 6)
                }
                .padding(.top, side == .both ? 2 : 10)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(S.ink)
        .opacity(data == nil ? 0.4 : 1)
    }
}

struct FlowWidgetView: View {
    let board: FlowBoard?
    let window: FlowWindow
    let scope: FlowScope
    let rows: Int
    var hero = true
    var body: some View {
        let list = board?.rows(scope, window, limit: rows) ?? []
        let mx = max(1, list.map { abs($0.net[window]) }.max() ?? 1)
        let total = board?.total(scope, window) ?? 0
        VStack(alignment: .leading, spacing: 4) {
            WidgetHead(label: "Net buy " + window.label + (scope == .stocks ? " on stocks" : " on Solana"))
            if hero {
                Text(board == nil ? " " : FlowMath.short(total)).font(.system(size: 30, weight: .bold)).monospacedDigit().lineLimit(1)
                    .contentTransition(.numericText()).padding(.top, 6)
                Color.clear.frame(height: 8)
            }
            ForEach(0..<rows, id: \.self) { i in
                if i < list.count { row(list[i], mx) } else { Color.clear.frame(height: 28) }
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(S.ink)
    }

    func row(_ r: FlowRow, _ mx: Double) -> some View {
        let n = r.net[window], f = abs(n) / mx
        return HStack(spacing: 8) {
            Coin(key: r.mint, size: 18)
            Text(r.symbol).font(.system(size: 15, weight: .bold)).lineLimit(1).truncationMode(.tail).frame(width: 72, alignment: .leading)
            HStack(spacing: 4) {
                Cells(fraction: n < 0 ? f : 0, count: 8, reverse: true)
                Cells(fraction: n >= 0 ? f : 0, count: 8)
            }
            Text(FlowMath.short(n)).font(.system(size: 15, weight: .bold)).monospacedDigit().lineLimit(1).fixedSize().frame(width: 72, alignment: .trailing)
        }
        .frame(height: 28)
    }
}

struct CrowdingSmallView: View {
    let asset: String
    let crowd: Crowd?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Coin(key: asset, size: 18)
                Text("Leverage").font(.system(size: 15, weight: .bold)).lineLimit(1)
            }
            .frame(height: 20)
            Text(crowd.map { String($0.score) } ?? " ").font(.system(size: 30, weight: .bold)).monospacedDigit().padding(.top, 6)
                .contentTransition(.numericText())
            Cells(fraction: Double(crowd?.score ?? 0) / 100, count: 10).padding(.top, 8)
            Spacer(minLength: 0)
            Text(crowd?.label ?? " ").font(.system(size: 13, weight: .semibold)).foregroundStyle(S.muted).lineLimit(1)
        }
        .foregroundStyle(S.ink)
    }
}

struct CrowdingMediumView: View {
    let assets: [String]
    let board: CrowdingBoard?
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            WidgetHead(label: "Leverage or spot")
            ForEach(Array(assets.prefix(4)), id: \.self) { k in
                let c = board?.assets[k]
                HStack(spacing: 8) {
                    Coin(key: k, size: 18)
                    Text(k).font(.system(size: 15, weight: .bold)).lineLimit(1).frame(width: 44, alignment: .leading)
                    Cells(fraction: Double(c?.score ?? 0) / 100, count: 12)
                    Text(c?.label ?? " ").font(.system(size: 15, weight: .bold)).lineLimit(1).fixedSize().frame(width: 124, alignment: .trailing)
                }
                .frame(height: 26)
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(S.ink)
    }
}

struct FlowAlertBody: View {
    let s: FlowState
    var spikeUSD: Double = Double(FlowMath.spikeUSD)
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("Last 15 min").font(.system(size: 15)).foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 6)
                Text(FlowMath.short(s.netM15)).font(.system(size: 30, weight: .bold)).monospacedDigit().foregroundStyle(.white).fixedSize()
                    .contentTransition(.numericText())
            }
            Cells(fraction: abs(s.netM15) / (spikeUSD * 2), count: 32, on: s.netM15 < 0 ? S.pink : .white, off: .white.opacity(0.22), height: 10)
            HStack(spacing: 10) {
                Text("Last hour").foregroundStyle(.white.opacity(0.7))
                Text(FlowMath.short(s.netH1)).bold()
                Spacer(minLength: 6)
                Text("All Solana").foregroundStyle(.white.opacity(0.7)).lineLimit(1).truncationMode(.tail)
                Text(FlowMath.short(s.totalNetH1)).bold().fixedSize()
            }
            .font(.system(size: 14)).monospacedDigit().lineLimit(1).foregroundStyle(.white)
        }
    }
}

struct SignalTitle: View {
    let key: String
    let title: String
    var body: some View {
        HStack(spacing: 8) {
            Coin(key: key, size: 22)
            Text(title).font(.system(size: 15, weight: .bold)).foregroundStyle(.white).lineLimit(1)
            Spacer(minLength: 4)
            Text("CoinGecko").font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.6)).fixedSize()
        }
        .frame(height: 28)
    }
}

struct CrowdingAlertBody: View {
    let s: CrowdingState
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(s.label).font(.system(size: 30, weight: .bold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 6)
                Text(String(s.score)).font(.system(size: 20, weight: .bold)).monospacedDigit().foregroundStyle(.white).fixedSize()
                    .contentTransition(.numericText())
            }
            Cells(fraction: Double(s.score) / 100, count: 32, on: .white, off: .white.opacity(0.22), height: 10)
            HStack(spacing: 10) {
                Text("Open interest").foregroundStyle(.white.opacity(0.7))
                Text(s.oiChange24h.map { ($0 < 0 ? "-" : "+") + String(format: "%.1f%%", abs($0)) } ?? " ").bold()
                Spacer(minLength: 6)
                Text("Funding").foregroundStyle(.white.opacity(0.7))
                Text(s.funding8h.map { String(format: "%.4f%%", $0) } ?? " ").bold().fixedSize()
            }
            .font(.system(size: 14)).monospacedDigit().lineLimit(1).foregroundStyle(.white)
        }
    }
}
