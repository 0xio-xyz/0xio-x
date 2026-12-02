import SwiftUI
import XKit

struct LendSheet: View {
    let side: LendSide
    let symbol: String
    var collateral = false
    let review: (MoneyAction) -> Void
    @Environment(AppModel.self) private var model
    @State private var amount = 0.0
    @State private var typed = ""
    @State private var keypad = false

    var digits: Int { symbol == "BTC" ? 4 : 2 }

    var body: some View {
        let k = symbol, q = model.quotes
        let cap = q?.capacity(side, k) ?? 0
        let capLabel = switch side { case .deposit: "Wallet"; case .withdraw: "Withdrawable"; case .borrow: "Available to borrow"; case .repay: "Owed" }
        let price = model.catalog?.isStable(k) == true ? 1 : model.prices[k]
        let action = side.action(k, amount, collateral: collateral)
        let h = q?.healthAfter(action)
        let showH = side == .borrow || side == .repay || (side == .withdraw && h?.after != nil)
        ZStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 12) {
                Text(side.title + " " + k).font(.x(22, .heavy)).lineLimit(1).padding(.top, 30)
                line(capLabel, LendFmt.q(side == .repay ? model.portfolio.borrowed[k] ?? 0 : cap, k))
                if side == .deposit && cap <= 0 {
                    PrimaryButton(title: "Add cash", height: 52) { model.sheet = .cash }
                } else {
                    HStack(spacing: 8) {
                        Button { typed = ""; withAnimation(X.sheetMove) { keypad = true } } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(Format.group(amount, digits: digits)).font(.x(24, .heavy)).foregroundStyle(amount > 0 ? X.ink : X.muted).monospacedDigit()
                                Text(k).font(.x(17, .bold))
                                if price != 1 {
                                    Spacer(minLength: 4)
                                    Text(Format.usd(amount * price)).font(.x(15, .semibold)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail).padding(.trailing, 4)
                                }
                            }
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Amount " + Format.group(amount, digits: digits) + " " + k)
                        Button { set(cap) } label: {
                            Text("Max").font(.x(15, .heavy)).foregroundStyle(X.ink).padding(.horizontal, 12).frame(height: 44)
                        }
                        .buttonStyle(DepthPress(radius: 14))
                        .fixedSize()
                    }
                    .padding(.leading, 16).padding(.trailing, 8)
                    .frame(height: 60)
                    .well(18)
                    let f = cap > 0 ? min(1, amount / cap) : 0
                    DotBar(label: "Amount", value: "\(Int((f * 100).rounded()))%", fraction: f,
                           color: side == .deposit || side == .repay ? X.upDot : X.downDot,
                           ends: ("0%", "100%"), stops: [0.25, 0.5, 0.75], heavy: true) { set($0 * cap) } adjust: { up in
                        set(((f + (up ? 0.25 : -0.25)) * 4).rounded() / 4 * cap)
                    }
                    if showH {
                        let a = h?.after
                        line("Health after", LendFmt.h(a), color: a != nil && a! < 1.2 ? X.down : X.ink)
                    }
                    PrimaryButton(title: "Review " + side.rawValue, enabled: amount > 0 && q?.check(action) == .ok, height: 52) { review(action) }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            if keypad {
                Color.black.opacity(0.3).ignoresSafeArea().onTapGesture { withAnimation(X.sheetMove) { keypad = false } }
                VStack(spacing: 10) {
                    Text("Amount in " + k).font(.x(17, .bold)).foregroundStyle(X.muted).padding(.top, 22)
                    Text(typed.isEmpty ? "0" : typed).font(.x(54, .heavy)).tracking(-1.6).foregroundStyle(typed.isEmpty ? X.muted : X.ink)
                        .monospacedDigit().lineLimit(1).minimumScaleFactor(0.5).frame(height: 72)
                    Keypad(allowDot: true, keyHeight: 52) { key in
                        typed = AmountInput.press(key, to: typed, maxDecimals: digits)
                        set(AmountInput.value(typed), keepTyped: true)
                    }
                    PrimaryButton(title: "Done", height: 52) { withAnimation(X.sheetMove) { keypad = false } }
                }
                .padding(.horizontal, 16).padding(.bottom, 12)
                .background(UnevenRoundedRectangle(topLeadingRadius: 38, topTrailingRadius: 38, style: .continuous).fill(X.sheet).ignoresSafeArea())
                .transition(.move(edge: .bottom))
            }
        }
    }

    func set(_ v: Double, keepTyped: Bool = false) {
        let cap = model.quotes?.capacity(side, symbol) ?? 0
        let m = pow(10, Double(digits))
        amount = (max(0, min(cap, v)) * m).rounded(.down) / m
        if !keepTyped { typed = "" }
    }

    func line(_ l: String, _ v: String, color: Color = X.ink) -> some View {
        HStack(spacing: 10) {
            Text(l).foregroundStyle(X.muted).lineLimit(1)
            Spacer(minLength: 0)
            Text(v).font(.x(15, .heavy)).foregroundStyle(color).lineLimit(1).fixedSize().monospacedDigit()
        }
        .font(.x(15, .semibold))
        .frame(minHeight: 28)
    }
}

struct CollateralPick: View {
    let symbol: String
    @Environment(AppModel.self) private var model

    var body: some View {
        let k = symbol, p = model.portfolio
        let own = p.supplied.filter { $0.key != k && $0.value > 1e-12 && !p.collateral.contains($0.key) && LendMath.canBackBorrow(collateral: $0.key, borrow: k) }.keys.sorted()
        let wal = (model.lendMarkets.map(\.symbol)).filter { $0 != k && (model.quotes?.publicBalance($0) ?? 0) > 1e-12 }
        VStack(alignment: .leading, spacing: 12) {
            Text("Collateral for " + k).font(.x(22, .heavy)).lineLimit(1).padding(.top, 30)
            if own.isEmpty && wal.isEmpty {
                PrimaryButton(title: "Add cash", height: 52) { model.sheet = .cash }
            } else {
                VStack(spacing: 0) {
                    ForEach(own, id: \.self) { x in
                        row("Use " + x + " deposit", LendFmt.q(p.supplied[x] ?? 0, x)) { model.sheet = .confirm(.setCollateral(symbol: x, on: true)) }
                    }
                    ForEach(wal, id: \.self) { x in
                        row("Deposit " + x, LendFmt.q(model.quotes?.publicBalance(x) ?? 0, x)) { model.sheet = .deposit(x, collateral: true) }
                    }
                }
                .padding(.vertical, 4).raised(20)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20)
    }

    func row(_ l: String, _ v: String, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 12) {
                Text(l).font(.x(15, .semibold)).foregroundStyle(X.muted).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 0)
                Text(v).font(.x(17, .heavy)).foregroundStyle(X.ink).lineLimit(1).fixedSize()
            }
            .padding(.horizontal, 16).frame(minHeight: 46).contentShape(Rectangle())
        }
        .buttonStyle(RowStyle())
    }
}
