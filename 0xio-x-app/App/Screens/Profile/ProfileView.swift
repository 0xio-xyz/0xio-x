import SwiftUI
import XKit

struct ProfileView: View {
    @Environment(AppModel.self) private var model
    #if DEBUG
    @State private var account = ProcessInfo.processInfo.arguments.contains("-XAccount")
    #else
    @State private var account = false
    #endif
    @State private var filter: PortfolioFilter = .all

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ProfileSeg(account: $account).padding(.top, 12).padding(.bottom, 18)
                ZStack(alignment: .top) {
                    if account { AccountZone().transition(.opacity) } else { portfolio.transition(.opacity) }
                }
                .animation(X.fade, value: account)
                Color.clear.frame(height: 130)
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .background(X.paper)
        #if DEBUG
        .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-XBottom") ? .bottom : .top)
        .onAppear { if DebugScene.arg("-XFilter") == "predictions" { filter = .predictions } }
        #endif
    }

    @ViewBuilder var portfolio: some View {
        if let c = model.catalog {
            let p = model.plainPortfolio, px = model.prices
            let parts = BalancePart.split(p, prices: px, catalog: c, perps: model.perpsValue).filter { AppConfig.privacyEnabled || $0.kind != .private }
            let rows = Urgency.rows(p, prices: px, catalog: c, markets: model.lend.marketPositions, names: model.lendKeys, quotes: model.perps.quotes)
            let preds = model.predict.positions(at: model.now), worlds = model.predict.world.positions, redeemed = model.predict.world.recentRedemptions(model.now)
            if parts.isEmpty && p.positions.isEmpty && model.lend.position.isEmpty && preds.isEmpty && worlds.isEmpty {
                VStack(spacing: 22) {
                    MarkView(size: 64)
                        .frame(width: 112, height: 112)
                        .raised(30)
                    Button { model.sheet = .cash } label: {
                        HStack(spacing: 8) {
                            XIcon(name: .addcash, size: 20, color: X.paper)
                            Text("Add cash").font(.x(.title, .semibold))
                        }
                        .foregroundStyle(X.paper)
                        .padding(.horizontal, 20).frame(height: 44)
                    }
                    .buttonStyle(DepthPress(radius: 26, ink: true, small: false))
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 48).padding(.bottom, 8)
            } else {
                VStack(alignment: .leading, spacing: 0) {
                    total(p, px, c)
                    split(parts)
                    if !rows.isEmpty || !preds.isEmpty || !worlds.isEmpty {
                        h2("Positions")
                        if !preds.isEmpty || !worlds.isEmpty {
                            Seg(items: [(PortfolioFilter.all, "All"), (.perps, "Perps"), (.predictions, "Predictions")], selection: $filter, height: 32, font: .x(.value, .semibold))
                                .padding(.bottom, 10)
                        }
                        if filter != .predictions && !rows.isEmpty { Card { ForEach(rows) { UrgentRow(row: $0) } }.padding(.bottom, preds.isEmpty && worlds.isEmpty ? 0 : 8) }
                        if filter != .perps && !worlds.isEmpty { ForEach(worlds) { WorldPositionRow(position: $0).padding(.bottom, 8) } }
                        if filter != .perps && !redeemed.isEmpty { ForEach(redeemed) { WorldRedeemedRow(item: $0).padding(.bottom, 8) } }
                        if filter != .perps && !preds.isEmpty {
                            let due = preds.filter(\.claimable).reduce(0) { $0 + PredictUnits.usdc($1.shares) }
                            if filter == .predictions && due > 0.005 {
                                HStack(spacing: 10) {
                                    Text("To collect").font(.x(.body, .medium)).foregroundStyle(X.dim)
                                    Spacer(minLength: 8)
                                    Text("+" + Format.usd(due)).font(.x(.title)).foregroundStyle(X.paper).fixedSize()
                                }
                                .padding(.horizontal, 14).frame(minHeight: 46)
                                .background(InkShape(radius: 16))
                                .padding(.bottom, 8)
                            }
                            ForEach(preds) { PredictPositionRow(item: $0).padding(.bottom, 8) }
                        }
                    }
                    balance(p, px, c)
                    lending(lowShown: rows.contains { if case .lowHealth = $0 { true } else { false } })
                }
            }
        } else {
            Color.clear.frame(height: 160)
        }
    }

    func total(_ p: Portfolio, _ px: Prices, _ c: Catalog) -> some View {
        let t = Valuation.total(p, px, c, perps: model.perpsValue) + model.lend.position.deposited - model.lend.position.borrowed + model.predict.world.value, d = Valuation.dayChange(p, px, c, opens: model.feed?.opens ?? [:])
        return VStack(alignment: .leading, spacing: 0) {
            Text("Total").font(.x(.body, .medium)).foregroundStyle(X.muted).frame(height: 20)
            Rolling(text: Format.usd(t), font: .x(.display)).tracking(-0.6).frame(height: 34).minimumScaleFactor(0.6)
            Rolling(text: Format.signedUSD(d) + " today", font: .x(.body, .medium), color: d < 0 ? X.down : X.up).frame(height: 20)
        }
    }

    func split(_ parts: [BalancePart]) -> some View {
        let dots = BalancePart.dots(parts)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 2) {
                ForEach(Array(dots.enumerated()), id: \.offset) { _, k in RoundedRectangle(cornerRadius: 2).fill(Self.color(k)).frame(height: 12) }
            }
            .animation(X.easeOut, value: dots)
            .accessibilityHidden(true)
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 8) {
                ForEach(Array(stride(from: 0, to: parts.count, by: 2)), id: \.self) { i in
                    GridRow {
                        legend(parts[i])
                        if i + 1 < parts.count { legend(parts[i + 1]) } else { Color.clear.gridCellUnsizedAxes(.vertical) }
                    }
                }
            }
        }
        .padding(.top, 16)
    }

    static func color(_ k: BalancePart.Kind) -> Color {
        switch k {
        case .cash: X.ink
        case .stocks: X.muted
        case .crypto: Color(hex: 0xA9A79F)
        case .private: X.accent
        }
    }

    func legend(_ part: BalancePart) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(Self.color(part.kind)).frame(width: 8, height: 8)
            Text(part.label).font(.x(.value)).foregroundStyle(X.muted).lineLimit(1)
            Spacer(minLength: 4)
            if part.kind == .private && !model.privateShown {
                Masked()
            } else {
                Rolling(text: Format.usd(part.value), font: .x(.value)).fixedSize()
            }
        }
        .frame(height: 20)
    }

    func h2(_ t: String) -> some View {
        Text(t).font(.x(.title)).frame(height: 26).padding(.top, 28).padding(.bottom, 10)
    }

    @ViewBuilder func balance(_ p: Portfolio, _ px: Prices, _ c: Catalog) -> some View {
        let held = p.holdings.filter { $0.value * px[$0.key] > 0.005 }.sorted { $0.value * px[$0.key] > $1.value * px[$1.key] }
        let priv = AppConfig.privacyEnabled ? Valuation.privateValue(p, px, c) : 0
        if p.cash > 0.005 || !held.isEmpty || priv > 0.005 {
            h2("Balance")
            Card {
                if p.cash > 0.005 {
                    ProfileRow(icon: .glyph(.addcash), title: "Cash", value: Format.usd(p.cash), sub: "USDC") { model.sheet = .cash }
                }
                ForEach(held, id: \.key) { k, q in
                    let listed = c.asset(k) != nil, ch = model.feed?.change(k) ?? 0
                    ProfileRow(icon: .ticker(k), title: k, value: Format.usd(q * px[k]), sub: Format.quantity(q, digits: q < 1 ? 3 : 2) + " " + k,
                               subValue: listed ? Format.percent(ch) : nil, subColor: ch < 0 ? X.down : X.up) {
                        if listed { model.choose(k) } else { model.tab = .lend; model.openLendMarket(k) }
                    }
                }
                if AppConfig.privacyEnabled, priv > 0.005 {
                    let n = p.privateBalances.filter { $0.value > 1e-9 }.count
                    ProfileRow(icon: .glyph(.private), title: "Private", value: model.privateShown ? Format.usd(priv) : nil, masked: !model.privateShown,
                               sub: "\(n) " + (n == 1 ? "token" : "tokens")) {
                        if model.privateShown {
                            HStack(spacing: 8) {
                                RowAct(title: "Make private", small: true) { model.sheet = .shield(.makePrivate, "SOL") }
                                RowAct(title: "Send", ink: false, small: true) { model.sheet = .shield(.send, "USDC") }
                                RowAct(title: "Make public", ink: false, small: true) { model.sheet = .shield(.makePublic, "SOL") }
                            }
                            .padding(.top, 8)
                        }
                    } tap: { withAnimation(X.fade) { model.privateShown.toggle() } }
                }
            }
        }
    }

    @ViewBuilder func lending(lowShown: Bool) -> some View {
        let store = model.lend, k = store.position, rs = store.byAddress
        let sup = k.deposits.sorted { $0.value > $1.value }
        let debt = lowShown ? [] : k.borrows.sorted { $0.value > $1.value }
        if !sup.isEmpty || !debt.isEmpty {
            h2("Lending")
            Card {
                ForEach(sup, id: \.reserve) { d in
                    ProfileRow(icon: .glyph(.supply), title: "Deposited " + (rs[d.reserve].map(store.label) ?? ""), value: Format.usd(d.value),
                               sub: Format.rate(rs[d.reserve]?.supplyAPY ?? 0) + " Earn APY") { model.tab = .lend; model.openLendMarket(d.reserve.base58) }
                }
                ForEach(debt, id: \.reserve) { b in
                    ProfileRow(icon: .glyph(.borrow), title: "Borrowed " + (rs[b.reserve].map(store.label) ?? ""), value: Format.usd(b.value),
                               sub: Format.rate(rs[b.reserve]?.borrowAPY ?? 0) + " Borrow APY",
                               subValue: (rs[b.reserve].map(store.position) ?? k).health.map { "Health " + String(format: "%.2f", $0) }, subColor: X.accent) { model.tab = .lend; model.openLendMarket(b.reserve.base58) }
                }
            }
        }
    }
}

