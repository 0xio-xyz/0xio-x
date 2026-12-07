import Foundation
import Network
import SwiftUI
import WidgetKit
import XKit

enum Tab: Int, CaseIterable { case home, trade, predict, lend, profile }

enum Push: Equatable {
    case perp(String)
    case notifications
    case lendPositions
    case lendMarket(String)
    case predictMarket(String)
    case predictResult
    case predictSearch
    case worldMarket(String)
    case lendResult
    case transferIn
}

enum SheetRoute: Identifiable, Equatable {
    case chooser(String)
    case lend(LendSide, String)
    case collateralPick(String)
    case lendInfo(String)
    case deposit(String, collateral: Bool)
    case cash
    case cashOut
    case shield(PrivateKind, String)
    case confirm(MoneyAction)
    case margin(String)
    case predict(String, Outcome)
    case predictClaim(String)
    case predictTrade(String, PredictAction, Outcome)
    case predictRedeem(String)
    case predictList(String)
    case worldTrade(String, WorldTradeKind, Outcome)
    case cashSoon

    var id: String {
        switch self {
        case .chooser(let s): "chooser-\(s)"
        case .lend(let k, let s): "lend-\(k)-\(s)"
        case .collateralPick(let s): "pick-" + s
        case .lendInfo(let s): "lend-info-" + s
        case .deposit(let s, let c): "deposit-\(s)-\(c)"
        case .cash: "cash"
        case .cashOut: "cashout"
        case .shield(let k, let s): "shield-\(k)-\(s)"
        case .confirm: "confirm"
        case .margin(let p): "margin-" + p
        case .predict(let m, let o): "predict-" + m + "-" + o.rawValue
        case .predictClaim(let m): "claim-" + m
        case .predictTrade(let m, let a, let o): "predict-" + a.rawValue + "-" + m + "-" + o.rawValue
        case .predictRedeem(let m): "redeem-" + m
        case .predictList(let k): "predict-list-" + k
        case .worldTrade(let t, let k, let o): "world-" + k.rawValue + "-" + t + "-" + o.rawValue
        case .cashSoon: "cash-soon"
        }
    }
}


@MainActor @Observable
final class AppModel {
    enum Phase { case launch, auth, main }

    var phase: Phase = .launch
    var catalog: Catalog?
    var feed: PriceFeed?
    var livePrices: LivePrices?
    var portfolio: Portfolio = .empty {
        didSet { if !AppConfig.privacyEnabled, !portfolio.privateBalances.isEmpty { portfolio.privateBalances = [:] } }
    }
    var user: AuthUser?
    var scope: Scope?
    var online = true
    var now = Date()
    var tab: Tab = .home
    var pushes: [Push] = []
    var sheet: SheetRoute?
    var privateShown = false
    var lastAddedPosition: String?
    var practice = AppConfig.mockData
    var practicePortfolio: Portfolio = .empty
    var watchlist: [String] = []
    var lendMarkets: [LendMarket] = []
    var lendFailed = false
    var predictSheetHeight: CGFloat = 520
    var lendInfoHeight: CGFloat = 506
    let predict: PredictStore
    let lend: LendStore
    let perps: PerpStore
    let spot: SpotStore
    var inviteMe: InviteMe?
    var gateSession: AuthSession?
    let alerts = AlertCenter()
    let lock = AppLock()
    @ObservationIgnored let moneyIn = MoneyInWatch()
    let logos = LogoStore()
    let market: MarketBoard
    let live: LiveActivities
    let signals = SignalBoard()
    let islands: SignalIslands
    let liveCenter: LiveCenter
    var homeDetail: HomeTile?
    var portfolioHistory = PortfolioHistory()
    var homeEditing = false
    var homeSettings: HomeTile?

    let provider: any MarketProvider
    let lending: any LendingDataSource
    let auth: any AuthService
    let engine: any TradeEngine
    let invites: (any InviteService)?
    private var feedTask: Task<Void, Never>?
    private var catalogTask: Task<Void, Never>?
    private var catalogFresh = false
    private var mockAlertsTask: Task<Void, Never>?
    private var islandsTask: Task<Void, Never>?
    var catalogFailed = false
    var liveFailed = false
    private var liveAt = Date.distantPast
    private var historyAt = Date.distantPast
    private let monitor = NWPathMonitor()

