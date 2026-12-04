import SwiftUI
import XKit

extension AppModel {
    func openWorldMarket(_ ticker: String) {
        guard pushes.last != .worldMarket(ticker), WorldText.isTicker(ticker) else { return }
        withAnimation(X.sheetMove) { pushes.append(.worldMarket(ticker)) }
    }
}

enum WorldFormat {
    static func usd(_ v: Double?) -> String { PredictFormat.usd(UInt64(max(0, v ?? 0))) }
    static func cents(_ p: Double?) -> String { p.map(PredictFormat.cents) ?? "" }
    static func left(_ close: Int64?, _ now: Date) -> String { close.map { PredictFormat.left($0 - Int64(now.timeIntervalSince1970)) } ?? "" }
}

struct WorldCover: View {
    let url: URL?
    let seed: String
    var radius: CGFloat = 0
    var round = false

    var body: some View {
        GeometryReader { g in
            ZStack {
                FlexCover(seed: seed)
                if let url {
                    AsyncImage(url: url, transaction: Transaction(animation: X.fade)) { phase in
                        if let img = phase.image { img.resizable().scaledToFill().transition(.opacity) } else { Color.clear }
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
            .clipShape(round ? AnyShape(Circle()) : AnyShape(RoundedRectangle(cornerRadius: radius, style: .continuous)))
        }
        .accessibilityHidden(true)
    }
}

struct WorldSectionView: View {
    let section: WorldSection
    @Environment(AppModel.self) private var model
    @State private var expanded = false

    var body: some View {
        let w = model.predict.world, lead = section.events[0], rest = Array(section.events.dropFirst())
        let shown = expanded ? rest : Array(rest.prefix(4)), more = rest.count - shown.count
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                WorldCover(url: w.image(lead.imageUrl), seed: section.topic.rawValue, radius: 9).frame(width: 30, height: 30)
                Text(section.topic.rawValue).font(.x(.title)).tracking(-0.44).lineLimit(1).fixedSize()
                Spacer(minLength: 8)
                Text("\(section.events.count) live").font(.x(.value, .semibold)).foregroundStyle(X.muted).lineLimit(1)
            }
            .frame(height: 44)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 10) {
                WorldCard(event: lead)
                if !shown.isEmpty || more > 0 || expanded {
                    VStack(spacing: 0) {
                        ForEach(shown) { WorldEventRow(event: $0) }
                        if more > 0 || expanded {
                            Button { withAnimation(X.easeOut) { expanded.toggle() } } label: {
                                Text(expanded ? "Show fewer" : "\(more) more").font(.x(.body)).foregroundStyle(X.muted)
                                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).frame(height: 48).contentShape(Rectangle())
                            }
                            .buttonStyle(RowStyle())
                        }
                    }
                    .padding(4)
                    .background(RaisedShape(radius: 18))
                }
            }
            .padding(.top, 12)
        }
    }
}

struct WorldCard: View {
    let event: WorldEvent
    @Environment(AppModel.self) private var model