enum PortfolioFilter: Hashable { case all, perps, predictions }

struct ProfileSeg: View {
    @Binding var account: Bool
    var body: some View {
        GeometryReader { g in
            let half = Geo.length(g.size.width - 6) / 2
            ZStack(alignment: .leading) {
                InkShape(radius: 19)
                    .frame(width: half)
                    .offset(x: account ? half : 0)
                HStack(spacing: 0) {
                    item("Portfolio", on: !account) { account = false }
                    item("Account", on: account) { account = true }
                }
            }
            .padding(3)
        }
        .frame(height: 44)
        .background(WellShape(radius: 22))
        .animation(X.tabSpring, value: account)
        .sensoryFeedback(.selection, trigger: account)
    }

    func item(_ t: String, on: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            Text(t).font(.x(.body, .medium)).foregroundStyle(on ? X.paper : X.muted)
                .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

struct Card<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .padding(.vertical, 4)
            .raised(22)
    }
}

struct Masked: View {
    var body: some View {
        HStack(spacing: 3) { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 2).fill(X.ink).frame(width: 7, height: 7) } }
            .accessibilityLabel("Hidden")
    }
}

enum RowIcon {
    case glyph(IconName)
    case ticker(String)
}

struct RowTile: View {
    let icon: RowIcon
    var onInk = false
    var body: some View {
        switch icon {
        case .ticker(let s):
            CoinIcon(symbol: s, size: 32).frame(width: 36, height: 36)
        case .glyph(let n):
            XIcon(name: n, size: 20, color: onInk ? X.paper : X.ink)
                .frame(width: 36, height: 36)
                .background {
                    if onInk { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(X.paper.opacity(0.12)) } else { WellShape(radius: 10) }
                }
                .accessibilityHidden(true)
        }
    }
}

