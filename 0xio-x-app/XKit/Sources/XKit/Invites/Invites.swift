import Foundation

public enum InviteCode {
    public static let alphabet = Array("ABCDEFGHJKMNPQRSTUVWXYZ23456789")
    public static let length = 8

    public static func normalize(_ s: String) -> String {
        String(s.uppercased().filter { alphabet.contains($0) }.prefix(length))
    }

    public static func isCode(_ s: String) -> Bool { s.count == length && s.allSatisfy { alphabet.contains($0) } }

    public static func format(_ s: String) -> String {
        let c = normalize(s)
        return c.count > 4 ? String(c.prefix(4)) + "-" + String(c.dropFirst(4)) : c
    }

    public static func shareText(_ code: String, host: String) -> String {
        "Join me on 0xio X with my invite " + host + "/i/" + format(code)
    }
}

public struct InvitePerson: Sendable, Equatable, Codable {
    public let address: String?
    public let team: Bool
    public init(address: String?, team: Bool = false) { self.address = address; self.team = team }
    public static let team = InvitePerson(address: nil, team: true)

    enum CodingKeys: String, CodingKey { case address, team }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        team = (try? c.decodeIfPresent(Bool.self, forKey: .team)) ?? false
        let a = try? c.decodeIfPresent(String.self, forKey: .address)
        address = a.flatMap { SolanaAddress.isValid($0) ? $0 : nil }
    }

    public func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        if team { try c.encode(true, forKey: .team) } else { try c.encode(address, forKey: .address) }
    }

    public var label: String { team ? "0xio X" : address.map { SolanaAddress.middleCut($0, keep: 4) } ?? "" }
}

public enum InviteCheck: Sendable, Equatable {
    case valid(InvitePerson)
    case invalid, used, expired, revoked, limited, offline
}

public enum InviteCodeState: String, Sendable, Codable { case available, used, revoked, expired }

public struct InviteOwnCode: Sendable, Equatable, Codable, Identifiable {
    public let code: String
    public let state: InviteCodeState
    public let usedBy: InvitePerson?
    public var id: String { code }
    public init(code: String, state: InviteCodeState, usedBy: InvitePerson?) { self.code = code; self.state = state; self.usedBy = usedBy }
    enum CodingKeys: String, CodingKey { case code, state, usedBy = "used_by" }

    public init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        code = InviteCode.normalize(try c.decode(String.self, forKey: .code))
        state = (try? c.decode(InviteCodeState.self, forKey: .state)) ?? .revoked
        usedBy = try c.decodeIfPresent(InvitePerson.self, forKey: .usedBy)
    }
}

public struct InviteMe: Sendable, Equatable, Codable {
    public let joined: Bool
    public let invitedBy: InvitePerson?
    public let address: String?
    public let codes: [InviteOwnCode]
    public init(joined: Bool, invitedBy: InvitePerson?, address: String? = nil, codes: [InviteOwnCode]) { self.joined = joined; self.invitedBy = invitedBy; self.address = address; self.codes = codes }
    enum CodingKeys: String, CodingKey { case joined, invitedBy = "invited_by", address, codes }
}

public enum InviteError: Error, Equatable { case unauthorized, offline, badData, badAddress }

public enum InviteParse {
    struct Reply: Decodable {
        let status: String
        let invitedBy: InvitePerson?
        enum CodingKeys: String, CodingKey { case status, invitedBy = "invited_by" }
    }

    public static func check(_ d: Data) throws -> InviteCheck {
        let r = try JSONDecoder().decode(Reply.self, from: d)
        switch r.status {
        case "ok": return .valid(r.invitedBy ?? .team)
        case "used": return .used
        case "expired": return .expired
        case "revoked": return .revoked
        case "limited": return .limited
        case "invalid": return .invalid
        default: throw InviteError.badData
        }
    }

    public static func me(_ d: Data) throws -> InviteMe {
        let m = try JSONDecoder().decode(InviteMe.self, from: d)
        guard !m.joined || m.invitedBy != nil else { throw InviteError.badData }
        return m
    }
}

public protocol InviteService: Sendable {
    func check(_ code: String, token: String) async throws -> InviteCheck
    func redeem(_ code: String, address: String, token: String) async throws -> InviteCheck
    func me(token: String) async throws -> InviteMe
    func gate() async -> Bool?
}

public extension InviteService {
    func gate() async -> Bool? { nil }
}

