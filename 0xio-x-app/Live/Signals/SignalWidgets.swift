import AppIntents
import SwiftUI
import UIKit
import WidgetKit
import XKit

enum AssetChoice: String, AppEnum {
    case SOL, BTC, ETH
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Asset"
    static let caseDisplayRepresentations: [AssetChoice: DisplayRepresentation] = [.SOL: "SOL", .BTC: "BTC", .ETH: "ETH"]
}

enum LeverageChoice: String, AppEnum {
    case x2 = "2", x3 = "3", x5 = "5", x10 = "10", x20 = "20", x25 = "25", x50 = "50"
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Leverage"
    static let caseDisplayRepresentations: [LeverageChoice: DisplayRepresentation] = [.x2: "2x", .x3: "3x", .x5: "5x", .x10: "10x", .x20: "20x", .x25: "25x", .x50: "50x"]
    var value: Int { Int(rawValue) ?? 20 }
}

enum SideChoice: String, AppEnum {
    case long, short, both
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Side"
    static let caseDisplayRepresentations: [SideChoice: DisplayRepresentation] = [.long: "Long", .short: "Short", .both: "Both"]
}

enum WindowChoice: String, AppEnum {
    case m5, m15, h1
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Window"
    static let caseDisplayRepresentations: [WindowChoice: DisplayRepresentation] = [.m5: "5m", .m15: "15m", .h1: "1h"]
}

enum ScopeChoice: String, AppEnum {
    case all, stocks, tokens
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Scope"
    static let caseDisplayRepresentations: [ScopeChoice: DisplayRepresentation] = [.all: "All Solana", .stocks: "Tokenized stocks", .tokens: "Tokens"]
}

enum HistoryChoice: String, AppEnum {
    case d7 = "7", d30 = "30"
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "History"
    static let caseDisplayRepresentations: [HistoryChoice: DisplayRepresentation] = [.d7: "7 days", .d30: "30 days"]
}

enum StocksDetailChoice: String, AppEnum {
    case breadth, moves
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Detail"
    static let caseDisplayRepresentations: [StocksDetailChoice: DisplayRepresentation] = [.breadth: "Up and average", .moves: "Biggest moves"]
}

struct StocksWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Stocks mood"
    @Parameter(title: "Detail") var detail: StocksDetailChoice?
    init() {}
}

struct MoodWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Crypto mood"
    @Parameter(title: "History") var history: HistoryChoice?
    init() {}

    func apply(_ s: SignalSettings) -> SignalSettings {
        var v = s
        if let h = history { v.moodDays = Int(h.rawValue) ?? 30 }
        return v
    }
}

struct OddsWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Leverage odds"
    @Parameter(title: "Asset") var asset: AssetChoice?
    @Parameter(title: "Leverage") var leverage: LeverageChoice?
    @Parameter(title: "Side") var side: SideChoice?
    init() {}
}

struct FlowWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Money flow"
    @Parameter(title: "Window") var window: WindowChoice?
    @Parameter(title: "Scope") var scope: ScopeChoice?
    @Parameter(title: "Rows", inclusiveRange: (3, 8)) var rows: Int?
    init() {}
}

struct CrowdingWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Crowding"
    @Parameter(title: "Assets") var assets: [AssetChoice]?
    init() {}
}

extension OddsWidgetIntent {
    func apply(_ s: SignalSettings) -> SignalSettings {
        var v = s
        if let a = asset { v.oddsAsset = a.rawValue }
        if let l = leverage { v.oddsLeverage = l.value }
        if let d = side.flatMap({ OddsSide(rawValue: $0.rawValue) }) { v.oddsSide = d }
        return v
    }
}

extension FlowWidgetIntent {
    func apply(_ s: SignalSettings) -> SignalSettings {
        var v = s
        if let w = window.flatMap({ FlowWindow(rawValue: $0.rawValue) }) { v.flowWindow = w }
        if let c = scope.flatMap({ FlowScope(rawValue: $0.rawValue) }) { v.flowScope = c }
        if let r = rows { v.flowRows = max(3, min(8, r)) }
        return v
    }
}