struct ProfileRow<Extra: View>: View {
    let icon: RowIcon
    let title: String
    var value: String? = nil
    var valueColor: Color = X.ink
    var live: Double? = nil
    var masked = false
    var sub: String? = nil
    var subValue: String? = nil
    var subColor: Color = X.muted
    var chevron = false
    var ink = false
    @ViewBuilder var extra: Extra
    var tap: (() -> Void)? = nil

    var body: some View {
        Button { tap?() } label: {
            HStack(alignment: sub == nil ? .center : .top, spacing: 12) {
                RowTile(icon: icon, onInk: ink)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 10) {
                        Text(title).font(.x(.body, .medium)).lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                        if let l = live { Rolling(text: Format.price(l), font: .x(.body, .medium), tick: l).fixedSize() }
                        if masked { Masked() }
                        if let v = value { Rolling(text: v, font: .x(.body), color: ink ? X.paper : valueColor).fixedSize() }
                        if chevron { XIcon(name: .expand, size: 18, color: X.dim).rotationEffect(.degrees(-90)) }
                    }
                    .frame(minHeight: sub == nil ? 36 : 20)
                    if sub != nil || subValue != nil {
                        HStack(spacing: 10) {
                            Text(sub ?? "").font(.x(.value, .regular)).foregroundStyle(ink ? X.paper.opacity(0.7) : X.muted).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                            if let s = subValue { Text(s).font(.x(.value)).foregroundStyle(subColor).monospacedDigit().lineLimit(1).fixedSize() }
                        }
                    }
                    extra
                }
            }
            .foregroundStyle(ink ? X.paper : X.ink)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle(ink: ink))
    }
}

