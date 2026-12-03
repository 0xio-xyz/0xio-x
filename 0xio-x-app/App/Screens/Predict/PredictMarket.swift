import SwiftUI
import XKit

struct PredictMarketView: View {
    let id: String
    @Environment(AppModel.self) private var model

    var body: some View {
        if let l = model.predict.listed(id) { page(l) } else { Color.clear }
    }

    func page(_ l: PredictListed) -> some View {
        let m = l.market, now = model.now, t = Int64(now.timeIntervalSince1970), phase = m.phase(at: t)
        let h = model.predict.holding(id), yes = h?.yes ?? 0, no = h?.no ?? 0
        let winning = m.winner.map { $0 == .yes ? yes : no } ?? 0, pairs = min(yes, no)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        BackButton { model.pop() }.padding(.leading, -12)
                        HStack(spacing: 8) {
                            PredictGlyph(listed: l, size: 26)
                            Text(m.topic.rawValue).font(.x(15, .semibold)).foregroundStyle(X.muted)
                        }
                        Spacer(minLength: 8)
                        statusPill(phase)
                    }
                    .frame(height: 44)
                    Text(m.title).font(.x(22, .heavy)).tracking(-0.44).lineLimit(2).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.top, 6)
                    hero(l, phase, t).padding(.top, 12)
                    if yes > 0 || no > 0 {
                        Text("Your position").font(.x(17, .heavy)).padding(.top, 20).padding(.bottom, 8)
                        VStack(spacing: 8) {
                            if yes > 0 { position(.yes, yes, m, phase, t) }
                            if no > 0 { position(.no, no, m, phase, t) }
                        }
                        if phase == .live {
                            let side: Outcome = yes >= no ? .yes : .no
                            HStack(spacing: 8) {
                                SoftKey(title: "Sell " + side.label) { model.tradePredict(id, .sell, side) }
                                SoftKey(title: "Switch to " + (side == .yes ? Outcome.no : .yes).label) { model.tradePredict(id, .switchSide, side) }
                            }
                            .padding(.top, 8)
                        }
                    }
                    facts(l, phase, t).padding(.top, 16)
                    Color.clear.frame(height: 24)
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            Group {
                if phase == .live {
                    let p = m.chance(at: t)
                    HStack(spacing: 8) {
                        InkKey(title: "YES " + PredictFormat.cents(p), fill: X.up) { model.buyPredict(id, .yes) }
                        InkKey(title: "NO " + PredictFormat.cents(1 - p), fill: X.down) { model.buyPredict(id, .no) }
                    }
                } else if phase == .settled, winning > 0 {
                    InkKey(title: "Claim " + PredictFormat.usd(winning)) { model.sheet = .predictClaim(id) }
                } else if pairs > 0 {
                    InkKey(title: "Redeem pair " + PredictFormat.usd(pairs)) { model.sheet = .predictRedeem(id) }
                }
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8)
        }
        .background(X.paper)
    }

    func statusPill(_ p: PredictPhase) -> some View {
        let (text, fill, ink): (String, Color, Color) = switch p {
        case .live: ("Live", X.ink, X.paper)
        case .awaiting: ("Awaiting creator", X.card, X.ink)
        case .settled: ("Resolved", X.card, X.muted)
        }
        return Text(text).font(.x(13, .bold)).foregroundStyle(ink).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 26).background(Capsule().fill(fill))
    }

    @ViewBuilder func hero(_ l: PredictListed, _ phase: PredictPhase, _ t: Int64) -> some View {
        let m = l.market
        switch phase {
        case .live:
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Ends in").font(.x(13, .semibold)).foregroundStyle(X.inkMuted)
                    Spacer(minLength: 8)
                    HStack(spacing: 5) { ClockGlyph(color: X.paper); Text(PredictFormat.clock(m.endTS - t)).monospacedDigit() }.font(.x(15, .bold)).foregroundStyle(X.paper)
                }
                .frame(height: 20)
                PredictHero(market: m, dark: true)
                PredictMeter(fraction: m.chance(at: t), dark: true).padding(.top, 4)
            }
            .foregroundStyle(X.paper)
            .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 18)
            .background(InkShape(radius: X.r2))
        case .awaiting:
            let w = m.waitingDays(at: t)
            VStack(alignment: .leading, spacing: 0) {
                PredictHero(market: m).padding(.top, -8)
                QuadDots(columns: max(1, (w + 6) / 7), lit: 999, on: X.ink.opacity(0.55), off: X.off).frame(height: 8, alignment: .leading).padding(.top, 4)
                HStack {
                    Stat(label: "Ended", value: PredictFormat.day(m.endTS))
                    Spacer(minLength: 8)
                    Stat(label: "Last", value: PredictFormat.pct(m.lastPrice) + " YES")
                }
                .frame(height: 18).padding(.top, 12)
            }
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RaisedShape(radius: 22))
        case .settled:
            HStack(spacing: 8) {
                if let w = m.winner { SideTag(side: w, big: true) }
                Text("won").font(.x(20, .heavy))
                Spacer(minLength: 8)
                Text(PredictFormat.day(m.endTS)).font(.x(13, .bold)).foregroundStyle(X.muted)
            }
            .frame(height: 44)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .background(RaisedShape(radius: 22))
        }
    }

    func position(_ o: Outcome, _ shares: UInt64, _ m: ChainMarket, _ phase: PredictPhase, _ t: Int64) -> some View {
        let s = PredictUnits.usdc(shares)
        let value: String? = switch phase {
        case .live: Format.usd(s * (o == .yes ? m.chance(at: t) : 1 - m.chance(at: t)))
        case .settled: Format.usd(m.winner == o ? s : 0)
        case .awaiting: nil
        }
        return HStack(spacing: 10) {
            SideTag(side: o)
            Text(PredictFormat.shares(shares) + " shares").font(.x(15, .bold)).lineLimit(1)
            Spacer(minLength: 8)
            if let value { Text(value).font(.x(15, .heavy)).monospacedDigit().lineLimit(1).fixedSize() }
        }
        .padding(.horizontal, 12).frame(height: 52)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.white))
    }

    func facts(_ l: PredictListed, _ phase: PredictPhase, _ t: Int64) -> some View {
        let m = l.market, ctx = model.predictPrice(m), target = PredictTarget.stated(m.title), cfg = model.predict.config
        return KVCard {
            KVRow(phase == .live ? "Ends" : "Ended", PredictFormat.stamp(m.endTS))
            if phase == .settled, let w = m.winner { KVRow("Winner", w.label, color: w == .yes ? X.up : X.down) }
            if let ctx, let p = phase == .live ? ctx.now : ctx.close { KVRow(ctx.symbol + (phase == .live ? " now" : " at close"), PredictFormat.price(p)) }
            if let target { KVRow("Target", PredictFormat.price(target)) }
            KVRow("Settled by", "The creator")
            KVRow("Oracle", "None")
            KVRow("Settle deadline", "None")
            KVRow("Creator", PredictFormat.mid(m.authority.base58), mono: true)
            if phase != .settled {
                KVRow(phase == .live ? "Pool" : "Held in market", PredictFormat.usd(l.pool))
                if let y = l.yesSupply { KVRow("YES shares out", PredictFormat.shares(y)) }
                if let n = l.noSupply { KVRow("NO shares out", PredictFormat.shares(n)) }
            }
            if phase == .live {
                KVRow("Market fee", Format.group(Double(PredictProgram.feeBps) / 100, digits: 0) + "%")
                if let cfg, cfg.feeBps > 0, cfg.wallet != m.authority {
                    let f = Double(cfg.feeBps) / 100
                    KVRow("0xio fee", Format.group(f, digits: f.rounded() == f ? 0 : 1) + "%")
                }
            }
            KVRow("Market", PredictFormat.mid(m.address.base58), mono: true)
        }
    }
}
