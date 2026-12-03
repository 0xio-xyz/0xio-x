import SwiftUI
import XKit

struct VelocityBookView: View {
    let market: VelocityPerpMarket
    let narrow: Bool
    let pick: (Double) -> Void
    @Environment(AppModel.self) private var model
    let rows = 7

    var body: some View {
        let l2 = model.perps.books[market.name]
        let tickDigits = market.tickSize > 0 ? max(0, min(4, 6 - Int(log10(Double(market.tickSize)).rounded(.down)))) : 2
        let mark = model.perps.mark(market.symbol) ?? 0, d = max(Format.priceDigits(mark), tickDigits)
        let asks = Array((l2?.asks ?? []).prefix(rows)), bids = Array((l2?.bids ?? []).prefix(rows))
        let mx = Double((asks + bids).map(\.size).max() ?? 1)
        VStack(spacing: 0) {
            ForEach(0..<rows, id: \.self) { i in
                let k = rows - 1 - i
                row(k < asks.count ? asks[k] : nil, ask: true, max: mx, digits: d)
            }
            HStack(spacing: 6) {
                Rolling(text: Format.group(mark, digits: d), font: .x(13, .semibold), tick: mark).minimumScaleFactor(0.7)
                Spacer(minLength: 2)
                Text(l2?.spread.map { Format.group(Double($0) / 1e6, digits: d) } ?? " ").font(.x(11)).foregroundStyle(X.muted).monospacedDigit().lineLimit(1)
            }
            .padding(.horizontal, 4)
            .frame(height: 26)
            .well(8)
            ForEach(0..<rows, id: \.self) { i in row(i < bids.count ? bids[i] : nil, ask: false, max: mx, digits: d) }
            HStack {
                Text("Funding 1h").font(.x(narrow ? 11 : 12)).foregroundStyle(X.muted)
                Spacer(minLength: 2)
                Text(Format.funding(market.fundingRate(price: model.perps.book?.oracle(market) ?? 0))).font(.x(narrow ? 12 : 13, .semibold)).monospacedDigit().lineLimit(1)
            }
            .padding(.horizontal, 4)
            .frame(height: 28)
            .padding(.top, 6)
        }
        .opacity(l2 == nil ? 0.5 : 1)
        .onAppear { model.perps.watchBook(market.symbol) }
        .onDisappear { model.perps.stopBook() }
        .accessibilityElement(children: .contain)
    }

    func row(_ l: VelocityLevel?, ask: Bool, max: Double, digits: Int) -> some View {
        Button { if let l { pick(Double(l.price) / 1e6) } } label: {
            HStack(spacing: narrow ? 4 : 6) {
                Text(l.map { Format.group(Double($0.price) / 1e6, digits: digits) } ?? " ").font(.x(narrow ? 11 : 12, .medium)).foregroundStyle(X.ink).monospacedDigit()
                    .lineLimit(1).minimumScaleFactor(0.7).frame(width: narrow ? 46 : 60, alignment: .leading)
                QuadRow(lit: l.map { BookDots.lit(size: Double($0.size), max: max, slots: 16) } ?? 0, quads: 4, color: ask ? X.downDot : X.upDot)
                Text(l.map { Format.compact(Double($0.size) / 1e9) } ?? " ").font(.x(narrow ? 11 : 12)).foregroundStyle(X.muted).monospacedDigit().lineLimit(1).frame(maxWidth: .infinity, alignment: .trailing)
            }
            .padding(.horizontal, 4)
            .frame(height: 18)
        }
        .buttonStyle(.plain)
        .disabled(l == nil)
    }
}

struct PerpOrderRow: View {
    let order: VelocityOpenOrder
    let name: String
    let cancel: () -> Void