extension ProfileRow where Extra == EmptyView {
    init(icon: RowIcon, title: String, value: String? = nil, valueColor: Color = X.ink, live: Double? = nil, masked: Bool = false, sub: String? = nil, subValue: String? = nil, subColor: Color = X.muted, chevron: Bool = false, ink: Bool = false, tap: (() -> Void)? = nil) {
        self.icon = icon; self.title = title; self.value = value; self.valueColor = valueColor; self.live = live; self.masked = masked; self.sub = sub
        self.subValue = subValue; self.subColor = subColor; self.chevron = chevron; self.ink = ink; self.extra = EmptyView(); self.tap = tap
    }
}

struct RowStyle: ButtonStyle {
    var ink = false
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                if ink { InkShape(radius: 18) } else if configuration.isPressed { RoundedRectangle(cornerRadius: 18, style: .continuous).fill(X.pressed) }
            }
            .animation(X.press, value: configuration.isPressed)
    }
}

struct UrgentRow: View {
    let row: MoneyRow
    @Environment(AppModel.self) private var model

    var body: some View {
        switch row {
        case let .position(p, d, l, hot):
            let q = model.perps.quotes[p.id], onChain = model.perps.owns(p.id)
            let pnl = q?.pnl ?? PerpMath.pnl(side: p.side, size: p.size, entry: p.entry, mark: model.prices[p.symbol])
            ProfileRow(icon: .ticker(p.symbol), title: LiveRisk.title(symbol: p.symbol, side: p.side, leverage: p.leverage),
                       value: Format.signedUSD(pnl), valueColor: pnl < 0 ? X.down : X.up, live: q?.mark ?? model.prices[p.symbol],
                       sub: LiveRisk.percent(d) + " to liquidation", subValue: (q?.liquidation ?? l).map(Format.price), subColor: X.ink) {
                if hot {
                    RiskMeter(fill: Urgency.meterFill(distance: d)).padding(.top, 6)
                    if !onChain {
                        HStack(spacing: 8) {
                            RowAct(title: "Add margin") { model.sheet = .margin(p.id) }
                            RowAct(title: "Close", ink: false) { model.sheet = .confirm(.closePosition(id: p.id)) }
                        }
                        .padding(.top, 8)
                    }
                }
            } tap: { model.openPerp(p.symbol) }
        case let .lowHealth(s, v, h):
            ProfileRow(icon: .glyph(.borrow), title: "Borrowed " + (model.lend.reserve(s).map(model.lend.label) ?? s), value: Format.usd(v), sub: "Health " + String(format: "%.2f", h)) {
                RiskMeter(fill: Urgency.meterFill(distance: Urgency.healthDistance(h))).padding(.top, 6)
                HStack(spacing: 8) { RowAct(title: "Repay") { model.sheet = .lend(.repay, s) } }.padding(.top, 8)
            } tap: { model.tab = .lend; model.openLendMarket(s) }
        }
    }
}

struct RiskMeter: View {
    let fill: Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<Urgency.meterCells, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1).fill(i == fill - 1 ? X.accent : i < fill ? X.ink : X.off).frame(height: 6)
            }
        }
        .animation(X.easeOut, value: fill)
        .accessibilityHidden(true)
    }
}

struct RowAct: View {
    let title: String
    var ink = true
    var small = false
    let tap: () -> Void
    var body: some View {
        let h: CGFloat = small ? 32 : 34
        Button(action: tap) {
            Text(title).font(.x(.value)).foregroundStyle(ink ? X.paper : X.ink).lineLimit(1).fixedSize()
                .multilineTextAlignment(.center)
                .padding(.horizontal, 14)
                .frame(minWidth: h * 2, minHeight: h, maxHeight: h, alignment: .center)
                .background { if !ink { WellShape(radius: h / 2) } }
                .contentShape(Capsule())
        }
        .buttonStyle(DepthPress(radius: h / 2, ink: ink, flat: !ink))
    }
}

struct AccountZone: View {
    @Environment(AppModel.self) private var model
    @State private var passkeys: Int?
    @State private var asking = false
    @State private var signingOut = false

