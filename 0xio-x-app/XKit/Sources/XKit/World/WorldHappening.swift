import Foundation

public struct HappeningLead: Sendable, Equatable {
    public static let ticks = 3
    public private(set) var hero: String?
    private(set) var challenger: String?
    private(set) var streak = 0

    public init(hero: String? = nil) { self.hero = hero }

    static func leader(_ counts: [String: Int]) -> String? {
        counts.max { a, b in a.value != b.value ? a.value < b.value : a.key > b.key }?.key
    }

    @discardableResult
    public mutating func step(_ counts: [String: Int]) -> Bool {
        guard let lead = Self.leader(counts) else { return false }
        guard let h = hero, let mine = counts[h] else {
            let changed = hero != lead
            hero = lead; challenger = nil; streak = 0
            return changed
        }
        if lead == h || counts[lead] == mine { challenger = nil; streak = 0; return false }
        streak = lead == challenger ? streak + 1 : 1
        challenger = lead
        guard streak >= Self.ticks else { return false }
        hero = lead; challenger = nil; streak = 0
        return true
    }
}

public enum WorldHappening {
    public static let window: Int64 = 300

    public static func liveMarkets(_ events: [WorldEvent], now: Int64) -> [WorldMarket] {
        var seen = Set<String>()
        return events.flatMap(\.markets).filter { m in m.live && (m.closeTime ?? 0) > now && seen.insert(m.ticker).inserted }
    }

    public static func closing(_ events: [WorldEvent], excluding: String?, now: Int64, limit: Int = 3) -> [String] {
        liveMarkets(events, now: now).filter { $0.ticker != excluding }
            .sorted { ($0.closeTime ?? .max, $0.ticker) < ($1.closeTime ?? .max, $1.ticker) }
            .prefix(limit).map(\.ticker)
    }

    public static func candidates(_ events: [WorldEvent], now: Int64, busiest: Int = 5, soonest: Int = 3) -> [String] {
        var seen = Set<String>()
        let byVolume = events.filter { $0.live }.sorted { ($0.volume24h ?? 0, $1.ticker) > ($1.volume24h ?? 0, $0.ticker) }
            .compactMap { e in e.lead.flatMap { m in m.live && (m.closeTime ?? 0) > now ? m.ticker : nil } }
        return (byVolume.prefix(busiest) + closing(events, excluding: nil, now: now, limit: soonest)).filter { seen.insert($0).inserted }
    }

    public static func count(_ d: Data) throws -> Int {
        struct Raw: Decodable { let count: Int }
        guard let r = try? JSONDecoder().decode(Raw.self, from: d), r.count >= 0 else { throw WorldError.badResponse }
        return r.count
    }

    public static func hourAgo(_ points: [WorldPoint], now: Int64) -> Double? {
        let t = now - 3600
        guard let first = points.first, first.time <= t + 900 else { return nil }
        return points.last { $0.time <= t }?.yes ?? first.yes
    }

    public static func move(now: Double?, hourAgo: Double?) -> Int? {
        guard let n = now, let h = hourAgo else { return nil }
        return Int((n * 100).rounded()) - Int((h * 100).rounded())
    }

    public static func moveText(_ v: Int) -> String { v > 0 ? "+\(v)" : v < 0 ? "-\(-v)" : "0" }

    static let month = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    public static func countdown(_ seconds: Int64, close: Int64, calendar: Calendar = .current) -> String {
        let s = max(0, seconds)
        if s < 3600 { return String(format: "%02d:%02d", s / 60, s % 60) }
        if s < 86_400 { return "\(s / 3600)h \((s % 3600) / 60)m" }
        let d = calendar.dateComponents([.month, .day], from: Date(timeIntervalSince1970: TimeInterval(close)))
        return month[max(0, min(11, (d.month ?? 1) - 1))] + " \(d.day ?? 1)"
    }

    public static func volume(_ units: Double?) -> String {
        guard let u = units, u.isFinite, u > 0 else { return "$0" }
        let v = u / 1e6
        if v >= 1e6 { return "$" + String(format: "%.1f", v / 1e6) + "M" }
        if v >= 1e3 { return "$\(Int((v / 1e3).rounded()))K" }
        return "$\(Int(v.rounded()))"
    }
}
