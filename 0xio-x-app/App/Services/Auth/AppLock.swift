import Foundation
import LocalAuthentication

@MainActor @Observable
final class AppLock {
    static let key = "x.applock"
    static let grace: TimeInterval = 30

    private(set) var on: Bool
    private(set) var locked = false
    private var leftAt: Date?
    private var asking = false

    init() {
        on = UserDefaults.standard.object(forKey: Self.key) as? Bool ?? Biometrics.available
    }

    var possible: Bool { Biometrics.available }

    var label: String {
        let c = LAContext()
        _ = c.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return switch c.biometryType {
        case .touchID: "Touch ID"
        case .opticID: "Optic ID"
        case .faceID: "Face ID"
        default: "Passcode"
        }
    }

    func set(_ v: Bool) async {
        guard v != on, await Biometrics.confirm(v ? "Turn on app lock" : "Turn off app lock") else { return }
        on = v
        UserDefaults.standard.set(v, forKey: Self.key)
    }

    func launched() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-XScene"), !ProcessInfo.processInfo.arguments.contains("-XLock") { return }
        #endif
        lock()
    }

    func background() { leftAt = Date() }

    func active() {
        guard let t = leftAt else { return }
        leftAt = nil
        if Date().timeIntervalSince(t) >= Self.grace { lock() }
    }

    func lock() {
        guard on, possible else { locked = false; return }
        locked = true
    }

    func signedOut() { locked = false; leftAt = nil }

    func unlock() async {
        guard locked, !asking else { return }
        guard possible else { locked = false; return }
        asking = true
        defer { asking = false }
        if await Biometrics.confirm("Unlock 0xio X") { locked = false }
    }
}
