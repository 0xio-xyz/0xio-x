import SwiftUI
import XKit

struct PredictPriceContext {
    let symbol: String
    let now: Double?
    let start: Double?
    let close: Double?
    let path: PredictPricePath?
}

extension AppModel {
    func predictPrice(_ m: ChainMarket) -> PredictPriceContext? {
        guard m.topic.priced, let sym = PredictTopic.ticker(m.title) else { return nil }
        let live = prices[sym]
        let path = predict.path(sym, from: m.startTS, now: now)
        guard live > 0 || path != nil else { return nil }
        let settledClose = m.phase(at: Int64(now.timeIntervalSince1970)) == .live ? nil : path?.price(at: m.endTS)
        return PredictPriceContext(symbol: sym, now: live > 0 ? live : nil, start: path?.price(at: m.startTS), close: settledClose, path: path)
    }
}

struct PredictGlyph: View {
    let listed: PredictListed
    var size: CGFloat = 26
    var dark = false
    var round = false
    @Environment(AppModel.self) private var model

    var body: some View {
        let m = listed.market
        if m.topic.priced, let sym = PredictTopic.ticker(m.title), model.logos.image(sym) != nil || model.prices[sym] > 0 {
            CoinIcon(symbol: sym, size: size)
        } else {
            CoverArt(seed: m.address.base58, width: size, height: size, radius: (size * 0.28).rounded(), round: round)
        }
    }
}

struct PredictHero: View {
    let market: ChainMarket
    var dark = false
    var mono = false
    var big: CGFloat? = nil
    @Environment(AppModel.self) private var model

    var body: some View {
        let t = Int64(model.now.timeIntervalSince1970)
        switch market.phase(at: t) {
        case .settled:
            HStack(spacing: 8) {
                if let w = market.winner { SideTag(side: w, big: true) }
                Text("won").font(.x(20, .heavy)).foregroundStyle(dark ? X.paper : X.ink)
            }
            .frame(height: 58, alignment: .leading).padding(.top, 6)
        case .awaiting:
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("\(market.waitingDays(at: t))").font(.x(34, .heavy)).tracking(-1).monospacedDigit()
                Text("days waiting").font(.x(15, .bold)).foregroundStyle(dark ? X.inkMuted : X.muted)
            }
            .frame(height: 40, alignment: .leading).padding(.top, 8)
        case .live:
            let size = big ?? (dark ? 64 : mono ? 44 : 52)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(PredictFormat.pct(market.chance(at: t))).font(mono ? .mono(size, .bold) : .x(size, .heavy)).tracking(-size * (mono ? 0.06 : 0.04)).monospacedDigit()
                    .contentTransition(.numericText()).animation(X.easeOut, value: market.chance(at: t))
                Text("YES").font(.x(17, .heavy)).foregroundStyle(dark ? X.yesOnInk : X.up)
            }
            .lineLimit(1).minimumScaleFactor(0.6)
            .frame(height: size + 4, alignment: .leading).padding(.top, 6)
        }
    }
}

struct PredictCard: View {
    let listed: PredictListed
    var dark = false
    @Environment(AppModel.self) private var model

    var market: ChainMarket { listed.market }
    var t: Int64 { Int64(model.now.timeIntervalSince1970) }
    var live: Bool { market.phase(at: t) == .live }

