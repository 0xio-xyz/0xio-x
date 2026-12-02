import SwiftUI
import XKit

enum PredictFilter: String, CaseIterable { case all = "All", crypto = "Crypto", stocks = "Stocks", macro = "Macro", soon = "Closing soon", resolved = "Resolved" }

extension X {
    static let yesFill = Color(hex: 0x0A7040).opacity(0.12)
    static let noFill = Color(hex: 0xC0263A).opacity(0.10)
    static let noText = Color(hex: 0xA3202F)
}

struct PredictView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var filter: PredictFilter = .all
    @FocusState private var searching: Bool

    var body: some View {
        let now = model.now
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let list = Self.filtered(model.predictMarkets, filter, q, now)
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    HStack(spacing: 8) {
                        XIcon(name: .search, size: 18, color: X.muted)
                        TextField("", text: $query, prompt: Text("Search").foregroundStyle(X.muted))
                            .font(.x(16)).focused($searching).textInputAutocapitalization(.never).autocorrectionDisabled()
                            .submitLabel(.done)
                    }
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .well(22)
                    if searching || !q.isEmpty {
                        Button("Done") { query = ""; searching = false }.font(.x(16, .semibold)).foregroundStyle(X.accent)
                    } else {
                        TestTag()
                    }
                }
                .frame(height: 44)
                .padding(.top, 12)
                ScrollView(.horizontal) {
                    HStack(spacing: 6) {
                        ForEach(PredictFilter.allCases, id: \.self) { f in
                            Button { withAnimation(X.fade) { filter = f } } label: {
                                Text(f.rawValue).font(.x(15, .bold)).foregroundStyle(filter == f ? X.paper : X.ink).lineLimit(1).fixedSize()
                                    .padding(.horizontal, 14).frame(height: 34)
                            }
                            .buttonStyle(DepthPress(radius: 17, ink: filter == f))
                            .accessibilityAddTraits(filter == f ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 18)
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .padding(.horizontal, -20)
                .sensoryFeedback(.selection, trigger: filter)
                if !model.predictLoaded {
                    ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 22, style: .continuous).fill(X.card).frame(height: 132).opacity(0.6).padding(.bottom, 10) }
                } else if model.predictFailed {
                    Text("Markets unavailable").font(.x(15, .semibold)).foregroundStyle(X.muted).frame(height: 44)
                } else if list.isEmpty {
                    Text(q.isEmpty ? "No markets" : "No match").font(.x(15, .semibold)).foregroundStyle(X.muted).frame(height: 44)
                } else {
                    ForEach(list) { m in PredictCard(market: m).padding(.bottom, 10) }
                }
                Color.clear.frame(height: 130)
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.immediately)
        .background(X.paper)
    }

    static func filtered(_ all: [PredictMarket], _ f: PredictFilter, _ q: String, _ now: Date) -> [PredictMarket] {
        if !q.isEmpty { return all.filter { $0.question.lowercased().contains(q) || ($0.symbol ?? "").lowercased().contains(q) } }
        switch f {
        case .all: return all.filter { $0.state == .open }.sorted { ($0.closingSoon(now) ? 1 : 0, $0.volume) > ($1.closingSoon(now) ? 1 : 0, $1.volume) }
        case .crypto: return all.filter { $0.state == .open && $0.category == .crypto }
        case .stocks: return all.filter { $0.state == .open && $0.category == .stocks }
        case .macro: return all.filter { $0.state == .open && $0.category == .macro }
        case .soon: return all.filter { $0.closingSoon(now) }
        case .resolved: return all.filter { $0.state != .open }
        }
    }
}

struct PredictStatus: View {
    let market: PredictMarket
    var size: CGFloat = 13
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = market
        Group {
            if m.state == .open {
                let soon = m.closingSoon(model.now)
                HStack(spacing: 4) {
                    if soon { Image(systemName: "clock").font(.system(size: size - 1, weight: .bold)) }
                    Text(PredictText.left(m.daysLeft(model.now)))
                }
                .foregroundStyle(soon ? X.accent : X.muted)
            } else {
                Text(m.state.label).foregroundStyle(Self.color(m.state))
            }
        }
        .font(.x(size, .bold)).lineLimit(1).fixedSize()
    }

    static func color(_ s: MarketState) -> Color {
        switch s {
        case .resolvedYes: X.up
        case .resolvedNo, .disputed: X.down
        case .voided: X.muted
        default: X.ink
        }
    }
}

