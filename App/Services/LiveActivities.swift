import ActivityKit
import Foundation
import XKit

protocol PushTokenSink: Sendable {
    func register(activityToken: Data, scope: Scope, position: String) async
}

struct NoPushServer: PushTokenSink {
    func register(activityToken: Data, scope: Scope, position: String) async {}
}

@MainActor
final class LiveActivities {
    private var current: Activity<PositionActivity>?
    private var last: LiveRisk?
    private var lastSent = Date.distantPast
    private var closed: String?
    private var tokenTask: Task<Void, Never>?
    let sink: any PushTokenSink

    init(sink: any PushTokenSink = NoPushServer()) {
        self.sink = sink
    }

    func sync(scope: Scope?, position: Position?, risk: LiveRisk?, enabled: Bool) {
        guard enabled, let scope, let position, let risk else {
            closed = nil
            endAll()
            return
        }
        if let a = current, a.attributes.scope == scope.key, a.attributes.position == position.id, a.activityState == .active {
            guard last.map(risk.changed(from:)) ?? true, Date().timeIntervalSince(lastSent) >= 1 else { return }
            last = risk
            lastSent = Date()
            let id = a.id
            Task {
                for x in Activity<PositionActivity>.activities where x.id == id {
                    await x.update(ActivityContent(state: risk, staleDate: Date().addingTimeInterval(120)))
                }
            }
            return
        }
        let key = scope.key + ":" + position.id
        if let a = current, a.attributes.scope == scope.key, a.attributes.position == position.id { closed = key }
        guard closed != key else { return }
        endAll()
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let attrs = PositionActivity(scope: scope.key, position: position.id, symbol: position.symbol)
        let content = ActivityContent(state: risk, staleDate: Date().addingTimeInterval(120))
        let a = (try? Activity.request(attributes: attrs, content: content, pushType: .token)) ?? (try? Activity.request(attributes: attrs, content: content, pushType: nil))
        guard let a else { return }
        current = a
        last = risk
        lastSent = Date()
        tokenTask = Task { [sink] in
            for await t in a.pushTokenUpdates { await sink.register(activityToken: t, scope: scope, position: position.id) }
        }
    }

    func endAll() {
        tokenTask?.cancel()
        tokenTask = nil
        current = nil
        last = nil
        let ids = Set(Activity<PositionActivity>.activities.map(\.id))
        guard !ids.isEmpty else { return }
        Task {
            for a in Activity<PositionActivity>.activities where ids.contains(a.id) { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }
}