    var body: some View {
        let symbol = name.hasSuffix("-PERP") ? String(name.dropLast(5)) : name
        let trigger = order.kind == .triggerMarket || order.kind == .triggerLimit
        HStack(spacing: 12) {
            CoinIcon(symbol: symbol, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(trigger ? (order.takesProfit ? "Take profit " : "Stop loss ") + name : (order.direction == .long ? "Buy " : "Sell ") + name)
                    .font(.x(15, .bold)).lineLimit(1)
                Text(Format.quantity(Double(order.base - order.filled) / 1e9, digits: 4) + " " + symbol + " at " + Format.price(Double(trigger ? order.triggerPrice : order.price) / 1e6))
                    .font(.x(13, .medium)).foregroundStyle(X.muted).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: cancel) {
                Text("Cancel").font(.x(14, .bold)).foregroundStyle(X.ink).padding(.horizontal, 12).frame(height: 32)
            }
            .buttonStyle(DepthPress(radius: 16))
            .fixedSize()
        }
        .padding(14)
        .raised(18)
    }
}

struct PerpIntentSheet: Identifiable {
    let intent: VelocityIntent
    var id: String { "\(intent)" }
}

struct PerpCloseSheet: View {
    let position: Position
    let market: UInt16
    let step: Double
    @State private var fraction: Double = 1
    @State private var review = false

    var size: Double { fraction >= 1 ? position.size : max(step, (position.size * fraction / step).rounded(.down) * step) }

    var body: some View {
        if review {
            PerpReviewSheet(intent: .close(market: market, slippageBps: 100, base: fraction >= 1 ? nil : UInt64((size * 1e9).rounded())))
        } else {
            VStack(spacing: 0) {
                SheetTitle(text: "Close " + position.symbol + "-PERP")
                Text(Format.quantity(size, digits: 4) + " " + position.symbol).font(.x(40, .heavy)).tracking(-1).monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(height: 52)
                Slider(value: $fraction, in: 0.01...1).tint(X.ink).padding(.top, 16)
                HStack(spacing: 6) {
                    ForEach([0.25, 0.5, 0.75, 1.0], id: \.self) { f in
                        Button { fraction = f } label: {
                            Text(f == 1 ? "Max" : "\(Int(f * 100))%").font(.x(14, .bold)).foregroundStyle(fraction == f ? X.paper : X.ink).frame(maxWidth: .infinity).frame(height: 36)
                                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(fraction == f ? X.ink : X.card))
                        }
                        .pressable(0.96)
                    }
                }
                .padding(.top, 12)
                InkKey(title: "Review close") { withAnimation(X.fade) { review = true } }.padding(.top, 20)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .sensoryFeedback(.selection, trigger: fraction)
        }
    }
}

struct PerpProtectSheet: View {
    let position: Position
    let market: UInt16
    @Environment(AppModel.self) private var model
    @State private var takeProfit = true
    @State private var text = ""
    @State private var review: VelocityIntent?

    var body: some View {
        if let r = review {
            PerpReviewSheet(intent: r).presentationDetents([.large])
        } else {
            let existing = model.perps.orders.filter { $0.market == market && ($0.kind == .triggerMarket || $0.kind == .triggerLimit) }
            VStack(spacing: 8) {
                SheetTitle(text: "Take profit and stop loss")
                PSeg(items: [(true, "Take profit"), (false, "Stop loss")], selection: $takeProfit, height: 34, font: .x(14, .semibold))
                Text(text.isEmpty ? "$0" : Format.typedAmount(text, prefix: "$")).font(.x(40, .heavy)).tracking(-1).monospacedDigit().foregroundStyle(text.isEmpty ? X.dim : X.ink)
                    .lineLimit(1).minimumScaleFactor(0.5).frame(height: 52)
                ForEach(existing) { o in
                    PerpOrderRow(order: o, name: position.symbol + "-PERP") { review = .cancel(order: o.id) }
                }
                Keypad(allowDot: true, keyHeight: 46) { k in text = AmountInput.press(k, to: text, maxDecimals: Format.priceDigits(position.entry)) }
                InkKey(title: "Review", enabled: AmountInput.value(text) > 0) {
                    review = .protect(market: market, trigger: UInt64((AmountInput.value(text) * 1e6).rounded()), takeProfit: takeProfit)
                }
            }
            .padding(.horizontal, 16)
            .fitSheet()
        }
    }
}

struct FitSheet: ViewModifier {
    @State private var height: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .padding(.bottom, 16)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .frame(maxHeight: .infinity, alignment: .top)
            .presentationDetents([.height(height > 0 ? height : 520)])
    }
}

extension View {
    func fitSheet() -> some View { modifier(FitSheet()) }
}
