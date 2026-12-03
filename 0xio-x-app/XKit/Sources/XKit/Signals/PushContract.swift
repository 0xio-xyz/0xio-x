import Foundation

public struct PushTarget: Sendable, Hashable {
    public let device: String
    public let bundle: String
    public let env: String
    public init(device: String, bundle: String, env: String) { self.device = device; self.bundle = bundle; self.env = env }
}

public struct PositionRegistration: Sendable, Hashable {
    public let scope: Scope
    public let position: String
    public let asset: String
    public let side: Side
    public let leverage: Double
    public let entry: Double
    public let liq: Double
    public let notional: Double
    public let title: String
    public var activityToken: Data?
    public var startToken: Data?

    public init(scope: Scope, position: String, asset: String, side: Side, leverage: Double, entry: Double, liq: Double, notional: Double, title: String, activityToken: Data? = nil, startToken: Data? = nil) {
        self.scope = scope; self.position = position; self.asset = asset; self.side = side; self.leverage = leverage; self.entry = entry
        self.liq = liq; self.notional = notional; self.title = title; self.activityToken = activityToken; self.startToken = startToken
    }

    public func changed(from o: PositionRegistration) -> Bool {
        position != o.position || scope != o.scope || abs(liq - o.liq) / max(o.liq, 1e-9) >= 0.0005 || abs(notional - o.notional) / max(o.notional, 1e-9) >= 0.0005
    }
}

public enum PushBody {
    public static func hex(_ d: Data) -> String { d.map { String(format: "%02x", $0) }.joined() }

    static func encode(_ o: [String: Any]) -> Data { (try? JSONSerialization.data(withJSONObject: o, options: [.sortedKeys])) ?? Data() }

    public static func register(_ r: PositionRegistration, _ t: PushTarget) -> Data? {
        guard r.activityToken != nil || r.startToken != nil else { return nil }
        var o: [String: Any] = [
            "kind": "position", "device": t.device, "bundle": t.bundle, "env": t.env,
            "network": r.scope.network, "address": r.scope.address, "position": r.position,
            "asset": r.asset, "side": r.side.rawValue, "leverage": (r.leverage * 10).rounded() / 10,
            "entry": r.entry, "liq": r.liq, "notional": r.notional, "title": r.title,
        ]
        if let a = r.activityToken { o["activity_token"] = hex(a) }
        if let s = r.startToken { o["start_token"] = hex(s) }
        return encode(o)
    }

    public static func market(asset: String, leverage: Int, side: Side, startToken: Data, _ t: PushTarget) -> Data {
        encode(["kind": "market", "device": t.device, "bundle": t.bundle, "env": t.env, "asset": asset, "leverage": leverage, "side": side.rawValue, "start_token": hex(startToken)])
    }

    public static func unregisterPosition(scope: Scope, position: String?, device: String) -> Data {
        var o: [String: Any] = ["kind": "position", "device": device, "network": scope.network, "address": scope.address]
        if let position { o["position"] = position }
        return encode(o)
    }

    public static func unregisterMarket(asset: String, leverage: Int, side: Side, device: String) -> Data {
        encode(["kind": "market", "device": device, "asset": asset, "leverage": leverage, "side": side.rawValue])
    }

    public static func unregisterAll(device: String) -> Data { encode(["kind": "all", "device": device]) }
}

public struct PushChannels: Codable, Sendable, Hashable {
    public let channels: [String: String]
    public static func parse(_ d: Data) throws -> PushChannels { try JSONDecoder().decode(PushChannels.self, from: d) }
    public static func key(bundle: String, env: String) -> String { "push:channels:" + bundle + ":" + env }
    public subscript(_ name: String) -> String? { channels[name].flatMap { $0.isEmpty ? nil : $0 } }
}
