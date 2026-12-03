import Foundation

public struct SignalWatchStore: Sendable {
    public let suite: String
    public init(suite: String) { self.suite = suite }
    var defaults: UserDefaults { (suite.isEmpty ? nil : UserDefaults(suiteName: suite)) ?? .standard }

    public static func key(_ s: Scope) -> String { s.key("signal-watch") }

    public func load(_ s: Scope) -> SignalWatch {
        guard let d = defaults.data(forKey: Self.key(s)), let v = try? JSONDecoder().decode(SignalWatch.self, from: d) else { return SignalWatch() }
        return v
    }

    public func save(_ w: SignalWatch, _ s: Scope) {
        guard let d = try? JSONEncoder().encode(w) else { return }
        defaults.set(d, forKey: Self.key(s))
    }

    public func clear(_ s: Scope) { defaults.removeObject(forKey: Self.key(s)) }

    public func check(_ s: Scope, flow: FlowBoard?, crowding: CrowdingBoard?, mood: MoodBoard?, spikeAlerts: Bool, flipAlerts: Bool) -> [AlertEvent] {
        var w = load(s)
        let out = w.check(flow: flow, crowding: crowding, mood: mood, spikeAlerts: spikeAlerts, flipAlerts: flipAlerts)
        save(w, s)
        return out
    }
}

public enum SignalRefresh {
    public static let every: TimeInterval = 15 * 60
    public static func id(bundle: String) -> String { bundle + ".refresh" }
    public static func next(after now: Date) -> Date { now.addingTimeInterval(every) }
}
