import Foundation
import XKit

struct WorldDraft: Equatable {
    let ticker: String
    var kind: WorldTradeKind
    var side: Outcome
    var pay: WorldPay
    var amount: String
    var reviewing: Bool
}

enum WorldPay: String, Equatable { case cash, usdc }

struct WorldRedemption: Equatable, Identifiable {
    let signature: String
    let marketTicker: String
    let title: String
    let side: Outcome
    let amount: UInt64
    let time: Int64
    var id: String { signature + marketTicker }
}

struct PreparedWorld: Equatable {
    let scope: Scope
    let ticker: String
    let order: WorldOrder
    let tx: V0Transaction
    let review: WorldTradeReview
    let at: Date
}

@MainActor @Observable
final class WorldStore {
    let source: (any WorldSource)?
    let trade: (any WorldTradeSource)?
    let auth: any AuthService
    private(set) var scope: Scope?
    private(set) var chain: WorldChain?
    private(set) var blocked = false
    private(set) var loaded = false
    private(set) var sections: [WorldSection] = []
    private(set) var positions: [WorldPosition] = []
    var markets: [String: WorldMarket] = [:]
    private(set) var books: [String: WorldBook] = [:]
    private(set) var histories: [String: [WorldPoint]] = [:]
    var cash: UInt64?
    var usdc: UInt64?
    var sol: UInt64?
    private(set) var redeemed: [WorldRedemption] = []
    var draft: WorldDraft?
    var job: PredictJob?
    private var events: [String: WorldEvent] = [:]
    @ObservationIgnored private var loading: Set<String> = []
    @ObservationIgnored var mints: [PublicKey: SwapMint] = [:]

    static let categories = ["sports", "crypto", "finance", "economics", "culture", "weather"]
    static let perCategory = 12

    init(source: (any WorldSource)?, trade: (any WorldTradeSource)?, auth: any AuthService) {
        self.source = source
        self.trade = trade
        self.auth = auth
    }

    var shown: Bool { !blocked && !sections.isEmpty }
    func event(_ ticker: String) -> WorldEvent? { events[ticker] }
    func listed(_ ticker: String) -> WorldMarket? { markets[ticker] }
    func image(_ url: String?) -> URL? { source?.image(url) }

    func start(_ s: Scope) async {
        reset()
        scope = s
        await refresh()
    }

    func stop() {
        reset()
        scope = nil
    }

    private func reset() {
        chain = nil
        blocked = false
        loaded = false
        sections = []
        positions = []
        markets = [:]
        books = [:]
        histories = [:]
        events = [:]
        loading = []
        cash = nil
        usdc = nil
        sol = nil
        redeemed = []
        draft = nil
        job = nil
        mints = [:]
    }

    func refresh() async {
        guard let s = scope else { return }
        guard s.network == "solana-mainnet", let source else { loaded = true; return }
        let c = try? await source.chain()
        guard scope == s else { return }
        chain = c
        if c?.blocked ?? false { blocked = true; sections = []; positions = []; loaded = true; return }
        let pages = await withTaskGroup(of: (Int, [WorldEvent]?).self) { group in
            for (i, cat) in Self.categories.enumerated() {
                group.addTask {
                    if let e = try? await source.events(category: cat, cursor: nil, limit: Self.perCategory).events { return (i, e) }
                    try? await Task.sleep(for: .seconds(2))
                    return (i, try? await source.events(category: cat, cursor: nil, limit: Self.perCategory).events)
                }
            }
            var out: [(Int, [WorldEvent]?)] = []
            for await r in group { out.append(r) }
            return out
        }
        guard scope == s else { return }
        if pages.allSatisfy({ $0.1 == nil }), await regionBlocked(source) {
            guard scope == s else { return }
            blocked = true; sections = []; loaded = true; return
        }
        let all = pages.sorted { $0.0 < $1.0 }.flatMap { $0.1 ?? [] }
        if !all.isEmpty || sections.isEmpty {
            all.forEach { e in events[e.ticker] = e; e.markets.forEach { markets[$0.ticker] = $0 } }
            sections = WorldBoard.sections(all)
        }
        loaded = true
        await refreshPositions()
    }

    private func regionBlocked(_ source: any WorldSource) async -> Bool {
        do { _ = try await source.events(category: nil, cursor: nil, limit: 1); return false } catch WorldError.region { return true } catch { return false }
    }

    func refreshPositions() async {
        guard let s = scope, s.network == "solana-mainnet", !blocked, let source else { return }
        async let p = try? source.positions(s.address)
        async let r = try? source.redemptions(s.address)
        let (pos, red) = await (p, r)
        guard scope == s else { return }
        if let pos { positions = pos }
        if let red { redeemed = red.map { WorldRedemption(signature: $0.signature, marketTicker: $0.marketTicker, title: $0.title, side: $0.side, amount: $0.amount, time: $0.time) } }
        await refreshBalances()
    }

    func load(_ ticker: String) async {
        guard let s = scope, let source, !blocked, !loading.contains(ticker) else { return }
        loading.insert(ticker)
        defer { loading.remove(ticker) }
        if let m = try? await source.market(ticker), scope == s {
            markets[ticker] = m
            if events[m.eventTicker] == nil, let e = try? await source.event(m.eventTicker), scope == s { events[e.ticker] = e }
        }
        await refreshBook(ticker)
        let to = Int64(Date().timeIntervalSince1970), from = to - 7 * 86_400
        if let h = try? await source.history(ticker, from: from, to: to), scope == s { histories[ticker] = h }
    }

    func refreshBook(_ ticker: String) async {
        guard let s = scope, let source, !blocked else { return }
        if let b = try? await source.book(ticker), scope == s { books[ticker] = b }
    }

    func yes(_ m: WorldMarket) -> Double? { books[m.ticker]?.yesPrice ?? m.yesPrice }
}
