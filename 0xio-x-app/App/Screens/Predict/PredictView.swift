import SwiftUI
import XKit

extension X {
    static let yesTint = Color(hex: 0xDFE9E0)
    static let noTint = Color(hex: 0xF1DCDE)
    static let cardLight = Color(hex: 0xF9F8F4)
}

enum PredictFormat {
    static let when: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "MMM d HH:mm 'UTC'"
        return f
    }()

    static func cents(_ p: Double) -> String { PredictText.cents(p) }
    static func usdc(_ v: UInt64) -> String { Format.group(PredictUnits.usdc(v), digits: 2) }
    static func shares(_ v: UInt64) -> String { Format.group(PredictUnits.usdc(v), digits: 2) }
    static func sol(_ v: UInt64) -> String {
        let s = PredictUnits.sol(v)
        return s == 0 ? "0" : s < 0.0001 ? String(format: "%.6f", s) : String(format: "%.5f", s).replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
    }
    static func mid(_ a: String) -> String { a.count > 10 ? String(a.prefix(4)) + "..." + String(a.suffix(4)) : a }
    static func pool(_ v: UInt64) -> String {
        let d = PredictUnits.usdc(v)
        if d >= 1_000_000 { return "$" + Format.group(d / 1_000_000, digits: 1) + "M" }
        if d >= 1_000 { return "$" + Format.group(d / 1_000, digits: 1) + "K" }
        return "$" + Format.group(d, digits: 0)
    }
    static func ends(_ m: ChainMarket, _ now: Date) -> String { PredictText.left(Double(m.endTS) / 86400 - now.timeIntervalSince1970 / 86400) }
}

struct TokenDot: View {
    let symbol: String
    var size: CGFloat = 22
    var body: some View { CoinIcon(symbol: symbol, size: size) }
}

struct BalanceChips: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let p = model.predict
        HStack(spacing: 8) {
            chip("USDC", p.usdc.map(PredictFormat.usdc))
            chip("SOL", p.sol.map { String(format: "%.3f", PredictUnits.sol($0)) })
        }
    }

    func chip(_ s: String, _ v: String?) -> some View {
        HStack(spacing: 6) {
            TokenDot(symbol: s)
            Text(v ?? "0.00").font(.x(13, .bold)).monospacedDigit().lineLimit(1).fixedSize().opacity(v == nil ? 0 : 1)
        }
        .padding(.leading, 4).padding(.trailing, 10).frame(height: 30)
        .background(Capsule().fill(X.card))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(s + " " + (v ?? ""))
    }
}

struct PredictView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.predict, t = Int64(model.now.timeIntervalSince1970)
        let open = p.markets.filter { $0.market.open(at: t) }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text("Predict").font(.x(28, .heavy)).tracking(-0.56).lineLimit(1)
                    Spacer(minLength: 8)
                    BalanceChips()
                }
                .frame(minHeight: 40)
                .padding(.top, 12)
                if !p.loaded {
                    ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 18, style: .continuous).fill(X.card).frame(height: 128).opacity(0.6).padding(.top, 10) }
                } else if open.isEmpty {
                    Text(p.failed ? "Markets unavailable" : "No live markets").font(.x(17, .semibold)).foregroundStyle(X.muted)
                        .frame(maxWidth: .infinity).padding(.top, 120)
                } else {
                    ForEach(open) { l in PredictMarketCard(listed: l).padding(.top, 10).onAppear { if l.id == open.last?.id { Task { await p.loadMore() } } } }
                }
                Color.clear.frame(height: 130)
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .refreshable { await p.refresh() }
        .background(X.paper)
    }
}

struct YesNoBar: View {
    let market: ChainMarket
    let price: Double
    var height: CGFloat = 38
    var font: CGFloat = 13
    var radius: CGFloat = 12
    var pad: CGFloat = 12
    var weight: Font.Weight = .bold
    var filled = false
    var tap: ((Outcome) -> Void)? = nil