extension CrowdingWidgetIntent {
    func apply(_ s: SignalSettings) -> SignalSettings {
        var v = s
        if let a = assets, !a.isEmpty { v.crowdAssets = a.map(\.rawValue) }
        return v
    }
}

struct SignalEntry: TimelineEntry {
    let date: Date
    let snapshot: SignalSnapshot?
    let settings: SignalSettings
}

enum SignalFeed {
    static var cache: SignalCache { SignalCache(suite: WidgetEnv.value("XAppGroup")) }

    static var source: (any SignalsSource)? {
        let live = WidgetEnv.client.map(SignalsClient.init)
        #if DEBUG && targetEnvironment(simulator)
        return FallbackSignals(primary: live, fallback: SignalSamples.source)
        #else
        return live
        #endif
    }

    static func load(odds leverages: [Int] = [], flow: Bool = false, crowding: Bool = false, mood: Bool = false, spikeUSD: Int) async -> SignalSnapshot? {
        let n = WidgetEnv.network
        guard !n.isEmpty else { return nil }
        var s = cache.load(n) ?? SignalSnapshot(network: n)
        if let src = source {
            if !leverages.isEmpty, let o = try? await src.odds(leverages: leverages) { s.odds = o }
            if flow, let f = try? await src.flow(spikeUSD: spikeUSD) { s.flow = f }
            if crowding, let c = try? await src.crowding() { s.crowding = c }
            if mood, let m = try? await src.mood() { s.mood = m }
        }
        if !leverages.isEmpty || flow || crowding || mood { cache.save(s) }
        await logos(s)
        return s.odds == nil && s.flow == nil && s.crowding == nil && s.mood == nil ? nil : s
    }

    static func logos(_ s: SignalSnapshot) async {
        let g = WidgetEnv.value("XAppGroup")
        guard let client = WidgetEnv.client, !g.isEmpty else { return }
        let quotes = WidgetEnv.cache.load(WidgetEnv.network)?.quotes ?? [:]
        var want: [(String, String)] = SignalChannel.assets.compactMap { a in quotes[a]?.logo.map { (a, $0) } }
        want += (s.flow?.all ?? []).map { ($0.mint, $0.logoPath) }
        for (k, path) in want where !SignalLogos.has(g, k) {
            guard let u = client.logoURL(path), let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200, let i = UIImage(data: d) else { continue }
            SignalLogos.save(g, k, i)
        }
    }

    static func url(_ host: String) -> URL {
        var c = URLComponents()
        c.scheme = WidgetEnv.value("XURLScheme").isEmpty ? "oxiox" : WidgetEnv.value("XURLScheme")
        c.host = host
        return c.url!
    }

    static var settings: SignalSettings { SignalStore(suite: WidgetEnv.value("XAppGroup")).activeSettings() }

    static func stocks() async -> StocksMood? {
        let n = WidgetEnv.network, cache = WidgetEnv.cache, catalog = WidgetEnv.catalog
        guard !n.isEmpty else { return nil }
        guard let c = WidgetEnv.client, let p = try? await c.prices() else { return cache.load(n).flatMap { StocksMood.of($0.quotes, catalog: catalog) } }
        var snap = WidgetFeed.snapshot(p, market: nil, charts: [:], network: n, at: Date())
        if let old = cache.load(n) { snap.market = old.market; snap.charts = old.charts; snap.pulse = old.pulse }
        cache.save(snap)
        return StocksMood.of(p.quotes, catalog: catalog)
    }
    static let every: TimeInterval = 15 * 60
}