struct SplitBar: View {
    let price: Double
    var height: CGFloat = 40
    var font: CGFloat = 13

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width - 4, least = min(w / 2, font * 6.6 + 24)
            let yes = min(max(w * price, least), w - least)
            HStack(spacing: 4) {
                half("YES", price, X.yesFill, X.up).frame(width: yes)
                half("NO", 1 - price, X.noFill, X.noText).frame(width: w - yes)
            }
            .animation(X.easeOut, value: price)
        }
        .frame(height: height)
        .accessibilityElement()
        .accessibilityLabel("YES " + PredictText.cents(price) + ", NO " + PredictText.cents(1 - price))
    }

    func half(_ label: String, _ p: Double, _ fill: Color, _ ink: Color) -> some View {
        HStack(spacing: 4) {
            Text(label).font(.x(font, .bold)).fixedSize()
            Spacer(minLength: 0)
            Rolling(text: PredictText.cents(p), font: .x(font, .heavy), color: ink).fixedSize()
        }
        .foregroundStyle(ink)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: height * 0.3, style: .continuous).fill(fill))
    }
}

struct LivePriceTag: View {
    let symbol: String
    var size: CGFloat = 13
    @Environment(AppModel.self) private var model
    var body: some View {
        let px = model.prices[symbol]
        HStack(spacing: 6) {
            CoinIcon(symbol: symbol, size: size + 15)
            Text(symbol).font(.x(size, .bold)).foregroundStyle(X.muted)
            if px > 0 { Rolling(text: Format.price(px), font: .x(size, .bold), tick: px) } else { Text(" ").font(.x(size, .bold)) }
        }
        .lineLimit(1)
        .fixedSize()
    }
}

struct PredictCard: View {
    let market: PredictMarket
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = market
        Button { model.openPredictMarket(m.id) } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    if let s = m.symbol { LivePriceTag(symbol: s) } else { Text(m.category.rawValue).font(.x(13, .bold)).foregroundStyle(X.muted) }
                    Spacer(minLength: 4)
                    Text("$" + Format.compact(m.volume)).font(.x(13, .bold)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
                    PredictStatus(market: m)
                }
                .frame(height: 28)
                Text(m.question).font(.x(17, .bold)).tracking(-0.2).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail)
                SplitBar(price: m.price)
            }
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(PredictCardPress())
    }
}

struct PredictCardPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(RaisedShape(radius: 22))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(X.press, value: configuration.isPressed)
    }
}

struct ProbabilityDots: View {
    let history: [Double]
    var rows = 14

    var body: some View {
        Canvas { g, size in
            let pitch: CGFloat = 7, dot: CGFloat = 5
            let cols = max(2, Int((size.width + 2) / pitch)), a = HistoryShape.resample(history, columns: cols)
            let x0 = (size.width + 2 - CGFloat(a.count) * pitch) / 2
            let rh = (size.height + 2) / CGFloat(rows), mid = Int((0.5 * Double(rows - 1)).rounded())
            for (c, v) in a.enumerated() {
                let r = Int((v * Double(rows - 1)).rounded())
                for k in 0..<rows {
                    let color: Color = k == r ? (c == a.count - 1 ? X.accent : X.ink) : k == mid ? Color(hex: 0xCFCCC3) : X.unlit
                    let rect = CGRect(x: x0 + CGFloat(c) * pitch, y: size.height - CGFloat(k + 1) * rh + (rh - dot) / 2, width: dot, height: dot)
                    g.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
            }
        }
        .accessibilityElement()
        .accessibilityLabel("YES probability over time, now " + PredictText.percent(history.last ?? 0))
    }
}

struct PoolDepth: View {
    let market: PredictMarket
    let now: Date
    let rows = 8

