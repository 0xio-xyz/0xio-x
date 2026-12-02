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
    private var flowSpikeAt = Date.distantPast
    private var startTask: Task<Void, Never>?
    private var follows: [OddsFollow] = []

    init(sink: any PushTokenSink) { self.sink = sink }

    func channel(_ name: String) async -> String? { sink.live ? await sink.channel(name) : nil }

    func sync(_ b: SignalBoard, positionLive: Bool, events: [AlertEvent]) async {
        await syncOdds(b, positionLive: positionLive)
        await syncFlow(b, spike: events.contains { if case .flowSpike = $0 { true } else { false } })
        let flips = events.compactMap { e -> String? in if case let .crowdingFlip(s, _, _) = e { s } else { nil } }
        await syncCrowding(b, flips: flips)
        observeStarts(b.settings.follows)
    }

    func syncOdds(_ b: SignalBoard, positionLive: Bool) async {
        guard !positionLive, let f = b.settings.follows.first, let st = b.oddsState(f) else {
            await Islands.end(OddsActivity.self)
            return
        }
        let attrs = OddsActivity(asset: f.asset, leverage: f.leverage, side: f.side.rawValue)
        let asset = f.asset, lev = f.leverage, side = f.side.rawValue
        let same: @Sendable (OddsActivity) -> Bool = { $0.asset == asset && $0.leverage == lev && $0.side == side }
        await Islands.end(OddsActivity.self, where: same)
        if await Islands.update(OddsActivity.self, where: same, st) { return }
        let ch = await channel(SignalChannel.odds(f.asset, f.leverage))
        _ = Islands.request(attrs, st, channel: ch)
    }

    func syncFlow(_ b: SignalBoard, spike: Bool) async {
        guard let f = b.flow, let st = FlowState.of(f) else { return }
        let any: @Sendable (FlowActivity) -> Bool = { _ in true }
        if spike && b.settings.spikeAlerts {
            flowSpikeAt = Date()
            let alert = (st.symbol + (st.netM15 < 0 ? " net sell spike" : " net buy spike"), FlowMath.short(st.netM15) + " in 15 min")
            if await Islands.update(FlowActivity.self, where: any, st, alert: alert) { return }
            let ch = await channel(SignalChannel.flow)
            _ = Islands.request(FlowActivity(network: "solana"), st, channel: ch)
            return
        }
        guard !Islands.active(FlowActivity.self).isEmpty else { return }
        if !b.settings.spikeAlerts || (!st.spike && Date().timeIntervalSince(flowSpikeAt) > Islands.stale) {
            await Islands.end(FlowActivity.self, policy: .default)
        } else {
            _ = await Islands.update(FlowActivity.self, where: any, st)
        }
    }

    func syncCrowding(_ b: SignalBoard, flips: [String]) async {
        guard let c = b.crowding else { return }
        let on = b.settings.flipAlerts
        let done = Set(c.assets.filter { !$0.value.leverageLed || !on }.map(\.key))
        await Islands.end(CrowdingActivity.self, where: { !done.contains($0.asset) }, policy: .default)
        for k in Islands.active(CrowdingActivity.self).map(\.asset) where !flips.contains(k) {
            guard let x = c.assets[k] else { continue }
            _ = await Islands.update(CrowdingActivity.self, where: { $0.asset == k }, CrowdingState(x, asOf: c.asOfSeconds))
        }
        guard on else { return }
        for k in flips {
            guard let x = c.assets[k] else { continue }
            let st = CrowdingState(x, asOf: c.asOfSeconds)
            if await Islands.update(CrowdingActivity.self, where: { $0.asset == k }, st, alert: (k + " turned leverage-led", x.label)) { continue }
            let ch = await channel(SignalChannel.crowding(k))
            _ = Islands.request(CrowdingActivity(asset: k), st, channel: ch)
        }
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
        }
    }
}
