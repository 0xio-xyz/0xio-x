import SwiftUI
import XKit

struct VelocityMarketPanel: View {
    let market: VelocityPerpMarket
    let narrow: Bool
    @Environment(AppModel.self) private var model

    var body: some View {
        let book = model.perps.book
        let o = book?.oracle(market) ?? 0, d = Format.priceDigits(Double(o) / 1e6)
        let bid = book.map { VelocityTrade.estimate(market, book: $0, buy: false) } ?? 0, ask = book.map { VelocityTrade.estimate(market, book: $0, buy: true) } ?? 0
        let unit = market.symbol
        VStack(spacing: 0) {
            row("Oracle", Format.group(Double(o) / 1e6, digits: d))
            row("Bid", Format.group(Double(bid) / 1e6, digits: d), color: X.down)
            row("Ask", Format.group(Double(ask) / 1e6, digits: d), color: X.up)
            row("Funding 1h", Format.funding(market.fundingRate(price: o)))
            row("Long OI", Format.compact(Double(market.openLong) / 1e9) + " " + unit)
            row("Short OI", Format.compact(Double(abs(market.openShort)) / 1e9) + " " + unit)
            row("Max leverage", Format.leverageShort(VMath.maxLeverage(market)))
        }
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
    }

    func row(_ l: String, _ v: String, color: Color = X.ink) -> some View {
        HStack(spacing: 4) {
            Text(l).font(.x(narrow ? 11 : 12)).foregroundStyle(X.muted).lineLimit(1).minimumScaleFactor(0.8)
            Spacer(minLength: 2)
            Rolling(text: v, font: .x(narrow ? 12 : 13, .semibold), color: color).lineLimit(1).minimumScaleFactor(0.7).layoutPriority(1)
        }
        .frame(height: 30)
    }
}

struct VelocityAccountTile: View {
    @Environment(AppModel.self) private var model
    @State private var withdraw: PerpSheet?

    struct PerpSheet: Identifiable {
        let intent: VelocityIntent
        var id: String { "\(intent)" }
    }

    var body: some View {
        let store = model.perps
        let used = max(0, store.collateral - store.free)
        let f = store.collateral > 0 ? min(1, used / store.collateral) : 0
        let ratio = store.entries.first?.1.marginRatio
        let near = store.entries.compactMap { p, q in q.liquidation.map { PerpMath.distance(side: p.side, mark: q.mark, liquidation: $0) } }.min()
        VStack(spacing: 4) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Free margin").font(.x(13)).foregroundStyle(X.muted)
                    Rolling(text: Format.usd(store.free) + " USDT", font: .x(20, .medium)).minimumScaleFactor(0.6)
                }
                Spacer(minLength: 4)
                Button { if let id = store.accountID { model.sheet = .margin(id) } } label: {
                    Text("Add").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 14).frame(height: 36)
                }
                .buttonStyle(DepthPress(radius: 18))
                .fixedSize()
                Button {
                    let all = !store.hasOpen
                    withdraw = PerpSheet(intent: .withdraw(all ? nil : UInt64(max(0, (store.free * 0.99 * 100).rounded(.down) * 10_000))))
                } label: {
                    Text(store.hasOpen ? "Remove" : "Withdraw").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 14).frame(height: 36)
                }
                .buttonStyle(DepthPress(radius: 18))
                .fixedSize()
                .disabled(store.collateral <= 0)
            }
            .padding(.horizontal, 16)
            .frame(height: 64)
            .raised(18)
            VStack(spacing: 0) {
                kv("In wallet", Format.usd(store.wallet) + " USDT")
                kv("Margin ratio", ratio.map { "\(Int(($0 * 100).rounded()))%" } ?? "None")
                kv("To liquidation", near.map { String(format: "%.1f%%", $0 * 100) } ?? "None")
                HStack(spacing: 8) {
                    Text("Margin used").font(.x(14)).foregroundStyle(X.muted).frame(maxWidth: .infinity, alignment: .leading)
                    HStack(spacing: 2) { ForEach(0..<18, id: \.self) { i in RoundedRectangle(cornerRadius: 2).fill(Double(i) < f * 18 ? X.ink : X.off).frame(width: 6, height: 6) } }
                    Text("\(Int((f * 100).rounded()))%").font(.x(14, .medium)).monospacedDigit()
                }
                .frame(height: 30)
            }
            .padding(.horizontal, 6)
        }
        .sheet(item: $withdraw) { s in
            PerpReviewSheet(intent: s.intent)
                .presentationDetents([.large])
                .presentationDragIndicator(.hidden)
                .presentationCornerRadius(38)
                .presentationBackground(X.sheet)
                .environment(model)
        }
    }

    func kv(_ l: String, _ v: String) -> some View {
        HStack { Text(l).font(.x(14)).foregroundStyle(X.muted); Spacer(); Rolling(text: v, font: .x(14, .medium)) }.frame(height: 30)
    }
}