public struct InvitesClient: InviteService {
    public typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)
    public let base: URL
    let send: Send

    public init?(_ s: String, send: Send? = nil) {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), u.scheme == "https", u.host != nil else { return nil }
        base = u
        self.send = send ?? { r in
            let (d, resp) = try await URLSession.shared.data(for: r)
            return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    func request(_ path: String, token: String, body: [String: String]? = nil) async throws -> (Data, Int) {
        guard let url = URL(string: path, relativeTo: base) else { throw InviteError.badData }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
        if let body {
            r.httpMethod = "POST"
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
            r.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        }
        do {
            let (d, code) = try await send(r)
            if code == 401 { throw InviteError.unauthorized }
            return (d, code)
        } catch let e as InviteError { throw e } catch { throw InviteError.offline }
    }

    func codeCall(_ path: String, _ code: String, address: String? = nil, token: String) async throws -> InviteCheck {
        let c = InviteCode.normalize(code)
        guard InviteCode.isCode(c) else { return .invalid }
        var body = ["code": c]
        if let address { body["address"] = address }
        let (d, status) = try await request(path, token: token, body: body)
        if status == 429 { return .limited }
        if status == 400 || status == 403, path == "/v1/redeem" { throw InviteError.badAddress }
        guard status == 200 else { throw InviteError.offline }
        return try InviteParse.check(d)
    }

    public func check(_ code: String, token: String) async throws -> InviteCheck { try await codeCall("/v1/check", code, token: token) }

    public func redeem(_ code: String, address: String, token: String) async throws -> InviteCheck {
        guard SolanaAddress.isValid(address) else { throw InviteError.badAddress }
        do { return try await codeCall("/v1/redeem", code, address: address, token: token) } catch InviteError.offline {
            return try await codeCall("/v1/redeem", code, address: address, token: token)
        }
    }

    public func me(token: String) async throws -> InviteMe {
        let (d, status) = try await request("/v1/me", token: token)
        guard status == 200 else { throw InviteError.offline }
        return try InviteParse.me(d)
    }

    public func gate() async -> Bool? {
        guard let url = URL(string: "/v1/gate", relativeTo: base) else { return nil }
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        guard let (d, status) = try? await send(r), status == 200,
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return nil }
        return o["required"] as? Bool
    }
}

#if DEBUG
public actor MockInvites: InviteService {
    public static let inviter = InvitePerson(address: "7xKXtg2CW87d97TXJSDpbD5jBkheTqA83TZRuJosgAsU")
    static let codes: [String: InviteCheck] = ["K7MQ4RTX": .valid(inviter), "H3WP9CXD": .used, "R2VB6TNJ": .expired, "M8FQ3KZA": .revoked]
    var joined: InvitePerson?
    let delay: Duration
    public init(joined: Bool = false, delay: Duration = .milliseconds(700)) { self.joined = joined ? Self.inviter : nil; self.delay = delay }

    public func check(_ code: String, token: String) async throws -> InviteCheck {
        try await Task.sleep(for: delay)
        return Self.codes[InviteCode.normalize(code)] ?? .invalid
    }

    public func redeem(_ code: String, address: String, token: String) async throws -> InviteCheck {
        if let j = joined { return .valid(j) }
        let r = try await check(code, token: token)
        if case .valid(let p) = r { joined = p }
        return r
    }

    public func me(token: String) async throws -> InviteMe {
        guard let j = joined else { return InviteMe(joined: false, invitedBy: nil, codes: []) }
        return InviteMe(joined: true, invitedBy: j, codes: [
            InviteOwnCode(code: "TQ4H8WCN", state: .used, usedBy: InvitePerson(address: "9WzDXwBbmkg8ZTbNMqUxvQRAyrZzDsGYdLVL9zYtAWWM")),
            InviteOwnCode(code: "P6XZ3MDK", state: .available, usedBy: nil),
            InviteOwnCode(code: "B9RU5GHY", state: .revoked, usedBy: nil),
        ])
    }

}
#endif

public enum WaitlistResult: String, Sendable { case ok, duplicate, invalid, limited }

public struct WaitlistClient: Sendable {
    public let url: URL
    let send: InvitesClient.Send

    public init?(_ s: String, send: InvitesClient.Send? = nil) {
        guard let u = URL(string: s.trimmingCharacters(in: .whitespaces)), u.scheme == "https", u.host != nil else { return nil }
        url = u
        self.send = send ?? { r in
            let (d, resp) = try await URLSession.shared.data(for: r)
            return (d, (resp as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    public var host: String { url.host ?? "" }

    public func join(_ email: String) async throws -> WaitlistResult {
        var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        r.httpMethod = "POST"
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = try JSONSerialization.data(withJSONObject: ["email": email.trimmingCharacters(in: .whitespaces).lowercased()])
        let (d, code): (Data, Int)
        do { (d, code) = try await send(r) } catch { throw InviteError.offline }
        if code == 429 { return .limited }
        struct S: Decodable { let status: String }
        guard let s = try? JSONDecoder().decode(S.self, from: d), let out = WaitlistResult(rawValue: s.status) else { throw InviteError.offline }
        return out
    }
}
