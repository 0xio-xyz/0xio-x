import SwiftUI
import UserNotifications
import XKit

struct IslandAlert: Equatable, Identifiable {
    let id = UUID()
    let event: AlertEvent
}

@MainActor @Observable
final class AlertCenter: NSObject, UNUserNotificationCenterDelegate {
    var settings = AlertSettings()
    var island: IslandAlert?
    var permission: UNAuthorizationStatus = .notDetermined
    private(set) var scope: Scope?
    private var closeTask: Task<Void, Never>?
    private var riskUnread = 0
    private var armed: [String: Bool] = [:]

    override init() {
        super.init()
        UNUserNotificationCenter.current().delegate = self
    }

    func load(_ s: Scope?) {
        scope = s
        armed = [:]
        island = nil
        guard let s, let d = UserDefaults.standard.data(forKey: s.key("alerts")), let v = try? JSONDecoder().decode(AlertSettings.self, from: d) else {
            settings = AlertSettings()
            return
        }
        settings = v
    }

    func update(_ change: (inout AlertSettings) -> Void) {
        change(&settings)
        guard let s = scope, let d = try? JSONEncoder().encode(settings) else { return }
        UserDefaults.standard.set(d, forKey: s.key("alerts"))
    }

    func refreshPermission() async {
        permission = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
    }

    var shouldAsk: Bool { scope != nil && !settings.asked && permission == .notDetermined }

    func answerAsk(allow: Bool) async {
        update { $0.asked = true }
        guard allow else { return }
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .badge, .sound])
        await refreshPermission()
    }

    func post(_ e: AlertEvent, bound: Scope?, active: Bool) {
        guard let s = scope, bound == s else { return }
        let t = Calendar.current.dateComponents([.hour, .minute], from: Date())
        let d = AlertEvent.delivery(e, settings: settings, minute: (t.hour ?? 0) * 60 + (t.minute ?? 0))
        guard d != .none else { return }
        if active {
            show(e)
            return
        }
        guard permission == .authorized || permission == .provisional else { return }
        let c = UNMutableNotificationContent()
        c.title = e.title
        c.body = e.body(amounts: settings.showAmounts)
        c.threadIdentifier = e.category.rawValue
        c.userInfo = ["scope": s.key, "key": e.key]
        c.interruptionLevel = d == .quiet ? .passive : .active
        if d == .now { c.sound = .default }
        if e.category == .risk {
            riskUnread += 1
            c.badge = NSNumber(value: riskUnread)
        }
        let r = UNNotificationRequest(identifier: s.key + ":" + e.key, content: c, trigger: nil)
        UNUserNotificationCenter.current().add(r)
    }

    func show(_ e: AlertEvent) {
        withAnimation(X.island) { island = IslandAlert(event: e) }
        closeTask?.cancel()
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-XIslandHold") { return }
        #endif
        closeTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(2600))
            guard !Task.isCancelled else { return }
            withAnimation(X.island) { self?.island = nil }
        }
    }

    func dismissIsland() {
        closeTask?.cancel()
        withAnimation(X.island) { island = nil }
    }

    func becameActive() {
        riskUnread = 0
        UNUserNotificationCenter.current().setBadgeCount(0)
        Task { await refreshPermission() }
    }

    func clear() {
        load(nil)
        riskUnread = 0
        UNUserNotificationCenter.current().removeAllPendingNotificationRequests()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
        UNUserNotificationCenter.current().setBadgeCount(0)
    }

    func watch(_ e: AlertEvent, near: Bool, clear: Bool) -> Bool {
        let k = e.key
        if near && armed[k] != false { armed[k] = false; return true }
        if clear { armed[k] = true }
        return false
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [] }
}

extension X {
    static let island = Animation.timingCurve(0.22, 1, 0.36, 1, duration: 0.42)
}
