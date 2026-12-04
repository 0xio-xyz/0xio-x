import Foundation
import XKit

enum AppConfig {
    static let privacyEnabled = false

    static func value(_ key: String) -> String {
        let v = (Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "").trimmingCharacters(in: .whitespaces)
        return v.hasPrefix("$(") ? "" : v
    }

    static var privyAppID: String { value("PrivyAppID") }
    static var privyClientID: String { value("PrivyAppClientID") }
    static var urlScheme: String { value("XURLScheme") }
    static var passkeyDomain: String { value("XPasskeyDomain") }
    static let networks = ["devnet", "mainnet"]
    static let networkKey = "x.debug.network"

    static var solanaNetwork: String {
        #if DEBUG
        if let n = DebugScene.arg("-XNetwork"), networks.contains(n) { return n }
        if let n = UserDefaults.standard.string(forKey: networkKey), networks.contains(n) { return n }
        #endif
        return value("XSolanaNetwork")
    }

    static var solanaRPC: SolanaRPC? {
        #if DEBUG
        if solanaNetwork == "mainnet" { return mainnetRPC }
        #endif
        return SolanaRPC(value("XSolanaRPC"), network: value("XSolanaNetwork"))
    }

    static var mainnetRPC: SolanaRPC? { SolanaRPC(value("XSolanaRPCMainnet"), network: "mainnet") }
    static var mainnetBetaRPC: SolanaRPC? { SolanaRPC(value("XSolanaRPCMainnetBeta"), network: "mainnet") }

    static var mainnetWSS: URL? {
        guard let u = URL(string: value("XSolanaWSSMainnet")), u.scheme?.lowercased() == "wss", u.host != nil else { return nil }
        return u
    }

    static var network: Network? {
        let n = solanaNetwork
        return networks.contains(n) ? Network(id: "solana-" + n, name: PredictNetwork.label(n)) : nil
    }

    static var liveCatalog: LiveCatalog? { network.map { LiveCatalog(network: $0) } }

    static func scopeNetwork(_ c: Catalog) -> String {
        #if DEBUG
        let n = solanaNetwork
        return n.isEmpty ? c.network.id : "solana-" + n
        #else
        c.network.id
        #endif
    }

    static var predict: PredictEndpoint? {
        #if DEBUG && targetEnvironment(simulator)
        if let local = UserDefaults.standard.string(forKey: "XLocalRpc"), let e = PredictEndpoint(local, allowLocal: true) { return e }
        #endif
        return PredictEndpoint(value("XRpcURL"))
    }
    static var swap: SwapEndpoint? { SwapEndpoint(value("XSwapURL")) }

    static func predictSource() -> (any PredictChainSource)? {
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-XPredictMock") { return MockPredictChain() }
        #endif
        return predict.map { PredictLiveSource(endpoint: $0, store: PredictConfigStore(suite: "")) }
    }

    static func lendSource() -> (any KaminoChainSource)? {
        predict.map { KaminoLiveSource(endpoint: $0, store: KaminoConfigStore(suite: "")) }
    }

    static var prices: PricesClient? { PricesClient(value("XPricesURL")) }

    static var signals: any SignalsSource {
        let live = prices.map(SignalsClient.init)
        #if DEBUG
        if mockData { return FallbackSignals(primary: live, fallback: SignalSamples.source) }
        return FallbackSignals(primary: nil, fallback: live ?? UnavailableSignals())
        #else
        return FallbackSignals(primary: nil, fallback: live ?? UnavailableSignals())
        #endif
    }

    static func push(auth: any AuthService) -> any PushTokenSink { PushServer(value("XPushURL"), auth: auth) ?? NoPushServer() }

    static let googleSignIn = false

    static var onRampLive: Bool {
        #if DEBUG
        mockData && !ProcessInfo.processInfo.arguments.contains("-XCashSoon")
        #else
        false
        #endif
    }

    static var invitesRequired: Bool {
        #if DEBUG
        !ProcessInfo.processInfo.arguments.contains("-XNoInvite")
        #else
        true
        #endif
    }

    static var waitlist: WaitlistClient? { WaitlistClient(value("XWaitlistURL")) }

    static func makeInvites(mock: Bool) -> (any InviteService)? {
        #if DEBUG && targetEnvironment(simulator)
        if mock { return MockInvites(joined: ProcessInfo.processInfo.arguments.contains("-XInvited")) }
        #endif
        return InvitesClient(value("XInvitesURL"))
    }

    static var mockData: Bool {
        #if DEBUG && targetEnvironment(simulator)
        ProcessInfo.processInfo.arguments.contains("-XMockData")
        #else
        false
        #endif
    }

    static func makeAuth() -> any AuthService {
        let id = privyAppID, client = privyClientID
        #if DEBUG && targetEnvironment(simulator)
        if ProcessInfo.processInfo.arguments.contains("-XMockAuth") {
            print("0xio X: mock sign in (forced)")
            return MockAuthService(newUser: ProcessInfo.processInfo.arguments.contains("-XNewUser"))
        }
        #endif
        guard !id.isEmpty, !client.isEmpty else {
            #if DEBUG && targetEnvironment(simulator)
            print("0xio X: Privy app id or app client id missing, using mock sign in")
            return MockAuthService(newUser: ProcessInfo.processInfo.arguments.contains("-XNewUser"))
            #else
            return UnavailableAuthService()
            #endif
        }
        return PrivyAuthService(appID: id, clientID: client, urlScheme: urlScheme, relyingParty: passkeyDomain)
    }
}
