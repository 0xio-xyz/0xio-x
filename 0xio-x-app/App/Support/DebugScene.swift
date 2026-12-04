#if DEBUG
import Foundation
import PrivySDK
import XKit

enum DebugScene {
    @MainActor static weak var current: AppModel?

    static func apply(to model: AppModel) async {
        await MainActor.run { current = model }
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: "-XScene"), i + 1 < args.count else { return }
        let scene = args[i + 1]
        guard !["login", "email", "code", "passkey", "invite", "waitlist", "listed"].contains(scene) else { return }
        let u = AuthUser(id: "debug", method: .email, email: MockAuthService.email, displayName: "Nara", address: Self.arg("-XAddress") ?? MockMarketProvider.address, created: false)
        await model.signedIn(u)
        model.lock.launched()
        if args.contains("-XNoPrices") { model.catalogFailed = true }
        if args.contains("-XRisky"), !model.portfolio.positions.isEmpty { model.portfolio.positions[0].margin = 120 }
        if args.contains("-XEmpty") { model.portfolio = .empty }
        switch Self.arg("-XLendAcct") {
        case "d":
            model.portfolio.supplied = ["USDC": 1500]; model.portfolio.borrowed = [:]; model.portfolio.collateral = ["USDC"]
            model.portfolio.lendEarned = 18.06; model.portfolio.lendPaid = 0; model.portfolio.cash = 820.5
        case "f":
            model.portfolio.supplied = [:]; model.portfolio.borrowed = [:]; model.portfolio.collateral = []
            model.portfolio.lendEarned = 0; model.portfolio.lendPaid = 0
        default: break
        }
        switch scene {
        case "trade": model.tab = .trade
        case "chooser": model.tab = .trade; model.sheet = .chooser("NVDA")
        case "perp": model.tab = .trade; model.pushes = [.perp(Self.arg("-XMkt") ?? "SOL")]
        case "perp-stock": model.tab = .trade; model.pushes = [.perp("TSLA")]
        case "spot": model.tab = .trade; model.pushes = [.perp(Self.arg("-XMkt") ?? "SOL")]
        case "review": model.tab = .trade; model.pushes = [.perp("SOL")]; model.sheet = .confirm(.perp(symbol: "SOL", side: .long, notional: 1000, leverage: 5, type: .market, limit: nil))
        case "predict", "predict-empty": model.tab = .predict; await predictReady(model)
        case "world-list", "world-profile":
            await predictReady(model)
            let tab: Tab = scene == "world-list" ? .predict : .profile
            for _ in 0..<40 {
                if model.tab != tab || !model.pushes.isEmpty { model.tab = tab; model.pushes = [] }
                try? await Task.sleep(for: .seconds(1))
            }
        case "world-market":
            await predictReady(model)
            for _ in 0..<40 {
                if model.pushes != [.worldMarket(Self.arg("-XMkt") ?? "")] { model.tab = .predict; model.pushes = [.worldMarket(Self.arg("-XMkt") ?? "")] }
                try? await Task.sleep(for: .seconds(1))
            }
        case "world-buy", "world-review", "world-sell":
            await predictReady(model)
            let t = Self.arg("-XMkt") ?? "", side: Outcome = Self.arg("-XSide") == "no" ? .no : .yes, w = model.predict.world
            for _ in 0..<30 where w.listed(t) == nil || w.chain == nil { await w.load(t); try? await Task.sleep(for: .seconds(1)) }
            await w.refreshBalances()
            model.tab = .predict; model.pushes = [.worldMarket(t)]
            let kind: WorldTradeKind = scene == "world-sell" ? .sell : .buy
            w.draft = WorldDraft(ticker: t, kind: kind, side: side, pay: Self.arg("-XPay") == "usdc" ? .usdc : .cash, amount: Self.arg("-XAmt") ?? "1", reviewing: scene == "world-review")
            model.sheet = .worldTrade(t, kind, side)
        case "predict-market", "predict-resolved":
            await predictReady(model)
            model.tab = .predict; model.pushes = [.predictMarket(predictID(scene == "predict-resolved" ? "res" : Self.arg("-XMkt") ?? "0"))]
        case "predict-buy", "predict-review":
            await predictReady(model)
            let id = predictID(Self.arg("-XMkt") ?? "0"), side: Outcome = Self.arg("-XSide") == "no" ? .no : .yes
            model.tab = .predict; model.pushes = [.predictMarket(id)]
            model.predict.draft = PredictDraft(market: id, side: side, amount: Self.arg("-XAmt") ?? "50", reviewing: scene == "predict-review")
            model.sheet = .predict(id, side)
        case "predict-claim":
            await predictReady(model)
            let id = predictID(Self.arg("-XMkt") ?? "res"); model.tab = .predict; model.pushes = [.predictMarket(id)]; model.sheet = .predictClaim(id)
        case "predict-sell", "predict-switch":
            await predictReady(model)
            let id = predictID(Self.arg("-XMkt") ?? "0"), side: Outcome = Self.arg("-XSide") == "no" ? .no : .yes
            model.tab = .predict; model.pushes = [.predictMarket(id)]
            model.tradePredict(id, scene == "predict-sell" ? .sell : .switchSide, side)
            if Self.arg("-XReview") != nil { model.predict.draft?.reviewing = true }
        case "predict-redeem":
            await predictReady(model)
            let id = predictID(Self.arg("-XMkt") ?? "await")
            model.tab = .predict; model.pushes = [.predictMarket(id)]; model.sheet = .predictRedeem(id)
        case "predict-search": await predictReady(model); model.tab = .predict; model.pushes = [.predictSearch]
        case "predict-list": await predictReady(model); model.tab = .predict; model.sheet = .predictList(Self.arg("-XList") ?? "await")
        case "predict-result":
            await predictReady(model)
            let claim = Self.arg("-XClaim") != nil
            let state: PredictJobState = switch Self.arg("-XPredictResult") ?? "pending" {
            case "confirmed": .confirmed(seconds: 2)
            case "failed": .failed(.slippage)
            case "unclear": .notConfirmed
            default: .pending
            }
            model.tab = .predict
            model.predict.job = PredictJob(market: predictID(claim ? "res" : "0"), action: claim ? .claim : .buy, side: .yes, amount: claim ? 50_000_000 : 84_430_000,
                                           signature: "5aHiSoFtBnTyVwojoBriwijzrVbs8uVwLXyEcBaZm2jQ1sUB4wJdb5rdhqyJAV26MX1GGrYuooPoUsC9PdNUfC4D", state: state)
            model.pushes = [.predictMarket(predictID(claim ? "res" : "0")), .predictResult]
        case "transfer-in": model.pushes = [.transferIn]
        case "cash-soon": model.sheet = .cashSoon
        case "lend": model.tab = .lend
        case "lend-info": model.tab = .lend; model.sheet = .lendInfo(Self.arg("-XMkt") ?? "SOL")
        case "lend-positions": model.tab = .lend; model.pushes = [.lendPositions]
        case "lend-market": model.tab = .lend; model.pushes = [.lendMarket(Self.arg("-XMkt") ?? "USDC")]
        case "lend-sheet": model.tab = .lend; model.pushes = [.lendMarket(Self.arg("-XMkt") ?? "USDC")]; model.sheet = .lend(LendSide(rawValue: Self.arg("-XSide") ?? "borrow") ?? .borrow, Self.arg("-XMkt") ?? "USDC")
        case "lend-pick": model.tab = .lend; model.pushes = [.lendMarket(Self.arg("-XMkt") ?? "ETH")]; model.sheet = .collateralPick(Self.arg("-XMkt") ?? "ETH")
        case "lend-collat": model.tab = .lend; model.pushes = [.lendMarket("SOL")]; model.sheet = .confirm(.setCollateral(symbol: "SOL", on: false))
        case "borrow": model.tab = .lend; model.sheet = .lend(.borrow, "USDC")
        case "cash": model.sheet = .cash
        case "cashout": model.tab = .profile; model.sheet = .cashOut
        case "private" where AppConfig.privacyEnabled: model.sheet = .shield(.send, "USDC")
        case "private-review" where AppConfig.privacyEnabled: model.sheet = .confirm(.shield(kind: .send, symbol: "USDC", amount: 80, recipient: model.catalog?.recipients.first))
        case "profile": await predictReady(model); model.tab = .profile
        case "margin": model.tab = .profile; if let p = model.portfolio.positions.first { model.sheet = .margin(p.id) }
        case "notifications":
            model.tab = .profile; model.pushes = [.notifications]
            if let sym = Self.arg("-XPriceLevel") { model.alerts.update { $0.prices = [PriceLevel(symbol: sym, above: (model.prices[sym] * 1.1).rounded())] } }
            if let k = Self.arg("-XIsland").flatMap(IslandKind.init(rawValue:)) { model.signals.update { $0.island.kind = k } }
        case "home-edit": model.tab = .home; model.homeEditing = true
        case "drag-demo":
            model.tab = .home
            model.homeEditing = true
            if let k = Self.arg("-XSort") { model.signals.update { $0.positionSort = PositionSort(rawValue: k) ?? .risk } }
            try? await Task.sleep(for: .seconds(2))
            let stack = Self.arg("-XDrag") ?? "tiles", dx = Double(Self.arg("-XDX") ?? "120") ?? 120, dy = Double(Self.arg("-XDY") ?? "130") ?? 130
            let grab = stack == "tiles" ? CGPoint(x: 40, y: 50) : stack == "sections" ? CGPoint(x: 330, y: 16) : CGPoint(x: 330, y: 26)
            let path = (0...40).map { i in CGPoint(x: dx * Double(i) / 40, y: dy * Double(i) / 40) }
            await DragDemo.run(stack, index: Int(Self.arg("-XIndex") ?? "0") ?? 0, grab: grab, path: path, hold: Double(Self.arg("-XHold") ?? "6") ?? 6)
        case "tile-settings": model.tab = .home; model.homeEditing = true; model.homeSettings = HomeTile(rawValue: Self.arg("-XSet") ?? "odds")
        case "live-odds", "live-position", "live-flow", "live-crowding":
            if scene != "live-position" { model.portfolio.positions = []; model.practicePortfolio.positions = [] }
            if scene == "live-odds" { model.signals.update { $0.island.kind = .odds; $0.island.odds = SignalDemo.follow(Self.arg("-XLevel") ?? "lo") } }
            try? await Task.sleep(for: .seconds(1))
            await SignalDemo.startLive(scene, level: Self.arg("-XLevel") ?? "lo")
        case "live-lend", "live-keeper", "live-predict", "live-perp":
            model.portfolio.positions = []; model.practicePortfolio.positions = []
            try? await Task.sleep(for: .seconds(1))
            if let s = model.scope { await TradeDemo.start(scene, scope: s) }
        case "island-kind":
            model.portfolio.positions = []; model.practicePortfolio.positions = []
            model.signals.update { $0.island.kind = IslandKind(rawValue: Self.arg("-XIsland") ?? "mood") ?? .mood }
        case "ask": model.tab = .trade; model.sheet = .confirm(.perp(symbol: "SOL", side: .long, notional: 1000, leverage: 10, type: .market, limit: nil))
        case "island":
            try? await Task.sleep(for: .seconds(2))
            if let c = model.catalog, let (p, r) = LiveRisk.nearest(model.allPositions, prices: model.prices, catalog: c) {
                model.alerts.show(.liquidationNear(symbol: p.symbol, side: p.side, leverage: p.leverage, distance: r.distance, liquidation: r.liquidation))
            }
        default: break
        }
    }

    static func predictReady(_ model: AppModel) async {
        if Self.arg("-XScene")?.hasPrefix("predict") == true { model.tab = .predict }
        if let s = model.scope { await model.predict.start(s) }
        for _ in 0..<40 where !model.predict.loaded || (Self.arg("-XMkt").map { model.predict.listed($0) == nil && $0.count > 30 } ?? false) {
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    @MainActor static func predictID(_ k: String) -> String {
        let p = current?.predict
        if let p, p.source is MockPredictChain == false {
            let now = Date(), t = Int64(now.timeIntervalSince1970), board = p.board(at: now), all = board.sections.flatMap(\.items) + (board.hero.map { [$0] } ?? [])
            if p.listed(k) != nil { return k }
            switch k {
            case "res": return all.first { $0.market.phase(at: t) == .settled }?.id ?? k
            case "await": return board.awaiting.first?.id ?? k
            default: return board.hero?.id ?? all.first?.id ?? k
            }
        }
        if k == "await" { return MockPredictChain.resolved.id }
        return k == "res" ? MockPredictChain.resolved.id : MockPredictChain.open[min(Int(k) ?? 0, MockPredictChain.open.count - 1)].id
    }

    static func alertDemo(_ model: AppModel) async {
        guard ProcessInfo.processInfo.arguments.contains("-XAlertDemo") else { return }
        let events: [AlertEvent] = [
            .notFilled(symbol: "NVDA", limit: 182.5),
            .flowSpike(symbol: "SOL", m15: 113_200, h1: 157_500),
            .moodExtreme(value: 17),
            .flowSpike(symbol: "BRK.B", m15: -1_250_000, h1: -12_500_000),
            .liquidationNear(symbol: "BTC", side: .short, leverage: 25, distance: 0.034, liquidation: 61_234.5),
        ]
        for _ in 0..<400 where model.phase != .main { try? await Task.sleep(for: .milliseconds(500)) }
        for e in events {
            try? await Task.sleep(for: .seconds(4))
            model.alerts.show(e)
        }
    }

    static func arg(_ k: String) -> String? {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: k), i + 1 < a.count else { return nil }
        return a[i + 1]
    }

    static func probeIfAsked(_ model: AppModel) async {
        let args = ProcessInfo.processInfo.arguments
        if args.contains("-XRefreshProbe") {
            for _ in 0..<40 where model.scope == nil { try? await Task.sleep(for: .milliseconds(500)) }
            try? await Task.sleep(for: .seconds(15))
            await model.refreshInBackground()
            note("XREFRESH done")
            return
        }
        if args.contains("-XRPCProbe") {
            for _ in 0..<40 where model.user == nil { try? await Task.sleep(for: .milliseconds(500)) }
            let address = model.user?.address ?? MockMarketProvider.address
            let devnet = SolanaRPC(AppConfig.value("XSolanaRPC"), network: "devnet")
            let targets: [(String, SolanaRPC?)] = [("devnet", devnet), ("mainnet", AppConfig.mainnetRPC), ("mainnet beta", AppConfig.mainnetBetaRPC)]
            note("XRPC active " + AppConfig.solanaNetwork + (AppConfig.mainnetWSS == nil ? "" : " wss set"))
            for (name, rpc) in targets {
                guard let rpc else { note("XRPC " + name + " not configured"); continue }
                let tag = "XRPC " + name + " "
                do { note(tag + "getHealth " + (try await rpc.health())) } catch { note(tag + "getHealth failed: " + rpc.redact(String(describing: error))) }
                do { note(tag + "getSlot " + String(try await rpc.slot())) } catch { note(tag + "getSlot failed: " + rpc.redact(String(describing: error))) }
                do {
                    let b = try await rpc.balance(address)
                    note(tag + "getBalance " + SolanaAddress.middleCut(address, keep: 4) + " " + String(SolanaRPC.sol(b)) + " SOL")
                } catch { note(tag + "getBalance failed: " + rpc.redact(String(describing: error))) }
                if name == "devnet" {
                    do { let h = try await rpc.latestBlockhash(); note(tag + "getLatestBlockhash height " + String(h.lastValidBlockHeight)) } catch { note(tag + "getLatestBlockhash failed: " + rpc.redact(String(describing: error))) }
                }
            }
            return
        }
        if args.contains("-XPasskeyProbe"), let svc = model.auth as? PrivyAuthService {
            note("XPASSKEY start login")
            do {
                _ = try await svc.privy.passkey.login(relyingParty: svc.relyingParty)
                note("XPASSKEY login ok")
            } catch {
                note("XPASSKEY login failed: " + AuthFailure.redact(String(reflecting: error)) + " -> \(PrivyAuthService.classify(error))")
                note("XPASSKEY start signup")
                do {
                    _ = try await svc.privy.passkey.signup(relyingParty: svc.relyingParty, displayName: nil)
                    note("XPASSKEY signup ok")
                } catch {
                    note("XPASSKEY signup failed: " + AuthFailure.redact(String(reflecting: error)) + " -> \(PrivyAuthService.classify(error))")
                }
            }
            return
        }
        if args.contains("-XAppleProbe"), let svc = model.auth as? PrivyAuthService {
            note("XAPPLE start")
            do {
                let user = try await svc.privy.oAuth.login(with: .apple, appUrlScheme: svc.urlScheme)
                note("XAPPLE ok " + (user.id.isEmpty ? "" : "user"))
            } catch {
                note("XAPPLE failed: " + AuthFailure.redact(String(reflecting: error)) + " -> \(PrivyAuthService.classify(error))")
            }
            return
        }
        guard let i = args.firstIndex(of: "-XPrivyProbe") else { return }
        note("XPROBE start")
        await probe(model, email: i + 1 < args.count ? args[i + 1] : "probe@example.com")
    }

    nonisolated(unsafe) static var grid = ""

    static func noteGrid(_ cols: Int, _ rows: Int) {
        let g = "\(cols)x\(rows)"
        guard g != grid else { return }
        grid = g
        note("XGRID \(cols) cols \(rows) rows split \(TickerGrid.readoutRows)/\(TickerGrid.gapRows)/\(rows - TickerGrid.readoutRows - TickerGrid.gapRows)")
    }

    static func note(_ s: String) {
        NSLog("%@", s)
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("probe.txt")
        let old = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        try? (old + s + "\n").write(to: url, atomically: true, encoding: .utf8)
    }

    static func probe(_ model: AppModel, email: String) async {
        guard !model.auth.isMock else { note("XPROBE mock auth, config incomplete"); return }
        let restored = await model.auth.restore()
        note("XPROBE ready, session " + (restored == nil ? "none" : "found"))
        do {
            try await model.auth.sendCode(to: email)
            note("XPROBE ok: code sent")
        } catch {
            note("XPROBE failed: \(error)")
        }
    }
}
#endif
