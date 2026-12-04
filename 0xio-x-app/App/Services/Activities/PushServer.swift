import Foundation
import Security
import XKit

protocol PushTokenSink {
    var live: Bool { get }
    func register(_ r: PositionRegistration) async
    func unregister(scope: Scope, position: String?) async
    func registerMarket(_ f: OddsFollow, startToken: Data) async
    func unregisterMarket(_ f: OddsFollow) async
    func unregisterAll() async
    func channel(_ name: String) async -> String?
    var target: PushTarget? { get }
    func registerLive(_ body: Data) async
    func unregisterLive(kind: String, scope: Scope) async
    func unregisterRaw(_ body: Data) async
}

struct NoPushServer: PushTokenSink {
    var live: Bool { false }
    func register(_ r: PositionRegistration) async {}
    func unregister(scope: Scope, position: String?) async {}
    func registerMarket(_ f: OddsFollow, startToken: Data) async {}
    func unregisterMarket(_ f: OddsFollow) async {}
    func unregisterAll() async {}
    func channel(_ name: String) async -> String? { nil }
    var target: PushTarget? { nil }
    func registerLive(_ body: Data) async {}
    func unregisterLive(kind: String, scope: Scope) async {}
    func unregisterRaw(_ body: Data) async {}
}

enum DeviceID {
    static let service = "x.push.device"

    static var value: String {
        if let v = read() { return v }
        let v = UUID().uuidString
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "device",
                                kSecValueData as String: Data(v.utf8), kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        SecItemAdd(q as CFDictionary, nil)
        return read() ?? v
    }

    static func read() -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: "device", kSecReturnData as String: true]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
}

final class PushServer: PushTokenSink {
    let base: URL
    let auth: any AuthService
    let push: PushTarget
    var target: PushTarget? { push }
    private var channels: PushChannels?

    init?(_ s: String, auth: any AuthService) {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), u.scheme == "https", u.host != nil else { return nil }
        base = u
        self.auth = auth
        #if DEBUG
        let env = "sandbox"
        #else
        let env = "production"
        #endif
        push = PushTarget(device: DeviceID.value, bundle: Bundle.main.bundleIdentifier ?? "", env: env)
        channels = UserDefaults.standard.data(forKey: PushChannels.key(bundle: push.bundle, env: push.env)).flatMap { try? PushChannels.parse($0) }
    }

    var live: Bool { true }

    func post(_ path: String, _ body: Data?) async {
        guard let body, let url = URL(string: path, relativeTo: base) else { return }
        for attempt in 0..<2 {
            guard let token = try? await auth.accessToken() else { return }
            var r = URLRequest(url: url, timeoutInterval: 10)
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
            r.httpBody = body
            guard let (_, resp) = try? await URLSession.shared.data(for: r) else { return }
            if (resp as? HTTPURLResponse)?.statusCode != 401 || attempt == 1 { return }
        }
    }

    func register(_ r: PositionRegistration) async { await post("/v1/register", PushBody.register(r, push)) }
    func unregister(scope: Scope, position: String?) async { await post("/v1/unregister", PushBody.unregisterPosition(scope: scope, position: position, device: push.device)) }
    func registerMarket(_ f: OddsFollow, startToken: Data) async {
        await post("/v1/register", PushBody.market(asset: f.asset, leverage: f.leverage, side: f.side, startToken: startToken, push))
    }
    func unregisterMarket(_ f: OddsFollow) async { await post("/v1/unregister", PushBody.unregisterMarket(asset: f.asset, leverage: f.leverage, side: f.side, device: push.device)) }
    func registerLive(_ body: Data) async { await post("/v1/register", body) }
    func unregisterLive(kind: String, scope: Scope) async {
        await post("/v1/unregister", PushBody.unregisterLive(kind: kind, scope: scope, device: push.device))
    }
    func unregisterRaw(_ body: Data) async { await post("/v1/unregister", body) }
    func unregisterAll() async { await post("/v1/unregister", PushBody.unregisterAll(device: push.device)) }

    func channel(_ name: String) async -> String? {
        if channels == nil {
            var c = URLComponents(url: base.appendingPathComponent("v1/channels"), resolvingAgainstBaseURL: true)
            c?.queryItems = [URLQueryItem(name: "bundle", value: push.bundle), URLQueryItem(name: "env", value: push.env)]
            if let u = c?.url, let (d, r) = try? await URLSession.shared.data(from: u), (r as? HTTPURLResponse)?.statusCode == 200, let p = try? PushChannels.parse(d) {
                channels = p
                UserDefaults.standard.set(d, forKey: PushChannels.key(bundle: push.bundle, env: push.env))
            }
        }
        return channels?[name]
    }
}
