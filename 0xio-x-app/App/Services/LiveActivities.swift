import ActivityKit
import Foundation
import XKit

@MainActor
final class LiveActivities {
    private var current: Activity<PositionActivity>?
    private var last: LiveRisk?
    private var lastSent = Date.distantPast
    private var closed: String?
    private var tokenTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var updatesTask: Task<Void, Never>?
    private var reg: PositionRegistration?
    private var token: Data?
    private var startToken: Data?
    let sink: any PushTokenSink

    init(sink: any PushTokenSink = NoPushServer()) {
        self.sink = sink
    }

    var running: Bool { current?.activityState == .active }

    func sync(scope: Scope?, position: Position?, risk: LiveRisk?, registration: PositionRegistration?, enabled: Bool) {
        observeStarts()
        guard enabled, let scope, let position, let risk else {
            closed = nil
            endAll()
            return
        }
        if let a = current, a.attributes.scope == scope.key, a.attributes.position == position.id, a.activityState == .active {
            if let r = registration, reg.map(r.changed(from:)) ?? true { send(r) }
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
        let a = (sink.live ? try? Activity.request(attributes: attrs, content: content, pushType: .token) : nil) ?? (try? Activity.request(attributes: attrs, content: content, pushType: nil))
        guard let a else { return }
        current = a
        last = risk
        lastSent = Date()
        reg = registration
        watchTokens(a)
    }

    private func watchTokens(_ a: Activity<PositionActivity>) {
        guard sink.live else { return }
        tokenTask?.cancel()
        tokenTask = Task { [weak self] in
            for await t in a.pushTokenUpdates {
                guard let self else { return }
                self.token = t
                if let r = self.reg { self.send(r) }
            }
        }
    }

    private func send(_ r: PositionRegistration) {
        var x = r
        x.activityToken = token
        x.startToken = startToken
        reg = r
        guard sink.live, x.activityToken != nil || x.startToken != nil else { return }
        Task { [sink] in await sink.register(x) }
    }

    private func observeStarts() {
        guard sink.live, startTask == nil else { return }
        if #available(iOS 17.2, *) {
            startTask = Task { [weak self] in
                for await t in Activity<PositionActivity>.pushToStartTokenUpdates {
                    guard let self else { return }
                    self.startToken = t
                    if let r = self.reg { self.send(r) }
                }
            }
        }
        updatesTask = Task { [weak self] in
            for await a in Activity<PositionActivity>.activityUpdates {
                guard let self, a.id != self.current?.id, a.activityState == .active else { continue }
                self.current = a
                self.watchTokens(a)
            }
        }
    }

    func endAll() {
        tokenTask?.cancel()
        tokenTask = nil
        if let r = reg, sink.live { Task { [sink] in await sink.unregister(scope: r.scope, position: r.position) } }
        reg = nil
        token = nil
        current = nil
        last = nil
        let ids = Set(Activity<PositionActivity>.activities.map(\.id))
        guard !ids.isEmpty else { return }
        Task {
            for a in Activity<PositionActivity>.activities where ids.contains(a.id) { await a.end(nil, dismissalPolicy: .immediate) }
        }
    }

    func signOut() {
        endAll()
        startTask?.cancel(); startTask = nil
        updatesTask?.cancel(); updatesTask = nil
        startToken = nil
        if sink.live { Task { [sink] in await sink.unregisterAll() } }
    }
}
