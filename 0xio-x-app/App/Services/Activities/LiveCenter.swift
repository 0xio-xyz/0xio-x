import ActivityKit
import Foundation
import UIKit
import WidgetKit
import XKit

struct LiveWatchState: Codable, Equatable {
    var health = HealthWatch()
    var rate = RateWatch()
    var distance: [String: DistanceWatch] = [:]
    var resolved: [String: Bool] = [:]
    var stuck: [String: Int64] = [:]
    var tracked: [String: TrackedPosition] = [:]
    var funding: [String: Bool]?
}

struct TrackedPosition: Codable, Equatable {
    let symbol: String
    let name: String
    let side: Side
    let size: Double
    let entry: Double
    var tp: Double?
    var sl: Double?
    var mark: Double
}

@MainActor @Observable
final class LiveCenter {
    var levels = LiveLevels()
    private(set) var scope: Scope?
    @ObservationIgnored let sink: any PushTokenSink
    @ObservationIgnored private var watch = LiveWatchState()
    @ObservationIgnored private var lastSnap: LiveSnapshot?
    @ObservationIgnored private var snapAt = Date.distantPast
    @ObservationIgnored private var reloadAt = Date.distantPast
    @ObservationIgnored private var lendJob: LendJob?
    @ObservationIgnored private var keeperJob: JupiterJob?
    @ObservationIgnored private var jobEnded: [String: Date] = [:]
    @ObservationIgnored private var registered: [String: Data] = [:]
    @ObservationIgnored private var registeredAt: [String: Date] = [:]
    @ObservationIgnored private var lendToken: Data?
    @ObservationIgnored private var lendTokenTask: Task<Void, Never>?
    @ObservationIgnored private var asked = false
    @ObservationIgnored private var jobsSeen = ""
    @ObservationIgnored private var activitiesAt = Date.distantPast
    @ObservationIgnored private var predictStart: Data?
    @ObservationIgnored private var predictStartTask: Task<Void, Never>?
    @ObservationIgnored private var quiet: [String: Date] = [:]
    @ObservationIgnored private var cancelled: [UInt32: Date] = [:]
    @ObservationIgnored private var priceWatch = PriceWatch()

    static var group: String { AppConfig.value("XAppGroup") }

    static var demo: Bool {
        #if DEBUG
        ["live-lend", "live-keeper", "live-predict", "live-perp"].contains(DebugScene.arg("-XScene") ?? "")
        #else
        false
        #endif
    }
    var store: LiveLevelsStore { LiveLevelsStore(suite: Self.group) }
    var snapshots: LiveSnapshotStore { LiveSnapshotStore(suite: Self.group) }

