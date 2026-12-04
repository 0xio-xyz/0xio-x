import Foundation
import PrivySDK
import XKit

final class PrivyAuthService: AuthService {
    let privy: any Privy
    let urlScheme: String
    let relyingParty: String
    var isMock: Bool { false }

    init(appID: String, clientID: String, urlScheme: String, relyingParty: String) {
        privy = PrivySdk.initialize(config: PrivyConfig(appId: appID, appClientId: clientID))
        self.urlScheme = urlScheme
        self.relyingParty = relyingParty
    }

    func restore() async -> AuthUser? {
        guard case .authenticated(let user) = await privy.getAuthState(), let w = user.embeddedSolanaWallets.first else { return nil }
        let (method, email) = Self.identity(user)
        return AuthUser(id: user.id, method: method, email: email, displayName: DisplayName.from(email), address: w.address, created: false)
    }

    func sendCode(to email: String) async throws {
        do { try await privy.email.sendCode(to: email) } catch { throw Self.map(error) }
    }

    func verify(code: String, email: String) async throws -> AuthSession {
        do {
            let user = try await privy.email.loginWithCode(code, sentTo: email)
            return AuthSession(userID: user.id, method: .email, email: email, displayName: DisplayName.from(email), existingAddress: user.embeddedSolanaWallets.first?.address)
        } catch { throw Self.map(error) }
    }

    func oauth(_ method: LoginMethod) async throws -> AuthSession {
        do {
            let user = try await privy.oAuth.login(with: method == .apple ? .apple : .google, appUrlScheme: urlScheme)
            let (_, email) = Self.identity(user)
            return AuthSession(userID: user.id, method: method, email: email, displayName: DisplayName.from(email), existingAddress: user.embeddedSolanaWallets.first?.address)
        } catch { throw Self.map(error) }
    }

    func passkeyLogin() async throws -> AuthSession {
        do {
            let user = try await privy.passkey.login(relyingParty: relyingParty)
            let (_, email) = Self.identity(user)
            return AuthSession(userID: user.id, method: .passkey, email: email, displayName: DisplayName.from(email), existingAddress: user.embeddedSolanaWallets.first?.address)
        } catch { throw Self.map(error) }
    }

    func passkeySignup() async throws -> AuthSession {
        do {
            let user = try await privy.passkey.signup(relyingParty: relyingParty, displayName: nil)
            return AuthSession(userID: user.id, method: .passkey, email: "", displayName: "You", existingAddress: user.embeddedSolanaWallets.first?.address)
        } catch { throw Self.map(error) }
    }

    func linkPasskey(displayName: String) async throws {
        do { _ = try await privy.passkey.link(relyingParty: relyingParty, displayName: displayName) } catch { throw Self.map(error) }
    }

    func passkeyCount() async -> Int? {
        guard case .authenticated(let user) = await privy.getAuthState() else { return nil }
        return user.linkedAccounts.filter { if case .passkey = $0 { true } else { false } }.count
    }

    func hasPasskey() async -> Bool {
        guard case .authenticated(let user) = await privy.getAuthState() else { return false }
        return user.linkedAccounts.contains { if case .passkey = $0 { true } else { false } }
    }

    func prepareWallet(_ s: AuthSession) async throws -> AuthUser {
        guard case .authenticated(let user) = await privy.getAuthState() else { throw AuthError.tryAgain }
        if let w = user.embeddedSolanaWallets.first {
            return AuthUser(id: user.id, method: s.method, email: s.email, displayName: s.displayName, address: w.address, created: false)
        }
        do {
            let w = try await user.createSolanaWallet()
            guard SolanaAddress.isValid(w.address) else { throw AuthError.tryAgain }
            return AuthUser(id: user.id, method: s.method, email: s.email, displayName: s.displayName, address: w.address, created: true)
        } catch let e as AuthError { throw e } catch { throw Self.map(error) }
    }

    func accessToken() async throws -> String {
        guard case .authenticated(let user) = await privy.getAuthState() else { throw AuthError.tryAgain }
        do { return try await user.getAccessToken() } catch { throw Self.map(error) }
    }

    func signSolana(_ tx: [UInt8], address: String) async throws -> [UInt8] {
        guard case .authenticated(let user) = await privy.getAuthState(), let w = user.embeddedSolanaWallets.first(where: { $0.address == address }) else { throw AuthError.tryAgain }
        let out: String
        do { out = try await w.provider.signTransaction(transaction: Data(tx)) } catch { throw Self.map(error) }
        if let d = Data(base64Encoded: out) { return Array(d) }
        if let b = Base58.decode(out) { return b }
        throw AuthError.tryAgain
    }

    func logout() async {
        if case .authenticated(let user) = await privy.getAuthState() { await user.logout() }
    }

    static func identity(_ user: any PrivyUser) -> (LoginMethod, String) {
        for a in user.linkedAccounts {
            switch a {
            case .apple(let x): return (.apple, x.email)
            case .google(let x): return (.google, x.email)
            case .email(let x): return (.email, x.email)
            default: continue
            }
        }
        return (.email, "")
    }

    static func map(_ error: Error) -> AuthError {
        let mapped = classify(error)
        #if DEBUG
        print("0xio X auth: " + AuthFailure.redact(String(reflecting: error)) + " -> \(mapped)")
        #endif
        return mapped
    }

    static func classify(_ error: Error) -> AuthError {
        if let e = error as? PrivyError {
            switch e.errorCode {
            case .authenticationFailure(reason: .incorrectCredentials(_)): return .wrongCode
            case .authenticationFailure(reason: .passkeyNoCredentials): return .noPasskey
            case .authenticationFailure(reason: .passkeyUserCancelled): return .cancelled
            case .authenticationFailure(reason: .failureDuringAuthentication(let inner)): return classify(inner)
            case .initializationFailed: return .notSetUp
            default: return .tryAgain
            }
        }
        if let a = error as? ApiError {
            switch a {
            case .apiError(let code, let name, _): return AuthFailure.classify(httpCode: code, errorCode: name)
            case .networkError(let code, _): return AuthFailure.classify(httpCode: code, errorCode: nil)
            default: return .tryAgain
            }
        }
        if let u = error as? URLError { return u.code == .notConnectedToInternet || u.code == .networkConnectionLost ? .offline : .unreachable }
        if error is CancellationError { return .cancelled }
        let ns = error as NSError
        if ns.domain == "com.apple.AuthenticationServices.AuthorizationError", ns.code == 1001 { return .cancelled }
        if ns.domain.hasPrefix("com.apple.AuthenticationServices") { return ns.code == 1 ? .cancelled : .tryAgain }
        return .tryAgain
    }
}
