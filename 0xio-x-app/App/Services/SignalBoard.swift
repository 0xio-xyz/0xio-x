import Foundation
import SwiftUI
import UIKit
import WidgetKit
import XKit

@MainActor @Observable
final class SignalBoard {
    var odds: OddsBoard?
    var flow: FlowBoard?
    var crowding: CrowdingBoard?
    var mood: MoodBoard?
    var settings = SignalSettings()
    var failed = false
    private(set) var scope: Scope?
    @ObservationIgnored private var network = ""
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var watch = SignalWatch()
    @ObservationIgnored private var widgetsAt = Date.distantPast
    @ObservationIgnored let source: any SignalsSource
    @ObservationIgnored var onPoll: ((Scope, [AlertEvent]) -> Void)?
    @ObservationIgnored var onSettings: ((SignalSettings, SignalSettings) -> Void)?

    static var group: String { AppConfig.value("XAppGroup") }
    var store: SignalStore { SignalStore(suite: Self.group) }
    var cache: SignalCache { SignalCache(suite: Self.group) }

    init(source: any SignalsSource = AppConfig.signals) { self.source = source }

    func start(_ s: Scope, network n: String) {
        task?.cancel()
        scope = s
        network = n
        watch = SignalWatch()
        settings = store.load(s)
        store.setActive(s)
        let c = cache.load(n)
        odds = c?.odds; flow = c?.flow; crowding = c?.crowding; mood = c?.mood
        task = Task { [weak self] in
            var delay = 30.0
            while !Task.isCancelled {
                guard let self else { return }
                let ok = await self.poll()
                delay = ok ? 30 : min(120, delay * 1.5)
                try? await Task.sleep(for: .seconds(delay))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        scope = nil
        store.setActive(nil)
        settings = SignalSettings()
    }

    func update(_ change: (inout SignalSettings) -> Void) {
        let old = settings
        change(&settings)
        guard let s = scope, settings != old else { return }
        store.save(settings, s)
        onSettings?(old, settings)
        WidgetCenter.shared.reloadAllTimelines()
    }

    var leverages: [Int] { Array(Set(OddsMath.leverages + [settings.oddsLeverage] + settings.follows.map(\.leverage))).sorted() }

    @discardableResult
    func poll() async -> Bool {
        guard let s = scope else { return false }
        let src = source, lev = leverages, spike = settings.spikeUSD
        async let o = try? src.odds(leverages: lev)
        async let f = try? src.flow(spikeUSD: spike)
        async let c = try? src.crowding()
        async let m = try? src.mood()
        let (oo, ff, cc, mm) = await (o, f, c, m)
        guard scope == s else { return false }
        if let oo { odds = oo }
        if let ff { flow = ff }
        if let cc { crowding = cc }
        if let mm { mood = mm }
        failed = oo == nil && ff == nil && cc == nil && mm == nil
        cache.save(SignalSnapshot(network: network, odds: odds, flow: flow, crowding: crowding, mood: mood))
        let events = watch.check(flow: ff, crowding: cc, mood: mm, spikeAlerts: settings.spikeAlerts, flipAlerts: settings.flipAlerts)
        onPoll?(s, events)
        if Date().timeIntervalSince(widgetsAt) > 300 {
            widgetsAt = Date()
            WidgetCenter.shared.reloadAllTimelines()
        }
        return !failed
    }

    func saveLogos(_ logos: LogoStore) {
        let g = Self.group
        guard !g.isEmpty else { return }
        for a in SignalChannel.assets where !SignalLogos.has(g, a) {
            if let i = logos.image(a) { SignalLogos.save(g, a, i) }
        }
        guard let client = AppConfig.prices else { return }
        let rows = (flow?.all ?? []).filter { !SignalLogos.has(g, $0.mint) }.prefix(12)
        guard !rows.isEmpty else { return }
        Task.detached {
            for r in rows {
                guard let u = client.logoURL(r.logoPath), let (d, resp) = try? await URLSession.shared.data(from: u), (resp as? HTTPURLResponse)?.statusCode == 200, let i = UIImage(data: d) else { continue }
                await MainActor.run { SignalLogos.save(g, r.mint, i) }
            }
        }
    }

    func asset(_ k: String) -> OddsAsset? { odds?.assets[k] }

    func result(_ f: OddsFollow) -> OddsResult? { asset(f.asset)?.result(leverage: f.leverage, side: f.side, thresholds: settings.thresholds) }

    func oddsState(_ f: OddsFollow) -> OddsState? {
        guard let a = asset(f.asset) else { return nil }
        return OddsState.of(a, leverage: f.leverage, asOf: odds?.asOfSeconds ?? Int(Date().timeIntervalSince1970), thresholds: settings.thresholds)
    }
}