    init(sink: any PushTokenSink) {
        self.sink = sink
        RemoteToken.onChange = { [weak self] _ in self?.registered["alerts"] = nil }
        guard sink.live else { return }
        if #available(iOS 17.2, *) {
            predictStartTask = Task { [weak self] in
                for await t in Activity<PredictActivity>.pushToStartTokenUpdates {
                    guard let self else { return }
                    self.predictStart = t
                    self.registered["predict"] = nil
                }
            }
        }
    }

    func load(_ s: Scope?) {
        scope = s
        lastSnap = nil
        lendJob = nil
        keeperJob = nil
        registered = [:]
        registeredAt = [:]
        quiet = [:]
        cancelled = [:]
        lendTokenTask?.cancel()
        lendToken = nil
        priceWatch = PriceWatch()
        guard let s else { levels = LiveLevels(); watch = LiveWatchState(); return }
        levels = store.load(s)
        watch = UserDefaults.standard.data(forKey: s.key("live-watch")).flatMap { try? JSONDecoder().decode(LiveWatchState.self, from: $0) } ?? LiveWatchState()
    }

    func update(_ change: (inout LiveLevels) -> Void) {
        var v = levels
        change(&v)
        v = v.validated()
        guard v != levels, let s = scope else { return }
        levels = v
        store.save(v, s)
        registered["alerts"] = nil
        snapAt = .distantPast
        reloadAt = .distantPast
    }

    func stop() {
        if let s = scope, sink.live { for k in ["alerts", "lend", "predict", "trigger", "velocity", "keeper"] { Task { [sink] in await sink.unregisterLive(kind: k, scope: s) } } }
        load(nil)
        Task {
            await Islands.end(LendActivity.self)
            await Islands.end(KeeperActivity.self)
            await Islands.end(PredictActivity.self)
        }
    }

    private func saveWatch() {
        guard let s = scope, let d = try? JSONEncoder().encode(watch) else { return }
        UserDefaults.standard.set(d, forKey: s.key("live-watch"))
    }

    func decorate(_ r: LiveRisk, _ p: Position, model m: AppModel) -> LiveRisk {
        var x = r
        let pnl = m.perps.quotes[p.id]?.pnl ?? PerpMath.pnl(side: p.side, size: p.size, entry: p.entry, mark: r.mark)
        x.pnl = (pnl * 100).rounded() / 100
        x.roe = p.margin > 0 ? pnl / p.margin : 0
        let t = triggers(p.id, m)
        x.tp = t.tp; x.sl = t.sl
        x.warn = levels.first
        x.amounts = true
        return x
    }

    func triggers(_ id: String, _ m: AppModel) -> (tp: Double?, sl: Double?) {
        guard let jp = m.perps.jupiter.position(id) else { return (nil, nil) }
        var tp: Double?, sl: Double?
        for (_, r) in m.perps.jupiter.triggers(jp) {
            guard let px = r.triggerPrice.map({ Double($0) / 1e6 }), let above = r.triggerAbove else { continue }
            if above == (jp.side == .long) { tp = px } else { sl = px }
        }
        return (tp, sl)
    }

    func tick(_ m: AppModel) {
        guard let s = scope, m.scope == s else { return }
        let now = Date(), t = Int(now.timeIntervalSince1970)
        var events: [AlertEvent] = []
        let lend = m.lend, p = lend.position, reserves = lend.byAddress
        switch watch.health.check(p.health, levels, now: t) {
        case .dropping(let h)?:
            let mover = lend.weakest.borrows.max { $0.value < $1.value }.flatMap { reserves[$0.reserve]?.name }
            events.append(.lendWarn(health: h, warn: levels.warn, mover: mover, move: mover.map { m.feed?.change($0) ?? 0 }))
        case .critical(let h)?:
            let l = lendLiq(m)
            events.append(.lendCritical(health: h, symbol: l?.symbol, liquidation: l?.price))
        case nil: break
        }
        let supplied = p.deposits.compactMap { d in reserves[d.reserve].map { (key: d.reserve.base58, symbol: $0.name, apy: $0.supplyAPY) } }
        if let r = watch.rate.check(supplied, levels, now: t) {
            let best = lend.reserves.filter { $0.name != r.symbol && $0.active }.max { $0.supplyAPY < $1.supplyAPY }
            events.append(.lendRate(symbol: r.symbol, apy: r.apy, was: r.was, best: best?.name, bestAPY: best?.supplyAPY))
        }
        let entries = m.perps.entries
        var seen = Set<String>()
        for (pos, q) in entries {
            guard let liq = q.liquidation else { continue }
            seen.insert(pos.id)
            let d = PerpMath.distance(side: pos.side, mark: q.mark, liquidation: liq)
            var w = watch.distance[pos.id] ?? DistanceWatch()
            if w.check(d, levels, now: t) != nil {
                events.append(.liquidationNear(symbol: pos.symbol, side: pos.side, leverage: pos.leverage, distance: d, liquidation: liq))
            }
            watch.distance[pos.id] = w
            let tr = triggers(pos.id, m)
            watch.tracked[pos.id] = TrackedPosition(symbol: pos.symbol, name: PerpRowName.of(pos), side: pos.side, size: pos.size, entry: pos.entry, tp: tr.tp, sl: tr.sl, mark: q.mark)
        }
        if m.perps.loaded || m.perps.jupiter.book != nil {
            for (id, tp) in watch.tracked where !seen.contains(id) {
                watch.tracked[id] = nil
                watch.distance[id] = nil
                if let e = Self.closed(tp) { events.append(e) }
            }
        }
        events += fundingEvents(m, entries: entries)
        for l in m.alerts.settings.prices {
            let px = m.prices[l.symbol]
            if let hit = priceWatch.check(l, price: px) { events.append(.price(symbol: l.symbol, price: px, change: m.feed?.change(l.symbol) ?? 0, threshold: hit)) }
        }
        Task { await m.moneyIn.poll(m) }
        events += keeperEvents(m)
        events += predictEvents(m, now: Int64(t))
        if !events.isEmpty || t % 60 == 0 { saveWatch() }
        for e in events where allowed(e) { m.alerts.post(e, bound: s, active: m.isActive) }
        guard !Self.demo else { return }
        let jobs = "\(String(describing: m.lend.job?.state)):\(m.lend.job?.signature ?? ""):\(String(describing: m.perps.jupiter.job?.state))"
        if jobs != jobsSeen || now.timeIntervalSince(activitiesAt) >= 5 {
            jobsSeen = jobs
            activitiesAt = now
            activities(m, now: now)
        }
        publish(m, now: now)
        register(m, now: now)
    }

    func allowed(_ e: AlertEvent) -> Bool {
        switch e {
        case .lendWarn, .lendCritical: levels.lend
        case .lendRate: levels.lend && levels.rate
        case .liquidationNear, .keeperFilled, .keeperFailed, .trigger: levels.perp
        case .predictWon, .predictLost, .predictSettled, .predictStuck: levels.predict
        default: true
        }
    }

    static func closed(_ p: TrackedPosition) -> AlertEvent? {
        let long = p.side == .long
        func hit(_ px: Double?, above: Bool) -> Double? {
            guard let px else { return nil }
            return above ? (p.mark >= px * 0.995 ? px : nil) : (p.mark <= px * 1.005 ? px : nil)
        }
        if let px = hit(p.tp, above: long) { return .trigger(symbol: p.symbol, profit: true, price: px, name: p.name, pnl: PerpMath.pnl(side: p.side, size: p.size, entry: p.entry, mark: px)) }
        if let px = hit(p.sl, above: !long) { return .trigger(symbol: p.symbol, profit: false, price: px, name: p.name, pnl: PerpMath.pnl(side: p.side, size: p.size, entry: p.entry, mark: px)) }
        return nil
    }

    func lendLiq(_ m: AppModel) -> LendLiq? {
        let p = m.lend.weakest
        guard let b = p.borrows.max(by: { $0.value < $1.value }), let r = m.lend.byAddress[b.reserve] else { return nil }
        let now = m.lend.price(r)
        guard let px = LendLive.liquidationPrice(unhealthy: p.unhealthy, debt: p.debt, borrowValue: b.value, borrowAmount: b.amount, factor: r.borrowFactor), now > 0 else { return nil }
        return LendLiq(symbol: r.name, price: px, now: now)
    }

    func fundingEvents(_ m: AppModel, entries: [(Position, PositionQuote)]) -> [AlertEvent] {
        var out: [AlertEvent] = [], next: [String: Bool] = [:]
        for (pos, q) in entries {
            guard let f = m.signals.asset(pos.symbol)?.funding8hPct, f.isFinite else { continue }
            let cost = FundingWatch.cost8h(side: pos.side, notional: pos.size * q.mark, funding8hPct: f), paying = cost > 0
            next[pos.id] = paying
            if FundingWatch.flipped(was: watch.funding?[pos.id], paying: paying) { out.append(.funding(symbol: pos.symbol, leverage: pos.leverage, amount: -cost)) }
        }
        if !entries.isEmpty || m.perps.loaded { watch.funding = next }
        return out
    }

    func keeperEvents(_ m: AppModel) -> [AlertEvent] {
        let j = m.perps.jupiter.job
        defer { keeperJob = j }
        guard let j, j != keeperJob, [.open, .decrease, .close].contains(j.review.kind) else { return [] }
        let r = j.review, name = r.market + " " + (r.leverage.map { Format.leverageShort(($0 * 10).rounded() / 10) } ?? "") + " " + (r.side?.rawValue ?? "")
        switch j.state {
        case .done:
            guard keeperJob?.state != j.state else { return [] }
            forgetKeeper(r.request)
            let close = r.kind != .open
            return [.keeperFilled(symbol: r.market, name: name, price: Double(r.estimatedPrice) / 1e6, liquidation: close ? nil : r.liquidation.map { Double($0) / 1e6 }, close: close)]
        case .notDone(let f):
            guard keeperJob?.state != j.state, f != .rejected else { return [] }
            forgetKeeper(r.request)
            let reason: KeeperFail = switch f { case .slippage: .slippage; case .margin: .margin; case .oracle: .oracle; default: .keeper }
            return [.keeperFailed(symbol: r.market, reason: reason, maxPrice: r.limitPrice.map { Double($0) / 1e6 }, back: Double(r.collateralIn) / 1e6, token: "USDC")]
        default: return []
        }
    }

    func forgetKeeper(_ request: String) {
        guard let s = scope, sink.live, registered["keeper:" + request] != nil, let d = sink.target?.device else { return }
        Task { [sink] in await sink.unregisterRaw(PushBody.unregisterKeeper(scope: s, request: request, device: d)) }
    }

    func predictEvents(_ m: AppModel, now t: Int64) -> [AlertEvent] {
        var out: [AlertEvent] = []
        for l in m.predict.list {
            guard let h = m.predict.holding(l.id), h.yes > 0 || h.no > 0 else { continue }
            let mk = l.market, yes = PredictUnits.usdc(h.yes), no = PredictUnits.usdc(h.no)
            let was = watch.resolved[l.id]
            watch.resolved[l.id] = mk.resolved
            if mk.resolved, was == false, let w = mk.winner {
                resolvedAt[l.id] = t
                if yes > 0 && no > 0 {
                    out.append(.predictSettled(market: l.id, name: mk.title, winner: w))
                } else {
                    let side: Outcome = yes > 0 ? .yes : .no, n = yes > 0 ? yes : no
                    out.append(side == w ? .predictWon(market: l.id, name: mk.title, winner: w, claim: n) : .predictLost(market: l.id, name: mk.title, winner: w, side: side, shares: n))
                }
            }
            if let d = PredictWatch.stuckDays(endTS: mk.endTS, resolved: mk.resolved, pair: min(h.yes, h.no), now: t, last: watch.stuck[l.id], levels) {
                watch.stuck[l.id] = t
                out.append(.predictStuck(market: l.id, name: mk.title, days: d, amount: PredictUnits.usdc(min(h.yes, h.no))))
            }
        }
        return out
    }

    func worldRows(_ m: AppModel, now t: Int64) -> [PredictRow] {
        let w = m.predict.world
        guard let s = scope, w.scope == s else { return [] }
        return Dictionary(grouping: w.positions, by: \.marketTicker).compactMap { ticker, ps -> PredictRow? in
            guard let mk = w.listed(ticker), let end = mk.closeTime else { return nil }
            let yes = Double(ps.filter { $0.side == .yes }.reduce(0) { $0 + $1.size }) / 1e6, no = Double(ps.filter { $0.side == .no }.reduce(0) { $0 + $1.size }) / 1e6
            guard yes > 0 || no > 0 else { return nil }
            let side: Outcome = yes >= no ? .yes : .no, c = w.yes(mk) ?? 0.5
            let value = ps.reduce(0.0) { $0 + Double($1.marketValue ?? 0) / 1e6 }
            let phase: PredictLivePhase = mk.settled ? (mk.winner == side ? .won : .lost) : end > t ? .open : .waiting
            return PredictRow(id: ticker, name: mk.label, endTS: end, chance: c, side: side, shares: side == .yes ? yes : no, value: value, phase: phase, claim: 0)
        }
    }

    func predictRows(_ m: AppModel, now t: Int64) -> [PredictRow] {
        (m.predict.list.compactMap { l -> PredictRow? in
            guard let h = m.predict.holding(l.id), h.yes > 0 || h.no > 0 else { return nil }
            let mk = l.market, yes = PredictUnits.usdc(h.yes), no = PredictUnits.usdc(h.no)
            let side: Outcome = yes >= no ? .yes : .no, shares = side == .yes ? yes : no
            let c = mk.chance(at: t), value = yes * c + no * (1 - c)
            let phase: PredictLivePhase = mk.resolved ? (mk.winner == side ? .won : .lost) : mk.endTS > t ? .open : .waiting
            let claim = mk.resolved ? (mk.winner == .yes ? yes : mk.winner == .no ? no : 0) : 0
            return PredictRow(id: l.id, name: mk.title, endTS: mk.endTS, chance: c, side: side, shares: shares, value: value, phase: phase, claim: claim)
        } + worldRows(m, now: t))
        .sorted { a, b in
            let x = Self.rank(a.phase), y = Self.rank(b.phase)
            return x != y ? x < y : a.endTS < b.endTS
        }
    }

    static func rank(_ p: PredictLivePhase) -> Int {
        switch p {
        case .won: 0
        case .open: 1
        case .waiting: 2
        case .lost: 3
        }
    }

    func lendSnap(_ m: AppModel) -> LendSnap? {
        let p = m.lend.position, r = m.lend.byAddress
        guard !p.isEmpty else { return nil }
        let rows = p.deposits.compactMap { d in r[d.reserve].map { LendRow(symbol: $0.name, borrowed: false, value: d.value, apy: $0.supplyAPY) } }
            + p.borrows.compactMap { b in r[b.reserve].map { LendRow(symbol: $0.name, borrowed: true, value: b.value, apy: $0.borrowAPY) } }
        return LendSnap(health: p.health, netAPY: p.netAPY(r), perDay: LendLive.perDay(p, r), rows: rows, liq: lendLiq(m))
    }

    func perpRows(_ m: AppModel) -> [PerpRow] {
        m.perps.entries.compactMap { pos, q in
            guard let liq = q.liquidation else { return nil }
            let t = triggers(pos.id, m)
            return PerpRow(id: pos.id, symbol: pos.symbol, side: pos.side, leverage: pos.leverage, pnl: q.pnl, roe: pos.margin > 0 ? q.pnl / pos.margin : 0, mark: q.mark,
                           entry: pos.entry, liq: liq, distance: PerpMath.distance(side: pos.side, mark: q.mark, liquidation: liq), tp: t.tp, sl: t.sl)
        }
    }

    func publish(_ m: AppModel, now: Date) {
        guard let s = scope, now.timeIntervalSince(snapAt) >= 10 else { return }
        snapAt = now
        let t = Int64(now.timeIntervalSince1970)
        let snap = LiveSnapshot(scope: s.key, asOf: Int(t), amounts: true, levels: levels, lend: lendSnap(m), perps: perpRows(m), predict: predictRows(m, now: t))
        saveLogos(m, snap)
        let changed = lastSnap.map { o in o.lend != snap.lend || o.perps.map(\.id) != snap.perps.map(\.id) || o.predict != snap.predict || o.levels != snap.levels || o.amounts != snap.amounts
            || zip(o.perps, snap.perps).contains { abs($0.pnl - $1.pnl) >= 0.5 || abs($0.distance - $1.distance) >= 0.002 } } ?? true
        guard changed else { return }
        snapshots.save(snap, s)
        lastSnap = snap
        guard now.timeIntervalSince(reloadAt) >= 60 else { return }
        reloadAt = now
        for k in ["x.lend", "x.perps", "x.predict"] { WidgetCenter.shared.reloadTimelines(ofKind: k) }
    }

    func saveLogos(_ m: AppModel, _ snap: LiveSnapshot) {
        let g = Self.group
        guard !g.isEmpty else { return }
        let symbols = Set((snap.lend?.rows.map(\.symbol) ?? []) + snap.perps.map(\.symbol) + [lendJob?.symbol].compactMap { $0 })
        for k in symbols where !SignalLogos.has(g, k) { if let i = m.logos.image(k) { SignalLogos.save(g, k, i) } }
    }

    func activities(_ m: AppModel, now: Date) {
        guard let s = scope else { return }
        let key = s.key, t = Int(now.timeIntervalSince1970), amounts = true
        let p = m.lend.position, r = m.lend.byAddress
        if let j = m.lend.job, levels.lend {
            let step: TxStep = switch j.state {
            case .pending: j.signature == nil ? .signed : .confirming
            case .confirmed: .confirmed
            case .failed: .failed
            case .notConfirmed: .confirming
            }
            let res = m.lend.reserve(j.reserve), borrowing = j.side == .borrow || j.side == .repay
            let mp = res.map(m.lend.position) ?? p
            let after = res.map { mp.after(j.side, $0, amount: j.amount, price: m.lend.price($0)).health } ?? nil
            let st = LendLiveState(job: true, verb: j.side.rawValue.capitalized, amount: j.amount, symbol: j.symbol, step: step, rateLabel: borrowing ? "Borrow APY" : "Earn APY",
                                   rate: (borrowing ? res?.borrowAPY : res?.supplyAPY) ?? 0, healthAfter: step == .confirmed ? mp.health : after, health: mp.health,
                                   netAPY: p.netAPY(r), liq: lendLiq(m), low: levels.healthLow, amounts: amounts, asOf: t)
            let id = "lend:" + (j.signature ?? j.reserve + ":" + j.side.rawValue)
            let done = step == .confirmed || step == .failed || j.state == .notConfirmed
            if done, jobEnded[id] == nil { jobEnded[id] = now }
            if let e = jobEnded[id], now.timeIntervalSince(e) >= 4 {
                Task { await Islands.end(LendActivity.self, where: { $0.scope == key && $0.kind == "job" }) }
            } else if lendJob != j || done {
                Task {
                    if await Islands.update(LendActivity.self, where: { $0.scope == key && $0.kind == "job" }, st) { return }
                    if !done { _ = Islands.request(LendActivity(scope: key, kind: "job"), st, channel: nil) }
                }
            }
            lendJob = j
        }
        let running = !Islands.active(LendActivity.self).filter { $0.scope == key && $0.kind == "health" }.isEmpty
        if levels.lend, m.lend.job == nil || lendJob.map({ jobEnded["lend:" + ($0.signature ?? $0.reserve + ":" + $0.side.rawValue)] != nil }) == true,
           HealthWatch.low(p.health, levels, running: running) {
            let st = LendLiveState(job: false, symbol: lendLiq(m)?.symbol ?? "", health: p.health, netAPY: p.netAPY(r), liq: lendLiq(m), low: levels.healthLow, amounts: amounts, asOf: t)
            Task { [weak self] in
                if await Islands.update(LendActivity.self, where: { $0.scope == key && $0.kind == "health" }, st) { return }
                self?.startHealth(LendActivity(scope: key, kind: "health"), st)
            }
        } else if running {
            Task { await Islands.end(LendActivity.self, where: { $0.scope == key && $0.kind == "health" }) }
        }
        if let j = m.perps.jupiter.job, levels.perp {
            let r = j.review, name = r.market + " " + (r.leverage.map { Format.leverageShort(($0 * 10).rounded() / 10) } ?? "") + " " + (r.side?.rawValue ?? "")
            let step: KeeperStep = switch j.state {
            case .sending: .requested
            case .keeper, .notConfirmed: .keeper
            case .done: .filled
            case .notDone: .rejected
            }
            let st = KeeperLiveState(title: (r.kind == .open ? "Open " : "Close ") + name, symbol: r.market, step: step, size: Double(r.sizeUsdDelta) / 1e6,
                                     collateral: Double(r.collateralUsdDelta) / 1e6, maxPrice: r.limitPrice.map { Double($0) / 1e6 }, amounts: amounts, asOf: t)
            let id = "keeper:" + r.request, done = step == .filled || step == .rejected || j.state == .notConfirmed, req = r.request
            if done, jobEnded[id] == nil { jobEnded[id] = now }
            if let e = jobEnded[id], now.timeIntervalSince(e) >= 4 {
                Task { await Islands.end(KeeperActivity.self, where: { $0.request == req }) }
            } else {
                Task {
                    if await Islands.update(KeeperActivity.self, where: { $0.request == req }, st) { return }
                    if !done { _ = Islands.request(KeeperActivity(scope: key, request: req), st, channel: nil) }
                }
            }
        }
        predictActivity(m, now: now)
    }

    private func startHealth(_ a: LendActivity, _ st: LendLiveState) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let content = Islands.content(st)
        let act = (sink.live ? try? Activity.request(attributes: a, content: content, pushType: .token) : nil) ?? (try? Activity.request(attributes: a, content: content, pushType: nil))
        guard let act, sink.live else { return }
        lendTokenTask?.cancel()
        lendTokenTask = Task { [weak self] in
            for await tok in act.pushTokenUpdates {
                self?.lendToken = tok
                self?.registered["lend"] = nil
            }
        }
    }

    func predictActivity(_ m: AppModel, now: Date) {
        guard let s = scope else { return }
        let key = s.key, t = Int64(now.timeIntervalSince1970), amounts = true
        let rows = predictRows(m, now: t)
        let pick = levels.predict ? rows.filter { r in
            switch r.phase {
            case .open: PredictWatch.countdown(endTS: r.endTS, now: t, levels)
            case .waiting: true
            case .won, .lost: resolvedRecently(r.id, now: t)
            }
        }.min { $0.endTS < $1.endTS } : nil
        let active = Islands.active(PredictActivity.self).filter { $0.scope == key }
        for a in active where a.market != pick?.id {
            let mk = a.market
            Task { await Islands.end(PredictActivity.self, where: { $0.market == mk }) }
        }
        guard let r = pick else { return }
        let w = m.predict.listed(r.id)?.market.winner ?? m.predict.world.listed(r.id)?.winner
        let st = PredictLiveState(name: r.name, chance: r.chance, side: r.side, shares: r.shares, value: r.value, endTS: r.endTS, phase: r.phase, winner: w, claim: r.claim, amounts: amounts, asOf: Int(t))
        let id = r.id
        Task {
            if await Islands.update(PredictActivity.self, where: { $0.market == id }, st) { return }
            _ = Islands.request(PredictActivity(scope: key, market: id), st, channel: nil)
        }
    }

    @ObservationIgnored private var resolvedAt: [String: Int64] = [:]
    func resolvedRecently(_ id: String, now: Int64) -> Bool { resolvedAt[id].map { now - $0 < 3600 } ?? false }

    func register(_ m: AppModel, now: Date) {
        guard let s = scope, sink.live, let target = sink.target else { return }
        if !asked, m.alerts.permission == .authorized || m.alerts.permission == .provisional {
            asked = true
            UIApplication.shared.registerForRemoteNotifications()
        }
        func send(_ kind: String, _ body: Data?) {
            guard let body, registered[kind] != body || now.timeIntervalSince(registeredAt[kind] ?? .distantPast) > 3600 else { return }
            registered[kind] = body
            registeredAt[kind] = now
            Task { [sink] in await sink.registerLive(body) }
        }
        let a = m.alerts.settings
        if let tok = RemoteToken.value {
            send("alerts", PushBody.alerts(scope: s, alertToken: tok, levels: levels, amounts: true, quiet: a.quietOn ? [a.quietFrom, a.quietTo] : nil, tz: TimeZone.current.secondsFromGMT() / 60, target))
        }
        let c = m.catalog
        let holdings = LendHolding.of(m.lend.position, m.lend.byAddress) { c?.isStable($0) ?? false }
        let lendBody = holdings.isEmpty ? nil : PushBody.lend(scope: s, holdings: holdings, netAPY: m.lend.position.netAPY(m.lend.byAddress), activityToken: lendToken, target)
        send("lend", lendBody)
        let t = Int64(now.timeIntervalSince1970)
        let world = Dictionary(grouping: m.predict.world.positions, by: \.marketTicker)
        let held = predictRows(m, now: t).filter { $0.phase == .open || $0.phase == .waiting }.compactMap { r -> PredictHeld? in
            if let h = m.predict.holding(r.id) { return PredictHeld(market: r.id, name: r.name, endTS: r.endTS, yes: PredictUnits.usdc(h.yes), no: PredictUnits.usdc(h.no), chance: r.chance) }
            guard s.network == "solana-mainnet", let ps = world[r.id] else { return nil }
            let units = { (o: Outcome) in Double(ps.filter { $0.side == o }.reduce(0) { $0 + $1.size }) / 1e6 }
            return PredictHeld(market: r.id, name: r.name, endTS: r.endTS, yes: units(.yes), no: units(.no), world: true, chance: r.chance)
        }
        let running = Islands.active(PredictActivity.self).filter { $0.scope == s.key }.map(\.market)
        send("predict", held.isEmpty && predictStart == nil ? nil : PushBody.predict(scope: s, held: held, startToken: predictStart, running: running, target))
        quiet = quiet.filter { now.timeIntervalSince($0.value) < 120 }
        cancelled = cancelled.filter { now.timeIntervalSince($0.value) < 600 }
        for w in triggerWatches(m) where quiet[w.request] == nil { send("trigger:" + w.request, PushBody.trigger(scope: s, watch: w, target)) }
        if let body = velocityBody(m, s, target) { send("velocity", body) }
        if let j = m.perps.jupiter.job, j.state == .keeper, let r = Optional(j.review), [.open, .decrease, .close].contains(r.kind) {
            let jp = m.perps.jupiter.account?.positions.first { $0.address.base58 == r.position }
            let w = KeeperWatch(request: r.request, position: r.position, sizeBefore: jp.map { Double($0.sizeUsd) / 1e6 } ?? 0, symbol: r.market,
                                name: r.market + " " + (r.leverage.map { Format.leverageShort(($0 * 10).rounded() / 10) } ?? "") + " " + (r.side?.rawValue ?? ""),
                                maxPrice: r.limitPrice.map { Double($0) / 1e6 }, collateral: Double(r.collateralIn) / 1e6, increase: r.kind == .open)
            send("keeper:" + r.request, PushBody.keeper(scope: s, watch: w, activityToken: nil, target))
        }
    }
}

