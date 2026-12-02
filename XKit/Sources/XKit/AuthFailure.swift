import Foundation

public enum AuthFailure: Equatable, Sendable {
    case wrongCode, codeExpired, offline, cancelled, noPasskey, notSetUp, unreachable, tryAgain

    public var message: String {
        switch self {
        case .wrongCode: "Wrong code"
        case .codeExpired: "Code expired"
        case .offline: "Offline"
        case .cancelled: ""
        case .noPasskey: "No passkey yet"
        case .notSetUp: "Sign in not set up"
        case .unreachable: "Couldn't reach sign in"
        case .tryAgain: "Try again"
        }
    }

    public static let setupCodes: Set<String> = [
        "invalid_native_app_id", "missing_or_invalid_privy_client_id", "invalid_app_id", "invalid_origin",
        "login_method_not_allowed", "oauth_provider_not_enabled", "invalid_oauth_client", "invalid_client_id",
    ]

    public static func classify(httpCode: Int?, errorCode: String?, offline: Bool = false) -> AuthFailure {
        if offline { return .offline }
        if let e = errorCode?.lowercased(), setupCodes.contains(e) || e.contains("not_enabled") || e.contains("not_allowed") || e.contains("client_id") { return .notSetUp }
        guard let c = httpCode else { return .tryAgain }
        switch c {
        case 0, 408, 500...599: return .unreachable
        case 401, 403, 404: return .notSetUp
        default: return .tryAgain
        }
    }

    public static func redact(_ s: String) -> String {
        s.replacingOccurrences(of: #"[A-Za-z0-9_\-\.]{20,}"#, with: "<redacted>", options: .regularExpression)
    }
}
