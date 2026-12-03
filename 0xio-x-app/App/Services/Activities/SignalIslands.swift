import ActivityKit
import Foundation
import XKit

enum Islands {
    nonisolated static let stale: TimeInterval = 20 * 60

    nonisolated static func content<S>(_ s: S) -> ActivityContent<S> { ActivityContent(state: s, staleDate: Date().addingTimeInterval(stale)) }

    nonisolated static func end<A: ActivityAttributes>(_ t: A.Type, where keep: (@Sendable (A) -> Bool)? = nil, policy: ActivityUIDismissalPolicy = .immediate) async {
        for a in Activity<A>.activities where !(keep?(a.attributes) ?? false) { await a.end(nil, dismissalPolicy: policy) }
    }

    nonisolated static func update<A: ActivityAttributes>(_ t: A.Type, where match: @Sendable (A) -> Bool, _ s: A.ContentState, alert: (title: String, body: String)? = nil) async -> Bool where A.ContentState: Sendable {
        var hit = false
        for a in Activity<A>.activities where a.activityState == .active && match(a.attributes) {
            hit = true
            if let alert {
                await a.update(content(s), alertConfiguration: AlertConfiguration(title: LocalizedStringResource(stringLiteral: alert.title), body: LocalizedStringResource(stringLiteral: alert.body), sound: .default))
            } else {
                await a.update(content(s))
            }
        }
        return hit
    }

    nonisolated static func request<A: ActivityAttributes>(_ attrs: A, _ s: A.ContentState, channel: String?) -> Bool {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return false }
        if #available(iOS 18.0, *), let channel, (try? Activity.request(attributes: attrs, content: content(s), pushType: .channel(channel))) != nil { return true }
        return (try? Activity.request(attributes: attrs, content: content(s), pushType: nil)) != nil
    }

    nonisolated static func active<A: ActivityAttributes>(_ t: A.Type) -> [A] { Activity<A>.activities.filter { $0.activityState == .active }.map(\.attributes) }
}

@MainActor
final class SignalIslands {
    let sink: any PushTokenSink
    private var startTask: Task<Void, Never>?
    private var follows: [OddsFollow] = []

    init(sink: any PushTokenSink) { self.sink = sink }

    func channel(_ name: String) async -> String? { sink.live ? await sink.channel(name) : nil }

    func sync(_ b: SignalBoard, stocks: StocksMood?, positionLive: Bool, events: [AlertEvent]) async {
        let c = b.settings.island, kind = positionLive ? IslandKind.off : c.kind
        await Islands.end(FlowActivity.self)
        await syncOdds(b, c, on: kind == .odds)
        let flips = events.compactMap { e -> String? in if case let .crowdingFlip(s, _, _) = e { s } else { nil } }
        await syncCrowding(b, c, on: kind == .crowding, flip: b.settings.flipAlerts && flips.contains(c.crowdAsset))
        await syncReading(b, c, kind: kind, stocks: stocks, events: events)
        observeStarts(kind == .odds ? [c.odds] : [])
    }

    func syncOdds(_ b: SignalBoard, _ c: IslandChoice, on: Bool) async {
        guard on else { await Islands.end(OddsActivity.self); return }
        let f = c.odds
        guard let st = b.oddsState(f) else { return }
        let asset = f.asset, lev = f.leverage, side = f.side.rawValue
        let same: @Sendable (OddsActivity) -> Bool = { $0.asset == asset && $0.leverage == lev && $0.side == side }
        await Islands.end(OddsActivity.self, where: same)
        if await Islands.update(OddsActivity.self, where: same, st) { return }
        let ch = await channel(SignalChannel.odds(f.asset, f.leverage))
        _ = Islands.request(OddsActivity(asset: asset, leverage: lev, side: side), st, channel: ch)
    }

    func syncCrowding(_ b: SignalBoard, _ c: IslandChoice, on: Bool, flip: Bool) async {
        guard on else { await Islands.end(CrowdingActivity.self); return }
        let k = c.crowdAsset
        guard let board = b.crowding, let x = board.assets[k] else { return }
        let st = CrowdingState(x, asOf: board.asOfSeconds)
        await Islands.end(CrowdingActivity.self, where: { $0.asset == k })
        if await Islands.update(CrowdingActivity.self, where: { $0.asset == k }, st, alert: flip ? (k + " turned leverage-led", x.label) : nil) { return }
        let ch = await channel(SignalChannel.crowding(k))
        _ = Islands.request(CrowdingActivity(asset: k), st, channel: ch)
    }

    func syncReading(_ b: SignalBoard, _ c: IslandChoice, kind: IslandKind, stocks: StocksMood?, events: [AlertEvent]) async {
        let st: ReadingState?, option: String
        var alert: (title: String, body: String)?
        switch kind {
        case .flow:
            st = b.flow.map { ReadingState.flow($0, window: c.flowWindow, scope: c.flowScope) }
            option = c.flowWindow.rawValue + ":" + c.flowScope.rawValue
            if b.settings.spikeAlerts, let e = events.first(where: { if case .flowSpike = $0 { true } else { false } }) { alert = (e.title, e.body(amounts: false)) }
        case .mood:
            st = b.mood.flatMap(ReadingState.mood)
            option = ""
            if let e = events.first(where: { if case .moodExtreme = $0 { true } else { false } }) { alert = (e.title, e.body(amounts: false)) }
        case .stocks:
            st = stocks.map { ReadingState.stocks($0, asOf: Int(Date().timeIntervalSince1970)) }
            option = ""
        default:
            await Islands.end(ReadingActivity.self)
            return
        }
        guard let st else { return }
        let k = kind.rawValue
        let same: @Sendable (ReadingActivity) -> Bool = { $0.kind == k && $0.option == option }
        await Islands.end(ReadingActivity.self, where: same)
        if await Islands.update(ReadingActivity.self, where: same, st, alert: alert) { return }
        _ = Islands.request(ReadingActivity(kind: k, option: option), st, channel: nil)
    }

    func observeStarts(_ f: [OddsFollow]) {
        guard sink.live, f != follows else { return }
        let gone = follows.filter { !f.contains($0) }
        follows = f
        for g in gone { Task { await sink.unregisterMarket(g) } }
        startTask?.cancel()
        guard #available(iOS 17.2, *), !f.isEmpty else { return }
        startTask = Task { [sink] in
            for await t in Activity<OddsActivity>.pushToStartTokenUpdates {
                for x in f { await sink.registerMarket(x, startToken: t) }
            }
        }
    }

    func endAll() {
        startTask?.cancel()
        startTask = nil
        follows = []
        Task {
            await Islands.end(OddsActivity.self)
            await Islands.end(FlowActivity.self)
            await Islands.end(CrowdingActivity.self)
            await Islands.end(ReadingActivity.self)
        }
    }
}
