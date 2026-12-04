import Foundation

struct UnavailableAuthService: AuthService {
    var isMock: Bool { false }
    func restore() async -> AuthUser? { nil }
    func sendCode(to email: String) async throws { throw AuthError.notSetUp }
    func verify(code: String, email: String) async throws -> AuthSession { throw AuthError.notSetUp }
    func oauth(_ method: LoginMethod) async throws -> AuthSession { throw AuthError.notSetUp }
    func passkeyLogin() async throws -> AuthSession { throw AuthError.notSetUp }
    func passkeySignup() async throws -> AuthSession { throw AuthError.notSetUp }
    func linkPasskey(displayName: String) async throws { throw AuthError.notSetUp }
    func hasPasskey() async -> Bool { false }
    func passkeyCount() async -> Int? { nil }
    func prepareWallet(_ session: AuthSession) async throws -> AuthUser { throw AuthError.notSetUp }
    func accessToken() async throws -> String { throw AuthError.notSetUp }
    func signSolana(_ tx: [UInt8], address: String) async throws -> [UInt8] { throw AuthError.notSetUp }
    func logout() async {}
}