    init(provider: any MarketProvider, lending: any LendingDataSource, auth: any AuthService, engine: any TradeEngine) {
        self.provider = provider
        self.lending = lending
        self.auth = auth
        self.engine = engine
        predict = PredictStore(source: AppConfig.predictSource(), auth: auth)
        lend = LendStore(source: AppConfig.lendSource(), auth: auth)
        perps = PerpStore(source: PerpStore.defaultSource(), auth: auth)
        spot = SpotStore(source: AppConfig.predict.map { SwapLiveSource(endpoint: $0) }, endpoint: AppConfig.swap, auth: auth)
        invites = AppConfig.makeInvites(mock: auth.isMock)
        let sink = AppConfig.push(auth: auth)
        live = LiveActivities(sink: sink)
        islands = SignalIslands(sink: sink)
        liveCenter = LiveCenter(sink: sink)
        var base: any MarketDataSource = PublicMarketData()
        #if DEBUG && targetEnvironment(simulator)
        if AppConfig.mockData { base = PreviewMarketData(base: base) }
        #endif
        market = MarketBoard(source: (provider as? LiveMarketProvider).map { LiveMarketData(base: base, client: $0.client) } ?? base)
        signals.onPoll = { [weak self] s, e in self?.signalsPolled(s, e) }
        signals.onSettings = { [weak self] _, _ in self?.syncIslands([]) }
        perps.jupiter.beforeSend = { [weak self] t in guard let self else { return }; await self.liveCenter.beforeJupiter(t, self) }
        perps.beforeSend = { [weak self] t in guard let self else { return }; await self.liveCenter.beforeVelocity(t, self) }
    }

    func signalsPolled(_ s: Scope, _ events: [AlertEvent]) {
        guard scope == s || alerts.scope == s else { return }
        for e in events { alerts.post(e, bound: s, active: isActive) }
        if scope == s { watchRisk() }
        syncIslands(events)
        signals.saveLogos(logos)
    }

    func syncIslands(_ events: [AlertEvent]) {
        guard scope != nil || alerts.scope != nil else { return }
        let positionLive = live.running || (scope == nil && !Islands.active(PositionActivity.self).isEmpty)
        let stocks = stocksMood
        islandsTask = Task { await islands.sync(signals, stocks: stocks, positionLive: positionLive, events: events) }
    }