    var body: some View {
        Canvas { g, size in
            let d = market.depth(now), cols = d.count
            let full = market.depth(now.addingTimeInterval(-max(0, 30 - market.daysLeft(now)) * 86400))
            let peak = full.max() ?? 1, ratio = min(1, 3 * (d.max() ?? 0) / max(peak, 1e-9))
            let cw = (size.width + 2) / CGFloat(cols), rh = (size.height + 2) / CGFloat(rows)
            let here = Int(((market.price - 0.05) / 0.9 * Double(cols - 1)).rounded())
            for i in 0..<cols {
                let hF = max(1, Int((full[i] / peak * Double(rows)).rounded())), lit = max(1, Int((Double(hF) * ratio).rounded()))
                for k in 0..<rows {
                    let color: Color = k < lit ? (i == here ? X.accent : X.ink) : k < hF ? X.dim : Color(hex: 0xE2E0D8)
                    let rect = CGRect(x: CGFloat(i) * cw, y: size.height - CGFloat(k + 1) * rh + 1, width: cw - 2, height: rh - 2)
                    g.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(color))
                }
            }
        }
        .frame(height: 44)
        .accessibilityElement()
        .accessibilityLabel("Pool depth by price, deepest near 50 percent")
    }
}

struct PredictMarketView: View {
    let id: String
    @Environment(AppModel.self) private var model

    static let when: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "MMM d HH:mm 'UTC'"
        return f
    }()

    var body: some View {
        if let m = model.predictMarket(id) { page(m) } else { Color.clear }
    }

    func page(_ m: PredictMarket) -> some View {
        let now = model.now, open = m.state == .open
        let mine = model.portfolio.predictions.filter { $0.market == m.id }
        return VStack(spacing: 0) {
            HStack(spacing: 4) {
                BackButton { model.pop() }.padding(.leading, -12)
                Text(m.category.rawValue).font(.x(13, .bold)).foregroundStyle(X.muted)
                Spacer(minLength: 0)
            }
            .frame(height: 44)
            .padding(.horizontal, 20)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    Text(m.question).font(.x(20, .heavy)).tracking(-0.4).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    if m.state.resolved || m.state == .voided {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(m.state == .voided ? "Refund" : (m.state.winner?.label ?? "")).font(.x(37, .light)).tracking(-1.4)
                                .foregroundStyle(PredictStatus.color(m.state))
                            Text(m.state == .voided ? "Voided" : "Outcome").font(.x(15, .semibold)).foregroundStyle(X.muted)
                        }
                        .frame(height: 48, alignment: .leading).padding(.top, 14)
                    } else {
                        SplitBar(price: m.price, height: 48, font: 17).padding(.top, 14)
                    }
                    ProbabilityDots(history: m.history + (open ? [m.price] : [])).frame(height: 120).padding(.top, 14)
                    if open {
                        Text("Pool depth").font(.x(15, .semibold)).foregroundStyle(X.muted).frame(height: 20).padding(.top, 14)
                        PoolDepth(market: m, now: now).padding(.top, 6)
                    }
                    if !mine.isEmpty {
                        Text("Your position").font(.x(17, .bold)).padding(.top, 22).padding(.bottom, 10)
                        ForEach(mine) { p in PredictPositionRow(position: p, market: m).padding(.bottom, 8) }
                    }
                    VStack(spacing: 0) {
                        if let s = m.symbol {
                            infoRow("Now") { LivePriceTag(symbol: s, size: 15) }
                        }
                        infoRow("Closes") {
                            Text(open ? (m.daysLeft(now) > 0 ? "In " + PredictText.left(m.daysLeft(now)) : "Closing") : "Closed")
                                .foregroundStyle(open && m.closingSoon(now) ? X.accent : X.ink)
                        }
                        infoRow("Resolves") { Text(Self.when.string(from: m.closes)) }
                        infoRow("Source") { Text(m.source) }
                        infoRow("Volume") { Text("$" + Format.compact(m.volume)) }
                        if m.state == .disputed { infoRow("Dispute") { Text("Under review") } }
                    }
                    .padding(.horizontal, 16).padding(.vertical, 4)
                    .raised(22)
                    .padding(.top, mine.isEmpty ? 22 : 14)
                    Color.clear.frame(height: 24)
                }
                .padding(.horizontal, 20)
            }
            .scrollIndicators(.hidden)
            #if DEBUG
            .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-XBottom") ? .bottom : .top)
            #endif
            HStack(spacing: 8) {
                if open {
                    buy(.yes, m)
                    buy(.no, m)
                } else {
                    Text(m.state == .resolving || m.state == .disputed ? "Trading closed" : m.state.label)
                        .font(.x(17, .bold)).foregroundStyle(X.muted)
                        .frame(maxWidth: .infinity).frame(height: 52).well(26)
                }
            }
            .padding(.horizontal, 20).padding(.top, 10).padding(.bottom, 8)
        }
        .background(X.paper)
    }

    func buy(_ o: Outcome, _ m: PredictMarket) -> some View {
        Button { model.sheet = .predict(m.id, o) } label: {
            HStack(spacing: 6) {
                Text(o.label)
                Rolling(text: PredictText.cents(m.outcomePrice(o)), font: .x(17, .heavy), color: X.paper)
            }
            .font(.x(17, .heavy)).foregroundStyle(X.paper).lineLimit(1)
            .frame(maxWidth: .infinity).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(o == .yes ? X.up : X.down))
            .contentShape(Capsule())
        }
        .pressable(0.97)
        .accessibilityLabel("Buy " + o.label + " at " + PredictText.cents(m.outcomePrice(o)))
    }

    func infoRow<V: View>(_ label: String, @ViewBuilder value: () -> V) -> some View {
        HStack(spacing: 10) {
            Text(label).font(.x(15, .semibold)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            value().font(.x(15, .bold)).lineLimit(1).truncationMode(.middle)
        }
        .frame(minHeight: 44)
    }
}

