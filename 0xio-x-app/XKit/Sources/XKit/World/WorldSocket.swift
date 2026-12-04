import Foundation

public struct WorldTick: Sendable, Equatable {
    public let ticker: String
    public let yesBid: Double?
    public let yesAsk: Double?
    public let noBid: Double?
    public let noAsk: Double?

    public var yes: Double? { WorldPrice.yes(yesBid: yesBid, yesAsk: yesAsk, noBid: noBid, noAsk: noAsk) }

    public static func parse(_ text: String) -> WorldTick? {
        guard let o = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any], o["channel"] as? String == "world_prices", o["type"] as? String == "ticker",
              let t = o["market_ticker"] as? String, WorldText.isTicker(t) else { return nil }
        var bad = false
        func p(_ k: String) -> Double? {
            guard let v = o[k], !(v is NSNull) else { return nil }
            guard let s = v as? String, let d = Double(s), d.isFinite, (0...1).contains(d) else { bad = true; return nil }
            return d
        }
        let tick = WorldTick(ticker: t, yesBid: p("yes_bid"), yesAsk: p("yes_ask"), noBid: p("no_bid"), noAsk: p("no_ask"))
        return bad ? nil : tick
    }
}

public enum WorldSocket {
    public static let most = 50

    public static func url(_ base: URL) -> URL? {
        guard var c = URLComponents(url: base.appendingPathComponent("v1/world/ws"), resolvingAgainstBaseURL: false) else { return nil }
        switch c.scheme?.lowercased() {
        case "https": c.scheme = "wss"
        case "http": c.scheme = "ws"
        default: return nil
        }
        return c.url
    }

    public static func frame(_ subscribe: Bool, _ tickers: [String]) -> String? {
        let t = Array(tickers.filter(WorldText.isTicker).prefix(most))
        guard !t.isEmpty, let d = try? JSONSerialization.data(withJSONObject: ["type": subscribe ? "subscribe" : "unsubscribe", "channel": "world_prices", "tickers": t], options: [.sortedKeys]) else { return nil }
        return String(data: d, encoding: .utf8)
    }

    public static func backoff(_ attempt: Int) -> Double { min(60, pow(2, Double(min(attempt, 6)))) }
}
