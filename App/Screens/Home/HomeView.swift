import SwiftUI
import XKit

struct HomeView: View {
    @Environment(AppModel.self) private var model

    @State private var detail: TileDetail?

    var body: some View {
        let c = model.catalog, p = model.portfolio, px = model.prices
        let rows = c.map { Urgency.rows(Portfolio(positions: p.positions), prices: px, catalog: $0) } ?? []
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                header
                HomeTotal(compact: true)
                if !rows.isEmpty {
                    Card { ForEach(rows) { HomePositionRow(row: $0) } }
                        .padding(.top, 14)
                }
                MarketGrid(detail: $detail).padding(.top, 12)
                Color.clear.frame(height: 130)
            }
            .padding(.horizontal, 20)
        }
        .scrollIndicators(.hidden)
        .background(X.paper)
        #if DEBUG
        .defaultScrollAnchor(ProcessInfo.processInfo.arguments.contains("-XBottom") ? .bottom : .top)
        .onAppear {
            let a = ProcessInfo.processInfo.arguments
            if let i = a.firstIndex(of: "-XTile"), i + 1 < a.count { DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { detail = TileDetail(rawValue: a[i + 1]) } }
        }
        #endif
        .sheet(item: $detail) { k in
            TileSheet(kind: k) { route in
                detail = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { model.sheet = route }
            }
            .presentationDetents([.medium])
            .presentationDragIndicator(.hidden)
            .presentationCornerRadius(38)
            .presentationBackground(X.sheet)
            .environment(model)
        }
    }


    var header: some View {
        HStack {
            Button { model.tab = .profile } label: {
                HStack(spacing: 10) {
                    AvatarMark(size: 34)
                    Text(model.user?.displayName ?? "").font(.x(17, .bold)).foregroundStyle(X.ink).lineLimit(1)
                }
                .frame(height: 44)
            }
            .pressable()
            .accessibilityLabel("Account")
            Spacer(minLength: 12)
            Button { model.sheet = .cash } label: {
                HStack(spacing: 6) {
                    XIcon(name: .addcash, size: 20, color: X.paper)
                    Text("Add cash").font(.x(15, .bold))
                }
                .foregroundStyle(X.paper)
                .padding(.leading, 12).padding(.trailing, 16)
                .frame(height: 40)
            }
            .buttonStyle(DepthPress(radius: 20, ink: true))
        }
        .frame(height: 52)
        .padding(.top, 4)
    }
}

struct HomePositionRow: View {
    let row: MoneyRow
    @Environment(AppModel.self) private var model

    var body: some View {
        if case let .position(p, d, l, hot) = row {
            let pnl = PerpMath.pnl(side: p.side, size: p.size, entry: p.entry, mark: model.prices[p.symbol])
            ProfileRow(icon: .ticker(p.symbol), title: LiveRisk.title(symbol: p.symbol, side: p.side, leverage: p.leverage),
                       value: Format.signedUSD(pnl), valueColor: pnl < 0 ? X.down : X.up, live: model.prices[p.symbol],
                       sub: LiveRisk.percent(d) + " to liquidation", subValue: l.map(Format.price), subColor: X.ink) {
                if hot {
                    MiniMeter(fraction: 1 - min(1, d / 0.5)).padding(.top, 6)
                    RowAct(title: "Add margin", small: true) { model.sheet = .margin(p.id) }.padding(.top, 8)
                }
            } tap: { model.openPerp(p.symbol) }
        }
    }
}

struct MiniMeter: View {
    let fraction: Double
    var body: some View {
        let n = Int((min(1, max(0, fraction)) * 12).rounded())
        HStack(spacing: 2) {
            ForEach(0..<12, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(i == max(0, n - 1) ? X.accent : i < n ? X.ink : X.off).frame(height: 8) }
        }
        .accessibilityHidden(true)
    }
}

struct PositionCard: View {
    let position: Position
    @Environment(AppModel.self) private var model
    @State private var grown = false

    var body: some View {
        let mark = model.prices[position.symbol], mmr = model.catalog?.asset(position.symbol)?.maintenance ?? 0.05
        let pnl = PerpMath.pnl(side: position.side, size: position.size, entry: position.entry, mark: mark)
        let liq = PerpMath.liquidation(side: position.side, size: position.size, entry: position.entry, margin: position.margin + position.funding, maintenance: mmr)
        let dist = PerpMath.distance(side: position.side, mark: mark, liquidation: liq)
        Button { model.openPerp(position.symbol) } label: {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    CoinIcon(symbol: position.symbol, size: 32)
                    Text(position.symbol).font(.x(17, .heavy))
                    Text((position.side == .long ? "Long " : "Short ") + Format.leverageShort((position.leverage * 10).rounded() / 10))
                        .font(.x(14, .bold)).foregroundStyle(position.side == .long ? X.up : X.down)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Rolling(text: Format.signedUSD(pnl), font: .x(17, .heavy), color: pnl >= 0 ? X.up : X.down)
                }
                .frame(height: 32)
                HStack(spacing: 8) {
                    stat("Size", Format.quantity(position.size, digits: model.catalog?.asset(position.symbol)?.quantityDigits ?? 4) + " " + position.symbol)
                    stat("Mark", Format.price(mark))
                    stat("Liquidation", liq.map(Format.price) ?? "None", accent: true)
                }
                GeometryReader { g in
                    Capsule().fill(X.off).overlay(alignment: .leading) {
                        Capsule().fill(X.accent).frame(width: g.size.width * min(1, max(0.04, dist * 2)))
                            .animation(X.easeOut, value: dist)
                    }
                }
                .frame(height: 4)
            }
            .foregroundStyle(X.ink)
            .padding(.horizontal, 16).padding(.vertical, 14)
            .frame(height: 132)
            .raised(X.r1)
        }
        .pressable()
        .frame(height: model.lastAddedPosition == position.id && !grown ? 0 : 132, alignment: .top)
        .clipped()
        .onAppear {
            if model.lastAddedPosition == position.id {
                withAnimation(X.easeOut) { grown = true }
            }
        }
    }

    func stat(_ l: String, _ v: String, accent: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(l).font(.x(12, .semibold)).foregroundStyle(X.muted)
            Rolling(text: v, font: .x(15, .bold), color: accent ? X.accent : X.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum HealthStyle {
    static func color(_ h: Double?) -> Color { (h ?? 9) >= 1.5 ? X.ink : X.accent }
    static func width(_ h: Double?) -> Double { h.map { min(1, max(0, ($0 - 1) / 5)) } ?? 1 }
}

struct HealthBar: View {
    let health: Double?
    var body: some View {
        GeometryReader { g in
            Capsule().fill(X.off).overlay(alignment: .leading) {
                Capsule().fill(HealthStyle.color(health)).frame(width: g.size.width * HealthStyle.width(health))
            }
        }
        .frame(height: 6)
        .animation(X.easeOut, value: health)
        .accessibilityHidden(true)
    }
}