    var body: some View {
        let w = model.predict.world, lead = event.lead, markets = Array(event.markets.filter(\.live).prefix(3))
        Button { if let lead { model.openWorldMarket(lead.ticker) } } label: {
            VStack(alignment: .leading, spacing: 0) {
                WorldCover(url: w.image(event.imageUrl), seed: event.ticker)
                    .frame(height: 76)
                    .overlay(alignment: .topLeading) { CoverPill(text: event.topic.rawValue).padding(10) }
                    .overlay(alignment: .topTrailing) {
                        if let c = event.closeTime {
                            HStack(spacing: 5) { ClockGlyph(color: X.paper); Text(WorldFormat.left(c, model.now)).monospacedDigit() }
                                .font(.x(.value, .semibold)).foregroundStyle(X.paper).fixedSize()
                                .padding(.horizontal, 10).frame(height: 24).background(Capsule().fill(X.ink.opacity(0.55))).padding(10)
                        }
                    }
                VStack(alignment: .leading, spacing: 0) {
                    Text(event.title).font(.x(.title)).tracking(-0.2).lineLimit(1).truncationMode(.tail).padding(.top, 6)
                    if markets.count > 1 {
                        VStack(spacing: 6) { ForEach(markets) { WorldOutcomeLine(market: $0) } }.padding(.top, 10)
                    } else if let lead {
                        let p = w.yes(lead) ?? 0
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(PredictFormat.pct(p)).font(.x(.display)).tracking(-1).monospacedDigit()
                            Text("YES").font(.x(.title)).foregroundStyle(X.up)
                        }
                        .lineLimit(1).minimumScaleFactor(0.6).frame(height: 32, alignment: .leading).padding(.top, 6)
                        PredictMeter(fraction: p).padding(.top, 4)
                    }
                    HStack(spacing: 12) {
                        pair("Volume", WorldFormat.usd(event.volume))
                        Spacer(minLength: 0)
                        if let c = event.closeTime { pair("Closes", PredictFormat.stamp(c)) }
                    }
                    .frame(height: 18).padding(.top, 12)
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
            .foregroundStyle(X.ink)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RaisedShape(radius: X.r1))
            .clipShape(RoundedRectangle(cornerRadius: X.r1, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }

    func pair(_ k: String, _ v: String) -> some View {
        HStack(spacing: 6) {
            Text(k).font(.x(.value)).foregroundStyle(X.muted)
            Text(v).font(.x(.value, .semibold)).monospacedDigit()
        }
        .lineLimit(1)
    }
}

struct WorldOutcomeLine: View {
    let market: WorldMarket
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = model.predict.world.yes(market) ?? 0
        Button { model.openWorldMarket(market.ticker) } label: {
            HStack(spacing: 10) {
                Text(market.label).font(.x(.body)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 8)
                Text(PredictFormat.pct(p)).font(.x(.body, .semibold)).monospacedDigit().foregroundStyle(X.ink).fixedSize()
            }
            .padding(.horizontal, 12).frame(height: 40)
            .background {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).fill(X.well)
                        Rectangle().fill(X.yesTint).frame(width: Geo.share(p, of: g.size.width))
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressCard())
    }
}

struct WorldEventRow: View {
    let event: WorldEvent
    @Environment(AppModel.self) private var model

    var body: some View {
        let w = model.predict.world, lead = event.lead
        Button { if let lead { model.openWorldMarket(lead.ticker) } } label: {
            HStack(spacing: 10) {
                WorldCover(url: w.image(event.imageUrl), seed: event.ticker, round: true).frame(width: 28, height: 28)
                Text(event.title).font(.x(.body)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if let lead, let p = w.yes(lead) {
                    Text(PredictFormat.pct(p) + (event.markets.count > 1 ? "" : " YES")).font(.x(.value, .semibold)).foregroundStyle(X.accent).monospacedDigit().fixedSize()
                }
            }
            .padding(.horizontal, 10).frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
    }
}

struct WorldMarketView: View {
    let ticker: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let w = model.predict.world
        Group {
            if let m = w.listed(ticker) {
                page(m)
            } else {
                VStack(spacing: 0) {
                    HStack { BackButton { model.pop() }.padding(.leading, -12); Spacer() }.frame(height: 44)
                    Spacer()
                }
                .padding(.horizontal, 16)
            }
        }
        .background(X.paper)
        .task(id: ticker) {
            w.watchLive("market", [ticker])
            defer { w.watchLive("market", []) }
            await w.load(ticker)
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await w.refreshBook(ticker)
            }
        }
    }

    func page(_ m: WorldMarket) -> some View {
        let w = model.predict.world, event = w.event(m.eventTicker), book = w.books[m.ticker], p = w.yes(m)
        return VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        BackButton { model.pop() }.padding(.leading, -12)
                        HStack(spacing: 8) {
                            WorldCover(url: w.image(m.imageUrl ?? event?.imageUrl), seed: m.ticker, radius: 7).frame(width: 26, height: 26)
                            Text((event?.topic ?? .other).rawValue).font(.x(.body, .medium)).foregroundStyle(X.muted).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        pill(m)
                    }
                    .frame(height: 44)
                    if let e = event, e.title != m.label {
                        Text(e.title).font(.x(.body, .medium)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail).padding(.top, 6)
                    }
                    Text(m.label).font(.x(.title)).tracking(-0.3).lineLimit(2).lineSpacing(2).fixedSize(horizontal: false, vertical: true).padding(.top, 2)
                    hero(m, p).padding(.top, 12)
                    facts(m, book).padding(.top, 16)
                    if let r = m.rulesPrimary {
                        Text("Rules").font(.x(.title)).padding(.top, 20).padding(.bottom, 8)
                        VStack(alignment: .leading, spacing: 10) {
                            Text(r.text(PredictFormat.stamp)).font(.x(.body, .regular))
                            if let s = m.rulesSecondary?.text(PredictFormat.stamp), !s.isEmpty { Text(s).font(.x(.body, .regular)).foregroundStyle(X.muted) }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(16).frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(X.cardLight))
                    }
                    Color.clear.frame(height: 24)
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
            actions(m)
                .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 8)
        }
    }

    func actions(_ m: WorldMarket) -> some View {
        let w = model.predict.world, ready = m.live && w.chain?.trade != nil && model.scope?.network == "solana-mainnet"
        let yes = w.holding(m.ticker, .yes), no = w.holding(m.ticker, .no)
        return VStack(spacing: 8) {
            if ready, yes > 0 || no > 0 {
                SoftKey(title: "Sell " + (yes >= no ? Outcome.yes : .no).label) { model.tradeWorld(m.ticker, .sell, yes >= no ? .yes : .no) }
            }
            HStack(spacing: 8) {
                InkKey(title: "Buy YES", fill: X.up, enabled: ready) { model.tradeWorld(m.ticker, .buy, .yes) }
                InkKey(title: "Buy NO", fill: X.down, enabled: ready) { model.tradeWorld(m.ticker, .buy, .no) }
            }
        }
    }