    func refreshInBackground() async {
        guard let s = scope ?? signals.store.active(), let n = catalog?.network.id ?? AppConfig.network?.id else { return }
        if alerts.scope != s { alerts.load(s) }
        await alerts.refreshPermission()
        if signals.scope != s { signals.bind(s, network: n) }
        await signals.poll()
        await islandsTask?.value
        guard !Task.isCancelled else { return }
        if scope == s, let live = provider as? LiveMarketProvider, let q = try? await live.client.prices(), scope == s {
            livePrices = q
            if var f = feed { f.apply(q.quotes); feed = f }
            watchRisk()
        }
        await market.refresh()
        if let c = AppConfig.prices, !Task.isCancelled {
            let cache = WidgetCache(suite: SignalBoard.group)
            _ = await WidgetFeed.load(c, network: n, follow: cache.load(n).map { Array($0.charts.keys) } ?? [], cache: cache)
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    static func live() -> AppModel {
        #if MOCK && targetEnvironment(simulator)
        if AppConfig.mockData {
            return AppModel(provider: AppConfig.prices.map { LiveMarketProvider(base: MockMarketProvider(), client: $0) } ?? MockMarketProvider(),
                            lending: MockLending(), auth: AppConfig.makeAuth(), engine: MockEngine())
        }
        #endif
        let provider: any MarketProvider = AppConfig.prices.flatMap { c in AppConfig.liveCatalog.map { LiveMarketProvider(base: ReleaseMarketProvider(), client: c, live: $0) } } ?? UnavailableProvider()
        return AppModel(provider: provider, lending: UnavailableLending(), auth: AppConfig.makeAuth(), engine: UnavailableEngine())
    }

    var prices: Prices {
        var p = feed?.priceList ?? Prices([:])
        guard chainSession else { return p }
        for (k, v) in lend.reservePrices where p.values[k] == nil { p.values[k] = v }
        return p
    }
    var stocksMood: StocksMood? { livePrices.flatMap { StocksMood.of($0.quotes, catalog: catalog) } }
    var tick: Int { feed?.tick ?? 0 }


    var quotes: Quotes? {
        guard let c = catalog else { return nil }
        return Quotes(catalog: c, prices: prices, portfolio: portfolio, lend: lendMarkets)
    }

    var perpQuotes: Quotes? {
        guard let c = catalog else { return nil }
        return Quotes(catalog: c, prices: prices, portfolio: practice ? practicePortfolio : portfolio, lend: lendMarkets)
    }

    var perpPortfolio: Portfolio { practice ? practicePortfolio : portfolio }

    func usesPractice(_ a: MoneyAction) -> Bool {
        guard AppConfig.mockData else { return false }
        return switch a {
        case .perp, .cancelOrder: practice
        case .closePosition(let id), .addMargin(let id, _): practicePortfolio.positions.contains { $0.id == id }
        default: false
        }
    }

    func quotes(for a: MoneyAction) -> Quotes? {
        guard usesPractice(a) else { return quotes }
        return catalog.map { Quotes(catalog: $0, prices: prices, portfolio: practicePortfolio, lend: lendMarkets) }
    }

    func toggleWatch(_ s: String) {
        if let i = watchlist.firstIndex(of: s) { watchlist.remove(at: i) } else { watchlist.append(s) }
        if let sc = scope { UserDefaults.standard.set(watchlist, forKey: sc.key("watchlist")) }
    }

    func start() async {
        monitor.pathUpdateHandler = { [weak self] path in
            Task { @MainActor in self?.online = path.status == .satisfied }
        }
        monitor.start(queue: DispatchQueue(label: "x.net"))
        let catalogLoad = Task { await self.loadCatalog() }
        if catalog == nil, let c = cachedCatalog() {
            catalog = c
            if feed == nil { feed = PriceFeed(catalog: c) }
            runFeed()
        }
        let restored = await auth.restore()
        if catalog == nil { await settle(catalogLoad, within: .milliseconds(1500)) }
        if !catalogFresh { Task { await catalogLoad.value; if !self.catalogFresh { self.retryCatalog() } } }
        if let u = restored {
            if await needsInvite(u.id) {
                gateSession = AuthSession(userID: u.id, method: u.method, email: u.email, displayName: u.displayName, existingAddress: u.address)
                if phase == .launch { phase = .auth }
            } else {
                await signedIn(u)
                lock.launched()
            }
        } else {
            signals.stop()
            if phase == .launch { phase = .auth }
        }
    }

    private func settle(_ task: Task<Void, Never>, within limit: Duration) async {
        let (stream, done) = AsyncStream<Void>.makeStream()
        Task { await task.value; done.finish() }
        Task { try? await Task.sleep(for: limit); done.finish() }
        for await _ in stream {}
    }

    var catalogKey: String { "catalog:" + AppConfig.solanaNetwork }

    func cachedCatalog() -> Catalog? {
        guard chainSession, let n = AppConfig.network else { return nil }
        return UserDefaults.standard.data(forKey: catalogKey).flatMap { try? JSONDecoder().decode(Catalog.self, from: $0) }.flatMap { $0.network == n && !$0.assets.isEmpty ? $0 : nil }
    }

    var inviteNetwork: String { catalog.map(AppConfig.scopeNetwork) ?? "solana-" + AppConfig.solanaNetwork }

    func inviteKey(_ userID: String) -> String { ["invites", inviteNetwork, userID].joined(separator: ":") }

    func cachedInvites(_ userID: String) -> InviteMe? {
        UserDefaults.standard.data(forKey: inviteKey(userID)).flatMap { try? JSONDecoder().decode(InviteMe.self, from: $0) }
    }

    func storeInvites(_ m: InviteMe, _ userID: String) {
        guard m.joined, let d = try? JSONEncoder().encode(m) else { return }
        UserDefaults.standard.set(d, forKey: inviteKey(userID))
    }

    static let gateKey = "x.invites.required"

    var invitesRequired: Bool {
        AppConfig.invitesRequired && (UserDefaults.standard.object(forKey: Self.gateKey) as? Bool ?? true)
    }

    func refreshGate() async {
        if let required = await invites?.gate() { UserDefaults.standard.set(required, forKey: Self.gateKey) }
    }

    func needsInvite(_ userID: String) async -> Bool {
        guard AppConfig.invitesRequired else { return false }
        if cachedInvites(userID)?.joined == true { return false }
        await refreshGate()
        guard invitesRequired else { return false }
        guard let svc = invites, let m = try? await authorized({ try await svc.me(token: $0) }) else { return true }
        storeInvites(m, userID)
        return !m.joined
    }

    func authorized<T: Sendable>(_ call: (String) async throws -> T) async throws -> T {
        do { return try await call(try await auth.accessToken()) } catch InviteError.unauthorized {
            return try await call(try await auth.accessToken())
        }
    }

    func checkInvite(_ code: String) async -> InviteCheck {
        guard let svc = invites else { return .offline }
        do { return try await authorized { try await svc.check(code, token: $0) } } catch { return .offline }
    }

    func redeemInvite(_ code: String, session: AuthSession) async -> InviteCheck {
        guard let svc = invites else { return .offline }
        var address = session.existingAddress
        if address == nil { address = try? await auth.prepareWallet(session).address }
        guard let a = address, SolanaAddress.isValid(a) else { return .offline }
        do { return try await authorized { try await svc.redeem(code, address: a, token: $0) } } catch { return .offline }
    }

    func syncInvites(_ u: AuthUser) async {
        guard let svc = invites else { return }
        inviteMe = cachedInvites(u.id)
        guard let m = try? await authorized({ try await svc.me(token: $0) }), user?.id == u.id else { return }
        inviteMe = m
        storeInvites(m, u.id)
    }

    var pricesUnavailable: Bool { catalogFailed || liveFailed || !online }

    func loadCatalog() async {
        do {
            let c = try await provider.catalog()
            catalog = c
            catalogFresh = true
            if chainSession, let d = try? JSONEncoder().encode(c) {
                UserDefaults.standard.set(d, forKey: catalogKey)
                WidgetCache(suite: AppConfig.value("XAppGroup")).save(c)
            }
            if feed == nil { feed = PriceFeed(catalog: c) }
            catalogFailed = false
            runFeed()
            if let u = user, scope == nil, phase == .main { Task { await signedIn(u) } }
        } catch {
            #if DEBUG
            print("0xio X prices: \(error)")
            #endif
            catalogFailed = true
        }
    }

    func retryCatalog() {
        catalogTask?.cancel()
        catalogTask = Task { [weak self] in
            var delay = 2.0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled else { return }
                await self.loadCatalog()
                if self.catalogFresh { return }
                delay = min(60, delay * 2)
            }
        }
    }

    func runFeed() {
        feedTask?.cancel()
        feedTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                self.now = Date()
                var delay = 1500
                if let live = self.provider as? LiveMarketProvider {
                    if self.online { await self.poll(live) }
                } else if AppConfig.mockData, self.online, var f = self.feed {
                    #if DEBUG
                    delay = f.step()
                    self.feed = f
                    self.watchRisk()
                    #endif
                }
                self.liveCenter.tick(self)
                self.recordPortfolio()
                try? await Task.sleep(for: .milliseconds(delay))
            }
        }
    }

    func poll(_ live: LiveMarketProvider) async {
        let now = Date()
        if now.timeIntervalSince(liveAt) >= 15 {
            liveAt = now
            do {
                let q = try await live.client.prices()
                livePrices = q
                if var f = feed { f.apply(q.quotes); feed = f }
                if let c = catalog { logos.update(q.quotes, network: c.network.id, client: live.client) }
                if let c = catalog { publishWidgets(q, network: c.network.id) }
                liveFailed = q.stale
                watchRisk()
            } catch {
                liveFailed = true
            }
        }
        if now.timeIntervalSince(historyAt) >= 300, let c = catalog {
            historyAt = now
            Task { [weak self] in await self?.loadHistory(live, c) }
        }
    }

    private var widgetsAt = Date.distantPast

    func publishWidgets(_ q: LivePrices, network: String) {
        let cache = WidgetCache(suite: AppConfig.value("XAppGroup"))
        var snap = WidgetFeed.snapshot(q, market: nil, charts: [:], network: network, at: Date())
        if let old = cache.load(network) { snap.market = old.market; snap.charts = old.charts }
        cache.save(snap)
        guard Date().timeIntervalSince(widgetsAt) > 300 else { return }
        widgetsAt = Date()
        WidgetCenter.shared.reloadAllTimelines()
    }

    func loadHistory(_ live: LiveMarketProvider, _ c: Catalog) async {
        await withTaskGroup(of: (String, ChartRange, LiveChart?).self) { g in
            for a in c.assets { for r in ChartRange.allCases { g.addTask { (a.symbol, r, try? await live.chart(a.symbol, r, network: c.network.id)) } } }
            for await (s, r, chart) in g {
                guard let chart, catalog?.network == c.network, var f = feed else { continue }
                f.applyHistory(s, chart.points, range: r)
                feed = f
            }
        }
    }

    func signedIn(_ u: AuthUser) async {
        guard let c = catalog else { user = u; gateSession = nil; phase = .main; Task { await syncInvites(u) }; return }
        let s = Scope(network: AppConfig.scopeNetwork(c), address: u.address)
        user = u
        scope = s
        alerts.load(s)
        liveCenter.load(s)
        loadPortfolioHistory(s)
        market.start(s)
        signals.start(s, network: c.network.id)
        homeEditing = false
        homeSettings = nil
        homeDetail = nil
        let saved = UserDefaults.standard.stringArray(forKey: s.key("watchlist"))
        if let saved { watchlist = saved }
        portfolio = .empty
        practicePortfolio = .empty
        lendMarkets = []
        lendFailed = false
        tab = .home
        pushes = []
        gateSession = nil
        phase = .main
        await alerts.refreshPermission()
        if !chainSession, let p = try? await provider.portfolio(for: s, isNew: u.created), scope == s { portfolio = p }
        if AppConfig.mockData, let p = try? await provider.practicePortfolio(for: s), scope == s { practicePortfolio = p }
        do { let m = try await lending.markets(for: s); if scope == s { lendMarkets = m } } catch { lendFailed = true }
        Task { await predict.start(s) }
        Task { await lend.start(s) }
        Task { await perps.start(s) }
        spot.start(s)
        if saved == nil, let w = try? await provider.watchlist(for: s), scope == s { watchlist = w }
        Task { await syncInvites(u) }
        #if DEBUG && targetEnvironment(simulator)
        if !chainSession { runMockAlerts() }
        #endif
    }

    var chainSession: Bool { !AppConfig.mockData }

    #if DEBUG
    func switchNetwork(_ n: String) async {
        guard AppConfig.networks.contains(n), n != AppConfig.solanaNetwork else { return }
        UserDefaults.standard.set(n, forKey: AppConfig.networkKey)
        sheet = nil
        if let u = user { await signedIn(u); tab = .profile }
    }
    #endif

    func openPredictMarket(_ id: String) {
        guard pushes.last != .predictMarket(id), predict.listed(id) != nil else { return }
        withAnimation(X.sheetMove) { pushes.append(.predictMarket(id)) }
    }

    func logout() async {
        sheet = nil
        lock.signedOut()
        mockAlertsTask?.cancel()
        live.signOut()
        islands.endAll()
        liveCenter.stop()
        signals.stop()
        alerts.clear()
        market.stop()
        await auth.logout()
        user = nil
        scope = nil
        portfolioHistory = PortfolioHistory()
        portfolio = .empty
        practicePortfolio = .empty
        lendMarkets = []
        predict.stop()
        lend.stop()
        perps.stop()
        spot.stop()
        watchlist = []
        privateShown = false
        pushes = []
        inviteMe = nil
        gateSession = nil
        phase = .auth
    }

    func submit(_ action: MoneyAction, scope bound: Scope?, step: @escaping @MainActor @Sendable (Int) -> Void) async throws {
        guard let q = quotes(for: action), let bound else { throw EngineError.unavailable }
        try scope?.assertSame(bound)
        let toPractice = usesPractice(action)
        let result = try await engine.submit(action, quotes: q, step: step)
        try scope?.assertSame(bound)
        withAnimation(X.easeOut) {
            if toPractice { practicePortfolio = result } else { portfolio = result }
        }
        if case .perp(_, _, _, _, .market, _) = action { lastAddedPosition = result.positions.first?.id }
    }

    var isActive: Bool { UIApplication.shared.applicationState == .active }

    var allPositions: Portfolio {
        var p = portfolio
        p.positions += practicePortfolio.positions + perps.positions
        return p
    }

    var liveRisk: (Position, LiveRisk)? {
        guard let c = catalog, scope != nil, alerts.settings.isOn(.risk) else { return nil }
        return LiveRisk.nearest(allPositions, prices: prices, catalog: c, live: perps.quotes)
    }

    func watchRisk() {
        #if DEBUG
        if LiveCenter.demo { return }
        #endif
        guard let c = catalog, let s = scope else { live.endAll(); return }
        let near = LiveRisk.nearest(allPositions, prices: prices, catalog: c, live: perps.quotes).map { p, r in (p, liveCenter.decorate(withOdds(p, r), p, model: self)) }
        live.sync(scope: s, position: near?.0, risk: near?.1, registration: near.flatMap { registration(s, $0.0, $0.1) }, enabled: alerts.settings.isOn(.risk) && liveCenter.levels.perp)
        if let (p, r) = near, !perps.owns(p.id) {
            let e = AlertEvent.liquidationNear(symbol: p.symbol, side: p.side, leverage: p.leverage, distance: r.distance, liquidation: r.liquidation)
            if liveCenter.levels.perp, alerts.watch(e, near: r.distance < liveCenter.levels.first, clear: r.distance > liveCenter.levels.first + 0.02) { alerts.post(e, bound: s, active: isActive) }
        }
    }

    func withOdds(_ p: Position, _ r: LiveRisk) -> LiveRisk {
        let a = signals.asset(p.symbol)
        return r.with(sigma: a?.sigmaDaily, funding8hPct: a?.funding8hPct, side: p.side, notional: p.size * p.entry, thresholds: signals.settings.thresholds,
                      asOf: signals.odds?.asOfSeconds ?? Int(Date().timeIntervalSince1970))
    }

    func registration(_ s: Scope, _ p: Position, _ r: LiveRisk) -> PositionRegistration? {
        guard SignalChannel.assets.contains(p.symbol), portfolio.positions.contains(where: { $0.id == p.id }) || perps.owns(p.id) else { return nil }
        return PositionRegistration(scope: s, position: p.id, asset: p.symbol, side: p.side, leverage: p.leverage, entry: p.entry, liq: r.liquidation, notional: p.size * p.entry, title: r.title)
    }

    #if DEBUG && targetEnvironment(simulator)
    func mockEvents() -> [AlertEvent] {
        guard let c = catalog else { return [] }
        var out: [AlertEvent] = []
        if let (p, r) = LiveRisk.nearest(allPositions, prices: prices, catalog: c, live: perps.quotes) {
            out.append(.liquidationNear(symbol: p.symbol, side: p.side, leverage: p.leverage, distance: r.distance, liquidation: r.liquidation))
        }
        let nvda = prices["NVDA"], ch = feed?.change("NVDA") ?? 0
        out.append(.filled(symbol: "NVDA", side: .long, size: 2, price: nvda))
        out.append(.arrived(symbol: "USDC", amount: 500, isPrivate: false))
        if let h = lend.position.health { out.append(.healthDropping(health: h)) }
        out.append(.price(symbol: "NVDA", price: nvda, change: ch, threshold: ch < 0 ? (nvda / 10).rounded(.up) * 10 : (nvda / 10).rounded(.down) * 10))
        out.append(.arrived(symbol: "USDC", amount: 80, isPrivate: true))
        out.append(.funding(symbol: "BTC", leverage: 5, amount: -3.04))
        out.append(.notFilled(symbol: "SOL", limit: 70))
        return out
    }

    func runMockAlerts() {
        mockAlertsTask?.cancel()
        let every = DebugGesture.value("-XAlerts") ?? 50
        mockAlertsTask = Task { [weak self] in
            var i = 0
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(every))
                guard let self, let s = self.scope, !Task.isCancelled else { return }
                let list = self.mockEvents().filter { self.alerts.settings.isOn($0.category) }
                guard !list.isEmpty else { continue }
                self.alerts.post(list[i % list.count], bound: s, active: self.isActive)
                i += 1
            }
        }
    }
    #endif

    func openAlert(_ e: AlertEvent) {
        alerts.dismissIsland()
        sheet = nil
        switch e {
        case .liquidationNear(let s, _, _, _, _), .filled(let s, _, _, _), .notFilled(let s, _), .price(let s, _, _, _), .funding(let s, _, _):
            if pushes.last != .perp(s) { openPerp(s) }
        case .healthDropping, .lendWarn, .lendCritical, .lendRate: pushes = []; tab = .lend; if let k = lend.weakest.borrows.max(by: { $0.value < $1.value })?.reserve ?? lend.position.borrows.first?.reserve { openLendMarket(k.base58) }
        case .keeperFilled(let s, _, _, _, _), .keeperFailed(let s, _, _, _, _), .trigger(let s, _, _, _, _): if pushes.last != .perp(s) { openPerp(s) }
        case .predictWon(let m, _, _, _), .predictLost(let m, _, _, _, _), .predictSettled(let m, _, _), .predictStuck(let m, _, _, _): pushes = []; tab = .predict; openPredictMarket(m)
        case .arrived: pushes = []; tab = .profile
        case .flowSpike: pushes = []; tab = .home; homeDetail = .flow
        case .crowdingFlip: pushes = []; tab = .home; homeDetail = .crowding
        case .moodExtreme: pushes = []; tab = .home; homeDetail = .mood
        }
    }

    func open(_ url: URL) {
        guard phase == .main else { return }
        if let t = ["odds": HomeTile.odds, "flow": .flow, "crowding": .crowding, "mood": .mood, "stocks": .stocks][url.host ?? ""] {
            sheet = nil
            pushes = []
            tab = .home
            let q = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func v(_ k: String) -> String? { q.first { $0.name == k }?.value }
            if t == .odds, let a = v("asset"), let l = v("leverage").flatMap(Int.init), let sd = v("side").flatMap(Side.init(rawValue:)), SignalChannel.assets.contains(a) {
                signals.update { $0.island.kind = .odds; $0.island.odds = OddsFollow(asset: a, leverage: l, side: sd) }
                return
            }
            homeDetail = t
            return
        }
        if url.host == "lend" {
            sheet = nil
            pushes = []
            tab = .lend
            let parts = url.pathComponents.filter { $0 != "/" }
            if parts.first == "repay", let k = parts.dropFirst().first, let r = lend.reserve(k) { openLendMarket(r.address.base58); sheet = .lend(.repay, r.address.base58) }
            return
        }
        if url.host == "predict" {
            sheet = nil
            pushes = []
            tab = .predict
            let parts = url.pathComponents.filter { $0 != "/" }
            if parts.first == "claim", let id = parts.dropFirst().first { openPredictMarket(id); if predict.listed(id) != nil { sheet = .predictClaim(id) } }
            else if let id = parts.first { if predict.listed(id) == nil, predict.world.listed(id) != nil { openWorldMarket(id) } else { openPredictMarket(id) } }
            return
        }
        guard url.host == "position" else { return }
        let s = url.lastPathComponent
        guard catalog?.asset(s) != nil else { return }
        sheet = nil
        if pushes.last != .perp(s) { pushes = [.perp(s)] }
    }

    func openLendMarket(_ k: String) {
        guard pushes.last != .lendMarket(k), pushes.count < 2 else { return }
        withAnimation(X.sheetMove) { pushes.append(.lendMarket(k)) }
    }

    func registerLendLogos() {
        guard let c = catalog, let client = (provider as? LiveMarketProvider)?.client else { return }
        logos.add(mints: Dictionary(lend.reserves.map { ($0.name, $0.mint.base58) }, uniquingKeysWith: { a, _ in a }), network: c.network.id, client: client)
    }

    func openLendPositions() { withAnimation(X.sheetMove) { pushes.append(.lendPositions) } }

    func market(_ k: String) -> LendMarket? { LendMath.market(k, lendMarkets) }

    func openNotifications() { withAnimation(X.sheetMove) { pushes.append(.notifications) } }

    func choose(_ s: String) { sheet = .chooser(s) }
    func openPerp(_ s: String) { withAnimation(X.sheetMove) { pushes.append(.perp(s)) } }
    func openTransferIn() { withAnimation(X.sheetMove) { pushes.append(.transferIn) } }
    func openPredictSearch() { withAnimation(X.sheetMove) { pushes.append(.predictSearch) } }
    func openPredictResult() { withAnimation(X.sheetMove) { pushes.append(.predictResult) } }
    func openLendResult() { withAnimation(X.sheetMove) { pushes.append(.lendResult) } }

    func closePredictResult(claim: Bool, market: String) {
        withAnimation(X.sheetMove) {
            pushes.removeAll { $0 == .predictResult }
            if !claim { pushes.removeAll { if case .predictMarket = $0 { true } else { false } } }
        }
    }

    func pop() { withAnimation(X.sheetMove) { _ = pushes.popLast() } }
    func popNow() { _ = pushes.popLast() }
}