    var body: some View {
        GeometryReader { g in
            let w = g.size.width - 6
            let (a, b): (Double, Double) = market.resolved ? (market.winner == .yes ? (1.6, 1) : (1, 1.6)) : tap != nil ? (price + 0.6, 1.6 - price) : (max(price, 0.25), max(1 - price, 0.25))
            let least = min(w / 2, font * 5.4 + pad * 2), yes = min(max(w * a / (a + b), least), w - least)
            HStack(spacing: 6) {
                half(.yes).frame(width: yes)
                half(.no).frame(width: w - yes)
            }
        }
        .frame(height: height)
        .animation(X.easeOut, value: price)
    }

    func label(_ o: Outcome) -> String {
        if market.resolved { return market.winner == o ? "Won" : "0¢" }
        return PredictFormat.cents(o == .yes ? price : 1 - price)
    }

    @ViewBuilder func half(_ o: Outcome) -> some View {
        let on = market.resolved && market.winner == o && filled
        let ink = on ? X.paper : o == .yes ? X.up : X.down
        let content = HStack(spacing: 4) {
            Text(o.label)
            Spacer(minLength: 0)
            Text(label(o)).monospacedDigit().contentTransition(.numericText())
        }
        .font(.x(font, weight)).foregroundStyle(ink).lineLimit(1)
        .padding(.horizontal, pad)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: radius, style: .continuous).fill(on ? (o == .yes ? X.up : X.down) : o == .yes ? X.yesTint : X.noTint))
        if let tap, !market.resolved {
            Button { tap(o) } label: { content }.pressable(0.97).accessibilityLabel("Buy " + o.label + " at " + label(o))
        } else {
            content.accessibilityElement(children: .combine)
        }
    }
}

struct PredictMarketCard: View {
    let listed: PredictListed
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market, now = model.now
        Button { model.openPredictMarket(m.id) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 8) {
                    Text(PredictTopic.of(m.name)).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(m.open(at: Int64(now.timeIntervalSince1970)) ? PredictFormat.pool(listed.pool) + "  " + PredictFormat.ends(m, now) : m.resolved ? "Resolved" : "Resolving")
                        .lineLimit(1).fixedSize()
                }
                .font(.x(13, .semibold)).foregroundStyle(X.muted)
                Text(m.name).font(.x(17, .semibold)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail).padding(.top, 8)
                YesNoBar(market: m, price: m.price(at: Int64(now.timeIntervalSince1970))).padding(.top, 12)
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
            .background(RaisedShape(radius: 18, small: true, fill: X.cardLight))
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
            .animation(X.press, value: configuration.isPressed)
    }
}

struct KVRow<V: View>: View {
    let label: String
    @ViewBuilder let value: () -> V
    var body: some View {
        HStack(spacing: 12) {
            Text(label).font(.x(15)).foregroundStyle(X.muted).lineLimit(1).fixedSize()
            Spacer(minLength: 8)
            value().font(.x(15, .semibold)).lineLimit(1).truncationMode(.middle).multilineTextAlignment(.trailing)
        }
        .frame(minHeight: 44)
    }
}

extension KVRow where V == Text {
    init(_ label: String, _ value: String, color: Color = X.ink, mono: Bool = false) {
        self.label = label
        self.value = { Text(value).font(mono ? .system(size: 13, design: .monospaced) : .x(15, .semibold)).foregroundStyle(color) }
    }
}

struct KVCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        VStack(spacing: 0, content: content)
            .padding(.horizontal, 16).padding(.vertical, 4)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(X.cardLight))
    }
}

struct InkKey: View {
    let title: String
    var fill: Color? = nil
    var enabled = true
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.x(17, .bold)).foregroundStyle(enabled ? X.paper : Color(hex: 0x8F8E88)).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity).frame(height: 52)
                .background {
                    if !enabled { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(X.card) }
                    else if let fill { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(fill) }
                    else { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(X.inkGradient) }
                }
                .contentShape(Rectangle())
        }
        .pressable(0.97)
        .disabled(!enabled)
    }
}