struct PredictPositionRow: View {
    let position: PredictPosition
    let market: PredictMarket
    var title: String? = nil
    var tapOpens = false
    @Environment(AppModel.self) private var model

    var claim: MoneyAction? {
        guard !position.settled else { return nil }
        if market.state == .voided { return .refundPrediction(market: market.id) }
        if market.state.winner == position.side { return .claimPrediction(market: market.id) }
        return nil
    }

    var body: some View {
        let p = position, m = market
        Button {
            if let a = claim { model.sheet = .confirm(a) } else if tapOpens { model.openPredictMarket(m.id) }
        } label: {
            HStack(spacing: 8) {
                Text(p.side.label).font(.x(12, .heavy)).tracking(0.4)
                    .foregroundStyle(p.side == .yes ? X.up : X.noText)
                    .padding(.horizontal, 8).frame(height: 24)
                    .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(p.side == .yes ? X.yesFill : X.noFill))
                Text(title ?? Format.group(p.shares, digits: 0) + " shares").font(.x(15, title == nil ? .semibold : .bold))
                    .foregroundStyle(title == nil ? X.muted : X.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                trailing(p, m)
            }
            .padding(.horizontal, 12).frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .background(RaisedShape(radius: 18))
        .opacity(dimmed(p, m) ? 0.6 : 1)
        .disabled(claim == nil && !tapOpens)
    }

    func dimmed(_ p: PredictPosition, _ m: PredictMarket) -> Bool {
        p.settled || (m.state.winner != nil && m.state.winner != p.side)
    }

    var chevron: some View { XIcon(name: .expand, size: 14, color: X.muted).rotationEffect(.degrees(-90)) }

    func word(_ t: String, _ c: Color = X.muted) -> some View { Text(t).font(.x(13, .bold)).foregroundStyle(c).fixedSize() }

    @ViewBuilder func trailing(_ p: PredictPosition, _ m: PredictMarket) -> some View {
        switch m.state {
        case .open:
            let v = p.shares * m.outcomePrice(p.side), pl = v - p.cost
            if m.closingSoon(model.now) {
                HStack(spacing: 3) {
                    Image(systemName: "clock").font(.system(size: 12, weight: .bold))
                    Text(PredictText.left(m.daysLeft(model.now)))
                }
                .font(.x(13, .bold)).foregroundStyle(X.accent).fixedSize()
            } else if title != nil { word(PredictText.left(m.daysLeft(model.now))) }
            if title != nil, abs(pl) >= 0.005 { word(Format.signedUSD(pl), pl > 0 ? X.up : X.down) }
            Rolling(text: Format.usd(v), font: .x(15, .heavy), tick: m.outcomePrice(p.side)).fixedSize()
        case .resolving, .disputed:
            word(m.state.label, PredictStatus.color(m.state))
            Text(Format.usd(p.cost)).font(.x(15, .heavy)).fixedSize()
        case .voided:
            word(p.settled ? "Refunded" : "Refund", p.settled ? X.muted : X.ink)
            Text("+" + Format.usd(p.cost)).font(.x(15, .heavy)).foregroundStyle(p.settled ? X.ink : X.up).fixedSize()
            if !p.settled { chevron }
        case .resolvedYes, .resolvedNo:
            if m.state.winner == p.side {
                word(p.settled ? "Claimed" : "Won", p.settled ? X.muted : X.up)
                Text("+" + Format.usd(p.shares)).font(.x(15, .heavy)).foregroundStyle(X.up).fixedSize()
                if !p.settled { chevron }
            } else {
                word("Lost")
                Text(Format.signedUSD(-p.cost)).font(.x(15, .heavy)).foregroundStyle(X.muted).fixedSize()
            }
        }
    }
}

struct PredictBuyForm: View {
    let market: String
    let initial: Outcome
    let review: (MoneyAction) -> Void
    @Environment(AppModel.self) private var model
    @State private var side: Outcome = .yes
    @State private var amt = ""

