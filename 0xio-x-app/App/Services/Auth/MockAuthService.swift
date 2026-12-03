import Foundation
import XKit

struct MockAuthService: AuthService {
    static let code = "482913"
    static let email = "nara@0xio.xyz"
    var newUser = false
    var isMock: Bool { true }

    func restore() async -> AuthUser? { nil }

    func sendCode(to email: String) async throws {
        try await Task.sleep(for: .milliseconds(400))
    }

    func verify(code: String, email: String) async throws -> AuthSession {
        try await Task.sleep(for: .milliseconds(520))
        guard code == Self.code else { throw AuthError.wrongCode }
        return AuthSession(userID: "mock-user", method: .email, email: email, displayName: "Nara", existingAddress: newUser ? nil : MockMarketProvider.address)
    }

    func oauth(_ method: LoginMethod) async throws -> AuthSession {
        try await Task.sleep(for: .milliseconds(600))
        return AuthSession(userID: "mock-user", method: method, email: Self.email, displayName: "Nara", existingAddress: newUser ? nil : MockMarketProvider.address)
    }

    func passkeyLogin() async throws -> AuthSession {
        try await Task.sleep(for: .milliseconds(600))
        return AuthSession(userID: "mock-user", method: .passkey, email: Self.email, displayName: "Nara", existingAddress: MockMarketProvider.address)
    }

    func passkeySignup() async throws -> AuthSession {
        try await Task.sleep(for: .milliseconds(600))
        return AuthSession(userID: "mock-user", method: .passkey, email: "", displayName: "You", existingAddress: nil)
    }

    func linkPasskey(displayName: String) async throws { try await Task.sleep(for: .milliseconds(500)) }

    func hasPasskey() async -> Bool { !newUser }

    func prepareWallet(_ session: AuthSession) async throws -> AuthUser {
        try await Task.sleep(for: .milliseconds(session.existingAddress == nil ? 1000 : 700))
        return AuthUser(id: session.userID, method: session.method, email: session.email, displayName: session.displayName, address: session.existingAddress ?? MockMarketProvider.address, created: session.existingAddress == nil)
    }

    func accessToken() async throws -> String { "mock" }

    func signSolana(_ tx: [UInt8], address: String) async throws -> [UInt8] {
        #if DEBUG
        return tx
        #else
        throw AuthError.notSetUp
        #endif
    }

    func logout() async {}
}
