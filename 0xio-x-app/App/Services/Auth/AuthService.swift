import Foundation
import XKit

enum LoginMethod: String, Sendable, Equatable {
    case email, google, apple, passkey
    var label: String { switch self { case .email: "Email"; case .google: "Google"; case .apple: "Apple"; case .passkey: "Passkey" } }
}

struct AuthSession: Sendable, Equatable {
    let userID: String
    let method: LoginMethod
    let email: String
    let displayName: String
    let existingAddress: String?
}

struct AuthUser: Sendable, Equatable {
    let id: String
    let method: LoginMethod
    let email: String
    let displayName: String
    let address: String
    let created: Bool
}

typealias AuthError = AuthFailure

extension AuthFailure: Error {}

protocol AuthService: Sendable {
    var isMock: Bool { get }
    func restore() async -> AuthUser?
    func sendCode(to email: String) async throws
    func verify(code: String, email: String) async throws -> AuthSession
    func oauth(_ method: LoginMethod) async throws -> AuthSession
    func passkeyLogin() async throws -> AuthSession
    func passkeySignup() async throws -> AuthSession
    func linkPasskey(displayName: String) async throws
    func hasPasskey() async -> Bool
    func passkeyCount() async -> Int?
    func prepareWallet(_ session: AuthSession) async throws -> AuthUser
    func accessToken() async throws -> String
    func signSolana(_ tx: [UInt8], address: String) async throws -> [UInt8]
    func logout() async
}

enum DisplayName {
    static func from(_ email: String) -> String {
        let local = email.split(separator: "@").first.map(String.init) ?? email
        let word = local.split(whereSeparator: { !$0.isLetter }).first.map(String.init) ?? local
        return word.isEmpty ? "You" : word.prefix(1).uppercased() + word.dropFirst().lowercased()
    }
}