struct PredictMarketView: View {
    let id: String
    @Environment(AppModel.self) private var model

    var body: some View {
        if let l = model.predict.listed(id) { page(l) } else { Color.clear }
    }

    func page(_ l: PredictListed) -> some View {
        let m = l.market, now = model.now, t = Int64(now.timeIntervalSince1970), open = m.open(at: t)
        let price = m.price(at: t), h = model.predict.holding(id)
        let winning = m.winner.map { $0 == .yes ? h?.yes ?? 0 : h?.no ?? 0 } ?? 0
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 4) {
                        BackButton { model.pop() }.padding(.leading, -12)
                        Text(PredictTopic.of(m.name)).font(.x(15, .semibold)).foregroundStyle(X.muted)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 44)
                    Text(m.name).font(.x(22, .heavy)).tracking(-0.44).lineLimit(3).fixedSize(horizontal: false, vertical: true).padding(.top, 4)
                    YesNoBar(market: m, price: price, height: 48, font: 17, radius: 16, pad: 16, weight: .heavy, filled: true, tap: open ? { buy($0) } : nil).padding(.top, 12)
                    if let h, h.yes > 0 || h.no > 0 {
                        Text("Your position").font(.x(17, .bold)).padding(.top, 18).padding(.bottom, 8)
                        if h.yes > 0 { position(.yes, h.yes, m, price) }
                        if h.no > 0 { position(.no, h.no, m, price).padding(.top, h.yes > 0 ? 8 : 0) }
                    }
                    KVCard {
                        if m.resolved { KVRow("Resolved", m.winner?.label ?? "") } else { KVRow("Closes", PredictFormat.when.string(from: Date(timeIntervalSince1970: TimeInterval(m.endTS)))) }
                        KVRow("Resolved by", "The market creator")
                        KVRow("Creator", PredictFormat.mid(m.authority.base58), mono: true)
                        KVRow("Market", PredictFormat.mid(m.address.base58), mono: true)
                        KVRow("Pool", PredictFormat.pool(l.pool))
                    }
                    .padding(.top, 12)
                    Color.clear.frame(height: 24)
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            Group {
                if open {
                    HStack(spacing: 8) {
                        InkKey(title: "YES " + PredictFormat.cents(price), fill: X.up) { buy(.yes) }
                        InkKey(title: "NO " + PredictFormat.cents(1 - price), fill: X.down) { buy(.no) }
                    }
                } else if m.resolved, winning > 0 {
                    InkKey(title: "Claim $" + PredictFormat.usdc(winning)) { model.sheet = .predictClaim(id) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8)
        }
        .background(X.paper)
    }

    func buy(_ o: Outcome) {
        model.predict.draft = PredictDraft(market: id, side: o, amount: "50", reviewing: false)
        model.sheet = .predict(id, o)
    }

    func position(_ o: Outcome, _ shares: UInt64, _ m: ChainMarket, _ price: Double) -> some View {
        let value: String = m.resolved ? (m.winner == o ? "$" + PredictFormat.usdc(shares) : "$0.00") : "$" + Format.group(PredictUnits.usdc(shares) * (o == .yes ? price : 1 - price), digits: 2)
        return HStack(spacing: 10) {
            Text(o.label).font(.x(12, .heavy)).foregroundStyle(o == .yes ? X.up : X.down)
                .padding(.horizontal, 8).frame(height: 22)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(o == .yes ? X.yesTint : X.noTint))
            Text(PredictFormat.shares(shares) + " shares").font(.x(15)).lineLimit(1)
            Spacer(minLength: 8)
            Text(value).font(.x(15, .bold)).monospacedDigit().lineLimit(1).fixedSize()
        }
        .padding(.horizontal, 14).frame(minHeight: 48)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(.white))
    }
}