    var body: some View {
        let u = model.user
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                AvatarMark(size: 44)
                VStack(alignment: .leading, spacing: 2) {
                    Text(u?.displayName ?? "").font(.x(.title)).lineLimit(1)
                    Text("Signed in").font(.x(.value, .regular)).foregroundStyle(X.muted)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                Text(u?.method.label ?? "").font(.x(.body, .medium)).foregroundStyle(X.muted).fixedSize()
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .raised(22)
            if model.invitesRequired || model.inviteMe?.joined == true {
                label("Invites")
                InvitesBlock(me: model.inviteMe)
            }
            label("Security")
            Card {
                ProfileRow(icon: .glyph(.passkey), title: "Passkeys", value: passkeys.map { $0 > 0 ? "\($0)" : "Add" } ?? " ", valueColor: passkeys == 0 ? X.accent : X.ink) {
                    guard passkeys == 0 else { return }
                    Task {
                        try? await model.auth.linkPasskey(displayName: u?.displayName ?? "")
                        passkeys = await model.auth.passkeyCount()
                    }
                }
                if model.lock.possible {
                    ProfileRow(icon: .glyph(.faceid), title: model.lock.label, value: model.lock.on ? "On" : "Off", valueColor: X.muted, ink: model.lock.on) {
                        guard !asking else { return }
                        asking = true
                        Task {
                            await model.lock.set(!model.lock.on)
                            asking = false
                        }
                    }
                    .accessibilityAddTraits(.isToggle)
                }
            }
            label("Notifications")
            Card { ProfileRow(icon: .glyph(.bell), title: "Notifications", chevron: true) { model.openNotifications() } }
            label("Cash")
            Card { ProfileRow(icon: .glyph(.cashout), title: "Cash out") { model.sheet = .cashOut } }
            #if DEBUG && !BETA
            label("Debug")
            Card {
                ProfileRow(icon: .glyph(.settings), title: "Network", value: model.scope?.network == "solana-mainnet" ? "Mainnet" : "Devnet", valueColor: X.muted) {
                    Task { await model.switchNetwork(AppConfig.solanaNetwork == "mainnet" ? "devnet" : "mainnet") }
                }
            }
            #endif
            label("Help")
            Card {
                ProfileRow(icon: .glyph(.mail), title: "Support", chevron: true) { if let url = URL(string: "https://0xio.xyz/contact") { UIApplication.shared.open(url) } }
                ZStack {
                    if signingOut {
                        HStack(spacing: 8) {
                            PrimaryButton(title: "Cancel", dark: false) { withAnimation(X.fade) { signingOut = false } }
                            PrimaryButton(title: "Sign out") { Task { await model.logout() } }
                        }
                        .padding(.horizontal, 12).frame(height: 44)
                        .transition(.opacity)
                    } else {
                        ProfileRow(icon: .glyph(.logout), title: "Sign out") { withAnimation(X.fade) { signingOut = true } }
                            .transition(.opacity)
                    }
                }
            }
        }
        .task { passkeys = await model.auth.passkeyCount() }
        .sensoryFeedback(.selection, trigger: model.lock.on)
    }

    func label(_ t: String) -> some View {
        Text(t).font(.x(.body, .medium)).foregroundStyle(X.muted).frame(height: 20).padding(.horizontal, 4).padding(.top, 22).padding(.bottom, 8)
    }
}

struct MarginSheet: View {
    let positionID: String
    let review: (MoneyAction) -> Void
    @State private var pick = 1
    let amounts: [Double] = [50, 100, 250]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Add margin").font(.x(.title)).frame(height: 28).padding(.top, 34).padding(.bottom, 14)
            HStack(spacing: 8) {
                ForEach(amounts.indices, id: \.self) { i in
                    Button { pick = i } label: {
                        Text(Format.usd(amounts[i], digits: 0)).font(.x(.body)).foregroundStyle(pick == i ? X.paper : X.ink)
                            .frame(maxWidth: .infinity).frame(height: 48)
                            .background { if pick != i { WellShape(radius: 16) } }
                    }
                    .buttonStyle(DepthPress(radius: 16, ink: pick == i, flat: pick != i))
                    .accessibilityAddTraits(pick == i ? .isSelected : [])
                }
            }
            .padding(.bottom, 14)
            PrimaryButton(title: "Review") { review(.addMargin(id: positionID, amount: amounts[pick])) }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
        .sensoryFeedback(.selection, trigger: pick)
    }
}

struct GaugeDots: View {
    let fraction: Double
    var count = 30
    var height: CGFloat = 12
    var color: Color = X.ink
    var body: some View {
        let lit = Int((min(1, max(0, fraction)) * Double(count)).rounded())
        HStack(spacing: 2) {
            ForEach(0..<count, id: \.self) { i in RoundedRectangle(cornerRadius: height >= 12 ? 3 : 2).fill(i < lit ? color : X.off).frame(height: height) }
        }
        .animation(X.easeOut, value: lit)
        .accessibilityHidden(true)
    }
}
