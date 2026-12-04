import AppIntents
import WidgetKit
import XKit

enum WidgetEnv {
    static func value(_ key: String) -> String {
        let v = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces)
        return v.hasPrefix("$(") ? "" : v
    }

    static var cache: WidgetCache { WidgetCache(suite: value("XAppGroup")) }
    static var client: PricesClient? { PricesClient(value("XPricesURL")) }
    static var network: String { cache.network ?? "" }
    static var catalog: Catalog? { cache.catalog(network) }
}

struct AssetEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Asset"
    static let defaultQuery = AssetQuery()
    let id: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id)") }
}

struct AssetQuery: EntityQuery {
    func symbols() -> [String] {
        WidgetEnv.catalog?.assets.map(\.symbol) ?? WidgetEnv.cache.load(WidgetEnv.network)?.symbols ?? []
    }
    func entities(for identifiers: [String]) async throws -> [AssetEntity] { identifiers.filter(symbols().contains).map(AssetEntity.init) }
    func suggestedEntities() async throws -> [AssetEntity] { symbols().map(AssetEntity.init) }
    func defaultResult() async -> AssetEntity? { symbols().contains("SOL") ? AssetEntity(id: "SOL") : symbols().first.map(AssetEntity.init) }
}

struct FollowAssetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Follow an asset"
    @Parameter(title: "Asset") var asset: AssetEntity?
    init() {}
}

struct MarketEntry: TimelineEntry {
    let date: Date
    let symbol: String
    let snapshot: WidgetSnapshot?
}

struct MarketTimeline: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> MarketEntry { MarketEntry(date: Date(), symbol: "SOL", snapshot: nil) }

    func snapshot(for configuration: FollowAssetIntent, in context: Context) async -> MarketEntry {
        MarketEntry(date: Date(), symbol: configuration.asset?.id ?? "SOL", snapshot: WidgetEnv.cache.load(WidgetEnv.network))
    }

    func timeline(for configuration: FollowAssetIntent, in context: Context) async -> Timeline<MarketEntry> {
        let symbol = configuration.asset?.id ?? "SOL", now = Date()
        var snap = WidgetEnv.cache.load(WidgetEnv.network)
        if !WidgetEnv.network.isEmpty, let c = WidgetEnv.client { snap = await WidgetFeed.load(c, network: WidgetEnv.network, follow: [symbol], cache: WidgetEnv.cache, now: now) ?? snap }
        return Timeline(entries: [MarketEntry(date: now, symbol: symbol, snapshot: snap)], policy: .after(now.addingTimeInterval(SignalFeed.every)))
    }
}
