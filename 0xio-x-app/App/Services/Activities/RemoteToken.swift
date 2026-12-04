import UIKit

enum RemoteToken {
    @MainActor static var value: Data?
    @MainActor static var onChange: ((Data) -> Void)?
}

final class XAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            guard RemoteToken.value != deviceToken else { return }
            RemoteToken.value = deviceToken
            RemoteToken.onChange?(deviceToken)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {}
}