extension LiveCenter {
    func triggerWatches(_ m: AppModel) -> [TriggerWatch] {
        let jup = m.perps.jupiter
        guard let s = jup.scope else { return [] }
        return (jup.account?.positions ?? []).flatMap { p -> [TriggerWatch] in
            guard let mk = JupiterMarket.of(custody: p.custody) else { return [] }
            let id = JupiterBook.positionID(s, p), pos = m.perps.entries.first { $0.0.id == id }?.0
            let name = pos.map(PerpRowName.of) ?? mk.rawValue + " " + p.side.rawValue
            return jup.triggers(p).compactMap { k, r in
                guard let px = r.triggerPrice, let above = r.triggerAbove else { return nil }
                return TriggerWatch(request: k.base58, position: p.address.base58, symbol: mk.rawValue, name: name, side: p.side, takeProfit: above == (p.side == .long),
                                    price: Double(px) / 1e6, entry: Double(p.price) / 1e6, sizeBefore: Double(p.sizeUsd) / 1e6)
            }
        }.prefix(20).map { $0 }
    }

    func velocityBody(_ m: AppModel, _ s: Scope, _ t: PushTarget) -> Data? {
        guard let u = m.perps.account?.user, m.perps.scope == s else { return nil }
        let markets = m.perps.entries.compactMap { pos, _ -> VelocityWatchMarket? in
            guard m.perps.owns(pos.id), !m.perps.jupiter.owns(pos.id), let i = pos.id.split(separator: ":").last.flatMap({ UInt16($0) }) else { return nil }
            return VelocityWatchMarket(index: i, symbol: pos.symbol, name: PerpRowName.of(pos))
        }
        return PushBody.velocity(scope: s, account: u.address.base58, markets: markets, cancelled: cancelled.keys.sorted(), t)
    }