struct OddsTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SignalEntry { SignalEntry(date: Date(), snapshot: nil, settings: SignalSettings()) }
    func snapshot(for c: OddsWidgetIntent, in context: Context) async -> SignalEntry {
        SignalEntry(date: Date(), snapshot: SignalFeed.cache.load(WidgetEnv.network), settings: c.apply(SignalFeed.settings))
    }
    func timeline(for c: OddsWidgetIntent, in context: Context) async -> Timeline<SignalEntry> {
        let st = c.apply(SignalFeed.settings)
        let s = await SignalFeed.load(odds: [st.oddsLeverage], spikeUSD: st.spikeUSD)
        return Timeline(entries: [SignalEntry(date: Date(), snapshot: s, settings: st)], policy: .after(Date().addingTimeInterval(SignalFeed.every)))
    }
}

struct FlowTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SignalEntry { SignalEntry(date: Date(), snapshot: nil, settings: SignalSettings()) }
    func snapshot(for c: FlowWidgetIntent, in context: Context) async -> SignalEntry {
        SignalEntry(date: Date(), snapshot: SignalFeed.cache.load(WidgetEnv.network), settings: c.apply(SignalFeed.settings))
    }
    func timeline(for c: FlowWidgetIntent, in context: Context) async -> Timeline<SignalEntry> {
        let st = c.apply(SignalFeed.settings)
        let s = await SignalFeed.load(flow: true, spikeUSD: st.spikeUSD)
        return Timeline(entries: [SignalEntry(date: Date(), snapshot: s, settings: st)], policy: .after(Date().addingTimeInterval(SignalFeed.every)))
    }
}

struct CrowdingTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SignalEntry { SignalEntry(date: Date(), snapshot: nil, settings: SignalSettings()) }
    func snapshot(for c: CrowdingWidgetIntent, in context: Context) async -> SignalEntry {
        SignalEntry(date: Date(), snapshot: SignalFeed.cache.load(WidgetEnv.network), settings: c.apply(SignalFeed.settings))
    }
    func timeline(for c: CrowdingWidgetIntent, in context: Context) async -> Timeline<SignalEntry> {
        let st = c.apply(SignalFeed.settings)
        let s = await SignalFeed.load(crowding: true, spikeUSD: st.spikeUSD)
        return Timeline(entries: [SignalEntry(date: Date(), snapshot: s, settings: st)], policy: .after(Date().addingTimeInterval(SignalFeed.every)))
    }
}

struct MoodTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> SignalEntry { SignalEntry(date: Date(), snapshot: nil, settings: SignalSettings()) }
    func snapshot(for c: MoodWidgetIntent, in context: Context) async -> SignalEntry {
        SignalEntry(date: Date(), snapshot: SignalFeed.cache.load(WidgetEnv.network), settings: c.apply(SignalFeed.settings))
    }
    func timeline(for c: MoodWidgetIntent, in context: Context) async -> Timeline<SignalEntry> {
        let st = c.apply(SignalFeed.settings)
        let s = await SignalFeed.load(mood: true, spikeUSD: st.spikeUSD)
        return Timeline(entries: [SignalEntry(date: Date(), snapshot: s, settings: st)], policy: .after(Date().addingTimeInterval(SignalFeed.every)))
    }
}

struct StocksEntry: TimelineEntry {
    let date: Date
    let mood: StocksMood?
    let moves: Bool
}

struct StocksTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> StocksEntry { StocksEntry(date: Date(), mood: nil, moves: false) }
    func snapshot(for c: StocksWidgetIntent, in context: Context) async -> StocksEntry {
        StocksEntry(date: Date(), mood: WidgetEnv.cache.load(WidgetEnv.network).flatMap { StocksMood.of($0.quotes, catalog: WidgetEnv.catalog) }, moves: c.detail == .moves)
    }
    func timeline(for c: StocksWidgetIntent, in context: Context) async -> Timeline<StocksEntry> {
        let m = await SignalFeed.stocks()
        return Timeline(entries: [StocksEntry(date: Date(), mood: m, moves: c.detail == .moves)], policy: .after(Date().addingTimeInterval(SignalFeed.every)))
    }
}

struct StocksWidgetEntryView: View {
    let entry: StocksEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        StocksWidgetBody(medium: family == .systemMedium, mood: entry.mood, moves: entry.moves)
            .containerBackground(S.card, for: .widget)
            .widgetURL(SignalFeed.url("stocks"))
    }
}