    func pill(_ m: WorldMarket) -> some View {
        let (text, fill, ink): (String, Color, Color) = m.live ? ("Live", X.ink, X.paper) : m.settled ? ("Resolved", X.card, X.muted) : ("Closed", X.card, X.ink)
        return Text(text).font(.x(.value, .semibold)).foregroundStyle(ink).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 26).background(Capsule().fill(fill))
    }

    func hero(_ m: WorldMarket, _ p: Double?) -> some View {
        let points = model.predict.world.histories[m.ticker]?.map(\.yes) ?? []
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(m.live ? "Closes in" : "Closed").font(.x(.value)).foregroundStyle(X.inkMuted)
                Spacer(minLength: 8)
                if m.live, let c = m.closeTime {
                    HStack(spacing: 5) { ClockGlyph(color: X.paper); Text(WorldFormat.left(c, model.now)).monospacedDigit() }.font(.x(.body)).foregroundStyle(X.paper)
                }
            }
            .frame(height: 20)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if let w = m.winner {
                    SideTag(side: w, big: true)
                    Text("won").font(.x(.title))
                } else {
                    Text(p.map(PredictFormat.pct) ?? " ").font(.x(.display)).tracking(-1).monospacedDigit()
                        .contentTransition(.numericText()).animation(X.easeOut, value: p)
                    Text("YES").font(.x(.title)).foregroundStyle(X.yesOnInk).opacity(p == nil ? 0 : 1)
                }
            }
            .lineLimit(1).minimumScaleFactor(0.6).frame(height: 32, alignment: .leading).padding(.top, 6)
            PredictMeter(fraction: p ?? 0, dark: true).padding(.top, 4)
            ZStack {
                if points.count > 1 { DotLine(points: points, reference: points[0], dark: true).transition(.opacity) }
            }
            .frame(maxWidth: .infinity).frame(height: 76).padding(.top, 12)
            .animation(X.fade, value: points.count > 1)
            .accessibilityLabel("YES chance over the last 7 days")
        }
        .foregroundStyle(X.paper)
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 18)
        .background(InkShape(radius: X.r2))
    }

    func facts(_ m: WorldMarket, _ b: WorldBook?) -> some View {
        let yb = b?.yes?.bid ?? m.yesBid, ya = b?.yes?.ask ?? m.yesAsk, nb = b?.no?.bid ?? m.noBid, na = b?.no?.ask ?? m.noAsk
        let chain = model.predict.world.chain
        return KVCard {
            if let c = m.closeTime { KVRow(m.live ? "Closes" : "Closed", PredictFormat.stamp(c)) }
            if ya != nil || yb != nil { KVRow("Buy YES", WorldFormat.cents(ya ?? yb), color: X.up) }
            if na != nil || nb != nil { KVRow("Buy NO", WorldFormat.cents(na ?? nb), color: X.down) }
            KVRow("Volume", WorldFormat.usd(m.volume))
            if let oi = m.openInterest { KVRow("Open interest", WorldFormat.usd(oi)) }
            KVRow("Settles in", "CASH")
            if let r = model.predict.world.redeemed.first(where: { $0.marketTicker == m.ticker }) { KVRow("Redeemed", PredictFormat.usdc(r.amount) + " CASH", color: X.up) }
            if let chain, let l = m.ledger(chain.settlementMint) { KVRow("Market", PredictFormat.mid(l.marketLedger), mono: true) }
        }
    }
}

struct WorldPositionRow: View {
    let position: WorldPosition
    @Environment(AppModel.self) private var model

    var body: some View {
        let p = position
        Button { model.openWorldMarket(p.marketTicker) } label: {
            HStack(spacing: 8) {
                SideTag(side: p.side)
                Text(p.marketTitle).font(.x(.body)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if p.status == "determined" {
                    Text("Redeeming").font(.x(.value, .semibold)).foregroundStyle(X.muted).fixedSize()
                } else if let pnl = p.unrealizedPnl {
                    let v = pnl / 1_000_000
                    Text(Format.signedUSD(v)).font(.x(.value, .semibold)).foregroundStyle(v < 0 ? X.down : X.up).monospacedDigit().fixedSize()
                }
                Text(p.marketValue.map(PredictFormat.usd) ?? PredictFormat.shares(p.size)).font(.x(.body)).monospacedDigit().fixedSize()
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .background(RaisedShape(radius: 18))
    }
}

struct WorldRedeemedRow: View {
    let item: WorldRedemption
    @Environment(AppModel.self) private var model

    var body: some View {
        Button { model.openWorldMarket(item.marketTicker) } label: {
            HStack(spacing: 8) {
                SideTag(side: item.side)
                Text(item.title).font(.x(.body)).foregroundStyle(X.ink).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                Text("Redeemed").font(.x(.value, .semibold)).foregroundStyle(X.muted).fixedSize()
                Text(PredictFormat.usd(item.amount)).font(.x(.body)).foregroundStyle(X.up).monospacedDigit().fixedSize()
            }
            .padding(.horizontal, 12).frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
        .background(RaisedShape(radius: 18))
    }
}