    var body: some View {
        Button { model.openPredictMarket(market.id) } label: {
            content
                .frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(dark ? X.paper : X.ink)
                .background { if dark { InkShape(radius: X.r2) } else { RaisedShape(radius: X.r1) } }
                .clipShape(RoundedRectangle(cornerRadius: dark ? X.r2 : X.r1, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder var content: some View {
        switch market.topic {
        case .crypto, .stocks: priced
        case .sports: banner(height: 64) { title; scoreboard; keys; CardFoot(listed: listed, dark: dark) }
        case .news: banner(height: 92) { headline; PredictHero(market: market, dark: dark); meter; keys; CardFoot(listed: listed, dark: dark) }
        case .culture: padded { culture }
        case .tech: padded { tech }
        case .other: padded { other }
        }
    }

    func padded<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0, content: c).padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
    }

    var title: some View {
        Text(market.title).font(.x(20, .bold)).tracking(-0.2).lineLimit(1).truncationMode(.tail).padding(.top, 6)
    }

    @ViewBuilder var meter: some View { if live { PredictMeter(fraction: market.chance(at: t), dark: dark).padding(.top, 4) } }
    @ViewBuilder var keys: some View { if live { YesNoKeys(market: market, price: market.chance(at: t), dark: dark).padding(.top, 12) } }

    var priced: some View {
        let ctx = model.predictPrice(market), target = PredictTarget.stated(market.title)
        return padded {
            HStack(spacing: 8) {
                HStack(spacing: 8) {
                    PredictGlyph(listed: listed, size: 30)
                    if let ctx {
                        Text(ctx.symbol).font(.x(15, .heavy))
                        if let p = ctx.now ?? ctx.close { Text(PredictFormat.price(p)).font(.x(14, .bold)).monospacedDigit() }
                    } else {
                        Text(market.topic.rawValue).font(.x(15, .heavy))
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                PredictWhen(market: market, dark: dark)
            }
            .frame(height: 32)
            title
            PredictHero(market: market, dark: dark)
            meter
            if live, dark, target == nil {
                let pts = ctx?.path?.window(market.startTS, t).map(\.price) ?? []
                ZStack {
                    if pts.count > 1, let start = ctx?.start { DotLine(points: pts + (ctx?.now.map { [$0] } ?? []), reference: start, dark: dark).transition(.opacity) }
                }
                .frame(maxWidth: .infinity).frame(height: 52).padding(.top, 10)
                .animation(X.fade, value: pts.count > 1)
            }
            if let target {
                HStack(spacing: 12) {
                    Stat(label: "Target", value: PredictFormat.price(target), dark: dark)
                    Spacer(minLength: 0)
                    if !live, let c = ctx?.close { Stat(label: "Closed at", value: PredictFormat.price(c), dark: dark) }
                }
                .frame(height: 18).padding(.top, 10)
            } else if ctx != nil || (live && dark) {
                let start = ctx?.start, now = ctx?.now ?? ctx?.close, ch = start.flatMap { s in now.map { $0 / s - 1 } } ?? 0
                HStack(spacing: 6) {
                    Text("Since start").font(.x(13, .semibold)).foregroundStyle(dark ? X.inkMuted : X.muted)
                    Text(Format.percent(ch, digits: 1)).font(.x(13, .heavy)).foregroundStyle(ch < 0 ? (dark ? X.inkDown : X.down) : (dark ? X.yesOnInk : X.up))
                    Spacer(minLength: 0)
                    Stat(label: "At start", value: start.map(PredictFormat.price) ?? "", dark: dark)
                }
                .lineLimit(1).frame(height: 18).padding(.top, 10)
                .opacity(start == nil || now == nil ? 0 : 1)
            }
            keys
            CardFoot(listed: listed, dark: dark)
        }
    }

    func banner<C: View>(height: CGFloat, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            FlexCover(seed: market.address.base58)
                .frame(height: height)
                .overlay(alignment: .topLeading) { CoverPill(text: market.topic.rawValue).padding(10) }
                .overlay(alignment: .topTrailing) { PredictWhen(market: market, dark: true, onCover: true).padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(X.ink.opacity(0.55))).padding(10) }
            VStack(alignment: .leading, spacing: 0, content: c).padding(.horizontal, 16).padding(.top, 6).padding(.bottom, 16)
        }
    }

    @ViewBuilder var scoreboard: some View {
        if live {
            let p = market.chance(at: t)
            HStack(spacing: 8) {
                score(.yes, p)
                Text("vs").font(.x(13, .bold)).foregroundStyle(X.muted)
                score(.no, 1 - p)
            }
            .frame(height: 56).padding(.top, 10)
        } else {
            PredictHero(market: market, dark: dark)
        }
    }

    func score(_ o: Outcome, _ p: Double) -> some View {
        HStack {
            if o == .yes { Text("YES").font(.x(15, .heavy)).foregroundStyle(X.up) }
            Text(PredictFormat.pct(p)).font(.x(30, .heavy)).tracking(-0.9).foregroundStyle(X.ink).monospacedDigit().frame(maxWidth: .infinity, alignment: o == .yes ? .trailing : .leading)
            if o == .no { Text("NO").font(.x(15, .heavy)).foregroundStyle(X.down) }
        }
        .lineLimit(1).minimumScaleFactor(0.7)
        .padding(.horizontal, 14).frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(o == .yes ? X.yesTint : X.noTint))
    }

    var headline: some View {
        Text(market.title).font(.serif(21)).tracking(-0.2).lineLimit(2).lineSpacing(1).frame(height: 52, alignment: .topLeading).padding(.top, 6)
    }

    @ViewBuilder var culture: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                CoverArt(seed: market.authority.base58, width: 34, height: 34, round: true)
                Text(PredictFormat.mid(market.authority.base58)).font(.mono(13, .bold)).lineLimit(1)
            }
            Spacer(minLength: 8)
            PredictWhen(market: market, dark: dark)
        }
        .frame(height: 36)
        title
        PredictHero(market: market, dark: dark)
        meter
        keys
        CardFoot(listed: listed, dark: dark)
    }

    @ViewBuilder var tech: some View {
        HStack(spacing: 8) {
            Text("tech").font(.mono(13, .semibold)).foregroundStyle(dark ? X.inkMuted : X.muted)
            Spacer(minLength: 8)
            PredictWhen(market: market, dark: dark)
        }
        .frame(height: 32)
        Text(market.title).font(.mono(16, .semibold)).tracking(-0.3).lineLimit(1).padding(.top, 6)
        PredictHero(market: market, dark: dark, mono: true)
        if live {
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(dark ? X.paper.opacity(0.16) : X.off)
                    Capsule().fill(dark ? X.paper : X.ink).frame(width: Geo.share(market.chance(at: t), of: g.size.width))
                }
            }
            .frame(height: 4).padding(.top, 4)
        }
        keys
        CardFoot(listed: listed, dark: dark)
    }

    @ViewBuilder var other: some View {
        HStack(spacing: 8) {
            HStack(spacing: 8) {
                CoverArt(seed: market.address.base58, width: 26, height: 26, radius: 7)
                Text(market.topic.rawValue).font(.x(15, .heavy))
            }
            Spacer(minLength: 8)
            PredictWhen(market: market, dark: dark)
        }
        .frame(height: 32)
        title
        PredictHero(market: market, dark: dark)
        meter
        keys
        CardFoot(listed: listed, dark: dark)
    }
}

struct CoverPill: View {
    let text: String
    var body: some View {
        Text(text).font(.x(13, .bold)).foregroundStyle(X.paper).lineLimit(1).padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(X.ink.opacity(0.5)))
    }
}

struct PredictEmptyHero: View {
    let lastEnded: Int64?
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("0").font(.x(64, .heavy)).tracking(-2.5)
                Text("live").font(.x(17, .heavy))
            }
            .foregroundStyle(Color(hex: 0x8F8D86))
            .frame(height: 66, alignment: .leading)
            PredictMeter(fraction: 0, dark: true).padding(.top, 4)
            Text(lastEnded.map { "Last ended " + PredictFormat.day($0) } ?? "No markets yet").font(.x(13, .bold)).foregroundStyle(X.inkMuted).frame(height: 18).padding(.top, 12)
        }
        .padding(.horizontal, 18).frame(maxWidth: .infinity, alignment: .leading).frame(height: 170)
        .background(InkShape(radius: X.r2))
    }
}
