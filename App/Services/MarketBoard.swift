import Foundation
import XKit

@MainActor @Observable
final class MarketBoard {
    var mood: Reading<[Int]>?
    var vix: Reading<[Double]>?
    var volatility: Reading<Double>?
    var perps: Reading<PerpStats>?
    let source: any MarketDataSource
    private var scope: Scope?
    private var task: Task<Void, Never>?

    init(source: any MarketDataSource) {
        self.source = source
    }

    func start(_ s: Scope) {
        task?.cancel()
        scope = s
        mood = load(.mood)
        vix = load(.vix)
        volatility = load(.volatility)
        perps = load(.perps)
        task = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refresh()
                try? await Task.sleep(for: .seconds(60))
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        scope = nil
        mood = nil; vix = nil; volatility = nil; perps = nil
    }

    func refresh() async {
        guard let s = scope else { return }
        if stale(mood?.at, .mood), let v = try? await source.mood(), scope == s { mood = v; save(v, .mood) }
        if stale(vix?.at, .vix), let v = try? await source.vix(), scope == s { vix = v; save(v, .vix) }
        if stale(volatility?.at, .volatility), let v = try? await source.volatility(), scope == s { volatility = v; save(v, .volatility) }
        if stale(perps?.at, .perps), let v = try? await source.perps(), scope == s { perps = v; save(v, .perps) }
    }

    func stale(_ at: Date?, _ f: Feed) -> Bool { at.map { Date().timeIntervalSince($0) > f.ttl } ?? true }

    func load<T>(_ f: Feed) -> Reading<T>? {
        guard let s = scope, let d = UserDefaults.standard.data(forKey: s.key("feed-" + f.rawValue)) else { return nil }
        return try? JSONDecoder().decode(Reading<T>.self, from: d)
    }

    func save<T>(_ r: Reading<T>, _ f: Feed) {
        guard let s = scope, let d = try? JSONEncoder().encode(r) else { return }
        UserDefaults.standard.set(d, forKey: s.key("feed-" + f.rawValue))
    }
}