struct MoodWidgetEntryView: View {
    let entry: SignalEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let lock = family == .accessoryCircular || family == .accessoryRectangular
        MoodWidgetBody(kind: family == .accessoryCircular ? .circular : family == .accessoryRectangular ? .rectangular : family == .systemMedium ? .medium : .small,
                       board: entry.snapshot?.mood)
            .containerBackground(lock ? Color.clear : S.card, for: .widget)
            .widgetURL(SignalFeed.url("mood"))
    }
}

struct OddsWidgetEntryView: View {
    let entry: SignalEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let st = entry.settings, asset = st.oddsAsset, lev = st.oddsLeverage
        let data = entry.snapshot?.odds?.assets[asset]
        Group {
            if family == .accessoryRectangular {
                let sd = st.oddsSide == .short ? Side.short : .long
                let r = data?.result(leverage: lev, side: sd, thresholds: st.thresholds)
                OddsLockWidget(title: "\(asset) \(lev)x \(sd.rawValue)", odds: r?.odds ?? 0, level: r?.level ?? .lo, away: r?.away ?? 0)
                    .containerBackground(for: .widget) { AccessoryWidgetBackground() }
            } else {
                OddsWidgetView(asset: asset, leverage: lev, side: st.oddsSide, data: data, thresholds: st.thresholds)
                    .containerBackground(S.card, for: .widget)
            }
        }
        .widgetURL(SignalFeed.url("odds"))
    }
}

struct FlowWidgetEntryView: View {
    let entry: SignalEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let st = entry.settings
        GeometryReader { g in
            let large = family == .systemLarge
            let fit = Int((g.size.height - (large ? 76 : 28)) / 28)
            FlowWidgetView(board: entry.snapshot?.flow, window: st.flowWindow, scope: st.flowScope, rows: max(1, min(st.flowRows, fit)), hero: large)
        }
        .containerBackground(S.card, for: .widget)
        .widgetURL(SignalFeed.url("flow"))
    }
}

struct CrowdingWidgetEntryView: View {
    let entry: SignalEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        let assets = entry.settings.crowdAssets, b = entry.snapshot?.crowding
        Group {
            if family == .systemSmall {
                let k = assets.first ?? "SOL"
                CrowdingSmallView(asset: k, crowd: b?.assets[k])
            } else {
                CrowdingMediumView(assets: assets, board: b)
            }
        }
        .containerBackground(S.card, for: .widget)
        .widgetURL(SignalFeed.url("crowding"))
    }
}

struct MoodWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "x.mood", intent: MoodWidgetIntent.self, provider: MoodTimeline()) { e in
            MoodWidgetEntryView(entry: e)
        }
        .configurationDisplayName("Crypto mood")
        .description("Data by CoinGecko API")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular])
    }
}

struct StocksWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "x.stocks", intent: StocksWidgetIntent.self, provider: StocksTimeline()) { e in
            StocksWidgetEntryView(entry: e)
        }
        .configurationDisplayName("Stocks mood")
        .description("Data by CoinGecko API")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct OddsWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "x.odds", intent: OddsWidgetIntent.self, provider: OddsTimeline()) { e in
            OddsWidgetEntryView(entry: e)
        }
        .configurationDisplayName("Leverage odds")
        .description("Data by CoinGecko API")
        .supportedFamilies([.systemSmall, .accessoryRectangular])
    }
}

struct FlowWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "x.flow", intent: FlowWidgetIntent.self, provider: FlowTimeline()) { e in
            FlowWidgetEntryView(entry: e)
        }
        .configurationDisplayName("Money flow")
        .description("Data by CoinGecko API")
        .supportedFamilies([.systemLarge, .systemMedium])
    }
}

struct CrowdingWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "x.crowding", intent: CrowdingWidgetIntent.self, provider: CrowdingTimeline()) { e in
            CrowdingWidgetEntryView(entry: e)
        }
        .configurationDisplayName("Crowding")
        .description("Data by CoinGecko API")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