    var body: some View {
        let m = model.predictMarket(market), q = model.quotes
        let v = AmountInput.value(amt)
        let action = MoneyAction.predict(market: market, side: side, usdc: v)
        let check = q?.check(action) ?? .unsupported
        let t = q?.predictQuote(market, side, usdc: v)
        MoneyForm(amount: Format.typedAmount(amt, prefix: "$"), amountEmpty: amt.isEmpty, infoRows: 3, button: title(check), enabled: check == .ok,
                  key: { amt = AmountInput.press($0, to: amt, maxDecimals: 2) }, go: { review(action) }) {
            HStack(spacing: 10) {
                if let s = m?.symbol { CoinIcon(symbol: s, size: 32) }
                Text(m?.short ?? "").font(.x(19, .heavy)).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
            }
        } slot1: {
            Seg(items: Outcome.allCases.map { ($0, $0.label + " " + PredictText.cents(m?.outcomePrice($0) ?? 0)) }, selection: $side, height: 44, pill: { $0 == .yes ? X.up : X.down })
        } sub: {
            SubLine(text: "Available " + Format.usd(model.portfolio.cash) + " USDC") { amt = AmountInput.floor(model.portfolio.cash, decimals: 2) }
        } slot2: {
            HStack(spacing: 8) {
                ForEach([10, 50, 100], id: \.self) { n in
                    Button { amt = String(n) } label: {
                        Text("$\(n)").font(.x(15, .bold)).foregroundStyle(X.ink).frame(maxWidth: .infinity).frame(height: 40)
                    }
                    .buttonStyle(DepthPress(radius: 20))
                }
            }
        } info: { h in
            VStack(spacing: 0) {
                InfoRow(label: "Shares", value: Format.group(t?.shares ?? 0, digits: 2), height: h)
                InfoRow(label: "Payout if " + side.label, value: Format.usd(t?.payout ?? 0), color: X.up, height: h)
                InfoRow(label: "Price impact", value: PredictText.points(t?.impact ?? 0), color: abs(t?.impact ?? 0) > 0.05 ? X.down : nil, height: h)
            }
        }
        .onAppear { side = initial }
        .sensoryFeedback(.selection, trigger: side)
    }

    func title(_ c: Check) -> String {
        switch c {
        case .ok, .empty: "Review buy"
        case .unsupported: "Trading closed"
        default: CheckText.of(c)
        }
    }
}

enum PredictRank {
    static func rank(_ p: PredictPosition, _ m: PredictMarket, _ now: Date) -> Int? {
        if p.settled { return nil }
        if m.state == .voided { return 0 }
        if let w = m.state.winner { return w == p.side ? 0 : nil }
        if m.state == .open { return m.closingSoon(now) ? 1 : 2 }
        return 4
    }

    static func active(_ ps: [PredictPosition], _ ms: [PredictMarket], _ now: Date) -> [(PredictPosition, PredictMarket)] {
        ps.compactMap { p in ms.first { $0.id == p.market }.flatMap { m in rank(p, m, now).map { (p, m, $0) } } }
            .sorted { $0.2 < $1.2 }.map { ($0.0, $0.1) }
    }

    static func collect(_ items: [(PredictPosition, PredictMarket)]) -> Double {
        items.reduce(0) { t, x in
            let (p, m) = x
            return t + (m.state == .voided ? p.cost : m.state.winner == p.side ? p.shares : 0)
        }
    }
}