    @MainActor final class Once {
        var c: CheckedContinuation<Void, Never>?
        func finish() { c?.resume(); c = nil }
    }

    static func bounded(_ work: @escaping @MainActor () async -> Void) async {
        let once = Once()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            once.c = c
            Task { @MainActor in await work(); once.finish() }
            Task { @MainActor in try? await Task.sleep(for: .seconds(3)); once.finish() }
        }
    }

    func beforeJupiter(_ trade: JupiterTrade, _ m: AppModel) async {
        guard let s = scope, sink.live, let d = sink.target?.device, trade.scope == s else { return }
        let reqs: [String]
        switch trade.intent {
        case .cancel(let k, _), .edit(let k, _, _, _): reqs = [k.base58]
        case .close: reqs = m.perps.jupiter.requests.filter { $0.1.position == trade.position && $0.1.type == .trigger && !$0.1.executed }.map { $0.0.base58 }
        default: return
        }
        let now = Date()
        for r in reqs { quiet[r] = now; registered["trigger:" + r] = nil }
        let sink = sink
        for r in reqs { await Self.bounded { await sink.unregisterRaw(PushBody.unregisterTrigger(scope: s, request: r, device: d)) } }
    }

    func beforeVelocity(_ trade: VelocityTrade, _ m: AppModel) async {
        guard let s = scope, sink.live, let target = sink.target, trade.scope == s else { return }
        var ids = trade.review.cancels
        if trade.review.kind == .close, trade.review.liquidation == nil, let i = trade.review.marketIndex {
            ids += (m.perps.account?.user?.orders ?? []).filter { $0.market == i && $0.reduceOnly }.map(\.id)
        }
        guard !ids.isEmpty else { return }
        let now = Date()
        for i in ids { cancelled[i] = now }
        guard let body = velocityBody(m, s, target) else { return }
        registered["velocity"] = body
        registeredAt["velocity"] = now
        let sink = sink
        await Self.bounded { await sink.registerLive(body) }
    }
}

enum PerpRowName {
    static func of(_ p: Position) -> String { p.symbol + " " + Format.leverageShort((p.leverage * 10).rounded() / 10) + " " + p.side.rawValue }
}
